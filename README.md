# Code Window

A native macOS code editor for web and Python development. It aims to cover the
parts of VS Code you use every day, built with SwiftUI and AppKit instead of
Electron, so it uses less memory and feels like an app Apple could have made. It's a
personal project, for one user.

> **Status: early.** It can open a folder, browse and manage its files, and edit
> them in tabs with highlighting, next to terminals, and a Git tab with a
> graph. Completion, errors, go to definition and rename work for web languages and
> Python. Live preview and debugging are still plans. The
> [roadmap](docs/roadmap.md) tracks progress.

## What it will do

- Open a folder and browse it in a built-in file explorer
- Edit files in tabs, with splits
- Run zsh in terminal tabs
- Review, stage, commit, branch, push and pull with Git
- Support HTML, CSS, JavaScript, TypeScript and React, with a live preview
- Support Python, with virtual environments, linting, formatting and tests
- Support shell scripts, with checking and one-click running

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
| [Roadmap](docs/roadmap.md) | Milestones in build order, and open questions |

## Requirements

- macOS 27.3 or later
- Xcode 27 or later
- Git (included with Xcode and its Command Line Tools)
- Node.js for web tooling, and Python 3 for Python tooling. The editor,
  explorer, terminal and Git work without them.
