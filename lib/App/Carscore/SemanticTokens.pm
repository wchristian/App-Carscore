# Collects the semantic tokens that the perl-lsp-rs server gives for each file of the corpus in semtok/<mask name>, by
# letting SemanticTokens::Server ask one server for every two logical CPUs, because servers that share a core answer
# more slowly. Gives up on a file when the server hasn't answered after a minute. A rerun skips finished files.
# Arguments of run: <perllsp program> <corpus folder>    in the results folder, which has the masks in "masks"
package App::Carscore::SemanticTokens;
use v5.42;
use strictures 2;
use Path::Tiny;
use App::Carscore::ParallelJobs qw( keep_error_boxes_away logical_cpus run_in_parts );
use App::Carscore::Paths 'module_command';

sub run ( $server, $corpus ) {
    my $started = time;
    path("semtok")->mkdir;
    keep_error_boxes_away();
    my @names   = map s{^masks/}{}r, sort glob "masks/*";
    my @command = module_command( "App::Carscore::SemanticTokens::Server", $server, $corpus );
    my $failed  = 0;
    my $on_end  = sub ($part) {
        return if not -e "$part.failed";
        $failed += () = path("$part.failed")->lines( { chomp => 1 } );
        unlink "$part.failed";
    };
    my %limits = ( sign_of_life => "asking", limit => 60, restarts => 20 );
    run_in_parts(
        "server", \@names, \@command, $on_end,
        parallel => int( ( logical_cpus() + 1 ) / 2 ),
        %limits
    );
    say "failed: $failed, ", time - $started, " s";
    return;
}
