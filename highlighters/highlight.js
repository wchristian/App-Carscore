// Highlights files with the tokenizers that VS Code ships or with tree-sitter, which only run in JavaScript. Highlighting.pm and time-engines.pl
// start it, and do everything else.
// Usage, with the packages of package.json in NODE_PATH: node highlight.js <tokens|time> <engine> <grammar.json or .wasm> <list of files>
// The engine is "js" for the JavaScript vscode-textmate with vscode-oniguruma, "wasm" for the Rust build of vscode-textmate compiled to
// WebAssembly, which VS Code uses with "editor.textMateWebAssembly", or "tree-sitter".
// "time" prints the CPU time that highlighting took, in seconds, without reading the files and loading the grammar. It makes the call that VS Code
// makes, tokenizeLine2.
// "tokens", which works with "js" and "tree-sitter", prints for each file:
//   js: "scopes <count>" and the lists of scopes that are new, one per line, which are numbered from 0 through all files; then "lines <count>" and
//       for each line of the file the start and the number of the scopes of each token
//   tree-sitter: "captures <count>" and per line a capture: its name, the depth of its layer, 1 if its node holds code that has a layer of its own
//       and 0 otherwise, and the row and column of its start and end
const fs = require("fs");

const [task, engine, grammarFile, listFile] = process.argv.slice(2);
const print = lines => fs.writeFileSync(1, lines.map(line => `${line}\n`).join(""), "latin1");

async function main() {
    const files = fs.readFileSync(listFile, "utf8").split("\n").filter(file => file);
    const texts = files.map(file => fs.readFileSync(file, "latin1").split(/\r?\n/));
    const highlight = await (engine === "tree-sitter" ? loadTreeSitter() : loadTextMate());
    const begin = process.cpuUsage();
    for (const lines of texts) highlight(lines);
    const { user, system } = process.cpuUsage(begin);
    if (task === "time") print([(user + system) / 1e6]);
}

async function loadTextMate() {
    const [grammar, initial] = await (engine === "wasm" ? loadWithWebAssembly() : loadWithJavaScript());
    const tokenize = task === "time" ? "tokenizeLine2" : "tokenizeLine", numbers = new Map();
    return lines => {
        let stack = initial;
        const tokensOfLines = lines.map(line => {
            const result = grammar[tokenize](line, stack);
            stack = result.ruleStack;
            return result.tokens;
        });
        if (task === "time") return;
        const known = numbers.size;
        const numberOf = scopes => numbers.get(scopes) ?? numbers.set(scopes, numbers.size).size - 1;
        const printed = tokensOfLines.map(tokens => tokens.map(token => `${token.startIndex} ${numberOf(token.scopes.join(" "))}`).join(" "));
        print([`scopes ${numbers.size - known}`, ...[...numbers.keys()].slice(known), `lines ${printed.length}`, ...printed]);
    };
}

const loadGrammar = async scope => scope === "source.perl" ? JSON.parse(fs.readFileSync(grammarFile, "utf8")) : null;

async function loadWithWebAssembly() {
    const wasm = await require("vscode-textmate/release/wasm/main.js").loadWASM(fs.readFileSync(require.resolve("vscode-textmate/release/wasm/vscode-textmate.wasm")));
    return [await new wasm.Registry({ loadGrammar }).loadGrammar("source.perl"), wasm.INITIAL];
}

async function loadWithJavaScript() {
    const textmate = require("vscode-textmate"), oniguruma = require("vscode-oniguruma");
    await oniguruma.loadWASM(fs.readFileSync(require.resolve("vscode-oniguruma/release/onig.wasm")).buffer);
    const onigLib = Promise.resolve({ createOnigScanner: patterns => new oniguruma.OnigScanner(patterns), createOnigString: text => new oniguruma.OnigString(text) });
    return [await new textmate.Registry({ onigLib, loadGrammar }).loadGrammar("source.perl"), textmate.INITIAL];
}

// Highlights a text in layers: first the text itself, then each piece of Perl code that the injections query finds inside of it, such as the
// replacement of an s///e.
// Reads the queries from the files next to the grammar: <name>.scm for the highlights and <name>.injections.scm for the injections.
async function loadTreeSitter() {
    const { Parser, Language, Query } = require("web-tree-sitter");
    await Parser.init();
    const language = await Language.load(grammarFile), parser = new Parser();
    parser.setLanguage(language);
    // Read Neovim's #lua-match? as #match?, which web-tree-sitter knows; the query only uses it with patterns that mean the same in both.
    const loadQuery = extension => new Query(language, fs.readFileSync(grammarFile.replace(/\.wasm$/, extension), "utf8").replace(/#lua-match\?/g, "#match?"));
    const highlights = loadQuery(".scm"), injections = loadQuery(".injections.scm");

    function highlightLayer(text, printed, depth = 0, includedRanges = undefined) {
        const tree = parser.parse(text, null, { includedRanges });
        const injected = injections.matches(tree.rootNode).filter(match => match.setProperties?.["injection.language"] === "perl")
            .flatMap(match => match.captures.filter(capture => capture.name === "injection.content").map(capture => capture.node));
        const captures = highlights.captures(tree.rootNode);
        if (task === "tokens") {
            const holdsCode = new Set(injected.map(node => node.id));
            for (const { name, node } of captures) {
                const { startPosition: start, endPosition: end } = node;
                printed.push(`${name} ${depth} ${+holdsCode.has(node.id)} ${start.row} ${start.column} ${end.row} ${end.column}`);
            }
        }
        // Parse the whole node, as nvim-treesitter does by setting injection.include-children in its copy of the query. Without that setting,
        // which tree-sitter-perl's own query lacks (https://github.com/tree-sitter-perl/tree-sitter-perl/issues/321),
        // editors leave out the node's children, so that the parser sees code without its variables.
        for (const node of injected) highlightLayer(text, printed, depth + 1, [node]);
        tree.delete();
    }

    return lines => {
        const printed = [];
        highlightLayer(lines.join("\n"), printed);
        if (task === "tokens") print([`captures ${printed.length}`, ...printed]);
    };
}

main().catch(error => { console.error(error); process.exit(1); });
