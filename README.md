# Code Window

A native macOS code editor for Python, shell scripts and web development,
built with SwiftUI and AppKit.

**I made this editor for me,** for my MacBook Pro.

- **No Windows or Linux version.** I do not plan to port it.
- **No tuning for other Macs.** It may run well on them, but I won't optimize
  for them.
- **No other use cases.** If I don't need a feature, I don't plan to add it.

You're welcome to read the code, use it or fork it under the
[MIT License](LICENSE), as it is and without any promise of support.

## What it does

- Opens a folder, with a file explorer, Open Quickly, search and a command palette
- Edits files in tabs and split panes (up to 4 × 4), with highlighting and
  multiple cursors
- Gives completion, errors, go to definition and rename for Python and web languages
- Checks the whole project, so errors in files you haven't opened show too
- Marks the lines that changed since the last commit, and copies a path with
  line numbers to paste into an AI assistant
- Copies problems or a failed run, with the code they're about, to paste to Claude
- Runs pytest on a project, a file or one test, and formats Python with Ruff
- Previews a React component on its own, with controls for its props, saved
  sets side by side
- Shows ESLint findings as you type, expands abbreviations, completes Tailwind
  classes, and shows images
- Reads OpenAPI schemas, sends requests, and copies an endpoint for an AI assistant
- Runs `package.json` scripts in one click, shows dev servers beside the code,
  and picks colors in CSS
- Lists what changed for review, and jumps to a `file:line` from the output or ⌘P
- Runs Python, shell, JavaScript and TypeScript files, a selection, or a line you
  type, and shows the output under the editor. No terminal needed
- Shows the import tree of a JavaScript or TypeScript project: what a file
  imports, what uses it, routes, import circles and unused files
- Opens Markdown as a document you read and type in, tables included
- Shows the file's outline and where the cursor is, and the same file in
  several panes
- Moves files and folders by dragging them, updating the imports that point to them
- Brings back your tabs and splits when you reopen a folder
- Runs zsh in terminal tabs
- Has a Git tab with a graph, for committing, branching, merging and conflicts
- Folds blocks, keeps the current function's first line in sight, shows who
  changed a line, and stages or reverts one block
- Finds a file's test, pages and neighbors, opens the route behind an address,
  runs Vitest, and reviews everything committed since you last looked
- Replaces across the folder, and can save when you switch to another app
- Opens folders on a server over SSH, with nothing installed there
- Chats with Ollama or an OpenAI-compatible API that can read the project, and
  approves nothing on its own
- Writes Ollama Modelfiles, with colors, checks, completion and one-key create
- Has themes, snippets and your own shortcuts, with settings per project in
  `.codewindow`

It is still early. Live preview and debugging are not built yet; the
[roadmap](ROADMAP.md) tracks what is.

## Documentation

| Document | What it covers |
| --- | --- |
| [Features](docs/features.md) | Every feature, its priority, and what is left out |
| [Architecture](docs/architecture.md) | Modules, data flow, processes, security, key decisions |
| [Design](docs/design.md) | Window layout, Liquid Glass, keyboard shortcuts, accessibility |
| [Terminal](docs/terminal.md) | Shell tabs, and what to learn from term-swift |
| [Git](docs/git.md) | Source control features and how they call Git |
| [Languages](docs/languages.md) | Web, Python and shell tooling, language servers, debugging |
| [Performance](docs/performance.md) | Memory and speed targets, and how to measure them |
| [Roadmap](ROADMAP.md) | What is built and what comes next |

## Requirements

- macOS 27.3 or later
- Xcode 27 or later
- Git (included with Xcode and its Command Line Tools)
- Node.js for web tooling, and Python 3 for Python tooling. The editor,
  explorer, terminal and Git work without them.
