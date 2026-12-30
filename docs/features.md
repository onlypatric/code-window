# Features

Priorities:

- **P1**: needed before the app can replace VS Code for a normal day of work
- **P2**: expected soon after
- **P3**: nice to have

The [roadmap](../ROADMAP.md) says when each one gets built.

## Workspace and file explorer

| Feature | Priority |
| --- | --- |
| Open a folder; one window per folder | P1 |
| File tree that loads folders only when expanded | P1 |
| Create, rename, duplicate, and move to Trash | P1 |
| Update by itself when files change on disk | P1 |
| Git status colors and letters on files | P1 |
| Drag and drop to move files, and to and from Finder | P2 |
| Hide files (`.git`, `node_modules`, `__pycache__`), with a toggle to show them | P1 |
| Reveal in Finder, copy path, open in terminal | P1 |
| Restore open tabs, splits and layout on relaunch | P2 |
| Several folders in one window | P3 |

Deleting always goes to the Trash, never a permanent delete.

## Editor

| Feature | Priority |
| --- | --- |
| Syntax highlighting | P1 |
| Line numbers and current-line highlight | P1 |
| Auto-indent, bracket matching and closing, comment toggle | P1 |
| Find and replace in the file | P1 |
| Undo history that survives switching tabs | P1 |
| Warning when a file changed on disk | P1 |
| Keep encoding and line endings as they were; respect `.editorconfig` | P2 |
| Multiple cursors, select next occurrence | P2 |
| Code folding | P2 |
| Git change bars in the gutter | P2 |
| Emmet abbreviations for HTML, CSS and JSX | P2 |
| Snippets | P3 |
| Minimap | P3 |

## Tabs and splits

| Feature | Priority |
| --- | --- |
| Tabs for files, with an unsaved-changes dot | P1 |
| Tabs for shells | P1 |
| Drag to reorder | P1 |
| Preview tabs: a single click opens a temporary tab, editing keeps it | P2 |
| Split the editor left/right and top/bottom | P2 |
| Reopen closed tab | P2 |

## Search and navigation

| Feature | Priority |
| --- | --- |
| Open Quickly: jump to a file by fuzzy name | P1 |
| Search in the whole folder, respecting `.gitignore`, with case, whole word and regular expression options | P1 |
| Command palette | P2 |
| Replace in the whole folder, with a preview | P2 |
| Go to line, go to symbol in the file or project | P1 |
| Go back and forward through visited places | P1 |

## Terminal

See [Terminal](terminal.md).

| Feature | Priority |
| --- | --- |
| zsh in tabs, starting in the workspace folder | P1 |
| Current folder, running command and exit status on each tab | P1 |
| `edit FILE` in the shell opens the file in the editor | P1 |
| Click a `file:line` in the output to open it | P2 |
| Notification when a long command finishes in the background | P2 |

## Git

See [Git](git.md).

| Feature | Priority |
| --- | --- |
| Git tab with a graph of commits and branches | P1 |
| What's going on in plain words, with the next step | P1 |
| Choose files and chunks, commit | P1 |
| Undo for every action except push | P1 |
| Switch, create and merge branches, with a preview of merges | P1 |
| Push, and get changes | P1 |
| Resolve conflicts by choosing versions | P1 |
| One-click fixes for common problems | P1 |
| Set changes aside | P2 |
| File history and blame | P2 |

## Web development

