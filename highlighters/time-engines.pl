# Times how long grammars take to tokenize the corpus with one of the tokenizers that VS Code ships, or with
# tree-sitter: parsing and running the highlights and injections queries, also on the Perl code the latter finds, such
# as the replacement of an s///e.
# Measures the CPU time of the workers, which other load on the machine disturbs less than elapsed time. Runs the
# grammars in turns, several rounds, and prints each one's median and fastest round.
# On Windows, each worker is a process bound to a physical core of its own (assuming two logical CPUs per core), because
# two workers that share a core each count about a fifth more CPU time, and which ones share one changes from run to
# run.
# Usage: time-engines.pl [options] <node program> <corpus folder> <js|wasm|tree-sitter> <grammar.json or .wasm>...
# Run it in the results folder, which has the masks in "masks", with the packages of package.json in NODE_PATH, as
# compute-table.pl does it.
#   --rounds=<number>   by default 3
#   --jobs=<number>     the number of workers, by default half the logical CPUs
#   --every=<number>    takes only every n-th file, for quick comparisons
use v5.42;
use strictures 2;
use FindBin '$RealBin';
use Getopt::Long;
use List::Util 'sum';
use Path::Tiny;
use lib "$RealBin/../lib";
use ParallelJobs qw( keep_error_boxes_away logical_cpus run_all );

run();

sub run () {
    my ( $rounds, $jobs, $every ) = ( 3, int( ( logical_cpus() + 1 ) / 2 ), 1 );
    GetOptions( "rounds=i" => \$rounds, "jobs=i" => \$jobs, "every=i" => \$every ) or exit 1;
    my ( $node, $corpus, $engine, @grammars ) = @ARGV;
    die "the third argument is the tokenizer: js, wasm or tree-sitter\n"
      if $engine !~ /^(?:js|wasm|tree-sitter)$/;

    $| = 1;
    keep_error_boxes_away();
    my @masks = sort glob "masks/*";
    my @files = map "$corpus/$_", map path($_)->lines( { chomp => 1, count => 1 } ),
      @masks[ grep $_ % $every == 0, keys @masks ];
    path("time-part$_")->spew_raw( files_of_part( $_, $jobs, @files ) ) for 0 .. $jobs - 1;
    my %times;
    for my $round ( 1 .. $rounds ) {
        for my $grammar (@grammars) {
            push $times{$grammar}->@*, my $seconds = seconds_for( $node, $engine, $grammar, $jobs );
            say sprintf "round %d %s %s: %.1f s", $round, $engine, $grammar, $seconds;
        }
    }
    unlink glob "time-part*";
    for my $grammar (@grammars) {
        my @sorted = sort { $a <=> $b } $times{$grammar}->@*;
        say sprintf "median %.1f s, fastest %.1f s  %s %s", $sorted[ @sorted / 2 ], $sorted[0],
          $engine, $grammar;
    }
    return;
}

sub files_of_part ( $part, $jobs, @files ) {
    map "$files[$_]\n", grep $_ % $jobs == $part, keys @files;
}

sub seconds_for ( $node, $engine, $grammar, $jobs ) {
    my @jobs;
    for my $part ( 0 .. $jobs - 1 ) {
        my @command =
          ( $node, "$RealBin/highlight.js", "time", $engine, $grammar, "time-part$part" );
        @command = bound_to_core( $part, @command ) if $^O eq "MSWin32";
        push @jobs,
          {
            command => \@command,
            folder  => ".",
            output  => "time-part$part.seconds",
            limit   => 3600
          };
    }
    run_all(
        \@jobs,
        sub ( $job, $status ) {
            $job->{seconds} = path( $job->{output} )->slurp_raw;
            die "highlight.js printed: $job->{seconds}\n" if $job->{seconds} !~ /^[\d.]+\s*$/;
            return;
        },
        $jobs
    );
    return sum map $_->{seconds}, @jobs;
}

# "start /affinity" takes the logical CPUs as a hexadecimal bit mask.
sub bound_to_core ( $core, @command ) {
    return ( "cmd", "/c", "start", "/b", "/wait", "/affinity", sprintf( "%x", 1 << 2 * $core ),
        @command );
}
