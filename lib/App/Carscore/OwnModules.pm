# Installs the CPAN modules that carscore uses into the perl that runs this module, if they are missing there. Only uses
# modules that come with perl.
# Takes the same releases as the corpus, which share/corpus/releases.txt names. It uses them, too, so its files are read
# in the same way whether they load a module from here or from the corpus.
package App::Carscore::OwnModules;
use v5.42;
use warnings FATAL => "all";
use Config;
use File::Temp 'tempdir';
use App::Carscore::Download qw( download_release unpack_archive );
use App::Carscore::Paths 'dist_file';

sub run () {
    install($_) for grep !eval "require $_", qw( Path::Tiny strictures );
    return;
}

sub install ($module) {
    my ( $sha256, $path, $release ) = find_release( $module =~ s/::/-/gr );
    my $folder = tempdir( CLEANUP => 1 );
    download_release( $path, $sha256, "$folder/release.tar.gz" );

    # Unpack only what is in the release's lib folder, without that folder.
    my @files = ( "--strip-components=2", "$release/lib" );
    unpack_archive( "$folder/release.tar.gz", $Config{installsitelib}, @files );
    return;
}

sub find_release ($distribution) {
    my $file = dist_file("share/corpus/releases.txt");
    open my $handle, "<", $file or die "$file: $!\n";
    while ( my $line = <$handle> ) {
        return ( $1, $2, $3 ) if $line =~ m{^(\w+) \s+ (\S+/(\Q$distribution\E-[\d._]+)\.tar\.gz)}x;
    }
    die "$file has no release of $distribution\n";
}
