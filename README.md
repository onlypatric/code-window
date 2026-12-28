# Code Window

A native macOS code editor for Python, shell scripts and web development,
built with SwiftUI and AppKit.

**I made this editor for me.** It is built around my Mac, my keyboard and the
way I work.

- **No Windows or Linux version.** I do not plan to port it.
- **No tuning for other Macs.** Speed and memory are measured on my M1 Pro
  with 16 GB. It may run well elsewhere, but I won't optimize for it.
- **No other use cases.** If I don't need a feature, I don't plan to add it.
  The shortcuts are chosen for an Italian keyboard.

You're welcome to read the code, use it or fork it under the
[MIT License](LICENSE), as it is and without any promise of support.

## What it does

- Opens a folder, with a file explorer, Open Quickly, search and a command palette
- Edits files in tabs and split panes (up to 4 × 4), with highlighting and
  multiple cursors
- Gives completion, errors, go to definition and rename for Python and web languages
- Runs zsh in terminal tabs, and Python and shell files with one shortcut
- Has a Git tab with a graph, for committing, branching, merging and conflicts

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
