# Downloads what carscore needs, measures the highlighters and prints the table. carscore.pl starts this script with the
# patched perl it builds, and documents the options.
use v5.42;
use warnings FATAL => "all";
use Cwd qw( abs_path getcwd );
use Digest::MD5 'md5_hex';
use Digest::SHA;
use File::Basename qw( basename dirname );
use File::Copy 'copy';
use File::Path qw( make_path remove_tree );
use FindBin '$RealBin';
use Getopt::Long;
use JSON::PP 'decode_json';
use Pod::Usage 'pod2usage';
use POSIX 'strftime';
use lib "$RealBin/lib";
use Carscore
  qw( curl_command is_arm64 keep_error_boxes_away logical_cpus read_file read_lines run_all unpack_archive write_file );

# The Node.js that runs the highlighters, with the checksums from its SHASUMS256.txt.
my $NODE_VERSION = "v24.24.0";
my %NODE_SHA256  = (
    "darwin-arm64.tar.gz" => "a729e07b7a04780eaf657544ab0a6d6c25a64a06f835cbc4caf50d9fe4126e14",
    "darwin-x64.tar.gz"   => "584e8ea7a28ae61bd74d550c23883026b6febf7c0def35588a0ff62128875272",
    "linux-arm64.tar.gz"  => "b6f6681e3560e4d61ffbcd6686e25640624276f4b6b28015647bbeee0fb9a5a8",
    "linux-x64.tar.gz"    => "dde10a3a9dc4b3a942ecd0aef322dd9ed3ad869eebe7988cfba8101efd6ea937",
    "win-arm64.zip"       => "e182bd1026a6811c5ef22d8380dcc0bbb78006f752ee911f830f9b418e0da22f",
    "win-x64.zip"         => "97cde0e6f2bfc44422cdb37ea507ca06f257b8bd70852ee532d44684e46561fc",
);

run();

sub run () {
    my ( $data, $rounds, %versions ) = ( "carscore-data", 3 );
    my $grammar       = "$RealBin/../../../syntaxes/perl.tmLanguage.json";
    my $documentation = "$RealBin/carscore.pl";
    GetOptions(
        "data=s"    => \$data,
        "grammar=s" => \$grammar,
        "rounds=i"  => \$rounds,
        "help"      => \my $help,
        map +( "$_=s" => \$versions{$_} ), qw( extension server jeff tree-sitter ),
    ) or pod2usage( -input => $documentation, -exitval => 1 );
    pod2usage( -input => $documentation, -exitval => 0, -verbose => 2, -noperldoc => 1 ) if $help;
    pod2usage( -input => $documentation, -exitval => 1 ) if @ARGV;

    $| = 1;
    my $started = time;
    $grammar = existing_path($grammar);
    $data    = existing_path($data);
    my $caravan = state_of($grammar);
    my $results = "$data/results";
    remove_tree($results);
    make_path( "$results/masks", "$results/grammars" );
    chdir $results                            or die "$results: $!\n";
    copy( $grammar, "grammars/caravan.json" ) or die "$grammar: $!\n";
    keep_error_boxes_away();
    my $corpus = "$data/corpus";
    make_path($corpus);

    step("Installing Node.js and its packages");
    my $node = install_node($data);
    local $ENV{NODE_PATH} = install_packages( $data, $node );

    step("Fetching the corpus and the highlighters");
    run_program( $^X, "$RealBin/corpus/fetch-corpus.pl", $corpus, "$data/compile" );
    my @pinned = map "--$_=$versions{$_}", grep defined $versions{$_}, sort keys %versions;
    run_program( $^X, "$RealBin/highlighters/fetch-highlighters.pl", @pinned );
    my $highlighters = decode_json( read_file("highlighters.json") );

    step("Asking perl what it reads in each file");
    make_masks($data);

    step("Collecting the semantic tokens");
    run_program(
        $^X,
        "$RealBin/highlighters/semantic-tokens.pl",
        $highlighters->{serverPath}, $corpus
    );

    step("Comparing with perl");
    my @programs = ( $node, $corpus );
    my @tokens   = "--server-tokens";
    compare( @programs, "caravan",                 "caravan.json" );
    compare( @programs, "jeff",                    "jeff.json" );
    compare( @programs, "tree-sitter-perl",        "tree-sitter-perl.wasm" );
    compare( @programs, "perl-lsp-rs",             "perl-lsp-rs.json" );
    compare( @programs, "perl-lsp-rs+sem",         "perl-lsp-rs.json", @tokens );
    compare( @programs, "perl-lsp-rs+sem-clipped", "perl-lsp-rs.json", @tokens, "--cut-functions" );

    # Time one grammar after the other, with nothing else running, because parallel runs would slow
    # each other down.
    step("Timing the highlighters");
    my @text_mate_grammars = map "grammars/$_.json", qw( perl-lsp-rs jeff caravan );
    time_grammars( $rounds, @programs, "js",          @text_mate_grammars );
    time_grammars( $rounds, @programs, "wasm",        @text_mate_grammars );
    time_grammars( $rounds, @programs, "tree-sitter", "grammars/tree-sitter-perl.wasm" );

    say "\nCaravan $caravan, perl-lsp-rs extension $highlighters->{extension}, ",
      "server $highlighters->{server}, Better Perl Syntax $highlighters->{jeff}, ",
      "tree-sitter-perl $highlighters->{treeSitter}, masks from perl $^V on $^O, ",
      time - $started, " s\n";
    run_program( $^X, "$RealBin/comparison/summarize.pl",
        "--table",
        qw( perl-lsp-rs perl-lsp-rs+sem perl-lsp-rs+sem-clipped tree-sitter-perl jeff caravan ) );
    return;
}

