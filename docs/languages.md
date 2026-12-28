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

### To check before building

- The exact command that starts TypeScript 7's server. The preview used
  `tsgo --lsp --stdio`; the stable package renamed the program to `tsc`, and the
  matching option wasn't confirmed.
- What to do in projects that pin TypeScript 6 or older, whose `tsc` has no such
  server. Plan: use a separate copy of TypeScript 7 for the editor and say so,
  since its errors may differ from the project's own build.

### Installing tools

On the development Mac (28 December 2026), Node 24 is present through nvm and
Python 3.12 is installed. Every other tool in the table was missing. The app has
to handle that well:

- Use the project's own copy first, then one on the `PATH`.
- If neither exists, show one message with an Install button and the exact
  command. Nothing is installed without a click.
- Highlighting and editing never wait for any of this.

## Language server client

- JSON-RPC over standard input and output, with messages handled off the main
  actor.
- A server starts when the first file of its language opens, and stops a few
  minutes after the last one closes.
- Several servers can serve one file. Python uses ty and Ruff together, and
  results are merged.
- Edits are sent as ranges after a short pause. Completion requests send pending
  edits first, and outdated requests are cancelled.
- Positions count UTF-16 units by default in the protocol, which matches
  `NSString`.
- A crashed server restarts up to three times, then the app shows an error with
  its log.

First version: diagnostics, completion, hover, definition, references, rename,
formatting, code actions, document symbols. Later: signature help, inlay hints,
semantic colors.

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
