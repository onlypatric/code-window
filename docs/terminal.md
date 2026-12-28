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
| `SessionNotifier.swift` | Use as a guide for a smaller version |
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

## Shape

```swift
struct TerminalConfiguration {
    var font: NSFont
    var foreground: NSColor
    var background: NSColor
    var scrollback: Int
}

@Observable
final class TerminalSession: Identifiable {
    private(set) var currentDirectory: String?
    private(set) var runningCommand: String?
    private(set) var lastExitCode: Int?

    var onEditRequest: ((String) -> Void)?
    var onCommandFinished: ((FinishedCommand) -> Void)?
    var onExit: (() -> Void)?

    init(directory: String, configuration: TerminalConfiguration)
    func type(_ text: String, run: Bool)
    func terminate()
}
```

It lives in the app target, in a `Terminal` folder, since it is mostly views.

## How it behaves

- New shells start in the workspace folder.
- `edit FILE` opens the file in an editor tab.
- Run buttons type the command into a shell tab, so you see exactly what ran and
  can press the up arrow to repeat it. They use an idle shell or open a new one,
  and never type into a running program.
- Paths are quoted before they are typed.
- Closing a tab with a running command asks first.

## Dependency

SwiftTerm, 1.99.6 or later, the version term-swift uses today. It has a build
plugin: Xcode asks to trust it once, and command-line builds need
`-skipPackagePluginValidation`.

## Limits

As in ShellSwift: scrolling moves by whole lines, shell integration is zsh-only,
and shells end when the app quits.