sub existing_path ($path) {
    die "$path doesn't exist\n" if not -e $path;
    return abs_path($path);
}

sub step ($text) { say strftime( "%H:%M:%S", localtime ), " $text" }

sub run_program (@command) {
    system { $command[0] } @command;
    die "failed: @command\n" if $?;
    return;
}

# Returns the path of the node program.
sub install_node ($data) {
    my $file   = node_file();
    my $folder = "$data/node-$NODE_VERSION-" . $file =~ s/\.(?:tar\.gz|zip)$//r;
    my $node   = $^O eq "MSWin32" ? "$folder/node.exe" : "$folder/bin/node";
    return $node if -e "$folder/unpacked";

    my $url     = "https://nodejs.org/dist/$NODE_VERSION/node-$NODE_VERSION-$file";
    my $archive = "$data/node-$file";
    output_of( curl_command( $url, $archive ) );
    my $sha256 = Digest::SHA->new(256)->addfile( $archive, "b" )->hexdigest;
    if ( $sha256 ne $NODE_SHA256{$file} ) {
        unlink $archive;
        die "$url has the checksum $sha256, not $NODE_SHA256{$file}\n";
    }

    remove_tree($folder);
    unpack_archive( $archive, $data );
    unlink $archive;
    write_file( "$folder/unpacked", "" );
    return $node;
}

sub node_file () {
    my $cpu    = is_arm64() ? "arm64" : "x64";
    my $system = { MSWin32 => "win", darwin => "darwin", linux => "linux" }->{$^O} // $^O;
    my $file   = "$system-$cpu." . ( $system eq "win" ? "zip" : "tar.gz" );
    die "there is no Node.js download for $file\n" if not $NODE_SHA256{$file};
    return $file;
}

# Returns the folder with the packages.
sub install_packages ( $data, $node ) {
    my $folder = "$data/packages-" . key_of("highlighters/package-lock.json");
    return "$folder/node_modules" if -e "$folder/installed";
    remove_old( $data, "packages" );
    make_path($folder);
    copy( "$RealBin/highlighters/$_", "$folder/$_" )
      or die "$_: $!\n"
      for qw( package.json package-lock.json );
    my @npm_folders = map dirname($node) . "/$_/npm", "node_modules", "../lib/node_modules";
    my ($npm)       = grep -e, map "$_/bin/npm-cli.js", @npm_folders;
    my $home        = getcwd();
    chdir $folder or die "$folder: $!\n";
    run_program( $node, abs_path($npm), qw( ci --no-audit --no-fund --loglevel=error ) );
    chdir $home or die "$home: $!\n";
    write_file( "$folder/installed", "" );
    return "$folder/node_modules";
}

# Returns a short checksum of files of this skill, for the names of folders whose content depends on them, so that a
# changed file leads to new content.
sub key_of (@files) { substr md5_hex( map read_file("$RealBin/$_"), @files ), 0, 8 }

sub remove_old ( $data, $name ) {
    remove_tree( glob "$data/$name-*" );
    return;
}

