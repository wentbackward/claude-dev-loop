#!/usr/bin/env bash
# Print the dev-loop paths of the current repository, so prompts and notes use absolute paths.
#
# Usage: paths.sh notes <branch> | notes-dir | logs | events | gate | worktree <n> | worktrees | state | doc-audit |
#        architect | scenarios | schedule | decisions | config | root
set -u
scripts_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/common.sh
. "$scripts_dir/lib/common.sh"
dl_help "$0" "${1:-}"
# shellcheck source=lib/scenarios.sh
. "$scripts_dir/lib/scenarios.sh"
# shellcheck source=lib/schedule.sh
. "$scripts_dir/lib/schedule.sh"
# shellcheck source=lib/decisions.sh
. "$scripts_dir/lib/decisions.sh"

dl_load_config
[ -n "$DL_ROOT" ] || dl_die "not inside a git repository"
case "${1:-}" in
  notes)
    [ -n "${2:-}" ] || dl_die "usage: paths.sh notes <branch>"
    mkdir -p "$(dl_notes_dir)"
    dl_note_file "$2"
    ;;
  notes-dir) dl_notes_dir ;;
  logs) dl_logs_dir ;;
  events) dl_events_file ;;
  gate) dl_gate_dir ;;
  worktree)
    case ${2:-} in "" | *[!0-9]*) dl_die "usage: paths.sh worktree <ticket number>" ;; esac
    dl_worktree_dir "$2"
    ;;
  worktrees) dl_worktrees_dir || dirname "$DL_ROOT" ;;
  state) printf '%s\n' "$DL_STATE" ;;
  doc-audit)
    mkdir -p "$DL_STATE"
    dl_doc_audit_file
    ;;
  architect)
    mkdir -p "$DL_STATE"
    dl_architect_file
    ;;
  scenarios) dl_scenarios_dir ;;
  schedule) dl_schedule_file ;;
  decisions) dl_decisions_file ;;
  config) printf '%s\n' "$DL_CONFIG" ;;
  root) printf '%s\n' "$DL_ROOT" ;;
  *) dl_die "usage: paths.sh notes <branch> | notes-dir | logs | events | gate | worktree <n> | worktrees | state | doc-audit | architect | scenarios | schedule | decisions | config | root" ;;
esac
