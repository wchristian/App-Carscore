# Tests that every module of carscore loads. App::Carscore::Masks::FromPPI needs PPI, which carscore takes from its
# corpus, so it is skipped where PPI isn't installed.
use v5.42;
use strictures 2;
use Test2::V0;
use Path::Tiny;

run();

sub run () {
    my $files = path("lib")->iterator( { recurse => 1 } );
    while ( my $file = $files->() ) {
        next if $file !~ /\.pm$/;
        my $name = $file->relative("lib")->stringify;
        loads($name);
    }
    done_testing;
    return;
}

sub loads ($name) {
    my $error = eval { require $name; "" } // $@;
  SKIP: {
        skip "$name needs PPI" if $error =~ m{^Can't locate PPI/};
        is $error, "", "$name loads";
    }
    return;
}
