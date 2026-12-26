# Downloads what carscore needs, measures the highlighters and prints the table, or runs one of carscore's other
# commands. bin/carscore runs this module with the patched perl, and documents the commands and options.
package App::Carscore;
use v5.42;
use strictures 2;
use Cwd 'getcwd';
use Digest::MD5 'md5_hex';
use Digest::SHA;
use Getopt::Long 'GetOptionsFromArray';
use JSON::PP 'decode_json';
use Pod::Usage 'pod2usage';
use POSIX 'strftime';
use Path::Tiny;
use App::Carscore::Download qw( curl_command is_arm64 unpack_archive );
use App::Carscore::ParallelJobs qw( keep_error_boxes_away logical_cpus run_all );
use App::Carscore::Paths qw( dist_file module_command );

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

# The modules of the other commands, and which paths they take before the arguments of the command.
my %COMMANDS = (
    "mistakes"      => [ "App::Carscore::Mistakes", "node", "corpus" ],
    "summary"       => ["App::Carscore::Summary"],
    "timing"        => [ "App::Carscore::Timing",         "node", "corpus" ],
    "ppi-masks"     => [ "App::Carscore::Masks::FromPPI", "corpus" ],
    "compare-masks" => [ "App::Carscore::Masks::Compare", "corpus" ],
);

