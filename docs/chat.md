# Chat with a model

A tab where a model can read the open project and, only with your say-so,
change it. It talks to Ollama on this Mac, or to any OpenAI-compatible API.

## Who may do what

| The model wants to | What happens |
| --- | --- |
| List, read and search files | Runs straight away |
| See the project check's problems, imports, Git changes | Runs straight away |
| Write or edit a file | Waits for you, with the difference shown |
| Run a command or script | Waits for you, with the exact command shown |

Rules that hold whatever the model, or a file it has read, says:

- There's no "always allow". Each change is approved on its own.
- Approving has no keyboard shortcut, so typing can't approve anything.
- Files can only be read and written inside the open folder. Links that lead
  out of it are refused, and nothing is ever written into `.git`.
- A file that changed since you saw the difference isn't written, and neither
  is one with unsaved edits.
- A model that isn't on this Mac also has to ask before it reads a file that
  looks like it holds secrets (`.env`, keys), and searches skip those. This
  includes Ollama's cloud models. It can be turned off in Settings.
- The check and Git run code from the project, so they need a trusted folder.

A command you approve runs as you, and can do anything you can. Read it.

## The tools

The tools are part of the app, described to the model the way MCP describes
tools (a name, a description and a JSON schema). There is no separate server
to start. Connecting other MCP servers is on the roadmap.

## Context

A model only sees as much as its context window. Ollama silently drops the
start of a conversation that's too long, so the app keeps it from happening:

- You choose the size; it's sent to Ollama as `num_ctx`.
- The meter shows how full it is, from the model's own count when it gives one.
- When it gets tight, old tool results are left out first, then the oldest
  questions. The chat says so when it does.

## Memory

For Ollama the tab shows what each loaded model takes, how much of that is on
the GPU, and the Mac's memory, with a button to unload.

## Keys

API keys are kept in the Keychain and only sent to the address they were
entered for. A redirect to another address is refused.
