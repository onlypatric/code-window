import Foundation

/// Makes zsh report its folder, the running command and its exit status, and
/// adds the `edit` command.
///
/// zsh is started with `ZDOTDIR` pointing at a small folder of startup files.
/// They load the person's own files as usual and then add hooks that send
/// OSC 7 (folder) and OSC 133 (command started and finished). No dotfiles are
/// changed. The approach comes from ShellSwift, with names of its own so the
/// two apps never overwrite each other's files.
enum ZshIntegration {
    /// The private escape sequence that `edit` sends.
    nonisolated static let editCode = 7771

    /// Extra "KEY=VALUE" entries for starting zsh, or nil if the files
    /// couldn't be written. zsh then runs without the extras.
    static func environment(editToken: String) -> [String]? {
        guard let folder = writeFiles() else { return nil }
        let environment = ProcessInfo.processInfo.environment
        return [
            "ZDOTDIR=\(folder.path(percentEncoded: false))",
            "CODEWINDOW_ZSH_DIR=\(folder.path(percentEncoded: false))",
            "CODEWINDOW_USER_ZDOTDIR=\(environment["ZDOTDIR"] ?? environment["HOME"] ?? NSHomeDirectory())",
            "CODEWINDOW_EDIT_TOKEN=\(editToken)",
        ]
    }

    private static func writeFiles() -> URL? {
        do {
            let folder = URL.applicationSupportDirectory.appending(path: "CodeWindow/zsh", directoryHint: .notDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for (name, text) in [".zshenv": forward(".zshenv"), ".zprofile": forward(".zprofile"), ".zshrc": zshrc] {
                try Data(text.utf8).write(to: folder.appending(path: name), options: .atomic)
            }
            return folder
        } catch {
            return nil
        }
    }

    /// A startup file that loads the person's own file of the same name.
    private static func forward(_ name: String) -> String {
        """
        # Written by Code Window: loads your own \(name).
        [[ -r "$CODEWINDOW_USER_ZDOTDIR/\(name)" ]] && source "$CODEWINDOW_USER_ZDOTDIR/\(name)"

        """
    }

    private static let zshrc = #"""
    # Written by Code Window: loads your own .zshrc, then adds a few hooks.

    # Put ZDOTDIR back, so history and everything else use your own files.
    if [[ "$CODEWINDOW_USER_ZDOTDIR" == "$HOME" ]]; then
      unset ZDOTDIR
    else
      ZDOTDIR="$CODEWINDOW_USER_ZDOTDIR"
    fi
    # /etc/zshrc may already have pointed the history into our folder.
    [[ "$HISTFILE" == "$CODEWINDOW_ZSH_DIR"/* ]] && HISTFILE="${ZDOTDIR:-$HOME}/.zsh_history"

    [[ -r "${ZDOTDIR:-$HOME}/.zshrc" ]] && source "${ZDOTDIR:-$HOME}/.zshrc"

    __codewindow_encode() {
      # LC_ALL=C works byte by byte, so UTF-8 is encoded per byte.
      local LC_ALL=C str="$1" out="" c hex i
      for (( i = 1; i <= ${#str}; i++ )); do
        c="${str[i]}"
        case "$c" in
          [a-zA-Z0-9/._~-]) out+="$c" ;;
          *) printf -v hex '%%%02X' "'$c"; out+="$hex" ;;
        esac
      done
      print -rn -- "$out"
    }

    __codewindow_preexec() {
      __codewindow_ran=1
      printf '\e]133;C;cmdline_url=%s\a' "$(__codewindow_encode "$1")"
    }

    __codewindow_precmd() {
      local ec=$?   # must stay first: it reads the last command's status
      if [[ -n "$__codewindow_ran" ]]; then
        printf '\e]133;D;%d\a' "$ec"
        __codewindow_ran=
      fi
      printf '\e]7;file://%s%s\a' "$HOST" "$(__codewindow_encode "$PWD")"
    }

    autoload -Uz add-zsh-hook
    add-zsh-hook preexec __codewindow_preexec
    # First among the hooks, so prompt themes can't change $? before it.
    precmd_functions=(__codewindow_precmd ${precmd_functions:#__codewindow_precmd})

    # `edit FILE` opens a file in a tab. A command of your own with that name wins.
    if ! whence -w edit >/dev/null 2>&1; then
      edit() {
        if [[ $# -eq 0 ]]; then
          print -u2 "usage: edit FILE..."
          return 2
        fi
        local file
        for file in "$@"; do
          if [[ -d "$file" ]]; then
            print -u2 "edit: $file is a folder"
            return 1
          fi
          printf '\e]7771;%s;%s\a' "$CODEWINDOW_EDIT_TOKEN" "$(__codewindow_encode "${file:a}")"
        done
      }
    fi

    unset CODEWINDOW_USER_ZDOTDIR CODEWINDOW_ZSH_DIR

    """#
}
