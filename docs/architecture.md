# Architecture

## Overview

```text
┌──────────────────────── Code Window.app ─────────────────────────┐
│  SwiftUI: window, sidebar, tabs, settings                        │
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
| `Syntax` | Highlighting, typing rules, line positions | SwiftTreeSitter, grammars |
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

1. **The text storage is the main copy of the text.** SwiftUI only sees small
   facts such as "has unsaved changes" and the cursor position. The highlighter
   keeps one more copy, because it parses in the background while you type.
2. **Never touch `layoutManager`.** Reading that property switches the text
   view to the older TextKit 1 for good. Use `textLayoutManager`.
3. **The view's width is set by hand,** from the longest line. With
   `isHorizontallyResizable`, TextKit 2 measures every following line after each
   key press, which took over 100 ms in a 1 MB file.
4. **Highlighting changes colors only**, never text, only near the visible
   range, and only where a color differs.
5. **Edits are sent on as ranges**, both to tree-sitter and to language servers.

Each document owns its editor view, so the cursor, scroll position and undo
history survive switching tabs.

Saving checks for changes on disk first, and writes in place so permissions are
kept. Binary files are refused, and automatic corrections are off.

### Highlighting

Syntax colors come from tree-sitter, through
[SwiftTreeSitter](https://github.com/tree-sitter/swift-tree-sitter), in a
background actor. Two findings from the trial in milestone 1:

- **Neon isn't used.** It has no suitable tagged release, and SwiftTreeSitter
  alone was fast enough.
- **SwiftTreeSitter's layers aren't used either.** After edits they gave
  outdated results for code inside HTML and Markdown. Instead, embedded code is
  parsed again each time, only where it's visible. A test makes 150 random edits
  per language and compares the result with parsing from scratch.

The grammars are pinned to exact versions, and their queries are copied into
`Syntax/Queries`. JavaScript, CSS and Python stay on 0.23, because the package
files of 0.25 leave out a source file and don't link.

### Tabs, panes and memory

A window's layout is a tree of splits (`PaneTree`, in `Workspace`), and each
pane has its own tabs. The panes are drawn as siblings at frames worked out
from the tree, so splitting never rebuilds the views already there.

Tabs are dragged with a SwiftUI `DragGesture`, not the system's drag and drop:
it moves tabs between panes the same way it reorders them, and the text views
don't take the drop as text. Where panes and tabs are is asked of small AppKit
views behind them.

SwiftUI can keep the items of a list after they're gone. Views inside the tab
bar's `ForEach` must not hold a `Document` or a `TerminalSession`, only its ID
and plain values. Otherwise closed tabs stay in memory.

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
