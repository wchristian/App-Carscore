# Tests that App::Carscore::Masks::PPIToPerl corrects what PPI is known to read differently from perl. Each case gives a
# source, the mask that App::Carscore::Masks::FromPPI makes of it, and the mask it should become.
use v5.42;
use strictures 2;
use Test2::V0;
use App::Carscore::Masks::PPIToPerl;

run();

sub run () {
    is corrected( 'a => 1',     'w oo n' ),     'q ww n',     "a word before => becomes a string";
    is corrected( '$h{key}',    'vvxwwwx' ),    'vvwqqqw',    "a word alone in a subscript, too";
    is corrected( '$x-1',       'vvnn' ),       'vvwn',       "the - of -1 is an operator";
    is corrected( "  # note\n", "cccccccc\n" ), "  cccccc\n", "the indentation isn't in a comment";
    is corrected( '-f _',       'oo v' ),       'ww w',       "the _ of -f _ isn't a variable";
    done_testing;
    return;
}

BEGIN { *corrected = App::Carscore::Masks::PPIToPerl->can("corrected") }
