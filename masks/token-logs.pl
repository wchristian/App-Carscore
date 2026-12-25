# Lets the patched perl that runs this script read a list of Perl files with -c, one process per logical CPU, and keeps
# for each file its token log as <out folder>/<name>.log and what perl printed as <name>.status, where <name> is the MD5
# of the file's name in the list. perl-masks.pl turns them into masks. A rerun skips files that have a status,
# except for those in risky-code.
# Compiling a file runs its BEGIN blocks and loads its modules, so only use it on code you'd run anyway.
# Usage: token-logs.pl <corpus folder> <folder with the corpus's modules> <out folder> [--stand-ins] <list of files>
# With --stand-ins, StandIns.pm gives the files empty stand-ins for the modules they lack. When perl then asks whether
# subs should be predeclared, it runs again with these subs, up to 5 times.
use v5.42;
use warnings FATAL => "all";
use Cwd 'abs_path';
use Digest::MD5 'md5_hex';
use File::Path 'make_path';
use FindBin '$RealBin';
use Getopt::Long;
use lib "$RealBin/../lib";
use Carscore qw( keep_error_boxes_away read_file read_lines run_all show_progress write_file );

run();

sub run () {
    GetOptions( "stand-ins" => \my $stand_ins ) or exit 1;
    my ( $corpus, $modules, $out, $list ) = @ARGV;
    make_path("$out/_cwd");
    $_ = abs_path($_) for $corpus, $modules, $out;

    # Read the files in risky-code every time, because they get edited, unlike releases on CPAN.
    my @files = grep { m{^risky-code/} or !-e "$out/" . md5_hex($_) . ".status" } read_lines($list);
    my @jobs  = map job_for( $_, $corpus, $modules, $out, $stand_ins ), @files;

    # Remove old logs, such as those of an interrupted run, because the patched perl never
    # overwrites one.
    unlink "$_->{log}.log" for @jobs;
    keep_error_boxes_away();

    my ( $done, $started ) = ( 0, time );
    say scalar @jobs, " files to compile";
    run_all(
        \@jobs,
        sub ( $job, $status ) {
            my $printed = read_file( $job->{output} );
            my @subs    = $stand_ins ? subs_to_predeclare( $job, $printed ) : ();
            if ( @subs and $job->{runs}++ < 5 ) {
                $job->{environment}{STAND_IN_SUBS} .= " @subs";
                unlink "$job->{log}.log";
                return $job;
            }
            write_file( "$job->{log}.status", "$status\n", $printed );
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
    my @options = ( "-I$RealBin", "-MCorpusLib=$modules" );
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
