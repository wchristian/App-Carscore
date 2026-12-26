# Builds the perl that logs how it reads code, with share/perl/token-log.patch, and gives it the modules that carscore
# uses. That takes a few minutes and happens once per data folder.
# Has to work on old perls and on ones with few modules, because bin/carscore uses it, so it does without signatures,
# strictures and Path::Tiny.
package App::Carscore::PerlBuild;
use 5.022;
use strict;
use warnings;
use App::Carscore::Paths qw( dist_file module_command system_path );
use Config;
use Cwd 'getcwd';
use Exporter 'import';
use File::Basename 'dirname';
use File::Path 'remove_tree';

our @EXPORT_OK = qw( fail folder_of patched_perl );

my $PERL_VERSION = "v5.42.3";

# Includes the perls of Git for Windows and Cygwin, which build and start the same Windows programs.
my $ON_WINDOWS = $^O =~ /^(?:MSWin32|cygwin|msys)$/;

# Returns the path of the perl program.
sub patched_perl {
    my ($data) = @_;

    # The folder's name has the patch's checksum, so that a changed patch leads to a new build.
    my $patch = dist_file("share/perl/token-log.patch");
    my $perl  = "$data/perl-" . substr `git hash-object "$patch"`, 0, 8;
    build_perl( $data, $patch, $perl ) if not is_built($perl);
    my ( undef, @install ) = module_command("App::Carscore::OwnModules");
    system "$perl/bin/perl", @install and fail("carscore's modules can't be installed");
    return "$perl/bin/perl";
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

# Returns the first folder in PATH that has the program.
sub folder_of {
    my ($program) = @_;
    my $file      = $ON_WINDOWS ? "$program.exe" : $program;
    my ($folder)  = grep { -x "$_/$file" and not -d "$_/$file" } split /\Q$Config{path_sep}\E/,
      $ENV{PATH};
    return $folder;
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

1;
