#!/usr/bin/env bash
# The critical decisions of the loop that the user has not seen yet, and the questions that wait for the user.
# They stay in ~/.dev-loop/<repo>/decisions.jsonl (paths.sh decisions), outside git, so a restart or a context
# summary does not lose them. The dev-loop skill, section 8b, lists what a critical decision is.
#
# Usage: decisions.sh add <kind> [ticket=<n>] what=<text> why=<text> alternative=<text> reverse=<text> [key=<text>]
#        decisions.sh ask <kind> [ticket=<n>] what=<question> recommend=<text> [why=<text>] [alternative=<text>]
#                           [key=<text>]
#        decisions.sh report | check
#        decisions.sh reported <id>...
#        decisions.sh answer <id> <text>
#        decisions.sh list
#
# The kinds are gate, prd, architecture and cleanup. add records a decision and ask records a question; with
# key, the same key again records nothing: add says so (exit 0), ask refuses (exit 1) and prints the answer or
# that the question waits. report prints the decisions that are not reported (gate changes first), the command
# that marks them, and the waiting questions, or one line when there are none; check prints the entries without
# that command, and nothing when there are none (the SessionStart hook). Neither marks anything: reported marks
# exactly the decisions it is given, after they were shown, so one that was recorded in between is not lost.
# answer ends a question. list prints every entry with its state. Several writers can run at the same time. The
# gate (dark mode) and the orchestrator write. Exit: 0, 1 a question that was asked before, no such decision or
# no such waiting question (nothing is written), 2 usage or the file cannot be read or written.
set -u
scripts_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/common.sh
. "$scripts_dir/lib/common.sh"
dl_help "$0" "${1:-}"
# shellcheck source=lib/decisions.sh
. "$scripts_dir/lib/decisions.sh"

# usage_error MESSAGE: the message and the usage on stderr, exit 2.
usage_error() {
  echo "dev-loop: $1" >&2
  dl_usage "$0" >&2
  exit 2
}

# append ARGS...: dl_decisions_append, or stop: a decision that is not on disk is lost.
append() {
  dl_decisions_append "$@" || dl_die "cannot write $(dl_decisions_file)"
}

# read_rows: set rows to the entries, or stop: an unreadable file must not look like "no decisions".
read_rows() {
  rows=$(dl_decisions_rows 2>/dev/null) || dl_die "cannot read $(dl_decisions_file)"
}

# ids_in STATE: the ids of the entries in that state, one per line.
ids_in() {
  printf '%s\n' "$rows" | awk -F'\t' -v state="$1" '$1 == state { print $2 }'
}

# need NAME VALUE: a required text must hold more than spaces.
need() {
  case $2 in *[![:space:]]*) ;; *) usage_error "$1=<text> is missing or empty" ;; esac
}

# record TYPE KIND KEY=VALUE...: append a decision or a question, once per key.
record() {
  local type=$1 kind=${2:-} pair id="" ticket="" what="" why="" alternative="" reverse="" recommend="" key="" known
  case $kind in gate | prd | architecture | cleanup) ;; *) usage_error "the kind \"$kind\" is not gate, prd, architecture or cleanup" ;; esac
  shift 2
  for pair in "$@"; do
    case $pair in
      ticket=*) ticket=${pair#*=} ticket=${ticket#\#} ;;
      what=*) what=${pair#*=} ;;
      why=*) why=${pair#*=} ;;
      alternative=*) alternative=${pair#*=} ;;
      reverse=*) reverse=${pair#*=} ;;
      recommend=*) recommend=${pair#*=} ;;
      key=*) key=${pair#*=} ;;
      *) usage_error "\"$pair\" is not one of the <name>=<text> arguments" ;;
    esac
  done
  case $ticket in *[!0-9]*) usage_error "the ticket \"$ticket\" is not a number" ;; esac
  need what "$what"
  if [ "$type" = question ]; then
    need recommend "$recommend"
  else
    need why "$why"
    need alternative "$alternative"
    need reverse "$reverse"
  fi
  if [ -n "$key" ]; then
    id="key-$(printf '%s' "$type $key" | git hash-object --stdin)" || dl_die "git hash-object failed"
    read_rows
    known=$(printf '%s\n' "$rows" | awk -F'\t' -v id="$id" '$2 == id {
      print $1 ($5 == "-" ? "" : ", ticket #" $5) ($11 == "-" ? "" : ", answer: " $11) }')
    if [ -n "$known" ]; then
      [ "$type" = decision ] || no_entry "already asked: $known ($id)"
      echo "already recorded: $known ($id)"
      return 0
    fi
  else
    id="$(date -u +%Y%m%d%H%M%S)-$$-$RANDOM"
  fi
  append "$type" "$id" kind "$kind" ticket "$ticket" what "$what" why "$why" alternative "$alternative" \
    reverse "$reverse" recommend "$recommend"
  echo "recorded: $id"
}

