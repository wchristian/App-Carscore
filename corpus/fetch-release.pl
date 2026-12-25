# Downloads a CPAN release, checks it against its checksum, and unpacks the files that the corpus needs from it: those
# that corpus-list.txt names, as <release>/<path in the release>, and everything in its lib folder and its other
# modules, because the listed files use them. Unpacks all of it into a second folder if there is one.
# Usage: fetch-release.pl <SHA-256 checksum> <path below authors/id> <release folder> [<folder for the whole release>]
use v5.42;
use warnings FATAL => "all";
use Archive::Tar;
use Digest::SHA 'sha256_hex';
use File::Basename qw( basename dirname );
use File::Path 'make_path';
use FindBin '$RealBin';
use IO::Uncompress::Gunzip qw( gunzip $GunzipError );
use lib "$RealBin/../lib";
use Carscore qw( curl_command read_file read_lines write_file );

# The second mirror also keeps the releases that their authors have deleted from CPAN.
my @MIRRORS = qw( https://www.cpan.org https://cpan.metacpan.org );

run(@ARGV);

sub run ( $sha256, $path, $folder, $whole_folder = undef ) {
    my $tarball = download( $path, $sha256, "$folder.download" );
    gunzip( \$tarball, \my $tar ) or die "$path: $GunzipError\n";
    open my $handle, "<:raw", \$tar or die "$path: $!\n";
    my $archive = Archive::Tar->new($handle) or die "$path: ", Archive::Tar->error, "\n";

    # Leave out the top folder, because it isn't always named after the release.
    my %files = map +( $_->full_path =~ s{^(?:\./)?[^/]+/}{}r => $_ ), grep $_->is_file,
      $archive->get_files;
    my $name   = basename($folder);
    my %listed = map +( $_ => 1 ), map m{^\Q$name\E/(.+)$}, read_lines("$RealBin/corpus-list.txt");
    unpack_into( $folder, \%files, grep +( $listed{$_} or is_module( $name, $_ ) ), keys %files );
    unpack_into( $whole_folder, \%files, keys %files ) if $whole_folder;
    return;
}

sub download ( $path, $sha256, $file ) {
    for my $mirror (@MIRRORS) {
        next if system curl_command( "$mirror/authors/id/$path", $file );
        my $content = read_file($file);
        unlink $file;
        my $actual = sha256_hex($content);
        die "$path from $mirror has the checksum $actual, not $sha256\n" if $actual ne $sha256;
        return $content;
    }
    die "$path can't be downloaded from either mirror\n";
}

# perl's own modules are left out, because the perl that reads the corpus has its own.
sub is_module ( $release, $file ) {
    return   if $release =~ /^perl-5/;
    return 1 if $file    =~ m{^lib/};
    return ( $file =~ /\.pm$/ and $file !~ m{^(?:t|xt|inc|examples?|eg)/} );
}

sub unpack_into ( $folder, $files, @names ) {
    make_path($folder);
    for my $name (@names) {
        die "$name leads out of the release's folder\n" if $name =~ m{(?:^|/)\.\.(?:/|$)};
        make_path( dirname("$folder/$name") );
        write_file( "$folder/$name", $files->{$name}->get_content );
    }
    write_file( "$folder/.unpacked", "" );
    return;
}
