# Git

Git gets **one tab that does everything**. It's meant for someone who wants what
Git offers but doesn't want to learn Git: you see what's going on, the app says
what to do next, and everything can be undone.

> **Status: working.** To change how it looks, use the previews in
> `code-window/Git/GitDesignPreviews.swift`. They use made-up data.

![The Git tab](images/git-tab.png)

## Principles

1. **Say where things stand, in words.** The top of the tab is one sentence
   about now, and one button for the thing worth doing next.
2. **Show it before doing it.** Merging shows a picture of the result, the
   commits involved, and whether there will be conflicts.
3. **Everything can be undone.** One button takes back the last action,
   whatever it was.
4. **Explain problems, don't quote them.** A failure says what happened, that
   your work is safe, and offers the fix. Git's own text is under "Details".
5. **Keep the few words worth knowing.** Commit, branch, merge, push. The rest is
   replaced.

| Git says | The app says |
| --- | --- |
| HEAD | The ringed dot: you are here |
| Working tree, index, staging | Your changes, with checkboxes |
| origin/main | main, with a cloud |
| Ahead 2, behind 3 | 2 commits aren't on GitHub yet. 3 new ones to get. |
| Detached HEAD | You're looking at an old version |
| Revert | Take Back Only This |
| Reset, checkout of an old commit | Go Back to This Version |
| Cherry-pick | Copy Onto Current Branch |
| Stash | Set Aside |
| Rejected, non-fast-forward | GitHub has commits you don't have |

"GitHub" stands for whatever server the repository uses. For your own server over SSH,
it's the name in its address.

## The tab

**Where to find it.** A button in the toolbar shows the branch and opens the tab.
It's a tab like any other, one per window. It replaces the sidebar's Source
Control section, so there's a single place for Git. Files in the explorer still
show a letter when they've changed.

### The graph

- Every commit is a dot and every branch a colored line. **The branch you're on is
  always the straight line on the left**, in the accent color.
- Your uncommitted changes are the dashed dot at the top: not history yet.
- Branch names sit beside their newest commit. A cloud means it's on GitHub. A
  small laptop marks commits that are only on this Mac.
- **Work on a branch** by clicking any of its commits and pressing the blue button, by
  double-clicking its name, or from the branch menu.
- **Drag a branch onto another** to merge it. A hint beside the pointer says what
  letting go will do, and the whole row counts as the target. There's a button and a
  menu command for it too.
- Rolling back is only offered for commits that are part of the branch you're on. For
  others, the buttons are about their own branch.
- A new commit drops into place on the line, unless Reduce Motion is on.

### Committing

- Everything is ticked at first. Untick what doesn't belong, down to single
  chunks of a file.
- If something was already staged in the terminal, only that starts ticked.
- Ticks live in the app until you commit, so the terminal isn't surprised.
- The button says exactly what will happen: "Commit 4 Files to main".
- It warns before committing likely secrets (`.env`, keys), very large files, or
  leftover conflict markers.

### One commit

![A commit](images/git-commit.png)

**Go Back to This Version** is the rollback. All files become what they were then, as
a new commit on top, so nothing in between is lost and it's safe after a push.
**Take Back Only This** reverses a single commit and keeps everything after it.

### Merging

![Merging](images/git-merge.png)

Conflicts are predicted before anything changes. If there are some, you can still
go on, and choose later.

### Conflicts

![Conflicts](images/git-conflicts.png)

- One place at a time, side by side, named after the branches. No markers in the
  code.
- Click a version, keep both, or edit by hand in a normal tab.
- **Stop Merging** puts everything back.

## Fixing problems

