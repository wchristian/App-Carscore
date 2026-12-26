# Tests what App::Carscore::Highlighting counts as a mistake, and of which class: the first argument is the letter for
# what perl read (App::Carscore::Masks::FromPerl lists them), the second one is what the highlighter made of it.
use v5.42;
use strictures 2;
use Test2::V0;
use App::Carscore::Highlighting 'mistake_class';

run();

sub run () {
    is mistake_class( "s", "string" ),   undef,        "a string as a string is right";
    is mistake_class( "s", "word" ),     "textAsCode", "a string as code";
    is mistake_class( "s", "comment" ),  "wrongText",  "a string as a comment";
    is mistake_class( "w", "word" ),     undef,        "code as code is right";
    is mistake_class( "w", "string" ),   "codeAsText", "code as a string";
    is mistake_class( "n", "word" ),     "codeMisc",   "a number as other code";
    is mistake_class( "q", "string" ),   undef,        "a word before => may be a string";
    is mistake_class( "q", "word" ),     undef,        "a word before => may be a word";
    is mistake_class( "L", "variable" ), undef,        "the handle in <\$fh> may be a variable";
    is mistake_class( "L", "readline" ), undef, "the handle in <\$fh> may be part of the <...>";
    done_testing;
    return;
}
