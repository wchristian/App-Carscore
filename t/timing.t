# Tests how App::Carscore::Timing picks the files to time and shares them out.
use v5.42;
use strictures 2;
use Test2::V0;
use Path::Tiny qw( cwd path tempdir );
use App::Carscore::Timing;

run();

sub run () {
    my $home   = cwd;
    my $folder = tempdir;
    $folder->child("masks")->mkdir;
    $folder->child("masks/$_")->spew_raw("release/$_.pm\nwww\n") for qw( a b c );
    chdir $folder or die "$folder: $!\n";
    is [ files_to_time(1) ], [ map "release/$_.pm", qw( a b c ) ], "takes the file of each mask";
    is [ files_to_time(2) ], [ map "release/$_.pm", qw( a c ) ],   "--every=2 takes every second";
    chdir $home or die "$home: $!\n";

    my @files = qw( a b c d e );
    is [ files_of_part( 0, 2, @files ) ], [ "a\n", "c\n", "e\n" ], "the first of two workers";
    is [ files_of_part( 1, 2, @files ) ], [ "b\n", "d\n" ], "the second of two workers";
    done_testing;
    return;
}

BEGIN {
    *files_to_time = App::Carscore::Timing->can("files_to_time");
    *files_of_part = App::Carscore::Timing->can("files_of_part");
}
