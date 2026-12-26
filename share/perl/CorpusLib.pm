# Puts a folder at the end of @INC, for modules that perl itself doesn't come with. App::Carscore::Masks::TokenLogs loads it with
# "-MCorpusLib=<folder>", because -I puts folders in front, where modules of the corpus would replace perl's own ones.
# Some of these need compiled code that only perl's own ones have.
package CorpusLib;

# Uses strict and warnings instead of strictures, because the modules that strictures loads would then already be loaded
# for the file that perl reads.
use strict;
use warnings;

sub import {
    my ( undef, $folder ) = @_;
    push @INC, $folder;
    return;
}

1;
