# Downloads the highlighters: the grammars of the Marketplace extensions Perl Syntax Caravan, perl-lsp-rs and Better
# Perl Syntax, perl-lsp-rs's server for this platform, and tree-sitter-perl with its queries, the last two from their
# releases on GitHub.
# Writes the grammars to "grammars" in the current folder, the server to "server", and what it got to highlighters.json:
# the versions, and the path of the server.
# Arguments of run: [--caravan=<version>] [--extension=<version>] [--server=<version>] [--jeff=<version>]
#   [--tree-sitter=<version>]
# The versions are those of Caravan, perl-lsp-rs, its server, Better Perl Syntax and tree-sitter-perl, such as 0.17.0,
# and "latest" by default.
package App::Carscore::Highlighters;
use v5.42;
use strictures 2;
use Digest::SHA 'sha256_hex';
use File::Find 'find';
use Getopt::Long 'GetOptionsFromArray';
use IO::Uncompress::Unzip qw( unzip $UnzipError );
use JSON::PP qw( decode_json encode_json );
use Path::Tiny;
use App::Carscore::Download qw( curl_command is_arm64 unpack_archive );
use App::Carscore::ParallelJobs 'run_all';

my $MARKETPLACE = "https://marketplace.visualstudio.com/_apis/public/gallery/publishers";
my $SERVER      = "EffortlessMetrics/perl-lsp";
my $TREE_SITTER = "tree-sitter-perl/tree-sitter-perl";

sub run (@arguments) {
    my %versions = map +( $_ => "latest" ), qw( caravan extension server jeff tree-sitter );
    GetOptionsFromArray( \@arguments, map +( "$_=s" => \$versions{$_} ), keys %versions ) or exit 1;
    path($_)->mkdir for qw( grammars downloads );
    resolve_latest( \%versions, server => $SERVER, "tree-sitter" => $TREE_SITTER );

    my $server_archive = server_archive( $versions{server} );
    my $server_files   = release( $SERVER,      $versions{server} );
    my $parser_files   = release( $TREE_SITTER, $versions{"tree-sitter"} );
    download(
        "caravan.vsix" =>
          package_address( "mithaldu/vsextensions/perl-syntax-caravan", $versions{caravan} ),
        "extension.vsix" =>
          package_address( "EffortlessMetrics/vsextensions/perl-lsp-rs", $versions{extension} ),
        "jeff.vsix" =>
          package_address( "jeff-hykin/vsextensions/better-perl-syntax", $versions{jeff} ),
        $server_archive           => "$server_files/$server_archive",
        "SHA256SUMS"              => "$server_files/SHA256SUMS",
        "tree-sitter-perl.wasm"   => "$parser_files/tree-sitter-perl.wasm",
        "tree-sitter-perl.tar.gz" => "$parser_files/tree-sitter-perl.tar.gz",
    );
    my %found = (
        caravan    => take_grammar( "caravan.vsix",   "caravan" ),
        extension  => take_grammar( "extension.vsix", "perl-lsp-rs" ),
        jeff       => take_grammar( "jeff.vsix",      "jeff" ),
        server     => $versions{server},
        serverPath => take_server($server_archive),
        treeSitter => $versions{"tree-sitter"},
    );
    take_tree_sitter();
    path("highlighters.json")->spew_raw( encode_json( \%found ) );
    path("downloads")->remove_tree;
    return;
}

# Finds the newest releases by where GitHub's "latest" addresses lead, because its API only allows 60 requests per hour
# without a login.
sub resolve_latest ( $versions, %repositories ) {
    my @wanted = grep $versions->{$_} eq "latest", sort keys %repositories;
    my %found =
      download( map +( "$_.html" => "https://github.com/$repositories{$_}/releases/latest" ),
        @wanted );
    for my $name (@wanted) {
        ( $versions->{$name} ) = $found{"$name.html"} =~ m{/tag/v?([^/]+)$}
          or die "$repositories{$name} has no newest release\n";
    }
    return;
}

sub release ( $repository, $version ) {
    "https://github.com/$repository/releases/download/v$version";
}
sub package_address ( $extension, $version ) { "$MARKETPLACE/$extension/$version/vspackage" }

# Downloads files into the folder "downloads", all at once, and returns the address that each came from in the end.
sub download (%address_of) {
    my @jobs = map +{
        file    => $_,
        command =>
          [ curl_command( $address_of{$_}, "downloads/$_" ), "--write-out", "%{url_effective}" ],
        folder => ".",
        output => "downloads/$_.address",
        limit  => 1800,
      },
      sort keys %address_of;
    my %found;
    run_all(
        \@jobs,
        sub ( $job, $status ) {
            my ($printed) = path( $job->{output} )->slurp_raw =~ /(.*)/;
            die "$address_of{ $job->{file} }: $printed\n" if $status ne "exit 0";
            $found{ $job->{file} } = $printed;
            return;
        }
    );
    return %found;
}

# Unpacks a grammar from an extension's package, and returns the extension's version.
sub take_grammar ( $package, $name ) {
    path("grammars/$name.json")
      ->spew_raw( file_in( $package, "extension/syntaxes/perl.tmLanguage.json" ) );
    return decode_json( file_in( $package, "extension/package.json" ) )->{version};
}

sub file_in ( $package, $name ) {
    unzip( "downloads/$package" => \my $content, Name => $name ) or die "$package: $UnzipError\n";
    return $content;
}

# The build for musl is linked statically, so it runs on every Linux. Windows only has one for x64, which Windows
# on ARM64 runs, too.
sub server_archive ($version) {
    my $cpu    = ( $^O ne "MSWin32" and is_arm64() ) ? "aarch64" : "x86_64";
    my %system = (
        MSWin32 => "pc-windows-msvc.zip",
        darwin  => "apple-darwin.tar.gz",
        linux   => "unknown-linux-musl.tar.gz"
    );
    return "perllsp-$version-$cpu-"
      . ( $system{$^O} // die "there is no perl-lsp-rs server for $^O\n" );
}

# Unpacks the server, and returns the path of its program.
sub take_server ($archive) {
    my ($expected) = map /^(\w+) .*\Q$archive\E$/,
      path("downloads/SHA256SUMS")->lines( { chomp => 1 } );
    my $actual = sha256_hex( path("downloads/$archive")->slurp_raw );
    die "$archive has the checksum $actual, not ", $expected // "one in SHA256SUMS", "\n"
      if $actual ne ( $expected // "" );
    unpack_archive( "downloads/$archive", "server" );
    my $program;
    find( { no_chdir => 1, wanted => sub { $program = $_ if m{/perllsp(?:\.exe)?$} and -f } },
        "server" );
    return path( $program // die "$archive has no perllsp\n" )->realpath->stringify;
}

sub take_tree_sitter () {
    unpack_archive( "downloads/tree-sitter-perl.tar.gz", "tree-sitter-perl" );
    my %files = (
        "downloads/tree-sitter-perl.wasm"         => "tree-sitter-perl.wasm",
        "tree-sitter-perl/queries/highlights.scm" => "tree-sitter-perl.scm",
        "tree-sitter-perl/queries/injections.scm" => "tree-sitter-perl.injections.scm",
    );
    path($_)->copy("grammars/$files{$_}") for sort keys %files;
    return;
}
