# Terminal

Code Window has its own terminal, built on
[SwiftTerm](https://github.com/migueldeicaza/SwiftTerm). The approach follows
[term-swift](https://github.com/onlypatric/term-swift) (ShellSwift), at
`../term-swift`, which already solves the hard parts: Metal rendering, shells
that keep running while hidden, and zsh integration that reports the current
folder, the running command and its exit status.

**term-swift is a reference only.** It stays a separate project. Nothing here
imports it or changes it, and the two can develop in different directions.

## What to take from it

| File in term-swift | Use here |
| --- | --- |
| `ShellTerminalView.swift` | Adapt: Metal setup, click handling, hosting the view in SwiftUI |
| `ZshIntegration.swift` | Adapt: the zsh startup files and hooks, under new names |
| `TerminalSession.swift` | Adapt the shell, folder, command and `edit` parts |
| `SessionNotifier.swift` | Use as a guide for a smaller version, later |
| SSH, Touch ID lock, Mr.Shell, themes, settings | Leave out |

## What to do differently

1. **Names.** ShellSwift writes its zsh files to
   `Application Support/ShellSwift/zsh` and uses `SHELLSWIFT_` variables. Use
   `CodeWindow` and `CODEWINDOW_`, so the two apps never overwrite each other's
   files.
2. **Focus.** ShellSwift's terminal takes keyboard focus whenever it appears. In
   an editor that would steal typing from the file being edited, so focus moves
   only when the user asks for the terminal.
3. **Colors.** ShellSwift is dark-only with a clear background. This one needs a
   solid background and full light and dark palettes.
4. **Settings.** Pass font, colors and scrollback in as a value rather than
   reading app settings from inside the session.

## How it works

`TerminalSession` owns one shell and its view, so the shell keeps running while
another tab is selected. `Tab` is either a file or a session, and the window
treats both the same way.

- New terminals start in the workspace folder. In a folder that isn't trusted,
  the app asks first, because a shell can run a project's code.
- `edit FILE` opens files in tabs. A missing file is created when it's saved.
- **Run Script** (⌘R) saves the script and types its command into a terminal, so
  you see exactly what ran. It uses an idle terminal or opens a new one, and
  never types into a running program. Anything half typed is removed first;
  Control-Y brings it back.
- An executable script with a `#!` line runs by itself. Otherwise the program in
  that line runs it, or the shell its name suggests.
- `exit` closes the tab.

## Things to know before changing it

1. **Send a command in one piece.** SwiftTerm's `pasteText` arrives later than
   keys sent after it, so Return would come first.
2. **File names are quoted, control characters included.** A name could
   otherwise contain key presses.
3. **Ending a shell takes care.** SwiftTerm's `terminate()` sends SIGTERM, which
   shells ignore, and it kills the shell half a second after its view is gone.
   Killing or interrupting zsh while it saves its history leaves
   `~/.zsh_history.LOCK` behind, and other shells then wait about 8 seconds.
   So `TerminalSession.terminate` stops the program, waits for the prompt, hangs
   up the shell, and keeps the view until the shell has ended.
4. **Hidden terminals turn Metal off,** because its buffers are large.

## Dependency

SwiftTerm, 1.99.6 or later, the version term-swift uses today. It has a build
plugin: Xcode asks to trust it once, and command-line builds need
`-skipPackagePluginValidation`.

## Limits

As in ShellSwift: scrolling moves by whole lines, shell integration is zsh-only,
and shells end when the app quits.
