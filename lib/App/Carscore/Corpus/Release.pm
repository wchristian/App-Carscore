# Downloads a CPAN release, checks it against its checksum, and unpacks the files that the corpus needs from it: those
# that corpus-list.txt names, as <release>/<path in the release>, and everything in its lib folder and its other
# modules, because the listed files use them. Unpacks all of it into a second folder if there is one.
# Arguments of run: <SHA-256 checksum> <path below authors/id> <release folder> [<folder for the whole release>]
package App::Carscore::Corpus::Release;
use v5.42;
use strictures 2;
use Archive::Tar;
use IO::Uncompress::Gunzip qw( gunzip $GunzipError );
use Path::Tiny;
use App::Carscore::Download 'download_release';
use App::Carscore::Paths 'dist_file';

sub run ( $sha256, $path, $folder, $whole_folder = undef ) {
    my $tarball = "$folder.download";
    download_release( $path, $sha256, $tarball );
    gunzip( $tarball, \my $tar ) or die "$path: $GunzipError\n";
    unlink $tarball;
    open my $handle, "<:raw", \$tar or die "$path: $!\n";
    my $archive = Archive::Tar->new($handle) or die "$path: ", Archive::Tar->error, "\n";

    # Leave out the top folder, because it isn't always named after the release.
    my %files = map +( $_->full_path =~ s{^(?:\./)?[^/]+/}{}r => $_ ), grep $_->is_file,
      $archive->get_files;
    my $name   = path($folder)->basename;
    my %listed = map +( $_ => 1 ), map m{^\Q$name\E/(.+)$},
      path( dist_file("share/corpus/corpus-list.txt") )->lines( { chomp => 1 } );
    unpack_into( $folder, \%files, grep +( $listed{$_} or is_module( $name, $_ ) ), keys %files );
    unpack_into( $whole_folder, \%files, keys %files ) if $whole_folder;
    return;
}

# perl's own modules are left out, because the perl that reads the corpus has its own.
sub is_module ( $release, $file ) {
    return   if $release =~ /^perl-5/;
    return 1 if $file    =~ m{^lib/};
    return ( $file =~ /\.pm$/ and $file !~ m{^(?:t|xt|inc|examples?|eg)/} );
}

sub unpack_into ( $folder, $files, @names ) {
    path($folder)->mkdir;
    for my $name (@names) {
        die "$name leads out of the release's folder\n" if $name =~ m{(?:^|/)\.\.(?:/|$)};
        my $target = path( $folder, $name );
        $target->parent->mkdir;
        $target->spew_raw( $files->{$name}->get_content );
    }
    path("$folder/.unpacked")->touch;
    return;
}
