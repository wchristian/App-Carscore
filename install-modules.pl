# Installs the CPAN modules that carscore's scripts use into the perl that runs this script, if they are missing there.
# carscore.pl starts it before the other scripts. Only uses modules that come with perl.
# Takes the same releases as the corpus, which corpus/releases.txt names. It uses them, too, so its files are read in
# the same way whether they load a module from here or from the corpus.
# Usage: install-modules.pl
use v5.42;
use warnings FATAL => "all";
use Config;
use File::Temp 'tempdir';
use FindBin '$RealBin';
use lib "$RealBin/lib";
use Download qw( download_release unpack_archive );

for my $module (qw( Path::Tiny strictures )) {
    next if eval "require $module";
    my ( $sha256, $path, $release ) = find_release( $module =~ s/::/-/gr );
    my $folder = tempdir( CLEANUP => 1 );
    download_release( $path, $sha256, "$folder/release.tar.gz" );

    # Unpack only what is in the release's lib folder, without that folder.
    my @files = ( "--strip-components=2", "$release/lib" );
    unpack_archive( "$folder/release.tar.gz", $Config{installsitelib}, @files );
}

sub find_release ($distribution) {
    my $file = "$RealBin/corpus/releases.txt";
    open my $handle, "<", $file or die "$file: $!\n";
    while ( my $line = <$handle> ) {
        return ( $1, $2, $3 ) if $line =~ m{^(\w+) \s+ (\S+/(\Q$distribution\E-[\d._]+)\.tar\.gz)}x;
    }
    die "$file has no release of $distribution\n";
}
