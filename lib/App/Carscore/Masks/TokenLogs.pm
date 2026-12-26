# Lets the patched perl that runs this script read a list of Perl files with -c, one process per logical CPU, and keeps
# for each file its token log as <out folder>/<name>.log and what perl printed as <name>.status, where <name> is the MD5
# of the file's name in the list. Masks::FromPerl turns them into masks. A rerun skips files that have a status,
# except for those in risky-code.
# Compiling a file runs its BEGIN blocks and loads its modules, so only use it on code you'd run anyway.
# Arguments of run: <corpus folder> <folder with the corpus's modules> <out folder> [--stand-ins] <list of files>
# With --stand-ins, StandIns.pm gives the files empty stand-ins for the modules they lack. When perl then asks whether
# subs should be predeclared, it runs again with these subs, up to 5 times.
package App::Carscore::Masks::TokenLogs;
use v5.42;
use strictures 2;
use Digest::MD5 'md5_hex';
use Getopt::Long 'GetOptionsFromArray';
use Path::Tiny;
use App::Carscore::ParallelJobs qw( keep_error_boxes_away run_all show_progress );
use App::Carscore::Paths 'dist_file';

sub run (@arguments) {
    GetOptionsFromArray( \@arguments, "stand-ins" => \my $stand_ins ) or exit 1;
    my ( $corpus, $modules, $out, $list ) = @arguments;
    path("$out/_cwd")->mkdir;
    $_ = path($_)->realpath for $corpus, $modules, $out;

    # Read the files in risky-code every time, because they get edited, unlike releases on CPAN.
    my @files = grep { m{^risky-code/} or !-e "$out/" . md5_hex($_) . ".status" }
      path($list)->lines( { chomp => 1 } );
    my @jobs = map job_for( $_, $corpus, $modules, $out, $stand_ins ), @files;

    # Remove old logs, such as those of an interrupted run, because the patched perl never
    # overwrites one.
    unlink "$_->{log}.log" for @jobs;
    keep_error_boxes_away();

    my ( $done, $started ) = ( 0, time );
    say scalar @jobs, " files to compile";
    run_all(
        \@jobs,
        sub ( $job, $status ) {
            my $printed = path( $job->{output} )->slurp_raw;
            my @subs    = $stand_ins ? subs_to_predeclare( $job, $printed ) : ();
            if ( @subs and $job->{runs}++ < 5 ) {
                $job->{environment}{STAND_IN_SUBS} .= " @subs";
                unlink "$job->{log}.log";
                return $job;
            }
            path("$job->{log}.status")->spew_raw( "$status\n", $printed );
            unlink $job->{output};
            $done++;
            show_progress( $done, scalar @jobs, $started, "files" ) if $done % 1000 == 0;
            return;
        }
    );
    return;
}

sub job_for ( $file, $corpus, $modules, $out, $stand_ins ) {
    my $log = "$out/" . md5_hex($file);

    # Tests load modules from their release's own folders.
    my ($release) = $file =~ m{^([^/]+)/t/};
    my @options = ( "-I" . dist_file("share/perl"), "-MCorpusLib=$modules" );
    push @options, "-MStandIns" if $stand_ins;
    push @options, "-Ilib", "-It/lib" if $release;
    return {
        log         => $log,
        output      => "$log.output",
        folder      => $release ? "$corpus/$release" : "$out/_cwd",
        command     => [ $^X, @options, "-c", "$corpus/$file" ],
        environment => { PERL_TOKEN_LOG => "$log.log", STAND_IN_SUBS => "" },
        limit       => 60,
    };
}

sub subs_to_predeclare ( $job, $printed ) {
    my %known = map +( $_ => 1 ), split / /, $job->{environment}{STAND_IN_SUBS};
    return grep !$known{$_}++, $printed =~ /Do you need to predeclare "?([\w:]+)"?\?/g;
}