See [Languages](languages.md#web).

| Feature | Priority |
| --- | --- |
| HTML, CSS, JavaScript, TypeScript, JSX/TSX, JSON highlighting | P1 |
| Completion, errors, hover, go to definition, rename | P1 |
| Run `package.json` scripts | P1 |
| Live preview beside the code | P2 |
| Format with Prettier, lint with ESLint | P2 |
| Debug Node and browser code | P3 |

## Python development

See [Languages](languages.md#python).

| Feature | Priority |
| --- | --- |
| Highlighting, completion, errors, hover, go to definition | P1 |
| Find and choose the virtual environment or interpreter | P1 |
| Run the current file | P1 |
| Format and lint with Ruff | P1 |
| Find and run pytest tests | P2 |
| Debug with breakpoints | P3 |
| Jupyter notebooks | Not planned |

## Shell scripts

See [Languages](languages.md#shell-scripts).

| Feature | Priority |
| --- | --- |
| Highlighting for `.sh`, `.zsh`, `.bash`, and files with a shell `#!` line | P1 |
| Run the script in a terminal tab | P1 |
| Make executable | P1 |
| ShellCheck warnings | P2 |
| Format with shfmt | P2 |

## Left out on purpose

- **VS Code extensions.** They run on Node and VS Code's own API, so supporting
  them means shipping most of what makes VS Code heavy. Language features come
  from standard language servers instead.
- **Other platforms.** macOS only.
- **Remote development, Live Share and settings sync.**
- **Languages beyond web, Python and shell.** The language server client is
  generic, so more can be added later. Files in other languages still open as
  plain text.

## Run panel

⌘R runs the open file, ⇧⌘R the selection or line, and ⌘K a line of Bash,
Python or Node typed under the editor. Python uses the nearest virtual
environment. Lines typed while a program runs go to its input, and ⌃⌘. stops it
with everything it started. It isn't a terminal: programs that draw on the
screen need ⌥⌘R, which runs the file in a terminal tab.

## Import tree

⌃⌘4 reads the project's JavaScript and TypeScript, without `node_modules` and
build output. Relative imports and the `paths` and `baseUrl` of `tsconfig.json`
are followed; packages are left out, including a monorepo's own. "Nothing
imports" is a list to check, not to delete from: a file can be started by a tool
the editor doesn't know.

## Dragging

| What you drag | Where | What happens |
| --- | --- | --- |
| A file or folder of the project | A folder in the sidebar, or the space below the tree | It moves there, after a question. JavaScript and TypeScript imports are updated |
| A file or folder from Finder | The sidebar | It's copied there; with ⌘ held, moved. Nothing is overwritten |
| A file | A pane | It opens there; near an edge, in a new split |
| A folder | An editor pane | It opens as a project, in a new window if this one has a folder |
| A file or folder | A terminal | Its path is typed at the prompt |

Renaming updates imports too. Moves can't be undone with ⌘Z; drag back instead.
Imports are only updated in a trusted folder with the TypeScript tools installed.

## Problems in the whole project

Open files are checked live by their language servers. Opening Problems (⌃⌘3)
also checks every file, in a trusted folder:

| Files | Checked with |
| --- | --- |
| Each `tsconfig.json`, up to 12 | The project's own `tsc`, or else the app's copy |
| Python | `ty` and `ruff`, from the virtual environment or the app's copy |

From then on it checks again after files change, such as after an assistant's
edits, and the toolbar counts what it finds. JavaScript outside a `tsconfig.json`
and shell scripts aren't checked. Checkers have to be installed first; opening a
file of that language offers to.

## Changed lines

A green bar marks an added line, a blue one a changed line and a red wedge a
removed one, compared with the last commit. ⌥F8 and ⌥⇧F8 go between changes.
The Git tab shows what was there before.

## Pointing an assistant at code

⌥⌘C copies where you are as `src/lib/money.ts:3`, or `:3-9` for a selection.
The explorer's menu copies a file's relative path.

## Review

⌃⌘5 lists the files changed since the last commit, the last written first, with
lines added and removed and how many errors each has. Clicking one opens it at
its first change and ticks it off. If the file changes again, the tick goes
away. Ticks last as long as the window.

## Places in files

`a.py:3`, `src/a.ts:3-9`, `a.ts(3,9)` and Python's `File "a.py", line 3` are
links in the Run panel. ⌘P takes `page.tsx:12` to open a file at a line, so a
place an assistant names can be pasted in.

## Handing problems to an agent

⌃⌘C, or the button above the Problems list, copies every error and warning as
text: path, line, message and the line of code. Right-click one problem, or one
in the editor, to copy just that. The Run panel's copy button does the same for a
run: the command, how it ended and what it printed.

## Linters

While you type in a JavaScript or TypeScript file, the project's own ESLint
looks at it. A finding with a ready-made fix is a green suggestion: fix it with
⌘. or the right-click menu. Code ▸ Apply Safe Fixes takes only the rules'
automatic fixes, not optional ones that change what the code does. Nothing is
fixed on save.

The project check also runs ShellCheck on `.sh` and `.bash` files, offering to
install it if it's missing, and the project's own ESLint where one is set up.
Their findings update after files are saved, not while typing. Files and folders
with problems are marked in the explorer, and marks beside the scroll bar show
where in the open file they are.

## Python

| To | Do |
| --- | --- |
| Run all tests, the file's, or the one at the cursor | ⌘U, ⌥⌘U, ⇧⌘U |
| Pick a virtual environment | Run ▸ Python Environment |
| Sort imports and format on every save | Run ▸ Format Python on Save |

Tests run with pytest, which the environment needs to have installed. The nearest
`.venv` or `venv` is used unless one is chosen. Parameter hints appear above the
line after `(` or a comma.

## Files in terminals

⌘-click something like `src/a.ts:12` to open it there.

## Preview This

Right-click in a `.tsx` or `.jsx` file and choose Preview This, or press ⌥⌘P.
The preview opens as a tab beside the code: with the other previews, else in the
neighboring pane, else in a new split.

| Clicked on | What you get |
| --- | --- |
| A route file's default export, or one outside `components/` | A page: full width, inside the app's layouts, with made-up route parameters |
| Another component, exported or not | The component alone, centered |
| An element such as `<Button tone="danger">` | That component with the values written there |

The Component and Page switch overrides the guess.

- **Sets:** Save Set keeps the current values; the grid button shows the saved
  sets side by side.
- **Props** come from the component's TypeScript types: fields, switches and
  menus, and JSON for objects. Callbacks are listed when they're called. The
  values are remembered for each component.
- **Styles:** the app's global stylesheet is included, run through the project's
  PostCSS, so Tailwind works. CSS modules, path aliases, images and files in
  `public` work too.
- **Next.js:** links, images, fonts and navigation are stand-ins that report
  what they were asked to do.
- **Size and appearance:** phone, tablet or desktop width, light or dark.

It needs React in the project, and esbuild, which the tab offers to download.
It isn't the app's real server: API routes and server actions don't run.
Async server components render with empty cookies and headers; reading files or
a database doesn't work. Building
runs the project's own code, so the folder has to be trusted.

## What's Running

The gauge in the toolbar opens a tab with the memory used by the app, each
language server, preview and terminal. Servers and the project check can be
switched off until the window closes, and tabs closed. Above 1.2 GB the window
points it out once.

## Getting around a file

The bar above the editor shows the folders, the file and what the cursor is
inside of. A folder shows it in the explorer; a symbol goes to it, and its menu
lists its neighbors. Outline (⌃⌘6) lists the file's symbols with a filter.

## Views, tabs and folders

- Split right or down on a file shows it a second time. Each view has its own
  cursor and scroll position; edits, undo and problems are shared.
- ⌃Tab goes to the tab used before, further back while ⌃ stays down.
- Return renames the selected file or folder in the explorer.
- File ▸ Open Recent, or ⌃⌘O to type the folder's name.
- File ▸ Trim Spaces on Save removes trailing spaces and ends the file with a
  line break. Markdown is left alone.

## Large web projects

- A tab for a name that many files have, such as `page.tsx` or `index.tsx`,
  says which folder it is from.
- ⌃⌘P lists the files that belong with the current one: its test, the pages
  that show it, files about the same topic in other layers, what imports it,
  what it imports and the nearest readme. ⌃⌘A copies that list for an assistant.
- ⌘-click an address in a string, such as `` `/shop/${id}` ``, to open its page
  or API route.
- ⌘U runs every Vitest configuration of the package, ⌥⌘U the current file (or
  the current code's test) with whichever configuration includes it, and ⇧⌘U the
  test at the cursor. A test that no configuration includes is named as such.
- In Review, Mark Reviewed remembers the current commit. From then on the list
  and the change bars show everything after it, committed or not.

## Everyday conveniences

- The explorer follows the tab in front: it opens the folders, highlights the
  file and scrolls to it.
- ⌘⌫ on a file or folder in the explorer asks, then moves it to the Trash.
- Right-click a tab to close others or the saved ones, reveal the file in the
  explorer or Finder, or copy its path.
- Go to File with nothing typed lists the files you were just in; Return goes
  back to the last one.
- Search has a replace field: replace one file or every result. Open files can
  be undone; others are written straight away.
- Edit ▸ Lines sorts the selected lines and changes case.
- Settings ▸ Saving can save everything when you switch to another app, so an
  agent reads what you see.
- The project check leaves out build output and whatever `.gitignore` does.
- Not Imported Anywhere, in the import tree, doesn't list files that a configuration
  names, such as a test setup.

## Selecting several files

- In the explorer, ⌘-click adds a file or folder, ⇧-click takes the range, and
  ⌘A takes every row in sight.
- A right click then offers: open, a new folder with them (when they're side by
  side), duplicate, move to Trash, Show in Finder and copying their paths.
- ⌘⌫ asks once for all of them and lists what goes. Dragging moves them
  together.
- ⌘C copies the selected files, and ⌘V copies the clipboard's files into the
  selected folder, without overwriting anything.

## Empty panes

A pane with nothing open lists Go to File, the terminal, the agent terminal,
chat and the command palette, each with its keys. A chat or an agent started
there stays in that pane. The terminal button in the toolbar offers the same
three in its menu.

## Working beside an agent

- Run ▸ New Agent Terminal (⌃⌘T) opens a terminal beside what you're reading
  and runs `claude`, or the command set in Settings ▸ Models. Everything is
  saved when it starts and each time you move into it.
- Errors a dev server or script prints in the Run panel show in Problems.
- Run ▸ Find Tests That Never Run lists test files no Vitest configuration
  includes.
- The import tree can find exports nothing takes, and follows imports between a
  monorepo's packages.

## Folders on a server

File ▸ Open Over SSH takes a host and a folder. A copy is kept on this Mac, so
search, completion, chat and agents work as they do locally. Nothing is
installed or left running on the server: each exchange is a plain `ssh` command
using `sh`, `find`, `cksum`, `tar` and `cat`, over a connection that closes
after a minute of quiet.

- Saving sends the file. Server changes arrive when you come back to the app, or
  with Refresh from the server button in the toolbar.
- A file changed on both sides is left alone on both, until you choose.
- Deleting here asks before deleting there. A file deleted there goes to the
  Trash here.
- Terminals, Run and the chat's commands run on the server.
- Sign in with a key or the SSH agent. Passwords are never asked for.
- Not copied: `.git`, `node_modules`, virtual environments, build folders and
  files over 5 MB. So the Git tab is unavailable (use the server terminal), and
  completion can't see dependencies that are only installed on the server.
- An agent running in a local agent terminal edits the copy, and its changes are
  sent like your own.

## Chat with a model

View ▸ Chat with a Model (⌃⌘I) opens a chat tab beside what you're reading. It
talks to Ollama, or to an OpenAI-compatible API added in Settings ▸ Models.
The model reads and searches the project by itself and waits for your approval
before it writes a file or runs a command. The tab shows how full the context
is and what loaded models take in memory. Details and rules in [Chat](chat.md).

For an OpenAI-compatible server the context size only drives the app's meter
and trimming; set the real one on the server.

## Ollama Modelfiles

Files named `Modelfile` or `*.modelfile`, and `*.template` files that start like
one, are colored, checked as you type (instructions, parameters and their
values, message roles, template blocks, paths) and completed.

⇧⌘R creates the model and ⌘R creates it and starts a chat, both in a terminal.
The model is named after the file, or after a `# name: helper:7b` line at the
top.

## Settings

Code Window ▸ Settings (⌘,) holds the font, theme, indentation, what saving
does and your own shortcuts. A project can say otherwise in its `.codewindow`
folder, which View ▸ Settings Files creates and opens:

```json
{
  "tabWidth": 2,
  "insertSpaces": true,
  "trimOnSave": true,
  "finalNewline": true,
  "endOfLine": "lf",
  "wrap": false,
  "hide": ["dist"]
}
```

The other keys are `indentGuides`, `stickyScroll`, `blame`, `showHidden`,
`formatPythonOnSave` and `formatWebOnSave`. The project's settings win over
yours, and `.editorconfig` wins over both for the files it names. A file that
already has its own indentation keeps it unless one of those two says otherwise.

`.codewindow/snippets.json` takes VS Code's snippet format. Type the prefix and
press Tab, or pick it from the completions. Snippets for every project are in
View ▸ Settings Files ▸ My Snippets.

## Reading code

- The arrow beside a line folds the block under it (⌥⌘← and ⌥⌘→, with ⇧ for
  every block).
- Sticky scroll keeps the first lines of the blocks you're inside at the top.
  Click one to go there.
- The line you rest on shows who last changed it, and when.
- Click a change bar to see what was there, then revert or stage just that block.
- View has switches for wrapping (⌥Z), sticky scroll, indent guides, blame and
  hidden files (⇧⌘.).
- Files in UTF-16 or Latin-1, or with a byte order mark, are saved as they came.
  The bar above the editor says so.

## Pages and scripts

Right-click an HTML file and choose Preview This Page. It reloads as you save,
and the address field also takes a dev server, such as `localhost:3000`. The toolbar's box menu runs `package.json` scripts
in a terminal, with npm, pnpm, yarn or bun according to the lock file.

Image files open as pictures.

## Markdown

A `.md` file opens as a finished document you can read and type in. ⇧⌘M, or the
button at the end of the bar, switches to the source and back.

- At the start of a line: `#` makes a heading, one level down for each more;
  `-`, `1.`, `[]` and `>` with a space make lists, checklists and quotes;
  three backticks or `---` with Return make a code block or a divider.
- `/` on an empty line lists what can be inserted, tables included.
- `**bold**`, `*italic*`, `~~struck~~` and `` `code` `` take shape when closed.
- The bar has the same actions, and ⌘B, ⌘I, ⌘E and ⌘K format the selection.
- In a table, Tab moves between cells and adds rows. The Table menu adds,
  removes and aligns rows and columns.
- ⌘-click follows a link. ⌘F finds.

The file stays plain Markdown. Blocks you don't edit are saved exactly as they
were; an edited block is written in a standard form. HTML, front matter and link
definitions are shown as written. HTML inside the file is never run.

## Editing for the web

- Renaming one tag of a pair renames the other.
- Tab expands abbreviations such as `ul.menu>li*3` in HTML and JSX.
- With Tailwind 4 in the project, class lists complete its classes, and color
  classes have a bar in their color.
- Colors have a bar under them. Click it for a picker that writes hex, `rgb`,
  `hsl` or `oklch`, offers the file's other colors and picks from the screen.
- Run ▸ Format Web Files on Save uses the project's Prettier, or downloads one.

## OpenAPI

Choose Preview This in a schema (`.json` or `.yaml`, OpenAPI 3 or Swagger 2), or
Run ▸ Open API Schema… for a server's address, such as FastAPI's
`/openapi.json`. The tab lists the endpoints, fills in parameters and a sample
body, and sends the request with ⌘Return. A token typed there is kept only while
the tab is open.

**Copy for Agents** puts this on the clipboard, for you to finish:

```text
Endpoint `GET /items/{id}` (operationId `getItem`) in the OpenAPI schema `openapi.yaml:11`: 
```

The button beside a response adds its status and body. Only references within
the file are followed, and file uploads aren't supported.

What you type for each endpoint is remembered. Authorization is not, nor are
values that look like passwords, tokens or keys.
