# Puts the files of carscore's corpus into a folder: lets fetch-release.pl download and unpack the CPAN releases that
# releases.txt names, and copies the files in risky-code, which don't come from CPAN, next to them. The whole releases
# that releases.txt marks with "compile" go into a second folder, for compile-modules.pl.
# A rerun only fetches releases that weren't unpacked yet or lack a file of the corpus.
# Usage: fetch-corpus.pl <corpus folder> <folder for releases to compile>
use v5.42;
use warnings FATAL => "all";
use File::Copy 'copy';
use File::Glob 'bsd_glob';
use File::Path qw( make_path remove_tree );
use FindBin '$RealBin';
use lib "$RealBin/../lib";
use Carscore qw( read_file read_lines run_all show_progress );

run(@ARGV);

sub run ( $corpus, $to_compile ) {
    $| = 1;
    make_path( "$corpus/risky-code", "$corpus/_downloads", $to_compile );

    # Use bsd_glob, because glob splits paths at spaces.
    for my $file ( bsd_glob("$RealBin/risky-code/*") ) {
        copy( $file, "$corpus/risky-code/" ) or die "$file: $!\n";
    }

    my @releases = map release_in($_), read_lines("$RealBin/releases.txt");
    remove_others( $_, map $_->{name}, @releases ) for $corpus, $to_compile;

    # A release that was fetched before lacks the files that corpus-list.txt names since then.
    my @files      = read_lines("$RealBin/corpus-list.txt");
    my %incomplete = map +( s{/.*}{}r => 1 ), grep !-e "$corpus/$_", @files;
    my @missing    = grep {
        my $folder = $_->{compile} ? $to_compile : $corpus;
        $incomplete{ $_->{name} } or !-e "$folder/$_->{name}/.unpacked"
    } @releases;
    fetch( $corpus, $to_compile, @missing );
    remove_tree("$corpus/_downloads");

    my @absent = grep !-e "$corpus/$_", @files;
    die scalar @absent, " files are still missing, such as $absent[0]\n" if @absent;
    say "The corpus is complete: ", scalar @files, " files, ", scalar @missing, " releases fetched";
    return;
}

sub release_in ($line) {
    my ( $sha256, $path, $compile ) = split " ", $line;
    return {
        sha256  => $sha256,
        path    => $path,
        compile => $compile,
        name    => $path =~ s{.*/|\.(?:tar\.gz|tgz)$}{}gr
    };
}

# Removes releases that an earlier releases.txt named, because their modules could be taken for the current ones.
sub remove_others ( $folder, @names ) {
    my %is_wanted = map +( $_ => 1 ), @names;
    remove_tree(
        map s{/\.unpacked$}{}r,
        grep !$is_wanted{ ( split m{/} )[-2] },
        glob "$folder/*/.unpacked"
    );
    return;
}

sub fetch ( $corpus, $to_compile, @releases ) {
    my ( $done, $started ) = ( 0, time );
    my $on_end = sub ( $job, $status ) {
        die "$job->{name}: $status\n", read_file( $job->{output} ) if $status ne "exit 0";
        $done++;
        show_progress( $done, scalar @releases, $started, "releases" ) if $done % 100 == 0;
        return;
    };
    my @jobs;
    for my $release (@releases) {
        my ( $name, @wanted ) = $release->@{qw( name sha256 path )};
        my @command = ( $^X, "$RealBin/fetch-release.pl", @wanted, "$corpus/$name" );
        push @command, "$to_compile/$name" if $release->{compile};
        my $output = "$corpus/_downloads/$name.log";
        push @jobs,
          { name => $name, command => \@command, folder => ".", output => $output, limit => 1200 };
    }

    # Use only 8 connections, because CPAN's servers are shared.
    run_all( \@jobs, $on_end, 8 );
    return;
}
