# Turns masks made from PPI (ppi-masks.pl) into ones with the letters of perl-masks.pl, for the files that perl can't
# read. Corrects what PPI is known to read differently from perl, so that no highlighter gets a mistake where only PPI
# is wrong.
# Usage: ppi-to-perl-masks.pl <corpus folder> <folder of PPI's masks> <output folder> <list of files, one per line>
# Makes no mask for a file where PPI's is missing.
# To check it, run it on files that perl can read, and compare the result with perl's masks, with compare-masks.pl.
use v5.42;
use warnings FATAL => "all";
use Digest::MD5 'md5_hex';
use FindBin '$RealBin';
use lib "$RealBin/../lib";
use Carscore qw( read_file read_lines write_file );

run(@ARGV);

sub run ( $corpus, $ppi_masks, $out, $list ) {
    for my $file ( read_lines($list) ) {
        my $ppi_mask = "$ppi_masks/" . md5_hex($file);
        if ( not -e $ppi_mask ) {
            next;
        }
        my $source = read_file("$corpus/$file") =~ s/\r\n/\n/gr;
        my $mask   = read_file($ppi_mask)       =~ s/^.*\n//r;
        write_file( "$out/" . md5_hex($file), "$file\n", corrected( $source, $mask ) );
    }
    return;
}

sub corrected ( $source, $mask ) {
    my $repaint = sub ( $letters, $regex, $letter ) {
        while ( $source =~ /$regex/g ) {
            my ( $start, $length ) = ( $-[1], $+[1] - $-[1] );
            next if substr( $mask, $start, $length ) !~ /^[$letters\s]+$/;
            substr( $mask, $start, $length ) =~ s/[^\n]/$letter/g;
        }
        return;
    };

    # Placeholders in Dancer2's templates for new applications, which aren't Perl.
    $repaint->( "wnoxkv?", qr/(\[d2% .*? %2d\])/x, "w" );

    # An array or hash named "$", like @$, which PPI takes for the start of a dereference.
    $repaint->( "kv", qr/([\@%]\$)(?=[\s;,)])/, "v" );

    # A <$fh> behind the block of a map or grep, which PPI takes for comparisons.
    $repaint->( "a-zA-Z", qr/(?<=\}\s)(<\$\w+>)/, "l" );
    $repaint->( "l",      qr/<([^<>\n]+)>/,       "L" );

    # The brackets of ${^NAME}, which aren't part of the variable for perl.
    $repaint->( "v", $_, "w" ) for qr/([\$\@%]\{)\^\w/, qr/[\$\@%]\{\^\w+(\})/;

    # The indentation of a comment, which PPI takes for a part of it.
    $repaint->( "c", qr/^([ \t]+)#/m, " " );

    mark_operators_in_numbers( $source, \$mask );
    mark_regex_comments( $source, \$mask );
    $mask =~ tr/koxa?/wwwsw/;
    $repaint->( "w", qr/(?<![\w:'])([\w:']+)\s*=>/, "q" );

    # A word alone in a subscript.
    $repaint->( "w", qr/(?:[\$\@%](?:[\w:]+|!)|[\]}]|->)\s*\{\s*-?(\w+)(?=\s*\})/, "q" );

    # The filehandle of the last stat, which PPI takes for a variable.
    $repaint->( "v", qr/(?<![\w\$\@%&*#])(_)\b/, "w" );

    # Everything behind __END__ or __DATA__, POD included.
    while ( $source =~ /^(__(?:END|DATA)__)$/mg ) {
        my $end = $+[1];
        next if substr( $mask, $-[1], $end - $-[1] ) !~ /^w+$/;
        substr( $mask, $end ) =~ s/\S/d/g;
        last;
    }
    return $mask;
}

# Marks the "-" of -1, which is an operator for perl, and the "." in $code.2 and foo().2, which joins strings.
sub mark_operators_in_numbers ( $source, $mask ) {
    my @number_starts;
    push @number_starts, $-[0] while $mask->$* =~ /(?<!n)n/g;
    for my $start ( grep $_ > 0, @number_starts ) {
        next if substr( $source, $start - 1, 2 ) !~ /-\z|^[\w)\]}]\./;
        substr( $mask->$*, $start, 1 ) = "w";
    }
    return;
}

# Marks the comments of regexes that end with an "x" among their modifiers.
sub mark_regex_comments ( $source, $mask ) {
    while ( $mask->$* =~ /(r[r\n]*|S[S\n]*)/g ) {
        my ( $start, $regex ) = ( $-[1], substr $source, $-[1], $+[1] - $-[1] );
        my $end = end_of_substitution( $source, $mask, $start, $regex ) // $regex;
        next if $end !~ /[^\w\s][a-z]*x[a-z]*\s*\z/;
        substr( $mask->$*, $start + $-[1], $+[1] - $-[1] ) =~ s/[^\n]/C/g
          while $regex =~ /(?<=\s)(#.*)/g;
        pos( $mask->$* ) = $start + length $regex;
    }
    return;
}

# Returns the closing bracket and the modifiers of a substitution such as s{...}{...}ex, which follow its code, or
# nothing for other regexes.
sub end_of_substitution ( $source, $mask, $start, $regex ) {
    return if $regex !~ /\As.*([(\[{<])\s*\z/s;
    my $closing = $1 =~ tr/([{</)]}>/r;
    my $rest    = substr $mask->$*, $start + length $regex;
    while ( $rest =~ /(S+)/g ) {
        my $end = substr $source, $start + length($regex) + $-[1], length $1;
        return $end if $end =~ /\A\Q$closing\E[a-z]*e[a-z]*\s*\z/;
    }
    return;
}
