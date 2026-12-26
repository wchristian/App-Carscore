# Tells where the files of this distribution are, and how to run one of its modules in a perl of its own.
# Has to work on old perls and on ones with few modules, because bin/carscore uses it, so it does without signatures,
# strictures and Path::Tiny.
package App::Carscore::Paths;
use 5.022;
use strict;
use warnings;
use Cwd 'abs_path';
use Exporter 'import';
use File::Basename 'dirname';

our @EXPORT_OK = qw( dist_file module_command system_path );

# This file is lib/App/Carscore/Paths.pm in the distribution.
my $FOLDER = system_path( dirname( abs_path(__FILE__) ) . "/../../.." );

# Returns the path of a file in the distribution, such as share/corpus/releases.txt.
sub dist_file {
    my ($name) = @_;
    return "$FOLDER/$name";
}

# Returns the command that calls a module's run function with the arguments.
sub module_command {
    my ( $module, @arguments ) = @_;
    return $^X, "-I" . dist_file("lib"), "-M$module", "-e${module}::run(\@ARGV)", "--", @arguments;
}

# Returns the path as the programs of the system write it, with slashes: D:/perl instead of /d/perl in Git's perl.
sub system_path {
    my ($path) = @_;
    $path = Cygwin::posix_to_win_path( $path, 1 ) if $^O =~ /^(?:cygwin|msys)$/;
    $path =~ tr{\\}{/} if $^O =~ /^(?:MSWin32|cygwin|msys)$/;
    return $path;
}

1;
