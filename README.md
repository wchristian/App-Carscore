# carscore

carscore measures how often Perl syntax highlighters color code differently from how perl itself reads it, and how long they take. It compares Perl Syntax Caravan, Better Perl Syntax, perl-lsp-rs and tree-sitter-perl on about 9,300 files from CPAN, and prints a table.

The folder is also a skill for Claude Code, but nothing in it needs Claude.

## Running It

You need an x64 or ARM64 computer with an internet connection and:

- Git
- curl
- a C compiler with its `make`
- any perl since 5.22, which only has to start the script

On Linux:

- the packages `git` and `curl`
- gcc or clang with `make`, such as from Debian's `build-essential`
- on Fedora, also the package `perl`, because the basic one lacks some of perl's own modules
- a distribution with glibc 2.28 or newer, because Node.js needs it (Alpine doesn't work, for example)

On macOS:

- Apple's command line tools (`xcode-select --install`), which bring Git and the compiler
- curl and perl come with the system

On Windows:

- [Git for Windows](https://gitforwindows.org/), which brings a perl
- one of these compilers:
  - gcc with its `make` in `PATH`, such as from [Strawberry Perl](https://strawberryperl.com/)
  - Visual Studio's C++ tools, started from an "x64 Native Tools Command Prompt"
- curl comes with the system

Then run this in a clone of the repository:

```sh
perl .claude/skills/carscore/carscore.pl
```

On Windows, run it in Git Bash, which has a perl. Where `perl` isn't found, such as in Visual Studio's command prompt, write `"C:\Program Files\Git\usr\bin\perl.exe"` instead.

**This runs code from CPAN:** perl has to compile each file to show how it reads it, which runs the file's `BEGIN` blocks and loads the modules it uses. Use a virtual machine or a container if you don't want that on your computer.

The first run takes about 10 minutes on a computer with 8 cores, and later ones about 5. Leave the computer alone meanwhile, because other work makes the times worse. Everything that the script downloads, builds and measures goes into the folder `carscore-data`, or the one you give with `--data=<folder>`, and takes up about 1 GB. Delete the folder to get rid of all of it.

`perl .claude/skills/carscore/carscore.pl --help` lists all options, such as the ones that pin the version of a highlighter. It builds perl first if that hasn't happened yet.

## Reading the Table

Each column is a highlighter, and the first four rows below the average are kinds of mistakes: places where the highlighter's color doesn't fit what perl reads there. A mistake counts once, however many files repeat the same line. The percentages compare each number with the largest one in its row. Lower is better everywhere.

The numbers of mistakes depend on the versions of the highlighters, so you should get nearly the same ones as anybody else. A few of the files can only be compiled on some systems, which can change the numbers slightly (see "What It Does"). The times depend on the computer. [SKILL.md](SKILL.md) explains the rows and the rules behind them in detail.

## What It Does

`carscore.pl` builds perl 5.42.3 with a patch that makes its lexer write down what it reads (`masks/token-log.patch`). This perl also runs the other scripts, so your own perl only has to start the first one. `install-modules.pl` installs the two CPAN modules into it that the scripts use, Path::Tiny and strictures. `compute-table.pl` then does these steps, with the scripts in the folder that each one names, and `lib` holds what they share:

1. `corpus`: It downloads the corpus. `releases.txt` pins CPAN releases by version and checksum, and `corpus-list.txt` names the files used from them. The files in `risky-code` were written for the corpus.
2. `highlighters`: It downloads the highlighters, and Node.js to run them. `highlight.js` is the only part that isn't Perl, because VS Code's tokenizers are made for JavaScript. Once the comparison is done, `time-engines.pl` times them.
3. `masks`: It lets perl compile each file, and turns what perl read into a mask, which says for each character of the file whether it belongs to a comment, a string, a number and so on. A few modules with C code have to be compiled first. Where a file needs others that are missing, perl gets empty stand-ins for them. The files that perl can't read even then, 50 to 60 depending on the system, are read by [PPI](https://metacpan.org/pod/PPI) instead.
4. `comparison`: It compares the colors of each highlighter with the masks, and adds up the numbers for the table.

The `results` folder in `carscore-data` has the details of the last run. `masks.txt` there says for each file whether its mask comes from perl alone, from perl with stand-ins or from PPI.

## Measuring Your Own Changes to Caravan's Grammar

The script measures `syntaxes/perl.tmLanguage.json` of your clone, so build that file from `main/main.rb` first. `--grammar=<file>` measures another build.

## Changing the Corpus

1. Add the release to `corpus/releases.txt`, as its SHA-256 checksum and its path below `authors/id` on CPAN. Only `.tar.gz` and `.tgz` files work.
2. Add its files to `corpus/corpus-list.txt`, as `<release>/<path in the release>`.
3. If the files use modules that aren't in the corpus, add their releases to `corpus/releases.txt`, too. Write `compile` behind a release whose modules only work once they are compiled.
