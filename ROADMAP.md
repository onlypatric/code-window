# Roadmap

**VS Code, but a Mac app: simpler, and fast enough that you set the pace.**
Made for Python, shell scripts and web development.

## Rules that come before any feature

1. **Speed wins.** A feature that makes typing, opening or switching noticeably
   slower doesn't ship. Targets are in [Performance](docs/performance.md).
2. **Nothing runs until it's needed.** No indexing at launch, no background
   work for panels that are closed.
3. **No new dependency** when AppKit, SwiftUI or a language server can do it.
4. **Problems are impossible to miss,** and one click or key from the code.
5. **Every command is in the menu bar,** with a shortcut that works on
   non-US keyboards. Never take a key that types a character
   (on many layouts `[ ] { } @ # \ | ~` and the backtick need ⌥).

## Already there

Folder window and file explorer · tabs with preview · tree-sitter highlighting ·
auto-indent, bracket pairs, comment toggle · find and replace · Open Quickly ·
search in folder · zsh terminal tabs and `edit FILE` · Run for shell scripts ·
Git tab with graph, commit, branch, merge, conflicts, undo · completion, hover,
errors, go to definition, references, rename, format, quick fix for Python and
web.

---

## Now: the things your hands expect

### Typing
- [x] Type `` ` `` and `~` everywhere
- [x] ⌥↑ / ⌥↓ move the line or selected lines
- [x] ⇧⌥↑ / ⇧⌥↓ duplicate the line or selected lines
- [x] Tab / ⇧Tab indent and outdent lines
- [x] ⇧⌘K delete line
- [x] ⌘Return new line below, ⇧⌘Return above
- [x] ⌘X / ⌘C with nothing selected take the whole line
- [x] Home behavior: ⌘← goes to the first non-space, then to column 1
- [x] ⌃⇧J join lines
- [x] Highlight the matching bracket
- [x] Highlight other uses of the selected word
- [x] Trim trailing spaces and end with a newline on save

### Multiple cursors
- [x] ⌘D select next occurrence
- [x] ⇧⌘L select all occurrences
- [x] ⌥-click adds a cursor, ⌥⌘↑ / ⌥⌘↓ add one above or below
- [x] Column selection by ⌥-drag

### Split panes
- [x] Up to 4 columns and 4 rows, mixed freely
- [x] Drag a tab to an edge of a pane to split there, to the middle to move it
- [x] Drag a file from the explorer the same way
- [x] Drag the dividers to resize; double-click to even them out
- [x] ⌘\ split right, ⇧⌘\ split down (menu items too, for layouts without `\`)
- [x] ⌃⌘arrows move focus between panes
- [x] A pane closes itself with its last tab
- [x] Terminals and Git sit in panes like any file
- [x] The same file in two or more panes
- [x] Zoom one pane to the whole window and back (⌃⌘Return)

## Next: see problems at a glance

- [x] Error and warning count in the toolbar; click to list them
- [x] F8 / ⇧F8 next and previous problem
- [x] The message written after the line, dimmed
- [x] Colored marks on tabs
- [x] Colored marks on files and folders with problems
- [x] Problems for files that aren't open (⌃⌘3 checks the project)
- [x] Marks beside the scroll bar showing where problems and changes are
- [x] Marks there for search matches too
- [x] ⌘-click a `file:line` in a terminal to jump there
- [x] Copy problems, or a failed run, ready to paste to Claude (⌃⌘C)
- [x] Python traceback lines become links in the Run panel
- [x] ShellCheck for shell scripts, ESLint for web, in the project check
- [x] Show their findings as you type

## Next: get anywhere in two keys

- [x] Command palette (⇧⌘P), listing every menu command
- [x] Reopen closed tab (⇧⌘T)
- [x] A list of recent folders
- [x] Restore tabs, panes and cursor after relaunch, and reopen the last folder
- [x] Replace in folder, one file or all
- [x] Show each replacement before it is made
- [x] Breadcrumb of folder and symbol above the editor
- [x] Outline of the file in the sidebar
- [x] ⌃Tab to the most recently used tab

## Python

- [x] Run file (⌘R), with the project's virtual environment
- [x] Run the selection or the line (⇧⌘R)
- [x] Choose a different virtual environment
- [x] Format and sort imports with Ruff on save (Run menu, off at first)
- [x] Parameter hints while typing a call
- [x] pytest: run the test at the cursor, the file, or all

## Shell

- [x] ShellCheck
- [x] shfmt
- [x] Run a typed command without a terminal (⌘K)
- [x] Run the selection or the line (⇧⌘R)
- [x] Offer to make a new script executable

## Web

- [x] `package.json` scripts as one-click runs
- [x] React component previews with editable props
- [x] Preview This: a page, a component or an element as written, in a tab
- [x] See what's running and its memory, and switch parts off
- [x] Several saved sets of props per component, shown side by side
- [x] Previews of async server components
- [x] Live pages beside the code, from a dev server or an HTML file
- [x] OpenAPI schemas: browse, send requests, copy an endpoint for an agent
- [x] Remember requests per endpoint between launches
- [x] Prettier on save
- [x] ESLint findings while typing, with fixes offered as suggestions
- [x] Emmet
- [x] Color swatches, with a picker made for code
- [x] Tailwind class colors and suggestions
- [x] Close HTML/JSX tags while typing
- [x] Rename both tags together
- [x] Image preview tabs
- [x] Markdown read and edited as a finished document

## Understanding a big project

- [x] Import tree (⌃⌘4): imports and users of the open file
- [x] Next.js routes, import circles, broken imports, files nothing imports
- [x] Imports between the packages of a monorepo
- [x] Unused exports, not only unused files

## Reviewing what an AI wrote

- [x] Errors and warnings from the whole project, following changes on disk
- [x] Copy a path with line numbers (⌥⌘C), and a relative path from the explorer
- [x] Move files by dragging, with imports updated, and drop folders from Finder
- [x] A list of changed files with their errors, to review one by one (⌃⌘5)
- [x] Click `file:line` in the Run panel, or type it in ⌘P

## Editor comfort

- [x] Folding
- [x] Sticky scroll: the current function's first line stays on top
- [x] Indent guides
- [x] Soft wrap switch (⌥Z)
- [x] Gutter change bars for Git, with ⌥F8 to the next change
- [x] Revert or stage a block from its bar, and see what was there before
- [x] Blame for the current line
- [x] Snippets, yours and the project's
- [x] A switch to show hidden files in the explorer
- [x] `.editorconfig`, line endings and encodings

## Settings and looks

- [x] A small Settings window: font, size, tab width, format on save
- [x] Settings and snippets per project, in `.codewindow`
- [x] Choice of syntax themes, light and dark
- [x] Change keyboard shortcuts

## Speed, always

- [x] Measure launch time and get it under 0.5 s
- [ ] Show the file tree in the window's first frame (it follows about 0.2 s later)
- [ ] Start language servers only when a file needs one, after it's on screen
- [ ] Colors for the first screen in the same frame as the text
- [x] Keep a timing log in debug builds, so slowdowns are noticed
- [x] Check memory after closing tabs and panes
- [ ] Check memory after closing windows
- [x] Key press within one frame in very long files

## Large web projects and agents

- [x] Folder names on tabs that share a file name
- [x] Related files, and their paths ready for an assistant
- [x] ⌘-click an address to open its route
- [x] Vitest: file, test at cursor, and every configuration
- [x] Review everything since a marked commit
- [x] Ollama Modelfiles: colors, checks, completion, create and run
- [x] List the tests that no configuration runs
- [x] A dev server's errors in the Problems list
- [x] A terminal made for running an agent beside its changes

## Chat with a model

Design and safety rules in [Chat](docs/chat.md).

- [x] Ollama and OpenAI-compatible APIs, streaming
- [x] Tools: list, read, search, problems, imports, Git changes
- [x] Writes and commands only after you approve each one
- [x] Context size, meter and trimming
- [x] Memory use of loaded models
- [x] Keep conversations between launches
- [ ] Connect other MCP servers, with approval for every call
- [ ] Suggest code while typing

## Folders on a server

- [x] Open over SSH with nothing installed there
- [ ] Git for a server folder
- [ ] Completion that sees the server's dependencies

## Maybe: see the shape of the code

Is a tree of folders the right way to look at a project that an AI writes? In a
Next.js app the structure that matters is pages using files, which use other
files and packages.

- [ ] A map of the project drawn from the import graph, from routes down to
      packages
- [ ] What changed and what has errors, lit up on the map
- [ ] Other ways to look at it, perhaps even in 3D
- [ ] Decide whether a map replaces the file tree or only sits beside it

## Left out on purpose

VS Code extensions, other platforms, a remote server process, settings sync,
notebooks, a minimap, and languages beyond Python, shell and web.

## Settled

- A debugger. Printing, the Run panel and tests cover what it would be for.
- **term-swift stays separate.** It is a reference for the terminal, not a
  dependency.
- **No Mac App Store.** The app is for personal use.
- **Git gets one tab** with a graph, instead of a sidebar section.
- **A terminal is just another tab.**
- **Standard Apple look**, as described in [Design](docs/design.md).