sub run (@arguments) {
    my $command = $COMMANDS{ $arguments[0] // "" };
    return $command
      ? run_command( $command, @arguments[ 1 .. $#arguments ] )
      : make_table(@arguments);
}

# Runs one of the other commands in the results folder of the last run.
sub run_command ( $command, @arguments ) {
    my $parser = Getopt::Long::Parser->new( config => ["pass_through"] );
    $parser->getoptionsfromarray( \@arguments, "data=s" => \my $data );
    die "there are no results in $data yet, so run carscore without a command first\n"
      if not -e "$data/results/masks.txt";
    my %paths = ( node => install_node($data), corpus => "$data/corpus" );
    local $ENV{NODE_PATH} = install_packages( $data, $paths{node} );
    chdir "$data/results" or die "$data/results: $!\n";
    my ( $module, @paths ) = $command->@*;
    my ( $perl,   @rest )  = module_command( $module, @paths{@paths}, @arguments );
    run_program( $perl, corpus_modules($data), @rest );
    return;
}

sub make_table (@arguments) {
    my ( $data, $rounds, %versions ) = ( "carscore-data", 3 );
    my $documentation = dist_file("bin/carscore");
    GetOptionsFromArray(
        \@arguments,
        "data=s"    => \$data,
        "grammar=s" => \my $grammar,
        "rounds=i"  => \$rounds,
        "help"      => \my $help,
        map +( "$_=s" => \$versions{$_} ), qw( caravan extension server jeff tree-sitter ),
    ) or pod2usage( -input => $documentation, -exitval => 1 );
    pod2usage( -input => $documentation, -exitval => 0, -verbose => 2, -noperldoc => 1 ) if $help;
    pod2usage( -input => $documentation, -exitval => 1 ) if @arguments;

    $| = 1;
    my $started = time;
    $grammar = existing_path($grammar) if defined $grammar;
    $data    = existing_path($data);
    my $results = "$data/results";
    path($results)->remove_tree( { safe => 0 } );
    path( $results, $_ )->mkdir for qw( masks grammars );
    chdir $results or die "$results: $!\n";
    keep_error_boxes_away();
    my $corpus = "$data/corpus";
    path($corpus)->mkdir;

    step("Installing Node.js and its packages");
    my $node = install_node($data);
    local $ENV{NODE_PATH} = install_packages( $data, $node );

    step("Fetching the corpus and the highlighters");
    run_program( module_command( "App::Carscore::Corpus", $corpus, "$data/compile" ) );
    my @pinned = map "--$_=$versions{$_}", grep defined $versions{$_}, sort keys %versions;
    run_program( module_command( "App::Carscore::Highlighters", @pinned ) );
    my $highlighters = decode_json( path("highlighters.json")->slurp_raw );
    $grammar->copy("grammars/caravan.json") if $grammar;
    my $caravan = $grammar ? state_of($grammar) : $highlighters->{caravan};

    step("Asking perl what it reads in each file");
    make_masks($data);

    step("Collecting the semantic tokens");
    my @server = ( $highlighters->{serverPath}, $corpus );
    run_program( module_command( "App::Carscore::SemanticTokens", @server ) );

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
    my @names =
      qw( perl-lsp-rs perl-lsp-rs+sem perl-lsp-rs+sem-clipped tree-sitter-perl jeff caravan );
    run_program( module_command( "App::Carscore::Summary", "--table", @names ) );
    return;
}

sub existing_path ($path) {
    die "$path doesn't exist\n" if not -e $path;
    return path($path)->realpath;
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

    path($folder)->remove_tree( { safe => 0 } );
    unpack_archive( $archive, $data );
    unlink $archive;
    path("$folder/unpacked")->touch;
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
    my $folder = "$data/packages-" . key_of("share/highlighters/package-lock.json");
    return "$folder/node_modules" if -e "$folder/installed";
    remove_old( $data, "packages" );
    path($folder)->mkdir;
    path( dist_file("share/highlighters/$_") )->copy($folder)
      for qw( package.json package-lock.json );
    my @npm_folders = map path($node)->sibling("$_/npm"), "node_modules", "../lib/node_modules";
    my ($npm)       = grep -e, map "$_/bin/npm-cli.js", @npm_folders;
    my $home        = getcwd();
    chdir $folder or die "$folder: $!\n";
    run_program( $node, path($npm)->realpath, qw( ci --no-audit --no-fund --loglevel=error ) );
    chdir $home or die "$home: $!\n";
    path("$folder/installed")->touch;
    return "$folder/node_modules";
}

# Returns a short checksum of files of this distribution, for the names of folders whose content depends on them, so
# that a changed file leads to new content.
sub key_of (@files) { substr md5_hex( map path( dist_file($_) )->slurp_raw, @files ), 0, 8 }

sub remove_old ( $data, $name ) {
    $_->remove_tree( { safe => 0 } ) for path($data)->children(qr/^\Q$name\E-/);
    return;
}

# Makes the masks for App::Carscore::Mistakes in the current folder, and a line per file in masks.txt: "ok", "ok with
# stand-ins" or "PPI", and the file. Lets the patched perl that runs this module log what it reads in each file, once
# more with stand-ins for missing modules where it can't read a file (StandIns.pm), and turns to PPI for the rest.
sub make_masks ($data) {
    my $corpus     = "$data/corpus";
    my $modules    = install_modules($data);
    my @perl_files = map "share/perl/$_", qw( token-log.patch StandIns.pm CorpusLib.pm );
    my $key        = key_of( @perl_files, "lib/App/Carscore/Masks/TokenLogs.pm" );
    my $logs       = "$data/logs-$key-" . path($modules)->basename;
    remove_old( $data, "logs" ) if not -e $logs;

    my @files = path( dist_file("share/corpus/corpus-list.txt") )->lines( { chomp => 1 } );
    my ( $read, $unread ) = perl_masks( $corpus, $modules, "$logs/alone", \@files );
    my ( $read_with_stand_ins, $unreadable ) =
      perl_masks( $corpus, $modules, "$logs/with-stand-ins", $unread, "--stand-ins" );
    my ( $perl, @from_ppi ) =
      module_command( "App::Carscore::Masks::FromPPI", $corpus, "ppi-masks" );
    run_on_files( $unreadable, $perl, corpus_modules($data), @from_ppi );
    run_on_files( $unreadable,
        module_command( "App::Carscore::Masks::PPIToPerl", $corpus, "ppi-masks", "masks" ) );

    my @without_mask = grep !-e "masks/" . md5_hex($_), @files;
    die scalar @without_mask, " files have no mask, such as $without_mask[0]\n" if @without_mask;
    my @lines = map "ok\t$_\n", @$read;
    push @lines, map "ok with stand-ins\t$_\n", @$read_with_stand_ins;
    push @lines, map "PPI\t$_\n",               @$unreadable;
    path("masks.txt")->spew_raw(@lines);
    say "Masks: ", scalar @$read, " from perl alone, ", scalar @$read_with_stand_ins,
      " from perl with stand-ins, ", scalar @$unreadable, " from PPI";
    return;
}

# Returns the folder with the modules of the corpus.
sub install_modules ($data) {
    my $key = key_of(
        "share/perl/token-log.patch",        "share/corpus/releases.txt",
        map "lib/App/Carscore/Corpus/$_.pm", qw( Compile Library )
    );
    my $modules = "$data/modules-$key";
    return $modules if -e "$modules/installed";
    remove_old( $data, "modules" );
    run_program( module_command( "App::Carscore::Corpus::Compile", "$data/compile", $modules ) );
    run_program( module_command( "App::Carscore::Corpus::Library", "$data/corpus",  $modules ) );
    path("$modules/installed")->touch;
    return $modules;
}

# Returns the options that let perl find the modules of the corpus, such as PPI.
sub corpus_modules ($data)    #
{ return "-I" . dist_file("share/perl"), "-MCorpusLib=" . install_modules($data) }

# Returns the files that perl could read, and the others.
sub perl_masks ( $corpus, $modules, $logs, $files, @options ) {
    my @arguments = ( $corpus, $modules, $logs, @options );
    run_on_files( $files, module_command( "App::Carscore::Masks::TokenLogs", @arguments ) );
    my $jobs = logical_cpus();
    my @jobs;
    for my $number ( 0 .. $jobs - 1 ) {
        path("part$number")
          ->spew_raw( map "$files->[$_]\n", grep $_ % $jobs == $number, keys @$files );
        my @command = module_command( "App::Carscore::Masks::FromPerl",
            $corpus, $logs, "masks", "part$number" );
        my %places = ( folder => ".", output => "part$number.result" );
        push @jobs, { command => \@command, %places, limit => 600 };
    }
    run_all( \@jobs, \&check_perl_masks );
    my %result = map +( ( split /\t/ )[ 1, 0 ] ),
      map path("part$_.result")->lines( { chomp => 1 } ), 0 .. $jobs - 1;
    unlink "part$_", "part$_.result" for 0 .. $jobs - 1;
    return [ grep $result{$_} eq "ok", @$files ], [ grep $result{$_} ne "ok", @$files ];
}

sub check_perl_masks ( $job, $status ) {
    return if $status eq "exit 0";
    die "App::Carscore::Masks::FromPerl failed: $status\n", path( $job->{output} )->slurp_raw;
}

# Runs a command that takes a list of files at its end.
sub run_on_files ( $files, @command ) {
    path("files.txt")->spew_raw( map "$_\n", @$files );
    run_program( @command, "files.txt" );
    unlink "files.txt";
    return;
}

sub compare ( $node, $corpus, $name, $grammar, @options ) {
    my @command =
      module_command( "App::Carscore::Mistakes", @options, $node, $corpus, "grammars/$grammar" );
    path("out-$name.txt")->spew_raw( output_of(@command) );
    return;
}

sub output_of (@command) {
    open my $pipe, "-|", @command or die "$command[0]: $!\n";
    my @lines = <$pipe>;
    close $pipe or die "failed: @command\n";
    return @lines;
}

sub time_grammars ( $rounds, $node, $corpus, $engine, @grammars ) {
    my @lines = output_of(
        module_command(
            "App::Carscore::Timing", "--rounds=$rounds", $node, $corpus, $engine, @grammars
        )
    );
    print grep /^median/, @lines;
    path("time-$engine.txt")->spew_raw(@lines);
    return;
}

# Names the commit of a grammar in a git checkout, or the file elsewhere.
sub state_of ($grammar) {
    my $folder = $grammar->parent;
    $folder = $folder->parent while not -e "$folder/.git" and not $folder->is_rootdir;
    return $grammar if $folder->is_rootdir;
    my @git = ( "git", "-C", $folder );
    chomp( my $commit = join "", output_of( @git, qw( log -1 --format=%h ) ) );
    my @changes = output_of( @git, qw( status --porcelain --untracked-files=no ) );
    return @changes ? "$commit with uncommitted changes" : $commit;
}
