# Collects the modules of the corpus in one folder, laid out as perl looks for them, so that the files of the corpus find
# the modules they use. Leaves out perl's own release, because the perl that reads the corpus has its own modules, and
# files that the folder already has, such as compiled modules.
# Usage: collect-modules.pl <corpus folder> <library folder>
use v5.42;
use warnings FATAL => "all";
use File::Basename 'dirname';
use File::Copy 'copy';
use File::Find 'find';
use File::Path 'make_path';
use FindBin '$RealBin';
use lib "$RealBin/../lib";
use version;
use Carscore 'read_file';

run(@ARGV);

sub run ( $corpus, $library ) {
    opendir my $handle, $corpus or die "$corpus: $!\n";
    my @releases = grep !/^(?:\.|perl-5|risky-code$)/, readdir $handle;
    add_release( "$corpus/$_", $library ) for newest_first(@releases);
    return;
}

# The corpus has some distributions in two versions, and their modules only work together with those of the same version.
sub newest_first (@releases) {
    my %version = map +( $_ => version->parse( /-v?(\d[\d.]*\d|\d)$/ ? $1 : 0 ) ), @releases;
    return sort { $version{$b} <=> $version{$a} or $a cmp $b } @releases;
}

sub add_release ( $release, $library ) {
    my @files;
    my $add_file = sub { push @files, substr $_, 1 + length $release if -f };
    find( { no_chdir => 1, wanted => $add_file }, $release );
    for my $file ( grep !m{^t/}, sort @files ) {
        my $name   = name_in_library( $release, $file ) // next;
        my $target = "$library/$name";
        next if -e $target;
        make_path( dirname($target) );
        copy( "$release/$file", $target ) or die "$target: $!\n";
    }
    return;
}

# Some old releases have their modules outside of a lib folder, and only the package says where they belong.
sub name_in_library ( $release, $file ) {
    return $1 if $file =~ m{^lib/(.+)$};
    return    if $file !~ /\.pm$/;
    my ($package) = read_file("$release/$file") =~ /^\s*package\s+([\w:]+)/m or return;
    my $name = $package =~ s{::}{/}gr . ".pm";
    return $file =~ m{(?:^|/)\Q@{[ $name =~ s{.*/}{}r ]}\E$} ? $name : undef;
}
