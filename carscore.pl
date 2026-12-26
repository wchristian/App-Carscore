# Starts carscore on whatever perl there is, such as the one that Git for Windows brings: builds a perl that logs how it
# reads code (masks/token-log.patch), which takes a few minutes and happens once, and lets that perl run
# compute-table.pl, which does everything else.
# This script has to work on old perls and on ones with few modules, so it does without signatures, strictures and
# Path::Tiny.
use 5.022;
use strict;
use warnings;
use Config;
use Cwd qw( abs_path getcwd );
use File::Basename 'dirname';
use File::Path qw( make_path remove_tree );
use FindBin '$RealBin';
use Getopt::Long 'GetOptionsFromArray';

=head1 NAME

carscore.pl - computes the table of disagreements with perl for perl-lsp-rs, tree-sitter-perl, Better Perl Syntax and
Caravan

=head1 SYNOPSIS

  perl carscore.pl [--data=<folder>] [--grammar=<file>] [--rounds=<number>]
                   [--extension=<version>] [--server=<version>] [--jeff=<version>] [--tree-sitter=<version>]

=head1 DESCRIPTION

Measures, on the files in F<corpus/corpus-list.txt>, how often each highlighter colours something differently from what
perl reads there, and how long it takes, and prints the result as a tab-separated table. Each mistake counts once,
however many lines with the same text have it in the same place. perl-lsp-rs has three columns: its grammar alone, with
its semantic tokens, and with those tokens cut as a fix for EffortlessMetrics/perl-lsp#10191 would cut them.

Needs only git, curl, an internet connection and a C compiler with its make, and runs on Linux, macOS and Windows.

B<This runs code from CPAN>, because perl has to compile each file of the corpus, which runs its C<BEGIN> blocks and
loads the modules it uses.

=head1 OPTIONS

=over

=item --data=<folder>

Where everything goes that carscore downloads, builds and measures, by default F<carscore-data> in the current folder.
Later runs with the same folder reuse what doesn't change, such as perl and the corpus. The results of the last run are
in its F<results> folder.

=item --grammar=<file>

A Caravan grammar to measure instead of F<syntaxes/perl.tmLanguage.json> in this checkout.

=item --rounds=<number>

How often to time each grammar, by default 3. The table shows the fastest round.

=item --extension=<version>, --server=<version>, --jeff=<version>, --tree-sitter=<version>

The versions of the perl-lsp-rs extension, its server, Better Perl Syntax and tree-sitter-perl, such as 0.17.0. By
default, each is the latest one.

=back

=cut

my $PERL_VERSION = "v5.42.3";

# Includes the perls of Git for Windows and Cygwin, which build and start the same Windows programs.
my $ON_WINDOWS = $^O =~ /^(?:MSWin32|cygwin|msys)$/;

run(@ARGV);

sub run {
    my (@arguments) = @_;
    $| = 1;

    # Settings of another perl would lead the new one to modules that weren't made for it.
    delete @ENV{qw( PERL5LIB PERL5OPT PERL_MM_OPT PERL_MB_OPT PERL_LOCAL_LIB_ROOT )};
    keep_unix_tools_out_of_path() if $ON_WINDOWS;
    for my $program (qw( git curl )) { fail("$program is missing") if not folder_of($program) }

    my $data = data_folder(@arguments);
    fail(   "perl can't be built in a folder with a space in its name,"
          . " so choose another one with --data=<folder>: $data" )
      if $data =~ / /;

    # The folder's name has the patch's checksum, so that a changed patch leads to a new build.
    my $skill = system_path($RealBin);
    my $patch = "$skill/masks/token-log.patch";
    my $perl  = "$data/perl-" . substr `git hash-object "$patch"`, 0, 8;
    build_perl( $data, $patch, $perl ) if not is_built($perl);
    system "$perl/bin/perl", "$skill/install-modules.pl"
      and fail("the modules for carscore's scripts can't be installed");

    # Wait for the program instead of replacing this one with it, because on Windows, exec returns
    # to the prompt early.
    system "$perl/bin/perl", "$skill/compute-table.pl", @arguments, "--data=$data";
    exit( $? >> 8 || 1 ) if $?;
    return;
}

# make would run its commands with sh instead of cmd if it found one in PATH, and the "link" of Git's Unix tools would
# hide the linker of Microsoft's compiler.
sub keep_unix_tools_out_of_path {
    my $separator = $Config{path_sep};
    $ENV{PATH} = join $separator, grep { !-e "$_/sh.exe" } split /\Q$separator\E/, $ENV{PATH};
    return;
}

# Returns the first folder in PATH that has the program.
sub folder_of {
    my ($program) = @_;
    my $file      = $ON_WINDOWS ? "$program.exe" : $program;
    my ($folder)  = grep { -x "$_/$file" and not -d "$_/$file" } split /\Q$Config{path_sep}\E/,
      $ENV{PATH};
    return $folder;
}

