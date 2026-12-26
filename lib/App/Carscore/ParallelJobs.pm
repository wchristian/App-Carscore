# Runs programs in parallel, on Windows as well, where perl has no real fork.
package App::Carscore::ParallelJobs;
use v5.42;
use strictures 2;
use Cwd 'getcwd';
use Exporter 'import';
use File::Spec;
use Path::Tiny;
use POSIX qw( WNOHANG strftime );
use Time::HiRes 'sleep';

our @EXPORT_OK = qw( keep_error_boxes_away logical_cpus run_all run_in_parts show_progress );

# Runs programs in parallel, by default one per logical CPU, and calls $on_end with the job and its status ("exit 0",
# "exit 2 signal 9", "timeout") after each. The jobs that $on_end returns run next, so it can run a job again.
# A job is a hash with the "command", the "folder" to run it in, the file for its "output", its "limit" in seconds, and
# optionally "environment" variables and a "sign_of_life", a file that it writes again and again. The limit then counts
# from the last time that it did.
sub run_all ( $jobs, $on_end, $parallel = logical_cpus() ) {
    my @waiting = @$jobs;
    my %running;

    # Kill the programs on Ctrl+C, because the terminal doesn't reach them in their own process
    # groups.
    local @SIG{qw( INT TERM )} = ( sub { kill -9, keys %running; die "interrupted\n" } ) x 2;
    while ( @waiting or %running ) {
        while ( @waiting and keys %running < $parallel ) {
            my $job = shift @waiting;
            $job->{started} = time;
            $running{ start($job) } = $job;
        }
        my $any_ended;
        for my $pid ( keys %running ) {
            my $status = status_at_end( $pid, $running{$pid} ) // next;
            $any_ended = 1;
            unshift @waiting, $on_end->( delete $running{$pid}, $status );
        }
        sleep 0.002 if not $any_ended;
    }
    return;
}

# Splits a list into parts, by default one per logical CPU, and runs a program on all of them in parallel, with the name
# of a file that has the part's lines as its last argument. Calls $on_end with that name after each.
# The options are "parallel", the number of parts; "limit", the seconds a part may take, by default 900; "restarts", how
# often it starts again after that, by default once; and "sign_of_life", the ending of the file that run_all watches.
sub run_in_parts ( $name, $list, $command, $on_end, %options ) {
    my $parallel = $options{parallel} // logical_cpus();
    my $restarts = $options{restarts} // 1;
    my $sign     = $options{sign_of_life};
    my @jobs;
    for my $number ( 0 .. $parallel - 1 ) {
        my $part = "$name-part$number";
        path($part)->spew_raw( map "$list->[$_]\n", grep $_ % $parallel == $number, keys @$list );
        push @jobs,
          {
            part    => $part,
            command => [ @$command, $part ],
            folder  => ".",
            output  => "$part.output",
            limit   => $options{limit} // 900,
            $sign ? ( sign_of_life => "$part.$sign" ) : ()
          };
    }
    run_all(
        \@jobs,
        sub ( $job, $status ) {
            return $job if $status eq "timeout" and $job->{again}++ < $restarts;
            die "@$command: $status\n", path( $job->{output} )->slurp_raw if $status ne "exit 0";
            $on_end->( $job->{part} );
            unlink $job->{part}, $job->{output};
            return;
        },
        $parallel
    );
    return;
}

sub logical_cpus () {
    state $count = $^O eq "MSWin32" ? $ENV{NUMBER_OF_PROCESSORS} : `getconf _NPROCESSORS_ONLN` + 0;
    return $count || 1;
}

# Starts a job with nothing to read, and returns its process id. On Windows, fork would only make a thread, so this
# uses "system 1" there, which starts a process.
sub start ($job) {
    local @ENV{ keys $job->{environment}->%* } = values $job->{environment}->%*;
    my @command = $job->{command}->@*;
    if ( $^O ne "MSWin32" ) {
        my $pid = fork // die "can't fork: $!\n";
        return $pid if $pid;

        # Make a process group, so that a timeout can kill the programs that this one starts, too.
        setpgrp;
        redirect( $job->{output} );
        chdir $job->{folder}          or die "$job->{folder}: $!\n";
        exec { $command[0] } @command or die "$command[0]: $!\n";
    }
    my $home = getcwd();
    open my $stdout, ">&", \*STDOUT or die $!;
    open my $stderr, ">&", \*STDERR or die $!;
    open my $stdin,  "<&", \*STDIN  or die $!;
    redirect( $job->{output} );
    chdir $job->{folder} or die "$job->{folder}: $!\n";
    my $pid = system 1, @command;
    chdir $home or die "$home: $!\n";
    open STDOUT, ">&", $stdout or die $!;
    open STDERR, ">&", $stderr or die $!;
    open STDIN,  "<&", $stdin  or die $!;
    return $pid;
}

sub redirect ($output) {
    open STDIN,  "<",  File::Spec->devnull or die $!;
    open STDOUT, ">",  $output             or die "$output: $!\n";
    open STDERR, ">&", \*STDOUT            or die $!;
    return;
}

# Returns nothing while the process still runs within its limit.
sub status_at_end ( $pid, $job ) {
    if ( waitpid( $pid, WNOHANG ) > 0 ) {
        my ( $exit, $signal ) = ( $? >> 8, $? & 127 );
        return $signal ? "exit $exit signal $signal" : "exit $exit";
    }
    return if time - $job->{started} < $job->{limit};
    my $sign_of_life = $job->{sign_of_life} && ( stat $job->{sign_of_life} )[9];
    if ( $sign_of_life and time - $sign_of_life < $job->{limit} ) {
        $job->{started} = $sign_of_life;
        return;
    }

    # The minus kills the whole process group, or on Windows the process and all that it started.
    kill -9, $pid;
    waitpid $pid, 0;
    return "timeout";
}

sub show_progress ( $done, $all, $started, $things ) {
    my $left = ( time - $started ) / $done * ( $all - $done );
    my $end  = strftime "%H:%M", localtime time + $left;
    my $text = "%d of %d %s, about %d min left, done around %s";
    say sprintf $text, $done, $all, $things, $left / 60 + 0.99, $end;
    return;
}

# On Windows, keeps a DLL that fails to load, or a crash, from opening a dialog box, in this process and all that it
# starts.
sub keep_error_boxes_away () {
    return if $^O ne "MSWin32";
    require Win32API::File;
    Win32API::File::SetErrorMode(0x8003);
    return;
}

1;
