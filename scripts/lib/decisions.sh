# shellcheck shell=bash
# The critical decisions and the waiting questions of the loop: where they are, how to append and read them.
# Source scripts/lib/common.sh first and call dl_load_config.
#
# The file has one JSON object per line and only grows: "decision" and "question" entries, and later
# "reported" and "answer" lines that name an entry by its id. A change of state is a new line, never an edit,
# so a reader needs no lock. A second entry with the same id is ignored.

# dl_decisions_file: the file of this repository.
dl_decisions_file() {
  printf '%s/decisions.jsonl\n' "$DL_STATE"
}

# _dl_decisions_lock FILE: take the lock file. bash itself creates it exclusively (noclobber): the mkdir of some
# systems can succeed for two processes at once. The file holds the pid of its writer. After 10 seconds, a waiter
# removes the lock only when that process is gone (or never wrote its pid); after 30 seconds it gives up, and
# names the lock and its process.
_dl_decisions_lock() {
  local tries=0 owner
  until (set -C && echo "$$" >"$1") 2>/dev/null; do
    tries=$((tries + 1))
    if [ "$tries" -ge 300 ]; then
      [ ! -e "$1" ] || dl_warn "the lock $1 is held by process $(cat "$1" 2>/dev/null); remove the file if that is not a dev-loop script"
      return 1
    fi
    if [ "$tries" -ge 100 ] && owner=$(cat "$1" 2>/dev/null); then
      if [ -z "$owner" ] || ! kill -0 "$owner" 2>/dev/null; then rm -f "$1"; fi
    fi
    sleep 0.1
  done
}

# dl_decisions_append TYPE ID [KEY VALUE]...: append one line, every value a JSON string.
dl_decisions_append() {
  local file line status=0
  file=$(dl_decisions_file)
  line="{\"t\":\"$(date -u +%Y-%m-%dT%H:%M:%SZ)\",\"type\":$(dl_json_string "$1"),\"id\":$(dl_json_string "$2")"
  shift 2
  while [ $# -ge 2 ]; do
    line+=",\"$1\":$(dl_json_string "$2")"
    shift 2
  done
  mkdir -p "$DL_STATE" && _dl_decisions_lock "$file.lock" || return 1
  # A torn last line (a full disk, a crash) must not swallow this entry.
  if [ -s "$file" ] && [ -n "$(tail -c 1 "$file" 2>/dev/null)" ]; then line=$'\n'$line; fi
  { printf '%s}\n' "$line" >>"$file"; } 2>/dev/null || status=1
  rm -f "$file.lock"
  return "$status"
}

# _dl_decisions_lines: each line of the file as tab-separated fields: type, id, t, kind, ticket, what, why,
# alternative, reverse, recommend, answer ("-" when missing, control characters as spaces); "BAD" for a line
# that is not a JSON object.
_dl_decisions_lines() {
  if dl_have_jq; then
    jq -R -r 'def f: if . == null or . == "" then "-" else tostring | gsub("[[:cntrl:]]"; " ") end;
      if test("^\\s*$") then empty else (fromjson? // null) end
      | if type == "object" then [.type, .id, .t, .kind, .ticket, .what, .why, .alternative, .reverse, .recommend,
          .answer] | map(f) | join("\t") else "BAD" end' "$1"
  else
    python3 -I -c '
import json, re, sys
sys.stdout.reconfigure(encoding="utf-8", errors="replace")
keys = ("type", "id", "t", "kind", "ticket", "what", "why", "alternative", "reverse", "recommend", "answer")
with open(sys.argv[1], encoding="utf-8", errors="replace", newline="\n") as handle:
    for line in handle:
        if not line.strip():
            continue
        try:
            entry = json.loads(line)
        except ValueError:
            entry = None
        if isinstance(entry, dict):
            values = [entry.get(key) for key in keys]
            print("\t".join("-" if v in (None, "") else re.sub(r"[\x00-\x1f\x7f-\x9f]", " ", str(v)) for v in values))
        else:
            print("BAD")
' "$1"
  fi
}

# dl_decisions_rows: one line per entry: its state (unreported or reported for a decision, waiting or answered
# for a question) and the fields of _dl_decisions_lines after the type. The order is the order of importance:
# gate changes, then PRD, architecture and cleanup, the oldest first in each kind. A last line
# "UNREADABLE<TAB>n" counts the lines that are not entries. Nothing without a file; fails when it cannot read it.
dl_decisions_rows() {
  local file lines
  file=$(dl_decisions_file)
  [ -e "$file" ] || return 0
  lines=$(_dl_decisions_lines "$file") || return 1
  printf '%s\n' "$lines" | awk -F'\t' -v OFS='\t' '
    $1 == "BAD" { bad++; next }
    $1 == "reported" { reported[$2] = 1; next }
    $1 == "answer" { if (!($2 in answer)) answer[$2] = $11; next }
    ($1 == "decision" || $1 == "question") && !($2 in type) {
      order[++n] = $2; type[$2] = $1; kind[$2] = $4
      row[$2] = $2 OFS $3 OFS $4 OFS $5 OFS $6 OFS $7 OFS $8 OFS $9 OFS $10
    }
    function state(id) {
      if (type[id] == "question") return (id in answer) ? "answered" : "waiting"
      return (id in reported) ? "reported" : "unreported"
    }
    function print_kind(k,   i, id) {
      for (i = 1; i <= n; i++) {
        id = order[i]
        if (kind[id] == k || (k == "" && !(kind[id] in known))) print state(id), row[id], (id in answer) ? answer[id] : "-"
      }
    }
    END {
      count = split("gate prd architecture cleanup", kinds, " ")
      for (i = 1; i <= count; i++) known[kinds[i]] = 1
      for (i = 1; i <= count; i++) print_kind(kinds[i])
      print_kind("")
      if (bad) print "UNREADABLE", bad
    }'
}

# dl_decisions_counts: "<decisions not reported> <questions waiting>"; fails when the file cannot be read.
dl_decisions_counts() {
  local rows
  rows=$(dl_decisions_rows 2>/dev/null) || return 1
  printf '%s\n' "$rows" | awk -F'\t' '$1 == "unreported" { u++ } $1 == "waiting" { w++ } END { print u + 0, w + 0 }'
}
