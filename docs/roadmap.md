# Roadmap

Each milestone ends with something you can use. The order puts the riskiest
parts, the text editor and the terminal, early.

## 0. Foundations

- [x] Change the [project settings](architecture.md#project-settings)
- [x] Add a `.gitignore`, and stop tracking `xcuserdata`
- [x] Create `Packages/CodeWindowCore` and a test target
- [x] Window with sidebar, tab area and bottom panel, all empty
- [x] Record VS Code's memory use as the [baseline](performance.md#measuring)

**Done when** the empty window opens and tests run.

## 1. Files and editor

- [x] Trial: highlighting with TextKit 2 on a 5 MB file
- [x] Open a folder, with the trust question
- [x] File explorer with create, rename and Trash, updating from disk
- [x] Editor with tabs, line numbers, find and replace, saving
- [x] Highlighting for web languages, Python, shell, JSON and Markdown
- [x] Open Quickly

Left for later:

- [ ] Highlight the matching bracket
- [ ] A switch to show hidden files in the explorer

**Done when** you can edit a real project in it, and typing meets the target.

## 2. Terminal

- [x] [Terminal sessions](terminal.md) on SwiftTerm, with zsh integration
- [x] Shell tabs, starting in the workspace folder
- [x] `edit FILE` opens a tab
- [x] Run for shell scripts

**Done when** you no longer need a separate terminal window.

## 3. Git

See the [design](git.md).

- [x] Graph layout, and screens with made-up data
- [x] Agree on how it looks
- [x] Read a real repository: graph, changes, diffs, the sentence at the top
- [x] Undo snapshots, before anything that changes a repository
- [x] Commit, switch and create branches
- [x] Push, and get changes
- [x] Merge, with a preview
- [x] Conflicts
- [x] The rest of the [problem fixes](git.md#fixing-problems)
- [x] Letters for changed files in the explorer
- [ ] A list of recently lost commits
- [x] Search in folder

**Done when** this project's own commits are made with it.

## 4. Language intelligence

- [x] Finding tools and the shell environment
- [x] Language server client
- [x] TypeScript, JavaScript and React
- [x] Python with ty and Ruff
- [ ] Choosing the Python environment
- [x] HTML, CSS and JSON
- [x] Problems list
- [x] Go to definition, references, symbols and lines, with Back and Forward
- [ ] Parameter hints while typing a call
- [ ] `package.json` scripts and Run File for Python

**Done when** it can replace VS Code for a normal day of web or Python work.
This is version 1.0.

## 5. Web and Python comfort

- [ ] Live preview
- [ ] Prettier and ESLint, formatting on save
- [ ] pytest
- [ ] ShellCheck and shfmt
- [ ] Emmet
- [ ] Splits, preview tabs, multiple cursors, folding, command palette
- [ ] Gutter change bars, staging hunks, conflicts, blame, history

## 6. Debugging

- [ ] Python
- [ ] Node and browser

## Open questions

| Question | Suggestion | Needed by |
| --- | --- | --- |
| Final name and bundle identifier? | Keep "Code Window" for now | 0 |
| Bring Mr.Shell, the on-device assistant, over too? | Not before 1.0 | After 4 |
| Support Vue, Svelte or Astro? | Wait for TypeScript 7 support | After 4 |

## Settled

- **term-swift stays separate.** It is a reference for the terminal, not a
  dependency. SSH and Touch ID locking stay there.
- **No Mac App Store.** The app is for personal use.
- **Git gets one tab** with a graph, instead of a sidebar section.
- **A terminal is just another tab.** It sits beside files in the same tab bar,
  not in a panel of its own.
- **Standard Apple look**, as described in [Design](design.md).
