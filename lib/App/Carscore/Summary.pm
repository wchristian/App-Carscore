# Groups the disagreements between perl and each highlighter, found by Mistakes, into broad classes.
# Usage: carscore summary [--table] [--repeats] <name>...    reads out-<name>.txt in the current folder for each name
# Each mistake counts once, however many lines with the same text have it in the same place; with --repeats, all of them
# count.
# With --table, prints only the four classes, rounded, as the tab-separated table for the README and blog post, each
# count followed by its share of the largest count in its row. A first row has the average of those shares, and two last
# rows the time each took to highlight, one per TextMate tokenizer of VS Code. The times come from the output of
# Timing in time-js.txt, time-wasm.txt and time-tree-sitter.txt, plus the server's answer time for semantic
# tokens.
package App::Carscore::Summary;
use v5.42;
use strictures 2;
use Getopt::Long 'GetOptionsFromArray';
use List::Util qw( first max sum );
use Path::Tiny;

my @CLASSES = (
    [ codeAsText => "Code coloured as string/regex/comment" ],
    [ textAsCode => "String/regex/POD/heredoc coloured as code" ],
    [ wrongText  => "Wrong kind of string" ],
    [ codeMisc   => "Numbers/variables coloured as other code" ],
);
my %HEADERS = (
    "perl-lsp-rs"             => "perl-lsp-rs grammar alone",
    "perl-lsp-rs+sem"         => "+ semantic tokens (as shipped)",
    "perl-lsp-rs+sem-clipped" => "+ tokens, perl-lsp#10191 fixed",
    "jeff"                    => "Better Perl Syntax",
    "caravan"                 => "Caravan",
);

# The letters of Masks::FromPerl.
my @LETTERS = (
    [ p => "POD" ],
    [ c => "comment" ],
    [ d => "__END__/__DATA__" ],
    [ s => "string" ],
    [ r => "regex" ],
    [ C => "comment in a regex" ],
    [ S => "s///" ],
    [ t => "tr///" ],
    [ h => "heredoc" ],
    [ H => "heredoc end" ],
    [ f => "format picture line" ],
    [ l => "<...>" ],
    [ L => "handle or variable in <...>" ],
    [ q => "string without quotes" ],
    [ n => "number" ],
    [ v => "variable" ],
    [ g => "glob" ],
    [ w => "other code" ],
);

sub run (@arguments) {
    GetOptionsFromArray( \@arguments, "table" => \my $table, "repeats" => \my $repeats ) or exit 1;
    my @highlighters = map counts_of( $_, $repeats ), @arguments;
    if   ($table) { print_table(@highlighters) }
    else          { print_breakdown(@highlighters) }
    return;
}

sub counts_of ( $name, $repeats ) {
    my %counts = ( name => $name, total => 0, by_class => {}, by_letter => {}, by_kind => {} );
    for my $line ( path("out-$name.txt")->lines( { chomp => 1 } ) ) {
        $counts{semantic_seconds} = $1 / 1000 if $line =~ /^#semantic-ms\s+(\d+)/;
        my ( $kind, $letter, $distinct, $all, $class ) =
          $line =~ /^((\S) -> \S+)\s+(\d+)  in \d+ files(?:, (\d+) with repeats, (\w+))?/
          or next;
        $counts{total} += $all // $distinct;
        next if not $class;
        my $count = $repeats ? $all : $distinct;
        $counts{by_class}{$class}   += $count;
        $counts{by_letter}{$letter} += $count;
        $counts{by_kind}{$kind} = $count;
    }
    return \%counts;
}

sub print_table (@highlighters) {
    my @rows = map [ class_counts( $_->[0], @highlighters ) ], @CLASSES;
    my @averages;
    for my $column ( keys @highlighters ) {
        push @averages,
          percent( sum( map 100 * $_->[$column] / ( max( $_->@* ) || 1 ), @rows ) / @rows );
    }
    say join "\t", "Mistake Types", map $HEADERS{ $_->{name} } // $_->{name}, @highlighters;
    say join "\t", "Average of the four mistake percentages", @averages;
    print_row( $CLASSES[$_][1], \&thousands, $rows[$_]->@* ) for keys @CLASSES;
    print_row(
        "Time to highlight the corpus, JavaScript tokenizer",
        \&seconds, map time_of( "js", $_ ),
        @highlighters
    );
    print_row(
        "Time to highlight the corpus, WebAssembly tokenizer",
        \&seconds, map time_of( "wasm", $_ ),
        @highlighters
    );
    return;
}

sub class_counts ( $class, @highlighters ) { map $_->{by_class}{$class} // 0, @highlighters }

sub print_row ( $label, $format, @numbers ) {
    my $worst = max(@numbers) || 1;
    say join "\t", $label, map $format->($_) . " (" . percent( 100 * $_ / $worst ) . ")", @numbers;
    return;
}

sub percent ($share) {
    my $rounded = int( $share + 0.5 );
    return $share > 0 && $rounded == 0 ? "<1%" : "$rounded%";
}

# Rounds counts above 1,000 up, and smaller ones to one digit.
sub thousands ($count) {
    return sprintf( "%.1g", $count / 1000 ) + 0 . "k" if $count < 1000;
    return int( ( $count + 999 ) / 1000 ) . "k";
}

sub seconds ($seconds) { sprintf $seconds < 10 ? "%.1f s" : "%.0f s", $seconds }

# tree-sitter has a parser of its own, so its time is the same for both tokenizers.
sub time_of ( $engine, $highlighter ) {
    my $grammar = $highlighter->{name} =~ s/\+.*//r;
    $engine = "tree-sitter" if $grammar eq "tree-sitter-perl";
    my $line =
      first { /^median.*\Q$grammar\E\./ } path("time-$engine.txt")->lines( { chomp => 1 } );
    die "time-$engine.txt has no time for $grammar\n" if not $line;

    # Take the fastest round, because other load on the machine only ever adds time.
    my ($fastest) = $line =~ /fastest ([\d.]+) s/;
    return $fastest + $highlighter->{semantic_seconds};
}

sub print_breakdown (@highlighters) {
    print_counts( "class",           map $_->{name},  @highlighters );
    print_counts( "tokens compared", map $_->{total}, @highlighters );
    print_counts( $_->[1],           class_counts( $_->[0], @highlighters ) ) for @CLASSES;
    say "\nby what perl saw:";
    for my $entry (@LETTERS) {
        my ( $letter, $name ) = $entry->@*;
        print_counts( "  $name", map $_->{by_letter}{$letter} // 0, @highlighters );
    }
    for my $highlighter (@highlighters) {
        my $counts = $highlighter->{by_kind};
        my @kinds  = sort { $counts->{$b} <=> $counts->{$a} or $a cmp $b } keys $counts->%*;
        splice @kinds, 8 if @kinds > 8;
        say "\n$highlighter->{name} worst: ", join " | ", map "$_ $counts->{$_}", @kinds;
    }
    return;
}

sub print_counts ( $label, @counts ) {
    say sprintf( "%-42s", $label ), map sprintf( " %23s", $_ ), @counts;
}