# print_entries STATE: the entries in that state, numbered.
print_entries() {
  local number=0 state id time kind ticket what why alternative reverse recommend
  while IFS=$'\t' read -r state id time kind ticket what why alternative reverse recommend _; do
    [ "$state" = "$1" ] || continue
    number=$((number + 1))
    [ "$ticket" = - ] && ticket="" || ticket="#$ticket "
    printf '%s. [%s] %s%s\n' "$number" "$kind" "$ticket" "$what"
    [ "$recommend" = - ] || printf '   recommended: %s\n' "$recommend"
    [ "$why" = - ] || printf '   why: %s\n' "$why"
    [ "$alternative" = - ] || printf '   alternative: %s\n' "$alternative"
    [ "$reverse" = - ] || printf '   reverse: %s\n' "$reverse"
    printf '   recorded: %s\n' "$time"
    [ "$state" = unreported ] ||
      printf "   after the answer, write it on the ticket, then run: %s/decisions.sh answer %s '<the answer>'\n" "$scripts_dir" "$id"
  done <<<"$rows"
}

# report [quiet]: the decisions to report, the command that marks them and the waiting questions; without any, one
# line. With quiet, no command, and nothing when there are none.
report() {
  local decisions questions unreadable
  read_rows
  decisions=$(ids_in unreported)
  questions=$(ids_in waiting)
  unreadable=$(ids_in UNREADABLE)
  if [ -n "$decisions" ]; then
    echo "critical decisions to report ($(printf '%s\n' "$decisions" | wc -l | tr -d ' ')), the most important first:"
    print_entries unreported
    [ -n "${1:-}" ] || echo "when the loop stops, and only after the user saw them, run: $scripts_dir/decisions.sh reported $(printf '%s\n' "$decisions" | paste -sd' ' -)"
  elif [ -z "${1:-}" ]; then
    echo "critical decisions: none to report"
  fi
  if [ -n "$questions" ]; then
    echo "questions that wait for the user ($(printf '%s\n' "$questions" | wc -l | tr -d ' ')):"
    print_entries waiting
  fi
  [ -z "$unreadable" ] || echo "warning: $unreadable unreadable line(s) in $(dl_decisions_file); read them by hand"
}

# no_entry MESSAGE: exit 1, nothing written.
no_entry() {
  echo "dev-loop: $1" >&2
  exit 1
}

# mark_reported ID...: mark these decisions; one that is already marked is fine, an unknown id marks nothing.
mark_reported() {
  local id known
  [ $# -gt 0 ] || usage_error "reported needs the ids that report printed"
  read_rows
  known=$(ids_in unreported; ids_in reported)
  for id in "$@"; do
    printf '%s\n' "$known" | grep -qxF -- "$id" || no_entry "no decision has the id \"$id\"; nothing is marked"
  done
  for id in "$@"; do append reported "$id"; done
  echo "reported: $*"
}

# answer ID TEXT: end a waiting question.
answer() {
  [ $# -eq 2 ] || usage_error "answer needs an id and one text"
  need answer "$2"
  read_rows
  ids_in waiting | grep -qxF -- "$1" || no_entry "no waiting question has the id \"$1\""
  append answer "$1" answer "$2"
  echo "answered: $1"
}

# list_all: every entry with its state, one per line.
list_all() {
  read_rows
  [ -n "$rows" ] || echo "no critical decisions ($(dl_decisions_file))"
  printf '%s\n' "$rows" | awk -F'\t' 'NF > 2 {
    print $1 " " $3 " [" $4 "] " ($5 == "-" ? "" : "#" $5 " ") $6 ($11 == "-" ? "" : " | answer: " $11) " (" $2 ")"
  }'
}

dl_load_config
[ -n "$DL_ROOT" ] || dl_die "not inside a git repository"
command=${1:-}
[ $# -eq 0 ] || shift
case $command in
  add) record decision "$@" ;;
  ask) record question "$@" ;;
  report) report ;;
  check) report quiet ;;
  reported) mark_reported "$@" ;;
  answer) answer "$@" ;;
  list) list_all ;;
  *) usage_error "unknown command \"$command\"" ;;
esac
