# Design

The goal is an editor that looks like it came with the Mac. That mostly means
using system components as they are and leaving things out.

## Principles

1. **The code is the interface.** Everything else is quieter than the text.
2. **System components first.** Standard sidebars, toolbars, menus and settings
   get Liquid Glass, accessibility and future updates for free.
3. **Show things when they matter.** No row of permanent icons. The
   inspector and the preview appear when asked for.
4. **Short, plain labels.** A verb and what it acts on. Explanations only where
   something would be unclear or risky without one.
5. **Everything is in the menu bar.** Every command has a menu item, so it can
   be found, searched in Help and given a shortcut.

## Window

```text
┌───────────────┬───────────────────────────────────────┬────────────┐
│ ● ● ●   ▤     │  my-app  ⎇ main        ▶    ⌕  >_   ◨ │            │
├───────────────┼───────────────────────────────────────┤            │
│ ▤  ⌕  ⎇  ⚠    │  App.tsx •   index.html   >_ npm dev • │  Preview   │
│               ├───────────────────────────────────────┤  or        │
│ ▾ src         │  1  import { useState } from "react"  │  inspector │
│    App.tsx  M │  2                                    │            │
│    main.tsx   │  3  export default function App() {   │            │
│ ▸ public      │                                       │            │
│   index.html  │                                       │            │
│   package.json│                                       │            │
└───────────────┴───────────────────────────────────────┴────────────┘
```

| Area | Built with | Notes |
| --- | --- | --- |
| Window | `NavigationSplitView` | Sidebar and content |
| Sidebar | System sidebar | Files, Search, Outline, Problems, Imports, Review |
| Toolbar | System toolbar | Folder and branch, Run, search, preview toggle |
| Tabs | Custom | macOS window tabs can't mix files and shells or live in splits |
| Editor | `NSTextView` | See [Architecture](architecture.md#editor) |
| Trailing side | `.inspector` | File history |
| Settings | `Settings` scene | Standard form, opened with ⌘, |

The content area can be split into panes, up to four side by side and four
above one another. Each has its own tabs. Dragging a tab, or a file from the
explorer, to the edge of a pane splits it there.

There is no status bar. The branch goes in the toolbar, and the line, column and
language are at the end of the tab bar.

One click in the explorer previews a file in a temporary tab, shown in italics.
Editing or double-clicking keeps it.

**A terminal is a tab like any other.** It's dragged, selected and closed the
same way. Where a file shows a dot for unsaved changes, a terminal shows one
while something is running, and closing either asks first. The title is the
folder, or the running command.

## Liquid Glass

Apple's guidance is that glass belongs to controls and navigation floating above
the content, and not in the content itself. For this app:

- **Glass:** sidebar, toolbar, command palette, completion popup. The first two
  get it from the system.
- **No glass:** editor, terminal, diffs, lists of results. These have solid
  backgrounds so text stays readable.
- Use the *regular* variant. *Clear* is meant for photos and video.
- Color only the main action, such as Commit.

This differs from ShellSwift, whose whole window is glass. A few lines of
terminal text can take that; hours of reading code can't.

Relevant documentation: `glassEffect(_:in:)`, "Applying Liquid Glass to custom
views", and the Materials page of the Human Interface Guidelines.

## Look

- **Type:** San Francisco for the interface, SF Mono for code. The code font is
  a setting. ShellSwift's serif type and squiggles stay in ShellSwift.
- **Appearance:** light and dark, following the system. ShellSwift is dark-only,
  so the terminal here needs light colors too.
- **Accent:** the system accent color, unless the user picks one.
- **Icons:** SF Symbols, with a few quiet colors for file types.
- **Syntax themes:** one light and one dark at first, made to match each other.

## Keyboard shortcuts

Mac conventions come first. VS Code shortcuts are kept where they don't clash.

| Action | Shortcut |
| --- | --- |
| Open folder | ⌘O |
| Open Quickly | ⇧⌘O, also ⌘P |
| Command palette | ⇧⌘P |
| New file | ⌘N |
| New terminal tab | ⌘T |
| Close tab / window | ⌘W / ⇧⌘W |
| Previous / next tab | ⇧⌘[ / ⇧⌘] |
| Recently used tab | ⌃Tab, ⌃⇧Tab back |
| Switch to a recent folder | ⌃⌘O |
| Rename in the explorer | Return |
| Outline | ⌃⌘6 |
| Markdown source or document | ⇧⌘M |
| Go to tab 1–9 | ⌘1–9 |
| Show or hide sidebar | ⌃⌘S |
| Go to the terminal, or back to the file | ⌃` |
| Git | ⌃⌘G |
| Preview This | ⌥⌘P |
| Find / find in folder | ⌘F / ⇧⌘F |
| Toggle comment | ⌘/ |
| Move line up / down | ⌥↑ / ⌥↓ |
| Copy line up / down | ⇧⌥↑ / ⇧⌥↓ |
| Delete line | ⇧⌘K |
| New line below / above | ⌘Return / ⇧⌘Return |
| Join lines | ⌃⇧J |
| Select all occurrences | ⇧⌘L |
| Add cursor above / below | ⌥⌘↑ / ⌥⌘↓, or ⌥-click |
| Reopen closed tab | ⇧⌘T |
| Split right / down | ⌘\\ / ⇧⌘\\ |
| Focus another pane | ⌃⌘arrows |
| Zoom pane | ⌃⌘Return |
| Next / previous problem | F8 / ⇧F8 |
| Next / previous change | ⌥F8 / ⌥⇧F8 |
| Copy path with line numbers | ⌥⌘C |
| Copy problems for agents | ⌃⌘C |
| Run all tests / file's tests / test at cursor | ⌘U / ⌥⌘U / ⇧⌘U |
| Run file / selection / typed command | ⌘R / ⇧⌘R / ⌘K |
| Run in a terminal / stop | ⌥⌘R / ⌃⌘. |
| Settings | ⌘, |
| Fold / unfold | ⌥⌘← / ⌥⌘→, with ⇧ for all |
| Wrap lines | ⌥Z |
| Show hidden files | ⇧⌘. |
| Related files | ⌃⌘P |
| Copy related paths for agents | ⌃⌘A |
| Create a model, and also chat with it | ⇧⌘R / ⌘R in a Modelfile |
| Select next occurrence | ⌘D |
| Go to definition | ⌃⌘J, or ⌘-click |
| Find references | ⌃⌘R |
| Go back / forward | ⌃- / ⌃⇧- |
| Go to symbol in file | ⇧⌘J |
| Go to line | ⌘L |
| Show completions | ⌃Space |
| Quick fix | ⌘. |
| Rename symbol | ⌃⌘E |
| Format file | ⌥⇧F |
| Commit | ⌘Return, in the commit message field |

⌘P is free because the app doesn't print. ShellSwift uses ⌥⌘W to close a window;
here ⇧⌘W is used, the Mac standard for windows with tabs.

## Accessibility

Built in from the start rather than added later:

- VoiceOver labels on every control, including tab state ("App.tsx, edited")
- Full keyboard control of the tree and tabs
- Status never shown by color alone: Git states have letters, errors have symbols
- Respect Reduce Motion, Reduce Transparency and Increase Contrast
- Adjustable code size, separate from interface text

## Language

The interface starts in English, with every string in a String Catalog so it can
be translated later.
