// Highlights Perl files with the tokenizers that VS Code ships, or with tree-sitter. This is the only part of carscore
// in JavaScript, because VS Code's tokenizers only run there. App::Carscore::Highlighting and ::Timing start it.
//
// Usage: node highlight.js <tokens|time> <engine> <grammar.json or .wasm> <file with a list of files>
// The packages of package.json have to be in NODE_PATH.
//
// The engines:
//   js            the JavaScript vscode-textmate with vscode-oniguruma, VS Code's default
//   wasm          the Rust build of vscode-textmate, compiled to WebAssembly, which VS Code uses with
//                 "editor.textMateWebAssembly"
//   tree-sitter   tree-sitter, compiled to WebAssembly
//
// "time" prints the CPU time that highlighting all files took, in seconds. Reading the files and loading the grammar
// aren't included.
//
// "tokens" works with js and tree-sitter, and prints blocks of lines for each file. Each block starts with its name and
// its number of lines:
//   js            "scopes", the lists of scopes that no earlier file had, which are numbered from 0 through all files;
//                 then "lines", with the tokens of each line of the file, as the start and the number of the scopes of
//                 one after the other
//   tree-sitter   "captures", with a capture on each line: its name, the depth of its layer, 1 if its node holds code
//                 that has a layer of its own and 0 otherwise, and the row and column of its start and of its end
const fs = require("fs");

const [task, engine, grammarFile, listFile] = process.argv.slice(2);

async function main() {
    const paths = fs.readFileSync(listFile, "utf8").split("\n").filter(path => path !== "");
    const files = paths.map(path => fs.readFileSync(path, "latin1").split(/\r?\n/));
    const highlighter = engine === "tree-sitter" ? await loadTreeSitter() : await loadTextMate();

    if (task === "time") {
        printCpuSeconds(() => files.forEach(highlighter.highlight));
    } else {
        files.forEach(highlighter.printTokens);
    }
}

function printCpuSeconds(run) {
    const before = process.cpuUsage();
    run();
    const { user, system } = process.cpuUsage(before);
    console.log((user + system) / 1e6);
}

function printBlock(name, lines) {
    const text = [`${name} ${lines.length}`, ...lines].join("\n") + "\n";
    // Write to 1, not to process.stdout.fd, because using process.stdout makes the pipe non-blocking on Linux and macOS,
    // and writeFileSync then fails with EAGAIN when the pipe is full.
    fs.writeFileSync(1, text, "latin1");
}

async function loadTextMate() {
    const { grammar, initialState } = engine === "wasm" ? await loadWithWebAssembly() : await loadWithJavaScript();
    const scopeNumbers = new Map();

    // Makes the call that VS Code makes.
    function highlight(lines) {
        let state = initialState;
        for (const line of lines) {
            state = grammar.tokenizeLine2(line, state).ruleStack;
        }
    }

    function printTokens(lines) {
        const newScopes = [];
        const tokensOfLines = [];
        let state = initialState;
        for (const line of lines) {
            const { tokens, ruleStack } = grammar.tokenizeLine(line, state);
            state = ruleStack;
            const printed = tokens.map(token => `${token.startIndex} ${scopeNumber(token.scopes.join(" "), newScopes)}`);
            tokensOfLines.push(printed.join(" "));
        }
        printBlock("scopes", newScopes);
        printBlock("lines", tokensOfLines);
    }

    function scopeNumber(scopes, newScopes) {
        if (!scopeNumbers.has(scopes)) {
            scopeNumbers.set(scopes, scopeNumbers.size);
            newScopes.push(scopes);
        }
        return scopeNumbers.get(scopes);
    }

    return { highlight, printTokens };
}

async function loadWithWebAssembly() {
    const { loadWASM } = require("vscode-textmate/release/wasm/main.js");
    const { Registry, INITIAL } = await loadWASM(readPackageFile("vscode-textmate/release/wasm/vscode-textmate.wasm"));
    const registry = new Registry({ loadGrammar: readGrammar });
    return { grammar: await registry.loadGrammar("source.perl"), initialState: INITIAL };
}

