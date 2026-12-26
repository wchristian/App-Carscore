# Tells how a grammar colours files, in the kinds that all grammars are compared in ("string", "comment", "word" and so
# on), and which of these kinds are mistakes where perl reads something else. highlight.js runs the grammars.
package App::Carscore::Highlighting;
use v5.42;
use strictures 2;
use Exporter 'import';
use List::Util qw( any first );
use Path::Tiny;
use App::Carscore::Paths 'dist_file';

our @EXPORT_OK = qw( each_highlighted_file lines_of mistake_class );

# Calls $on_file for each file with its path, its lines, and for each line a list of its tokens, as the start and the
# kind of one after the other. Each token ends where the next one starts.
# $list is a file with the paths. A grammar ending in .wasm is a tree-sitter grammar.
sub each_highlighted_file ( $node, $grammar, $list, $on_file ) {
    my ( $engine, $read_tokens ) =
      $grammar =~ /\.wasm$/
      ? ( "tree-sitter", \&tokens_from_captures )
      : ( "js", tokens_from_scopes_reader() );
    my @command =
      ( $node, dist_file("share/highlighters/highlight.js"), "tokens", $engine, $grammar, $list );
    open my $pipe, "-|:raw", @command or die "$node: $!\n";
    for my $file ( split /\n/, path($list)->slurp_raw ) {
        my $lines = lines_of($file);
        $on_file->( $file, $lines, $read_tokens->( $pipe, $lines ) );
    }
    close $pipe or die "failed: @command\n";
    return;
}

sub lines_of ($file) { [ split /\r?\n/, path($file)->slurp_raw, -1 ] }

# Reads a line such as "lines 12" and as many lines after it.
sub read_block ( $pipe, $name ) {
    my $header = <$pipe> // "";
    my ($count) = $header =~ /^\Q$name\E (\d+)$/ or die "highlight.js printed no $name\n";
    my @lines;
    $#lines = $count - 1;
    $_      = <$pipe> // die "highlight.js ended early\n" for @lines;
    chomp @lines;
    return \@lines;
}

# Returns a sub that reads the tokens of the next file of a TextMate grammar. It remembers the lists of scopes, because
# highlight.js prints each one only once.
sub tokens_from_scopes_reader () {
    my ( @scopes, @kinds, %kinds_in_context );
    return sub ( $pipe, $lines ) {
        for my $new ( read_block( $pipe, "scopes" )->@* ) {
            my $needs_context = $new =~ /global\.glob|entity\.name\.function\.call/;
            push @scopes, $new;
            push @kinds,  $needs_context ? undef : kind_of($new);
        }
        my $printed = read_block( $pipe, "lines" );
        for my $n ( keys @$printed ) {
            my @tokens = split / /, $printed->[$n];
            my $before = -1;
            for my ( $start, $token ) (@tokens) {
                my $number = $token;
                $token = $kinds[$number] // do {
                    my $is_scalar = substr( $lines->[$n], $start, 1 ) eq '$';
                    $kinds_in_context{"$number $before $is_scalar"} //=
                      kind_of( $scopes[$number], $is_scalar, $before < 0 ? "" : $scopes[$before] );
                };
                $before = $number;
            }
            $printed->[$n] = \@tokens;
        }
        return $printed;
    };
}

# Counts the name in "&name" as a variable, like its "&", because perl reads "&name" as one symbol; the name alone has
# the same scopes as in "name()", so only the token before it tells them apart.
# Counts the "$x" in "*$x" as a variable, like the "$x" in "@$x", because both are a dereference of $x.
sub kind_of ( $scopes, $is_scalar = 0, $scopes_before = "" ) {
    my $has = sub ($prefix) { $scopes =~ /(?:^| )\Q$prefix\E/ };
    my $follows_ampersand = $scopes_before =~ /punctuation\.definition\.function/
      && $scopes_before =~ /entity\.name\.function\.call/;
    return "variable"
      if $follows_ampersand
      and $has->("entity.name.function.call")
      and !$has->("punctuation");
    return "variable" if $is_scalar and $scopes =~ /global\.glob/;
    return "pod"      if $has->("comment.block");
    return "comment"  if $has->("comment.line");
    return "data"     if $has->("string.unquoted.data");
    return "heredoc"  if $scopes =~ /heredoc|\btext\.|source\.(?:sql|js|css|post)/;
    return "regexp"   if $has->("string.regexp") or $has->("punctuation.section.regexp");
    return "string"   if $has->("string");
    return "key"      if $has->("constant.other.key");
    return "readline" if $has->("meta.readline") and $has->("punctuation.separator.readline");
    return "number"   if $has->("constant.numeric") or $has->("keyword.other.unit");
    return "number"
      if $has->("keyword.operator.minus.exponent")
      or $has->("keyword.operator.plus.exponent");
    return "invalid" if $has->("invalid");
    return "variable"
      if $has->("entity.name.function.call")
      and $has->("punctuation.definition.function");
    return "word" if $has->("variable.parameter");
    return "glob"
      if $has->("variable")
      and $scopes =~ /global\.glob/ || $scopes =~ /glob/ && $scopes !~ /global/;
    return "variable" if $has->("variable");
    return "wordoperator"
      if $has->("keyword.operator.filetest")
      or $has->("keyword.operator.alias");
    return "operator"    if $has->("keyword.operator");
    return "punctuation" if $has->("punctuation");
    return "word"        if any { $has->($_) } qw( keyword support entity storage constant );
    return "plain";
}

