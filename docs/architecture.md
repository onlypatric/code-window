# Architecture

## Overview

```text
┌──────────────────────── Code Window.app ─────────────────────────┐
│  SwiftUI: window, sidebar, tabs, panels, settings                │
│  AppKit:  text editor (NSTextView), terminal (SwiftTerm)         │
├──────────────────────────────────────────────────────────────────┤
│  Workspace      Syntax         Git          LanguageClient       │
│  files, tree,   tree-sitter    runs git,    LSP over stdio       │
│  watching       highlighting   parses it    (later: DAP)         │
├──────────────────────────────────────────────────────────────────┤
│  Toolchain: finds node, python and git; runs processes           │
└──────────────────────────────────────────────────────────────────┘
        │                │                   │
      git          language servers           zsh
```

Git, language servers and shells are separate processes. If one crashes, the
app restarts or reports it and your edits are safe.

## Modules

The app target holds the views. Everything without a user interface goes in one
local Swift package, `Packages/CodeWindowCore`, with a target per area. That
keeps the logic testable without launching the app.

| Module | Responsibility | Depends on |
| --- | --- | --- |
| `Toolchain` | Shell environment, finding tools, running processes | swift-subprocess |
| `Workspace` | File tree, file watching, documents, search | `Toolchain` |
| `Syntax` | Parsing and highlighting | SwiftTreeSitter, grammars |
| `GitClient` | Git commands and parsing their output | `Toolchain` |
| `LanguageClient` | Language Server Protocol client | `Toolchain` |

The terminal is mostly views, so it stays in the app target and uses SwiftTerm
directly. See [Terminal](terminal.md).

## State

- State lives in `@Observable` classes on the main actor. No Combine.
- One `WorkspaceModel` per window owns the tree, tabs, Git state and language
  servers. Closing the window frees all of it.
- File reading, search, parsing and process output happen off the main actor
  and deliver finished results to it.

A tab is either a file or a shell, the same model ShellSwift uses:

```swift
enum Tab: Identifiable {
    case file(Document)
    case terminal(TerminalSession)
}
```

## Editor

The editor is an `NSTextView` using TextKit 2, wrapped for SwiftUI. TextKit 2
lays out only the visible area, which is what makes large files practical.

Rules that keep it fast:

1. **The text storage is the only copy of the text.** ShellSwift's editor
   copies the whole string into SwiftUI state on every edit. That is fine for
   small config files but not here. SwiftUI only sees small facts such as
   "has unsaved changes" and the cursor position.
2. **Never touch `layoutManager`.** Reading that property switches the text
   view to the older TextKit 1 for good. Use `textLayoutManager`.
3. **Highlighting changes colors only**, never text, and only for the visible
   range plus a margin.
4. **Edits are sent on as ranges**, both to tree-sitter and to language servers.

Keep the good parts of ShellSwift's `TextDocument`: the check for changes on
disk, refusing binary files, turning off smart quotes, and writing in place so
permissions are kept.

Syntax colors come from tree-sitter, through
[SwiftTreeSitter](https://github.com/ChimeHQ/SwiftTreeSitter).
[Neon](https://github.com/ChimeHQ/Neon) connects it to `NSTextView`. Neon's
README installs from its main branch, so pin an exact commit. Milestone 1
starts with a short trial. If Neon flickers or misbehaves, use SwiftTreeSitter
directly.

## Watching files

One FSEvents stream per workspace watches the folder. Events are grouped over a
short delay, then refresh only the expanded folders they touch, the open files,
and Git status. Changes inside `node_modules` and similar folders are dropped
early, because an `npm install` can produce tens of thousands of them.

## Finding tools

Apps opened from the Dock don't get the `PATH` from your shell. Tools installed
by nvm, pyenv or Homebrew are invisible to them. On the development Mac, `node`
comes from nvm and is only found from a login shell.

So `Toolchain` does this:

1. Runs the user's login shell once in the workspace folder, off the main
   actor and with a timeout, and reads the resulting environment.
2. Caches it per workspace, with a "Reload Environment" command.
3. Looks for each tool in the project first (`node_modules/.bin`, `.venv/bin`),
   then in that environment.
4. If a tool is missing, says so once and shows the install command. It never
   installs anything without asking.

nvm doesn't switch versions by folder on its own, so `.nvmrc` needs explicit
handling.

## Security

**App Sandbox is off, Hardened Runtime is on.** An editor with a terminal has to
run arbitrary programs and reach the whole disk. ShellSwift does the same. This
rules out the Mac App Store, which is fine: the app is for personal use.

**Folders start untrusted.** Opening a project can run code from it:
`node_modules/.bin` programs, a `.venv` interpreter, ESLint configs, and even
Git, because a repository's own config can name programs to run. The first time
a folder is opened, the app asks whether you trust it. Until you do, you can
browse, edit and search, but no project tool, language server, or Git command
runs. Reading the shell environment in the folder also waits for trust, since
tools such as direnv react to the current folder.

**Terminal output is untrusted.** It can't open files or run commands without a
secret token. ShellSwift's `edit` command already works this way.

**The preview is a web page.** It gets no access to the app or to files outside
the workspace.

## Decisions

| Decision | Why | Alternative rejected |
| --- | --- | --- |
| SwiftUI shell, AppKit editor and terminal | Native look with little code; full control where typing speed matters | SwiftUI `TextEditor`: not enough control over layout and gutters |
| `NSTextView` with TextKit 2 | Input methods, accessibility, undo and spelling come for free | Custom Metal text view: fastest, but all of that must be rebuilt |
| tree-sitter | Updates as you type, tolerates broken code, handles CSS in HTML | Regex grammars: slower and less accurate |
| Run the `git` command | Same behavior, config, hooks and credentials as your terminal | libgit2: another dependency, with gaps in hooks and credentials |
| Language servers | The same intelligence VS Code uses, without VS Code | Writing our own analysis: far too large |
| Own window model, not `DocumentGroup` | The unit is a folder, not a file | `DocumentGroup`: one window per file |
| macOS only | Terminal, Git and servers need processes | iPad and Vision: can't run them |

## Project settings

The template's settings didn't fit this app. Milestone 0 changed them:

| Setting | Template | Now |
| --- | --- | --- |
| `ENABLE_APP_SANDBOX` | `YES` | `NO` |
| `SUPPORTED_PLATFORMS` | iPhone, iPad, Mac, Vision | `macosx` |
| `SDKROOT` | `auto` | `macosx` |
| `PRODUCT_BUNDLE_IDENTIFIER` | `devplaceholder…` | `app.codewindow.CodeWindow` |
| `SWIFT_VERSION` | `5.0` | `6.0`, for full concurrency checking |

## Testing

- **Unit tests** with Swift Testing for the core package: Git output parsing,
  file tree updates, LSP messages, tool lookup.
- **Git tests** run against temporary repositories, not mocks.
- **UI tests** with XCUIAutomation for the main paths: open a folder, edit and
  save, run a command, commit.
