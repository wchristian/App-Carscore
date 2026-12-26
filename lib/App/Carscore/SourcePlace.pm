# Identifies and shows places in source code, for the scripts that count differences between two readings of it.
package App::Carscore::SourcePlace;
use v5.42;
use strictures 2;
use Digest::MD5 'md5';
use Exporter 'import';

our @EXPORT_OK = qw( is_space place_of sample_of );

# The white space of Latin-1, without the control character \x85, which is part of many characters in UTF-8.
my $SPACE = "\\t-\\r \\xA0";

sub is_space ($character) { $character =~ /[$SPACE]/ }

# Identifies a character by the text of its line and its position there, both without the indentation.
sub place_of ( $line, $place ) {
    my ( $indentation, $text ) = $line =~ /^([$SPACE]*)(.*?)[$SPACE]*$/s;
    return substr md5( $place - length($indentation) . " $text" ), 0, 6;
}

sub sample_of ( $file, $n, $line, $place ) {
    my $before = substr $line, $place < 50 ? 0 : $place - 50, $place < 50 ? $place : 50;
    my $after  = substr $line, $place + 1, 39;
    my $sample =
      "$before\x{E2}\x{9F}\x{A6}" . substr( $line, $place, 1 ) . "\x{E2}\x{9F}\x{A7}$after";
    return $sample =~ s/^[$SPACE]+|[$SPACE]+$//gr . "    " . $file =~ s{.*/}{}r . ":" . ( $n + 1 );
}

1;
