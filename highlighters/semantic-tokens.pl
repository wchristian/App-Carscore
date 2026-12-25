# Collects the semantic tokens that the perl-lsp-rs server gives for each file of the corpus in semtok/<mask name>, by
# letting ask-server.pl ask one server for every two logical CPUs, because servers that share a core answer more
# slowly. Gives up on a file when the server hasn't answered after a minute. A rerun skips finished files.
# Usage: semantic-tokens.pl <perllsp program> <corpus folder>    in the results folder, which has the masks in "masks"
use v5.42;
use warnings FATAL => "all";
use File::Path 'make_path';
use FindBin '$RealBin';
use lib "$RealBin/../lib";
use Carscore qw( keep_error_boxes_away logical_cpus read_lines run_in_parts );

my ( $server, $corpus ) = @ARGV;
my $started = time;
make_path("semtok");
keep_error_boxes_away();
my @names   = map s{^masks/}{}r, sort glob "masks/*";
my @command = ( $^X, "$RealBin/ask-server.pl", $server, $corpus );
my $failed  = 0;
my $on_end  = sub ($part) {
    return if not -e "$part.failed";
    $failed += () = read_lines("$part.failed");
    unlink "$part.failed";
};
my %limits = ( sign_of_life => "asking", limit => 60, restarts => 20 );
run_in_parts(
    "server", \@names, \@command, $on_end,
    parallel => int( ( logical_cpus() + 1 ) / 2 ),
    %limits
);
say "failed: $failed, ", time - $started, " s";
