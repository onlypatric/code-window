# Performance

Using less memory than VS Code is a main reason this project exists, so it gets
measured, not assumed.

## Where the savings come from

VS Code includes a browser engine and Node, and runs several processes for the
window, extensions and file watching. A native app needs none of those.

**Language servers cost the same in any editor.** On a large TypeScript project
the server can outweigh the editor. Going native doesn't change that. What helps
is choosing lighter servers, starting them late and stopping them early. The
live preview also adds a WebKit process while it is open.

So always report two numbers: the app alone, and the app with everything it
started.

## Targets

These are **goals, not measurements**. Revise them as [results](#results) come
in.

| Measure | Target |
| --- | --- |
| Launch to a usable window | Under 0.5 s |
| App memory, folder open, one file | Under 150 MB |
| App memory, 20 files and 3 shells | Under 300 MB |
| Key press to screen | Within one frame (8.3 ms at 120 Hz) |
| Open a 1 MB file | Under 100 ms |
| Open Quickly results, 50,000 files | Under 50 ms |
| Processor use when idle | About 0% |

## Rules

1. **Do nothing until it's needed.** Expand folders on demand. Start servers when
   a file needs one. Create the preview when it's shown.
2. **Release what's closed.** Open tabs keep their editor. Closing a tab or a
   window frees everything it used.
3. **Keep one copy of the text.** See [Editor](architecture.md#editor).
4. **Keep typing off the slow path.** No file access, parsing of whole files or
   process work on the main actor.
5. **Limit what grows.** Terminal scrollback, logs and search results all have a
   maximum. ShellSwift's default of 1,000 lines of scrollback is a good start.
6. **No polling.** React to file and process events.
7. **Keep SwiftUI updates small.** A key press must not redraw the sidebar or
   tabs.

### Large files

| Size | Behavior |
| --- | --- |
| Up to 5 MB | Everything on |
| 5 to 50 MB | Plain text: no highlighting or language server |
| Over 50 MB | Not opened |

Files with extremely long lines, such as minified JavaScript, are treated as
large whatever their size, because layout works line by line.

## Measuring

Compare with VS Code on the same Mac, with the same folder and files, and no
extensions beyond those needed for the same features.

1. **Memory:** `footprint` on the app and each process it started, after two
   minutes idle. Add up all of VS Code's processes too.
2. **Typing and launch:** Instruments, through `xctrace`.
3. **Leaks:** open and close a folder 20 times. Memory should return close to
   where it started.

Use Release builds. For VS Code, start it with an empty `--user-data-dir` and
`--extensions-dir`, so personal settings and extensions don't count. Keep three test projects: a small Vite app, a large
TypeScript repository, and a Python project with a virtual environment. Record
results here at the end of every milestone, starting with VS Code's own numbers
in milestone 0.

### Results

Release build on 2026-12-30:

- **Typing** in a 10,000-line Python file and a 6,300-line React file costs about
  6 to 7 ms of work per key (inserting about 2 ms, painting about 4 ms), inside
  one 120 Hz frame. The full commit takes 9 to 16 ms, which is mostly waiting for
  the screen. Measure without a profiler attached: `sample` alone adds stalls of
  over a second.
- **Launch** with a folder of 1,000 files: the window at about 410 ms, the file
  tree at about 445 ms. About 175 ms passes before the app's own code is asked
  for anything, and the rest is window and menu setup in the system frameworks.

`CODE_WINDOW_TIMING=1` prints the steps of a launch, and debug builds always log
them, so a slowdown shows.

Earlier results:

Release build on 2026-12-30, on a made-up project of 1,000 React files (131,000
lines) and one 10,000-line Python file. Launch is timed from starting the
program until its window is on screen; the rest is timed inside the app.

| Measure | Result |
| --- | --- |
| Window on screen | 0.47 s (an empty SwiftUI app: 0.27 s) |
| File tree shown | 0.69 s |
| Open a small file, first and later | 0.11 s, 0.07 s |
| Open the 10,000-line file | 0.09 s |
| Key press, middle value, lines 1 and 5,000 | 13 ms, 18 ms |
| Scroll by a screen, middle value | 23 ms |
| Fold every block, first time | 0.6 s |
| Memory: folder open | 47 MB |
| Memory: 41 files open | 180 to 210 MB |
| Memory: after closing them, six times over | 150 to 170 MB, not growing |

Key presses and scrolling include waiting for the redraw, and are over the
one-frame target. Switching off indent guides, sticky scroll and blame changed
nothing. VS Code wasn't measured on this project.

Two leaks turned up and are fixed: a closed file kept its text layout, and
everything read from a language server stayed in memory. Before, memory passed
350 MB in the same six rounds.

### Earlier results

| Date | Build | Project | App | App and tools | VS Code |
| --- | --- | --- | --- | --- | --- |
| 2026-12-28 | Milestone 0, empty window | VS Code: folder with one small Python file | 67 MB | 67 MB | 724 MB |
| 2026-12-28 | Milestone 1, one small file | Small sample folder | 77 MB | 77 MB | |
| 2026-12-28 | Milestone 1, 23 files | Small sample folder | 241 MB | 241 MB | |
| 2026-12-28 | Milestone 2, one terminal | Small sample folder | 88 MB | | |
| 2026-12-28 | Milestone 2, four terminals and three files | Small sample folder | 137 to 158 MB | | |

The first row is a starting point, not a comparison: Code Window couldn't open
anything then. VS Code 1.151.1 was measured across its nine processes, with no
extensions installed and no language server for Python. The three test projects
still need baselines, once they are chosen.

Speed in milestone 1, Release build. Key presses are measured in the app, from
the edit until the window is redrawn, not up to the screen itself.

| Measure | 1 MB file | 5 MB file |
| --- | --- | --- |
| Open to editable | 0.06 s | 0.14 to 0.17 s |
| Key press, middle value | 4.7 ms | 4.3 ms |
| Key press, slowest of 60 | 9 ms | 14 ms |

Open Quickly searched 50,000 names in 3 ms. Launch time hasn't been measured.

Git in milestone 3, on a made-up repository with 20,000 commits and 8,000 files, debug
build: reading everything 0.45 s, a commit 0.7 s, undo 0.55 s. All in the background.
With the Git tab open on a small repository, the app used 128 MB.

Searching 8,000 files (94 MB on disk) for a rare word took 0.23 s, and 0.04 s for a common one,
which stops at 2,000 matches. Release build.

With multiple cursors and the bracket and word highlights in, Release build, a 1 MB
Python file: a key press took 7 to 9 ms in the middle and 15 to 20 ms at worst, timed
in the app over 60 presses until the window was redrawn. The highlights made no
measurable difference. The app used 144 MB. The method isn't the one used for
milestone 1, so compare them with care.

Language tools in milestone 4, Release build, on two large open source projects. Times
are from asking to the answer being shown, or received for symbols and completion.

| Measure | VS Code's source (5.9 million lines) | Django (564,000 lines) |
| --- | --- | --- |
| Open a file until it's checked | 2.1 s | 0.25 s |
| Go to definition | Under 0.1 s | Under 0.1 s |
| Find references | 0.3 s, 244 places | 0.1 to 0.2 s, 39 places |
| Find a symbol in the project | 0.5 s | 0.1 s |
| Completion | 0.01 s | Not measured |
| Key press, average and slowest | 5 ms, 18 ms | 5 ms, 12 ms |
| App memory | 256 to 289 MB | 253 to 286 MB |
| Server memory | TypeScript 3.7 to 4.6 GB | ty 108 MB, Ruff 24 MB |

The app's memory includes a second window with a small project. TypeScript loads the
whole project, so its memory grows with the project. It's freed when the window closes, or five minutes
after the last file that needs it does.
VS Code itself hasn't been measured on these projects.
