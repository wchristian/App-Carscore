# Compares what a grammar says about each character with what perl says (the masks from perl-masks.pl), on all CPUs, by
# letting compare-files.pl compare a part of the files on each.
# Usage: compare-with-masks.pl [options] <node program> <corpus folder> <grammar.json or .wasm>
# Run it in the results folder, which has the masks in "masks", with the packages of package.json in NODE_PATH, as
# compute-table.pl does it. Files that changed since their mask was made are counted as "#changed" and skipped.
#   --server-tokens    lays the tokens in "semtok", from semantic-tokens.pl, over the grammar's kinds, as VS Code does
#   --cut-functions    cuts the server's function tokens to the function's name, as a fix for
#                      EffortlessMetrics/perl-lsp#10191 would do
#   --show=<regex>     prints only the kinds of difference that the regex matches, such as '^r -> ', with samples
#   --samples=<count>  how many samples to print per kind, by default 6
# The kinds are the letters in perl-masks.pl and the names in Highlighting.pm.
# Each mistake counts once, however many lines with the same text have it in the same place; the count with those
# repeats follows it, and then the mistake's class.
# The "#semantic-ms" line gives the server's answer time for the tokens, summed over all files.
use v5.42;
use warnings FATAL => "all";
use FindBin '$RealBin';
use Getopt::Long;
use List::Util 'max';
use Storable 'retrieve';
use lib "$RealBin/../lib";
use Carscore qw( keep_error_boxes_away run_in_parts );

run();

sub run () {
    GetOptions(
        "server-tokens" => \my $server_tokens,
        "cut-functions" => \my $cut_functions,
        "show=s"        => \my $show,
        "samples=i"     => \( my $samples = 6 ),
    ) or exit 1;
    my ( $node, $corpus, $grammar ) = @ARGV;
    my @options;
    push @options, "--server-tokens" if $server_tokens;
    push @options, "--cut-functions" if $cut_functions;
    push @options, "--show=$show", "--samples=$samples" if defined $show;
    keep_error_boxes_away();
    my @command = ( $^X, "$RealBin/compare-files.pl", @options, $node, $corpus, $grammar );
    my %total;
    run_in_parts( "compare", [ mask_names() ],
        \@command, sub ($part) { add( \%total, retrieve("$part.found") ) } );
    unlink glob "compare-part*.found";
    print_differences( \%total, $show, $samples );
    return;
}

sub mask_names () { map s{^masks/}{}r, sort glob "masks/*" }

sub add ( $total, $found ) {
    for my $difference ( keys %$found ) {
        my ( $sum, $part ) = ( $total->{$difference} //= {}, $found->{$difference} );
        $sum->{$_} += $part->{$_} for qw( count files );
        push $sum->{samples}->@*, $part->{samples}->@*;
        next if not $part->{class};
        $sum->{class}      = $part->{class};
        $sum->{places}{$_} = undef for unpack "(a6)*", $part->{places};
    }
    return;
}

sub print_differences ( $total, $show, $samples ) {
    my %distinct = map +(
        $_ => $total->{$_}{places} ? scalar keys $total->{$_}{places}->%* : $total->{$_}{count} ),
      keys %$total;
    my $order = sub { ( split //, $_[0] )[0] };
    my @differences =
      sort {
             lc $order->($a) cmp lc $order->($b)
          or $order->($b)    cmp $order->($a)
          or $distinct{$b}   <=> $distinct{$a}
          or $a              cmp $b
      }
      grep !defined $show || /$show/, keys %$total;
    for my $difference (@differences) {
        my $sum     = $total->{$difference};
        my $details = $sum->{class} ? ", $sum->{count} with repeats, $sum->{class}" : "";
        say sprintf( "%-18s %8d  in %d files", $difference, $distinct{$difference}, $sum->{files} ),
          $details;
        next if not defined $show;
        my @all  = $sum->{samples}->@*;
        my $step = max( 1, int( @all / $samples ) );
        my @some = grep defined, @all[ map $_ * $step, 0 .. $samples - 1 ];
        say "      $_" for @some;
    }
    return;
}
