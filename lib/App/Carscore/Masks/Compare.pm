# Compares two sets of masks for the same files, those from perl (Masks::FromPerl) and those from PPI (Masks::FromPPI),
# on all CPUs, and counts each kind of difference with samples. Run it after changing Masks::FromPerl or
# token-log.patch: a kind of difference that PPI's known misreads don't explain is a bug in the masks from perl.
# Each difference counts once per line text and place, as in Mistakes. Pairs of letters that mean the same
# are left out.
# Usage: carscore compare-masks [options] <folder of perl's masks> <folder of PPI's masks>
#   --show=<regex>     only the kinds that the regex matches, such as '^s / c'
#   --samples=<count>  how many samples to print per kind, by default 5
#   --part=<file>      compares only the masks named in the file, and writes the result to <file>.found
package App::Carscore::Masks::Compare;
use v5.42;
use strictures 2;
use Getopt::Long 'GetOptionsFromArray';
use List::Util 'max';
use Storable qw( nstore retrieve );
use Path::Tiny;
use App::Carscore::ParallelJobs 'run_in_parts';
use App::Carscore::Paths 'module_command';
use App::Carscore::SourcePlace qw( is_space place_of sample_of );

# The letters of Masks::FromPPI that mean the same as each letter of Masks::FromPerl.
my %SAME_KINDS = (
    c => "c",
    p => "p",
    d => "d",
    n => "n",
    v => "vk",
    g => "gvk",
    s => "sa",
    r => "r",
    S => "S",
    t => "t",
    C => "rSc",
    h => "h",
    H => "hH",
    l => "l",
    L => "l",
    q => "wsnao",
    w => "wox",
);

sub run (@arguments) {
    GetOptionsFromArray(
        \@arguments,
        "show=s"    => \( my $show    = "" ),
        "samples=i" => \( my $samples = 5 ),
        "part=s"    => \my $part
    ) or exit 1;
    my ( $corpus, $perl_masks, $ppi_masks ) = @arguments;
    if ( defined $part ) {
        my %found;
        compare_file( \%found, $corpus, "$perl_masks/$_", "$ppi_masks/$_" )
          for path($part)->lines( { chomp => 1 } );
        nstore( \%found, "$part.found" );
        return;
    }
    my @names   = grep -e "$ppi_masks/$_", map s{.*/}{}r, sort glob "$perl_masks/*";
    my @command = module_command( __PACKAGE__, $corpus, $perl_masks, $ppi_masks, "--part" );
    my %places;
    run_in_parts(
        "masks",
        \@names,
        \@command,
        sub ($file) {
            my $found = retrieve("$file.found");
            unlink "$file.found";
            for my $kind ( keys %$found ) {
                $places{$kind}{$_} //= $found->{$kind}{$_} for keys $found->{$kind}->%*;
            }
        }
    );
    say scalar @names, " files compared";
    for my $kind ( sort { keys $places{$b}->%* <=> keys $places{$a}->%* or $a cmp $b } grep /$show/,
        keys %places )
    {
        say sprintf "%-8s %7d", $kind, scalar $places{$kind}->%*;
        my @samples = map $places{$kind}{$_}, sort keys $places{$kind}->%*;
        my $step    = max( 1, int( @samples / $samples ) );
        say "      $_" for grep defined, @samples[ map $_ * $step, 0 .. $samples - 1 ];
    }
    return;
}

sub compare_file ( $found, $corpus, $perl_mask, $ppi_mask ) {
    my ( $file, @perl ) = split /\n/, path($perl_mask)->slurp_raw, -1;
    my ( undef, @ppi )  = split /\n/, path($ppi_mask)->slurp_raw,  -1;
    my @lines = split /\r?\n/, path("$corpus/$file")->slurp_raw, -1;
    for my $n ( keys @lines ) {
        my ( $perl, $ppi ) = ( $perl[$n] // last, $ppi[$n] // last );
        next if $perl eq $ppi;
        my $last_kind = "";
        for my $place ( 0 .. length( $lines[$n] ) - 1 ) {
            last if $place >= length $perl or $place >= length $ppi;
            next if is_space( substr $lines[$n], $place, 1 );
            my @letters = map substr( $_, $place, 1 ), $perl, $ppi;
            my $is_same = index( $SAME_KINDS{ $letters[0] } // "", $letters[1] ) >= 0;
            my $kind    = $is_same ? "" : join " / ", @letters;
            $found->{$kind}{ place_of( $lines[$n], $place ) } //=
              sample_of( $file, $n, $lines[$n], $place )
              if $kind and $kind ne $last_kind;
            $last_kind = $kind;
        }
    }
    return;
}
