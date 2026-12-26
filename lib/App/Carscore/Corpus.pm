# Puts the files of carscore's corpus into a folder: lets Corpus::Release download and unpack the CPAN releases that
# releases.txt names, and copies the files in risky-code, which don't come from CPAN, next to them. The whole releases
# that releases.txt marks with "compile" go into a second folder, for Corpus::Compile.
# A rerun only fetches releases that weren't unpacked yet or lack a file of the corpus.
# Arguments of run: <corpus folder> <folder for releases to compile>
package App::Carscore::Corpus;
use v5.42;
use strictures 2;
use Path::Tiny;
use App::Carscore::ParallelJobs qw( run_all show_progress );
use App::Carscore::Paths qw( dist_file module_command );

sub run ( $corpus, $to_compile ) {
    $| = 1;
    path($_)->mkdir for "$corpus/risky-code", "$corpus/_downloads", $to_compile;
    $_->copy("$corpus/risky-code") for path( dist_file("share/corpus/risky-code") )->children;

    my @releases = map release_in($_),
      path( dist_file("share/corpus/releases.txt") )->lines( { chomp => 1 } );
    remove_others( $_, map $_->{name}, @releases ) for $corpus, $to_compile;

    # A release that was fetched before lacks the files that corpus-list.txt names since then.
    my @files      = path( dist_file("share/corpus/corpus-list.txt") )->lines( { chomp => 1 } );
    my %incomplete = map +( s{/.*}{}r => 1 ), grep !-e "$corpus/$_", @files;
    my @missing    = grep {
        my $folder = $_->{compile} ? $to_compile : $corpus;
        $incomplete{ $_->{name} } or !-e "$folder/$_->{name}/.unpacked"
    } @releases;
    fetch( $corpus, $to_compile, @missing );
    path("$corpus/_downloads")->remove_tree( { safe => 0 } );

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
    for my $release ( path($folder)->children ) {
        next if $is_wanted{ $release->basename } or not -e "$release/.unpacked";
        $release->remove_tree( { safe => 0 } );
    }
    return;
}

sub fetch ( $corpus, $to_compile, @releases ) {
    my ( $done, $started ) = ( 0, time );
    my $on_end = sub ( $job, $status ) {
        die "$job->{name}: $status\n", path( $job->{output} )->slurp_raw if $status ne "exit 0";
        $done++;
        show_progress( $done, scalar @releases, $started, "releases" ) if $done % 100 == 0;
        return;
    };
    my @jobs;
    for my $release (@releases) {
        my ( $name, @wanted ) = $release->@{qw( name sha256 path )};
        my @command = module_command( "App::Carscore::Corpus::Release", @wanted, "$corpus/$name" );
        push @command, "$to_compile/$name" if $release->{compile};
        my $output = "$corpus/_downloads/$name.log";
        push @jobs,
          { name => $name, command => \@command, folder => ".", output => $output, limit => 1200 };
    }

    # Use only 8 connections, because CPAN's servers are shared.
    run_all( \@jobs, $on_end, 8 );
    return;
}
