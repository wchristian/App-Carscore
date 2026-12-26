# Downloads and unpacks files. Only uses modules that come with perl, because OwnModules needs this one before
# any others are installed.
package App::Carscore::Download;
use v5.42;
use warnings FATAL => "all";
use Config;
use Digest::SHA;
use Exporter 'import';
use File::Path 'make_path';
use POSIX 'uname';

our @EXPORT_OK = qw( curl_command download_release is_arm64 unpack_archive );

# The second mirror also keeps the releases that their authors have deleted from CPAN.
my @MIRRORS = qw( https://www.cpan.org https://cpan.metacpan.org );

# Downloads a release from CPAN, given as its path below authors/id, and checks it against its SHA-256 checksum.
sub download_release ( $path, $sha256, $file ) {
    for my $mirror (@MIRRORS) {
        next if system curl_command( "$mirror/authors/id/$path", $file );
        my $actual = Digest::SHA->new(256)->addfile( $file, "b" )->hexdigest;
        return if $actual eq $sha256;
        unlink $file;
        die "$path from $mirror has the checksum $actual, not $sha256\n";
    }
    die "$path can't be downloaded from either mirror\n";
}

# Returns the command that downloads a file. curl does it, because perl comes without a module for HTTPS. It tries again
# after errors that may pass, with longer and longer waits, and when nothing has arrived for a minute.
sub curl_command ( $address, $file ) {
    my @options =
      qw( --silent --show-error --fail --location --compressed --retry 6 --connect-timeout 20
      --speed-limit 1 --speed-time 60 );
    return "curl", @options, "--output", $file, $address;
}

# Asks the system for its processor, because the name that perl has for its platform lacks it on macOS.
sub is_arm64 () {
    my $processor = $^O eq "MSWin32" ? $Config{archname} : ( uname() )[4];
    return $processor =~ /arm64|aarch64/i;
}

# Unpacks a .tar.gz or, on Windows, also a .zip file into a folder. More arguments go to tar.
sub unpack_archive ( $archive, $folder, @arguments ) {

    # Name Windows' own tar by its path, because Git's tar can't unpack zip files.
    my @tar = $^O eq "MSWin32" ? "$ENV{SystemRoot}/System32/tar.exe" : "tar";
    push @tar, "-xf", $archive, "-C", $folder, @arguments;
    make_path($folder);
    system { $tar[0] } @tar;
    die "failed: @tar\n" if $?;
    return;
}

1;
