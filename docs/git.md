# Git

Code Window runs the `git` command instead of using a Git library. Your config,
hooks, signing, SSH keys and credential helper then work exactly as they do in
the terminal.

## Source Control sidebar

- Commit message field and Commit button
- Staged and unstaged changes, with letters for modified, added, deleted,
  renamed, untracked and conflicted
- Click a file to see its diff in a tab
- Stage, unstage or discard a file; later, single hunks
- Branch menu in the toolbar: switch, create, fetch, pull, push, ahead/behind

## Commands used

| Need | Command |
| --- | --- |
| Status and branch | `git status --porcelain=v2 --branch -z` |
| Diff | `git diff --no-color --no-ext-diff`, with `--cached` for staged |
| Stage, unstage | `git add`, `git restore --staged` |
| Stage a hunk | `git apply --cached`, with the patch on standard input |
| Commit | `git commit -F -`, with the message on standard input |
| Branches | `git for-each-ref`, `git switch` |
| Sync | `git fetch`, `git pull`, `git push` |
| History, blame | `git log -z --format=…`, `git blame --porcelain` |

Rules:

- Use only the machine-readable formats, with `-z` where offered. File names can
  contain spaces, quotes and line breaks.
- Pass arguments as a list, never through a shell, with `--` before paths.
- Set `GIT_OPTIONAL_LOCKS=0` for background status checks, so they don't block a
  Git command you are running in the terminal.
- Set `GIT_TERMINAL_PROMPT=0`, so a missing password fails with a message
  instead of waiting forever. The error offers to run the command in a terminal.
- Run commands that change the repository one at a time.
- Show Git's own error text. Hook output is often the useful part.

## When status refreshes

- After a group of file changes in the workspace
- When `.git/HEAD`, `.git/index` or the refs change, which covers commits made
  in the terminal
- When the app becomes active

Only one check runs at a time. If changes arrive meanwhile, one more follows.
Worktrees and submodules keep their data elsewhere, so the location comes from
`git rev-parse --git-dir`, not from assuming a `.git` folder.

## Safety

- **Discard** asks first. Untracked files go to the Trash. For tracked files the
  app keeps a copy of the discarded version, so the action can be undone.
- **Force push** isn't in the interface. Use the terminal.
- **Pull** follows your Git config for merge or rebase.
- **Untrusted folders** run no Git commands. See
  [Security](architecture.md#security).

## Merge conflicts

First version: conflicted files are listed separately, conflict blocks are
highlighted, and each has *Use Current*, *Use Incoming* and *Use Both*. A
three-way merge view is not planned.

## Not planned

Pull requests, issues and hosting-service accounts. The `gh` command works in
the terminal.
