# How carscore Measures

carscore measures, character by character, where each grammar's colours disagree with what perl's own lexer reads there, over the files in `share/corpus/corpus-list.txt`, and prints a tab-separated table:

```
Mistake Types	perl-lsp-rs grammar alone	+ semantic tokens (as shipped)	+ tokens, perl-lsp#10191 fixed	tree-sitter-perl	Better Perl Syntax	Caravan
Average of the four mistake percentages	...
Code coloured as string/regex/comment	...
String/regex/POD/heredoc coloured as code	...
Wrong kind of string	...
Numbers/variables coloured as other code	...
Time to highlight the corpus, JavaScript tokenizer	...
Time to highlight the corpus, WebAssembly tokenizer	...
```

The modules named below are in `lib/App/Carscore`, the other files in `share`.

Each column holds only mistakes that this highlighter itself makes. Where the reference is wrong, it is corrected, so that its misreadings count against nobody.

Tables made before the evening of 2026-12-24 compared with PPI instead of perl, so their numbers can't be compared with newer ones. Tables made before 2026-12-25 left out the 159 files that perl can't compile as they are, so newer ones cover slightly more code.

Each mistake counts once: the same kind of mistake in the same place of lines with the same text, apart from indentation, is one, however many files have that line. Copied code would otherwise count many times. Tables made before 2026-12-24 counted every repeat; `perl bin/carscore summary --table --repeats <names>` still does, from the same run (the names are in `App::Carscore`, at the end of `make_table`).

Numbers are always in thousands: rounded to one significant digit below 1,000 (`0.8k`, `0.006k`), and rounded up to whole thousands above (`2k` for 1,152). The shares come from the exact numbers. Each is followed by its share of the largest number in its row in whole percent, such as `327k (44%)`, and `<1%` for shares that would round to 0. The first row averages each column's four shares, unrounded, as one score.

The two time rows give the CPU time spent highlighting the whole corpus, one for each of the TextMate tokenizers VS Code ships: the JavaScript one, its default, and the WebAssembly one, which `editor.textMateWebAssembly` turns on and which Microsoft gives to some users as an experiment. Quote both, because they rank the grammars differently. They colour alike, so the mistakes are counted only once.

- The times come from `Timing`, which on Windows gives each worker a physical core of its own. Each number is the fastest of three rounds (`--rounds`), because other load on the machine only ever adds time. Reading files and loading the grammar aren't included. Differences of a few percent can still be noise on a busy machine; `time-js.txt` and `time-wasm.txt` in the results folder have every round.
- tree-sitter has a parser of its own, so its column shows the same time in both rows: parsing and running the highlights and injections queries, also on the code in each `s///e`. It runs as WebAssembly here, so editors that run tree-sitter natively, such as Neovim, are faster than the column suggests.
- The semantic-token columns add the server's answer times, measured once as elapsed time, with one server for every two logical CPUs. That makes them less steady than the others. On Windows on ARM64, the server is the one for x64, which runs more slowly there. Tables made before the evening of 2026-12-25 have about 25 s more there, because the JavaScript client that measured the answers then added its own waiting.

## What it measures

It takes about 5 minutes, of which about 3 are timing, and about 5 more when it has to build perl or read the corpus afresh. Run nothing else heavy meanwhile, because it would distort the times. It starts one `perllsp` for every two logical CPUs, hidden and with dialog boxes for crashes suppressed, so nothing appears on the desktop.

These are the defaults, and the options to change them:

- Caravan: the latest Marketplace release; `--caravan` pins it. `--grammar=<file>` measures a build of the grammar instead, such as `syntaxes/perl.tmLanguage.json` in a checkout, or one saved with `git show <commit>:syntaxes/perl.tmLanguage.json`. The output then names the checkout's commit, and mentions uncommitted changes.
- perl-lsp-rs: the latest Marketplace extension (for the grammar) and the latest GitHub release of its server (for the semantic tokens), with the checksum checked. `--extension` and `--server` pin them, such as `0.17.0`.
- Better Perl Syntax: the latest Marketplace release; `--jeff` pins it. Release 1.0.17 has the same grammar as Jeff's `master`.
- tree-sitter-perl: the `tree-sitter-perl.wasm` of the latest GitHub release of tree-sitter-perl/tree-sitter-perl, with the `queries/highlights.scm` and `queries/injections.scm` of the same tag, run through `web-tree-sitter`; `--tree-sitter` pins it. Editors may ship their own Perl queries instead, so this column is tree-sitter-perl with its own query. `@CAPTURE_KINDS` in `Highlighting` maps the query's captures to the kinds of `kind_of`; where captures nest, the outer string, regex or comment wins, as the outermost scope does for TextMate grammars.
- tree-sitter-perl's injections: `highlight.js` highlights the replacement of an `s///e` (with exactly one `e`) as Perl, because `injections.scm` hands it to the Perl grammar. Code that nothing captures there keeps the colour of the replacement, the one for strings, as in editors. The other injections (comments, POD and heredocs named after a language) are left out, because their text counts as comment, POD or heredoc whatever is highlighted inside. Tables made before 2026-12-24 ran without injections and counted all code in an `s///e` as string: 6,300 distinct mistakes in the "Code coloured as string/regex/comment" row, against 33 with them.
- The whole replacement is parsed, variables included, as in Neovim, where nvim-treesitter's copy of the query sets `injection.include-children`. tree-sitter-perl's own query (2.1.4) lacks that setting (reported as [tree-sitter-perl#321](https://github.com/tree-sitter-perl/tree-sitter-perl/issues/321)), so an editor that uses it unchanged would leave out the replacement's child nodes, and see only `->version` in `s/VERSION/$self->version/e`. Measured that way, the row has 431 mistakes instead of 33.
- perl: the patched perl 5.42.3 that `bin/carscore` builds in the data folder, and builds again when `token-log.patch` changes. Its logs of what it read in each file stay in the data folder, too, until the patch, the corpus or a module that has a say in them changes. Until 2026-12-25 it was Cygwin's perl 5.32.1. On the same computer, 9,276 of the 9,336 masks from the new one were identical to those from the old one, and the other 60 come from PPI, 40 more than before. Caravan's numbers didn't change, and the others' changed by 3 at most.

carscore prints the versions it used, how many masks come from perl alone, from perl with stand-ins and from PPI, and stops when a file has none; quote the table with its date and those versions.

## Reading the result

- The reference is what perl's lexer read while compiling the file: `token-log.patch` makes it write down where each comment, POD block, quote, heredoc, number and variable starts and ends, and `Masks::FromPerl` turns that into a mask with one letter per character. So a disagreement is the grammar's, unless the mask maker has a bug or the two only cut a token at different places.
- Files that perl can't compile as they are, mostly because a module they load isn't installed, are read by perl once more with `StandIns.pm`, which gives it empty stand-ins for the missing modules and keeps the program from ending early. The logs of these runs are in `with-stand-ins` in the `logs-…` folder of the data folder.
- PPI is the fallback for the files that perl can't read even then. `Masks::FromPPI` writes down what PPI reads, and `Masks::PPIToPerl` turns that into the letters of `Masks::FromPerl` and corrects the known places where PPI reads something differently from perl.
- When a highlighter has a mistake in a file marked "PPI" in `masks.txt`, check that the highlighter is wrong there and not PPI. If it is PPI, add the correction to `Masks::PPIToPerl` and measure again.
- Some places have two right answers, and count as a mistake only when the colour fits neither: the handle in `<$fh>` may have the colour of the variable or of the `<...>`, a word before `=>` or alone in a subscript may be a word or a string, and a comment in a regex may be a comment or part of the regex. Picture lines of formats may be strings or have no colour. The rules are in `mistake_class` in `Highlighting`.
- Variables and code inside strings and regexes count as part of these, while the code in an `s///e` counts as code.
- Until 2026-12-24 PPI was the reference for all files. It misreads some code itself: of Caravan's last 1,150 places in the "String/regex/POD/heredoc coloured as code" row, 878 were handles in `<$fh>` and 272 were PPI misreads such as `*" ;` in `English.pm` and `undef %/;`. To compare perl's masks with PPI's again, make PPI's with `perl bin/carscore ppi-masks <folder> <list of files>`, and compare them with `perl bin/carscore compare-masks masks <folder>`.
- "+ tokens, perl-lsp#10191 fixed" is a simulation: `--cut-functions` cuts each `function` token to the function's name, as a fix for EffortlessMetrics/perl-lsp#10191 would. Once a release fixes that, the shipped column already shows it, and the simulated one can go.
- To see examples behind a number, use a filter, for example `perl bin/carscore mistakes "--show=^[nvgw] -> (pod|comment|data|heredoc|regexp|string|readline)$" --samples=10 grammars/caravan.json`, and `--server-tokens` (and `--cut-functions`) for the semantic-token columns. For tree-sitter, pass `grammars/tree-sitter-perl.wasm`. `perl bin/carscore summary perl-lsp-rs tree-sitter-perl jeff caravan` without `--table` shows the full breakdown by what perl saw, with exact numbers. Both look at the last run, so name its data folder with `--data` if it isn't the default one.

## The corpus

`releases.txt` pins 1,111 releases on CPAN by path and checksum, and `corpus-list.txt` names the 9,332 files used from them, as `<release>/<path in the release>`. `Corpus` downloads them. 581 of the files come from perl 5.32.1 itself, the others are mostly modules, and PPI's tests are among them. 145 of the releases have no file in the list and are only there because the others use their modules. `Corpus::Compile` compiles the ones marked with "compile", without which hundreds of files couldn't be read. On 2026-12-25, 8,659 masks came from perl alone, 617 from perl with stand-ins and 60 from PPI on Windows, and 8,688, 597 and 51 on Linux (Debian). 9,332 of the 9,336 masks were identical on both, and all numbers of mistakes were the same.

Until 2026-12-25 the corpus was the modules installed on the author's computer, 10,162 files. Most of those that are gone were perl's generated Unicode tables and a second copy of PPI. Older tables cover them, so their numbers can't be compared with newer ones.

Four more files, in `share/corpus/risky-code`, are written for the corpus: rare quoting that real files hardly have, such as `m xabcx`, `getcwd'PARENT` or several heredocs with the same label, next to ordinary code that a rule for it could mistake for such quoting, such as `$point->y if $visible`. They show when a rule for the one breaks the other. When adding to them, make sure that the patched perl accepts the file with `-c` (`bin/perl` in the `perl-…` folder of the data folder), so that perl judges it and not PPI.

Caravan gets 7 lines in them wrong, so its score isn't 0, even when nothing else is wrong:

- 3 lines of plain replacements that go on over several lines, and 2 of a method `m` whose `->` stands on the line before. A TextMate grammar sees one line at a time, so it can't know that no `/e` follows, or that an `->` came before.
- 2 lines behind heredoc texts that have the label of another heredoc from the same line alone on a line. That would take a rule that counts all markers on the line, and it would run on through the file when one of them is in a string.