# Leaves checking the other options to compute-table.pl.
sub data_folder {
    my (@arguments) = @_;
    my $data = "carscore-data";
    Getopt::Long::Configure("pass_through");
    GetOptionsFromArray( \@arguments, "data=s" => \$data );
    make_path($data);
    return system_path( abs_path($data) );
}

# Returns the path as the programs of the system write it, with slashes: D:/perl instead of /d/perl in Git's perl.
sub system_path {
    my ($path) = @_;
    $path = Cygwin::posix_to_win_path( $path, 1 ) if $^O =~ /^(?:cygwin|msys)$/;
    $path =~ tr{\\}{/} if $ON_WINDOWS;
    return $path;
}

# Except on Windows, a perl only finds its modules where it was installed, so it has to be built again when the data
# folder was moved.
sub is_built {
    my ($perl) = @_;
    open my $marker, "<", "$perl/built" or return;
    return ( $ON_WINDOWS or ( <$marker> || "" ) eq $perl );
}

sub build_perl {
    my ( $data, $patch, $perl ) = @_;
    my ( $source, $log ) = ( "$data/perl-source", "$data/perl-build.log" );
    my @commands = $ON_WINDOWS ? windows_build($perl) : unix_build($perl);
    remove_tree( $source, $perl );
    say "Building perl $PERL_VERSION with token-log.patch in $source,"
      . " which takes a few minutes. Its log is $log.";

    my @clone    = qw( git -c advice.detachedHead=false clone -c core.autocrlf=false --depth 1 );
    my $home     = getcwd();
    my $is_built = with_output_in(
        $log,
        sub {
            my $repository = "https://github.com/Perl/perl5";
            return if system @clone, "--branch", $PERL_VERSION, $repository, $source;
            return if system "git", "-C", $source, "apply", $patch;
            chdir( $ON_WINDOWS ? "$source/win32" : $source ) or return;
            for my $command (@commands) { return if system @{$command} }
            return 1;
        }
    );
    chdir $home or fail("$home: $!");
    if ( not $is_built ) {
        print STDERR last_lines( $log, 20 );
        fail("perl can't be built, see $log");
    }
    remove_tree($source);
    open my $marker, ">", "$perl/built" or fail("$perl/built: $!");
    print $marker $perl;
    return;
}

sub unix_build {
    my ($perl) = @_;
    my $compiler = $ENV{CC} || "cc";
    chomp( my $cpus = `getconf _NPROCESSORS_ONLN` );
    return [
        "./Configure",    "-des",
        "-Dprefix=$perl", "-Dcc=$compiler",
        qw( -Dman1dir=none -Dman3dir=none )
      ],
      [ "make", "-j$cpus" ], [qw( make install )];
}

# Uses Microsoft's compiler in a developer command prompt of Visual Studio, where cl is in PATH, and gcc elsewhere.
sub windows_build {
    my ($perl) = @_;
    my @make = folder_of("cl") ? microsoft_make() : gcc_make();
    push @make, "INST_TOP=" . backslashed($perl);
    return [ @make, "all" ], [ @make, "installbare" ];
}

sub microsoft_make {

    # Lets cmd find programs in the current folder, because the makefile starts miniperl that way.
    delete $ENV{NoDefaultCurrentDirectoryInExePath};
    my ($version) = ( $ENV{VCToolsVersion} || "" ) =~ /^14\.([012])/;
    return "nmake", "CCTYPE=MSVC14" . ( $version // 3 );
}

sub gcc_make {
    my $folder = folder_of("gcc") or fail("neither gcc nor cl is in PATH");
    my ($make) = grep { -e "$folder/$_.exe" } qw( gmake mingw32-make make )
      or fail("there is no make next to gcc in $folder");
    my $home = dirname( system_path($folder) );
    return system_path("$folder/$make.exe"), "-j$ENV{NUMBER_OF_PROCESSORS}",
      "CCHOME=" . backslashed($home);
}

sub backslashed {
    my ($path) = @_;
    $path =~ tr{/}{\\};
    return $path;
}

# Runs the code with everything that it and its programs print going into a file, and returns its result.
sub with_output_in {
    my ( $file, $code ) = @_;
    open my $stdout, ">&", \*STDOUT or fail("can't copy STDOUT: $!");
    open my $stderr, ">&", \*STDERR or fail("can't copy STDERR: $!");
    open STDOUT,     ">",  $file    or fail("$file: $!");
    open STDERR,     ">&", \*STDOUT or fail("can't redirect STDERR: $!");
    my $result = $code->();
    open STDOUT, ">&", $stdout or fail("can't restore STDOUT: $!");
    open STDERR, ">&", $stderr or fail("can't restore STDERR: $!");
    return $result;
}

sub last_lines {
    my ( $file, $count ) = @_;
    open my $handle, "<", $file or fail("$file: $!");
    my @lines = <$handle>;
    return @lines > $count ? @lines[ -$count .. -1 ] : @lines;
}

sub fail {
    my ($message) = @_;
    print STDERR "carscore: $message\n";
    exit 1;
}
