# Languages

Language support comes in three layers. Each works without the ones after it.

1. **Syntax** (built in): highlighting, indentation, brackets, folding.
2. **Language servers** (separate programs): completion, errors, hover,
   definitions, rename, formatting.
3. **Actions**: run, test, preview, debug.

## Which tools

| Language | Server | Format and lint | Needs Node |
| --- | --- | --- | --- |
| TypeScript, JavaScript, React | TypeScript 7 | Prettier, ESLint | Prettier and ESLint do |
| HTML, CSS, JSON | `vscode-langservers-extracted` | Prettier | Yes |
| Python | ty | Ruff | No |
| Shell | `bash-language-server` | ShellCheck, shfmt | Server only |

Native servers were picked where a good one exists, because servers can use more
memory than the editor itself.

- **TypeScript 7** is the rewrite in Go, stable since July 2026, and speaks the
  Language Server Protocol itself. Vue, Svelte, Astro and Angular templates
  still depend on TypeScript 6, so they are out of scope for now.
- **ty** (Astral) reached 1.0 in December 2026. In one independent test of 201
  files it used about 75 MB, against 536 MB for Pyright. That measured a
  command-line check, not a running server, so measure again in the app.
  Pyrefly is the fallback, and uses the same protocol.

### Installing tools

The first time a file needs a server that isn't there, the tab bar shows an
**Install** button. Nothing is downloaded without a click, and highlighting and
editing never wait for it.

Everything goes into `~/Library/Application Support/CodeWindow/tools`, so nothing is
installed globally and no project is changed. Delete the folder to start over.

| Tools | Installed with | Found first in |
| --- | --- | --- |
| TypeScript 7 | npm | The project's `node_modules`, if it's version 7 |
| HTML, CSS and JSON servers | npm | The app's folder only |
| ty, Ruff | pip, in an environment of their own | The project's `.venv` or `venv` |

A project on TypeScript 6 or older gets the app's version 7, whose errors can differ
from the project's own build.

## Language server client

`LanguageClient` speaks JSON-RPC over standard input and output, off the main
actor. `CodeIntelligence` in the app has one set of servers per window. They only
start in trusted folders.

Working: errors, completion with automatic imports, hover, definition, references,
rename, formatting, quick fixes, and symbols of a file or the whole project.
Later: signature help, inlay hints, semantic colors.

- Several servers can serve one file. Python uses ty and Ruff together, and the
  results are merged.
- Edits are sent as ranges. Questions send pending edits first, and outdated ones
  are cancelled.
- A crashed server restarts up to three times. After that the tab bar offers it.
- Changes made outside the app, such as switching branches, are passed on.
- Rename never touches `node_modules` or files outside the folder.

### Things to know before changing it

1. **TypeScript 7** is started as `tsc --lsp --stdio`, using the program inside
   `@typescript/typescript-darwin-arm64` so Node isn't needed.
2. **Answer settings requests with `{}`**, never `null`. The CSS server crashes on it.
3. **The web servers only complete if snippets are supported.** `Snippet` turns
   them into plain text.
4. **`useAliasesForRenames` is off.** Otherwise renaming an import only gives it another
   name in that file.
5. **TypeScript 7 only offers fixes for missing imports so far.** The app makes the
   spelling fix itself, from "Did you mean" in the message.
6. **ty checks code without type hints too**, and can report a lot in older
   projects. `[tool.ty.rules]` in `pyproject.toml` turns rules off.
7. **TypeScript's memory is what it needs.** Go's `GOGC` and `GOMEMLIMIT` saved less than
   5% on VS Code's source and made it slower, so they aren't set.

Files that aren't open are checked with the command line tools instead, because
that covers a whole project reliably. See
[Problems in the whole project](features.md#problems-in-the-whole-project).

## Web

### Editing

- One file can mix languages: CSS and JavaScript in HTML, HTML in JSX.
  tree-sitter handles this with injections.
- Automatic closing and paired renaming of tags.
- Emmet abbreviations (`ul>li*3`). The original is a JavaScript library, which
  can run in the system's JavaScriptCore without Node.

### Running

Scripts from `package.json` appear in the Run menu. The lockfile picks npm, pnpm,
yarn or bun. Each script runs in a shell tab.

### Live preview

A preview beside the editor, made with WebKit's SwiftUI `WebView` and `WebPage`:

- **Projects with a dev server** (Vite, Next.js): the app notices the local
  address in the terminal output and offers to open it. The server does its own
  hot reload.
- **Plain HTML**: served by a small local server inside the app that only accepts
  connections from this Mac, and reloads on save.
- Width presets for phone, tablet and desktop.
- Marked as inspectable, so Safari's Web Inspector provides the developer tools
  from its Develop menu. A built-in copy isn't planned.
- The preview is Safari's engine. An "Open in Browser" button covers Chrome and
  Firefox testing.

## Python

### Environments

Looked for in this order:

1. The choice saved for this workspace
2. `.venv` or `venv` in the folder
3. The uv, Poetry or Conda environment for the project
4. `python3` on the `PATH`

The current one is shown in the toolbar for Python files, and changing it
restarts the servers. New shell tabs activate it.

### Tools

- **Ruff** formats, sorts imports and lints, through its own language server.
- **pytest** tests are listed in the sidebar and can be run one by one or
  together, with results in the gutter.
- **Run File** runs the current file in a shell tab with the chosen interpreter.

Notebooks aren't planned.

## Shell scripts

- Covers `.sh`, `.bash` and `.zsh`, `.zshrc` and similar files, and any file
  whose first line names a shell.
- **Run** uses the shell named in the first line. Without one, it uses `sh` for
  `.sh`, and says so.
- **Make Executable** is offered when a script with a `#!` line isn't.
- ShellCheck covers `sh`, `bash`, `dash` and `ksh`, but **not zsh**. For zsh
  scripts the app runs `zsh -n`, which only finds syntax errors.
- shfmt formats on request or on save.

## Debugging

A later milestone, using the Debug Adapter Protocol, which is close to the
language server one:

| Target | Adapter |
| --- | --- |
| Python | debugpy, started with `python -m debugpy.adapter` |
| Node, Chrome | js-debug, the standalone `js-debug-dap` release from Microsoft |

js-debug opens a new connection for each child process, so the client has to
support several sessions. Start with Python, which is simpler.

## Sources

Checked on 28 December 2026. Several are third-party articles, so confirm
versions before depending on them.

- [TypeScript 7 release](https://typescriptpro.com/blog/typescript-version-7-2026-07-08)
  and [migration notes](https://butlermindhub.com/blogs/typescript-7-migration-guide-go-compiler)
- [ty, Pyright and Pyrefly memory test](https://dev.to/aleksei_aleinikov/ty-10-vs-pyrefly-vs-zuban-vs-pyright-vs-mypy-the-python-type-checker-benchmark-2k3j)
- [Pyrefly's comparison](https://pyrefly.org/blog/speed-and-memory-comparison/)
- [Debug adapter setup](https://codeberg.org/mfussenegger/nvim-dap/wiki/Debug-Adapter-installation)