async function loadWithJavaScript() {
    const { Registry, INITIAL } = require("vscode-textmate");
    const { loadWASM, OnigScanner, OnigString } = require("vscode-oniguruma");
    await loadWASM(readPackageFile("vscode-oniguruma/release/onig.wasm").buffer);
    const oniguruma = {
        createOnigScanner: patterns => new OnigScanner(patterns),
        createOnigString: text => new OnigString(text),
    };
    const registry = new Registry({ onigLib: Promise.resolve(oniguruma), loadGrammar: readGrammar });
    return { grammar: await registry.loadGrammar("source.perl"), initialState: INITIAL };
}

function readPackageFile(name) {
    return fs.readFileSync(require.resolve(name));
}

// The grammars also ask for those of other languages, for code inside of heredocs and the like, and do without them.
async function readGrammar(scope) {
    return scope === "source.perl" ? JSON.parse(fs.readFileSync(grammarFile, "utf8")) : null;
}

async function loadTreeSitter() {
    const { Parser, Language, Query } = require("web-tree-sitter");
    await Parser.init();
    const language = await Language.load(grammarFile);
    const parser = new Parser();
    parser.setLanguage(language);
    const highlights = new Query(language, readQuery(".scm"));
    const injections = new Query(language, readQuery(".injections.scm"));

    function highlight(lines) {
        forEachLayer(lines.join("\n"), () => {});
    }

    function printTokens(lines) {
        const printed = [];
        forEachLayer(lines.join("\n"), (captures, codeNodes, depth) => {
            const codeIds = new Set(codeNodes.map(node => node.id));
            for (const { name, node } of captures) {
                const holdsCode = codeIds.has(node.id) ? 1 : 0;
                const start = `${node.startPosition.row} ${node.startPosition.column}`;
                const end = `${node.endPosition.row} ${node.endPosition.column}`;
                printed.push(`${name} ${depth} ${holdsCode} ${start} ${end}`);
            }
        });
        printBlock("captures", printed);
    }

    // Highlights the text, and then as layers of their own the pieces of Perl code that the injections query finds in
    // it, such as the replacement of an s///e. Calls onLayer with the captures of each layer, the nodes that hold such
    // code, and the layer's depth.
    //
    // Each piece is parsed as a whole, as nvim-treesitter does by setting injection.include-children in its copy of the
    // query. tree-sitter-perl's own query lacks that setting, so editors that use it leave out the variables in the code
    // (https://github.com/tree-sitter-perl/tree-sitter-perl/issues/321).
    function forEachLayer(text, onLayer, depth = 0, piece = undefined) {
        const tree = parser.parse(text, null, { includedRanges: piece && [piece] });
        const codeNodes = findPerlCode(tree);
        const captures = highlights.captures(tree.rootNode);
        onLayer(captures, codeNodes, depth);
        for (const node of codeNodes) {
            forEachLayer(text, onLayer, depth + 1, node);
        }
        tree.delete();
    }

    function findPerlCode(tree) {
        return injections.matches(tree.rootNode)
            .filter(match => match.setProperties?.["injection.language"] === "perl")
            .flatMap(match => match.captures)
            .filter(capture => capture.name === "injection.content")
            .map(capture => capture.node);
    }

    return { highlight, printTokens };
}

// Reads one of the queries next to the grammar: <name>.scm for the highlights, <name>.injections.scm for the
// injections.
// Turns Neovim's #lua-match? into #match?, which web-tree-sitter knows. The queries only use it with patterns that mean
// the same in both.
function readQuery(extension) {
    const query = fs.readFileSync(grammarFile.replace(/\.wasm$/, extension), "utf8");
    return query.replace(/#lua-match\?/g, "#match?");
}

main();
