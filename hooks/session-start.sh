#!/usr/bin/env bash
# SessionStart hook: put the critical decisions that the user has not seen and the questions that wait for the
# user (scripts/decisions.sh check) into the session's context, then the durable schedule's overdue, due and
# upcoming items (scripts/schedule.sh check), so the orchestrator does the due work first and re-creates
# in-session timers for the upcoming items. Silent (no output, exit 0) outside a git repository, without
# .dev-loop.json, and when nothing is there to show (the schedule only with "schedule" in the config); an
# unknown schedule.timezone is warned about in its output (a hook's stderr may not reach the session). Never
# blocks a session: exit 0.
# The hook also runs after a compaction, in the middle of a run, when the user may be away. Thus only a source that
# means a new session (startup, resume, clear) asks to show the entries; compact, an unknown or a missing source gives
# them only as context for the report at the end of the run. No output names the command that marks them.
set -u
hooks_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../scripts/lib/common.sh
. "$hooks_dir/../scripts/lib/common.sh"
# shellcheck source=../scripts/lib/schedule.sh
. "$hooks_dir/../scripts/lib/schedule.sh"

source=$(json_get source)
cd "${CLAUDE_PROJECT_DIR:-.}" 2>/dev/null || exit 0
dl_load_config
[ -n "$DL_ROOT" ] && [ -f "$DL_CONFIG" ] || exit 0
decisions=$("$hooks_dir/../scripts/decisions.sh" check 2>&1)
if [ -n "$decisions" ]; then
  printf '%s\n' "$decisions"
  # The heading of a list starts a line; the text of an entry never does. Without a list there is only an error.
  if ! printf '%s\n' "$decisions" | grep -E '^(critical decisions to report|questions that wait for the user) \(' >/dev/null; then
    echo "The critical decisions of the loop cannot be read. Tell the user, with the path of the file."
  else
    case $source in
      startup | resume | clear)
        echo "Show the user the entries above first, and ask each waiting question again, with its recommendation. Only the session that runs the loop marks the decisions as reported (dev-loop skill, section 8b); another session, for example for the status, marks nothing."
        ;;
      *)
        echo "This is context for a run that continues. Do not mark these decisions as reported now: report them when the loop stops (dev-loop skill, section 8b). The questions still wait for the user."
        ;;
    esac
  fi
fi
dl_schedule_on || exit 0
warning=$(dl_schedule_tz_warning)
items=$("$hooks_dir/../scripts/schedule.sh" check 2>/dev/null) || items=""
[ -n "$warning" ] && echo "$warning"
[ -n "$items" ] || exit 0
printf '%s\n' "$items"
echo "Do the OVERDUE and DUE items first (mark each done with ${hooks_dir%/hooks}/scripts/schedule.sh done <line>), then re-create an in-session timer for each UPCOMING item."
exit 0