| What happened | What the app offers |
| --- | --- |
| GitHub has commits you don't | Get them, then push, in one click |
| A merge, or something started in the terminal, is half done | Finish it, or stop and go back |
| Committed to the wrong branch | Move the last commits to another branch |
| Typo in the last message, a forgotten file, or committed too early | Undo, which keeps the changes and puts the message back |
| Switching branches would overwrite changes | Bring them along, or set them aside until you're back |
| Looking at an old version | Back to the branch, or start one here |
| No repository | Start tracking this folder, with a suggested `.gitignore` |
| Git doesn't know your name | Asks once for a name and an email |
| Not connected to GitHub | Asks for the address and explains where to find it |
| The login was refused, or the server is new to this Mac | The same push in a terminal tab, where a password can be typed |
| Another Git command is running, or crashed | Waits, or clears the leftover lock when it's safe |

## Undo

Before anything that changes the repository, the app saves:

- where every branch pointed, and which one you were on
- a snapshot of all files that aren't ignored, including new and unsaved-to-Git
  ones, and what was staged

The snapshot is an ordinary Git commit under `refs/codewindow/undo/`, made with a
temporary index, so nothing you see changes. The graph hides those references and
a normal push doesn't include them. They're removed after 30 days.

Tests undo and redo seven kinds of action on real repositories with staged, edited,
new, deleted and ignored files, and compare everything afterwards.

**What it can't take back:** a push. Others may already have it. There, the app
offers Take Back, which adds a new commit that reverses the old one. Ignored files
and new files over 20 MB aren't in the snapshot, and no action in the app deletes them.
Undoing "Set Aside" isn't needed: Bring Back does that.

If files changed since the action, undo first says what would be replaced.

## How it works underneath

The app runs the `git` command, so your settings, hooks, signing and logins behave
as they do in the terminal, and the terminal and the tab always agree.

| Need | Command |
| --- | --- |
| Changes and branch | `git status --porcelain=v2 --branch -z` |
| History | `git log --topo-order -z --format=…`, a page at a time |
| Branches | `git for-each-ref` |
| Diff | `git diff --no-color --no-ext-diff` |
| Predict conflicts | `git merge-tree --write-tree --name-only` |
| Commit part of a file | `git apply --cached` |
| Commit | `git commit -F -`, with the message on standard input |
| Snapshot | `git write-tree` with a temporary `GIT_INDEX_FILE`, `git commit-tree` |

Rules:

- Only machine-readable formats, with `-z` where offered. File names can contain
  anything.
- Arguments go as a list, never through a shell, with `--` before paths. Branch
  names can't start with a dash.
- Commands that change something run one at a time.
- `GIT_OPTIONAL_LOCKS=0` for background checks, so they never block the terminal.
- `GIT_TERMINAL_PROMPT=0`, so a missing password fails with a message instead of
  waiting forever.
- Nothing runs in a folder that isn't trusted. A repository's own settings can name
  programs to run.

Checks run after file changes, when `.git` changes (such as a commit in the
terminal), and when the app becomes active. One at a time; if more happens
meanwhile, one more follows. Getting news from GitHub happens every few minutes
while the tab is open, and can be turned off.

`GraphLayout` in `GitClient` decides where dots and lines go. It's tested with 200
random histories.

Before any action, files with unsaved edits are saved, so Git sees what's on screen.

Things to know before changing it:

- Test against real repositories. `TestRepository` makes one, with a server.
- Work on bytes in diffs. In Swift, `\r\n` is a single character.
- `GIT_LITERAL_PATHSPECS` is on, so file names are never patterns. `git stash` breaks
  with it and turns it off.
- Dragging is an ordinary mouse gesture, not the system's drag and drop. That can say
  what will happen, and tests can send it real mouse events.
- Plurals are written out in `Count`. The system's automatic ones take "commit" for a
  verb and say "3 commit".
- `git reset` during a merge ends the merge.

## Not done yet

- A list of recently lost commits, to bring back from

## Left out

- **Pull requests.** Not needed for working alone.

- **Force push, rebase and submodule editing.** Use the terminal. The app shows a
  rebase in progress and helps finish or stop it.
