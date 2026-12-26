# Compares the kinds that a grammar gives the characters of some files with perl's masks, for Mistakes,
# which explains the options and adds the parts up.
# Arguments of run: [options] <node program> <corpus folder> <grammar> <part>
# Reads the names of the masks from the file <part>, and writes what it found to <part>.found: for each kind of
# difference its count, the number of files it is in, samples, and for a mistake its class and places.
package App::Carscore::Mistakes::InFiles;
use v5.42;
use strictures 2;
use Getopt::Long 'GetOptionsFromArray';
use Storable 'nstore';
use Path::Tiny;
use App::Carscore::SourcePlace qw( is_space place_of sample_of );
use App::Carscore::Highlighting qw( each_highlighted_file mistake_class );

# The kind for each type of the server's tokens.
my %KINDS = (
    comment   => "comment",
    string    => "string",
    number    => "number",
    regexp    => "regexp",
    operator  => "operator",
    variable  => "variable",
    parameter => "variable",
    property  => "key",
    map +( $_ => "word" ),
    qw( keyword modifier namespace type class interface enum enumMember typeParameter function method macro label ),
);

# One character for each kind, to paint a line's tokens with.
my %KIND_OF_PAINT = (
    A => "pod",
    B => "comment",
    C => "string",
    D => "number",
    E => "regexp",
    F => "operator",
    G => "variable",
    H => "key",
    I => "word"
);
my %PAINT = reverse %KIND_OF_PAINT;

my ( $server_tokens, $cut_functions, $show, $max_samples );
my %found;

sub run (@arguments) {
    GetOptionsFromArray(
        \@arguments,
        "server-tokens" => \$server_tokens,
        "cut-functions" => \$cut_functions,
        "show=s"        => \$show,
        "samples=i"     => \$max_samples,
    ) or exit 1;
    my ( $node, $corpus, $grammar, $part ) = @arguments;
    note("#semantic-ms");
    my %mask_of;
    for my $name ( path($part)->lines( { chomp => 1 } ) ) {
        my ( $file, @letters ) = split /\n/, path("masks/$name")->slurp_raw, -1;
        if ( -e "$corpus/$file" ) {
            $mask_of{"$corpus/$file"} = { name => $name, letters => \@letters };
        }
        else { note("#skipped")->{count}++ }
    }
    path("$part.files")->spew_raw( map "$_\n", sort keys %mask_of );
    each_highlighted_file( $node, $grammar, "$part.files",
        sub ( $file, $lines, $tokens ) { compare( $file, $lines, $tokens, $mask_of{$file} ) } );
    unlink "$part.files";
    for my $difference ( values %found ) {
        delete $difference->{last_file};
        $difference->{places} = join "", keys $difference->{places}->%* if $difference->{class};
    }
    nstore( \%found, "$part.found" );
    return;
}

sub note ($difference) { $found{$difference} //= { count => 0, files => 0, samples => [] } }

sub compare ( $file, $lines, $tokens, $mask ) {
    my $letters = $mask->{letters};
    if ( grep length( $lines->[$_] // "" ) != length $letters->[$_], keys @$letters ) {
        note("#changed")->{count}++;
        return;
    }
    my $painted = $server_tokens ? painted_server_tokens( $mask->{name}, $lines ) : {};
    for my $n ( keys @$lines ) {
        last if $n > $#$letters;
        compare_line( $file, $n, $lines->[$n], $tokens->[$n], $letters->[$n], $painted->{$n} );
    }
    return;
}

# Counts each stretch of characters once in which neither perl's letter nor the token changes.
sub compare_line ( $file, $n, $line, $tokens, $letters, $painted ) {
    my $length = length $line or return;
    my $starts = " " x $length;
    my ( @token_starts, @kinds );
    for my ( $start, $kind ) (@$tokens) {
        push @token_starts, $start;
        push @kinds,        $kind;
        substr( $starts, $start, 1 ) = "x" if $start < $length;
    }
    while ( $letters =~ /(.)\g1*/gs ) { substr( $starts, $-[0], 1 ) = "x" }
    $starts |.= $painted->{starts} if $painted;

    my ( $token, $place, $last_sample ) = ( 0, -1, "" );
    while ( ( $place = index $starts, "x", $place + 1 ) >= 0 ) {
        next if is_space( substr $line, $place, 1 );
        $token++ while $token < $#token_starts and $token_starts[ $token + 1 ] <= $place;
        my $letter = substr $letters, $place, 1;
        my $kind =
          $painted && $KIND_OF_PAINT{ substr $painted->{kinds}, $place, 1 } || $kinds[$token];
        my $difference = "$letter -> $kind";
        my $entry      = $found{$difference} // new_difference( $letter, $kind );
        $entry->{count}++;
        if ( ( $entry->{last_file} // "" ) ne $file ) {
            $entry->{last_file} = $file;
            $entry->{files}++;
        }
        $entry->{places}{ place_of( $line, $place ) } = undef if $entry->{class};
        next
          if not defined $show
          or $last_sample eq $difference
          or $entry->{samples}->@* >= $max_samples;
        next if $difference !~ /$show/;
        $last_sample = $difference;
        push $entry->{samples}->@*, sample_of( $file, $n, $line, $place );
    }
    return;
}

sub new_difference ( $letter, $kind ) {
    my $entry = note("$letter -> $kind");
    $entry->{class} = mistake_class( $letter, $kind );
    return $entry;
}

# Returns for each line that has tokens from the server the characters of %PAINT where they are, and an "x" where one of
# them starts or the grammar's own tokens show again. A later token covers an earlier one.
sub painted_server_tokens ( $name, $lines ) {
    my ( $header, @tokens ) = path("semtok/$name")->lines( { chomp => 1 } );
    return {} if $header eq "no answer";
    my ($ms) = $header =~ /^([\d.]+) ms$/ or die "semtok/$name starts with $header\n";
    note("#semantic-ms")->{count} += $ms;
    my %painted;
    for my $token (@tokens) {
        my ( $n, $start, $length, $type, $modifiers ) = split / /, $token, -1;
        my $kind = $KINDS{$type} // next;
        $kind = "pod" if $type eq "comment" and $modifiers =~ /\bdocumentation\b/;
        my $line = $lines->[$n] // next;
        next if $start >= length $line;
        if ( $cut_functions and $type eq "function" ) {
            my ($name_there) = substr( $line, $start ) =~ /^(&?[A-Za-z0-9_:']*)/;
            $length = length $name_there if $name_there ne "" and length $name_there < $length;
        }
        $length = length($line) - $start if $length > length($line) - $start;
        next                             if not $length;
        my $entry = $painted{$n} //= { kinds => " " x length $line, starts => " " x length $line };
        substr( $entry->{kinds},  $start, $length ) = $PAINT{$kind} x $length;
        substr( $entry->{starts}, $start, $length ) = "x" . " " x ( $length - 1 );
    }
    for my $entry ( values %painted ) {
        while ( $entry->{kinds} =~ /\S+/g ) {
            substr( $entry->{starts}, $+[0], 1 ) = "x" if $+[0] < length $entry->{starts};
        }
    }
    return \%painted;
}
