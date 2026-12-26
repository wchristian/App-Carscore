# Tests how App::Carscore::SourcePlace identifies places, which decides what counts as the same mistake.
use v5.42;
use strictures 2;
use Test2::V0;
use App::Carscore::SourcePlace 'place_of';

run();

sub run () {
    my $place = place_of( 'my $x = 1;', 3 );
    is place_of( '    my $x = 1;', 7 ), $place, "the same place in an indented copy of a line";
    is place_of( "my \$x = 1;\r",  3 ), $place, "the same place in a copy with a carriage return";
    ok place_of( 'my $x = 1;',     4 ) ne $place, "another place in the same line";
    ok place_of( 'my $x = 2;',     3 ) ne $place, "the same position in another line";
    done_testing;
    return;
}
