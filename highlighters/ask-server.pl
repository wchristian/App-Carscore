# Asks a perl-lsp-rs server for the semantic tokens of some files, for semantic-tokens.pl.
# Usage: ask-server.pl <perllsp program> <corpus folder> <file with the names of masks>
# Writes semtok/<mask name> for each: the time the server took to answer, such as "2.65 ms", and then for each token its
# line, start, length, type and modifiers. The first line says "no answer" where the server ended or hung instead, and
# <file with the names of masks>.failed gets the names of these masks.
# Writes the name it's asking about to <file with the names of masks>.asking. semantic-tokens.pl kills this script when
# that file stays the same for too long, and starts it again.
use v5.42;
use warnings FATAL => "all";
use FindBin '$RealBin';
use IPC::Open2;
use JSON::PP;
use Time::HiRes qw( clock_gettime CLOCK_MONOTONIC );
use lib "$RealBin/../lib";
use Carscore qw( read_file read_lines write_file );

my @TOKEN_TYPES =
  qw( namespace type class enum interface struct typeParameter parameter variable property enumMember
  event function method macro keyword modifier comment string number regexp operator decorator label );
my @TOKEN_MODIFIERS =
  qw( declaration definition readonly static deprecated abstract async modification documentation
  defaultLibrary );
my $JSON = JSON::PP->new->utf8;

run(@ARGV);

sub run ( $program, $corpus, $part ) {
    local $SIG{PIPE} = "IGNORE";

    # Skip the file that the server never answered for, when this runs once more for the same part.
    note_failure( $part, read_file("$part.asking") ) if -e "$part.asking";

    my $server;
    for my $name ( grep !-e "semtok/$_", read_lines($part) ) {
        write_file( "$part.asking", $name );
        my ($file) = read_lines("masks/$name");
        $server //= start_server($program);
        my $answer = tokens_of( $server, "$corpus/$file" );
        if ($answer) { write_file( "semtok/$name", $answer ) }
        else {
            note_failure( $part, $name );
            undef $server;
        }
    }
    stop_server($server) if $server;
    unlink "$part.asking";
    return;
}

sub note_failure ( $part, $name ) {
    write_file( "semtok/$name", "no answer\n" );
    open my $failed, ">>:raw", "$part.failed" or die "$part.failed: $!\n";
    say $failed $name;
    return;
}

sub start_server ($program) {
    my $pid = open2( my $from, my $to, $program, "--stdio" );
    binmode $_ for $from, $to;
    my %server = ( pid => $pid, from => $from, to => $to, last_id => 0 );
    my %tokens = (
        requests            => { full => JSON::PP::true },
        formats             => ["relative"],
        dynamicRegistration => JSON::PP::false
    );
    my %capabilities = (
        textDocument => {
            semanticTokens =>
              { %tokens, tokenTypes => \@TOKEN_TYPES, tokenModifiers => \@TOKEN_MODIFIERS }
        },
        workspace => { configuration => JSON::PP::true },
    );
    my %setup = (
        processId        => $$,
        rootUri          => undef,
        workspaceFolders => undef,
        capabilities     => \%capabilities
    );
    my $answer = request( \%server, "initialize", \%setup ) // die "$program doesn't start\n";
    $server{legend} =
      $JSON->decode($answer)->{result}{capabilities}{semanticTokensProvider}{legend};
    send_message( \%server, method => "initialized", params => {} );
    return \%server;
}

# Asks the server to end, because closing the pipe isn't enough on Windows, where it holds the other end as well.
sub stop_server ($server) {
    request( $server, "shutdown", undef ) // return;
    send_message( $server, method => "exit" );
    waitpid $server->{pid}, 0;
    return;
}

sub tokens_of ( $server, $path ) {
    my $uri = ( $path =~ m{^/} ? "file://" : "file:///" ) . $path =~
      s{([^\w/.~-])}{sprintf "%%%02X", ord $1}ger;
    my %document = ( uri => $uri, languageId => "perl", version => 1, text => read_file($path) );
    my $started  = clock_gettime(CLOCK_MONOTONIC);
    send_message(
        $server,
        method => "textDocument/didOpen",
        params => { textDocument => \%document }
    );
    my $answer =
      request( $server, "textDocument/semanticTokens/full", { textDocument => { uri => $uri } } )
      // return;
    my $ms = 1000 * ( clock_gettime(CLOCK_MONOTONIC) - $started );
    send_message(
        $server,
        method => "textDocument/didClose",
        params => { textDocument => { uri => $uri } }
    );

    # Take the numbers out with a regex, because JSON::PP needs far longer for these long lists.
    my ($numbers) = $answer =~ /"data":\[([\d,]*)\]/;
    return
      sprintf( "%.3f ms\n", $ms ) . tokens_from( $server->{legend}, split /,/, $numbers // "" );
}

sub tokens_from ( $legend, @numbers ) {
    my ( $line, $start, $tokens, %names ) = ( 0, 0, "" );
    for my ( $lines_down, $offset, $length, $type, $modifiers ) (@numbers) {
        $start = 0 if $lines_down;
        $line  += $lines_down;
        $start += $offset;
        $names{$modifiers} //= modifier_names( $legend, $modifiers );
        $tokens .= "$line $start $length $legend->{tokenTypes}[$type] $names{$modifiers}\n";
    }
    return $tokens;
}

sub modifier_names ( $legend, $bits ) {
    my @names = $legend->{tokenModifiers}->@*;
    return join ",", @names[ grep $bits & 1 << $_, keys @names ];
}

# Returns the text of the server's answer, or nothing if the server has ended. Answers the server's own requests
# meanwhile, such as for its configuration.
sub request ( $server, $method, $params ) {
    my $id = ++$server->{last_id};
    send_message( $server, id => $id, method => $method, params => $params );
    while ( defined( my $message = next_message($server) ) ) {
        return $message if $message =~ /"id":$id\b/ and $message !~ /"method":/;
        next if $message !~ /"id":/;
        my $question = $JSON->decode($message);
        next if not $question->{method} or not exists $question->{id};
        my $items =
          $question->{method} eq "workspace/configuration" ? $question->{params}{items} : undef;
        send_message(
            $server,
            id     => $question->{id},
            result => $items ? [ map undef, @$items ] : undef
        );
    }
    waitpid $server->{pid}, 0;
    return;
}

sub send_message ( $server, %message ) {
    my $content = $JSON->encode( { jsonrpc => "2.0", %message } );
    my $to      = $server->{to};
    print $to "Content-Length: ", length $content, "\r\n\r\n", $content;
    $to->flush;
    return;
}

sub next_message ($server) {
    my $from = $server->{from};
    my $length;
    while ( defined( my $header = <$from> ) ) {
        $length = $1 if $header =~ /^Content-Length: (\d+)/i;
        last if $header =~ /^\r?\n$/;
    }
    return if not defined $length;
    read( $from, my $content, $length ) == $length or return;
    return $content;
}
