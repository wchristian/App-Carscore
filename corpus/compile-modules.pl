# Compiles the CPAN releases in a folder, and copies what they'd install into a library folder. carscore does this with
# the releases that releases.txt marks with "compile": without their compiled or generated parts, perl couldn't load
# them, and with them hundreds of files in the corpus that use them.
# Usage: compile-modules.pl <folder of unpacked releases> <library folder>
use v5.42;
use warnings FATAL => "all";
use Config;
use Cwd 'abs_path';
use File::Basename qw( basename dirname );
use File::Copy 'copy';
use File::Find 'find';
use File::Path 'make_path';
use FindBin '$RealBin';
use lib "$RealBin/../lib";
use Carscore qw( logical_cpus read_file run_all );

run(@ARGV);

sub run ( $releases, $library ) {
    make_path($library);
    $_ = abs_path($_) for $releases, $library;

    # Windows perls look for the pl2bat program in PATH.
    local $ENV{PATH}                = join $Config{path_sep}, dirname($^X), $ENV{PATH};
    local $ENV{PERL_MM_USE_DEFAULT} = 1;
    my @make = make_command();

    my @folders   = grep -d, glob "$releases/*";
    my @jobs      = map job_for( $_, $^X, "-I.", "Makefile.PL" ), @folders;
    my $make_next = sub ( $job, $status ) {
        fail($job) if $status ne "exit 0" or not -e "$job->{folder}/Makefile";
        return     if $job->{is_make};
        return +{ job_for( $job->{folder}, @make )->%*, is_make => 1 };
    };
    run_all( \@jobs, $make_next );
    copy_all( "$_/blib/lib", $library ), copy_all( "$_/blib/arch", $library ) for @folders;
    say "Compiled ", join ", ", map basename($_), @folders;
    return;
}

# The compiler for Windows may come with a make of another name than the one that perl was built with.
sub make_command () {
    return "nmake" if $Config{make} eq "nmake";
    return $Config{make}, "-j" . logical_cpus() if $^O ne "MSWin32";
    for my $name (qw( gmake mingw32-make make )) {
        return $name, "-j" . logical_cpus() if grep -e "$_/$name.exe", split /;/, $ENV{PATH};
    }
    die "there is no gmake, mingw32-make or make in PATH\n";
}

sub job_for ( $folder, @command ) {
    my $output = "$folder/compile.log";
    return { folder => $folder, command => \@command, output => $output, limit => 600 };
}

sub fail ($job) {
    my @printed = split /^/, read_file( $job->{output} );
    die "$job->{folder} doesn't compile:\n", @printed > 20 ? @printed[ -20 .. -1 ] : @printed;
}

sub copy_all ( $from, $to ) {
    return if not -d $from;
    my $copy_file = sub {
        return if -d or basename($_) eq ".exists";
        my $target = $to . substr $_, length $from;
        make_path( dirname($target) );
        unlink $target;    # installed files are read-only
        copy( $_, $target ) or die "$target: $!\n";
    };
    find( { no_chdir => 1, wanted => $copy_file }, $from );
    return;
}