# The kind for each prefix of a capture's name in tree-sitter-perl's highlights query. Where captures nest, the one
# earliest in this list wins, as the outermost scope does in kind_of, so that a variable or an escape inside a string
# counts as string. Captures not listed count as "word", such as @preproc on __END__; a shebang line has @comment as
# well.
my @CAPTURE_KINDS = (
    [ "text"              => "pod" ],
    [ "comment"           => "comment" ],
    [ "string.regex"      => "regexp" ],
    [ "character.special" => "regexp" ],
    [ "string.special"    => "key" ],
    [ "string"            => "string" ],
    [ "number"            => "number" ],
    [ "error"             => "invalid" ],
    [ "variable"          => "variable" ],
    [ "keyword.operator"  => "operator" ],
    [ "operator"          => "operator" ],
    [ "punctuation"       => "punctuation" ],
    [ ""                  => "word" ],
);

# Colours each character by the capture that is painted last: the ones of the innermost layer, and in a layer the ones
# earliest in @CAPTURE_KINDS. The node around injected code, such as the replacement of an s///e, comes first, so that
# its colour, the one for strings, only shows where nothing else captures the code, as in editors.
sub tokens_from_captures ( $pipe, $lines ) {
    my @paint = map " " x length, @$lines;
    my @layers;
    for my $capture ( read_block( $pipe, "captures" )->@* ) {
        my ( $name, $depth, $holds_code, @place ) = split / /, $capture;
        my $rank = capture_rank($name);
        push $layers[ $holds_code ? 0 : $depth + 1 ][ $#CAPTURE_KINDS - $rank ]->@*,
          [ chr( ord("a") + $rank ), @place ];
    }
    for my $capture ( map @{ $_ // [] }, map @{ $_ // [] }, @layers ) {
        my ( $letter, $row, $column, $last_row, $end ) = @$capture;
        for my $n ( $row .. $last_row ) {
            last if $n > $#paint;
            my $from = $n == $row                                  ? $column : 0;
            my $to   = $n == $last_row && $end < length $paint[$n] ? $end    : length $paint[$n];
            substr( $paint[$n], $from, $to - $from ) = $letter x ( $to - $from ) if $to > $from;
        }
    }
    return [ map tokens_of_paint($_), @paint ];
}

sub capture_rank ($name) {
    state %ranks;
    return $ranks{$name} //= first {
        my $prefix = $CAPTURE_KINDS[$_][0];
        $prefix eq "" or $name eq $prefix or $name =~ /^\Q$prefix\E\./
    } keys @CAPTURE_KINDS;
}

sub tokens_of_paint ($paint) {
    my @tokens;
    while ( $paint =~ /(.)\g1*/g ) {
        my $kind = $1 eq " " ? "plain" : $CAPTURE_KINDS[ ord($1) - ord("a") ][1];
        push @tokens, $-[0], $kind if not @tokens or $tokens[-1] ne $kind;
    }
    return \@tokens;
}

# The kinds that are right for each letter of Masks::FromPerl. For any other letter, every kind that isn't text is
# right.
# Some allow more than one reading, because perl itself has both: the handle in <$fh> is a variable inside a token of
# its own (L), a word before "=>" is a string without quotes (q), and a comment inside a regex is part of both (C).
my %FITS = (
    p => [qw( pod )],
    c => [qw( comment )],
    d => [qw( data pod comment )],
    s => [qw( string key )],
    r => [qw( regexp )],
    S => [qw( regexp )],
    t => [qw( regexp string )],
    C => [qw( regexp comment )],
    h => [qw( heredoc string )],
    H => [qw( heredoc string punctuation word plain )],
    f => [qw( string heredoc plain )],
    l => [qw( readline string )],
    n => [qw( number )],
    v => [qw( variable )],
    g => [qw( glob variable )],
);
my %ALSO_FITS = ( L => [qw( readline string )], q => [qw( string )] );
my %IS_TEXT   = map +( $_ => 1 ), qw( pod comment data heredoc regexp string readline );

# Returns codeAsText, textAsCode, wrongText or codeMisc for a mistake, and nothing where the grammar agrees with perl.
sub mistake_class ( $letter, $kind ) {
    my $fits = $FITS{$letter}
      // [ $ALSO_FITS{$letter} ? $ALSO_FITS{$letter}->@* : (), $IS_TEXT{$kind} ? () : $kind ];
    return if any { $_ eq $kind } @$fits;
    return $IS_TEXT{$kind} ? "wrongText" : "textAsCode" if $letter =~ /[pcdsrStChHfl]/;
    return $IS_TEXT{$kind} ? "codeAsText" : "codeMisc";
}

1;