# Makes the masks for compare-with-masks.pl in the current folder, and a line per file in masks.txt: "ok", "ok with
# stand-ins" or "PPI", and the file. Lets the patched perl that runs this script log what it reads in each file, once
# more with stand-ins for missing modules where it can't read a file (StandIns.pm), and turns to PPI for the rest.
sub make_masks ($data) {
    my $corpus  = "$data/corpus";
    my $modules = install_modules($data);
    my $key =
      key_of( map "masks/$_", qw( token-log.patch token-logs.pl StandIns.pm CorpusLib.pm ) );
    my $logs = "$data/logs-$key-" . basename($modules);
    remove_old( $data, "logs" ) if not -e $logs;

    my @files = read_lines("$RealBin/corpus/corpus-list.txt");
    my ( $read, $unread ) = perl_masks( $corpus, $modules, "$logs/alone", \@files );
    my ( $read_with_stand_ins, $unreadable ) =
      perl_masks( $corpus, $modules, "$logs/with-stand-ins", $unread, "--stand-ins" );
    make_path("ppi-masks");
    run_script( $unreadable, "-I$RealBin/masks", "-MCorpusLib=$modules",
        "$RealBin/masks/ppi-masks.pl", $corpus, "ppi-masks" );
    run_script( $unreadable, "$RealBin/masks/ppi-to-perl-masks.pl", $corpus, "ppi-masks", "masks" );

    my @without_mask = grep !-e "masks/" . md5_hex($_), @files;
    die scalar @without_mask, " files have no mask, such as $without_mask[0]\n" if @without_mask;
    my @lines = map "ok\t$_\n", @$read;
    push @lines, map "ok with stand-ins\t$_\n", @$read_with_stand_ins;
    push @lines, map "PPI\t$_\n",               @$unreadable;
    write_file( "masks.txt", @lines );
    say "Masks: ", scalar @$read, " from perl alone, ", scalar @$read_with_stand_ins,
      " from perl with stand-ins, ", scalar @$unreadable, " from PPI";
    return;
}

# Returns the folder with the modules of the corpus.
sub install_modules ($data) {
    my $key = key_of(
        "masks/token-log.patch",
        map "corpus/$_",
        qw( releases.txt compile-modules.pl collect-modules.pl )
    );
    my $modules = "$data/modules-$key";
    return $modules if -e "$modules/installed";
    remove_old( $data, "modules" );
    run_program( $^X, "$RealBin/corpus/compile-modules.pl", "$data/compile", $modules );
    run_program( $^X, "$RealBin/corpus/collect-modules.pl", "$data/corpus",  $modules );
    write_file( "$modules/installed", "" );
    return $modules;
}

# Returns the files that perl could read, and the others.
sub perl_masks ( $corpus, $modules, $logs, $files, @options ) {
    run_script( $files, "$RealBin/masks/token-logs.pl", $corpus, $modules, $logs, @options );
    my $jobs = logical_cpus();
    my @jobs;
    for my $number ( 0 .. $jobs - 1 ) {
        write_file( "part$number", map "$files->[$_]\n", grep $_ % $jobs == $number, keys @$files );
        my @command =
          ( $^X, "$RealBin/masks/perl-masks.pl", $corpus, $logs, "masks", "part$number" );
        my %places = ( folder => ".", output => "part$number.result" );
        push @jobs, { command => \@command, %places, limit => 600 };
    }
    run_all( \@jobs, \&check_perl_masks );
    my %result = map +( ( split /\t/ )[ 1, 0 ] ), map read_lines("part$_.result"), 0 .. $jobs - 1;
    unlink "part$_", "part$_.result" for 0 .. $jobs - 1;
    return [ grep $result{$_} eq "ok", @$files ], [ grep $result{$_} ne "ok", @$files ];
}

sub check_perl_masks ( $job, $status ) {
    return if $status eq "exit 0";
    die "perl-masks.pl failed: $status\n", read_file( $job->{output} );
}

# Runs one of the Perl scripts that take a list of files.
sub run_script ( $files, @arguments ) {
    write_file( "files.txt", map "$_\n", @$files );
    run_program( $^X, @arguments, "files.txt" );
    unlink "files.txt";
    return;
}

sub compare ( $node, $corpus, $name, $grammar, @options ) {
    my @command = ( $^X, "$RealBin/comparison/compare-with-masks.pl", @options, $node, $corpus );
    write_file( "out-$name.txt", output_of( @command, "grammars/$grammar" ) );
    return;
}

sub output_of (@command) {
    open my $pipe, "-|", @command or die "$command[0]: $!\n";
    my @lines = <$pipe>;
    close $pipe or die "failed: @command\n";
    return @lines;
}

sub time_grammars ( $rounds, $node, $corpus, $engine, @grammars ) {
    my @command =
      ( $^X, "$RealBin/highlighters/time-engines.pl", "--rounds=$rounds", $node, $corpus );
    my @lines = output_of( @command, $engine, @grammars );
    print grep /^median/, @lines;
    write_file( "time-$engine.txt", @lines );
    return;
}

# Names the commit of a grammar in a git checkout, or the file elsewhere.
sub state_of ($grammar) {
    my $folder = abs_path("$RealBin/../../..");
    return $grammar if $grammar ne "$folder/syntaxes/perl.tmLanguage.json";
    my @git = ( "git", "-C", $folder );
    chomp( my $commit = join "", output_of( @git, qw( log -1 --format=%h ) ) );
    my @changes = output_of( @git, qw( status --porcelain -- main syntaxes ) );
    return @changes ? "$commit with uncommitted changes" : $commit;
}
