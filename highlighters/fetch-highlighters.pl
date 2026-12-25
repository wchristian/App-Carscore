# Downloads the highlighters that carscore compares with Caravan: the grammars of the Marketplace extensions perl-lsp-rs
# and Better Perl Syntax, perl-lsp-rs's server for this platform, and tree-sitter-perl with its queries, the last two
# from their releases on GitHub.
# Writes the grammars to "grammars" in the current folder, the server to "server", and what it got to highlighters.json:
# the versions, and the path of the server.
# Usage: fetch-highlighters.pl [--extension=<version>] [--server=<version>] [--jeff=<version>]
#          [--tree-sitter=<version>]
# The versions are those of perl-lsp-rs, its server, Better Perl Syntax and tree-sitter-perl, such as 0.17.0, and
# "latest" by default.
use v5.42;
use warnings FATAL => "all";
use Cwd 'abs_path';
use Digest::SHA 'sha256_hex';
use File::Copy 'copy';
use File::Find 'find';
use File::Path qw( make_path remove_tree );
use FindBin '$RealBin';
use Getopt::Long;
use IO::Uncompress::Unzip qw( unzip $UnzipError );
use JSON::PP qw( decode_json encode_json );
use lib "$RealBin/../lib";
use Carscore qw( curl_command is_arm64 read_file read_lines run_all unpack_archive write_file );

my $MARKETPLACE = "https://marketplace.visualstudio.com/_apis/public/gallery/publishers";
my $SERVER      = "EffortlessMetrics/perl-lsp";
my $TREE_SITTER = "tree-sitter-perl/tree-sitter-perl";

run();

sub run () {
    my %versions = map +( $_ => "latest" ), qw( extension server jeff tree-sitter );
    GetOptions( map +( "$_=s" => \$versions{$_} ), keys %versions ) or exit 1;
    make_path( "grammars", "downloads" );
    resolve_latest( \%versions, server => $SERVER, "tree-sitter" => $TREE_SITTER );

    my $server_archive = server_archive( $versions{server} );
    my $server_files   = release( $SERVER,      $versions{server} );
    my $parser_files   = release( $TREE_SITTER, $versions{"tree-sitter"} );
    download(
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
        extension  => take_grammar( "extension.vsix", "perl-lsp-rs" ),
        jeff       => take_grammar( "jeff.vsix",      "jeff" ),
        server     => $versions{server},
        serverPath => take_server($server_archive),
        treeSitter => $versions{"tree-sitter"},
    );
    take_tree_sitter();
    write_file( "highlighters.json", encode_json( \%found ) );
    remove_tree("downloads");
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
            my ($printed) = read_file( $job->{output} ) =~ /(.*)/;
            die "$address_of{ $job->{file} }: $printed\n" if $status ne "exit 0";
            $found{ $job->{file} } = $printed;
            return;
        }
    );
    return %found;
}

# Unpacks a grammar from an extension's package, and returns the extension's version.
sub take_grammar ( $package, $name ) {
    write_file( "grammars/$name.json",
        file_in( $package, "extension/syntaxes/perl.tmLanguage.json" ) );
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
    my ($expected) = map /^(\w+) .*\Q$archive\E$/, read_lines("downloads/SHA256SUMS");
    my $actual     = sha256_hex( read_file("downloads/$archive") );
    die "$archive has the checksum $actual, not ", $expected // "one in SHA256SUMS", "\n"
      if $actual ne ( $expected // "" );
    unpack_archive( "downloads/$archive", "server" );
    my $program;
    find( { no_chdir => 1, wanted => sub { $program = $_ if m{/perllsp(?:\.exe)?$} and -f } },
        "server" );
    return abs_path( $program // die "$archive has no perllsp\n" );
}

sub take_tree_sitter () {
    unpack_archive( "downloads/tree-sitter-perl.tar.gz", "tree-sitter-perl" );
    my %files = (
        "downloads/tree-sitter-perl.wasm"         => "tree-sitter-perl.wasm",
        "tree-sitter-perl/queries/highlights.scm" => "tree-sitter-perl.scm",
        "tree-sitter-perl/queries/injections.scm" => "tree-sitter-perl.injections.scm",
    );
    for my $file ( sort keys %files ) {
        copy( $file, "grammars/$files{$file}" ) or die "$file: $!\n";
    }
    return;
}
