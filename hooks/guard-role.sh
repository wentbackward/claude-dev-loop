#!/usr/bin/env bash
# PreToolUse hook: git commands that a stop condition forbids are refused in every loop project (unless
# "guard": false); the implementer, test-engineer and code-reviewer may not touch the holdout scenario
# store; in identity mode, GitHub writes only through as-role.sh with the agent's own role, no merges or
# repository admin by agents, no reads of role credentials (logic in guard-role.py).
# With "targeted", the arguments of the targeted runners (go test, pytest, make <target>, ...) are checked.
# A no-op without python3 or without .dev-loop.json; without "scenarios", "factory" or "identities" only
# Bash calls that may run git, or every Bash call with "targeted", reach guard-role.py.
# When python3 cannot run guard-role.py, a Bash call that may run git is refused (unless "guard": false).
command -v python3 >/dev/null 2>&1 || exit 0
trap '' INT # an interrupt must not end the hook before the call is checked
guard="$(dirname "${BASH_SOURCE[0]}")/guard-role.py"

# is_bash EVENT: true for a call of the Bash tool.
is_bash() {
  printf '%s' "$1" | grep -qE '"tool_name"[[:space:]]*:[[:space:]]*"Bash"'
}

# may_name_git EVENT: true when the command may run git: "git" in any case in the event once line continuations,
# quotes, backslashes, braces, commas and $ are removed, a \u escape (which only the decoded command shows), an
# ANSI-C string ($'...', which may spell git with escapes, or $\' in nested text) or a glob character (gi? may
# match git).
may_name_git() {
  printf '%s' "$1" | grep -qF -e '\u' -e "\$'" -e "\$\\" -e '*' -e '?' -e '[' ||
    printf '%s' "$1" | sed 's/\\\\\\n//g' | tr -d "\\\\\"'{},\$" | grep -qi git
}

# bash_command EVENT: the command member of the event as written in the JSON; nothing when it cannot be found.
bash_command() {
  printf '%s' "$1" | LC_ALL=C grep -oE '"command"[[:space:]]*:[[:space:]]*"([^"\\]|\\.)*"'
}

# unchecked_may_run_git EVENT: true for a Bash call that may run git. Only its command counts, not a path such as
# cwd; a call without a readable command counts too.
unchecked_may_run_git() {
  local command
  is_bash "$1" || return 1
  command=$(bash_command "$1") || return 0
  may_name_git "$command"
}

# check_call CONFIG EVENT [OPTION]: exit with the answer of guard-role.py. Any status but 0 and 2 means that it did
# not check the call (such as a python3 that is too old), and Claude Code would let the call run.
check_call() {
  local status
  printf '%s' "$2" | python3 -I "$guard" ${3:+"$3"}
  status=$?
  case $status in 0 | 2) exit "$status" ;; esac
  if [ -f "$1" ] && ! grep -qsE '"guard"[[:space:]]*:[[:space:]]*false' "$1" && unchecked_may_run_git "$2"; then
    echo "dev-loop guard: python3 cannot run the guard (exit $status), so it cannot check this git command; it needs Python 3.9 or later. Ask the owner to correct python3, or to run the command" >&2
    exit 2
  fi
  exit "$status"
}

if [ -n "${CLAUDE_PROJECT_DIR:-}" ] && [ -z "${DEV_LOOP_CONFIG:-}" ]; then
  config="$CLAUDE_PROJECT_DIR/.dev-loop.json"
  [ -f "$config" ] || { cat >/dev/null; exit 0; }
  if ! grep -qsE '"(identities|scenarios|factory)"' "$config"; then
    event=$(cat)
    is_bash "$event" || exit 0
    # Only a command that may run git needs the Python guard. With "targeted", every Bash call goes to it: the
    # runners' arguments are checked too.
    grep -qsF '"targeted"' "$config" || may_name_git "$event" || exit 0
    check_call "$config" "$event" --git-only
  fi
fi
check_call "${DEV_LOOP_CONFIG:-${CLAUDE_PROJECT_DIR:-$PWD}/.dev-loop.json}" "$(cat)"
