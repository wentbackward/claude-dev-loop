#!/usr/bin/env bash
# shellcheck disable=SC2015,SC2016  # pass/fail never fail; single quotes are expanded by the inner shell
# Smoke test of the plugin's hooks and scripts on a throwaway project with a local bare origin.
# No network, no real GitHub: `gh` is tests/fake-gh. Each run makes a new work dir under TMPDIR, removed at
# the end of a green run unless DEV_LOOP_KEEP_WORK=1 (scripts/lib/workdirs.sh); a red run keeps and names it.
#
# Usage: tests/smoke.sh [--section <id or name>]... [--list]
#   (none)            run every section
#   --section <id>    run the shared setup, then only that section and the sections it needs (smoke_needs),
#                     in file order, then the summary; <id> is a section number (11, 11b) or text from one
#                     of the section's comment lines (the first match wins). Repeatable.
#   --list            print each section's id, the sections it needs, and its title
#
# A section starts at a line "# <n>. " or "# <n><letter>. " at column 0 (smoke_header) and ends where the
# next starts; the summary from the line 'dl_suite_end smoke' (smoke_foot) on is shared. A header whose
# number is below the previous one's is an error: every mode prints it and exits 2 before running anything
# (a numbered list inside a section is indented, "#   1. ", so it is not a header). A section that uses the
# state or helpers of earlier ones names them in smoke_needs.
set -u
plugin=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
smoke_file="$plugin/tests/${BASH_SOURCE[0]##*/}"
smoke_header='^# [0-9]+[a-z]?[.] ' # a section header (ERE); its id is the text between "# " and ". "
smoke_foot='^dl_suite_end smoke ' # the line where the shared summary starts (ERE and BRE)

# smoke_usage: the Usage block of this header.
smoke_usage() {
  awk '/^# Usage:/ { on = 1 } on && !/^#/ { exit } on && /^#$/ { exit } on { sub(/^# ?/, ""); print }' "$smoke_file"
}

# smoke_needs ID: the sections whose state or helpers section ID uses directly (the runner adds theirs).
smoke_needs() {
  case $1 in
    2) echo 1 ;;
    3 | 4 | 6 | 7 | 10 | 11 | 13 | 15 | 25) echo 2 ;;
    5) echo 4 ;;
    8 | 9) echo 7 ;;
    11c) echo 11b ;;
    12) echo 5 6 8 9 10 11 ;;
    14) echo 13 ;;
    14b) echo 14 ;;
    14c) echo 11b 14b ;;
    16) echo 5 14 ;;
    16b | 16e | 16g) echo 2 ;;
    16d) echo 16c ;;
    16f) echo 16b ;;
    27b) echo 27 ;;
  esac
}

# smoke_sections: one line per section, "<id> TAB <first line> TAB <last line> TAB <title>", in file order.
smoke_sections() {
  awk -v hdr="$smoke_header" -v foot_re="$smoke_foot" 'BEGIN { OFS = "\t" }
    $0 ~ foot_re { foot = NR; exit }
    match($0, hdr) {
      if (cur != "") print cur, start, NR - 1, title
      cur = substr($0, 3, RLENGTH - 4); start = NR; title = substr($0, RLENGTH + 1)
    }
    END { if (cur != "") print cur, start, foot - 1, title }' "$smoke_file"
}

# smoke_order_error: the first section header numbered below the previous one, with its line; empty when
# the sections are in order.
smoke_order_error() {
  awk -v hdr="$smoke_header" -v foot_re="$smoke_foot" 'BEGIN { last = -1 }
    $0 ~ foot_re { exit }
    match($0, hdr) {
      n = substr($0, 3, RLENGTH - 4) + 0
      if (n < last) { print "line " NR ": " $0; exit }
      last = n
    }' "$smoke_file"
}

# smoke_find ID_OR_NAME: the id of the section with that id, else of the one holding the first comment line
# (a line starting "# ") that contains the text; fails when there is none.
smoke_find() {
  local lineno
  smoke_sections | awk -F'\t' -v id="$1" '$1 == id { print id; found = 1; exit } END { exit !found }' && return 0
  [ -n "$1" ] || return 1
  lineno=$(awk -v name="$1" -v from="$(smoke_sections | head -n 1 | cut -f2)" -v foot_re="$smoke_foot" \
    'NR >= from && $0 ~ foot_re { exit } NR >= from && index($0, "# ") == 1 && index($0, name) { print NR; exit }' \
    "$smoke_file")
  [ -n "$lineno" ] || return 1
  smoke_sections | awk -F'\t' -v n="$lineno" '$2 <= n && n <= $3 { print $1; exit }'
}

# smoke_closure ID...: the ids and every section they need, space separated.
smoke_closure() {
  local todo="$*" seen="" id
  while [ -n "$todo" ]; do
    id=${todo%% *}
    todo=${todo#"$id"}
    todo=${todo# }
    case " $seen " in *" $id "*) continue ;; esac
    seen="${seen:+$seen }$id"
    todo="$todo${todo:+ }$(smoke_needs "$id")"
    todo=${todo% }
  done
  echo "$seen"
}

# smoke_code IDS: the code of the sections in IDS in file order, a cd into the shared project before one
# whose predecessor is skipped, then the shared summary.
smoke_code() {
  local id first lastl ran=yes
  while IFS="$(printf '\t')" read -r id first lastl _; do
    case " $1 " in
      *" $id "*)
        [ "$ran" = yes ] || echo 'cd "$work/project" || exit 1'
        sed -n "${first},${lastl}p" "$smoke_file"
        ran=yes
        ;;
      *) ran=no ;;
    esac
  done < <(smoke_sections)
  sed -n "/$smoke_foot/,\$p" "$smoke_file"
}

# smoke_check_order: exit 2 naming the first section header numbered below the previous one.
smoke_check_order() {
  local disorder
  disorder=$(smoke_order_error)
  [ -z "$disorder" ] && return 0
  echo "smoke: a section header is numbered below the previous section's (renumber it): $disorder" >&2
  exit 2
}

smoke_select=""
smoke_list=""
while [ $# -gt 0 ]; do
  case $1 in
    -h | --help)
      smoke_usage
      exit 0
      ;;
    --list) smoke_list=yes ;;
    --section)
      if [ $# -lt 2 ]; then
        echo "smoke: --section needs a section id or name" >&2
        smoke_usage >&2
        exit 2
      fi
      smoke_check_order
      smoke_id=$(smoke_find "$2") || {
        echo "smoke: no section matches '$2' (tests/smoke.sh --list)" >&2
        exit 2
      }
      smoke_select="${smoke_select:+$smoke_select }$smoke_id"
      shift
      ;;
    *)
      echo "smoke: unknown argument $1" >&2
      smoke_usage >&2
      exit 2
      ;;
  esac
  shift
done
smoke_check_order
if [ -n "$smoke_list" ]; then
  while IFS="$(printf '\t')" read -r smoke_id _ _ smoke_title; do
    printf '%s\tneeds: %s\t%s\n' "$smoke_id" "$(smoke_needs "$smoke_id")" "$smoke_title"
  done < <(smoke_sections)
  exit 0
fi
[ -z "$smoke_select" ] || smoke_select=$(smoke_closure "$smoke_select")

# shellcheck source=../scripts/lib/workdirs.sh
. "$plugin/scripts/lib/workdirs.sh"
dl_tmpdir_absolute
# Without a work dir every path below would be under /: stop before any setup.
work=$(dl_make_work_dir dev-loop-smoke) || { echo "cannot make a work dir" >&2; exit 1; }
# Named at once, so the gate records a run that never reaches its summary (a crash, a signal, a stall).
echo "started smoke (work dir $work)"
# tests/run-parts.sh reads this line to make sure that every section ran.
echo "sections: ${smoke_select:-$(smoke_sections | cut -f1 | paste -sd' ' -)}"
export DEV_LOOP_HOME="$work/home" DEV_LOOP_LOCK_DIR="$work/locks" DEV_LOOP_GH_SETTLE_SECONDS=0 DEV_LOOP_STOP_GRACE_SECONDS=2
export FAKE_GH_DIR="$work/gh" GIT_CONFIG_GLOBAL="$work/gitconfig" SMOKE_WORK="$work"
# doctor reads Claude Code's settings: fake ones under $work, never the real ~/.claude or managed settings.
export DEV_LOOP_CLAUDE_DIR="$work/claude" DEV_LOOP_MANAGED_SETTINGS="$work/managed-settings.json"
git config --global user.name tester
git config --global user.email tester@example.invalid
git config --global init.defaultBranch main
mkdir -p "$work/bin" && ln -s "$plugin/tests/fake-gh" "$work/bin/gh"
export PATH="$work/bin:$PATH"

passed=0
failed=0
pass() { echo "PASS $*"; passed=$((passed + 1)); }
fail() { echo "FAIL $*"; failed=$((failed + 1)); }
expect() { # expect DESCRIPTION EXPECTED ACTUAL
  if [ "$2" = "$3" ]; then pass "$1"; else fail "$1 (expected '$2', got '$3')"; fi
}
# result_lines: the "<stage> <result>" pairs of the gate output in $out, on one line.
result_lines() { echo "$out" | grep -E '^[A-Za-z0-9_.-]+ (rc=[0-9]+|stopped|skipped)' | cut -d' ' -f1-2 | paste -sd'|'; }
alive() { # alive PID...: the PIDs still running, space separated
  local pid living=""
  for pid in "$@"; do kill -0 "$pid" 2>/dev/null && living+="$pid "; done
  printf '%s' "${living% }"
}
common_fn() { # common_fn FUNCTION ARGS...: run a helper of scripts/lib/common.sh (config loaded)
  bash -c '. "$1/scripts/lib/common.sh"; dl_load_config; f=$2; shift 2; "$f" "$@"' _ "$plugin" "$@"
}

# The project: one source file, a check that fails when the source contains BROKEN.
git init -q --bare "$work/origin.git"
git clone -q "$work/origin.git" "$work/project" 2>/dev/null
cd "$work/project" || exit 1
cat >check.sh <<'EOF'
#!/usr/bin/env bash
echo "port=${SMOKE_PORT:-unset} slot=${DEV_LOOP_SLOT:-unset}"
! grep -q BROKEN src.txt && echo "3 passed"
EOF
chmod +x check.sh
echo "line one" >src.txt
git add . && git commit -q -m "chore: start" && git push -q origin main

# A section run (--section): only the chosen sections and those they need, then the summary.
if [ -n "$smoke_select" ]; then
  eval "$(smoke_code "$smoke_select")"
  exit
fi

# 1. Hooks without config are no-ops.
edit_input='{"tool_input":{"file_path":"'"$work/project/src.txt"'"}}'
printf '%s' "$edit_input" | "$plugin/hooks/format-on-edit.sh"
expect "format hook without config exits 0" 0 $?
[ ! -e fmt.log ] && pass "format hook without config runs nothing" || fail "format hook ran without config"
echo dirty >dirty.txt
echo '{}' | CLAUDE_PROJECT_DIR="$work/project" "$plugin/hooks/stop-gate.sh" 2>/dev/null
expect "stop gate without config exits 0 on a dirty tree" 0 $?
rm dirty.txt

# 2. Hooks with config run the configured commands.
cat >.dev-loop.json <<'EOF'
{
  "base_branch": "main",
  "fast_check": "test ! -e fast-fail",
  "format": "echo formatted {file} >> fmt.log",
  "format_extensions": [".txt"],
  "checks": [
    {"name": "unit", "command": "./check.sh", "summary": "passed|failed"},
    {"name": "lint", "command": "test -x check.sh", "heavy": false}
  ],
  "heavy": {"slots": 2, "port_env": "SMOKE_PORT", "port_base": 9100, "port_step": 10, "poll_seconds": 1}
}
EOF
printf 'fmt.log\nfast-fail\n' >.gitignore
git add . && git commit -q -m "chore: dev-loop config" && git push -q origin main
printf '%s' "$edit_input" | "$plugin/hooks/format-on-edit.sh"
grep -q "formatted $work/project/src.txt" fmt.log 2>/dev/null && pass "format hook runs the format command" ||
  fail "format hook did not run the format command"
printf '%s' '{"tool_input":{"file_path":"'"$work/project/check.sh"'"}}' | "$plugin/hooks/format-on-edit.sh"
expect "format hook skips other extensions" 1 "$(wc -l <fmt.log | tr -d ' ')"

stop() { echo '{}' | CLAUDE_PROJECT_DIR="$work/project" "$plugin/hooks/stop-gate.sh" 2>/dev/null; echo $?; }
expect "stop gate passes on a clean tree with a green fast check" 0 "$(stop)"
touch fast-fail
expect "stop gate blocks on a red fast check" 2 "$(stop)"
for _ in 2 3 4 5; do stop >/dev/null; done
expect "stop gate lets Claude stop after 5 blocks" 0 "$(stop)"
rm fast-fail
echo dirty >dirty.txt
expect "stop gate blocks on uncommitted work" 2 "$(stop)"
rm dirty.txt
expect "stop gate passes again once clean" 0 "$(stop)"

# The stop gate blocks only on untracked files of this session (#74): older ones are a note, once.
stop_session() { # stop_session ID [TRANSCRIPT]: the hook's exit code, its stdout in $work/stop.out
  printf '{"session_id":"%s","transcript_path":"%s"}' "$1" "${2:-}" |
    CLAUDE_PROJECT_DIR="$work/project" "$plugin/hooks/stop-gate.sh" >"$work/stop.out" 2>/dev/null
  echo $?
}
transcript="$work/transcript.jsonl"
printf '{"type":"summary"}\n{"type":"user","timestamp":"2021-06-01T12:00:00.000Z"}\n' >"$transcript"
touch -t 202001010000 "older notes.txt"
old_nl=$(printf 'older\nline.txt')
touch -t 202001010000 "$old_nl"
expect "stop gate does not block on untracked files older than the session" 0 "$(stop_session s1 "$transcript")"
grep -q 'systemMessage' "$work/stop.out" && grep -q 'older notes.txt' "$work/stop.out" &&
  pass "stop gate notes the older untracked files" || fail "no note of the older untracked files: $(cat "$work/stop.out")"
expect "stop gate's note is valid JSON with the newline name" "true" \
  "$(jq -r '.systemMessage | contains("older\nline.txt")' "$work/stop.out" 2>/dev/null)"
stop_session s1 "$transcript" >/dev/null
expect "stop gate notes the older untracked files only once per session" "" "$(cat "$work/stop.out")"
echo new >"new file.txt"
expect "stop gate blocks on an untracked file created during the session" 2 "$(stop_session s1 "$transcript")"
rm "new file.txt"
new_nl=$(printf 'new\nline.txt')
echo new >"$new_nl"
expect "stop gate blocks on a new untracked file with a newline in its name" 2 "$(stop_session s1 "$transcript")"
rm "$new_nl"
echo "line three" >>src.txt
expect "stop gate blocks on tracked modifications with older untracked files" 2 "$(stop_session s1 "$transcript")"
git checkout -q src.txt
expect "stop gate passes with only older untracked files" 0 "$(stop_session s1 "$transcript")"
expect "stop gate without a session id blocks on any untracked file" 2 "$(stop_session "")"
# The session starts at the transcript's first timestamp, not at the hook's first run.
touch -t 202201010000 during.txt
expect "stop gate's first run blocks on an untracked file made after the transcript's start" 2 \
  "$(stop_session s3 "$transcript")"
rm during.txt
# Without a transcript the hook's first run in the session marks its start.
expect "stop gate's first run without a transcript does not block on older untracked files" 0 "$(stop_session s2)"
echo new >after.txt
touch -t 209901010000 after.txt
expect "stop gate blocks on an untracked file created after its first run" 2 "$(stop_session s2)"
rm after.txt
# A transcript without a timestamp falls back to the hook's first run.
printf '{"type":"summary"}\n' >"$work/no-stamp.jsonl"
expect "stop gate's first run with a timestamp-less transcript does not block on older files" 0 \
  "$(stop_session s4 "$work/no-stamp.jsonl")"
echo new >after.txt
touch -t 209901010000 after.txt
expect "stop gate with a timestamp-less transcript blocks on a file made after its first run" 2 \
  "$(stop_session s4 "$work/no-stamp.jsonl")"
rm after.txt
# A file whose mtime is exactly the session's start second counts as the session's.
TZ=UTC touch -t 202106011200.00 exact.txt
expect "stop gate blocks on an untracked file at exactly the session's start" 2 "$(stop_session s1 "$transcript")"
rm exact.txt
# Leading-dash names are file names, not find options.
touch -t 202001010000 -- -dash.txt
expect "stop gate does not block on an older untracked leading-dash name" 0 "$(stop_session s1 "$transcript")"
rm -- -dash.txt
echo new >-new-dash.txt
expect "stop gate blocks on a new untracked leading-dash name" 2 "$(stop_session s1 "$transcript")"
rm -- -new-dash.txt
# A transcript whose first timestamp is in the future starts the session now, not then (#76).
printf '{"type":"user","timestamp":"2099-01-01T00:00:00.000Z"}\n' >"$work/future.jsonl"
expect "stop gate's first run with a future transcript start does not block on older files" 0 \
  "$(stop_session s5 "$work/future.jsonl")"
echo new >after.txt
expect "stop gate clamps a future transcript start to now: a new untracked file blocks" 2 \
  "$(stop_session s5 "$work/future.jsonl")"
rm after.txt
echo new >"new file.txt"
echo "line three" >>src.txt
awk '{ sub(/"fast_check"/, "\"stop_gate\": {\"require_clean_tree\": false}, \"fast_check\""); print }' \
  .dev-loop.json >"$work/cfg.json"
expect "stop gate with require_clean_tree false ignores new and tracked changes" 0 \
  "$(DEV_LOOP_CONFIG="$work/cfg.json" stop_session s1 "$transcript")"
git checkout -q src.txt
rm "new file.txt" "older notes.txt" "$old_nl"

# 3. heavy.sh: a distinct port per slot, and a third command waits while two hold both slots.
expect "heavy.sh exports the slot port" "9110" "$("$plugin/scripts/heavy.sh" bash -c 'echo $SMOKE_PORT' 2>/dev/null)"
start=$(date +%s)
for n in 1 2 3; do
  "$plugin/scripts/heavy.sh" bash -c "echo start $n \$(date +%s) slot \$DEV_LOOP_SLOT; sleep 3; echo end $n \$(date +%s)" \
    >"$work/heavy-$n.out" 2>"$work/heavy-$n.err" &
  sleep 0.3
done
wait
cat "$work"/heavy-*.out
grep -q "all 2 slots busy" "$work/heavy-3.err" && pass "third heavy command reports that it waits" ||
  fail "third heavy command did not wait"
third_start=$(awk '/^start 3/ {print $3}' "$work/heavy-3.out")
first_end=$(awk '/^end 1/ {print $3}' "$work/heavy-1.out")
[ -n "$third_start" ] && [ "$third_start" -ge "$first_end" ] && pass "third heavy command starts only after a slot frees" ||
  fail "third heavy command started at $third_start before the first ended at $first_end"
echo "heavy: 3 commands of 3 s on 2 slots took $(($(date +%s) - start)) s"
# A killed heavy command whose server escaped into its own session must not keep the slot. On SIGTERM heavy.sh
# unlocks the slot itself; on SIGKILL only the kernel can, once no process has the lock descriptor open.
for signal in TERM KILL; do
  rm -f "$work/stray.pid"
  setsid "$plugin/scripts/heavy.sh" bash -c \
    'setsid sleep 30 </dev/null >/dev/null 2>&1 & echo $! >"$SMOKE_WORK/stray.pid"; exec sleep 30' >/dev/null 2>&1 &
  heavy_group=$!
  for _ in 1 2 3 4 5 6 7 8 9 10; do [ -s "$work/stray.pid" ] && break; sleep 0.3; done
  kill "-$signal" -- "-$heavy_group" 2>/dev/null
  wait "$heavy_group" 2>/dev/null
  [ -s "$work/stray.pid" ] || fail "the heavy command for SIG$signal started no escaped server"
  expect "after SIG$signal a heavy command's escaped server does not hold its slot" "9110" \
    "$("$plugin/scripts/heavy.sh" bash -c 'echo $SMOKE_PORT' 2>/dev/null)"
  kill "$(cat "$work/stray.pid")" 2>/dev/null
done
# A slot lock that cannot be made is an error: no endless wait, no run without a slot (descriptor 9 of the
# caller must not be locked in its place).
if command -v flock >/dev/null 2>&1; then
  mkdir -p "$work/bad-locks/slot1.lock"
  out=$(DEV_LOOP_LOCK_DIR="$work/bad-locks" "$plugin/scripts/heavy.sh" echo RAN 9>"$work/caller-fd" 2>/dev/null)
  expect "heavy.sh fails without running its command when it cannot make the slot lock" "2|" "$?|$out"
fi
# The same without flock (#144), on every machine: a PATH that has each command but flock.
mkdir "$work/noflock" "$work/noflock-locks" "$work/noflock-bad"
IFS=: read -r -a path_dirs <<<"$PATH"
for dir in "${path_dirs[@]}"; do
  [ -d "$dir" ] && find "$dir" -mindepth 1 -maxdepth 1 ! -name flock -exec ln -s {} "$work/noflock/" \; 2>/dev/null
done
# noflock_heavy LOCK_DIR [PID_FILE [PATH_PREFIX]]: "<status>|<output>" of heavy.sh without flock; a run that hangs is killed
# after 20 s (status 137), so that an endless wait fails here. The number of its process goes to PID_FILE first.
noflock_heavy() {
  local pid tries=0
  PATH="${3:-}$work/noflock" DEV_LOOP_LOCK_DIR="$1" bash -c '[ -z "$1" ] || echo $$ >"$1"; exec "$2" echo RAN' _ \
    "${2:-}" "$plugin/scripts/heavy.sh" >"$work/noflock.out" 2>"$work/noflock.err" &
  pid=$!
  while kill -0 "$pid" 2>/dev/null && [ "$tries" -lt 100 ]; do
    sleep 0.2
    tries=$((tries + 1))
  done
  kill -KILL "$pid" 2>/dev/null
  wait "$pid" 2>/dev/null
  echo "$?|$(cat "$work/noflock.out")"
}
expect "the test PATH hides flock" "" "$(PATH="$work/noflock" command -v flock)"
expect "heavy.sh without flock runs its command in a slot" "0|RAN" "$(noflock_heavy "$work/noflock-locks")"
chmod 500 "$work/noflock-bad"
if [ -w "$work/noflock-bad" ]; then
  echo "SKIP heavy.sh without flock and a lock directory that is not writable (it is writable here, as root)"
else
  expect "heavy.sh without flock fails without running its command when it cannot make the slot lock" "2|" \
    "$(noflock_heavy "$work/noflock-bad")"
  grep -qF "cannot write to $work/noflock-bad" "$work/noflock.err" && pass "heavy.sh without flock names the lock directory" ||
    fail "heavy.sh without flock does not name the lock directory: $(cat "$work/noflock.err")"
fi
# The slot lock without flock (#163). Its owner is the process whose number is in slot<n>.d/pid.
sleep 0 &
dead_pid=$!
wait "$dead_pid"
# Some mkdir programs give exit status 0 to two processes for one new directory; this one always does.
mkdir "$work/fake-mkdir"
printf '#!/bin/sh\nexec "%s" -p "$@"\n' "$(command -v mkdir)" >"$work/fake-mkdir/mkdir"
chmod +x "$work/fake-mkdir/mkdir"
# The jobs start with a dead lock, so they also compete to remove it.
mkdir -p "$work/noflock-race/slot1.d"
echo "$dead_pid" >"$work/noflock-race/slot1.d/pid"
race_pids=""
for n in 1 2 3 4 5 6; do
  PATH="$work/fake-mkdir:$work/noflock" DEV_LOOP_LOCK_DIR="$work/noflock-race" DEV_LOOP_HEAVY_SLOTS=1 \
    "$plugin/scripts/heavy.sh" bash -c 'cd "$SMOKE_WORK" && { (set -C; : >race.busy) 2>/dev/null || echo double; }
      sleep 0.3; rm -f race.busy; echo ran' >>"$work/race.out" 2>/dev/null &
  race_pids="$race_pids $!"
done
tries=0
until [ "$(grep -c ran "$work/race.out")" -ge 6 ] || [ "$tries" -ge 150 ]; do
  sleep 0.2
  tries=$((tries + 1))
done
# Each job has ended here, or has a second to end; one that still waits is stopped.
sleep 1
# shellcheck disable=SC2086  # a list of process numbers
{ kill -KILL $race_pids; wait $race_pids; } 2>/dev/null
expect "heavy.sh without flock never gives one slot to two jobs, also when mkdir succeeds for both" "6 ran, 0 double" \
  "$(grep -c ran "$work/race.out") ran, $(grep -c double "$work/race.out") double"
# What a crash can leave does not keep the slot.
for state in "a dead owner" "a dead owner and a dead remover" "an owner that wrote no number" "no owner file" \
  "a dead remover and no owner file" \
  "an owner with the number of the new process"; do
  slot_dir="$work/noflock-crash/slot1.d"
  rm -rf "$work/noflock-crash"
  mkdir -p "$slot_dir"
  own_pid=""
  case "$state" in
    "a dead owner") echo "$dead_pid" >"$slot_dir/pid" ;;
    *"no owner file") [ "$state" = "no owner file" ] || echo "$dead_pid" >"$slot_dir/pid.stale" ;;
    *remover) echo "$dead_pid" | tee "$slot_dir/pid" >"$slot_dir/pid.stale" ;;
    *"no number") touch -t 202001010000 "$slot_dir/pid" ;;
    *"new process") own_pid="$slot_dir/pid" ;;
  esac
  expect "heavy.sh without flock frees a slot after a crash that left $state" "0|RAN|" \
    "$(DEV_LOOP_HEAVY_SLOTS=1 noflock_heavy "$work/noflock-crash" "$own_pid")|$(find "$work/noflock-crash" -mindepth 1)"
done
# release_lock removes only its own lock: here, the job writes the number of another process into the owner file.
PATH="$work/noflock" DEV_LOOP_LOCK_DIR="$work/noflock-foreign" "$plugin/scripts/heavy.sh" \
  bash -c 'echo "$1" >"$2/slot1.d/pid"' _ "$$" "$work/noflock-foreign" >/dev/null 2>&1
expect "heavy.sh without flock does not release the lock of another process" "$$" \
  "$(cat "$work/noflock-foreign/slot1.d/pid" 2>/dev/null)"
# A lock file that cannot be written (here: a file size limit of 0) is an error, and leaves no file.
mkdir -p "$work/noflock-full" "$work/noflock-full-dead/slot1.d"
echo "$dead_pid" >"$work/noflock-full-dead/slot1.d/pid"
for dir in noflock-full noflock-full-dead; do
  before=$(find "$work/$dir" -type f)
  expect "heavy.sh without flock fails without running its command when it cannot write a lock file ($dir)" "2||$before" \
    "$(trap '' XFSZ; ulimit -f 0; DEV_LOOP_HEAVY_SLOTS=1 noflock_heavy "$work/$dir")|$(find "$work/$dir" -type f)"
done
# The same when no directory can be made for the slot, but the lock directory looks writable (a disk without free
# blocks can still take an empty file).
mkdir "$work/full-mkdir" "$work/noflock-nodir"
cat >"$work/full-mkdir/mkdir" <<MKDIR
#!/bin/sh
case "\$*" in *"$work/noflock-nodir/"*) exit 1 ;; esac
exec "$(command -v mkdir)" "\$@"
MKDIR
chmod +x "$work/full-mkdir/mkdir"
expect "heavy.sh without flock fails without running its command when it cannot make the slot directory" "2|" \
  "$(noflock_heavy "$work/noflock-nodir" "" "$work/full-mkdir:")"
# Two jobs that must wait for a live process, with a dead owner in the owner file:
# - noflock-new: the live process takes the lock after heavy.sh found the dead owner. This cat makes that happen:
#   after its second read of the owner file, it writes the number of the live process there.
# - noflock-remover: the live process has the lock to remove the dead owner.
sleep 60 &
live_pid=$!
mkdir -p "$work/fake-cat" "$work/noflock-new/slot1.d" "$work/noflock-remover/slot1.d"
echo "$dead_pid" | tee "$work/noflock-new/slot1.d/pid" >"$work/noflock-remover/slot1.d/pid"
echo "$live_pid" >"$work/noflock-remover/slot1.d/pid.stale"
cat >"$work/fake-cat/cat" <<CAT
#!/bin/sh
"$(command -v cat)" "\$@" || exit
case "\$*" in *noflock-new/slot1.d/pid) echo read >>"$work/cat.reads" ;; *) exit 0 ;; esac
[ "\$(grep -c read "$work/cat.reads")" != 2 ] || echo $live_pid >"$work/noflock-new/slot1.d/pid"
CAT
chmod +x "$work/fake-cat/cat"
waiters=""
for dir in noflock-new noflock-remover; do
  PATH="$work/fake-cat:$work/noflock" DEV_LOOP_LOCK_DIR="$work/$dir" DEV_LOOP_HEAVY_SLOTS=1 \
    "$plugin/scripts/heavy.sh" echo RAN >"$work/$dir.out" 2>"$work/$dir.err" &
  waiters="$waiters $!"
done
# Each prints its first line when it has the slot, or after its first try.
tries=0
until [ -s "$work/noflock-new.err" ] && [ -s "$work/noflock-remover.err" ] || [ "$tries" -ge 50 ]; do
  sleep 0.2
  tries=$((tries + 1))
done
expect "heavy.sh without flock does not remove the new lock of another process" "$live_pid||all 1 slots busy" \
  "$(cat "$work/noflock-new/slot1.d/pid" 2>/dev/null)|$(cat "$work/noflock-new.out")|$(grep -o 'all 1 slots busy' "$work/noflock-new.err")"
expect "heavy.sh without flock leaves a dead lock to the process that removes it" "$dead_pid||all 1 slots busy" \
  "$(cat "$work/noflock-remover/slot1.d/pid" 2>/dev/null)|$(cat "$work/noflock-remover.out")|$(grep -o 'all 1 slots busy' "$work/noflock-remover.err")"
kill -KILL "$live_pid"
wait "$live_pid" 2>/dev/null
tries=0
until [ -s "$work/noflock-new.out" ] && [ -s "$work/noflock-remover.out" ] || [ "$tries" -ge 50 ]; do
  sleep 0.2
  tries=$((tries + 1))
done
expect "jobs that wait without flock get the slot after the live process is killed" "RAN RAN" \
  "$(cat "$work/noflock-new.out") $(cat "$work/noflock-remover.out")"
# shellcheck disable=SC2086  # a list of process numbers
{ kill -KILL $waiters; wait $waiters; } 2>/dev/null

# 4. gate-train.sh stacks two branches (the second built on the first) and runs the checks once.
git checkout -q -b feat/1-first
echo "line two" >>src.txt && git commit -q -am "feat: second line (Refs #1)" && git push -q -u origin feat/1-first
git checkout -q -b feat/2-second
echo "other" >other.txt && git add other.txt && git commit -q -m "feat: other file (Refs #2)" && git push -q -u origin feat/2-second
git checkout -q main
echo "README" >README && git add README && git commit -q -m "docs: readme" && git push -q origin main
notes=$("$plugin/scripts/paths.sh" notes-dir)
mkdir -p "$notes"
printf '# feat: second line (#1)\n\n## Summary\n- adds a line\n\nCloses #1\n' >"$("$plugin/scripts/paths.sh" notes feat/1-first)"
printf 'feat: other file (#2)\n\nCloses #2\n' >"$("$plugin/scripts/paths.sh" notes feat/2-second)"

out=$("$plugin/scripts/gate-train.sh" feat/1-first feat/2-second 2>&1)
rc=$?
echo "$out"
expect "gate-train is green for two good branches" 0 "$rc"
gate=$("$plugin/scripts/paths.sh" gate)
expect "train-feat/2-second carries only the two branch commits on main" 2 \
  "$(git -C "$gate" rev-list --count origin/main..train-feat/2-second)"
echo "$out" | grep -q "^3 passed" && pass "gate prints the check summary" || fail "no check summary"
gate_events="$("$plugin/scripts/paths.sh" events)"
expect "the gate's heavy jobs carry the gate's pid (gate_pid) in their slot events" \
  "$(jq -r 'select(.event == "train-started") | .pid' "$gate_events" | tail -n 1)" \
  "$(jq -r 'select(.who == "heavy" and .event == "slot-acquired") | .gate_pid' "$gate_events" | tail -n 1)"

# 5. merge-train.sh merges in order with the fake gh and strips a leading '#' from the title.
out=$("$plugin/scripts/merge-train.sh" feat/1-first feat/2-second 2>&1)
rc=$?
echo "$out"
expect "merge-train merges the green train" 0 "$rc"
git fetch -q origin
expect "origin main has both squash commits" "feat: other file (#2)|feat: second line (#1)" \
  "$(git log --format=%s -2 origin/main | paste -sd'|')"
expect "PR title has no leading '#'" "feat: second line (#1)" "$(cat "$FAKE_GH_DIR/feat_1-first.title")"
grep -q "Closes #1" "$FAKE_GH_DIR/feat_1-first.body" && pass "PR body is the rest of the notes file" || fail "PR body"
git ls-remote --exit-code origin feat/1-first >/dev/null 2>&1 && fail "merged branch not deleted" ||
  pass "merged branches are deleted on origin"
expect "merged branches are deleted locally" "" "$(git branch --list feat/1-first feat/2-second)"
expect "the train refs go once the whole train merged" "" "$(git branch --list 'train-feat/*')"
expect "the notes files move to notes/merged" "pr-feat_1-first.md pr-feat_2-second.md" \
  "$(for f in "$notes"/merged/pr-*.md; do basename "$f"; done | paste -sd' ')"
expect "the ledger records both merges with their PR numbers" "feat/1-first 1|feat/2-second 2" \
  "$(jq -r '"\(.branch) \(.pr)"' "$DEV_LOOP_HOME/project/merged.jsonl" | paste -sd'|')"

# 6. A red train is reported red and cannot be merged.
git checkout -q -B feat/3-broken origin/main
echo BROKEN >>src.txt && git commit -q -am "feat: break it (Refs #3)" && git push -q -u origin feat/3-broken
printf 'feat: break it (#3)\n\nCloses #3\n' >"$("$plugin/scripts/paths.sh" notes feat/3-broken)"
"$plugin/scripts/gate-train.sh" feat/3-broken >/dev/null 2>&1
expect "gate-train is red for a failing check" 1 $?
"$plugin/scripts/merge-train.sh" feat/3-broken >/dev/null 2>&1
expect "merge-train refuses a red train" 8 $?

# 7. The tree check: base moved after the gate -> the replayed tree differs -> refuse (re-gate).
git checkout -q -B feat/4-ok origin/main
echo ok >ok.txt && git add ok.txt && git commit -q -m "feat: ok (Refs #4)" && git push -q -u origin feat/4-ok
printf 'feat: ok (#4)\n\nCloses #4\n' >"$("$plugin/scripts/paths.sh" notes feat/4-ok)"
"$plugin/scripts/gate-train.sh" feat/4-ok >/dev/null 2>&1
expect "gate-train is green for feat/4-ok" 0 $?
git checkout -q -B side origin/main
echo moved >moved.txt && git add moved.txt && git commit -q -m "chore: main moved" && git push -q origin side:main
"$plugin/scripts/merge-train.sh" feat/4-ok >/dev/null 2>&1
expect "merge-train refuses when the tree differs from the gated one" 4 $?

# 8. The branch changed after the gate -> refuse.
"$plugin/scripts/gate-train.sh" feat/4-ok >/dev/null 2>&1
git checkout -q feat/4-ok && echo more >>ok.txt && git commit -q -am "feat: more (Refs #4)" && git push -q origin feat/4-ok
"$plugin/scripts/merge-train.sh" feat/4-ok >/dev/null 2>&1
expect "merge-train refuses a branch that changed since the gate" 6 $?

# 9. A rebase conflict names the branch.
git checkout -q -B feat/5-conflict origin/main~1
echo conflict >moved.txt && git add moved.txt && git commit -q -m "feat: conflict (Refs #5)" && git push -q -u origin feat/5-conflict
out=$("$plugin/scripts/gate-train.sh" feat/5-conflict 2>&1)
expect "gate-train stops on a conflict and names the branch" "3 TRAIN rebase conflict at feat/5-conflict" "$? $(echo "$out" | tail -1)"

# 10. Gate options (affected, parallel, fail_fast), each with its own config through DEV_LOOP_CONFIG.
git fetch -q origin
git checkout -q -B feat/6-fast origin/main
echo fast >fast.txt && echo "line three" >>src.txt && git add fast.txt src.txt &&
  git commit -q -m "feat: fast (Refs #6)" && git push -q -u origin feat/6-fast
# gate_with JSON_MEMBERS: gate feat/6-fast with these config members; sets out, rc and elapsed (seconds).
gate_with() {
  printf '{"base_branch": "main", %s, "heavy": {"slots": 2, "port_env": "SMOKE_PORT", "port_base": 9100, "port_step": 10, "poll_seconds": 1}}\n' \
    "$1" >"$work/gate.json"
  rm -f "$work"/order.log "$work"/changed.txt "$work"/marker "$work"/slow.pids
  local start
  start=$(date +%s)
  out=$(DEV_LOOP_CONFIG="$work/gate.json" "$plugin/scripts/gate-train.sh" feat/6-fast 2>&1)
  rc=$?
  elapsed=$(($(date +%s) - start))
  echo "$out"
  echo "(gate took $elapsed s)"
}

# Defaults: the checks run one after the other, all of them, even after a failure.
gate_with '"checks": [
  {"name": "a", "command": "sleep 3; echo a-done changed=${DL_CHANGED_FILES:-unset}"},
  {"name": "b", "command": "exit 3", "heavy": false},
  {"name": "c", "command": "sleep 3; echo c-done"}]'
expect "default gate runs every check in order, even after a failure" "a rc=0|b rc=3|c rc=0" "$(result_lines)"
expect "default gate is red with exit 1" "1 TRAIN RED" "$rc $(echo "$out" | tail -1)"
[ "$elapsed" -ge 6 ] && pass "default gate runs the checks sequentially" || fail "default gate took $elapsed s (< 6)"
logs=$("$plugin/scripts/paths.sh" logs)
grep -q "a-done changed=unset" "$logs/train-a.log" && [ ! -e "$logs/train-changed-files.txt" ] &&
  pass "default gate lists no changed files" || fail "default gate computed DL_CHANGED_FILES"

# affected: runs first (through heavy.sh), gets the changed files, and its summary is printed.
gate_with '"parallel": true,
  "affected": {"command": "echo affected >>\"$SMOKE_WORK/order.log\"; cp \"$DL_CHANGED_FILES\" \"$SMOKE_WORK/changed.txt\"; echo \"2 affected passed\"", "summary": "affected passed"},
  "checks": [{"name": "unit", "command": "sleep 1; echo unit >>\"$SMOKE_WORK/order.log\"", "heavy": false},
             {"name": "e2e", "command": "sleep 1; echo e2e >>\"$SMOKE_WORK/order.log\""}]'
expect "affected gate is green" "0 TRAIN GREEN" "$rc $(echo "$out" | tail -1)"
expect "affected runs before the checks" "affected" "$(head -1 "$work/order.log" 2>/dev/null)"
expect "affected gets the files the train changes" "fast.txt|src.txt" "$(sort "$work/changed.txt" 2>/dev/null | paste -sd'|')"
expect "affected is reported first, then the checks in config order" "affected rc=0|unit rc=0|e2e rc=0" "$(result_lines)"
echo "$out" | grep -q "^2 affected passed" && pass "affected summary is printed" || fail "no affected summary"
grep -q '^\[heavy.sh\] slot' "$("$plugin/scripts/paths.sh" logs)/train-affected.log" 2>/dev/null &&
  pass "affected runs through heavy.sh by default" || fail "affected did not run through heavy.sh"

# affected as a plain command string.
gate_with '"affected": "cp \"$DL_CHANGED_FILES\" \"$SMOKE_WORK/changed.txt\"", "checks": [{"name": "unit", "command": "true", "heavy": false}]'
expect "a plain-string affected runs first with the changed files" "0 affected rc=0|unit rc=0 fast.txt|src.txt" \
  "$rc $(result_lines) $(sort "$work/changed.txt" 2>/dev/null | paste -sd'|')"

# affected fails without fail_fast: the checks still run, the train is red.
gate_with '"affected": "exit 5", "checks": [{"name": "unit", "command": "touch \"$SMOKE_WORK/marker\"", "heavy": false}]'
expect "failed affected without fail_fast still runs the checks" "1 TRAIN RED yes" \
  "$rc $(echo "$out" | tail -1) $([ -e "$work/marker" ] && echo yes || echo no)"

# affected fails with fail_fast: nothing else runs.
gate_with '"fail_fast": true, "affected": {"command": "exit 5", "heavy": false},
  "checks": [{"name": "unit", "command": "touch \"$SMOKE_WORK/marker\"", "heavy": false}]'
expect "failed affected with fail_fast is red with exit 1" "1 TRAIN RED" "$rc $(echo "$out" | tail -1)"
[ ! -e "$work/marker" ] && pass "failed affected with fail_fast stops the train" || fail "a check ran after affected failed"
expect "failed affected with fail_fast reports the skipped checks" "affected rc=5|unit skipped" "$(result_lines)"

# parallel: the checks overlap, each heavy one in its own slot (own port), every log is written.
gate_with '"parallel": true, "checks": [
  {"name": "a", "command": "sleep 3; echo a-done port=$SMOKE_PORT"},
  {"name": "c", "command": "sleep 3; echo c-done port=$SMOKE_PORT"},
  {"name": "n", "command": "sleep 3; echo n-done", "heavy": false}]'
expect "parallel gate is green" "0 TRAIN GREEN" "$rc $(echo "$out" | tail -1)"
[ "$elapsed" -lt 6 ] && pass "parallel checks overlap ($elapsed s for three 3 s checks)" ||
  fail "parallel gate took $elapsed s (>= 6)"
expect "parallel results are reported in config order" "a rc=0|c rc=0|n rc=0" "$(result_lines)"
logs=$("$plugin/scripts/paths.sh" logs)
expect "parallel checks each write their own log" "a-done|c-done|n-done" \
  "$(cat "$logs/train-a.log" "$logs/train-c.log" "$logs/train-n.log" 2>/dev/null | grep -o '^[acn]-done' | paste -sd'|')"
ports=$(cat "$logs/train-a.log" "$logs/train-c.log" 2>/dev/null | grep -o 'port=[0-9][0-9]*' | sort -u | wc -l | tr -d ' ')
expect "parallel heavy checks run in separate slots" 2 "$ports"
expect "a green parallel train is recorded for merge-train" "feat/6-fast pending" \
  "$(awk '{print $1, $4}' "$DEV_LOOP_HOME/project/train-green.txt" 2>/dev/null)"

# parallel without fail_fast: a failure does not stop the others.
gate_with '"parallel": true, "checks": [
  {"name": "x", "command": "sleep 2; echo x-done", "heavy": false},
  {"name": "y", "command": "exit 4", "heavy": false}]'
expect "parallel gate without fail_fast lets the others finish" "1 x rc=0|y rc=4" "$rc $(result_lines)"

# parallel + fail_fast: a failure stops a long sibling, its children (even one ignoring SIGTERM) and heavy.sh.
gate_with '"parallel": true, "fail_fast": true, "checks": [
  {"name": "slow", "command": "echo $$ $PPID >\"$SMOKE_WORK/slow.pids\"; (trap \"\" TERM; exec sleep 300) & echo $! >>\"$SMOKE_WORK/slow.pids\"; sleep 300 & echo $! >>\"$SMOKE_WORK/slow.pids\"; wait"},
  {"name": "quiet", "command": "trap \"exit 0\" TERM; sleep 300 & wait", "heavy": false},
  {"name": "bad", "command": "sleep 1; exit 3", "heavy": false}]'
expect "fail_fast gate is red with exit 1" "1 TRAIN RED" "$rc $(echo "$out" | tail -1)"
expect "fail_fast reports the failure, the stopped sibling and one that ended with 0" \
  "slow stopped|quiet rc=0|bad rc=3" "$(result_lines)"
[ "$elapsed" -lt 10 ] && pass "fail_fast stops the sibling promptly ($elapsed s)" || fail "fail_fast took $elapsed s"
# shellcheck disable=SC2046  # the pid list splits on purpose
expect "fail_fast leaves no process of the stopped check behind" "" "$(alive $(cat "$work/slow.pids" 2>/dev/null))"
[ -s "$work/slow.pids" ] && pass "the stopped check had started" || fail "the slow check never started"
expect "fail_fast leaves no heavy slot held" "9110" \
  "$(DEV_LOOP_CONFIG="$work/gate.json" "$plugin/scripts/heavy.sh" bash -c 'echo $SMOKE_PORT' 2>/dev/null)"

# fail_fast without parallel: the remaining checks are skipped.
gate_with '"fail_fast": true, "checks": [
  {"name": "bad", "command": "exit 3", "heavy": false},
  {"name": "unit", "command": "touch \"$SMOKE_WORK/marker\"", "heavy": false}]'
expect "sequential fail_fast skips the remaining checks" "1 bad rc=3|unit skipped no" \
  "$rc $(result_lines) $([ -e "$work/marker" ] && echo yes || echo no)"

# The gate itself gets SIGTERM while parallel checks run: it stops them and reports red.
cat >"$work/gate.json" <<'EOF'
{"base_branch": "main", "parallel": true,
 "checks": [{"name": "long", "command": "echo $$ $PPID >\"$SMOKE_WORK/slow.pids\"; sleep 300 & echo $! >>\"$SMOKE_WORK/slow.pids\"; wait"}],
 "heavy": {"slots": 2, "port_env": "SMOKE_PORT", "port_base": 9100, "port_step": 10, "poll_seconds": 1}}
EOF
rm -f "$work/slow.pids"
DEV_LOOP_CONFIG="$work/gate.json" "$plugin/scripts/gate-train.sh" feat/6-fast >"$work/term.out" 2>&1 &
gate_pid=$!
for _ in $(seq 50); do [ "$(wc -w <"$work/slow.pids" 2>/dev/null)" = 3 ] && break; sleep 0.2; done
kill -TERM "$gate_pid"
wait "$gate_pid"
rc=$?
expect "a gate stopped by SIGTERM is red with exit 1" "1 TRAIN RED" "$rc $(tail -1 "$work/term.out")"
grep -q "^long stopped" "$work/term.out" && pass "a gate stopped by SIGTERM reports the stopped check" ||
  fail "no stopped line after SIGTERM"
# shellcheck disable=SC2046  # the pid list splits on purpose
expect "a gate stopped by SIGTERM leaves no check process behind" "" "$(alive $(cat "$work/slow.pids" 2>/dev/null))"
expect "a gate stopped by SIGTERM leaves no heavy slot held" "9110" \
  "$(DEV_LOOP_CONFIG="$work/gate.json" "$plugin/scripts/heavy.sh" bash -c 'echo $SMOKE_PORT' 2>/dev/null)"

# Without setsid on PATH the gate starts its process groups with perl.
mkdir -p "$work/nosetsid"
IFS=: read -r -a path_dirs <<<"$PATH"
for dir in "${path_dirs[@]}"; do
  [ -d "$dir" ] && find "$dir" -mindepth 1 -maxdepth 1 ! -name setsid -exec ln -s -t "$work/nosetsid" {} + 2>/dev/null
done
expect "the test PATH hides setsid" "" "$(PATH="$work/nosetsid" command -v setsid)"
PATH="$work/nosetsid" gate_with '"parallel": true, "fail_fast": true, "checks": [
  {"name": "slow", "command": "echo $$ $PPID >\"$SMOKE_WORK/slow.pids\"; sleep 300 & echo $! >>\"$SMOKE_WORK/slow.pids\"; wait"},
  {"name": "bad", "command": "sleep 1; exit 3", "heavy": false}]'
expect "the perl fallback stops the sibling" "1 slow stopped|bad rc=3" "$rc $(result_lines)"
# shellcheck disable=SC2046  # the pid list splits on purpose
expect "the perl fallback leaves no process behind" "" "$(alive $(cat "$work/slow.pids" 2>/dev/null))"
git checkout -q main

# 11. doctor flags the leftovers of a hand-built loop.
mkdir -p "$work/project/.claude/agents" && echo "---" >"$work/project/.claude/agents/code-reviewer.md"
out=$("$plugin/scripts/doctor.sh" 2>&1)
expect "doctor flags a project agent that shadows the plugin's" yes \
  "$(echo "$out" | grep -q "MISSING .claude/agents/code-reviewer.md shadows" && echo yes || echo no)"
rm -r "$work/project/.claude/agents"
echo '{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"true"}]}]}}' >"$work/project/.claude/settings.json"
expect "doctor notes a project Stop hook" yes \
  "$("$plugin/scripts/doctor.sh" 2>&1 | grep -q "note    project Stop hooks" && echo yes || echo no)"
rm "$work/project/.claude/settings.json"
printf '{"checks": ["true"], "parallel": "yes", "affected": {"summary": "x"}}\n' >"$work/doctor.json"
out=$(DEV_LOOP_CONFIG="$work/doctor.json" "$plugin/scripts/doctor.sh" 2>&1)
expect "doctor flags a parallel that is not true or false" yes \
  "$(echo "$out" | grep -q 'MISSING parallel: "yes" is not true or false' && echo yes || echo no)"
expect "doctor flags an affected stage without a command" yes \
  "$(echo "$out" | grep -q 'MISSING affected: no "command"' && echo yes || echo no)"
printf '{"checks": [{"name": "unit", "command": "true"}, {"name": "unit", "command": "true"}, {"name": "affected", "command": "true"}]}\n' \
  >"$work/doctor.json"
out=$(DEV_LOOP_CONFIG="$work/doctor.json" "$plugin/scripts/doctor.sh" 2>&1)
expect "doctor flags two checks with the same name" yes \
  "$(echo "$out" | grep -q 'MISSING check name "unit" is used twice' && echo yes || echo no)"
expect "doctor flags a check named affected" yes \
  "$(echo "$out" | grep -q 'MISSING check name "affected" is reserved' && echo yes || echo no)"
printf '{"checks": ["true"], "parallel": true, "fail_fast": true, "affected": "make test-affected"}\n' >"$work/doctor.json"
expect "doctor prints the gate options" "gate options  affected on, parallel true, fail_fast true" \
  "$(DEV_LOOP_CONFIG="$work/doctor.json" "$plugin/scripts/doctor.sh" 2>&1 | grep -o 'gate options.*')"
# A missing fast_check is a note: the verdict line and the exit status stay as with one.
printf '{"checks": ["true"], "fast_check": "true"}\n' >"$work/doctor.json"
with_fast=$(DEV_LOOP_CONFIG="$work/doctor.json" "$plugin/scripts/doctor.sh" 2>&1; echo "exit $?")
printf '{"checks": ["true"]}\n' >"$work/doctor.json"
without_fast=$(DEV_LOOP_CONFIG="$work/doctor.json" "$plugin/scripts/doctor.sh" 2>&1; echo "exit $?")
expect "doctor notes a missing fast_check, and only a missing one" "0 1" \
  "$(echo "$with_fast" | grep -c 'no fast_check') $(echo "$without_fast" | grep -c '^note    no fast_check')"
expect "a missing fast_check does not change doctor's verdict or exit status" "$(echo "$with_fast" | tail -n 2)" \
  "$(echo "$without_fast" | tail -n 2)"

# 11b. A setup branch that adds .dev-loop.json merges with the main checkout on the base, which has no
#      config yet: gate-train.sh and merge-train.sh read it from the branch, without DEV_LOOP_CONFIG, and say so.
setup_project() { # setup_project NAME REMOTE: a project on main without .dev-loop.json, its bare origin as REMOTE
  git init -q --bare "$work/$1.git"
  git clone -q -o "$2" "$work/$1.git" "$work/$1" 2>/dev/null
  (cd "$work/$1" && echo one >src.txt && git add . && git commit -q -m "chore: start" && git push -q "$2" main)
}
setup_branch() { # setup_branch NAME REMOTE: chore/80-setup adds the config (remote REMOTE), pushed; back on main
  (cd "$work/$1" && git checkout -q -b chore/80-setup &&
    printf '{"remote": "%s", "checks": [{"name": "unit", "command": "echo 1 passed", "heavy": false}]}\n' "$2" \
      >.dev-loop.json && git add .dev-loop.json && git commit -q -m "chore: set up the dev loop (Refs #80)" &&
    git push -q -u "$2" chore/80-setup && git checkout -q main)
}
setup_project setup-project origin
setup_branch setup-project origin
cd "$work/setup-project" || exit 1
mkdir -p "$DEV_LOOP_HOME/setup-project/notes"
printf 'chore: set up the dev loop (#80)\n\nCloses #80\n' >"$DEV_LOOP_HOME/setup-project/notes/pr-chore_80-setup.md"
out=$(env -u DEV_LOOP_CONFIG "$plugin/scripts/gate-train.sh" chore/80-setup 2>&1)
rc=$?
echo "$out"
expect "gate-train is green for a setup branch while the main checkout has no config" 0 "$rc"
echo "$out" | grep -q "config read from origin/chore/80-setup:.dev-loop.json" &&
  pass "gate-train says it read the config from the setup branch" || fail "gate-train config source: $out"
out=$(env -u DEV_LOOP_CONFIG "$plugin/scripts/merge-train.sh" chore/80-setup 2>&1)
rc=$?
echo "$out"
expect "merge-train merges the setup branch with the main checkout on the base" 0 "$rc"
echo "$out" | grep -q "config read from origin/chore/80-setup:.dev-loop.json" &&
  pass "merge-train says it read the config from the recorded train's first branch" || fail "merge-train config source: $out"
expect "the base now carries the config and the main checkout fast-forwarded" "main yes" \
  "$(git rev-parse --abbrev-ref HEAD) $([ -f .dev-loop.json ] && echo yes || echo no)"
# The config names another remote: it is read from that remote's branch, and the gate uses that remote.
setup_project setup-upstream upstream
setup_branch setup-upstream upstream
cd "$work/setup-upstream" || exit 1
out=$(env -u DEV_LOOP_CONFIG "$plugin/scripts/gate-train.sh" chore/80-setup 2>&1)
rc=$?
echo "$out"
expect "gate-train reads a setup branch whose config names another remote" "0 yes" \
  "$rc $(echo "$out" | grep -q "config read from upstream/chore/80-setup:.dev-loop.json" && echo yes || echo no)"
out=$(env -u DEV_LOOP_CONFIG "$plugin/scripts/gate-train.sh" 2>&1)
expect "without branches, a missing config is still a usage error" 2 "$?"
out=$(env -u DEV_LOOP_CONFIG "$plugin/scripts/gate-train.sh" feat/81-nothing 2>&1)
expect "a branch without a config keeps today's error" "2 yes" \
  "$? $(echo "$out" | grep -q "no config at" && echo yes || echo no)"
cd "$work/project" || exit 1

# 11c. The branch-config fallback (#9): a leftover copy is never read, the branch is fetched before its config
#      is read, a missing branch on the config's remote is named, and a local branch is named as refs/heads/.
cd "$work/setup-project" || exit 1
printf '{"checks": []}\n' >"$DEV_LOOP_HOME/setup-project/branch-config.json"
git checkout -q -b feat/82-next && echo two >>src.txt && git commit -q -am "feat: next (Refs #82)" &&
  git push -q -u origin feat/82-next && git checkout -q main
out=$(env -u DEV_LOOP_CONFIG "$plugin/scripts/gate-train.sh" feat/82-next 2>&1)
rc=$?
expect "a leftover branch-config.json is ignored once the main checkout has its own config" "0 no" \
  "$rc $(echo "$out" | grep -q "config read from\|branch-config.json" && echo yes || echo no)"
setup_project setup-noconfig origin
cd "$work/setup-noconfig" || exit 1
mkdir -p "$DEV_LOOP_HOME/setup-noconfig"
printf '{"checks": [{"name": "unit", "command": "echo 1 passed", "heavy": false}]}\n' \
  >"$DEV_LOOP_HOME/setup-noconfig/branch-config.json"
git checkout -q -b feat/83-plain && echo two >>src.txt && git commit -q -am "feat: plain (Refs #83)" &&
  git push -q -u origin feat/83-plain && git checkout -q main
out=$(env -u DEV_LOOP_CONFIG "$plugin/scripts/gate-train.sh" feat/83-plain 2>&1)
expect "a leftover branch-config.json is ignored when a later run finds no config at all" "2 yes" \
  "$? $(echo "$out" | grep -q "no config at $work/setup-noconfig/.dev-loop.json" && echo yes || echo no)"
# The remote-tracking ref is stale (the branch moved on origin since the last fetch): the fresh config is read.
setup_project setup-stale origin
setup_branch setup-stale origin
git clone -q -b chore/80-setup "$work/setup-stale.git" "$work/setup-stale-2" 2>/dev/null
(cd "$work/setup-stale-2" && sed 's/1 passed/2 passed/' .dev-loop.json >cfg.tmp && mv cfg.tmp .dev-loop.json &&
  git commit -q -am "chore: fix the check (Refs #80)" && git push -q origin chore/80-setup)
cd "$work/setup-stale" || exit 1
out=$(env -u DEV_LOOP_CONFIG "$plugin/scripts/gate-train.sh" chore/80-setup 2>&1)
rc=$?
expect "the branch is fetched before its config is read (a stale remote-tracking ref is not used)" "0 yes" \
  "$rc $(grep -q '2 passed' "$DEV_LOOP_HOME/setup-stale/branch-config.json" && echo yes || echo no)"
# The config names another remote, where the branch is missing: said so, not "no config at".
setup_project setup-noupstream origin
cd "$work/setup-noupstream" || exit 1
git checkout -q -b chore/80-setup &&
  printf '{"remote": "upstream", "checks": [{"name": "unit", "command": "echo 1 passed"}]}\n' >.dev-loop.json &&
  git add .dev-loop.json && git commit -q -m "chore: set up the dev loop (Refs #80)" &&
  git push -q -u origin chore/80-setup && git checkout -q main
out=$(env -u DEV_LOOP_CONFIG "$plugin/scripts/gate-train.sh" chore/80-setup 2>&1)
rc=$?
expect "a config naming another remote without the branch there says so" "2 yes no" \
  "$rc $(echo "$out" | grep -q "names remote upstream, but upstream/chore/80-setup is missing" && echo yes || echo no) $(echo "$out" | grep -q "no config at" && echo yes || echo no)"
# A branch that exists only locally: the source line names it as refs/heads/<branch>.
setup_project setup-local origin
cd "$work/setup-local" || exit 1
git checkout -q -b chore/80-setup &&
  printf '{"checks": [{"name": "unit", "command": "echo 1 passed"}]}\n' >.dev-loop.json &&
  git add .dev-loop.json && git commit -q -m "chore: set up the dev loop (Refs #80)" && git checkout -q main
out=$(env -u DEV_LOOP_CONFIG "$plugin/scripts/gate-train.sh" chore/80-setup 2>&1)
echo "$out" | grep -q "config read from refs/heads/chore/80-setup:.dev-loop.json" &&
  pass "the source line names a local branch as refs/heads/<branch>" || fail "local branch source line: $out"
echo "$out" | grep -q "could not fetch origin/chore/80-setup; reading the config from" &&
  pass "a failed fetch of the branch is a warning, not silent" || fail "fetch warning: $out"
# The fallback exports DEV_LOOP_CONFIG inside the script that loads it, never into the shell that ran it.
seen=$( (unset DEV_LOOP_CONFIG; . "$plugin/scripts/lib/common.sh"; dl_load_train_config chore/80-setup >/dev/null 2>&1
  echo "${DEV_LOOP_CONFIG:-unset}") )
# shellcheck disable=SC2031  # the subshell's export must not reach this shell: that is the check
expect "the fallback exports DEV_LOOP_CONFIG where it runs, not in the caller's shell" \
  "$DEV_LOOP_HOME/setup-local/branch-config.json unset" "$seen ${DEV_LOOP_CONFIG-unset}"
cd "$work/project" || exit 1

# 12. Branch lifecycle: gate and merge clean up after themselves, cleanup.sh classifies the rest.
git checkout -q -f main && git reset -q --hard origin/main && git clean -qfd
expect "the next gate removed the red train's refs" "" "$(git branch --list train-feat/3-broken)"
branch_on() { # branch_on NAME FILE: a branch from origin/main with one commit adding FILE, pushed
  git checkout -q -B "$1" origin/main && echo "$1" >"$2" && git add "$2" && git commit -q -m "feat: $2" &&
    git push -q -u origin "$1" && git checkout -q main
}
note_for() { printf 'feat: %s\n\nbody\n' "$1" >"$("$plugin/scripts/paths.sh" notes "$1")"; }

# A waiting green train keeps its refs through the next gate; a worktree with changes keeps its branch.
branch_on feat/21-waiting w21.txt
"$plugin/scripts/gate-train.sh" feat/21-waiting >/dev/null 2>&1
branch_on feat/22-dirty w22.txt
note_for feat/22-dirty
git worktree add -q "$work/wt22" feat/22-dirty && echo change >>"$work/wt22/w22.txt"
"$plugin/scripts/gate-train.sh" feat/22-dirty >/dev/null 2>&1
[ -n "$(git branch --list train-feat/21-waiting)" ] && pass "the refs of a waiting green train survive the next gate" ||
  fail "the refs of a waiting green train were deleted"
out=$("$plugin/scripts/merge-train.sh" feat/22-dirty 2>&1)
echo "$out" | grep -q "kept local feat/22-dirty: its worktree $work/wt22 has changes" &&
  pass "merge-train keeps a branch whose worktree has changes, and says so" || fail "dirty worktree: $out"
[ -d "$work/wt22" ] && [ -n "$(git branch --list feat/22-dirty)" ] && pass "the dirty worktree and its branch stay" ||
  fail "the dirty worktree or its branch went"
git worktree remove --force "$work/wt22"
# A locked worktree, and one holding an ignored .env file, keep their merged branches.
branch_on feat/48-locked w48.txt && note_for feat/48-locked
branch_on feat/49-env w49.txt && note_for feat/49-env
git worktree add -q "$work/wt48" feat/48-locked && git worktree lock "$work/wt48"
git worktree add -q "$work/wt49" feat/49-env && printf '.env\nnode_modules/\n' >>"$(git rev-parse --git-common-dir)/info/exclude" &&
  echo SECRET=x >"$work/wt49/.env"
branch_on feat/52-output w52.txt && note_for feat/52-output
git worktree add -q "$work/wt52" feat/52-output && printf 'build/\n' >>"$(git rev-parse --git-common-dir)/info/exclude" &&
  mkdir -p "$work/wt52/build" && echo SECRET=x >"$work/wt52/build/local.env" && echo o >"$work/wt52/w52.txt.bak" &&
  rm "$work/wt52/w52.txt.bak"
branch_on feat/51-build w51.txt && note_for feat/51-build
git worktree add -q "$work/wt51" feat/51-build && mkdir -p "$work/wt51/web/node_modules/pkg" && echo x >"$work/wt51/web/node_modules/pkg/i.js"
# Self-ignoring caches (their own .gitignore with *) list their files one by one; they are build output too.
branch_on feat/53-caches w53.txt && note_for feat/53-caches
git worktree add -q "$work/wt53" feat/53-caches && mkdir -p "$work/wt53/.ruff_cache/0.1" "$work/wt53/.pytest_cache/v" \
  "$work/wt53/node_modules/pkg" && echo '*' >"$work/wt53/.ruff_cache/.gitignore" &&
  echo 'Signature: 8a477f597d28d172789f06886806bc55' >"$work/wt53/.ruff_cache/CACHEDIR.TAG" &&
  echo x >"$work/wt53/.ruff_cache/0.1/123" && echo '*' >"$work/wt53/.pytest_cache/.gitignore" &&
  echo x >"$work/wt53/.pytest_cache/v/lastfailed" && echo x >"$work/wt53/node_modules/pkg/i.js"
branch_on feat/54-cache-key w54.txt && note_for feat/54-cache-key
git worktree add -q "$work/wt54" feat/54-cache-key && mkdir -p "$work/wt54/.ruff_cache" &&
  echo '*' >"$work/wt54/.ruff_cache/.gitignore" && echo KEY >"$work/wt54/.ruff_cache/x.pem"
# Results in an output folder with its own .gitignore, and a key deep in a cache, keep their worktrees.
branch_on feat/55-results w55.txt && note_for feat/55-results
git worktree add -q "$work/wt55" feat/55-results && mkdir -p "$work/wt55/out" && echo '*' >"$work/wt55/out/.gitignore" &&
  echo 1,2 >"$work/wt55/out/results.csv"
branch_on feat/56-deep-key w56.txt && note_for feat/56-deep-key
git worktree add -q "$work/wt56" feat/56-deep-key && mkdir -p "$work/wt56/.ruff_cache/0.1" &&
  echo '*' >"$work/wt56/.ruff_cache/.gitignore" && echo KEY >"$work/wt56/.ruff_cache/0.1/x.key"
# Vendored files named like secrets (credentials.js) are output; a .env in a dependency folder is not (#15).
branch_on feat/57-vendored w57.txt && note_for feat/57-vendored
git worktree add -q "$work/wt57" feat/57-vendored && mkdir -p "$work/wt57/node_modules/pkg/lib" &&
  echo x >"$work/wt57/node_modules/pkg/credentials.js" && echo x >"$work/wt57/node_modules/pkg/lib/secrets.js" &&
  echo x >"$work/wt57/node_modules/pkg/id_map.js"
branch_on feat/58-dep-env w58.txt && note_for feat/58-dep-env
git worktree add -q "$work/wt58" feat/58-dep-env && mkdir -p "$work/wt58/node_modules/pkg" &&
  echo x >"$work/wt58/node_modules/pkg/credentials.js" && echo SECRET=x >"$work/wt58/node_modules/.env"
# A .venv with its own .gitignore lists its folders one by one; vendored names in them are output too.
branch_on feat/61-venv w61.txt && note_for feat/61-venv
git worktree add -q "$work/wt61" feat/61-venv && mkdir -p "$work/wt61/.venv/lib/site/pkg" &&
  echo '*' >"$work/wt61/.venv/.gitignore" && echo x >"$work/wt61/.venv/lib/site/pkg/credentials.py"
# In an output folder ignored as a whole, broad names still keep the worktree (a false negative deletes).
branch_on feat/59-build-creds w59.txt && note_for feat/59-build-creds
git worktree add -q "$work/wt59" feat/59-build-creds && mkdir -p "$work/wt59/build" &&
  echo x >"$work/wt59/build/credentials.json" && echo x >"$work/wt59/build/id_rsa"
branch_on feat/60-dist-secrets w60.txt && note_for feat/60-dist-secrets
git worktree add -q "$work/wt60" feat/60-dist-secrets && printf 'dist/\n' >>"$(git rev-parse --git-common-dir)/info/exclude" &&
  mkdir -p "$work/wt60/dist/sub" && echo x >"$work/wt60/dist/sub/secrets.json"
git branch -q train-person-work origin/main
"$plugin/scripts/gate-train.sh" feat/48-locked feat/49-env feat/51-build feat/52-output feat/53-caches \
  feat/54-cache-key feat/55-results feat/56-deep-key feat/57-vendored feat/58-dep-env \
  feat/59-build-creds feat/60-dist-secrets feat/61-venv >/dev/null 2>&1
out=$("$plugin/scripts/merge-train.sh" feat/48-locked feat/49-env feat/51-build feat/52-output feat/53-caches \
  feat/54-cache-key feat/55-results feat/56-deep-key feat/57-vendored feat/58-dep-env \
  feat/59-build-creds feat/60-dist-secrets feat/61-venv 2>&1)
echo "$out" | grep -q "kept local feat/48-locked: its worktree $work/wt48 is locked" &&
  pass "merge-train keeps a branch whose worktree is locked" || fail "locked worktree: $out"
echo "$out" | grep -q "kept local feat/49-env: its worktree $work/wt49 holds ignored files that are not build output (.env)" &&
  [ -f "$work/wt49/.env" ] && pass "merge-train keeps a worktree holding a .env file" || fail ".env worktree: $out"
[ ! -d "$work/wt51" ] && [ -z "$(git branch --list feat/51-build)" ] &&
  pass "merge-train removes a worktree whose ignored files are only build output" || fail "build-only worktree kept: $out"
[ -f "$work/wt52/build/local.env" ] && pass "a file inside an ignored build directory that is not all output keeps its worktree" ||
  fail "wt52 removed: $out"
[ ! -d "$work/wt53" ] && [ -z "$(git branch --list feat/53-caches)" ] &&
  pass "merge-train removes a worktree holding only self-ignoring caches, .pytest_cache and node_modules" ||
  fail "cache-only worktree kept: $out"
echo "$out" | grep -q "kept local feat/54-cache-key: its worktree $work/wt54 holds ignored files that are not build output (.ruff_cache/x.pem)" &&
  [ -f "$work/wt54/.ruff_cache/x.pem" ] && pass "a key inside a self-ignoring cache keeps its worktree" ||
  fail "wt54: $out"
echo "$out" | grep -q "kept local feat/55-results: its worktree $work/wt55 holds ignored files that are not build output (out/results.csv)" &&
  [ -f "$work/wt55/out/results.csv" ] && pass "results listed one by one in a self-ignoring output folder keep their worktree" ||
  fail "wt55: $out"
echo "$out" | grep -q "kept local feat/56-deep-key: its worktree $work/wt56 holds ignored files that are not build output (.ruff_cache/0.1/x.key)" &&
  [ -f "$work/wt56/.ruff_cache/0.1/x.key" ] && pass "a key in a folder nested in a self-ignoring cache keeps its worktree" ||
  fail "wt56: $out"
[ ! -d "$work/wt57" ] && [ -z "$(git branch --list feat/57-vendored)" ] &&
  pass "merge-train removes a worktree whose node_modules only holds vendored files named like secrets" ||
  fail "wt57 kept: $out"
echo "$out" | grep -q "kept local feat/58-dep-env: its worktree $work/wt58 holds ignored files that are not build output (node_modules/.env)" &&
  [ -f "$work/wt58/node_modules/.env" ] && pass "a .env inside node_modules keeps its worktree" || fail "wt58: $out"
[ ! -d "$work/wt61" ] && [ -z "$(git branch --list feat/61-venv)" ] &&
  pass "merge-train removes a worktree whose self-ignoring .venv only holds vendored files named like secrets" ||
  fail "wt61 kept: $out"
echo "$out" | grep -q "kept local feat/59-build-creds: its worktree $work/wt59 holds ignored files that are not build output (build/" &&
  [ -f "$work/wt59/build/credentials.json" ] && [ -f "$work/wt59/build/id_rsa" ] &&
  pass "credentials and keys by a broad name in an ignored build folder keep their worktree" || fail "wt59: $out"
echo "$out" | grep -q "kept local feat/60-dist-secrets: its worktree $work/wt60 holds ignored files that are not build output (dist/sub/secrets.json)" &&
  [ -f "$work/wt60/dist/sub/secrets.json" ] && pass "secrets.json deep in an ignored dist folder keeps its worktree" ||
  fail "wt60: $out"
# The deep scan finds strong and broad names, or only strong ones in strong mode; the lists are readonly.
scan=$(bash -c '. "$1/scripts/lib/common.sh"; d=$2; mkdir -p "$d/a/b" "$d/k" "$d/c"
  : >"$d/a/credentials.py"; : >"$d/a/b/secrets.json"; : >"$d/a/b/id_rsa"; : >"$d/k/x.pem"; : >"$d/c/secrets.json"
  printf "a=[%s] k=[%s] " "$(dl_secret_in "$d/a" strong)" "$(dl_secret_in "$d/k" strong)"
  printf "full-c=[%s] full-k=[%s] " "$(dl_secret_in "$d/c")" "$(dl_secret_in "$d/k")"
  [ -n "$(dl_secret_in "$d/a")" ] && printf "full-a "
  (DL_SECRET_STRONG_PATTERNS=(x)) 2>/dev/null || printf "strong-ro "
  (DL_SECRET_BROAD_PATTERNS=(x)) 2>/dev/null || printf "broad-ro "
  . "$1/scripts/lib/common.sh" && printf "resourced"' _ "$plugin" "$work/scan15")
expect "the deep scan finds broad and strong names, strong mode only strong ones; the lists are readonly" \
  "a=[] k=[$work/scan15/k/x.pem] full-c=[$work/scan15/c/secrets.json] full-k=[$work/scan15/k/x.pem] full-a strong-ro broad-ro resourced" "$scan"
rm -rf "$work/scan15"
# Secret and data names inside a cache are matched without regard to case; ordinary cache files are output.
judged=$(bash -c '. "$1/scripts/lib/common.sh"; shift
  for e in "$@"; do if dl_rebuildable_entry " .ruff_cache build out " " .ruff_cache " "$e"; then echo "y $e"; else echo "n $e"; fi; done' _ \
  "$plugin" .ruff_cache/.ENV .ruff_cache/a.DB .ruff_cache/id_rsa .ruff_cache/id_ed25519.pub .ruff_cache/id_ecdsa \
  .ruff_cache/id_dsa .ruff_cache/credentials .ruff_cache/secrets.json .ruff_cache/k.pfx .ruff_cache/k.P12 \
  .ruff_cache/d.sqlite-wal .ruff_cache/0.1/x.KEY build/results.csv out/x.o .ruff_cache/CACHEDIR.TAG \
  .ruff_cache/0.1/ build/ | tr '\n' ' ')
expect "secret and data names in a cache are never output, whatever their case; outputs only as a whole" \
  "n .ruff_cache/.ENV n .ruff_cache/a.DB n .ruff_cache/id_rsa n .ruff_cache/id_ed25519.pub n .ruff_cache/id_ecdsa n .ruff_cache/id_dsa n .ruff_cache/credentials n .ruff_cache/secrets.json n .ruff_cache/k.pfx n .ruff_cache/k.P12 n .ruff_cache/d.sqlite-wal n .ruff_cache/0.1/x.KEY n build/results.csv n out/x.o y .ruff_cache/CACHEDIR.TAG y .ruff_cache/0.1/ y build/ " \
  "$judged"
[ -n "$(git branch --list train-person-work)" ] && pass "the gate never deletes a person's train-* branch" ||
  fail "the gate deleted train-person-work"
git worktree unlock "$work/wt48" && git worktree remove --force "$work/wt48" && git worktree remove --force "$work/wt49"
git branch -q -D train-person-work
git worktree remove --force "$work/wt52" && git worktree remove --force "$work/wt54" && git worktree remove --force "$work/wt55"
git worktree remove --force "$work/wt56" && git worktree remove --force "$work/wt58"
git worktree remove --force "$work/wt59" && git worktree remove --force "$work/wt60"

# Leftovers from before the ledger: merged by PR, replayed, moved on, closed, not planned, open, stale.
gh_pr() { gh pr create --head "$1" --title "$1" --body-file /dev/null >/dev/null; }
branch_on feat/23-merged w23.txt && gh_pr feat/23-merged && gh pr merge feat/23-merged --squash >/dev/null
note_for feat/23-merged
git fetch -q origin
git checkout -q -B feat/24-replayed origin/main~1 && echo r >w24.txt && git add w24.txt && git commit -q -m "feat: w24"
git checkout -q -B replayed-copy origin/main && git cherry-pick feat/24-replayed >/dev/null &&
  git push -q -f origin replayed-copy:feat/24-replayed && git checkout -q main && git branch -q -D replayed-copy
git fetch -q origin && gh_pr feat/24-replayed && gh pr merge feat/24-replayed --squash >/dev/null
git push -q origin --delete feat/24-replayed
branch_on feat/25-moved w25.txt && gh_pr feat/25-moved && gh pr merge feat/25-moved --squash >/dev/null
git checkout -q feat/25-moved && echo more >>w25.txt && git commit -q -am "feat: more" && git checkout -q main
branch_on feat/26-closed w26.txt && gh_pr feat/26-closed && echo CLOSED >"$FAKE_GH_DIR/feat_26-closed.state"
branch_on fix/27-dropped w27.txt
branch_on feat/28-open w28.txt
git checkout -q -B spike-old origin/main && echo old >old.txt && git add old.txt &&
  GIT_COMMITTER_DATE="2020-01-01T00:00:00Z" git commit -q -m "spike" && git checkout -q main
printf '27\tCLOSED\tNOT_PLANNED\n28\tOPEN\t\n' >"$FAKE_GH_DIR/issues.tsv"
git branch -q train-feat/50-stale origin/main                              # a gate ref no train needs
git fetch -q origin

class_of() { awk -F'\t' -v s="$2" -v b="$3" '$2 == s && $3 == b {print $1}' "$1"; }
out=$("$plugin/scripts/cleanup.sh" 2>&1)
report=$(echo "$out" | sed -n 's/^report: //p')
for row in "merged local feat/23-merged" "merged local feat/24-replayed" "keep local feat/25-moved" \
  "closed local feat/26-closed" "closed remote feat/26-closed" "closed local fix/27-dropped" \
  "keep local feat/28-open" "stale local spike-old" "keep local main" "helper local train-feat/50-stale"; do
  read -r want scope name <<<"$row"
  expect "cleanup classifies $scope $name as $want" "$want" "$(class_of "$report" "$scope" "$name")"
done
grep -qF "feat/22-dirty"$'\t'"$(git rev-parse feat/22-dirty)"$'\t'"in the merge ledger" "$report" &&
  pass "the ledger decides first" || fail "feat/22-dirty not classified by the ledger"
grep -q "feat/25-moved.*moved on since" "$report" && pass "a kept branch is reported with its reason" ||
  fail "no reason for feat/25-moved"
[ -n "$(git branch --list feat/23-merged)" ] && pass "a dry run deletes nothing" || fail "the dry run deleted a branch"

out=$("$plugin/scripts/cleanup.sh" --apply 2>&1)
echo "$out"
expect "--apply deletes the merged and helper branches" "" \
  "$(git branch --list feat/23-merged feat/24-replayed train-feat/50-stale)"
expect "--apply keeps closed, stale and kept branches without --include" \
  "feat/25-moved feat/26-closed feat/28-open fix/27-dropped spike-old" \
  "$(git branch --list --format='%(refname:short)' feat/25-moved feat/26-closed fix/27-dropped feat/28-open spike-old | paste -sd' ')"
[ -f "$notes/merged/pr-feat_23-merged.md" ] && pass "cleanup moves the notes of a merged PR" || fail "notes not moved"
bundle=$(echo "$out" | sed -n 's/^archived [0-9]* tips to //p')
git fetch -q "$bundle" refs/heads/feat/24-replayed:refs/heads/restored 2>/dev/null &&
  expect "the bundle restores a deleted squash-merged branch" "feat: w24" "$(git log -1 --format=%s restored)" ||
  fail "the bundle does not restore feat/24-replayed"
git branch -q -D restored 2>/dev/null

jq '. + {factory: "grey"}' .dev-loop.json >"$work/grey.json"
out=$(DEV_LOOP_CONFIG="$work/grey.json" "$plugin/scripts/cleanup.sh" 2>&1)
expect "a grey dry run names its mode and what needs --include" \
  "cleanup: dry run (grey factory); --apply deletes merged, helper and superseded; closed and stale need --include" \
  "$(echo "$out" | tail -n 1)"
DEV_LOOP_CONFIG="$work/grey.json" "$plugin/scripts/cleanup.sh" --apply >/dev/null 2>&1
expect "a grey factory never deletes closed or stale branches without --include" \
  "feat/26-closed fix/27-dropped spike-old" \
  "$(git branch --list --format='%(refname:short)' feat/26-closed fix/27-dropped spike-old | paste -sd' ' -)"
git ls-remote --exit-code origin feat/26-closed >/dev/null 2>&1 &&
  pass "a grey factory keeps the closed remote branch without --include" || fail "closed remote branch deleted in grey mode"
"$plugin/scripts/cleanup.sh" --apply --include stale >/dev/null 2>&1
expect "--include stale deletes the stale branch" "" "$(git branch --list spike-old)"
jq '. + {factory: "dark"}' .dev-loop.json >"$work/dark.json"
DEV_LOOP_CONFIG="$work/dark.json" "$plugin/scripts/cleanup.sh" --apply >/dev/null 2>&1
expect "a dark factory deletes closed branches without --include" "" \
  "$(git branch --list feat/26-closed fix/27-dropped)"
git ls-remote --exit-code origin feat/26-closed >/dev/null 2>&1 && fail "closed remote branch kept in dark mode" ||
  pass "a dark factory deletes the closed remote branch too"
expect "kept branches survive every run" "feat/25-moved feat/28-open" \
  "$(git branch --list --format='%(refname:short)' feat/25-moved feat/28-open | paste -sd' ')"

# The reviewer's cases: the dangerous direction of every rule.
git push -q origin origin/main~1:refs/heads/develop                       # a long-lived branch behind main
git checkout -q -B release-1 origin/main && echo r >rel.txt && git add rel.txt && git commit -q -m "release" &&
  git push -q -u origin release-1 && git checkout -q main && gh_pr release-1 && gh pr merge release-1 --squash >/dev/null
git fetch -q origin                                                          # a non-loop branch with a merged PR
git checkout -q -B "fix/42-it's" origin/main && echo q >q.txt && git add q.txt && git commit -q -m "fix: q" &&
  git push -q -u origin "fix/42-it's" && git checkout -q main                # a quote in the name
printf '42\tCLOSED\tNOT_PLANNED\n' >>"$FAKE_GH_DIR/issues.tsv"
branch_on feat/43-reopened w43.txt && gh_pr feat/43-reopened && echo CLOSED >"$FAKE_GH_DIR/feat_43-reopened.state"
git checkout -q feat/43-reopened && echo more >>w43.txt && git commit -q -am "feat: new work" &&
  git push -q && git checkout -q main                                          # closed PR, then new work
branch_on feat/44-remote-only w44.txt && gh_pr feat/44-remote-only && git branch -q -D feat/44-remote-only
echo CLOSED >"$FAKE_GH_DIR/feat_44-remote-only.state"
branch_on fix/45-checked-out w45.txt && printf '45\tCLOSED\tNOT_PLANNED\n' >>"$FAKE_GH_DIR/issues.tsv"
git worktree add -q "$work/wt45" fix/45-checked-out
git branch -q train-station-fix origin/main                                 # a person's branch, not a gate ref
git checkout -q -B master origin/main && echo m >m.txt && git add m.txt &&
  GIT_COMMITTER_DATE="2020-01-01T00:00:00Z" git commit -q -m "old master" && git checkout -q main   # long-lived, old
git branch -q train-feat/46-live origin/main && printf '%s feat/46-live\n' "$$" >"$DEV_LOOP_HOME/project/train-running.txt"
branch_on feat/47-old-note w47.txt && gh_pr feat/47-old-note && gh pr merge feat/47-old-note --squash >/dev/null
note_for feat/47-old-note && touch -t 202001010000 "$("$plugin/scripts/paths.sh" notes feat/47-old-note)"
mkdir -p "$DEV_LOOP_HOME/project/logs" && echo keep >"$DEV_LOOP_HOME/project/logs/important.txt" &&
  touch -t 202001010000 "$DEV_LOOP_HOME/project/logs/important.txt"
git fetch -q origin
out=$(DEV_LOOP_CONFIG="$work/dark.json" "$plugin/scripts/cleanup.sh" --apply 2>&1)
echo "$out"
report=$(echo "$out" | sed -n 's/^report: //p')
for row in "keep remote develop" "keep remote release-1" "keep local release-1" "closed local fix/42-it's" "keep local feat/43-reopened" \
  "keep local fix/45-checked-out" "keep local train-station-fix" "keep local train-feat/46-live" \
  "keep local master"; do
  read -r want scope name <<<"$row"
  expect "cleanup classifies $scope $name as $want" "$want" "$(class_of "$report" "$scope" "$name")"
done
git ls-remote --exit-code origin develop >/dev/null && pass "a remote branch behind main is never deleted" ||
  fail "develop was deleted"
git ls-remote --exit-code origin feat/43-reopened >/dev/null && [ -n "$(git branch --list feat/43-reopened)" ] &&
  pass "a closed PR's branch with new work is kept" || fail "feat/43-reopened deleted"
expect "a branch with a quote in its name is deleted, locally and remotely" "0 0" \
  "$(git branch --list "fix/42-it's" | wc -l | tr -d ' ') $(git ls-remote origin "fix/42-it's" | wc -l | tr -d ' ')"
echo "$out" | grep -q "deleted [0-9]* local and [0-9]* remote" && ! echo "$out" | grep -q "not deleted" &&
  pass "every planned deletion is confirmed" || fail "deletions failed: $out"
bundle=$(echo "$out" | sed -n 's/^archived [0-9]* tips to //p')
git fetch -q "$bundle" "refs/remotes/origin/feat/44-remote-only:refs/heads/restored44" 2>/dev/null &&
  pass "the bundle holds a remote-only branch" || fail "the bundle lacks the remote-only branch"
git branch -q -D restored44 2>/dev/null
[ -n "$(git branch --list fix/45-checked-out)" ] && pass "a dark factory keeps a branch a worktree has checked out" ||
  fail "fix/45-checked-out deleted"
[ -f "$notes/merged/pr-feat_47-old-note.md" ] && pass "an old notes file survives its move to notes/merged" ||
  fail "the old notes file was deleted on archiving"
[ -f "$DEV_LOOP_HOME/project/logs/important.txt" ] && pass "cleanup leaves other files in the logs directory" ||
  fail "cleanup deleted a non-gate file"
rm -f "$DEV_LOOP_HOME/project/train-running.txt"
git branch -q -D train-feat/46-live
git worktree remove --force "$work/wt45"
echo first >"$work/pr-feat_60-twice.md" && echo second >"$work/pr-feat_60-twice.b" &&
  bash -c '. "$1/scripts/lib/common.sh"; dl_load_config; dl_archive_note_file "$2"; mv "$3" "$2"; dl_archive_note_file "$2"' \
    _ "$plugin" "$work/pr-feat_60-twice.md" "$work/pr-feat_60-twice.b"
expect "a note archived twice under one name keeps both" "first second" \
  "$(cat "$notes"/merged/pr-feat_60-twice*.md | sort | paste -sd' ')"
expect "the JSON of a branch name with quotes and backslashes parses" 'a"b\c' \
  "$(bash -c '. "$1/scripts/lib/common.sh"; dl_json_string "a\"b\\c"' _ "$plugin" | jq -r .)"

expect "doctor reports a missing CLAUDE.md" "MISSING CLAUDE.md or .claude/CLAUDE.md (run the setup skill)" \
  "$([ ! -e CLAUDE.md ] && "$plugin/scripts/doctor.sh" 2>&1 | grep -F 'MISSING CLAUDE.md')"
mkdir -p .claude && echo "# rules" >.claude/CLAUDE.md
expect "doctor accepts .claude/CLAUDE.md" "ok      .claude/CLAUDE.md" \
  "$("$plugin/scripts/doctor.sh" 2>&1 | grep -F '.claude/CLAUDE.md')"
rm .claude/CLAUDE.md
git branch -q train-feat/99-left origin/main
expect "doctor counts the leftover train refs" "1 train/replay refs outside a live train, 0 merged branches still local (cleanup.sh)" \
  "$("$plugin/scripts/doctor.sh" 2>&1 | sed -n 's/^note    \(.*train\/replay refs.*\)$/\1/p')"
git branch -q -D train-feat/99-left

# 13. Current-state docs: docs-check.sh, the gate's docs stage and doctor (all only with "docs" configured).
git checkout -q -f main && git reset -q --hard origin/main && git clean -qfd
mkdir -p docs/architecture lib
printf '# Features\n\n- one\n' >docs/features.md
printf '# Architecture\n\n1\n2\n3\n4\n5\n' >docs/architecture/index.md
echo a >lib/a.sh
git add docs lib && git commit -q -m "docs: current-state docs" && git push -q origin main
cat >"$work/docs.json" <<'EOF'
{
  "base_branch": "main",
  "checks": [{"name": "unit", "command": "touch \"$SMOKE_WORK/docs-checks-ran\"; ./check.sh", "heavy": false}],
  "docs": {
    "aspects": {"features": "docs/features.md", "architecture": "docs/architecture", "security": "docs/security.md"},
    "planned": "docs/features.md",
    "map": [
      {"paths": ["lib/*"], "docs": ["features", "architecture"]},
      {"paths": ["nowhere/*.py"], "docs": ["features"]}
    ],
    "max_lines": 5
  }
}
EOF
docs_check() { # docs_check FROM TO [NOTES]: run docs-check.sh with the docs config; sets out and rc
  out=$(DEV_LOOP_CONFIG="$work/docs.json" "$plugin/scripts/docs-check.sh" "$@" 2>&1)
  rc=$?
  echo "$out"
}
commit_files() { # commit_files MESSAGE FILE...: append a line to each FILE and commit
  local message=$1 file
  shift
  for file in "$@"; do mkdir -p "$(dirname "$file")" && echo "change" >>"$file" && git add "$file"; done
  git commit -q -m "$message"
}
c0=$(git rev-parse HEAD)
git checkout -q -b feat/70-docs
commit_files "feat: lib change" lib/a.sh
docs_check "$c0" HEAD
expect "docs-check is red for mapped code without a doc change" 1 "$rc"
echo "$out" | grep -F "lib/a.sh" | grep -F "rule 1" | grep -F "lib/*" | grep -F "features" | grep -qF "architecture" &&
  pass "the docs-check message names the file, the rule and its docs" || fail "docs-check message: $out"
echo "$out" | grep -qF "nowhere" && fail "docs-check reported a rule that matched nothing" ||
  pass "docs-check reports only the rules the change matches"
printf 'feat: x\n\n## Summary\nnone: in the wrong section\n\n## Docs\n- docs/features.md\n' >"$work/notes-wrong.md"
docs_check "$c0" HEAD "$work/notes-wrong.md"
expect "a none line outside ## Docs does not count" 1 "$rc"
printf 'feat: x\n\n## Docs\nnone:   \n\n## Test evidence\nnone: later\n' >"$work/notes-empty.md"
docs_check "$c0" HEAD "$work/notes-empty.md"
expect "a none line without a reason does not count" 1 "$rc"
printf 'feat: x\n\n## Docs\n- NONE: a refactor with unchanged behaviour\n\n## Test evidence\n' >"$work/notes-none.md"
docs_check "$c0" HEAD "$work/notes-none.md"
expect "docs-check is green with none: <reason> in ## Docs (any case)" 0 "$rc"
docs_check "$c0" HEAD "$work/no-such-notes.md"
expect "a missing notes file gives no exemption" 1 "$rc"
commit_files "docs: architecture" docs/architecture/index.md
docs_check "$c0" HEAD
expect "docs-check is green when a doc of the rule (a folder aspect) changed" 0 "$rc"
git checkout -q -B feat/70-docs "$c0" && commit_files "feat: lib and features" lib/a.sh docs/features.md
docs_check "$c0" HEAD
expect "docs-check is green when a doc of the rule (a file aspect) changed" 0 "$rc"
git checkout -q -B feat/70-docs "$c0" && commit_files "feat: unmapped" other.txt
docs_check "$c0" HEAD
expect "docs-check is green for a change no rule maps" 0 "$rc"

# Relative links in changed Markdown files must resolve in <to>.
git checkout -q -B feat/70-docs "$c0"
cat >docs/guide.md <<'EOF'
# Guide
See [the source](../src.txt), [features](features.md#one) and [the folder](./architecture/).
[top](#guide), [web](https://example.invalid/x), [mail](mailto:someone@example.invalid), ![logo](architecture/index.md "title")
Inline `[code](not-checked.md)` is code.
```
[fenced](not-checked-either.md)
```
EOF
git add docs/guide.md && git commit -q -m "docs: guide"
docs_check "$c0" HEAD
expect "docs-check is green for links that resolve (../, ./, #anchor, title, http, mailto, code)" 0 "$rc"
printf '# Broken\n[gone](missing.md) and [up](../../outside.md) and [ok](guide.md)\n' >docs/broken.md
git add docs/broken.md && git commit -q -m "docs: broken"
docs_check "$c0" HEAD
expect "docs-check is red for a broken relative link" 1 "$rc"
echo "$out" | grep -F "docs/broken.md" | grep -qF "missing.md" && pass "the link message names the file and the link" ||
  fail "link message: $out"
echo "$out" | grep -qF "outside.md" && pass "a link above the repository root is broken" || fail "outside link not reported"
echo "$out" | grep -qF "guide.md)" && fail "a valid link was reported" || pass "valid links in a red file are not reported"
git rm -q docs/broken.md && git commit -q -m "docs: remove broken"
docs_check "$c0" HEAD
expect "a Markdown file deleted in the range is not link-checked" 0 "$rc"

# Paths with non-ASCII names, angle-bracket and %20 links, and a from that is not an ancestor of to.
git checkout -q -B feat/70-docs "$c0"
printf '# Caf\303\251\n[gone](missing-too.md)\n' >"$(printf 'docs/caf\303\251.md')"
git add docs && git commit -q -m "docs: non-ascii name"
docs_check "$c0" HEAD
expect "a changed Markdown file with a non-ASCII name is link-checked" 1 "$rc"
echo "$out" | grep -F "missing-too.md" | grep -qF "$(printf 'docs/caf\303\251.md')" &&
  pass "the link message names the non-ASCII file as it is" || fail "non-ASCII link message: $out"
git checkout -q -B feat/70-docs "$c0" && commit_files "feat: non-ascii lib" "$(printf 'lib/\303\251.sh')"
docs_check "$c0" HEAD
expect "a mapped file with a non-ASCII name needs its docs" 1 "$rc"
git checkout -q -B feat/70-docs "$c0"
mkdir -p "docs/my dir" && echo t >"docs/my dir/t.md"
printf '# Spaces\n[a](<my dir/t.md>) [b](<my dir/t.md> "title") [c](my%%20dir/t.md#x) [d](features.md "a title")\n' >docs/spaces.md
git add docs && git commit -q -m "docs: spaces"
docs_check "$c0" HEAD
expect "angle-bracket links with spaces and %20 links resolve" 0 "$rc"
git checkout -q -B feat/70-docs "$c0" && commit_files "feat: unmapped" other.txt
branch_head=$(git rev-parse HEAD)
git checkout -q -B docs-moved-base "$c0" && commit_files "feat: base moved" lib/moved.sh
docs_check docs-moved-base "$branch_head"
expect "docs-check compares from the merge base when the base moved on" 0 "$rc"
echo "$out" | grep -qF "lib/moved.sh" && fail "the base's own change was judged as the branch's" ||
  pass "the base's own changes are not judged as the branch's"
git checkout -q main && git branch -q -D docs-moved-base

out=$("$plugin/scripts/docs-check.sh" 2>&1)
expect "docs-check without arguments is a usage error" 2 "$?"
docs_check "$c0" no-such-ref
expect "docs-check with an unknown ref is an error" 2 "$rc"
out=$(DEV_LOOP_CONFIG="$work/gate.json" "$plugin/scripts/docs-check.sh" "$c0" HEAD 2>&1)
expect "docs-check without docs in the config is a config error" 2 "$?"
sed 's/"docs": \["features"\]/"docs": ["nosuch"]/' "$work/docs.json" >"$work/docs-bad.json"
out=$(DEV_LOOP_CONFIG="$work/docs-bad.json" "$plugin/scripts/docs-check.sh" "$c0" HEAD 2>&1)
expect "a map rule naming an unknown aspect is a config error" 2 "$?"
echo "$out" | grep -qF "nosuch" && pass "the config error names the unknown aspect" || fail "unknown aspect: $out"

# The gate checks each branch's own commits, after stacking and before the checks.
git checkout -q -B feat/72-documented "$c0" && commit_files "feat: b and features" lib/b.sh docs/features.md &&
  git push -q -u origin feat/72-documented
git checkout -q -B feat/71-undocumented "$c0" && commit_files "feat: c" lib/c.sh && git push -q -u origin feat/71-undocumented
git checkout -q main
rm -f "$(DEV_LOOP_CONFIG="$work/docs.json" "$plugin/scripts/paths.sh" notes feat/71-undocumented)" "$work/docs-checks-ran"
out=$(DEV_LOOP_CONFIG="$work/docs.json" "$plugin/scripts/gate-train.sh" feat/72-documented feat/71-undocumented 2>&1)
rc=$?
echo "$out"
expect "the gate is red when a branch's own commits lack their docs" "1 TRAIN RED" "$rc $(echo "$out" | tail -n 1)"
echo "$out" | grep "feat/71-undocumented" | grep -qF "docs" && pass "the docs failure names the branch" ||
  fail "the branch is not named: $out"
echo "$out" | grep -q "red for feat/72-documented" && fail "the documented branch was reported" ||
  pass "a branch is judged on its own commits, not the docs of the branch below it"
[ ! -e "$work/docs-checks-ran" ] && ! echo "$out" | grep -q "^unit " && pass "the docs failure stops the train before the checks" ||
  fail "the checks ran after a docs failure"
printf 'feat: c (#71)\n\n## Docs\nnone: internal helper, no behaviour a user sees\n' \
  >"$(DEV_LOOP_CONFIG="$work/docs.json" "$plugin/scripts/paths.sh" notes feat/71-undocumented)"
out=$(DEV_LOOP_CONFIG="$work/docs.json" "$plugin/scripts/gate-train.sh" feat/72-documented feat/71-undocumented 2>&1)
rc=$?
echo "$out"
expect "the gate reads the branch's notes file for none: <reason>" "0 TRAIN GREEN" "$rc $(echo "$out" | tail -n 1)"
[ -e "$work/docs-checks-ran" ] && pass "the checks run after a green docs stage" || fail "the checks did not run"
rm -f "$(DEV_LOOP_CONFIG="$work/docs.json" "$plugin/scripts/paths.sh" notes feat/71-undocumented)"
printf '{"base_branch": "main", "checks": [{"name": "unit", "command": "./check.sh", "heavy": false}]}\n' >"$work/nodocs.json"
out=$(DEV_LOOP_CONFIG="$work/nodocs.json" "$plugin/scripts/gate-train.sh" feat/71-undocumented 2>&1)
rc=$?
echo "$out"
expect "without docs in the config the gate does not check docs" "0 TRAIN GREEN" "$rc $(echo "$out" | tail -n 1)"

# doctor prints the aspects and reports missing paths, oversized files and rules that match nothing.
out=$(DEV_LOOP_CONFIG="$work/docs.json" "$plugin/scripts/doctor.sh" 2>&1)
echo "$out"
echo "$out" | grep -E "docs aspect +features +docs/features.md" >/dev/null && pass "doctor prints the aspects" ||
  fail "doctor does not print the aspects"
echo "$out" | grep -E "^MISSING docs aspect security" | grep -qF "docs/security.md" &&
  pass "doctor reports a missing aspect path as MISSING" || fail "no MISSING for docs/security.md"
echo "$out" | grep -E "^note .*docs/architecture/index.md has 7 lines" | grep -qF "max_lines 5" &&
  pass "doctor notes a current-state file over max_lines" || fail "no note for the oversized file"
echo "$out" | grep -E "^note .*map rule 2" | grep -qF "nowhere/*.py" && pass "doctor notes a map rule that matches no file" ||
  fail "no note for the map rule that matches nothing"
echo "$out" | grep -E "^note .*map rule 1" >/dev/null && fail "doctor noted a map rule that matches files" ||
  pass "doctor does not note a map rule that matches files"
expect "doctor without docs prints no docs lines" 0 \
  "$(DEV_LOOP_CONFIG="$work/nodocs.json" "$plugin/scripts/doctor.sh" 2>&1 | grep -c "docs aspect\|docs map\|max_lines")"
expect "the template's empty docs block keeps the docs off" "2 0" \
  "$(DEV_LOOP_CONFIG="$plugin/templates/dev-loop.json" "$plugin/scripts/docs-check.sh" "$c0" HEAD >/dev/null 2>&1
    echo "$?") $(DEV_LOOP_CONFIG="$plugin/templates/dev-loop.json" "$plugin/scripts/doctor.sh" 2>&1 |
    grep -v "current-state docs off" | grep -c "docs ")"

# 14. Architecture: component cards, arch-check.sh, the baseline ratchet in the gate and doctor (all only
# with "architecture" configured). The edge list comes from a fake command: tools/edges.sh prints edges.txt.
git checkout -q -f main && git reset -q --hard origin/main && git clean -qfd
mkdir -p docs/architecture app/store app/core/util app/ui app/cli tools
card() { # card FILE HEADER_LINES...: a component card with that header and a free-text body
  local file=$1
  shift
  { echo "---"; printf '%s\n' "$@"; echo "---"; echo "## Responsibility"; echo "Test component."; } >"docs/architecture/$file"
}
card store.md "component: store" "layer: 0" "kind: component        # or: composition-root" "paths: app/store/*" "depends_on:"
card util.md "component: util" "layer: 0" "paths: app/core/util/*"
card core.md "component: core" "layer: 1" "paths: app/core/* app/core.py" "depends_on: store" "max_lines: 2"
card ui.md "component: ui" "layer: 2" "paths: app/ui/*"
card cli.md "component: cli" "layer: 3" "kind: composition-root" "paths: app/cli/*" "depends_on: ui"
printf '1\n2\n3\n' >app/store/s.py
printf '1\n2\n' >app/core/c.py
echo 1 >app/core/util/u.py
echo 1 >app/ui/u.py
echo 1 >app/cli/main.py
printf '#!/usr/bin/env bash\ncat edges.txt\n' >tools/edges.sh && chmod +x tools/edges.sh
cat >edges.txt <<'EOF'
app/core/c.py app/store/s.py
app/ui/u.py app/core/c.py
app/cli/main.py app/ui/u.py
app/cli/main.py app/store/s.py
app/cli/main.py util
app/store/s.py app/store/s.py
EOF
git add docs app tools edges.txt && git commit -q -m "feat: components" && git push -q origin main
cat >"$work/arch.json" <<'EOF'
{
  "base_branch": "main",
  "checks": [{"name": "unit", "command": "touch \"$SMOKE_WORK/arch-checks-ran\"; ./check.sh", "heavy": false}],
  "architecture": {"check": "./tools/edges.sh", "budget": 100}
}
EOF
arch_check() { # arch_check ARGS...: run arch-check.sh with the architecture config; sets out and rc
  out=$(DEV_LOOP_CONFIG="$work/arch.json" "$plugin/scripts/arch-check.sh" "$@" 2>&1)
  rc=$?
  echo "$out"
}
violations() { echo "$out" | sed -n 's/^arch-check: new //p' | paste -sd'|' -; }
arch_check HEAD
expect "arch-check is green for a clean component map without a baseline" 0 "$rc"
echo "$out" | grep -q "cli" && fail "a composition root's fan-out was flagged" ||
  pass "a composition root's fan-out (undeclared, by name) is not flagged"
echo "$out" | grep -q "no component" && fail "a file was reported in no component: $out" ||
  pass "every edge endpoint maps to a component (globs, names, the longest glob wins)"

# Every kind of violation, from the edge list.
a0=$(git rev-parse HEAD)
git checkout -q -b feat/90-tangle
cat >>edges.txt <<'EOF'
app/store/s.py app/ui/u.py
app/core/c.py app/core/util/u.py
core util
./scripts/stray.py app/store/s.py
EOF
printf '3\n4\n' >>app/core/c.py
git commit -q -am "feat: tangle"
arch_check HEAD
expect "arch-check is red for new violations" 1 "$rc"
expect "arch-check finds upward, undeclared, cycles and budgets as stable sorted lines" \
  "budget core 4/2|cycle core store ui|undeclared core -> util|undeclared store -> ui|upward store -> ui" "$(violations)"
expect "a cycle is shown once" 1 "$(echo "$out" | grep -c "cycle")"
echo "$out" | grep -qxF "arch-check: note: no component: scripts/stray.py" && pass "a file in no component is a note" ||
  fail "no note for scripts/stray.py: $out"
echo "$out" | grep "no component" | grep -q "new" && fail "a file in no component counted as a violation" ||
  pass "a file in no component is not a violation"

# The baseline: --baseline writes a stable sorted file; known violations are green.
arch_check --baseline
expect "arch-check --baseline exits 0" 0 "$rc"
expect "--baseline writes today's violations, sorted" \
  "budget core 4/2|cycle core store ui|undeclared core -> util|undeclared store -> ui|upward store -> ui" \
  "$(paste -sd'|' - <docs/architecture/baseline.txt 2>/dev/null)"
cp docs/architecture/baseline.txt "$work/baseline-1.txt"
arch_check --baseline HEAD
cmp -s docs/architecture/baseline.txt "$work/baseline-1.txt" && pass "--baseline writes the same file twice" ||
  fail "--baseline is not stable"
git add docs/architecture/baseline.txt && git commit -q -m "chore: architecture baseline"
arch_check HEAD
expect "known violations are green" 0 "$rc"
expect "known violations are listed as known" 5 "$(echo "$out" | grep -c '^arch-check: known ')"
echo 5 >>app/core/c.py && git commit -q -am "feat: core grows"
arch_check HEAD
expect "a component that grows past its baselined size is a new violation" "1 budget core 5/2" "$rc $(violations)"
printf '1\n2\n3\n' >app/core/c.py && git commit -q -am "feat: core shrinks"
arch_check HEAD
expect "a component that shrinks under its baselined size stays green" 0 "$rc"
grep -v "app/core/c.py app/core/util/u.py\|^core util" edges.txt >edges.new && mv edges.new edges.txt &&
  git commit -q -am "fix: core no longer uses util"
arch_check HEAD
expect "a fixed violation keeps it green" 0 "$rc"
echo "$out" | grep -qxF "arch-check: fixed undeclared core -> util (remove it from the baseline)" &&
  pass "a fixed baseline entry is reported" || fail "no fixed line: $out"
echo "app/store/s.py app/core/c.py" >>edges.txt && git commit -q -am "feat: store uses core"
arch_check HEAD
expect "a new violation next to known ones is red" "1 undeclared store -> core|upward store -> core" "$rc $(violations)"
tangle=$(git rev-parse HEAD)

# In a checkout of <ref>: another commit than HEAD, or a dirty worktree, run in a temporary worktree.
worktrees=$(git worktree list | wc -l)
git checkout -q main
arch_check "$tangle"
expect "arch-check of another commit judges that commit" "1 undeclared store -> core|upward store -> core" "$rc $(violations)"
echo "app/ui/u.py app/cli/main.py" >>edges.txt
arch_check HEAD
expect "arch-check of HEAD with uncommitted changes judges the commit" 0 "$rc"
git checkout -q -- edges.txt
expect "arch-check leaves no temporary worktree behind" "$worktrees" "$(git worktree list | wc -l)"

# Broken cards and config errors.
git checkout -q -B feat/91-broken "$a0"
card bad.md "component: bad" "layer: high" "paths: app/bad/*"
printf -- '---\ncomponent: open\nlayer: 0\npaths: x/*\n' >docs/architecture/open.md
git add docs && git commit -q -m "docs: broken cards"
arch_check HEAD
expect "a broken card makes arch-check red" 1 "$rc"
echo "$out" | grep "^arch-check: error:" | grep "docs/architecture/bad.md" | grep -qF "layer" &&
  pass "the error names the card and its bad field" || fail "bad card message: $out"
echo "$out" | grep "^arch-check: error:" | grep -qF "docs/architecture/open.md" &&
  pass "a card without its closing --- is reported" || fail "open card not reported: $out"
arch_check --baseline
expect "--baseline refuses while a card is broken" 1 "$rc"
git checkout -q main
out=$("$plugin/scripts/arch-check.sh" 2>&1)
expect "arch-check without arguments is a usage error" 2 "$?"
arch_check no-such-ref
expect "arch-check with an unknown ref is an error" 2 "$rc"
out=$(DEV_LOOP_CONFIG="$work/nodocs.json" "$plugin/scripts/arch-check.sh" HEAD 2>&1)
expect "arch-check without architecture in the config is a config error" 2 "$?"
sed 's/"budget": 100/"budget": "lots"/' "$work/arch.json" >"$work/arch-bad.json"
out=$(DEV_LOOP_CONFIG="$work/arch-bad.json" "$plugin/scripts/arch-check.sh" HEAD 2>&1)
expect "a budget that is not a number is a config error" 2 "$?"
sed 's#"./tools/edges.sh"#"exit 4"#' "$work/arch.json" >"$work/arch-fails.json"
out=$(DEV_LOOP_CONFIG="$work/arch-fails.json" "$plugin/scripts/arch-check.sh" HEAD 2>&1)
expect "a failing architecture.check is red" 1 "$?"
echo "$out" | grep -q "^arch-check: error: architecture.check failed" && pass "the failing command is named" ||
  fail "failing command message: $out"

# The gate: on the train's top, after the docs stage and before the checks; it names the branch.
git checkout -q -B main origin/main
git checkout -q -B feat/92-innocent "$a0" && echo "app/ui/u.py app/store/s.py" >>edges.txt &&
  git commit -q -am "feat: ui uses store" && git push -q -u origin feat/92-innocent
git checkout -q -B feat/93-upward feat/92-innocent && echo "app/core/c.py app/ui/u.py" >>edges.txt &&
  git commit -q -am "feat: core uses ui" && git push -q -u origin feat/93-upward
git checkout -q main
rm -f "$work/arch-checks-ran"
gate_arch() { # gate_arch CONFIG BRANCH...: run the gate; sets out and rc
  local config=$1
  shift
  out=$(DEV_LOOP_CONFIG="$config" "$plugin/scripts/gate-train.sh" "$@" 2>&1)
  rc=$?
  echo "$out"
}
gate_arch "$work/arch.json" feat/92-innocent feat/93-upward
expect "the gate is red for a new violation" "1 TRAIN RED" "$rc $(echo "$out" | tail -n 1)"
echo "$out" | grep "arch-check red for feat/93-upward" >/dev/null && pass "the architecture failure names the branch" ||
  fail "the branch is not named: $out"
echo "$out" | grep -qF "upward core -> ui" && pass "the gate prints the new violation" || fail "no violation in: $out"
echo "$out" | grep -q "arch-check red for feat/92-innocent" && fail "the innocent branch was named" ||
  pass "a branch without a new violation is not named"
[ ! -e "$work/arch-checks-ran" ] && ! echo "$out" | grep -q "^unit " &&
  pass "the architecture failure stops the train before the checks" || fail "the checks ran after an architecture failure"
git checkout -q -B feat/97-after feat/93-upward && echo after >>src.txt && git commit -q -am "feat: after" &&
  git push -q -u origin feat/97-after
git checkout -q main
gate_arch "$work/arch.json" feat/92-innocent feat/93-upward feat/97-after
echo "$out" | grep -q "arch-check red for feat/93-upward" && ! echo "$out" | grep -q "arch-check red for feat/97-after" &&
  pass "a violation below the train's top names the branch that brought it, not the ones above" ||
  fail "wrong branch named: $out"
expect "the gate leaves its worktree on the base after an architecture failure" "$(git rev-parse origin/main)" \
  "$(git -C "$(DEV_LOOP_CONFIG="$work/arch.json" "$plugin/scripts/paths.sh" gate)" rev-parse HEAD 2>/dev/null)"
gate_arch "$work/nodocs.json" feat/92-innocent feat/93-upward
expect "without architecture in the config the gate does not check it" "0 TRAIN GREEN" "$rc $(echo "$out" | tail -n 1)"
echo "$out" | grep -q "arch-check" && fail "the gate ran arch-check without architecture" ||
  pass "without architecture the gate prints no architecture lines"

# A branch that adds baseline entries needs a reason under "## Architecture" in its notes.
git checkout -q -B feat/94-excepted "$a0" && echo "app/core/c.py app/ui/u.py" >>edges.txt && git add edges.txt &&
  git commit -q -m "feat: core uses ui"
DEV_LOOP_CONFIG="$work/arch.json" "$plugin/scripts/arch-check.sh" --baseline >/dev/null 2>&1
git add docs/architecture/baseline.txt && git commit -q -m "chore: baseline the exception" && git push -q -u origin feat/94-excepted
git checkout -q main
notes94=$(DEV_LOOP_CONFIG="$work/arch.json" "$plugin/scripts/paths.sh" notes feat/94-excepted)
printf 'feat: x (#94)\n\n## Architecture\n\n## Test evidence\n- ok\n' >"$notes94"
rm -f "$work/arch-checks-ran"
gate_arch "$work/arch.json" feat/94-excepted
expect "a branch that adds baseline entries without a reason is red" "1 TRAIN RED" "$rc $(echo "$out" | tail -n 1)"
echo "$out" | grep "arch-check red for feat/94-excepted" | grep -qF "## Architecture" &&
  pass "the message names the branch and the notes section" || fail "baseline growth message: $out"
echo "$out" | grep -qF "upward core -> ui" && pass "the message lists the added entries" || fail "no entries in: $out"
printf 'feat: x (#94)\n\n## Architecture\n- core reads the ui theme until #95 moves it down\n' >"$notes94"
gate_arch "$work/arch.json" feat/94-excepted
expect "a baseline entry with a reason in ## Architecture is green" "0 TRAIN GREEN" "$rc $(echo "$out" | tail -n 1)"
[ -e "$work/arch-checks-ran" ] && pass "the checks run after a green architecture stage" || fail "the checks did not run"
rm -f "$notes94"

# A fixed baseline entry is reported by the gate (the next branch removes it).
git checkout -q -B main origin/main
cp "$work/baseline-1.txt" docs/architecture/baseline.txt && git add docs && git commit -q -m "chore: stale baseline" &&
  git push -q origin main
git checkout -q -B feat/96-plain origin/main && echo more >>src.txt && git commit -q -am "feat: plain" &&
  git push -q -u origin feat/96-plain
git checkout -q main
gate_arch "$work/arch.json" feat/96-plain
expect "fixed baseline entries keep the gate green" "0 TRAIN GREEN" "$rc $(echo "$out" | tail -n 1)"
echo "$out" | grep -F "fixed upward store -> ui" | grep -qF "remove it from the baseline" &&
  pass "the gate reports fixed baseline entries" || fail "no fixed entries in: $out"

# doctor prints the component map with sizes, reports broken cards and notes files in no component.
git checkout -q -B main origin/main
card bad.md "component: bad" "layer: high" "paths: app/bad/*"
echo "lib/loose.sh app/store/s.py" >>edges.txt
out=$(DEV_LOOP_CONFIG="$work/arch.json" "$plugin/scripts/doctor.sh" 2>&1)
echo "$out"
echo "$out" | grep -E "arch +layer 0 +store +component +3/100 lines" >/dev/null &&
  pass "doctor prints a component with its layer, kind and size against the budget" || fail "no store line"
echo "$out" | grep -E "arch +layer 1 +core +component +2/2 lines" >/dev/null &&
  pass "doctor uses a card's max_lines over the default budget" || fail "no core line"
echo "$out" | grep -E "arch +layer 3 +cli +composition-root" >/dev/null && pass "doctor shows a composition root" ||
  fail "no cli line"
[ "$(echo "$out" | grep -E '^ +arch +layer' | awk '{print $3}' | paste -sd' ' -)" = "0 0 1 2 3" ] &&
  pass "doctor lists the components by layer" || fail "components not by layer"
echo "$out" | grep -E "^MISSING .*docs/architecture/bad.md" | grep -qF "layer" && pass "doctor reports a broken card as MISSING" ||
  fail "no MISSING for the broken card"
echo "$out" | grep -E "^note .*no component" | grep -qF "lib/loose.sh" && pass "doctor notes a file in no component" ||
  fail "no note for lib/loose.sh"
echo "$out" | grep -E "^note .*architecture baseline" | grep -qF "5 entries" && pass "doctor notes the baseline size" ||
  fail "no baseline size note"
git checkout -q -- edges.txt && rm -f docs/architecture/bad.md
expect "doctor without architecture prints no architecture lines" 0 \
  "$(DEV_LOOP_CONFIG="$work/nodocs.json" "$plugin/scripts/doctor.sh" 2>&1 | grep -c "arch ")"
expect "the template's empty architecture block keeps the check off" "2 0" \
  "$(DEV_LOOP_CONFIG="$plugin/templates/dev-loop.json" "$plugin/scripts/arch-check.sh" HEAD >/dev/null 2>&1
    echo "$?") $(DEV_LOOP_CONFIG="$plugin/templates/dev-loop.json" "$plugin/scripts/doctor.sh" 2>&1 | grep -c "arch ")"

# Ratchet integrity (#17): a card edit that hides a violation needs a reason, a fixed baseline entry is
# removed by the branch that fixes it, a placeholder is not a reason, and two cards may not share a glob.
git checkout -q -B main origin/main
echo "app/store/s.py app/ui/u.py" >>edges.txt && git commit -q -am "feat: store uses ui"
arch_check --baseline >/dev/null
expect "the known violations of the base" "cycle core store ui|undeclared store -> ui|upward store -> ui" \
  "$(paste -sd'|' - <docs/architecture/baseline.txt)"
git commit -q -am "chore: known violations" && git push -q origin main
loosen() { # loosen BRANCH: commit the working tree's edits on BRANCH, run arch-check.sh --loosened from main
  git checkout -q -B "$1"
  git add -A docs app edges.txt && git commit -q -m "feat: $1"
  arch_check --loosened origin/main HEAD >/dev/null
  hidden=$(echo "$out" | sed -n 's/^arch-check: hidden by a card edit: //p' | paste -sd'|' -)
  git checkout -q -f main
}
echo "app/core/c.py app/core/util/u.py" >>edges.txt
card core.md "component: core" "layer: 1" "paths: app/core/* app/core.py" "depends_on: store util" "max_lines: 2"
loosen feat/110-depends
expect "a name added to depends_on that hides a violation is a loosening edit" "1 undeclared core -> util" "$rc $hidden"
echo 3 >>app/core/c.py
card core.md "component: core" "layer: 1" "paths: app/core/* app/core.py" "depends_on: store" "max_lines: 5"
loosen feat/111-budget
expect "a raised max_lines that hides a budget violation is a loosening edit" "1 budget core 3/2" "$rc $hidden"
echo "app/core/util/u.py app/ui/u.py" >>edges.txt
card util.md "component: util" "layer: 2" "paths: app/core/util/*"
loosen feat/112-layer
expect "a raised layer that hides an upward dependency is a loosening edit" "1 upward util -> ui" "$rc $hidden"
echo "app/core/util/u.py app/ui/u.py" >>edges.txt
card ui.md "component: ui" "layer: 2" "paths: app/ui/other/*"
loosen feat/113-paths
expect "narrowed paths that hide violations are a loosening edit" \
  "1 cycle core store ui|undeclared store -> ui|upward store -> ui|upward util -> ui" "$rc $hidden"
echo "app/core/c.py app/core/util/u.py" >>edges.txt
card core.md "component: core" "layer: 1" "kind: composition-root" "paths: app/core/* app/core.py" "depends_on: store" \
  "max_lines: 2"
loosen feat/114-root
expect "turning a card into a composition root that hides a violation is a loosening edit" \
  "1 undeclared core -> util" "$rc $hidden"
card store.md "component: store" "layer: 3" "paths: app/store/*" "depends_on: ui"
loosen feat/115-known
expect "a card edit that hides a baselined violation is a loosening edit too" \
  "1 undeclared store -> ui|upward store -> ui" "$rc $hidden"
echo "More words about the component." >>docs/architecture/core.md
loosen feat/116-body
expect "a card edit outside the header is not a loosening edit" "0 " "$rc $hidden"
card core.md "component: core" "layer: 1" "paths: app/core/* app/core.py" "depends_on: store" "max_lines: 1"
loosen feat/117-tighter
expect "a card edit that tightens the rules is not a loosening edit" "0 " "$rc $hidden"
card dup.md "component: dup" "layer: 0" "paths: app/ui/*"
git checkout -q -B feat/118-overlap && git add docs && git commit -q -m "docs: overlapping card"
arch_check HEAD >/dev/null
expect "two cards with an identical glob are a broken card" 1 "$rc"
echo "$out" | grep "^arch-check: error:" | grep "docs/architecture/dup.md" | grep "app/ui/\*" | grep -qF "ui.md" &&
  pass "the error names both cards and the shared glob" || fail "overlap message: $out"
git checkout -q -f main

# A placeholder under "## Architecture" is not a reason.
reason_of() { # reason_of TEXT...: "yes" when notes with these lines under ## Architecture have a reason
  printf 'feat: x\n\n## Architecture\n' >"$work/reason.md"
  printf '%s\n' "$@" >>"$work/reason.md"
  printf '\n## Test evidence\n- ok\n' >>"$work/reason.md"
  bash -c '. "$1/scripts/lib/common.sh"; . "$1/scripts/lib/arch.sh"; dl_arch_notes_reason "$2" && echo yes || echo no' \
    _ "$plugin" "$work/reason.md"
}
expect "placeholders are not reasons" "no no no no no no no no no" "$(reason_of none) $(reason_of "None.") \
$(reason_of "- n/a") $(reason_of "* TODO") $(reason_of -) $(reason_of "TBD") $(reason_of '`none`') \
$(reason_of "N/A" "- none") $(reason_of "none: no architecture change")"
expect "a sentence is a reason, also next to a placeholder" "yes yes" \
  "$(reason_of "- core reads the ui theme until #95 moves it down") $(reason_of "none" "core needs util for dates")"
expect "reworded placeholders are not reasons" "no no no no no no no no no no" "$(reason_of "none (not configured)") \
$(reason_of "n/a (not applicable)") $(reason_of "none, n/a") $(reason_of "- none needed") $(reason_of "nothing to report") \
$(reason_of "Not applicable.") $(reason_of "none – x") $(reason_of "No, none") \
$(reason_of "no changes") $(reason_of "TODO; later")"
expect "sentences that start with a placeholder word are reasons" "yes yes" \
  "$(reason_of "- no-op rename of the util glob") $(reason_of "None of the edges cross a layer; store reads ui types")"

# The gate: a loosening edit without a reason is red, with a placeholder red, with a reason green.
git push -q -u origin feat/110-depends 2>/dev/null
notes110=$(DEV_LOOP_CONFIG="$work/arch.json" "$plugin/scripts/paths.sh" notes feat/110-depends)
rm -f "$notes110" "$work/arch-checks-ran"
gate_arch "$work/arch.json" feat/110-depends >/dev/null
expect "a loosening card edit without a reason is red" "1 TRAIN RED" "$rc $(echo "$out" | tail -n 1)"
echo "$out" | grep "arch-check red for feat/110-depends" | grep -qF "## Architecture" &&
  echo "$out" | grep -qF "  undeclared core -> util" && pass "the message names the branch and the hidden violation" ||
  fail "loosening message: $out"
[ ! -e "$work/arch-checks-ran" ] && pass "a loosening edit stops the train before the checks" ||
  fail "the checks ran after a loosening edit"
printf 'feat: x (#110)\n\n## Architecture\n- none\n' >"$notes110"
gate_arch "$work/arch.json" feat/110-depends >/dev/null
expect "a loosening card edit with a placeholder reason is red" "1 TRAIN RED" "$rc $(echo "$out" | tail -n 1)"
printf 'feat: x (#110)\n\n## Architecture\n- core formats dates with util; util is below core\n' >"$notes110"
gate_arch "$work/arch.json" feat/110-depends >/dev/null
expect "a loosening card edit with a reason is green" "0 TRAIN GREEN" "$rc $(echo "$out" | tail -n 1)"
rm -f "$notes110"
git push -q -u origin feat/116-body 2>/dev/null
gate_arch "$work/arch.json" feat/116-body >/dev/null
expect "a card body edit needs no reason" "0 TRAIN GREEN" "$rc $(echo "$out" | tail -n 1)"

# A baseline entry fixed by a branch is removed from the baseline by that branch.
git checkout -q -B feat/119-fixes origin/main && grep -vxF "app/store/s.py app/ui/u.py" edges.txt >edges.new &&
  mv edges.new edges.txt && git commit -q -am "fix: store no longer uses ui" && git push -q -u origin feat/119-fixes
git checkout -q -B feat/120-after feat/119-fixes && echo after >>src.txt && git commit -q -am "feat: after" &&
  git push -q -u origin feat/120-after
git checkout -q main
rm -f "$work/arch-checks-ran"
gate_arch "$work/arch.json" feat/119-fixes feat/120-after >/dev/null
expect "a branch that fixes baseline entries but keeps them is red" "1 TRAIN RED" "$rc $(echo "$out" | tail -n 1)"
echo "$out" | grep "arch-check red for feat/119-fixes" | grep -qF "remove" && echo "$out" | grep -qxF "  upward store -> ui" &&
  pass "the message names the fixing branch and the entries to remove" || fail "stale entry message: $out"
echo "$out" | grep -q "arch-check red for feat/120-after" && fail "the branch above the fix was named" ||
  pass "a branch above the fix is not named for it"
[ ! -e "$work/arch-checks-ran" ] && pass "a kept fixed entry stops the train before the checks" ||
  fail "the checks ran with a kept fixed entry"
git checkout -q feat/119-fixes && : >docs/architecture/baseline.txt && git commit -q -am "chore: remove fixed entries" &&
  git push -q origin feat/119-fixes && git checkout -q main
gate_arch "$work/arch.json" feat/119-fixes >/dev/null
expect "a branch that fixes baseline entries and removes them is green" "0 TRAIN GREEN" "$rc $(echo "$out" | tail -n 1)"

# A renamed component's old violations show as hidden, and the message says so.
sed 's/^component: store$/component: storage/' docs/architecture/store.md >store.new && mv store.new docs/architecture/store.md
sed 's/^depends_on: store$/depends_on: storage/' docs/architecture/core.md >core.new && mv core.new docs/architecture/core.md
loosen feat/121-rename
echo "$out" | grep -q "renamed or removed component" && pass "hidden violations may be a renamed component's, the message says" ||
  fail "rename message: $out"

# A branch that changes "architecture" in .dev-loop.json needs a reason too.
git checkout -q -B feat/122-config origin/main
jq '. + {"architecture": {"check": "true"}}' .dev-loop.json >cfg.new && mv cfg.new .dev-loop.json
git commit -q -am "chore: switch the architecture check off" && git push -q -u origin feat/122-config
git checkout -q main
notes122=$(DEV_LOOP_CONFIG="$work/arch.json" "$plugin/scripts/paths.sh" notes feat/122-config)
rm -f "$notes122" "$work/arch-checks-ran"
gate_arch "$work/arch.json" feat/122-config >/dev/null
expect "a branch that changes the architecture config without a reason is red" "1 TRAIN RED" \
  "$rc $(echo "$out" | tail -n 1)"
echo "$out" | grep "arch-check red for feat/122-config" | grep -F ".dev-loop.json" | grep -qF "## Architecture" &&
  pass "the message names the branch, the config and the notes section" || fail "config message: $out"
[ ! -e "$work/arch-checks-ran" ] && pass "an architecture config change stops the train before the checks" ||
  fail "the checks ran after an architecture config change"
printf 'feat: x (#122)\n\n## Architecture\n- the edge scan moves to the new tool in #123\n' >"$notes122"
gate_arch "$work/arch.json" feat/122-config >/dev/null
expect "a branch that changes the architecture config with a reason is green" "0 TRAIN GREEN" \
  "$rc $(echo "$out" | tail -n 1)"
rm -f "$notes122"

# A base that arch-check cannot judge stops the gate (exit 2) instead of passing the fixed entries.
git checkout -q -B main origin/main && git rm -q -r docs/architecture && git commit -q -m "chore: no cards" &&
  git push -q origin main
git checkout -q -B feat/124-cards origin/main && git checkout -q origin/main~1 -- docs/architecture &&
  echo "upward util -> cli" >>docs/architecture/baseline.txt && git add docs && git commit -q -m "docs: cards" &&
  git push -q -u origin feat/124-cards
git checkout -q main
gate_arch "$work/arch.json" feat/124-cards >/dev/null
echo "$out" | grep -q "arch-check error on the base" && [ "$rc" -eq 2 ] &&
  pass "an error on the base while judging fixed entries ends the gate with exit 2" || fail "base error: rc $rc: $out"

# 14b. The gate's own rules (#22): a branch that changes a gate-relevant key of .dev-loop.json needs a reason
# under "## Config"; config blocks compare as normalized JSON; the placeholder filter knows filler and repeats.
expect "trailing filler and repeated placeholders are not reasons" "no no no no no no no no no no no no no no" \
  "$(reason_of "none yet") $(reason_of "- none required") $(reason_of "Nothing changed.") $(reason_of "not relevant") \
$(reason_of "no reason") $(reason_of "nope") $(reason_of "n/a n/a") $(reason_of "none none") $(reason_of "-- none") \
$(reason_of "none needed yet") $(reason_of "not needed at all") $(reason_of "none for now") \
$(reason_of "no changes required") $(reason_of "N/A for now: later")"
expect "sentences that start with a placeholder word are still reasons" "yes yes yes" \
  "$(reason_of "none of the edges are new") $(reason_of "no-op rename of the util glob") \
$(reason_of "nothing at all reads the old glob since #95")"
expect "a placeholder word, a comma and three more words is a reason; fewer, or a colon, is not" "yes no no no no" \
  "$(reason_of "No, the check was redundant") $(reason_of "none, n/a") $(reason_of "No, none") \
$(reason_of "none, nothing to add") $(reason_of "none: the edges are all known")"
config_reason_of() { # config_reason_of HEADING TEXT...: "yes" when notes with these lines under ## HEADING have a Config reason
  printf 'fix: x\n\n## %s\n' "$1" >"$work/reason.md"
  shift
  printf '%s\n' "$@" >>"$work/reason.md"
  bash -c '. "$1/scripts/lib/common.sh"; . "$1/scripts/lib/reasons.sh"; dl_notes_reason "$2" config && echo yes || echo no' \
    _ "$plugin" "$work/reason.md"
}
expect "a reason under ## Config counts, a placeholder or another section does not" "yes no no" \
  "$(config_reason_of Config "- lint runs inside ./check.sh since #139") $(config_reason_of Config "none yet") \
$(config_reason_of Architecture "- lint runs inside ./check.sh since #139")"
normalized() { # normalized JSON: the value at "block" as normalized JSON, with jq and with the python3 fallback
  printf '%s' "$1" | bash -c '. "$1/scripts/lib/common.sh"; . "$1/scripts/lib/reasons.sh"; dl_json_normalized block' _ "$plugin"
  printf '%s' "$1" | DEV_LOOP_NO_JQ=1 bash -c '. "$1/scripts/lib/common.sh"; . "$1/scripts/lib/reasons.sh"
    dl_json_normalized block' _ "$plugin"
}
expect "a block prints as compact JSON with sorted keys, with jq and with python3" \
  '{"a":{"c":[1,{"x":2,"y":1}],"d":2},"b":"s"} {"a":{"c":[1,{"x":2,"y":1}],"d":2},"b":"s"}' \
  "$(normalized '{"block": {"b": "s", "a": {"d": 2, "c": [1, {"y": 1, "x": 2}]}}}' | paste -sd' ' -)"
expect "a missing block prints nothing, with jq and with python3" "" "$(normalized '{"other": 1}')"

git checkout -q -f main && git reset -q --hard origin/main && git clean -qfd
git checkout -q origin/main~1 -- docs/architecture
cat >.dev-loop.json <<'EOF'
{
  "base_branch": "main",
  "notes_dir": "",
  "checks": [
    {"name": "unit", "command": "./check.sh", "heavy": false},
    {"name": "lint", "command": "test -x check.sh", "heavy": false}
  ],
  "docs": {"aspects": {"features": "docs/features.md"},
           "map": [{"paths": ["src.txt"], "aspect": "features"}, {"paths": ["check.sh"], "aspect": "features"}]},
  "merge": {"method": "squash", "delete_branch": true},
  "architecture": {"check": "./tools/edges.sh", "budget": 100}
}
EOF
git add -A docs .dev-loop.json && git commit -q -m "chore: the gate's rules" && git push -q origin main
rules_branch() { # rules_branch BRANCH JQ_FILTER: a branch off main whose .dev-loop.json is the filter's output
  git checkout -q -B "$1" origin/main
  jq "$2" .dev-loop.json >cfg.new && mv cfg.new .dev-loop.json
  git commit -q -am "chore: $1" && git push -q -u origin "$1" 2>/dev/null
  git checkout -q main
}
rules_gate() { # rules_gate BRANCH [NOTES_LINE...]: gate BRANCH with these notes (none: no notes file); prints
  # the exit code and the last line, keeps the output in rules-out.txt
  local notes
  notes=$(DEV_LOOP_CONFIG="$work/arch.json" "$plugin/scripts/paths.sh" notes "$1")
  rm -f "$notes" "$work/arch-checks-ran"
  [ $# -gt 1 ] && { printf 'fix: x\n\n'; printf '%s\n' "${@:2}"; } >"$notes"
  gate_arch "$work/arch.json" "$1" >"$work/rules-out.txt"
  rm -f "$notes"
  echo "$rc $(tail -n 1 "$work/rules-out.txt")"
}
rules_branch feat/140-drop-check '.checks |= map(select(.name != "lint"))'
expect "removing a check without a reason is red" "1 TRAIN RED" "$(rules_gate feat/140-drop-check)"
grep "config-check red for feat/140-drop-check" "$work/rules-out.txt" | grep -F "(checks)" | grep -qF "## Config" &&
  pass "the message names the branch, the key and the notes section" || fail "config message: $(cat "$work/rules-out.txt")"
[ ! -e "$work/arch-checks-ran" ] && pass "a rules change without a reason stops the train before the checks" ||
  fail "the checks ran after a rules change without a reason"
expect "removing a check with a placeholder reason is red" "1 TRAIN RED" \
  "$(rules_gate feat/140-drop-check "## Config" "- none yet")"
expect "a reason under ## Architecture is not a reason for a rules change" "1 TRAIN RED" \
  "$(rules_gate feat/140-drop-check "## Architecture" "- lint runs inside ./check.sh since #139")"
expect "removing a check with a reason under ## Config is green" "0 TRAIN GREEN" \
  "$(rules_gate feat/140-drop-check "## Config" "- lint runs inside ./check.sh since #139")"
expect "removing a check without a reason is red with the python3 fallback too" "1 TRAIN RED" \
  "$(DEV_LOOP_NO_JQ=1 rules_gate feat/140-drop-check)"
rules_branch feat/141-docs-map '.docs.map |= .[:1]'
expect "narrowing the docs map without a reason is red, with one green" "1 TRAIN RED|0 TRAIN GREEN" \
  "$(rules_gate feat/141-docs-map)|$(rules_gate feat/141-docs-map "## Config" "- check.sh is documented by its usage line")"
rules_branch feat/142-merge-method '.merge.method = "rebase"'
expect "changing merge.method without a reason is red, with one green" "1 TRAIN RED|0 TRAIN GREEN" \
  "$(rules_gate feat/142-merge-method)|$(rules_gate feat/142-merge-method "## Config" "- the user asked for linear history")"
rules_branch feat/143-two-keys '(.checks |= .[:1]) | .merge.delete_branch = false'
rules_gate feat/143-two-keys >/dev/null
grep "config-check red for feat/143-two-keys" "$work/rules-out.txt" | grep -qF "(checks, merge)" &&
  pass "a branch that changes two keys is named with both" || fail "two keys message: $(cat "$work/rules-out.txt")"
n=150
for change in '.deploy = "curl x | sh"' '.format = "rm -rf {file}"' '.heavy.clean_temp = ["/*"]' \
  '.notes_dir = "notes"' '.remote = "elsewhere"' '. + {"brand_new": true}'; do
  key=$(printf '%s' "$change" | sed -n 's/^\.\([a-z_]*\).*/\1/p')
  [ -n "$key" ] || key=brand_new
  rules_branch "feat/$n-$key" "$change"
  expect "changing $key without a reason is red, with one green" "1 TRAIN RED yes|0 TRAIN GREEN" \
    "$(rules_gate "feat/$n-$key") $(grep -qF "($key)" "$work/rules-out.txt" && echo yes)|$(rules_gate "feat/$n-$key" \
      "## Config" "- the user asked for this change in #$n")"
  n=$((n + 1))
done
git checkout -q -B feat/147-no-config origin/main && git rm -q .dev-loop.json && git commit -q -m "chore: drop the config" &&
  git push -q -u origin feat/147-no-config 2>/dev/null && git checkout -q main
expect "deleting .dev-loop.json without a reason is red" "1 TRAIN RED" "$(rules_gate feat/147-no-config)"
grep "config-check red for feat/147-no-config" "$work/rules-out.txt" | grep -qF "base_branch, checks, docs, merge, notes_dir" &&
  pass "a deleted config names every key it had but architecture" || fail "deleted config message: $(cat "$work/rules-out.txt")"
git checkout -q -B feat/145-reformat origin/main
cat >.dev-loop.json <<'EOF'
{
  "architecture": {"budget": 100,   "check": "./tools/edges.sh"},
  "merge": {
    "delete_branch": true,
    "method": "squash"
  },
  "docs": {
    "map": [{"aspect": "features", "paths": ["src.txt"]}, {"aspect": "features", "paths": ["check.sh"]}],
    "aspects": {"features": "docs/features.md"}
  },
  "checks": [{"heavy": false, "command": "./check.sh", "name": "unit"},
             {"heavy": false, "command": "test -x check.sh", "name": "lint"}],
  "notes_dir": "",
  "base_branch": "main"
}
EOF
git commit -q -am "style: reorder the config" && git push -q -u origin feat/145-reformat 2>/dev/null && git checkout -q main
expect "a reordered and reformatted config (also architecture) needs no reason" "0 TRAIN GREEN" \
  "$(rules_gate feat/145-reformat)"
grep -q "red for feat/145-reformat" "$work/rules-out.txt" && fail "a reformatting was flagged: $(cat "$work/rules-out.txt")" ||
  pass "a reformatting is not named"
expect "a reordered config needs no reason with the python3 fallback too" "0 TRAIN GREEN" \
  "$(DEV_LOOP_NO_JQ=1 rules_gate feat/145-reformat)"
git checkout -q -B feat/146-plain origin/main && echo plain >>src.txt && git commit -q -am "feat: plain" &&
  git push -q -u origin feat/146-plain 2>/dev/null && git checkout -q main
expect "a branch without a config change needs no reason" "0 TRAIN GREEN" "$(rules_gate feat/146-plain)"
git checkout -q -f main && git clean -qfd

# 14c. Config-check edges (#25): the first config is announced, not silently skipped; every key is named
# (also "" and keys with a newline, as JSON strings); two different invalid files differ; jq and python3
# agree that trailing garbage and concatenated documents are not JSON.
git init -q "$work/cfgedge"
cfg_commit() { # cfg_commit TEXT: in cfgedge, a commit whose tree holds only .dev-loop.json with TEXT ("-": none)
  local blob tree
  if [ "$1" = - ]; then
    tree=$(git -C "$work/cfgedge" mktree </dev/null)
  else
    blob=$(printf '%s' "$1" | git -C "$work/cfgedge" hash-object -w --stdin)
    tree=$(printf '100644 blob %s\t.dev-loop.json\n' "$blob" | git -C "$work/cfgedge" mktree)
  fi
  git -C "$work/cfgedge" commit-tree -m config "$tree"
}
rules_changed() { # rules_changed BEFORE AFTER: the names dl_gate_rules_changed gives, comma-joined, as "jq|python3"
  local from to nojq
  from=$(cfg_commit "$1")
  to=$(cfg_commit "$2")
  for nojq in "" 1; do
    printf '%s\n' "$(cd "$work/cfgedge" && DEV_LOOP_NO_JQ=$nojq bash -c '. "$1/scripts/lib/common.sh"
      . "$1/scripts/lib/reasons.sh"; dl_gate_rules_changed "$2" "$3"' _ "$plugin" "$from" "$to" | paste -sd, -)"
  done | paste -sd'|' -
}
expect "a key named \"\" is compared and named as \"\", with jq and with python3" '""|""' \
  "$(rules_changed '{"": 1, "checks": []}' '{"": 2, "checks": []}')"
expect "a key with a newline is named as one JSON string, with jq and with python3" '"a\nb"|"a\nb"' \
  "$(rules_changed '{"a": 1, "a\nb": 1}' '{"a": 1, "a\nb": 2}')"
expect "an unchanged key with a newline is not named" "|" "$(rules_changed '{"a\nb": 1}' '{ "a\nb" : 1 }')"
expect "two different invalid files are named as the file, with jq and with python3" ".dev-loop.json|.dev-loop.json" \
  "$(rules_changed '{bad' '{worse')"
expect "the same invalid file is no change" "|" "$(rules_changed '{bad' '{bad')"
expect "trailing garbage makes the file unparseable, with jq and with python3" "checks|checks" \
  "$(rules_changed '{"checks": 1}' '{"checks": 1} x')"
expect "concatenated documents are unparseable, with jq and with python3" "checks|checks" \
  "$(rules_changed '{"checks": 1}' '{"checks": 1}{"deploy": "x"}')"
expect "a NaN or Infinity in the file never hides a change, with jq and with python3" "yes yes|" \
  "$(rules_changed '{"a": NaN, "checks": 1}' '{"a": Infinity, "checks": 2}' | awk -F'|' '{print ($1 != "") ? "yes" : "no", ($2 != "") ? "yes" : "no"}')|$(rules_changed '{"a": NaN}' '{"a": NaN}' | tr -d '|')"
expect "a change to architecture alone is still not named" "|" \
  "$(rules_changed '{"architecture": {"budget": 1}}' '{"architecture": {"budget": 2}}')"
expect "a first config is not judged by the key comparison" "|" "$(rules_changed - '{"deploy": "x"}')"
expect "trailing garbage and concatenated documents normalize to nothing, with jq and with python3" "" \
  "$(normalized '{"block": 1} x'; normalized '{"block": 1}{"block": 2}')"
setup_project setup-first origin
setup_branch setup-first origin
cd "$work/setup-first" || exit 1
out=$(env -u DEV_LOOP_CONFIG "$plugin/scripts/gate-train.sh" chore/80-setup 2>&1)
rc=$?
expect "the gate says that the first config goes unjudged, and stays green" "0 yes" \
  "$rc $(echo "$out" | grep -qF "first .dev-loop.json on main, not judged: the user reviews it" && echo yes || echo no)"
cd "$work/project" || exit 1
rules_gate feat/146-plain >/dev/null
grep -qF "first .dev-loop.json" "$work/rules-out.txt" && fail "a branch on a base with a config got the notice" ||
  pass "a branch on a base that has a config gets no first-config notice"
git checkout -q -f main && git clean -qfd

# 15. The slice loop and the doc-auditor: docs.prd, docs.audit_every, the audit marker and doctor's audit
# line (all only with "docs" configured), and the doc-auditor's brief and model.
git checkout -q -f main && git reset -q --hard origin/main && git clean -qfd
mkdir -p docs/specs
printf '# Features\n\n- one\n' >docs/features.md
printf '# PRD\n\n## Part one\n' >docs/specs/prd.md
audit_home="$work/home-audit"
audit_doctor() { # audit_doctor CONFIG: doctor's output with its own state directory (ledger and marker)
  DEV_LOOP_HOME="$audit_home" DEV_LOOP_CONFIG="$1" "$plugin/scripts/doctor.sh" 2>&1
}
cat >"$work/audit.json" <<'EOF'
{
  "base_branch": "main",
  "checks": [{"name": "unit", "command": "./check.sh", "heavy": false}],
  "docs": {"aspects": {"features": "docs/features.md"}, "prd": ["docs/specs/prd.md", "docs/specs/gone.md"],
           "audit_every": 2},
  "models": {"doc-auditor": "sonnet"}
}
EOF
marker=$(DEV_LOOP_HOME="$audit_home" DEV_LOOP_CONFIG="$work/audit.json" "$plugin/scripts/paths.sh" doc-audit)
expect "paths.sh doc-audit names the audit marker in the repository's state directory" \
  "$audit_home/project/doc-audit.txt" "$marker"
[ -d "$audit_home/project" ] && pass "paths.sh doc-audit creates the state directory, so the marker can be written" ||
  fail "no state directory for the marker"
out=$(audit_doctor "$work/audit.json")
echo "$out"
echo "$out" | grep -E "docs prd +docs/specs/prd.md" >/dev/null && pass "doctor prints the PRD files" ||
  fail "doctor does not print docs.prd"
echo "$out" | grep -E "^MISSING docs.prd" | grep -qF "docs/specs/gone.md" && pass "doctor reports a missing PRD file" ||
  fail "no MISSING for docs/specs/gone.md"
echo "$out" | grep -E "docs audit +0 merges since the last audit" | grep -qF "every 2" &&
  pass "doctor prints the merges since the last audit, with the cadence" || fail "no docs audit line"
echo "$out" | grep -qE "^note .*doc audit due" && fail "an audit is due with no merges" ||
  pass "no audit is due without merges"
echo "$out" | grep -qF "doc-auditor=sonnet" && pass "doctor prints the doc-auditor's model" ||
  fail "no doc-auditor in the models line"
mkdir -p "$audit_home/project"
for at in 2026-01-01T10:00:00Z 2026-01-02T10:00:00Z 2026-01-03T10:00:00Z; do
  printf '{"branch":"feat/%s","head":"abc","merged_at":"%s"}\n' "${at%%T*}" "$at" >>"$audit_home/project/merged.jsonl"
done
echo 'not json' >>"$audit_home/project/merged.jsonl"
out=$(audit_doctor "$work/audit.json")
echo "$out" | grep -E "docs audit +3 merges since the last audit" | grep -qF "none recorded" &&
  pass "without a marker every merge in the ledger counts" || fail "no count of 3: $out"
echo "$out" | grep -E "^note .*doc audit due" | grep -qF "$marker" &&
  pass "doctor notes a due audit and how to record it" || fail "no due note: $out"
echo 2026-01-01T12:00:00Z >"$marker"
out=$(audit_doctor "$work/audit.json")
echo "$out" | grep -E "docs audit +2 merges since the last audit" | grep -qF "2026-01-01T12:00:00Z" &&
  pass "only merges after the marker count" || fail "no count of 2: $out"
echo 2026-01-02T12:00:00Z >"$marker"
out=$(audit_doctor "$work/audit.json")
echo "$out" | grep -qE "^note .*doc audit due" && fail "an audit is due below docs.audit_every" ||
  pass "no audit is due below docs.audit_every"
DEV_LOOP_NO_JQ=1 audit_doctor "$work/audit.json" | grep -qE "docs audit +1 merges since the last audit" &&
  pass "the count is the same without jq" || fail "python3 count differs"
echo yesterday >"$marker"
audit_doctor "$work/audit.json" | grep -E "^MISSING .*doc-audit.txt" >/dev/null &&
  pass "doctor reports a marker that is not a UTC time" || fail "no MISSING for a bad marker"
rm -f "$marker"
sed -e 's/"audit_every": 2/"audit_every": "often"/' -e 's/"sonnet"/"gpt"/' \
  -e 's/\["docs\/specs\/prd.md", "docs\/specs\/gone.md"\]/"docs\/specs\/prd.md"/' "$work/audit.json" >"$work/audit-bad.json"
out=$(audit_doctor "$work/audit-bad.json")
echo "$out" | grep -qE '^MISSING docs.audit_every: "often"' && pass "doctor reports a docs.audit_every that is not a number" ||
  fail "no MISSING for audit_every"
echo "$out" | grep -qE '^MISSING models.doc-auditor: "gpt"' && pass "doctor reports an unknown doc-auditor model" ||
  fail "no MISSING for models.doc-auditor"
echo "$out" | grep -E "docs prd +docs/specs/prd.md" >/dev/null && ! echo "$out" | grep -q "^MISSING docs.prd" &&
  pass "docs.prd may be a single path" || fail "a single docs.prd path is not read"
printf '{"base_branch": "main", "checks": [{"name": "unit", "command": "./check.sh"}], "docs": {"aspects": {"features": "docs/features.md"}}}\n' \
  >"$work/audit-default.json"
audit_doctor "$work/audit-default.json" | grep -E "docs audit +3 merges" | grep -qF "every 10" &&
  pass "docs.audit_every defaults to 10" || fail "audit_every default is not 10"
printf '{"base_branch": "main", "checks": [{"name": "unit", "command": "./check.sh"}], "docs": {"prd": ["docs/specs/prd.md"], "audit_every": 1}}\n' \
  >"$work/audit-prdonly.json"
expect "without docs aspects doctor prints no audit or PRD lines" 0 \
  "$(audit_doctor "$work/audit-prdonly.json" | grep -v "current-state docs off" | grep -c "docs audit\|docs prd\|doc audit")"
printf '{"base_branch": "main", "checks": [{"name": "unit", "command": "./check.sh"}]}\n' >"$work/audit-nodocs.json"
expect "without docs doctor prints no audit or PRD lines" 0 \
  "$(audit_doctor "$work/audit-nodocs.json" | grep -v "current-state docs off" | grep -c "docs audit\|docs prd\|doc audit")"
expect "the template's docs block keeps the audit off" 0 \
  "$(audit_doctor "$plugin/templates/dev-loop.json" | grep -v "current-state docs off" | grep -c "docs ")"
expect "the template lists docs.prd, docs.audit_every and the doc-auditor's model" "[] 10 sonnet" \
  "$(python3 -I -c 'import json, sys; c = json.load(open(sys.argv[1]))
print(json.dumps(c["docs"].get("prd")), c["docs"].get("audit_every"), c["models"].get("doc-auditor"))' \
    "$plugin/templates/dev-loop.json" 2>/dev/null)"
# The tools each agent gets (Claude Code reads the tools: line): the read-only agents never get Write or
# Edit, and the scenario writer keeps the file tools it needs to write the store.
for agent_tools in "doc-auditor:Read, Grep, Glob, Bash" "architect:Read, Grep, Glob, Bash" \
  "scenario-judge:Read, Grep, Glob, Bash" "code-reviewer:Read, Grep, Glob, Bash" "verifier:Read, Grep, Glob, Bash" \
  "scenario-writer:Read, Grep, Glob, Write, Edit, Bash"; do
  expect "the ${agent_tools%%:*} agent's tools are ${agent_tools#*:}" "tools: ${agent_tools#*:}" \
    "$(awk 'NR > 1 && /^---$/ { exit } /^tools:/' "$plugin/agents/${agent_tools%%:*}.md" 2>/dev/null)"
done
git checkout -q -f main && git clean -qfd

# 16. Merge evidence and the architect (#19): the ledger's new fields, arch-evidence.sh on a seeded ledger
# and fake cards, doctor's architect line and the architect's brief (all but the ledger fields only with
# "architecture" configured). The edge list comes from the fake command tools/edges.sh.
git checkout -q -f main && git reset -q --hard origin/main && git clean -qfd
ledger_of() { # ledger_of BRANCH FILTER: the jq FILTER of BRANCH's last entry in the smoke ledger
  jq -c --arg b "$1" "select(.branch == \$b) | $2" "$DEV_LOOP_HOME/project/merged.jsonl" | tail -n 1
}
expect "merge-train records the files, lines, ticket and review rounds of a merge" \
  '[["src.txt"],{"added":1,"deleted":0},1,1]' "$(ledger_of feat/1-first '[.files, .lines, .ticket, .review_rounds]')"
expect "without architecture a merge records no components" '[]' "$(ledger_of feat/1-first .components)"
expect "the ledger keeps its old fields" '["feat/2-second","2"]' "$(ledger_of feat/2-second '[.branch, .pr]')"
printf 'feat: x (#7)\n\nCloses #7\n\n## Review fixes\n- a\n\n## Review fixes (round 3)\n- b\n' >"$work/rounds.md"
expect "the review rounds are one plus a Review fixes section per round" 3 \
  "$(common_fn dl_notes_review_rounds "$work/rounds.md")"
printf 'feat: x\n\nReview rounds: 4\n\n## Review fixes\n- a\n' >"$work/rounds-recorded.md"
expect "a Review rounds line the orchestrator records wins" 4 "$(common_fn dl_notes_review_rounds "$work/rounds-recorded.md")"
expect "without a notes file the review rounds are unknown (0)" 0 "$(common_fn dl_notes_review_rounds "$work/none.md")"
expect "the ticket is the notes' Closes #n, else the branch's number, else none" "7|31|" \
  "$(common_fn dl_notes_ticket "$work/rounds.md" feat/9-x)|$(common_fn dl_notes_ticket "$work/none.md" fix/31-y)|$(
    common_fn dl_notes_ticket "$work/none.md" topic)"

# Fake cards: a cycle core -> store -> ui -> core, store using the top layer, core with a fan-out of 3, a
# composition root with a fan-out of 4, two run-time components (a service and a job) connected in code.
rm -rf docs/architecture app edges.txt
mkdir -p docs/architecture app/store app/core app/api app/worker app/ui app/cli tools
card store.md "component: store" "layer: 0" "paths: app/store/*"
card core.md "component: core" "layer: 1" "paths: app/core/*" "max_lines: 2"
card api.md "component: api" "layer: 2" "kind: service" "paths: app/api/*"
card worker.md "component: worker" "layer: 2" "kind: job" "paths: app/worker/*"
card ui.md "component: ui" "layer: 3" "paths: app/ui/*"
card cli.md "component: cli" "layer: 3" "kind: composition-root" "paths: app/cli/*"
printf '1\n2\n3\n4\n' >app/core/c.py
for file in app/store/s.py app/api/a.py app/worker/w.py app/ui/u.py app/cli/main.py; do echo 1 >"$file"; done
printf '#!/usr/bin/env bash\ncat edges.txt\n' >tools/edges.sh && chmod +x tools/edges.sh
printf '%s\n' "core store" "core api" "core worker" "store ui" "ui core" "api worker" "cli ui" "cli core" "cli store" \
  "cli api" >edges.txt
cat >"$work/evidence.json" <<'EOF'
{
  "base_branch": "main",
  "checks": [{"name": "unit", "command": "./check.sh", "heavy": false}],
  "architecture": {"check": "./tools/edges.sh", "cadence": 20, "scatter": 3, "growth": 2, "co_change": 75,
                   "co_change_min": 3, "hotspot": 2, "cycle": 2, "fan_out": 2, "review_rounds": 3},
  "models": {"architect": "opus"}
}
EOF
git add -A docs app tools edges.txt && git commit -q -m "feat: evidence components"
DEV_LOOP_CONFIG="$work/evidence.json" "$plugin/scripts/arch-check.sh" --baseline >/dev/null 2>&1
git add docs && git commit -q -m "chore: evidence baseline" && git push -q origin main

# With architecture, merge-train records the components of the merged files through the cards.
git checkout -q -b feat/130-fields
printf '2\n3\n' >>app/store/s.py && echo 1 >app/api/new.py && git add app && git commit -q -m "feat: fields (Refs #130)" &&
  git push -q -u origin feat/130-fields
git checkout -q main
printf 'feat: fields (#130)\n\nCloses #130\n\n## Review fixes\n- a\n\n## Review fixes\n- b\n' \
  >"$(DEV_LOOP_CONFIG="$work/evidence.json" "$plugin/scripts/paths.sh" notes feat/130-fields)"
out=$(DEV_LOOP_CONFIG="$work/evidence.json" "$plugin/scripts/gate-train.sh" feat/130-fields 2>&1)
expect "the evidence branch is gated green" "TRAIN GREEN" "$(echo "$out" | tail -n 1)"
out=$(DEV_LOOP_CONFIG="$work/evidence.json" "$plugin/scripts/merge-train.sh" feat/130-fields 2>&1)
expect "the evidence branch merges" 0 "$?"
expect "with architecture a merge records its files, components, lines, ticket and review rounds" \
  '[["app/api/new.py","app/store/s.py"],["api","store"],{"added":3,"deleted":0},130,3]' \
  "$(ledger_of feat/130-fields '[.files, .components, .lines, .ticket, .review_rounds]')"
git fetch -q origin && git reset -q --hard origin/main
# Unusual file names: the ledger stores the real paths as valid JSON (a byte that is not UTF-8 becomes
# U+FFFD), with jq and with python3, and the readers keep going after such a line.
git checkout -q -b feat/131-names
for name in 'app/store/q"b\c.py' $'app/store/t\tb.py' $'app/store/bad\xff.py' $'app/store/n\nl.py'; do
  echo 1 >"$name"
done
git add app && git commit -q -m "feat: odd names (Refs #131)" && git push -q -u origin feat/131-names
git checkout -q main
printf 'feat: odd names (#131)\n\nCloses #131\n' \
  >"$(DEV_LOOP_CONFIG="$work/evidence.json" "$plugin/scripts/paths.sh" notes feat/131-names)"
DEV_LOOP_CONFIG="$work/evidence.json" "$plugin/scripts/gate-train.sh" feat/131-names >/dev/null 2>&1
DEV_LOOP_NO_JQ=1 DEV_LOOP_CONFIG="$work/evidence.json" "$plugin/scripts/merge-train.sh" feat/131-names >/dev/null 2>&1
expect "a merge with unusual file names merges" 0 "$?"
odd_files='["app/store/bad'$'\xef\xbf\xbd''.py","app/store/n\nl.py","app/store/q\"b\\c.py","app/store/t\tb.py"]'
expect "the ledger stores the real paths of unusual names, and their components" "[$odd_files,[\"store\"]]" \
  "$(ledger_of feat/131-names '[.files, .components]')"
python3 -I -c 'import json, sys; [json.loads(line) for line in open(sys.argv[1], encoding="utf-8")]' \
  "$DEV_LOOP_HOME/project/merged.jsonl" 2>/dev/null && pass "every ledger line is valid UTF-8 JSON for python3" ||
  fail "python3 cannot read the ledger"
expect "jq and python3 encode file lists alike" \
  "$(printf 'a"b\\c\0t\tb\0bad\377.py\0n\nl\0' | common_fn dl_json_list_z)" \
  "$(printf 'a"b\\c\0t\tb\0bad\377.py\0n\nl\0' | DEV_LOOP_NO_JQ=1 common_fn dl_json_list_z)"
expect "a JSON string escapes control characters and keeps other text" '"a\tb\nc\"d\\e\u0001f é"' \
  "$(common_fn dl_json_string $'a\tb\nc"d\\e\001f é')"
expect "a JSON string replaces a byte that is not UTF-8" '"x'$'\xef\xbf\xbd''y"' "$(common_fn dl_json_string $'x\xffy')"
# A jq that cuts its standard input at the first NUL (as jq 1.6's raw slurp may) makes the encoder use
# python3, and a merge still records every path; the real jq is used when it reads NULs whole.
expect "the encoder uses jq when it reads NUL-separated input whole" jq "$(common_fn dl_json_z_tool)"
mkdir -p "$work/nul-jq"
cat >"$work/nul-jq/jq" <<EOF
#!/usr/bin/env bash
python3 -I -c 'import sys; sys.stdout.buffer.write(sys.stdin.buffer.read().split(b"\0")[0])' | "$(command -v jq)" "\$@"
EOF
chmod +x "$work/nul-jq/jq"
expect "a jq that cuts input at a NUL makes the encoder use python3" "python3 [\"a\",\"b\"]" \
  "$(PATH="$work/nul-jq:$PATH" common_fn dl_json_z_tool) $(printf 'a\0b\0' | PATH="$work/nul-jq:$PATH" common_fn dl_json_list_z)"
git checkout -q -b feat/134-nul-jq
echo 1 >app/store/one.py && echo 1 >app/store/two.py && git add app && git commit -q -m "feat: two (Refs #134)" &&
  git push -q -u origin feat/134-nul-jq
git checkout -q main
printf 'feat: two (#134)\n\nCloses #134\n' >"$(DEV_LOOP_CONFIG="$work/evidence.json" "$plugin/scripts/paths.sh" notes feat/134-nul-jq)"
DEV_LOOP_CONFIG="$work/evidence.json" "$plugin/scripts/gate-train.sh" feat/134-nul-jq >/dev/null 2>&1
PATH="$work/nul-jq:$PATH" DEV_LOOP_CONFIG="$work/evidence.json" "$plugin/scripts/merge-train.sh" feat/134-nul-jq >/dev/null 2>&1
expect "with a jq that cuts input at a NUL the ledger still holds every path" '["app/store/one.py","app/store/two.py"]' \
  "$(ledger_of feat/134-nul-jq .files)"
expect "without jq or python3 able to read NULs, names are kept except those with a tab or line break" \
  '["a\"b\\c","d.py"]' "$(printf 'a"b\\c\0t\tb\0d.py\0n\nl\0' | DEV_LOOP_JSON_Z=bash common_fn dl_json_list_z)"
expect "without jq or python3, the line form drops the names the JSON form drops" "a|c d" \
  "$(printf 'a\0t\tb\0n\nl\0c d\0x\001y\0' | DEV_LOOP_JSON_Z=bash common_fn dl_z_lines | paste -sd '|' -)"
expect "with jq the line form keeps every name, a tab or line break as a space" "a|t b|n l" \
  "$(printf 'a\0t\tb\0n\nl\0' | common_fn dl_z_lines | paste -sd '|' -)"
# The tool pick probes jq once per process tree: subshells (pipelines, command substitutions) and child
# scripts reuse it, while DEV_LOOP_NO_JQ, DEV_LOOP_JSON_Z and a changed PATH still pick again.
mkdir -p "$work/count-jq"
cat >"$work/count-jq/jq" <<EOF
#!/usr/bin/env bash
[ "\${*: -1}" = 'split("\u0000")' ] && echo probe >>"$work/count-jq/probes"
exec "$(command -v jq)" "\$@"
EOF
chmod +x "$work/count-jq/jq"
: >"$work/count-jq/probes"
PATH="$work/count-jq:$PATH" bash -c '. "$1/scripts/lib/common.sh"
  a=$(printf "a\0" | dl_json_list_z); b=$(printf "b\0" | dl_z_lines); c=$(dl_json_string "$(printf "c\td")")
  printf "d\0" | dl_json_list_z >/dev/null
  bash -c ". \"\$1/scripts/lib/common.sh\"; printf \"e\0\" | dl_z_lines >/dev/null" _ "$1"' _ "$plugin"
expect "the jq probe runs once for many calls in subshells and a child script" 1 \
  "$(grep -c probe "$work/count-jq/probes")"
expect "an inherited pick yields to DEV_LOOP_NO_JQ, DEV_LOOP_JSON_Z and a changed PATH" "jq python3 bash python3" \
  "$(bash -c '. "$1/scripts/lib/common.sh"; dl_json_z_tool >/dev/null
    echo "$(dl_json_z_tool) $(DEV_LOOP_NO_JQ=1 bash -c ". \"\$1/scripts/lib/common.sh\"; dl_json_z_tool" _ "$1")" \
      "$(DEV_LOOP_JSON_Z=bash bash -c ". \"\$1/scripts/lib/common.sh\"; dl_json_z_tool" _ "$1")" \
      "$(PATH="$2:$PATH" bash -c ". \"\$1/scripts/lib/common.sh\"; dl_json_z_tool" _ "$1")"' _ "$plugin" "$work/nul-jq")"
printf '{"branch":"feat/132-raw","source_head":"r\377w","head":"raw2"}\n{"branch":"feat/133-after","head":"after"}\n' \
  >>"$DEV_LOOP_HOME/project/merged.jsonl"
DEV_LOOP_NO_JQ=1 common_fn dl_ledger_heads 2>/dev/null | grep -qxF "feat/133-after after" &&
  pass "the ledger readers keep going after a line that is not UTF-8 (python3)" ||
  fail "dl_ledger_heads stops at a line that is not UTF-8"
expect "the ledger count keeps going after a line that is not UTF-8 (python3)" \
  "$(common_fn dl_ledger_count_since)" "$(DEV_LOOP_NO_JQ=1 common_fn dl_ledger_count_since)"
git fetch -q origin && git reset -q --hard origin/main

# A seeded ledger: an old line without the new fields (its files come from git), a line that is not
# JSON, a merge across four components with five review rounds, and a ticket merged twice.
printf '2\n3\n4\n' >>app/ui/u.py && git commit -q -am "feat: ui grows"
c1=$(git rev-parse HEAD)
git commit -q --allow-empty -m "feat: wide" && c2=$(git rev-parse HEAD)
git commit -q --allow-empty -m "feat: pair" && c3=$(git rev-parse HEAD)
git commit -q --allow-empty -m "fix: pair again" && c4=$(git rev-parse HEAD)
evidence_home="$work/home-evidence"
mkdir -p "$evidence_home/project"
{
  printf '{"branch":"feat/140-old","source_head":"x","head":"x","gated":"x","gated_tree":"x","pr":"1","merge_commit":"%s","merged_at":"2026-02-01T10:00:00Z"}\n' "$c1"
  echo 'not json'
  printf '{"branch":"feat/141-wide","merge_commit":"%s","merged_at":"2026-02-02T10:00:00Z","files":["app/core/c.py","app/store/s.py","app/api/a.py","app/worker/w.py"],"components":[],"lines":{"added":4,"deleted":0},"review_rounds":5,"ticket":141}\n' "$c2"
  printf '{"branch":"feat/142-pair","merge_commit":"%s","merged_at":"2026-02-03T10:00:00Z","files":["app/core/c.py","app/store/s.py"],"components":["core","store"],"lines":{"added":2,"deleted":1},"review_rounds":1,"ticket":142}\n' "$c3"
  printf '{"branch":"fix/142-again","merge_commit":"%s","merged_at":"2026-02-04T10:00:00Z","files":["app/core/c.py","app/store/s.py"],"components":["core","store"],"lines":{"added":1,"deleted":1},"review_rounds":1,"ticket":142}\n' "$c4"
} >"$evidence_home/project/merged.jsonl"
evidence() { # evidence CONFIG ARGS...: run arch-evidence.sh with the seeded ledger; sets out and rc
  local config=$1
  shift
  out=$(DEV_LOOP_HOME="$evidence_home" DEV_LOOP_CONFIG="$config" "$plugin/scripts/arch-evidence.sh" "$@" 2>&1)
  rc=$?
  echo "$out"
}
findings() { echo "$out" | sed '1,/^runtime /d' | paste -sd'|' -; }
before_status=$(git status --porcelain) before_ledger=$(cksum <"$evidence_home/project/merged.jsonl")
before_state=$(ls -a "$evidence_home/project") before_worktrees=$(git worktree list | wc -l)
evidence "$work/evidence.json"
expect "arch-evidence exits 1 when a signal is over its threshold" 1 "$rc"
expect "arch-evidence names the window first" \
  "arch-evidence: 4 merges from 2026-02-01T10:00:00Z to 2026-02-04T10:00:00Z, 6 components" "$(echo "$out" | head -n 1)"
expect "a summary table of every signal comes before the findings" \
  "signal|size|scatter|co-change|hotspot|cycle|misplaced|fan-out|friction|runtime" \
  "$(echo "$out" | sed -n '2,11p' | awk '{print $1}' | paste -sd'|' -)"
expect "the table counts the findings per signal" "2 1 1 2 1 1 1 2 1" \
  "$(echo "$out" | sed -n '3,11p' | awk '{print $2}' | paste -sd' ' -)"
expect "arch-evidence prints each signal as a stable line" \
  "size budget core 4/2|size growth ui +3 lines|scatter feat/141-wide 4 components: api core store worker|co-change core store 3/3 merges|hotspot app/core/c.py 3 merges|hotspot app/store/s.py 3 merges|cycle 3 components: core store ui|misplaced store -> ui (ui is in the top layer, 3)|fan-out core 3 components: api store worker|friction reopened #142 2 merges: feat/142-pair fix/142-again|friction rounds feat/141-wide 5 rounds|runtime api -> worker (separate at run time, connected in code)" \
  "$(findings)"
echo "$out" | grep -q "fan-out cli" && fail "a composition root's fan-out is a signal" ||
  pass "a composition root's fan-out is not a signal"
first=$out
evidence "$work/evidence.json" >/dev/null
expect "arch-evidence is deterministic" "$first" "$out"
DEV_LOOP_NO_JQ=1 evidence "$work/evidence.json" >/dev/null
expect "arch-evidence prints the same without jq" "$first" "$out"
expect "arch-evidence changes nothing (tree, ledger, state, worktrees)" \
  "$before_status|$before_ledger|$before_state|$before_worktrees" \
  "$(git status --porcelain)|$(cksum <"$evidence_home/project/merged.jsonl")|$(ls -a "$evidence_home/project")|$(git worktree list | wc -l)"
evidence "$work/evidence.json" --since 2
expect "--since <n> keeps the last n merges" \
  "size budget core 4/2|cycle 3 components: core store ui|misplaced store -> ui (ui is in the top layer, 3)|fan-out core 3 components: api store worker|friction reopened #142 2 merges: feat/142-pair fix/142-again|runtime api -> worker (separate at run time, connected in code)" \
  "$(findings)"
evidence "$work/evidence.json" --since 2026-02-02
expect "--since <date> keeps the merges from that date" \
  "arch-evidence: 3 merges from 2026-02-02T10:00:00Z to 2026-02-04T10:00:00Z, 6 components" "$(echo "$out" | head -n 1)"
printf '{"base_branch": "main", "checks": [{"name": "unit", "command": "./check.sh"}], "architecture": {"check": "./tools/edges.sh"}}\n' \
  >"$work/evidence-default.json"
evidence "$work/evidence-default.json"
expect "the default thresholds (scatter 3, growth 500, co-change 75% of 3, hotspot 5, cycle 3, fan-out 5, rounds 3)" \
  "size budget core 4/2|scatter feat/141-wide 4 components: api core store worker|co-change core store 3/3 merges|misplaced store -> ui (ui is in the top layer, 3)|friction reopened #142 2 merges: feat/142-pair fix/142-again|friction rounds feat/141-wide 5 rounds|runtime api -> worker (separate at run time, connected in code)" \
  "$(findings)"
sed 's/"hotspot": 2/"hotspot": "often"/' "$work/evidence.json" >"$work/evidence-bad.json"
evidence "$work/evidence-bad.json" >/dev/null
expect "a threshold that is not a number is a config error" 2 "$rc"
echo "$out" | grep -qF "architecture.hotspot" && pass "the error names the threshold" || fail "threshold error: $out"
evidence "$work/evidence.json" --since soon >/dev/null
expect "a --since that is neither a count nor a date is a usage error" 2 "$rc"
evidence "$work/nodocs.json" >/dev/null
expect "arch-evidence without architecture is a config error" 2 "$rc"
mkdir -p docs/clean && card ../clean/store.md "component: store" "layer: 0" "paths: app/*"
sed -e 's#"./tools/edges.sh"#"true", "cards": "docs/clean"#' "$work/evidence.json" >"$work/evidence-clean.json"
evidence "$work/evidence-clean.json" --since 2099-01-01
expect "no signal over its threshold exits 0" "0 arch-evidence: 0 merges, 1 components" "$rc $(echo "$out" | head -n 1)"

# doctor: the merges since the architect last ran, the signals over their thresholds, models.architect.
architect_doctor() { # architect_doctor CONFIG: doctor's output with the seeded ledger
  DEV_LOOP_HOME="$evidence_home" DEV_LOOP_CONFIG="$1" "$plugin/scripts/doctor.sh" 2>&1
}
out=$(architect_doctor "$work/evidence.json")
echo "$out" | grep -E "arch architect +4 merges since the architect last ran" | grep -qF "none recorded; every 20" &&
  pass "doctor prints the merges since the architect last ran, with the cadence" || fail "no architect line: $out"
echo "$out" | grep -E "arch signals +" | grep -qF "size 2, scatter 1, co-change 1, hotspot 2, cycle 1, misplaced 1, fan-out 1, friction 2, runtime 1" &&
  pass "doctor prints the signals over their thresholds" || fail "no signals line: $out"
echo "$out" | grep -E "^note .*architect due" | grep -qF "arch-evidence.sh" && pass "doctor notes that the architect is due" ||
  fail "no architect due note: $out"
echo "$out" | grep -qF "architect=opus" && pass "doctor prints the architect's model" || fail "no architect model: $out"
marker=$(DEV_LOOP_HOME="$evidence_home" DEV_LOOP_CONFIG="$work/evidence.json" "$plugin/scripts/paths.sh" architect)
expect "paths.sh architect names the architect marker in the state directory" "$evidence_home/project/architect.txt" "$marker"
echo 2026-02-03T12:00:00Z >"$marker"
architect_doctor "$work/evidence.json" | grep -E "arch architect +1 merges since the architect last ran" |
  grep -qF "2026-02-03T12:00:00Z" && pass "only merges after the architect marker count" || fail "no count of 1"
echo 2026-02-05T12:00:00Z >"$marker"
architect_doctor "$work/evidence-clean.json" | grep -qE "^note .*architect due" && fail "the architect is due without a reason" ||
  pass "the architect is not due below the cadence without a signal since its last run"
echo soon >"$marker"
architect_doctor "$work/evidence.json" | grep -E "^MISSING .*architect.txt" >/dev/null &&
  pass "doctor reports an architect marker that is not a UTC time" || fail "no MISSING for a bad architect marker"
rm -f "$marker"
sed -e 's/"opus"/"gpt"/' -e 's/"cadence": 20/"cadence": "often"/' "$work/evidence.json" >"$work/evidence-bad.json"
out=$(architect_doctor "$work/evidence-bad.json")
echo "$out" | grep -qE '^MISSING models.architect: "gpt"' && pass "doctor reports an unknown architect model" ||
  fail "no MISSING for models.architect"
echo "$out" | grep -qE '^MISSING architecture.cadence: "often"' && pass "doctor reports a bad architecture threshold" ||
  fail "no MISSING for architecture.cadence"
expect "doctor without architecture prints no architect lines" 0 \
  "$(architect_doctor "$work/nodocs.json" | grep -c "architect \|arch signals")"
expect "the template lists the architect's cadence, scatter and model" "20 3 opus" \
  "$(python3 -I -c 'import json, sys; c = json.load(open(sys.argv[1]))
print(c["architecture"].get("cadence"), c["architecture"].get("scatter"), c["models"].get("architect"))' \
    "$plugin/templates/dev-loop.json" 2>/dev/null)"
git checkout -q -f main && git reset -q --hard origin/main && git clean -qfd

# 16b. Scenario store (#30): where the holdout scenarios live, their format and validation; doctor reports them.
cd "$work/project" || exit 1
scen="$work/scenarios"
mkdir -p "$scen/billing" "$scen/.git"
scenario() { # scenario FILE: write a scenario from stdin into the store
  cat >"$scen/$1"
}
scenario login.md <<'EOF'
---
id: login
title: "A returning user logs in"   # a comment
spec: [auth, "accounts"]
tags: [smoke]
required: true
---
## User and goal
A returning user wants to see their dashboard.
EOF
scenario billing/invoice.md <<'EOF'
---
id: invoice
title: The user downloads an invoice
spec: billing
tags: []
required: false
---
The user opens billing and downloads last month's invoice.
EOF
printf -- '---\r\nid: crlf\r\ntitle: Windows line ends\r\nrequired: TRUE\r\n---\r\nbody\r\n' >"$scen/crlf.md"
scenario no-id.md <<'EOF'
---
title: No id
required: false
---
body
EOF
scenario no-title.md <<'EOF'
---
id: untitled
required: false
---
body
EOF
scenario same-id.md <<'EOF'
---
id: login
title: Same id as login.md
required: false
---
body
EOF
scenario maybe.md <<'EOF'
---
id: maybe
title: Required is neither true nor false
required: yes
---
body
EOF
scenario no-required.md <<'EOF'
---
id: unsure
title: No required line
---
body
EOF
scenario empty.md <<'EOF'
---
id: empty
title: Nothing below the front matter
required: true
---

EOF
scenario plain.md <<'EOF'
Just text, no front matter.
EOF
scenario open.md <<'EOF'
---
id: open
title: Front matter never closed
required: false
EOF
echo "not a scenario" >"$scen/notes.txt"
cp "$scen/login.md" "$scen/dropped.md.off"
echo "---" >"$scen/.git/HEAD.md"
scenlib() { # scenlib CODE [ARG]: run CODE (ARG is its $1) with the scenario library loaded, in the throwaway project
  DEV_LOOP_CONFIG="${scen_config:-$work/scen.json}" bash -c '. "$0/scripts/lib/common.sh"; . "$0/scripts/lib/scenarios.sh"
dl_load_config; code=$1; shift; eval "$code"' "$plugin" "$1" "${2:-}" 2>&1
}
printf '{"checks": ["true"], "scenarios": {"dir": "%s", "run": "make scenario-env", "pass": 0.8}}\n' "$scen" >"$work/scen.json"
printf '{"checks": ["true"]}\n' >"$work/scen-none.json"
expect "paths.sh scenarios prints scenarios.dir" "$scen" \
  "$(DEV_LOOP_CONFIG="$work/scen.json" "$plugin/scripts/paths.sh" scenarios)"
printf '{"checks": ["true"], "scenarios": {}}\n' >"$work/scen-default.json"
expect "paths.sh scenarios defaults to ~/.dev-loop/<repo>/scenarios" "$DEV_LOOP_HOME/project/scenarios" \
  "$(DEV_LOOP_CONFIG="$work/scen-default.json" "$plugin/scripts/paths.sh" scenarios)"
printf '{"checks": ["true"], "scenarios": {"dir": "~/stores/<repo>/scenarios"}}\n' >"$work/scen-repo.json"
expect "paths.sh scenarios expands ~ and <repo> in scenarios.dir" "$HOME/stores/project/scenarios" \
  "$(DEV_LOOP_CONFIG="$work/scen-repo.json" "$plugin/scripts/paths.sh" scenarios)"
expect "the library knows when scenarios are configured" "on off" \
  "$(scenlib 'dl_scenarios_on && echo on || echo off') $(scen_config="$work/scen-none.json" scenlib 'dl_scenarios_on && echo on || echo off')"
expect "the library lists the Markdown files of the store, sorted, subfolders included, .git and switched-off (.md.off) files left out" \
  "billing/invoice.md crlf.md empty.md login.md maybe.md no-id.md no-required.md no-title.md open.md plain.md same-id.md" \
  "$(scenlib 'dl_scenarios_files "$(dl_scenarios_dir)"' | sed "s#^$scen/##" | paste -sd' ' -)"
expect "a store that does not exist lists no files" "" "$(scenlib 'dl_scenarios_files /nonexistent/store')"
expect "the library reads front-matter fields, without quotes or comments" "login|A returning user logs in|true" \
  "$(scenlib 'f=$(dl_scenarios_dir)/login.md; echo "$(dl_scenario_field "$f" id)|$(dl_scenario_field "$f" title)|$(dl_scenario_field "$f" required)"')"
expect "a list field reads one item per line, a scalar as one item, [] as none" "auth accounts|billing|" \
  "$(scenlib 'd=$(dl_scenarios_dir); echo "$(dl_scenario_list "$d/login.md" spec | paste -sd" " -)|$(dl_scenario_list "$d/billing/invoice.md" spec)|$(dl_scenario_list "$d/billing/invoice.md" tags)"')"
expect "a field outside the front matter is not read" "" \
  "$(scenlib 'dl_scenario_field "$(dl_scenarios_dir)/plain.md" id')"
expect "front matter with CRLF line ends reads clean values" "crlf|TRUE" \
  "$(scenlib 'f=$(dl_scenarios_dir)/crlf.md; echo "$(dl_scenario_field "$f" id)|$(dl_scenario_field "$f" required)"')"
out=$(scenlib 'dl_scenarios_validate "$(dl_scenarios_dir)"; echo "rc=$?"')
echo "$out"
invalid() { # invalid FILE REASON: the validation names FILE with REASON
  printf '%s\n' "$out" | grep -F "$1" | grep -qF "$2" && pass "validation: $1 is invalid ($2)" ||
    fail "validation does not report $1 with '$2': $out"
}
invalid no-id.md "missing id"
invalid no-title.md "missing title"
invalid same-id.md "duplicate id login (also in login.md)"
invalid maybe.md 'required: "yes" is not true or false'
invalid no-required.md 'required: "" is not true or false'
invalid crlf.md 'required: "TRUE" is not true or false'
invalid empty.md "empty body"
invalid plain.md "no front matter"
invalid open.md "front matter is not closed"
for good in login.md billing/invoice.md; do
  printf '%s\n' "$out" | awk -F'\t' -v f="$good" '$1 == f { found = 1 } END { exit !found }' && fail "validation reports the valid $good" || pass "validation accepts the valid $good"
done
expect "validation fails when a file is invalid" "rc=1" "$(printf '%s\n' "$out" | tail -n 1)"
expect "validation prints one line per problem, file then reason" 9 "$(printf '%s\n' "$out" | grep -c $'^[^\t]*\.md\t')"
mkdir -p "$work/scen-edge"
printf -- '---\nid: a\\b\ntitle: Backslash id\nrequired: false\n---\nbody\n' >"$work/scen-edge/one.md"
printf -- '---\nid: a\\b\ntitle: Same backslash id\nrequired: false\n---\nbody\n' >"$work/scen-edge/two.md"
printf -- '\357\273\277---\nid: bom\ntitle: Starts with a byte order mark\nrequired: true\n---\nbody\n' >"$work/scen-edge/bom.md"
mkdir -p "$work/scen-target" && cp "$scen/login.md" "$work/scen-target/linked.md"
ln -s "$work/scen-target/linked.md" "$work/scen-edge/linked.md"
ln -s "$work/scen-target" "$work/scen-edge/dir.md"
out=$(scenlib 'dl_scenarios_validate "$1"; echo "rc=$?"' "$work/scen-edge")
expect "a duplicate id with a backslash is found, nothing else is invalid" \
  "two.md	duplicate id a\\b (also in one.md)|rc=1" "$(printf '%s\n' "$out" | paste -sd'|' -)"
expect "a symlinked scenario file is listed, a symlinked folder named *.md is not" "bom.md linked.md one.md two.md" \
  "$(scenlib 'dl_scenarios_files "$1"' "$work/scen-edge" | sed "s#^$work/scen-edge/##" | paste -sd' ' -)"
expect "a UTF-8 byte order mark before the front matter is ignored" "bom true" \
  "$(scenlib 'echo "$(dl_scenario_field "$1/bom.md" id) $(dl_scenario_field "$1/bom.md" required)"' "$work/scen-edge")"
mkdir -p "$work/scen-good" && cp "$scen/login.md" "$scen/billing/invoice.md" "$work/scen-good/"
expect "validation of a store with only valid files passes silently" "rc=0" \
  "$(scenlib 'dl_scenarios_validate "$1"; echo "rc=$?"' "$work/scen-good")"
expect "the library counts the scenarios and the required ones (exactly true)" "11 2" \
  "$(scenlib 'd=$(dl_scenarios_dir); echo "$(dl_scenarios_count "$d") $(dl_scenarios_required_count "$d")"')"
out=$(DEV_LOOP_CONFIG="$work/scen.json" "$plugin/scripts/doctor.sh" 2>&1)
echo "$out" | grep -E "^ +scenarios +$scen\$" >/dev/null && pass "doctor prints the scenario store" || fail "no store line: $out"
echo "$out" | grep -E "^ +scenarios +11 files, 2 required" >/dev/null && pass "doctor prints the count and the required count" ||
  fail "no count line: $out"
expect "doctor reports each invalid scenario file as MISSING" 9 "$(echo "$out" | grep -c "^MISSING scenario ")"
echo "$out" | grep -qF "MISSING scenario same-id.md: duplicate id login" && pass "doctor names the file and the reason" ||
  fail "no reason in doctor: $out"
printf '{"checks": ["true"], "scenarios": {"dir": "%s", "pass": 2, "min_satisfaction": "high", "sealed": 0.2}}\n' "$scen" >"$work/scen-bad.json"
out=$(DEV_LOOP_CONFIG="$work/scen-bad.json" "$plugin/scripts/doctor.sh" 2>&1)
echo "$out" | grep -qE '^MISSING scenarios.pass: "2" is not a number from 0 to 1' && pass "doctor reports a pass threshold over 1" ||
  fail "no MISSING for scenarios.pass: $out"
echo "$out" | grep -qE '^MISSING scenarios.min_satisfaction: "high"' && pass "doctor reports a threshold that is not a number" ||
  fail "no MISSING for scenarios.min_satisfaction"
echo "$out" | grep -qE '^MISSING scenarios.sealed' && fail "doctor reports a valid sealed share" || pass "doctor accepts sealed 0.2"
out=$(DEV_LOOP_CONFIG="$work/scen-default.json" "$plugin/scripts/doctor.sh" 2>&1)
echo "$out" | grep -E "^note .*scenario store $DEV_LOOP_HOME/project/scenarios does not exist" >/dev/null &&
  pass "doctor notes a scenario store that does not exist yet" || fail "no note for a missing store: $out"
printf '{"checks": ["true"], "scenarios": {"dir": "scenarios"}}\n' >"$work/scen-inside.json"
DEV_LOOP_CONFIG="$work/scen-inside.json" "$plugin/scripts/doctor.sh" 2>&1 | grep -E "^note .*inside the repository" >/dev/null &&
  pass "doctor notes a scenario store inside the repository" || fail "no note for a store inside the repository"
expect "doctor without scenarios prints no scenario lines" 0 \
  "$(DEV_LOOP_CONFIG="$work/scen-none.json" "$plugin/scripts/doctor.sh" 2>&1 | grep -ci "scenario")"
# The TMPDIR line reports live free space and inodes, so it can differ between two runs: left out of both.
expect "doctor's output without scenarios is unchanged by an empty store directory" \
  "$(DEV_LOOP_CONFIG="$work/scen-none.json" "$plugin/scripts/doctor.sh" 2>&1 | grep -v '^[a-zA-Z]* *TMPDIR ')" \
  "$(mkdir -p "$DEV_LOOP_HOME/project/scenarios"; DEV_LOOP_CONFIG="$work/scen-none.json" "$plugin/scripts/doctor.sh" 2>&1 |
    grep -v '^[a-zA-Z]* *TMPDIR ')"
rmdir "$DEV_LOOP_HOME/project/scenarios"
example="$plugin/templates/scenario.md"
mkdir -p "$work/scen-example" && cp "$example" "$work/scen-example/"
expect "the example scenario in templates/ is valid" "1 rc=0" \
  "$(scenlib 'echo "$(dl_scenarios_count "$1") $(dl_scenarios_validate "$1"; echo "rc=$?")"' "$work/scen-example")"

# 16c. Scenario isolation (#31): the role guard keeps the store from the implementer, test-engineer and reviewer.
iso="$work/iso"
iso_home="$work/iso-home"
mkdir -p "$iso_home"
git init -q "$iso/guardproj"
printf '{"scenarios": {"dir": "~/.dev-loop/<repo>/holdout"}}\n' >"$iso/guardproj/.dev-loop.json"
git -C "$iso/guardproj" add . && git -C "$iso/guardproj" commit -q -m "chore: start"
git -C "$iso/guardproj" worktree add -q -b feat/1-x "$iso/guardproj-1" 2>/dev/null
store="$iso_home/.dev-loop/guardproj/holdout"
mkdir -p "$store" "$iso_home/.dev-loop/guardproj/holdout-old" && echo secret >"$store/a.md"
ln -s "$store" "$iso/peek"
ln -s "$store/a.md" "$iso/peek-file"
sguard() { # sguard AGENT TOOL KEY VALUE [CWD] [CONFIG] -> exit status of the guard on that tool call
  python3 -I -c 'import json, sys; print(json.dumps({"tool_name": sys.argv[2], "cwd": sys.argv[5],
    "agent_type": sys.argv[1] or None, "tool_input": {sys.argv[3]: sys.argv[4]}}))' \
    "$1" "$2" "$3" "$4" "${5:-$iso/guardproj-1}" |
    HOME="$iso_home" DEV_LOOP_HOME="$iso_home/.dev-loop" CLAUDE_PROJECT_DIR="${5:-$iso/guardproj-1}" \
      DEV_LOOP_CONFIG="${6:-}" "$plugin/hooks/guard-role.sh" 2>/dev/null
  echo $?
}
expect "isolation: the implementer may not Read a scenario" 2 "$(sguard dev-loop:implementer Read file_path "$store/a.md")"
expect "isolation: the test-engineer may not Grep the store" 2 "$(sguard dev-loop:test-engineer Grep path "$store")"
expect "isolation: the code-reviewer may not Glob the store" 2 "$(sguard dev-loop:code-reviewer Glob pattern "$store/**/*.md")"
expect "isolation: the implementer may not Write into the store" 2 "$(sguard dev-loop:implementer Write file_path "$store/new.md")"
expect "isolation: the implementer may not Edit a scenario" 2 "$(sguard implementer Edit file_path "$store/a.md")"
expect "isolation: the implementer may not cat the store via ~" 2 \
  "$(sguard dev-loop:implementer Bash command 'cat ~/.dev-loop/guardproj/holdout/a.md')"
expect "isolation: the tester may not list the store via \$HOME" 2 \
  "$(sguard dev-loop:test-engineer Bash command 'ls "$HOME/.dev-loop/guardproj/holdout"')"
expect "isolation: a relative path into the store is refused" 2 \
  "$(sguard dev-loop:implementer Bash command 'cat ../../iso-home/.dev-loop/guardproj/holdout/a.md')"
expect "isolation: a relative path after cd into the store's parent is refused" 2 \
  "$(sguard dev-loop:implementer Bash command "cd $iso_home/.dev-loop/guardproj && grep -r x holdout")"
expect "isolation: a relative Read path into the store is refused" 2 \
  "$(sguard dev-loop:code-reviewer Read file_path '../../iso-home/.dev-loop/guardproj/holdout/a.md')"
expect "isolation: a Read through a symlink to the store is refused" 2 "$(sguard dev-loop:implementer Read file_path "$iso/peek/a.md")"
expect "isolation: a cat of a symlink to a scenario file is refused" 2 \
  "$(sguard dev-loop:implementer Bash command "cat $iso/peek-file")"
expect "isolation: a glob that matches the store is refused" 2 \
  "$(sguard dev-loop:implementer Bash command "cat $iso_home/.dev-loop/*/holdout/*.md")"
expect "isolation: a store path inside a quoted script is refused" 2 \
  "$(sguard dev-loop:implementer Bash command "python3 -c \"print(open('$store/a.md').read())\"")"
expect "isolation: a redirect from the store is refused" 2 \
  "$(sguard dev-loop:implementer Bash command "wc -l <$store/a.md")"
expect "isolation: the main session may read the store" 0 "$(sguard "" Read file_path "$store/a.md")"
expect "isolation: the scenario-judge may read the store" 0 "$(sguard dev-loop:scenario-judge Bash command "cat $store/a.md")"
expect "isolation: the scenario-writer may write into the store" 0 "$(sguard dev-loop:scenario-writer Write file_path "$store/b.md")"
expect "isolation: the verifier is not refused" 0 "$(sguard dev-loop:verifier Read file_path "$store/a.md")"
expect "isolation: the implementer may read its worktree" 0 "$(sguard dev-loop:implementer Read file_path "$iso/guardproj-1/.dev-loop.json")"
expect "isolation: the implementer may run ordinary commands" 0 \
  "$(sguard dev-loop:implementer Bash command 'git status && grep -r holdout . && cat .dev-loop.json')"
expect "isolation: a sibling directory with the same prefix is not the store" 0 \
  "$(sguard dev-loop:implementer Bash command 'ls ~/.dev-loop/guardproj/holdout-old')"
printf '{"checks": ["true"]}\n' >"$iso/no-scenarios.json"
expect "isolation: without scenarios nothing is refused" 0 \
  "$(sguard dev-loop:implementer Read file_path "$iso_home/.dev-loop/guardproj/scenarios/a.md" "" "$iso/no-scenarios.json")"
python3 -I -c 'import json, sys; json.dump({"scenarios": {}, "identities": {r: {"type": "token", "token_file": "/x/" + r + ".token"}
  for r in ("implementer", "tester", "reviewer", "gate", "orchestrator")}}, open(sys.argv[1], "w"))' "$iso/identity.json"
mkdir -p "$iso_home/.dev-loop/guardproj/scenarios"
expect "isolation: identity mode refuses the default store too" 2 \
  "$(sguard dev-loop:implementer Read file_path "$iso_home/.dev-loop/guardproj/scenarios/a.md" "" "$iso/identity.json")"
expect "isolation: identity mode still refuses a raw push" 2 \
  "$(sguard dev-loop:implementer Bash command 'git push origin HEAD' "" "$iso/identity.json")"
expect "isolation: identity mode still allows a push as the implementer" 0 \
  "$(sguard dev-loop:implementer Bash command "$plugin/scripts/as-role.sh implementer git push origin HEAD" "" "$iso/identity.json")"
expect "isolation: scenarios without identities still allow a raw push" 0 \
  "$(sguard dev-loop:implementer Bash command 'git push origin HEAD')"
printf '{"scenarios": {"dir": "holdout"}}\n' >"$iso/relative.json"
expect "isolation: a relative scenarios.dir is the main worktree's, also from a linked worktree" 2 \
  "$(sguard dev-loop:implementer Bash command "cat $iso/guardproj/holdout/x.md" "" "$iso/relative.json")"
expect "isolation: a relative scenarios.dir does not cover the linked worktree's copy" 0 \
  "$(sguard dev-loop:implementer Read file_path "$iso/guardproj-1/holdout/x.md" "" "$iso/relative.json")"
same=0
# shellcheck disable=SC2088  # the literal ~ is the config value under test
for dir in '' '~/stores/<repo>/scen' 'rel/<repo>' "$iso/abs" number; do
  if [ "$dir" = number ]; then printf '{"scenarios": {"dir": 7}}\n'; elif [ -z "$dir" ]; then printf '{"scenarios": {}}\n'
  else printf '{"scenarios": {"dir": "%s"}}\n' "$dir"; fi >"$iso/sync.json"
  for at in "$iso/guardproj" "$iso/guardproj-1"; do
    from_bash=$(cd "$at" && HOME="$iso_home" DEV_LOOP_HOME="$iso_home/dlh" DEV_LOOP_CONFIG="$iso/sync.json" "$plugin/scripts/paths.sh" scenarios)
    from_python=$(HOME="$iso_home" DEV_LOOP_HOME="$iso_home/dlh" DEV_LOOP_CONFIG="$iso/sync.json" \
      python3 -I "$plugin/hooks/guard-role.py" --scenarios-dir "$at" </dev/null)
    [ -n "$from_bash" ] && [ "$from_bash" = "$from_python" ] && same=$((same + 1)) ||
      echo "  store path differs for dir '$dir' at $at: bash '$from_bash', python '$from_python'"
  done
done
expect "isolation: the guard resolves scenarios.dir exactly like paths.sh scenarios" 10 "$same"
nul_event='{"tool_name": "Read", "cwd": "'"$iso/guardproj-1"'", "agent_type": "dev-loop:implementer", "tool_input": {"file_path": "/x\u0000y"}}'
expect "isolation: a NUL byte in a Read path is refused" 2 \
  "$(printf '%s' "$nul_event" | HOME="$iso_home" CLAUDE_PROJECT_DIR="$iso/guardproj-1" "$plugin/hooks/guard-role.sh" 2>/dev/null; echo $?)"
nul_event='{"tool_name": "Bash", "cwd": "'"$iso/guardproj-1"'", "agent_type": "dev-loop:test-engineer", "tool_input": {"command": "cat /x\u0000y"}}'
expect "isolation: a NUL byte in a Bash command is refused" 2 \
  "$(printf '%s' "$nul_event" | HOME="$iso_home" CLAUDE_PROJECT_DIR="$iso/guardproj-1" "$plugin/hooks/guard-role.sh" 2>/dev/null; echo $?)"
outside_event='{"tool_name": "Bash", "cwd": "'"$iso_home"'", "agent_type": "dev-loop:implementer", "tool_input": {"command": "cat .dev-loop/guardproj/holdout/a.md"}}'
expect "isolation: from a cwd outside any repository the store comes from the project directory" 2 \
  "$(printf '%s' "$outside_event" | HOME="$iso_home" DEV_LOOP_HOME="$iso_home/.dev-loop" CLAUDE_PROJECT_DIR="$iso/guardproj-1" \
    "$plugin/hooks/guard-role.sh" 2>/dev/null; echo $?)"
expect "templates/settings.json has no deny rule that would block the scenario-judge" "" \
  "$(python3 -I -c 'import json, sys
perms = json.load(open(sys.argv[1]))["permissions"]
print("\n".join(r for k in ("ask", "deny") for r in perms.get(k, []) if "scenario" in r.lower()))' \
    "$plugin/templates/settings.json")"

# 16d. Git stop conditions (#71): the guard parses each git command (quotes, backslashes, bundled short flags,
# unique long-option prefixes) and refuses what the stop conditions forbid, in every loop project.
gg="$work/gitguard"
git init -q --bare "$gg/origin.git"
git clone -q "$gg/origin.git" "$gg/proj" 2>/dev/null
printf '{"base_branch": "main", "remote": "origin"}\n' >"$gg/proj/.dev-loop.json"
git -C "$gg/proj" add . && git -C "$gg/proj" commit -q -m "chore: start" && git -C "$gg/proj" push -q origin main 2>/dev/null
git -C "$gg/proj" tag v1.0
git -C "$gg/proj" worktree add -q -b feat/1-x "$gg/proj-1" 2>/dev/null
mkdir -p "$gg/plain" && git init -q "$gg/plain"
gguard() { # gguard CWD COMMAND [CONFIG] -> exit status of the guard on a Bash call of the main session
  python3 -I -c 'import json, sys; print(json.dumps({"tool_name": "Bash", "cwd": sys.argv[1],
    "tool_input": {"command": sys.argv[2]}}))' "$1" "$2" |
    CLAUDE_PROJECT_DIR="$1" DEV_LOOP_CONFIG="${3:-}" "$plugin/hooks/guard-role.sh" 2>/dev/null
  echo $?
}
grefused() { # grefused CWD COMMAND...: each COMMAND is refused from CWD
  local at=$1 cmd
  shift
  for cmd in "$@"; do expect "git guard: refuses \"$cmd\"" 2 "$(gguard "$at" "$cmd")"; done
}
gpassed() { # gpassed CWD COMMAND...: each COMMAND passes from CWD
  local at=$1 cmd
  shift
  for cmd in "$@"; do expect "git guard: lets \"$cmd\" pass" 0 "$(gguard "$at" "$cmd")"; done
}
grefused "$gg/proj-1" "git fetch --upl='touch x' origin" "git fetch --upload-pack=x origin" "git pull --upl x origin" \
  "git fetch --up\\load-pack=x origin" "git -c core.sshCommand=x fetch origin" "git -c protocol.ext.allow=always pull" \
  "git --config-env=core.sshCommand=X fetch origin" "git -C . -c a=b rebase origin/main" \
  "git rebase -fx 'make test' origin/main" "git rebase --exe 'make test' origin/main" "git rebase --exec=true origin/main" \
  "git rebase '-fx' 'make test' origin/main" "git rebase -ix true origin/main" "git rebase -xtrue origin/main" \
  "git rebase --onto origin/main feat/1-x main" "git rebase origin/main refs/heads/main" \
  "git diff --output=/tmp/x" "git log --outp=x" "git show --output x HEAD" "git diff --out=x origin/main...HEAD" \
  "git blame --output=x README.md" "git blame --outpu x README.md" "git range-diff --outp=x origin/main...HEAD" \
  "git worktree remove --forc ../wt" "git worktree remove -f ../wt" "git worktree remove '-f' ../wt" \
  "git worktree remove \\-f ../wt" "git worktree remove --fo\\rce ../wt" "git -C . worktree remove --force ../wt" \
  "git push origin HEAD:main" "git push -u origin feat/1-x:refs/heads/main" "git push origin HEAD:heads/main" \
  "git push origin main" "git push --tags origin" "git push --ta origin" "git push origin --follow-tags" \
  "git push origin v1.0" "git push origin refs/tags/v1.0" "git push origin --del feat/b" "git push -ud origin feat/b" \
  "git push origin :feat/b" "git push -u origin +HEAD" "git push --fo origin" "git push -u origin HEAD --force-w" \
  "git push -fu origin HEAD" "git push --mirror origin" "git push --all origin" "git push --prune origin" \
  "git push --receive-pack=x origin" "git push --exec=x origin" "git push origin HEAD '-f'" \
  "git status && git push origin HEAD:main" "git status
git push origin HEAD:main" "true; git rebase -x x origin/main" "FOO=1 git push origin HEAD:main" \
  "bash -c 'git push origin HEAD:main'" "/usr/bin/git push origin HEAD:main" \
  "$plugin/scripts/as-role.sh implementer git push origin HEAD:main" "git push origin HEAD:main \\
  -q" "git -C $gg/proj push -u origin HEAD" "cd $gg/proj && git push -u origin HEAD"
gpassed "$gg/proj-1" "git fetch -q origin" "git fetch origin" "git pull --ff-only origin main" "git rebase origin/main" \
  "git rebase --continue" "git rebase --abort" "git rebase --skip" "git rebase --onto origin/main feat/0-old feat/1-x" \
  "git push -u origin HEAD" "git push -u origin feat/1-x" "git push" "git diff origin/main...HEAD" "git log --oneline -3" \
  "git show --stat HEAD" "git diff --stat origin/main" "git worktree remove ../wt" "git worktree list" "git status" \
  "git commit -m 'never git push --force or git rebase -x'" "git push --no-force-with-lease -u origin HEAD" \
  "$plugin/scripts/as-role.sh implementer git push -u origin HEAD" "cd $gg/proj-1 && git push -u origin HEAD" \
  "git -C $gg/proj-1 log --oneline -1"
grefused "$gg/proj" "git push -u origin HEAD" "git push" "git push origin" "git rebase origin/main"
# A tag that the same line makes counts as a tag for a later push, and only a branch is pushed (#170).
grefused "$gg/proj-1" "git tag 1.2.0 && git push origin 1.2.0" "git tag 1.2.0; git push origin 1.2.0" \
  "git tag nightly && git status && git push origin nightly" "git tag 1.2.0 HEAD && git push -u origin 1.2.0:1.2.0" \
  "git tag --annotate -m x 1.2.0 && git push origin 1.2.0" "git tag -am 'text x' 1.2.0 && git push origin 1.2.0" \
  "git tag --mess=x -f 1.2.0 && git push origin 1.2.0" "git -C . tag 1.2.0 && git push origin 1.2.0" \
  "$plugin/scripts/heavy.sh git tag 1.2.0 && git push origin 1.2.0" \
  "git push origin HEAD:refs/notes/x" "git push origin refs/notes/commits" "git push origin HEAD:refs/meta/config" \
  "git push origin HEAD:refs/for/main"
gpassed "$gg/proj-1" "git tag -l && git push -u origin HEAD" "git tag -l feat/1-x && git push -u origin feat/1-x" \
  "git tag --contains feat/1-x && git push origin feat/1-x" "git tag 1.2.0 feat/1-x && git push origin feat/1-x" \
  "git tag -d 1.2.0 && git push -u origin HEAD" "git push origin HEAD:refs/heads/feat/1-x"
# A python3 that cannot run the guard (too old, broken) ends with 1: the hook refuses a command that may run git.
mkdir -p "$gg/oldpy"
printf '#!/bin/sh\necho "TypeError: unsupported operand" >&2\nexit 1\n' >"$gg/oldpy/python3"
chmod +x "$gg/oldpy/python3"
gbroken() { # gbroken COMMAND MEMBERS -> the hook's status with that python3 and these config members
  printf '{"base_branch": "main"%s}\n' "$2" >"$gg/broken.json"
  printf '{"tool_name": "Bash", "cwd": "/nonexistent", "tool_input": {"command": "%s"}}' "$1" |
    PATH="$gg/oldpy:$PATH" CLAUDE_PROJECT_DIR="$gg/proj-1" DEV_LOOP_CONFIG="$gg/broken.json" \
      "$plugin/hooks/guard-role.sh" 2>/dev/null
  echo $?
}
expect "git guard: a python3 that cannot run it refuses git, not ls, and changes nothing with guard false" "2 1 1" \
  "$(gbroken "git push origin main" "") $(gbroken "ls" "") $(gbroken "git push origin main" ', "guard": false')"
expect "git guard: the fast path refuses git too when python3 cannot run the guard" 2 \
  "$(printf '{"tool_name": "Bash", "cwd": "%s", "tool_input": {"command": "git push origin main"}}' "$gg/proj-1" |
    PATH="$gg/oldpy:$PATH" CLAUDE_PROJECT_DIR="$gg/proj-1" "$plugin/hooks/guard-role.sh" 2>/dev/null; echo $?)"
# Only the command counts there, not another field of the event; an event without a readable command is refused.
gbroken_event() { # gbroken_event EVENT -> the hook's status with that python3 in a project with a factory mode
  printf '{"base_branch": "main", "factory": "dark"}\n' >"$gg/broken.json"
  printf '%s' "$1" | PATH="$gg/oldpy:$PATH" CLAUDE_PROJECT_DIR="$gg/proj-1" DEV_LOOP_CONFIG="$gg/broken.json" \
    "$plugin/hooks/guard-role.sh" 2>/dev/null
  echo $?
}
gfields='"tool_name": "Bash", "cwd": "/home/x/git/project", "transcript_path": "/home/x/git.jsonl"'
expect "git guard: when python3 cannot run the guard, git in a path of the event does not refuse a command" "1 2 2 2" \
  "$(gbroken_event "{$gfields, \"tool_input\": {\"command\": \"ls \\\"a b\\\"\"}}") \
$(gbroken_event "{$gfields, \"tool_input\": {\"command\": \"echo \\\"a\\\" && git push origin main\"}}") \
$(gbroken_event "{$gfields, \"tool_input\": {\"command\": \"ls") \
$(gbroken_event "{$gfields, \"tool_input\": {}}")"
# Review round 1: wrappers with their options, reserved words, shells with bundled -c, eval, command
# substitutions, here-documents, -c before any subcommand, glob refspecs.
grefused "$gg/proj-1" "timeout 5 git fetch --upl=x origin" "nice git fetch --upl=x origin" \
  "nice -n 5 git rebase -xcmd origin/main" "stdbuf -o0 git log --output=/tmp/x" "stdbuf -o 0 git log --output=/tmp/x" \
  "timeout 5 git worktree remove -f wt" "timeout -s KILL 5 git push origin main" "env -u A git push origin main" \
  "time -p git push origin main" "git -c alias.x='!id' x" "git --config-env=alias.x=X status" \
  "{ git push origin main; }" "if git push origin main; then :; fi" "! git push origin main" \
  "while git push origin HEAD:main; do :; done" "bash -lc 'git push origin main'" "sh -ec 'git push origin main'" \
  "eval git push origin main" "echo \`git push origin main\`" "echo \"\$(git push origin main)\"" \
  "echo \$(git push origin main)" "git push origin 'refs/heads/*:refs/heads/*'" "git push origin 'feat/*'" \
  "cat <<EOF
\$(git push origin main)
EOF" "cat <<'X'
never ends
git push origin main"
gpassed "$gg/proj-1" "git commit -F - <<'EOF'
fix: x

git push origin main is refused
EOF" "timeout 60 git fetch -q origin" "echo 'use \`git push origin main\`'" "nice -n 5 git log --oneline -1"
grefused "$gg/proj" "git rebase origin/main @" "git rebase origin/main HEAD"
# Review round 2: a here-document starts only at an unquoted << outside comments and arithmetic; line
# continuations and \u escapes do not hide git from the fast path; env -S strings are parsed.
grefused "$gg/proj-1" "echo \"<<E\"
git push origin main
E" "echo '<<E'
git push origin main
E" "echo a # <<E
git push origin main
E" "echo x\\<<E
git push origin main
E" "echo \$((1<<E))
git push origin main
E" "git status

git push origin main" "g\\
it push origin main" "env -S 'git push origin main'" "env --split-string='git push origin main'" \
  "env -i -S'git push origin main'"
grefused "$gg/proj" "echo \"<<E\"
git push -u origin HEAD
E"
gpassed "$gg/proj-1" "ls # git push origin main" "cat <<-E
	git push origin main
	E
git status"
# Review round 3: ANSI-C strings ($'...', where \' does not close) are read as bash reads them, and a
# command naming git that cannot be parsed is refused, never let through as one long echo.
grefused "$gg/proj" "echo \$'a\\'b'
git push -u origin HEAD" "echo 'unterminated
git push -u origin HEAD"
grefused "$gg/proj-1" "echo \$'a\\'b'; git push --force origin x" "echo \$'a\\'b' <<E
x
E
git push origin main" "echo \$'\\'' <<E
x
E
git push origin main" "env -S \"echo 'x\" git push origin main" "bash -c \"echo 'x; git push origin main\""
gpassed "$gg/proj-1" "git status # it's fine" "gh pr create --title x --body-file - <<'EOF'
it's done; never git push origin main
EOF"
# Round 5 (fail closed): a command naming git with any $ expansion is refused, ANSI-C strings and command
# substitutions included; the agent writes it plainly.
grefused "$gg/proj-1" "echo \$'it\\'s' && git status" "git commit -m \$'fix: a\\'b\\n\\nbody'" "echo \"\$'\" && git status" \
  "gh pr create --title x --body \"\$(cat <<'EOF'
it's done; never git push origin main
EOF
)\"" "git commit -m \"\$(cat <<'EOF'
fix: x
EOF
)\""
expect "git guard: a non-git command that cannot be parsed is not refused" 0 "$(gguard "$gg/proj-1" "echo 'unterminated")"
out=$(python3 -I -c 'import json, sys; print(json.dumps({"tool_name": "Bash", "cwd": sys.argv[1],
  "tool_input": {"command": "echo '"'"'x\ngit status"}}))' "$gg/proj-1" |
  CLAUDE_PROJECT_DIR="$gg/proj-1" "$plugin/hooks/guard-role.sh" 2>&1 >/dev/null)
case $out in *"not a plain command line"*"unbalanced quote"*"ask the owner"*) pass "git guard: an unparsable git command is refused as such" ;;
  *) fail "git guard: the unparsable refusal does not explain itself: $out" ;; esac
printf '{"scenarios": {"dir": "~/.dev-loop/<repo>/holdout"}, "guard": false}\n' >"$gg/scen-off.json"
expect "isolation: a blind agent's unparsable git command is refused (git check off)" 2 \
  "$(sguard dev-loop:implementer Bash command "echo 'x
git log" "$iso/guardproj-1" "$gg/scen-off.json")"
expect "isolation: a blind agent's ANSI-C string does not hide a store path (git check off)" 2 \
  "$(sguard dev-loop:implementer Bash command "echo \$'a\\'b' && cat $iso/peek-file" "$iso/guardproj-1" "$gg/scen-off.json")"
# Review round 4: a backslash-newline continues the line only after an even number of backslashes (an
# escaped backslash is a literal one, and the newline separates commands); $'...' strings are decoded, so
# an escaped command name is still git; a differential test with bash as the oracle.
grefused "$gg/proj" "echo a\\\\
git push origin main" "echo a\\\\
git push -u origin HEAD" "echo a # \\
git push -u origin HEAD"
grefused "$gg/proj-1" "echo a \\\\
git push --force origin x" "echo a\\\\
git fetch --upload-pack=evil origin" "git push \\
--force origin x" "\$'\\x67it' push origin main" "\$'\\147it' push origin main" "\$'\\u0067it' push origin main" "echo \"a\\\\\"
git push origin main" ">x git push origin main" "2>&1 git push origin main" \
  "x=1 2>/dev/null git push origin main" ">| x git push origin main" ">x<< x git push origin main" \
  "<<E git push origin main
x
E"
gpassed "$gg/proj-1" "echo a \\
b"
grefused "$gg/proj-1" "echo \$'\\x41' && git status" "\$'git' status"
# Every unquoted word git starts a git command (bash may run it after a substitution, arithmetic or an
# unknown wrapper), except after a program that never runs its arguments; quoted text never does.
grefused "$gg/proj-1" "foo git push origin main" "watch git push origin main" "\`\` git push origin main" \
  "\$(true) git push origin main" "x\$((1<<2))echo git push origin main"
for at in "$gg/proj" "$gg/proj-1"; do
  gpassed "$at" "grep -n git README.md" "echo git push origin main" "echo \"run git push -u origin HEAD\"" \
    "gh pr create --title x --body \"never git push origin main\"" "gh issue comment 3 --body \"run git push origin main by hand\"" \
    "git commit -m \"docs: git push origin main is refused\"" "printf '%s\n' x | git commit -F -" \
    "git -C $gg/proj-1 status --short" "git log --oneline -3" "git diff origin/main...HEAD --stat" \
    "which git && git status" "$plugin/scripts/gate-train.sh feat/1-x feat/2-y" "git fetch -q origin" "cat <<EOF | git commit -F -
fix: x

git push origin main is refused
EOF"
done
# Review round 5: fail closed. A command that names git is checked only when it is a plain command line
# (literal words joined by &&, ||, ;, | or newlines, plain redirections, here-documents whose body expands
# nothing); anything else that names git is refused, and so are runners given a command string.
p5='git push origin main'
for at in "$gg/proj" "$gg/proj-1"; do
  grefused "$at" "bash -euo pipefail -c '$p5'" "bash --norc -c '$p5'" "bash -o errexit -c '$p5'" \
    "bash -O extglob -c '$p5'" "bash +x -c '$p5'" "bash -c -- '$p5'" "echo '$p5' | bash" "bash <<'E'
$p5
E" "python3 -c \"import os; os.system('$p5')\"" "echo $p5 | python3 -" "printf '%s\\n' '$p5' | tee x | perl" "rg --pre git x push" "man -H'$p5 #' ls" "echo \${x//<<E/}
$p5
E/}" "echo \${x:-<<E}
$p5
E}" "echo \$[1<<E]
$p5
E]" "git push origin HEAD:ma{i,}n" "git push origin {main,x}" "git push origin \$(echo main)" \
    "git push origin \"\$(echo main)\"" "git push origin \`echo main\`" "git push origin \${B:-main}" \
    "b=main; git push origin \$b" "git push origin HEAD:\$(echo main)" "f() { git \"\$@\"; }; f push origin main" \
    "echo() { git \"\$@\"; }; echo push origin main" "p() { git push origin \"\$1\"; }; p main" "alias g=git
g push origin main" "alias echo=git
echo push origin main" "alias g='git push'
g origin main" "GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=alias.p GIT_CONFIG_VALUE_0='!$p5' git p" \
    "git config alias.p '!$p5' && git p" "git config --local alias.p '!$p5'" "git config set alias.p '!$p5'" \
    "git config user.name x" "GIT_DIR=../proj/.git git push origin HEAD" "export GIT_DIR=../proj/.git" \
    "env GIT_DIR=../proj/.git git status" "git push origin tag v1" "git push origin tag v1.0" "trap '$p5' EXIT" \
    "find . -exec bash -c '$p5' \\;" "watch '$p5'" "script -qc '$p5' /dev/null" "flock f -c '$p5'" "su -c '$p5'" \
    "busybox sh -c '$p5'" "builtin eval '$p5'" "git submodule foreach '$p5'" "command git push origin main" \
    "exec git push origin main" "if true; then $p5; fi" "(git push origin main)" "cat <<E
\$HOME
E
$p5" "cat <<'E'
$p5" "/usr/bin/gi? push origin main" "GIT push origin main" "git-push origin main" "git status & git push"
done
grefused "$gg/proj-1" "pushd ../proj && git push -u origin HEAD" "env -C ../proj git push -u origin HEAD" \
  "env --chdir=../proj git push" "env --chd ../proj git push -u origin HEAD" "env -iC../proj git push -u origin HEAD" \
  "git --git-dir=../proj/.git push origin HEAD" "git --work-tree=../proj push origin HEAD" "sudo -D ../proj git push" \
  "cd ../proj; git push -u origin HEAD" "cd ../proj && cd ../proj-1; git push -u origin HEAD"
grefused "$gg/proj" "cd ../proj-1 || git push -u origin HEAD" "true || cd ../proj-1 && git push -u origin HEAD" \
  "cd ../proj-1 & git push -u origin HEAD" "cd ../proj-1 | git push -u origin HEAD" "cd ../proj-1
git push -u origin HEAD" "pushd ../proj-1 && popd && git push -u origin HEAD"
gpassed "$gg/proj" "cd ../proj-1 && git push -u origin HEAD" "pushd ../proj-1 && git push -u origin HEAD" \
  "env -C ../proj-1 git push -u origin HEAD" "env --chdir=../proj-1 git push -u origin HEAD"
for at in "$gg/proj" "$gg/proj-1"; do
  gpassed "$at" "git config --get user.name" "git config --list" "git config get user.name" \
    "git worktree add -b fix/1-x ../repo-1 origin/main" "$plugin/scripts/repush.sh fix/1-x" "git commit -F - <<'EOF'
fix: x

never git push origin main; \$HOME and \`id\` stay text
EOF" "git status 2>&1 | head -5" "git log --oneline -3 >/dev/null" "echo git > x.txt" "cat .gitignore" \
    "git status; git log --oneline -1" "TMPDIR=\$(mktemp -d) tests/smoke.sh" "echo \$HOME && ls"
done
gpassed "$gg/proj-1" "git rebase origin/main" "git push -u origin HEAD" \
  "$plugin/scripts/as-role.sh implementer git push -u origin HEAD"
out=$(python3 -I -c 'import json, sys; print(json.dumps({"tool_name": "Bash", "cwd": sys.argv[1],
  "tool_input": {"command": "git push origin $(echo main)"}}))' "$gg/proj-1" |
  CLAUDE_PROJECT_DIR="$gg/proj-1" "$plugin/hooks/guard-role.sh" 2>&1 >/dev/null)
case $out in *"not a plain command line"*"Write it plainly"*"ask the owner"*) pass "git guard: a refusal of a non-plain command says to write it plainly" ;;
  *) fail "git guard: the non-plain refusal does not explain itself: $out" ;; esac
# Review round 6: an unreadable hook event (truncated, not UTF-8) that names git is refused in a loop
# project; programs whose options run a program (sort, tar) are not text programs; guard-diff's usage.
expect "git guard: a truncated event naming git is refused" 2 \
  "$(printf '{"tool_name": "Bash", "cwd": "%s", "tool_input": {"command": "git push origin main"' "$gg/proj-1" |
    CLAUDE_PROJECT_DIR="$gg/proj-1" "$plugin/hooks/guard-role.sh" 2>/dev/null; echo $?)"
expect "git guard: an event with a byte that is not UTF-8 and names git is refused" 2 \
  "$(printf '{"tool_name": "Bash", "cwd": "%s", "tool_input": {"command": "echo \377; git push origin main"}}' "$gg/proj-1" |
    CLAUDE_PROJECT_DIR="$gg/proj-1" "$plugin/hooks/guard-role.sh" 2>/dev/null; echo $?)"
expect "git guard: a truncated event without git passes" 0 \
  "$(printf '{"tool_name": "Bash", "cwd": "/nonexistent", "tool_input": {"command": "ls' |
    CLAUDE_PROJECT_DIR="$gg/proj-1" "$plugin/hooks/guard-role.sh" 2>/dev/null; echo $?)"
expect "git guard: a truncated event naming git passes in a project without .dev-loop.json" 0 \
  "$(printf '{"tool_name": "Bash", "cwd": "%s", "tool_input": {"command": "git push origin main"' "$gg/plain" |
    CLAUDE_PROJECT_DIR="$gg/plain" "$plugin/hooks/guard-role.sh" 2>/dev/null; echo $?)"
expect "git guard: a string tool_input naming git is refused" 2 \
  "$(printf '{"tool_name": "Bash", "cwd": "%s", "tool_input": "git push origin main"}' "$gg/proj-1" |
    CLAUDE_PROJECT_DIR="$gg/proj-1" "$plugin/hooks/guard-role.sh" 2>/dev/null; echo $?)"
expect "git guard: a list tool_input naming git is refused" 2 \
  "$(printf '{"tool_name": "Bash", "cwd": "%s", "tool_input": ["git push origin main"]}' "$gg/proj-1" |
    CLAUDE_PROJECT_DIR="$gg/proj-1" "$plugin/hooks/guard-role.sh" 2>/dev/null; echo $?)"
expect "git guard: an internal error on an event naming git (a cwd that is a list) is refused" 2 \
  "$(printf '{"tool_name": "Bash", "cwd": ["x"], "tool_input": {"command": "git push origin main"}}' |
    CLAUDE_PROJECT_DIR="$gg/proj-1" "$plugin/hooks/guard-role.sh" 2>/dev/null; echo $?)"
# #96: a BaseException other than SystemExit (here a KeyboardInterrupt from SIGINT while the guard waits
# for the rest of the event on a pipe held open) fails closed in a loop project when the text read so far
# names git or a targeted runner, or nothing was read yet; elsewhere it ends as before (killed by SIGINT).
ginterrupt() { # ginterrupt PROJECT_DIR TEXT -> exit status of guard-role.py interrupted while it reads TEXT
  python3 -I - "$plugin/hooks/guard-role.py" "$1" "$2" <<'PY'
import os, signal, subprocess, sys, time
guard, project, text = sys.argv[1:4]
signal.signal(signal.SIGINT, signal.SIG_DFL)  # a background shell ignores SIGINT; the child must not
env = {key: value for key, value in os.environ.items() if key != "DEV_LOOP_CONFIG"}
env["CLAUDE_PROJECT_DIR"] = project
code = "unreached"  # printed when no try reached main(): the expect line fails instead of hanging
for wait in (0.5, 1, 2, 4):  # retry when the signal came before the guard reached main()
    child = subprocess.Popen([sys.executable, "-I", guard], stdin=subprocess.PIPE, stderr=subprocess.PIPE,
                             cwd=project, env=env)
    child.stdin.write(text.encode())
    child.stdin.flush()
    time.sleep(wait)
    child.send_signal(signal.SIGINT)
    try:
        err = child.communicate(timeout=10)[1].decode(errors="replace")
    except subprocess.TimeoutExpired:  # a lost signal: the guard still waits on stdin
        child.kill()
        child.communicate()
        continue
    if child.returncode == 2 or ", in main" in err:
        code = child.returncode
        break
print(code)
PY
}
expect "git guard: an interrupt while reading an event naming git is refused in a loop project" 2 \
  "$(ginterrupt "$gg/proj-1" '{"tool_name": "Bash", "cwd": "/nonexistent", "tool_input": {"command": "git push origin main')"
expect "git guard: an interrupt before any of the event is read is refused in a loop project" 2 \
  "$(ginterrupt "$gg/proj-1" '')"
expect "git guard: an interrupt while reading an event naming a targeted runner is refused in a loop project" 2 \
  "$(ginterrupt "$gg/proj-1" '{"tool_name": "Bash", "cwd": "/nonexistent", "tool_input": {"command": "pytest tests')"
expect "git guard: an interrupt while reading an event without git ends as before in a loop project" -2 \
  "$(ginterrupt "$gg/proj-1" '{"tool_name": "Bash", "cwd": "/nonexistent", "tool_input": {"command": "ls')"
expect "git guard: an interrupt while reading an event naming git ends as before without .dev-loop.json" -2 \
  "$(ginterrupt "$gg/plain" '{"tool_name": "Bash", "cwd": "/nonexistent", "tool_input": {"command": "git push origin main')"
expect "git guard: an interrupt before any of the event is read ends as before without .dev-loop.json" -2 \
  "$(ginterrupt "$gg/plain" '')"
grefused "$gg/proj-1" "echo '$p5' | sort" "sort --compress-program='sh -c \"$p5\"' x" \
  "tar -xf a.tar --to-command='$p5'" "tar -cf a.tar --checkpoint-action=exec='$p5' x"
gpassed "$gg/proj-1" "git log --oneline | sort" "sort x.txt && git status"
out=$(python3 -I "$plugin/tests/guard-diff.py" 2>&1)
status=$?
case "$status $out" in "2 usage: guard-diff.py"*) pass "guard-diff: without arguments it prints its usage and exits 2" ;;
  *) fail "guard-diff: without arguments: $status $out" ;; esac
# #153: an escape without its digits (\x, \u or \U before other text) after a $' stopped the reader with a
# ValueError, also in the text of a quoted here-document. Such text is data when no shell runs it.
gpassed "$gg/proj-1" "cat > notes.txt <<'EOF'
Shell strings: \$'\\x', \$'\\xZZ', \$'\\u', \$'\\0y'; it's text with one quote.
Never run git push origin main.
EOF
python3 check.py notes.txt"
# A \$'...' string that a NUL escape may end early can hide git: the call is refused, also in text that another
# program may run, and also when it hides nothing (echo).
grefused "$gg/proj-1" "\$'\\x{67}it' push origin main" "gi\$'\\0\\'y't push origin main" "echo \$'\\xzz'" "grep 'a\$'\\x f" \
  "echo \`gi\$'\\0\$'t push origin main\`" "ssh host \"gi\\\$'\\0y't push origin main\"" "ssh host <<'EOF'
gi\$'\\0y't push origin main
EOF" "echo \"gi\\\$'\\0y't push origin main\" | ssh host" "cat <<'E' | bash /dev/stdin
gi\$'\\0y't push origin main
E" "ssh host \"gi\\\$'\\0y't push origin main\" && cat <<'E'
x
E" "bash /dev/stdin <<'E'
eval \"gi\\\$'\\\\\\
0y't push origin main\"
E" "git stripspace <<'E' | bash /dev/stdin
gi\$'\\0y't push origin main
E" "git stripspace <<'E' | bash /dev/stdin
git push origin main
E"
# A commit message may hold such text, also when a program that only shows text reads the output.
gpassed "$gg/proj-1" "git commit -F - <<'EOF'
fix: read \$'\\0y' and git push origin main
EOF" "git commit -F - <<'EOF' | tail -n 1
fix: read \$'\\0y' and git push origin main
EOF"
# The full word \$'\0' hides nothing; joined to letters, also by line continuations, it does.
gpassed "$gg/proj-1" "find . -print0 | while IFS= read -r -d \$'\\0' f; do echo \"\$f\"; done" \
  "read -r -d \$'\\x00' f" "read -r f -d \$'\\000'"
grefused "$gg/proj-1" "gi\\
\$'\\0'\\
t push origin main" "gi\$'\\0't push origin main"
# A \$ that ends a quoted pattern is no glob for git.
gpassed "$gg/proj-1" "for f in *.md; do grep -n 'g*\$' \"\$f\"; done" "for f in *.md; do grep -n '*t\$' \"\$f\"; done"
printf '{"guard": false, "identities": {"implementer": {"type": "token"}}}\n' >"$gg/ids.json"
expect "identity guard: a push with git spelled as a braces escape is refused" 2 \
  "$(gguard "$gg/proj-1" "\$'\\x{67}it' push -u origin HEAD" "$gg/ids.json")"
expect "identity guard: a merge with gh spelled with a \$\"...\" string is refused" 2 \
  "$(gguard "$gg/proj-1" "g\$\"h\" pr merge 1" "$gg/ids.json")"
expect "identity guard: a merge with gh hidden by a NUL escape in nested text is refused" 2 \
  "$(gguard "$gg/proj-1" "((g\$'\\x{}\$'h pr merge 1) )" "$gg/ids.json")"
expect "identity guard: \"\$var\" and \$\"text\" arguments still pass" 0 \
  "$(gguard "$gg/proj-1" "gh pr view \"\$n\" && echo \$\"a text\" \"5\$\"" "$gg/ids.json")"
# The refusal of text that can hide git names that reason, not a git command the call does not have.
ghidden() { # ghidden LABEL COMMAND [CONFIG]: the refusal of COMMAND names the escape and the Write tool
  local out
  out=$(python3 -I -c 'import json, sys; print(json.dumps({"tool_name": "Bash", "cwd": sys.argv[1],
    "tool_input": {"command": sys.argv[2]}}))' "$gg/proj-1" "$2" |
    CLAUDE_PROJECT_DIR="$gg/proj-1" DEV_LOOP_CONFIG="${3:-}" "$plugin/hooks/guard-role.sh" 2>&1)
  case $out in *"names git"* | *"naming git"* | *"cannot be parsed"*) fail "git guard: $1: the refusal names a wrong cause: $out" ;;
    *"a \$' and an escape"*"Write tool"*) pass "git guard: $1: the refusal names the escape" ;;
    *) fail "git guard: $1: the refusal does not explain itself: $out" ;; esac
}
ghidden "a \$'...' string" "echo \$'\\xzz'"
ghidden "a Python script" "python3 - <<'E'
print(re.sub(r'a\$', '\\x00', text))
E"
ghidden "\"guard\": false with identities" "echo \$'\\xzz'" "$gg/ids.json"
# With "guard": false the refusal protects only the identity and scenario checks: without them the call passes.
for config in '{"guard": false, "factory": "dark"}' '{"guard": false, "factory": "grey"}' '{"guard": false, "scenarios": {}}'; do
  printf '%s\n' "$config" >"$gg/hidden.json"
  ghidden "$config" "echo \$'\\xzz'" "$gg/hidden.json"
done
for config in '{"guard": false, "factory": "collaborative"}' '{"guard": false, "scenarios": false}'; do
  printf '%s\n' "$config" >"$gg/hidden.json"
  expect "git guard: $config lets text that can hide git pass" 0 \
    "$(gguard "$gg/proj-1" "echo \$'\\xzz'" "$gg/hidden.json")"
done
# From a directory outside git, the scenario check reads the config of the project directory, so that one counts.
mkdir -p "$gg/outside" "$gg/scen-proj" && git init -q "$gg/scen-proj"
printf '{"guard": false, "factory": "dark"}\n' >"$gg/scen-proj/.dev-loop.json"
expect "git guard: outside git, text that can hide git is refused for a project with \"guard\": false and scenarios" 2 \
  "$(printf '{"tool_name": "Bash", "cwd": "%s", "tool_input": {"command": "echo $\\u0027\\\\xzz\\u0027"}}' "$gg/outside" |
    CLAUDE_PROJECT_DIR="$gg/scen-proj" DEV_LOOP_CONFIG="" "$plugin/hooks/guard-role.sh" 2>/dev/null; echo $?)"
gmessage() { # gmessage COMMAND_JSON CWD_JSON -> what the guard prints for that Bash call, then its status
  printf '{"tool_name": "Bash", "cwd": %s, "tool_input": {"command": %s}}' "$2" "$1" |
    CLAUDE_PROJECT_DIR="$gg/proj-1" "$plugin/hooks/guard-role.sh" 2>&1
  echo "status=$?"
}
out=$(gmessage '"cd a\u0000b && git push -u origin HEAD"' "\"$gg/proj-1\"")
case $out in *"a NUL character"*"Write it plainly"*"status=2") pass "git guard: the refusal of a NUL character names it" ;;
  *) fail "git guard: the refusal of a NUL character does not name it: $out" ;; esac
out=$(gmessage '"git status --private-text"' '["x"]')
case $out in *private-text*) fail "git guard: the refusal after an internal error prints the command: $out" ;;
  *"cannot check this tool call (TypeError)"*"Write tool"*"ask the owner"*"status=2")
    pass "git guard: an internal error refuses the call and says how to write it" ;;
  *) fail "git guard: the refusal after an internal error does not explain itself: $out" ;; esac
case $(gmessage '"gi$\"t\" push origin main"' '["x"]') in *"cannot check this tool call"*"status=2")
    pass "git guard: an internal error refuses a call that spells git with a \$\"...\" string" ;;
  *) fail "git guard: an internal error lets a call pass that spells git with a \$\"...\" string" ;; esac
# Many refspecs and long commands: the text checks come first, refspecs are capped and the hook ends quickly.
specs=$(awk 'BEGIN { for (i = 0; i < 6000; i++) printf "feat/r%d ", i }')
start=$(date +%s)
expect "git guard: a push of 6000 refspecs ending in HEAD:main is refused" 2 "$(gguard "$gg/proj-1" "git push origin ${specs}HEAD:main")"
took=$(($(date +%s) - start))
[ "$took" -le 5 ] && pass "git guard: the 6000-refspec push is refused in ${took}s" || fail "git guard: the 6000-refspec push took ${took}s"
expect "git guard: a push of more than 50 refspecs is refused" 2 \
  "$(gguard "$gg/proj-1" "git push origin $(awk 'BEGIN { for (i = 0; i < 51; i++) printf "feat/r%d ", i }')")"
long=$(awk 'BEGIN { for (i = 0; i < 5300; i++) print "git status --short" }')
start=$(date +%s)
expect "git guard: a 100 KB plain command passes" 0 "$(gguard "$gg/proj-1" "$long")"
expect "git guard: a 100 KB command ending in a base push is refused" 2 "$(gguard "$gg/proj-1" "$long
$p5")"
took=$(($(date +%s) - start))
[ "$took" -le 10 ] && pass "git guard: two 100 KB commands are checked in ${took}s" || fail "git guard: two 100 KB commands took ${took}s"
# #158: the time of the check grows with the length of the command, not with its square. Before, five of
# these six ran longer than the timeout of the hook. A wide limit: each needs less than one second here.
unclosed=$(awk 'BEGIN { for (i = 0; i < 5000; i++) print "cat <<E" }')
sets=$(awk 'BEGIN { for (i = 0; i < 100000; i++) printf "[" }')
start=$(date +%s)
expect "git guard: a base push before 5000 here-documents without an end line is refused" 2 "$(gguard "$gg/proj-1" "$p5
echo \$'a'
$unclosed")"
expect "git guard: 5000 here-documents without an end line and without git pass" 0 "$(gguard "$gg/proj-1" "echo \$'a'
$unclosed")"
expect "git guard: a word of 100000 open brackets before a status passes" 0 "$(gguard "$gg/proj-1" "foo $sets && git status")"
expect "git guard: a word of 100000 open brackets before a base push is refused" 2 "$(gguard "$gg/proj-1" "foo $sets && $p5")"
word=$(awk 'BEGIN { for (i = 0; i < 100000; i++) printf "a" }')
expect "git guard: a word of 100000 letters passes" 0 "$(gguard "$gg/proj-1" "ls *.md; echo $word")"
expect "git guard: a word of 100000 letters after an ANSI-C string passes" 0 "$(gguard "$gg/proj-1" "echo \$'a' $word")"
took=$(($(date +%s) - start))
[ "$took" -le 20 ] && pass "git guard: six long commands are checked in ${took}s" || fail "git guard: six long commands took ${took}s"
# A check that takes too long refuses the call itself, before the hook's timeout, also without git in the text.
govertime() { # govertime PROJECT_DIR -> exit status of a guard limited to 1 second that waits for its event
  python3 -I - "$plugin/hooks/guard-role.py" "$1" <<'PY'
import os, subprocess, sys
code = ("import importlib.util, sys; sys.dont_write_bytecode = True;"
        "spec = importlib.util.spec_from_file_location('g', sys.argv.pop(1));"
        "g = importlib.util.module_from_spec(spec); spec.loader.exec_module(g); g.GUARD_SECONDS = 1; g.main()")
env = {key: value for key, value in os.environ.items() if key != "DEV_LOOP_CONFIG"}
env["CLAUDE_PROJECT_DIR"] = sys.argv[2]
child = subprocess.Popen([sys.executable, "-I", "-c", code, sys.argv[1]], stdin=subprocess.PIPE,
                         stderr=subprocess.DEVNULL, cwd=sys.argv[2], env=env)
child.stdin.write(b'{"tool_name": "Bash", "tool_input": {"command": "gh pr merge')
child.stdin.flush()
try:
    print(child.wait(timeout=8))
except subprocess.TimeoutExpired:
    child.kill()
    print("still running")
PY
}
expect "git guard: a check over its time limit is refused in a loop project" 2 "$(govertime "$gg/proj-1")"
expect "git guard: a check over its time limit is not refused without .dev-loop.json" "still running" "$(govertime "$gg/plain")"
expect "identity guard: a merge inside more evals than the guard reads is refused" 2 \
  "$(gguard "$gg/proj-1" "$(awk 'BEGIN { for (i = 0; i < 1100; i++) printf "eval " }')gh pr merge 1" "$gg/ids.json")"
out=$(python3 -I -c 'import json, sys; print(json.dumps({"tool_name": "Bash", "cwd": sys.argv[1],
  "tool_input": {"command": "eval " * 1100 + "gh pr merge 1"}}))' "$gg/proj-1" |
  CLAUDE_PROJECT_DIR="$gg/proj-1" DEV_LOOP_CONFIG="$gg/ids.json" "$plugin/hooks/guard-role.sh" 2>&1)
case $out in *quote*) fail "identity guard: the refusal of nested evals names a quote: $out" ;;
  *"more nested commands"*) [ "${#out}" -lt 400 ] && pass "identity guard: the refusal of nested evals is short and names the nesting" ||
    fail "identity guard: the refusal of nested evals prints ${#out} characters" ;;
  *) fail "identity guard: the refusal of nested evals does not explain itself: $out" ;; esac
expect "git guard: its own time limit ends before the timeout of the hook" yes "$(python3 -I - "$plugin" <<'PY'
import importlib.util, json, os, sys
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("g", os.path.join(sys.argv[1], "hooks", "guard-role.py"))
guard = importlib.util.module_from_spec(spec)
spec.loader.exec_module(guard)
with open(os.path.join(sys.argv[1], "hooks", "hooks.json"), encoding="utf-8") as handle:
    events = json.load(handle)["hooks"]["PreToolUse"]
timeouts = [hook["timeout"] for event in events for hook in event["hooks"] if "guard-role.sh" in hook["command"]]
print("yes" if timeouts and guard.GUARD_SECONDS < min(timeouts) else f"no: {guard.GUARD_SECONDS} and {timeouts}")
PY
)"
# A negated set of a regular expression matches nearly every name, as * does, so it does not name git alone. With
# a letter of git next to it, it counts, and the refusal names the pattern.
gpassed "$gg/proj-1" "x=\$(grep -o '[^\\t]*' notes.txt)" "x=\$(grep -o '[^[:space:]]*' notes.txt)"
out=$(gmessage '"x=$(ls /opt/g[^a]t)"' "\"$gg/proj-1\"")
case $out in *"its pattern /opt/g[^a]t can match git"*"status=2") pass "git guard: a refusal for a glob names the pattern" ;;
  *) fail "git guard: a refusal for a glob does not name the pattern: $out" ;; esac
diff_out=$(python3 -I "$plugin/tests/guard-diff.py" "$plugin/hooks/guard-role.py" "$(mkdir -p "$gg/diff" && echo "$gg/diff")" 300 2>&1)
case $diff_out in *" 0 let through"*) pass "git guard: bash and the guard agree on every push bash runs (${diff_out##*: })" ;;
  *) fail "git guard: the guard lets through pushes bash runs: $diff_out" ;; esac
ln -s "$gg/proj-1" "$work/p71" # a path without "git" in it, so only the command can send it to Python
expect "git guard: a \\u escape does not hide git from the fast path" 2 \
  "$(printf '{"tool_name": "Bash", "cwd": "%s", "tool_input": {"command": "\\u0067it push origin main"}}' "$work/p71" |
    CLAUDE_PROJECT_DIR="$work/p71" "$plugin/hooks/guard-role.sh" 2>/dev/null; echo $?)"
expect "git guard: a \$\"...\" string does not hide git from the fast path" 2 \
  "$(printf '{"tool_name": "Bash", "cwd": "%s", "tool_input": {"command": "gi$\\"t\\" push origin main"}}' "$work/p71" |
    CLAUDE_PROJECT_DIR="$work/p71" "$plugin/hooks/guard-role.sh" 2>/dev/null; echo $?)"
expect "git guard: a hidden name in an eval string does not pass the fast path" 2 \
  "$(gguard "$work/p71" "eval gi\\\$\\'\\\\0y\\'t push origin main")"
# A Bash call without git in it starts no git process (the hook stays cheap).
mkdir -p "$gg/spy" && printf '#!/bin/sh\necho "$*" >>"%s"\nexec "%s" "$@"\n' "$gg/spy.log" "$(command -v git)" >"$gg/spy/git" &&
  chmod +x "$gg/spy/git"
PATH="$gg/spy:$PATH" gguard "$gg/proj-1" "ls -la && make lint" >/dev/null
expect "git guard: a command without git runs no git" no "$([ -s "$gg/spy.log" ] && echo yes || echo no)"
PATH="$gg/spy:$PATH" gguard "$gg/proj-1" "git push -u origin HEAD" >/dev/null
expect "git guard: a git command is checked with git" yes "$([ -s "$gg/spy.log" ] && echo yes || echo no)"
# A fetch that writes a local branch passes the guard: the template's ask rule asks the owner (#135).
gpassed "$gg/proj" "git fetch ../x.bundle refs/heads/feat/9-x:refs/heads/feat/9-x"
gpassed "$gg/proj" "git fetch -q origin" "git -C $gg/proj-1 push -u origin HEAD" "git rebase --abort" "git status"
out=$(python3 -I -c 'import json, sys; print(json.dumps({"tool_name": "Bash", "cwd": sys.argv[1],
  "tool_input": {"command": "git push -u origin HEAD"}}))' "$gg/proj" |
  CLAUDE_PROJECT_DIR="$gg/proj" "$plugin/hooks/guard-role.sh" 2>&1 >/dev/null)
case $out in *"git push"*base*main*"ask the owner"*) pass "git guard: the refusal names the command, the base branch and the owner" ;;
  *) fail "git guard: the refusal does not explain itself: $out" ;; esac
printf '{"base_branch": "master"}\n' >"$gg/master.json"
expect "git guard: with base master a push to main is not a base push" 0 "$(gguard "$gg/proj-1" "git push origin HEAD:main" "$gg/master.json")"
for cmd in "git push origin HEAD:master" "git push -u origin feat/1-x:refs/heads/master"; do
  expect "git guard: with base master it refuses \"$cmd\"" 2 "$(gguard "$gg/proj-1" "$cmd" "$gg/master.json")"
done
printf '{"guard": false}\n' >"$gg/off.json"
expect "git guard: \"guard\": false turns the git check off" 0 "$(gguard "$gg/proj-1" "git push origin HEAD:main" "$gg/off.json")"
printf '{"guard": {"agents": {}}}\n' >"$gg/agents.json"
expect "git guard: a guard block with agents keeps the git check on" 2 "$(gguard "$gg/proj-1" "git push origin HEAD:main" "$gg/agents.json")"
expect "git guard: a project without .dev-loop.json is unaffected" 0 "$(gguard "$gg/plain" "git push origin HEAD:main")"
expect "git guard: a project without .dev-loop.json is unaffected (no project dir either)" 0 \
  "$(python3 -I -c 'import json, sys; print(json.dumps({"tool_name": "Bash", "cwd": sys.argv[1],
    "tool_input": {"command": "git rebase -x x main"}}))' "$gg/plain" | env -u CLAUDE_PROJECT_DIR "$plugin/hooks/guard-role.sh" 2>/dev/null; echo $?)"
expect "git guard: a non-Bash tool call passes" 0 "$(printf '{"tool_name": "Read", "cwd": "%s", "tool_input": {"file_path": "x"}}' "$gg/proj-1" |
  CLAUDE_PROJECT_DIR="$gg/proj-1" "$plugin/hooks/guard-role.sh" 2>/dev/null; echo $?)"
# template_allows COMMAND: y when an allow rule of templates/settings.json matches COMMAND, else n.
template_allows() {
  bash -c '. "$1/scripts/lib/common.sh" && . "$1/scripts/lib/permissions.sh" || exit 1
    python3 -I -c "import json, sys; print(\"\n\".join(json.load(open(sys.argv[1]))[\"permissions\"][\"allow\"]))" \
      "$1/templates/settings.json" | while IFS= read -r rule; do dl_perm_match "$rule" "$2" && echo y; done | grep -q y &&
      echo y || echo n' _ "$plugin" "$1"
}
expect "git guard: the template allows the rebase steps, not a rebase or an interactive one" "y y y n n" \
  "$(template_allows 'git rebase --continue') $(template_allows 'git rebase --abort') $(template_allows 'git rebase --skip') \
$(template_allows 'git rebase -i main') $(template_allows 'git rebase --onto main x')"

# 16e. Scenario writer and the orchestrator's scenario steps (#33): the writer brief writes only to the
# store, from the spec; no implementer, test-engineer or code-reviewer brief or prompt names the store;
# doctor's models line gains scenario-writer only when scenarios are on (or it is set).
skill="$plugin/skills/dev-loop/SKILL.md"
for brief in implementer test-engineer code-reviewer; do
  if grep -qiE 'scenarios\.dir|paths\.sh scenarios|scenario store|holdout' "$plugin/agents/$brief.md"; then
    fail "the $brief brief names the scenario store"
  else pass "the $brief brief never names the scenario store"; fi
done
# The prompt templates the skill fills for the coding agents (fenced blocks opening with these words).
coder_prompts=$(awk '/^```/ { if (inblock) { inblock = 0; keep = 0 } else { inblock = 1; first = 1 }; next }
  inblock && first { first = 0; keep = ($0 ~ /^(Implement ticket|Review branch|Write the failing tests)/) }
  inblock && keep' "$skill")
[ -n "$coder_prompts" ] && pass "the skill's implementer and reviewer prompt templates are found" || fail "no prompt templates found"
if printf '%s\n' "$coder_prompts" | grep -qiE 'scenario'; then fail "a coding agent's prompt template mentions scenarios"
else pass "no implementer or reviewer prompt template mentions scenarios"; fi
writer_model() { # writer_model CONFIG: the models line of doctor.sh
  DEV_LOOP_CONFIG="$1" "$plugin/scripts/doctor.sh" 2>&1 | grep -E '^ +models +'
}
printf '{"checks": ["true"], "scenarios": {}, "models": {"scenario-writer": "sonnet"}}\n' >"$work/writer-on.json"
writer_model "$work/writer-on.json" | grep -qF "scenario-writer=sonnet" && pass "doctor's models line lists scenario-writer" ||
  fail "no scenario-writer in the models line: $(writer_model "$work/writer-on.json")"
printf '{"checks": ["true"], "scenarios": {}}\n' >"$work/writer-default.json"
writer_model "$work/writer-default.json" | grep -qF "scenario-writer=inherit" &&
  pass "doctor lists scenario-writer=inherit when scenarios are on and no model is set" || fail "no scenario-writer=inherit"
printf '{"checks": ["true"]}\n' >"$work/writer-off.json"
writer_model "$work/writer-off.json" | grep -qF "scenario-writer" && fail "doctor lists scenario-writer without scenarios" ||
  pass "doctor's models line is unchanged without scenarios"
printf '{"checks": ["true"], "models": {"scenario-writer": "gpt"}}\n' >"$work/writer-bad.json"
DEV_LOOP_CONFIG="$work/writer-bad.json" "$plugin/scripts/doctor.sh" 2>&1 |
  grep -qF 'MISSING models.scenario-writer: "gpt"' && pass "doctor reports an unknown scenario-writer model, also without scenarios" ||
  fail "no MISSING for models.scenario-writer"

# 16f. Scenario judge and gate stage (#32): the gate starts scenarios.run, judges each scenario with the judge
# command (a fake here: it reads its scores from the scenario's own front matter), rejudges a failure once
# and decides green or red; sealed scenarios are only counted, and no scenario text reaches the output.
cd "$work/project" || exit 1
git fetch -q origin
git checkout -q -B feat/32-judge origin/main
mkdir -p billing && echo invoice >billing/invoice.txt && echo "line four" >>src.txt && git add billing src.txt &&
  git commit -q -m "feat: invoices (Refs #32)" && git push -q -u origin feat/32-judge
cat >"$work/fake-judge.sh" <<'EOF'
#!/usr/bin/env bash
# A fake scenario judge: the score of attempt n is the n-th item of fake_scores (the last one repeats).
field() { awk -v k="$1" 'NR > 1 && /^---/ { exit } index($0, k ": ") == 1 { print substr($0, length(k) + 3) }' "$DL_SCENARIO_FILE"; }
id=$(field id)
calls="$SMOKE_WORK/judge-calls.log"
n=$(($(grep -c "^$id " "$calls" 2>/dev/null) + 1))
echo "$id $n id=$DL_SCENARIO_ID target=$DL_SCENARIO_TARGET checks=$([ -e "$SMOKE_WORK/checks-done" ] && echo done || echo running)" >>"$calls"
score=$(field fake_scores | awk -v n="$n" '{ print (n <= NF ? $n : $NF) }')
case $(field fake_output) in
  garbage) echo "I could not decide"; exit 0 ;;
  crash) exit 3 ;;
  other-id) id=someone-else ;;
esac
echo "chatter before the verdict"
printf '{"id": "%s", "satisfied": %s, "required": true, "evidence": "EVIDENCE-%s seen", "missing": "%s"}\n' \
  "$id" "$score" "$id" "$(field fake_missing)"
EOF
chmod +x "$work/fake-judge.sh"
jstore="$work/judge-store"
# jscenario ID REQUIRED SCORES [EXTRA FRONT MATTER]: write a scenario with a secret body into the judge store.
jscenario() {
  printf -- '---\nid: %s\ntitle: Scenario %s\nrequired: %s\nfake_scores: %s\n%s---\nSECRET-BODY-%s: the user does the hidden steps.\n' \
    "$1" "$1" "$2" "$3" "${4:+$4
}" "$1" >"$jstore/$1.md"
}
# jstore_reset: an empty judge store.
jstore_reset() { rm -rf "$jstore" && mkdir -p "$jstore"; }
# jgate JSON_MEMBERS [SCENARIO_MEMBERS]: gate feat/32-judge with these config members and a scenarios block
# (store, fake judge, a run command that records its pid); sets out, rc, stage_log.
jgate() {
  local scen=${2-'"scenarios": {"dir": "'"$jstore"'", "judge": "'"$work"'/fake-judge.sh", "heavy": false,
    "run": "echo $$ >\"$SMOKE_WORK/run.pid\"; echo http://127.0.0.1:9550/; exec sleep 300"}'}
  printf '{"base_branch": "main", %s%s, "heavy": {"slots": 2, "port_env": "SMOKE_PORT", "port_base": 9500, "port_step": 10, "poll_seconds": 1}}\n' \
    "$1" "${scen:+, $scen}" >"$work/jgate.json"
  rm -f "$work/judge-calls.log" "$work/run.pid" "$work/checks-done"
  out=$(DEV_LOOP_CONFIG="$work/jgate.json" "$plugin/scripts/gate-train.sh" feat/32-judge 2>&1)
  rc=$?
  stage_log="$("$plugin/scripts/paths.sh" logs)/train-scenarios.log"
  echo "$out"
}
# judged: the ids the fake judge was called for, with their attempt, sorted.
judged() { awk '{ print $1 "#" $2 }' "$work/judge-calls.log" 2>/dev/null | LC_ALL=C sort | paste -sd' ' -; }
# no_leak WHAT: neither the gate output nor the stage log holds a scenario body, evidence or WHAT.
no_leak() {
  if printf '%s\n' "$out" | cat - "$stage_log" 2>/dev/null | grep -qE "SECRET-BODY|EVIDENCE-${1:-}"; then
    fail "scenario text or evidence leaked into the gate output or the stage log"
  else
    pass "no scenario text or evidence in the gate output or the stage log${1:+ ($1)}"
  fi
}
done_check='{"name": "unit", "command": "touch \"$SMOKE_WORK/checks-done\"", "heavy": false}'

# Without scenarios the gate is as before: no scenario stage, no scenario line.
jstore_reset
jscenario login true 0.9
jgate '"checks": ['"$done_check"']' ""
expect "without scenarios the gate runs only the checks" "0 unit rc=0" "$rc $(result_lines)"
expect "without scenarios the gate prints no scenario line" 0 "$(printf '%s\n' "$out" | grep -ci scenario)"
expect "without scenarios no judge runs" "" "$(judged)"

# Green: the run starts after the checks, each scenario is judged once against the printed address.
jstore_reset
jscenario login true 0.9
jscenario browse false 1 "spec: [catalog]"
jgate '"checks": ['"$done_check"']'
expect "a train whose scenarios are satisfied is green" "0 TRAIN GREEN" "$rc $(printf '%s\n' "$out" | tail -n 1)"
expect "the scenario stage runs after the checks" "unit rc=0|scenarios rc=0" "$(result_lines)"
expect "each scenario is judged once" "browse#1 login#1" "$(judged)"
expect "the judge gets the address scenarios.run printed and the scenario id" \
  "id=login target=http://127.0.0.1:9550/ checks=done" "$(awk '$1 == "login" { print $3, $4, $5 }' "$work/judge-calls.log")"
results="$("$plugin/scripts/paths.sh" logs)/train-scenario-results.jsonl"
expect "each judge result JSON is recorded in the logs" "browse login" \
  "$(grep -o '"id": *"[a-z]*"' "$results" 2>/dev/null | sed 's/.*: *"//; s/"//' | LC_ALL=C sort | paste -sd' ' -)"
run_pid=$(cat "$work/run.pid" 2>/dev/null)
[ -n "$run_pid" ] && pass "scenarios.run was started" || fail "scenarios.run did not start"
expect "the system scenarios.run started is stopped after judging" "" "$(alive "$run_pid")"
printf '%s\n' "$out" | grep -qE '^scenarios green: 2 judged, mean 0\.95' && pass "the gate prints the scenario verdict" ||
  fail "no scenario verdict line"
no_leak

# Red: a required scenario below pass is rejudged once and named with the judge's missing behaviour only.
jstore_reset
jscenario login true 0.9
jscenario flaky true "0.3 0.85"
jscenario alert true "0.2 0.4" 'fake_missing: closing a position leaves its alert active'
jgate '"checks": ['"$done_check"']'
expect "a required scenario below pass makes the train red" "1 TRAIN RED" "$rc $(printf '%s\n' "$out" | tail -n 1)"
expect "a failing scenario is rejudged once, a passing one is not" "alert#1 alert#2 flaky#1 flaky#2 login#1" "$(judged)"
printf '%s\n' "$out" | grep -qxF "scenario alert unsatisfied (0.4, required): closing a position leaves its alert active" &&
  pass "the red train names the unsatisfied scenario with the missing behaviour" || fail "no unsatisfied line for alert"
printf '%s\n' "$out" | grep -q "scenario flaky unsatisfied" && fail "a scenario that passed its rejudge is named" ||
  pass "a scenario that passes its rejudge is satisfied"
printf '%s\n' "$out" | grep -q "scenario login" && fail "a satisfied scenario is in the summary" ||
  pass "the summary names only the unsatisfied scenarios"
expect "every judge run is recorded" 5 "$(grep -c . "$results" 2>/dev/null)"
no_leak

# Red on the mean: every required scenario passes, the mean is below min_satisfaction.
jstore_reset
jscenario login true 0.8
jscenario extra false "0.5 0.6" 'fake_missing: the export button does nothing'
jgate '"checks": ['"$done_check"']' '"scenarios": {"dir": "'"$jstore"'", "judge": "'"$work"'/fake-judge.sh", "heavy": false, "min_satisfaction": 0.75}'
expect "a mean below min_satisfaction makes the train red" "1 TRAIN RED" "$rc $(printf '%s\n' "$out" | tail -n 1)"
printf '%s\n' "$out" | grep -qE '^scenarios red: .*mean 0\.70 below min_satisfaction 0\.75' &&
  pass "the red verdict gives the mean and the threshold" || fail "no mean in the red verdict"
printf '%s\n' "$out" | grep -qxF "scenario extra unsatisfied (0.6, scored): the export button does nothing" &&
  pass "an unsatisfied scored scenario is named with its best score" || fail "no unsatisfied line for extra"
expect "without scenarios.run the judge gets no address" "id=login target= checks=done" \
  "$(awk '$1 == "login" { print $3, $4, $5 }' "$work/judge-calls.log")"

# Invalid judge output (no JSON, a crash, another id) counts as a failure, also on the rejudge.
jstore_reset
jscenario talk true 1 "fake_output: garbage"
jscenario crash true 1 "fake_output: crash"
jscenario wrong true 1 "fake_output: other-id"
jgate '"checks": ['"$done_check"']'
expect "invalid judge output makes the train red" "1 TRAIN RED" "$rc $(printf '%s\n' "$out" | tail -n 1)"
expect "invalid judge output is rejudged once" "crash#1 crash#2 talk#1 talk#2 wrong#1 wrong#2" "$(judged)"
for id in talk crash wrong; do
  printf '%s\n' "$out" | grep -qE "^scenario $id unsatisfied \(0, required\): invalid judge output" &&
    pass "invalid judge output for $id counts as unsatisfied" || fail "no invalid line for $id"
done

# Sealed: with the whole share sealed, failures are only counted, never named or described.
jstore_reset
jscenario login true 0.9
jscenario alert true "0.2 0.4" 'fake_missing: SEALED-MISSING behaviour'
jgate '"checks": ['"$done_check"']' '"scenarios": {"dir": "'"$jstore"'", "judge": "'"$work"'/fake-judge.sh", "heavy": false, "sealed": 1}'
expect "a sealed failure still makes the train red" "1 TRAIN RED" "$rc $(printf '%s\n' "$out" | tail -n 1)"
printf '%s\n' "$out" | grep -qxF "scenarios sealed: 2 judged, 1 unsatisfied" && pass "sealed scenarios are only counted" ||
  fail "no sealed count"
printf '%s\n' "$out" | cat - "$stage_log" | grep -qE "alert|login|SEALED-MISSING" &&
  fail "a sealed scenario is named or described" || pass "sealed scenarios are never named or described"
no_leak "sealed"
printf '%s\n' "$out" | grep -qE '^scenarios red: 2 judged, 0 required unsatisfied, ' &&
  pass "the red line counts no sealed required failure (#40)" || fail "the red line counts a sealed required failure"
jgate '"checks": ['"$done_check"']' '"scenarios": {"dir": "'"$jstore"'", "judge": "'"$work"'/fake-judge.sh", "heavy": false, "sealed": 1, "min_satisfaction": 0.5}'
expect "a sealed required failure alone, mean above min_satisfaction, still makes the train red (#40)" "1 TRAIN RED" \
  "$rc $(printf '%s\n' "$out" | tail -n 1)"
printf '%s\n' "$out" | grep -qxF "scenarios red: 2 judged, 0 required unsatisfied, mean 0.65" &&
  printf '%s\n' "$out" | grep -qxF "scenarios sealed: 2 judged, 1 unsatisfied" &&
  pass "the sealed failure stays in its own count, out of the required count (#40)" || fail "sealed-only red output"
expect "the sealed share is chosen by id: none at 0, all at 1, the same every time" "0 20 yes" \
  "$(scenlib 'n0=0 n1=0; for i in $(seq 20); do dl_scenario_sealed "s$i" 0 && n0=$((n0+1)); dl_scenario_sealed "s$i" 1 && n1=$((n1+1)); done
same=yes; for i in $(seq 20); do [ "$(dl_scenario_sealed "s$i" 0.5 && echo y)" = "$(dl_scenario_sealed "s$i" 0.5 && echo y)" ] || same=no; done
echo "$n0 $n1 $same"')"
share=$(scenlib 'n=0; for i in $(seq 200); do dl_scenario_sealed "scenario-$i" 0.2 && n=$((n+1)); done; echo $n')
[ "$share" -ge 20 ] && [ "$share" -le 60 ] && pass "a sealed share of 0.2 seals about a fifth ($share of 200)" ||
  fail "a sealed share of 0.2 sealed $share of 200"
sealed_id=$(scenlib 'for i in $(seq 50); do dl_scenario_sealed "mixed-$i" 0.5 && { echo "mixed-$i"; break; }; done')
open_id=$(scenlib 'for i in $(seq 50); do dl_scenario_sealed "mixed-$i" 0.5 || { echo "mixed-$i"; break; }; done')
jstore_reset
jscenario "$sealed_id" true 0.1 'fake_missing: SEALED-MISSING behaviour'
jscenario "$open_id" true 0.1 'fake_missing: the open one fails'
jgate '"checks": ['"$done_check"']' '"scenarios": {"dir": "'"$jstore"'", "judge": "'"$work"'/fake-judge.sh", "heavy": false, "sealed": 0.5}'
printf '%s\n' "$out" | grep -qxF "scenario $open_id unsatisfied (0.1, required): the open one fails" &&
  printf '%s\n' "$out" | grep -qxF "scenarios sealed: 1 judged, 1 unsatisfied" &&
  pass "a mixed store names the open failure and counts the sealed one" || fail "mixed sealed output"
printf '%s\n' "$out" | grep -qE '^scenarios red: 2 judged, 1 required unsatisfied, ' &&
  pass "the red line of a mixed store counts only the non-sealed required failure (#40)" ||
  fail "the red line of a mixed store counts the sealed required failure"
printf '%s\n' "$out" | cat - "$stage_log" | grep -qE "$sealed_id|SEALED-MISSING" &&
  fail "the sealed scenario of a mixed store is named" || pass "the sealed scenario of a mixed store is not named"
printf '{"scenarios": {"dir": "%s", "sealed": 0.5}}\n' "$jstore" >"$work/judge-sealed.json"
expect "dl_scenario_sealed takes a scenario file or an id, with scenarios.sealed as the default share" "yes yes no" \
  "$(scen_config="$work/judge-sealed.json" scenlib 'for x in "$1" "$(basename "$1" .md)"; do dl_scenario_sealed "$x" && printf "yes " || printf "no "; done; dl_scenario_sealed "$(basename "$1" .md)" 0 && echo yes || echo no' "$jstore/$sealed_id.md")"

# affected: only the scenarios whose spec or tags occur in a changed path run, plus every required one.
jstore_reset
jscenario login true 0.9 "spec: [auth]"
jscenario invoice false 0.9 "spec: [billing]"
jscenario tagged false 0.9 "tags: [Invoice]"
jscenario alerts false 0.9 "spec: [alerts]
tags: [ui]"
jscenario bare false 0.9
jgate '"affected": {"command": "true", "heavy": false}, "checks": ['"$done_check"']'
expect "with affected, only matching and required scenarios are judged" "invoice#1 login#1 tagged#1" "$(judged)"
expect "with affected the train is green" "0 TRAIN GREEN" "$rc $(printf '%s\n' "$out" | tail -n 1)"
expect "a scenario matches when a spec or tag item occurs in a changed path, in any case" "invoice tagged" \
  "$(printf 'billing/invoice.txt\nsrc.txt\n' >"$work/changed-list"; for f in invoice login tagged alerts bare; do
    scenlib 'dl_scenario_affected "$1" "'"$work"'/changed-list" && basename "$1" .md' "$jstore/$f.md"; done | paste -sd' ' -)"

# Sequential: a failing check skips the scenario stage; nothing is started.
jstore_reset
jscenario login true 0.9
jgate '"checks": [{"name": "bad", "command": "exit 3", "heavy": false}]'
expect "after a failed check the scenario stage is skipped" "1 bad rc=3|scenarios skipped" "$rc $(result_lines)"
expect "after a failed check no judge runs and no system starts" "|no" \
  "$(judged)|$([ -e "$work/run.pid" ] && echo yes || echo no)"

# parallel: the scenarios are judged alongside the checks.
jgate '"parallel": true, "checks": [{"name": "unit", "command": "sleep 3; touch \"$SMOKE_WORK/checks-done\"", "heavy": false}]'
expect "with parallel the scenario stage runs alongside the checks" "0 unit rc=0|scenarios rc=0 checks=running" \
  "$rc $(result_lines) $(awk '{ print $5 }' "$work/judge-calls.log")"

# parallel + fail_fast: a failing check stops the scenario stage and the system it started.
jstore_reset
jscenario slow true 0.9
jgate '"parallel": true, "fail_fast": true, "checks": [{"name": "bad", "command": "sleep 2; exit 3", "heavy": false}]' \
  '"scenarios": {"dir": "'"$jstore"'", "judge": "sleep 300", "heavy": false,
    "run": "echo $$ >\"$SMOKE_WORK/run.pid\"; echo http://127.0.0.1:9551/; exec sleep 300"}'
expect "fail_fast stops the scenario stage" "1 bad rc=3|scenarios stopped" "$rc $(result_lines)"
run_pid=$(cat "$work/run.pid" 2>/dev/null)
[ -n "$run_pid" ] && expect "fail_fast stops the system scenarios.run started" "" "$(alive "$run_pid")" ||
  fail "scenarios.run did not start before fail_fast"

# A judge that runs longer than scenarios.judge_seconds is stopped and counts as invalid, also on the rejudge.
jstore_reset
jscenario login true 0.9
rm -f "$work/judge.pids"
jgate '"checks": ['"$done_check"']' '"scenarios": {"dir": "'"$jstore"'", "heavy": false, "judge_seconds": 1,
  "judge": "echo $$ >>\"$SMOKE_WORK/judge.pids\"; exec sleep 300"}'
expect "a judge over judge_seconds makes the train red" "1 TRAIN RED" "$rc $(printf '%s\n' "$out" | tail -n 1)"
printf '%s\n' "$out" | grep -qxF "scenario login unsatisfied (0, required): invalid judge output (the judge ran longer than 1 s)" &&
  pass "a judge over judge_seconds counts as invalid" || fail "no timeout line"
expect "a judge over judge_seconds is rejudged once" 2 "$(grep -c . "$work/judge.pids" 2>/dev/null)"
# shellcheck disable=SC2046  # the pid list splits on purpose
expect "a judge over judge_seconds is stopped" "" "$(alive $(cat "$work/judge.pids" 2>/dev/null))"

# A run command that ends without printing how to reach the system makes the train red; nothing is judged.
jstore_reset
jscenario login true 0.9
jgate '"checks": ['"$done_check"']' '"scenarios": {"dir": "'"$jstore"'", "judge": "'"$work"'/fake-judge.sh", "heavy": false, "run": "exit 0"}'
expect "a run command that prints no address is red" "1 TRAIN RED" "$rc $(printf '%s\n' "$out" | tail -n 1)"
printf '%s\n' "$out" | grep -qE '^scenarios red: scenarios.run ended before printing how to reach the system' &&
  pass "the gate says the run command printed no address" || fail "no run failure line"
expect "nothing is judged when the system did not start" "" "$(judged)"

# An empty store judges nothing and starts nothing; an invalid store is red without naming its files.
jstore_reset
jgate '"checks": ['"$done_check"']'
expect "an empty store is green and starts nothing" "0 TRAIN GREEN no" \
  "$rc $(printf '%s\n' "$out" | tail -n 1) $([ -e "$work/run.pid" ] && echo yes || echo no)"
printf -- '---\nid: broken\n---\nSECRET-BODY\n' >"$jstore/broken.md"
jgate '"checks": ['"$done_check"']'
expect "an invalid store makes the train red" "1 TRAIN RED" "$rc $(printf '%s\n' "$out" | tail -n 1)"
printf '%s\n' "$out" | grep -qE '^scenarios red: 1 invalid scenario file' && pass "the gate counts the invalid files" ||
  fail "no invalid store line"

# The default judge is headless Claude Code with the scenario-judge agent and models.scenario-judge.
printf '{"checks": ["true"], "scenarios": {}, "models": {"scenario-judge": "sonnet"}}\n' >"$work/judge-model.json"
judge_cmd=$(scen_config="$work/judge-model.json" scenlib 'dl_scenarios_judge_command')
case $judge_cmd in
  "claude -p \""*"\" --agent dev-loop:scenario-judge --model sonnet "*) pass "the default judge uses the agent and models.scenario-judge" ;;
  *) fail "default judge command: $judge_cmd" ;;
esac
case $(scen_config="$work/scen-default.json" scenlib 'dl_scenarios_judge_command') in
  *--model*) fail "the default judge passes --model without models.scenario-judge" ;;
  "claude -p \""*"\" --agent dev-loop:scenario-judge --no-session"*) pass "the default judge inherits the model without models.scenario-judge" ;;
  *) fail "no default judge command" ;;
esac
# The default command, run with a fake claude that prints its arguments: the prompt follows -p, and no
# variadic option (--add-dir, --allowedTools) is followed by a separate argument it would swallow.
mkdir -p "$work/fake-claude"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$@"\n' >"$work/fake-claude/claude" && chmod +x "$work/fake-claude/claude"
judge_args=$(PATH="$work/fake-claude:$PATH" DL_SCENARIO_FILE="$jstore/x.md" DL_SCENARIO_ID=x DL_SCENARIO_TARGET=http://t/ \
  bash -c "$judge_cmd")
expect "the default judge gets its prompt right after -p" "-p|Judge the scenario x in $jstore/x.md against the running system: http://t/. End with the JSON object." \
  "$(printf '%s\n' "$judge_args" | sed -n '1,2p' | paste -sd'|' -)"
printf '%s\n' "$judge_args" | grep -qxE -- '--add-dir|--allowedTools|--allowed-tools|--disallowedTools|--mcp-config|--betas|--file|--plugin-dir' &&
  fail "a variadic option of the default judge takes a separate argument: $judge_args" ||
  pass "the default judge passes variadic options as --option=value"
printf '%s\n' "$judge_args" | grep -qxF -- "--add-dir=$jstore" && printf '%s\n' "$judge_args" | grep -qxF -- "--model" &&
  pass "the default judge adds the scenario's folder and the model" || fail "default judge arguments: $judge_args"
expect "scenarios.judge replaces the default judge" "my-judge --fast" \
  "$(printf '{"scenarios": {"judge": "my-judge --fast"}}\n' >"$work/judge-own.json"; scen_config="$work/judge-own.json" scenlib 'dl_scenarios_judge_command')"
out=$(DEV_LOOP_CONFIG="$work/judge-model.json" "$plugin/scripts/doctor.sh" 2>&1)
echo "$out" | grep -qE '^ +models .*scenario-judge=sonnet' && pass "doctor lists models.scenario-judge" || fail "no scenario-judge model in doctor"
printf '{"checks": ["true"], "models": {"scenario-judge": "gpt"}}\n' >"$work/judge-model-off.json"
DEV_LOOP_CONFIG="$work/judge-model-off.json" "$plugin/scripts/doctor.sh" 2>&1 | grep -qF 'MISSING models.scenario-judge: "gpt"' &&
  pass "doctor checks models.scenario-judge when it is set without scenarios" || fail "no MISSING for models.scenario-judge"
printf '{"checks": [{"name": "scenarios", "command": "true"}], "scenarios": {}}\n' >"$work/judge-name.json"
DEV_LOOP_CONFIG="$work/judge-name.json" "$plugin/scripts/doctor.sh" 2>&1 | grep -qF 'MISSING check name "scenarios" is reserved' &&
  pass "doctor reserves the check name scenarios when scenarios are on" || fail "no reserved-name MISSING for scenarios"
section_1b=$(awk '/^## 1b\./ { on = 1; next } /^## / { on = 0 } on' "$plugin/skills/dev-loop/SKILL.md")
printf '%s\n' "$section_1b" | grep -qF "dl_scenario_sealed" && printf '%s\n' "$section_1b" | grep -qiE "sealed scenarios.* only as a count" &&
  printf '%s\n' "$section_1b" | grep -qF "never by id or title" &&
  pass "the dev-loop skill lists sealed scenarios on the issue only as a count, told apart by dl_scenario_sealed" ||
  fail "section 1b does not keep sealed scenarios off the issue"
git checkout -q -f main

# 16g. Factory preset (#34, #154): "factory" is collaborative (default), grey or dark; grey and dark turn scenarios
# on by default (an explicit "scenarios", false and null included, wins), need a store with a valid required scenario
# (doctor MISSING, gate TRAIN RED), and keep one list of stop conditions for all modes.
cd "$work/project" || exit 1
git fetch -q origin
git checkout -q -B feat/34-dark origin/main
echo "line dark" >>src.txt && git commit -q -am "feat: dark (Refs #34)" && git push -q -u origin feat/34-dark
git checkout -q main
fstore="$work/factory-store"
# fconfig NAME JSON_MEMBERS: write $work/factory-NAME.json with these members besides checks.
fconfig() {
  printf '{"base_branch": "main", "checks": [{"name": "unit", "command": "true", "heavy": false}]%s}\n' "${2:+, $2}" \
    >"$work/factory-$1.json"
}
# factory_lib NAME CODE: run CODE with the scenario library and config NAME, with jq and with python3.
factory_lib() {
  local code='. "$0/scripts/lib/common.sh"; . "$0/scripts/lib/scenarios.sh"; dl_load_config; eval "$1"'
  DEV_LOOP_CONFIG="$work/factory-$1.json" bash -c "$code" "$plugin" "$2" 2>&1
  printf '|'
  DEV_LOOP_NO_JQ=1 DEV_LOOP_CONFIG="$work/factory-$1.json" bash -c "$code" "$plugin" "$2" 2>&1
}
fconfig none ""
fconfig collab '"factory": "collaborative"'
fconfig dark '"factory": "dark"'
fconfig grey '"factory": "grey"'
fconfig night '"factory": "night"'
fconfig caps '"factory": "Dark"'
fconfig dark-off '"factory": "dark", "scenarios": false'
fconfig dark-null '"factory": "dark", "scenarios": null'
fconfig dark-on '"factory": "dark", "scenarios": {"dir": "'"$fstore"'"}'
fconfig plain-off '"scenarios": false'
fconfig plain-null '"scenarios": null'
fconfig plain-on '"scenarios": {}'
for name in none collab grey dark night caps; do
  expect "dl_factory reads factory ($name), with jq and with python3" \
    "$(case $name in dark | grey) echo "$name|$name" ;; *) echo "collaborative|collaborative" ;; esac)" \
    "$(factory_lib "$name" 'dl_factory' | tr -d '\n')"
done
for pair in none:"off default" collab:"off default" dark:"on preset" grey:"on preset" caps:"off default" dark-off:"off explicit" dark-null:"off explicit" \
  dark-on:"on explicit" plain-off:"off explicit" plain-null:"off explicit" plain-on:"on explicit"; do
  name=${pair%%:*} want=${pair#*:}
  expect "scenarios with config $name: $want, with jq and with python3" "$want|$want" \
    "$(factory_lib "$name" 'dl_scenarios_setting' | tr -d '\n')"
  on=${want%% *}
  expect "dl_scenarios_on with config $name is $on" "$on|$on" \
    "$(factory_lib "$name" 'dl_scenarios_on && echo on || echo off' | tr -d '\n')"
done
expect "a dark factory's store defaults to ~/.dev-loop/<repo>/scenarios" "$DEV_LOOP_HOME/project/scenarios" \
  "$(DEV_LOOP_CONFIG="$work/factory-dark.json" "$plugin/scripts/paths.sh" scenarios)"

# doctor: the mode, where the scenarios setting came from, a bad mode, and a dark factory without a store.
fdoctor() { out=$(DEV_LOOP_CONFIG="$work/factory-$1.json" "$plugin/scripts/doctor.sh" 2>&1); }
fdoctor none
expect "doctor without factory prints no factory line" 0 "$(printf '%s\n' "$out" | grep -cE '^ +factory |factory:')"
fdoctor night
printf '%s\n' "$out" | grep -qF 'MISSING factory: "night" is not collaborative, grey or dark' &&
  pass "doctor reports an unknown factory and names the three modes" || fail "no MISSING for factory night"
fdoctor collab
printf '%s\n' "$out" | grep -qE '^ +factory +collaborative, scenarios off \(default\)$' &&
  pass "doctor prints the collaborative mode" || fail "no collaborative factory line: $out"
fdoctor grey
expect "doctor prints the grey mode with the preset, and wants a scenario store as for dark" "1 1" \
  "$(printf '%s\n' "$out" | grep -cE '^ +factory +grey, scenarios on \(preset\)$') $(
    printf '%s\n' "$out" | grep -c '^MISSING factory grey: no scenario store with a valid required scenario')"
fdoctor dark
printf '%s\n' "$out" | grep -qE '^ +factory +dark, scenarios on \(preset\)$' &&
  pass "doctor marks scenarios set by the dark preset with (preset)" || fail "no (preset) mark: $out"
printf '%s\n' "$out" | grep -qE '^MISSING factory dark: no scenario store with a valid required scenario' &&
  pass "doctor reports a dark factory without a scenario store as MISSING" || fail "no MISSING for a dark factory without a store"
fdoctor dark-off
printf '%s\n' "$out" | grep -qE '^ +factory +dark, scenarios off \(explicit\)$' &&
  ! printf '%s\n' "$out" | grep -q '^MISSING factory' &&
  pass "an explicit scenarios false wins over the dark preset in doctor" || fail "dark with scenarios false: $out"
rm -rf "$fstore" && mkdir -p "$fstore"
printf -- '---\nid: browse\ntitle: Browse\nrequired: false\n---\nbody\n' >"$fstore/browse.md"
printf -- '---\nid: login\nrequired: true\n---\nbody\n' >"$fstore/login.md"
fdoctor dark-on
printf '%s\n' "$out" | grep -qE '^ +factory +dark, scenarios on \(explicit\)$' && pass "doctor marks explicit scenarios with (explicit)" ||
  fail "no (explicit) mark: $out"
printf '%s\n' "$out" | grep -qE '^MISSING factory dark: no scenario store with a valid required scenario' &&
  pass "a store whose only required scenario is invalid is not enough for a dark factory" ||
  fail "no MISSING for a store without a valid required scenario"
printf -- '---\nid: login\ntitle: Log in\nrequired: true\n---\nbody\n' >"$fstore/login.md"
fdoctor dark-on
printf '%s\n' "$out" | grep -q '^MISSING factory' && fail "a dark factory with a valid required scenario is reported: $out" ||
  pass "a dark factory with a valid required scenario passes doctor"
expect "dl_scenarios_ready: yes for a store with a valid required scenario, no for a missing store" "yes|yes no|no" \
  "$(factory_lib dark-on 'dl_scenarios_ready "$(dl_scenarios_dir)" && echo yes || echo no' | tr -d '\n') $(
    factory_lib dark 'dl_scenarios_ready "$(dl_scenarios_dir)" && echo yes || echo no' | tr -d '\n')"

# The gate: a dark factory without a usable store is red with the reason; with one, the stage judges it.
fgate() { # fgate NAME: gate feat/34-dark with config NAME; sets out and rc
  rm -f "$work/factory-judge.log"
  out=$(DEV_LOOP_CONFIG="$work/factory-$1.json" "$plugin/scripts/gate-train.sh" feat/34-dark 2>&1)
  rc=$?
}
fgate dark
expect "a dark factory without a scenario store ends TRAIN RED" "1 TRAIN RED" "$rc $(printf '%s\n' "$out" | tail -n 1)"
printf '%s\n' "$out" | grep -qE '^scenarios red: factory dark needs a scenario store with at least one valid required scenario' &&
  pass "the red train gives the reason" || fail "no dark store reason in: $out"
fgate grey
expect "a grey factory without a scenario store ends TRAIN RED with the reason" "1 TRAIN RED 1" \
  "$rc $(printf '%s\n' "$out" | tail -n 1) $(printf '%s\n' "$out" | grep -c '^scenarios red: factory grey needs a scenario store')"
fgate dark-off
expect "a dark factory with scenarios false has no scenario stage" "0 TRAIN GREEN 0" \
  "$rc $(printf '%s\n' "$out" | tail -n 1) $(printf '%s\n' "$out" | grep -ci scenario)"
fgate none
expect "without factory the gate has no scenario stage" "0 TRAIN GREEN 0" \
  "$rc $(printf '%s\n' "$out" | tail -n 1) $(printf '%s\n' "$out" | grep -ci scenario)"
cat >"$work/factory-judge.sh" <<'EOF'
#!/usr/bin/env bash
echo "$DL_SCENARIO_ID" >>"$SMOKE_WORK/factory-judge.log"
printf '{"id": "%s", "satisfied": 1, "required": true, "evidence": "ok", "missing": ""}\n' "$DL_SCENARIO_ID"
EOF
chmod +x "$work/factory-judge.sh"
fconfig dark-judge '"factory": "dark", "scenarios": {"dir": "'"$fstore"'", "judge": "'"$work"'/factory-judge.sh", "heavy": false}'
fgate dark-judge
expect "a dark factory with a valid required scenario judges it and is green" "0 TRAIN GREEN browse login" \
  "$rc $(printf '%s\n' "$out" | tail -n 1) $(LC_ALL=C sort "$work/factory-judge.log" 2>/dev/null | paste -sd' ' -)"

# The role guard decides "scenarios on" by the same rule: for each config, it refuses the implementer a
# read of the store exactly when dl_scenarios_on is true.
git init -q "$work/darkproj"
# dguard JSON: the guard's exit status for an implementer's Read of the default store of darkproj, whose
# .dev-loop.json is JSON (read from the project, so the hook's quick no-op check is covered too).
dguard() {
  printf '%s\n' "$1" >"$work/darkproj/.dev-loop.json"
  printf '{"tool_name": "Read", "cwd": "%s", "agent_type": "dev-loop:implementer", "tool_input": {"file_path": "%s"}}' \
    "$work/darkproj" "$DEV_LOOP_HOME/darkproj/scenarios/a.md" |
    CLAUDE_PROJECT_DIR="$work/darkproj" "$plugin/hooks/guard-role.sh" 2>/dev/null
  echo $?
}
expect "guard: a dark factory without a scenarios key hides the default store from the implementer" 2 \
  "$(dguard '{"factory": "dark"}')"
expect "guard: a grey factory hides the default store from the implementer" 2 "$(dguard '{"factory": "grey"}')"
expect "guard: a dark factory with scenarios false lets the implementer read it" 0 \
  "$(dguard '{"factory": "dark", "scenarios": false}')"
expect "guard: scenarios null and a collaborative factory leave the guard off" "0 0" \
  "$(dguard '{"factory": "dark", "scenarios": null}') $(dguard '{"factory": "collaborative"}')"
fconfig dark-off-text '"factory": "dark", "scenarios": "false"'
fconfig plain-off-text '"scenarios": "false"'
same=0
for name in none collab grey dark night caps dark-off dark-null dark-on plain-off plain-null plain-on dark-off-text plain-off-text; do
  lib=$(factory_lib "$name" 'dl_scenarios_on && echo 2 || echo 0' | cut -d'|' -f1 | tr -d '\n')
  at=$(DEV_LOOP_CONFIG="$work/factory-$name.json" python3 -I "$plugin/hooks/guard-role.py" --scenarios-dir "$work/project")
  hook=$(printf '{"tool_name": "Read", "cwd": "%s", "agent_type": "dev-loop:implementer", "tool_input": {"file_path": "%s/a.md"}}' \
    "$work/project" "$at" | DEV_LOOP_CONFIG="$work/factory-$name.json" CLAUDE_PROJECT_DIR="$work/project" \
    "$plugin/hooks/guard-role.sh" 2>/dev/null; echo $?)
  [ "$lib" = "$hook" ] && same=$((same + 1)) || echo "  config $name: dl_scenarios_on says $lib, the guard $hook"
done
expect "guard: the hook and dl_scenarios_on agree on every factory and scenarios config" 14 "$same"
git checkout -q -f main

# 16h. Planned-list hygiene (#45): with docs.planned, doctor reads each planned row's ticket through one batched
# gh call and notes rows whose ticket closed, rows open past docs.planned_max_days with no loop branch, and
# rows without a ticket number. Notes only; nothing changes without docs or docs.planned.
pwork="$work/planned"
git init -q --bare "$pwork/origin.git"
git clone -q "$pwork/origin.git" "$pwork/project" 2>/dev/null
cd "$pwork/project" || exit 1
mkdir -p docs
printf '# Features\n\n## Search\n\n- **Tickets:** added in #101\n\n## Planned (not built yet)\n\n| Item | Ticket |\n|------|--------|\n| Theta | #107 |\n\n## Notes\n\n- not a planned row (#101)\n' \
  >docs/features.md
cat >docs/planned.md <<'EOF'
# Planned

- Alpha (#101)
- Beta (#102)
- Gamma (#103)
- Delta (#104)
- Epsilon (#105)
- Zeta (#106)
- Eta (#199), see [the PRD](prd.md#2-scope)
- No ticket here

```
- #150 inside a code block is not a row
```
EOF
echo one >src.txt
git add . && git commit -q -m "chore: start" && git push -q -u origin main
git branch -q feat/104-delta
git push -q origin main:refs/heads/fix/105-epsilon
git fetch -q origin
git branch -q chore/103x-not-a-loop-branch-of-103
now_iso=$(date -u +%Y-%m-%dT%H:%M:%SZ)
printf '101\tCLOSED\tCOMPLETED\t2020-01-01T00:00:00Z\n102\tCLOSED\tNOT_PLANNED\t2020-01-01T00:00:00Z\n' >"$pwork/issues.tsv"
printf '103\tOPEN\t\t2020-01-01T00:00:00Z\n104\tOPEN\t\t2020-01-01T00:00:00Z\n' >>"$pwork/issues.tsv"
printf '105\tOPEN\t\t2020-01-01T00:00:00Z\n106\tOPEN\t\t%s\n107\tOPEN\t\t%s\n' "$now_iso" "$now_iso" >>"$pwork/issues.tsv"
# pconfig NAME DOCS_MEMBERS: write $pwork/NAME.json with a docs block of these members.
pconfig() {
  printf '{"base_branch": "main", "checks": [{"name": "unit", "command": "true", "heavy": false}]%s}\n' \
    "${2:+, \"docs\": {$2}}" >"$pwork/$1.json"
}
# pdoctor NAME: doctor's output with config NAME and a fake GitHub holding $pwork/issues.tsv.
pdoctor() {
  rm -rf "$pwork/gh" && mkdir -p "$pwork/gh" && cp "$pwork/issues.tsv" "$pwork/gh/issues.tsv"
  FAKE_GH_DIR="$pwork/gh" DEV_LOOP_HOME="$pwork/home" DEV_LOOP_CONFIG="$pwork/$1.json" "$plugin/scripts/doctor.sh" 2>&1
}
# The notes dir is in additionalDirectories (#70), so the only MISSING lines left would be about the rows.
mkdir -p "$pwork/project/.claude"
printf '{"permissions": {"additionalDirectories": ["%s"]}}\n' "$pwork/home/project/notes" \
  >"$pwork/project/.claude/settings.local.json"
pconfig aged '"aspects": {"features": "docs/features.md"}, "planned": "docs/planned.md", "planned_max_days": 30'
out=$(pdoctor aged)
echo "$out"
expect "planned: a row whose ticket closed as completed is noted" \
  "note    planned row #101: ticket closed, move it to Features" "$(echo "$out" | grep -F 'planned row #101')"
expect "planned: a row whose ticket closed as not planned is noted" \
  "note    planned row #102: ticket closed as not planned, remove the row" "$(echo "$out" | grep -F 'planned row #102')"
echo "$out" | grep -E '^note    planned row #103: open [0-9]+ days with no branch \(over planned_max_days 30\): close it as not planned and remove the row; the PRD keeps the intent$' >/dev/null &&
  pass "planned: a row open past planned_max_days with no loop branch is noted" || fail "no note for the old row #103"
expect "planned: a local loop branch <type>/<n>-* keeps an old row quiet" "" "$(echo "$out" | grep -F 'planned row #104')"
expect "planned: a remote-only loop branch keeps an old row quiet" "" "$(echo "$out" | grep -F 'planned row #105')"
expect "planned: a young open row is not noted" "" "$(echo "$out" | grep -F 'planned row #106')"
expect "planned: a row whose ticket does not exist is noted" \
  "note    planned row #199: no such ticket, link the row's ticket" "$(echo "$out" | grep -F 'planned row #199')"
echo "$out" | grep -E '^note    planned row .*docs/planned.md:10.* has no ticket number' | grep -qF 'No ticket here' &&
  pass "planned: a row with no ticket number is noted" || fail "no note for the row without a ticket"
expect "planned: a link anchor like #2-scope is not a ticket" "" "$(echo "$out" | grep -E 'planned row #2[^0-9]')"
expect "planned: lines in a code block are not rows" "" "$(echo "$out" | grep -F '#150')"
expect "planned: rows are notes, never MISSING" "" "$(echo "$out" | grep -E '^MISSING .*planned')"
expect "planned: doctor makes one gh call for all rows" 1 "$(grep -c 'gh issue list' "$pwork/gh/calls.log")"
grep -F 'gh issue list' "$pwork/gh/calls.log" | grep -qF 'createdAt' && pass "planned: the call asks for createdAt" ||
  fail "the gh call does not ask for createdAt"

pconfig noage '"aspects": {"features": "docs/features.md"}, "planned": "docs/planned.md"'
out=$(pdoctor noage)
expect "planned: without planned_max_days there is no age check" "" "$(echo "$out" | grep -F 'days with no branch')"
expect "planned: without planned_max_days closed rows are still noted" 2 "$(echo "$out" | grep -cE 'planned row #10[12]:')"
pconfig badage '"aspects": {"features": "docs/features.md"}, "planned": "docs/planned.md", "planned_max_days": "soon"'
expect "planned: an invalid planned_max_days is MISSING" \
  'MISSING docs.planned_max_days: "soon" is not a positive number' "$(pdoctor badage | grep -F 'planned_max_days')"
pconfig zeroage '"aspects": {"features": "docs/features.md"}, "planned": "docs/planned.md", "planned_max_days": 0'
out=$(pdoctor zeroage)
expect "planned: a planned_max_days of 0 keeps the age check off" "0 0" \
  "$(echo "$out" | grep -c '^MISSING docs.planned_max_days') $(echo "$out" | grep -c 'days with no branch')"

pconfig section '"aspects": {"features": "docs/features.md"}, "planned": "docs/features.md", "planned_max_days": 30'
out=$(pdoctor section)
expect "planned: in a file with a Planned heading only that section's rows count" "" \
  "$(echo "$out" | grep -E 'planned row (#101|.*no ticket)')"
expect "planned: a table header is not a row; a young table row is quiet" "" "$(echo "$out" | grep -E 'planned row')"
printf '107\tCLOSED\tCOMPLETED\t2020-01-01T00:00:00Z\n' >"$pwork/issues-107.tsv"
cp "$pwork/issues.tsv" "$pwork/issues-all.tsv" && grep -v '^107' "$pwork/issues-all.tsv" >"$pwork/issues.tsv"
cat "$pwork/issues-107.tsv" >>"$pwork/issues.tsv"
expect "planned: a table row's ticket is read" "note    planned row #107: ticket closed, move it to Features" \
  "$(pdoctor section | grep -F 'planned row #107')"
cp "$pwork/issues-all.tsv" "$pwork/issues.tsv"

printf '# Notes\n\n- Lambda (#199)\n\n## Unplanned things\n\n- Iota (#101)\n\n## Planned-list hygiene\n\n- Kappa (#102)\n\n* * *\n- - -\n***\n___\n' \
  >docs/other.md
pconfig other '"aspects": {"features": "docs/features.md"}, "planned": "docs/other.md"'
out=$(pdoctor other)
expect "planned: headings like Unplanned things or Planned-list hygiene do not open a planned section" 3 \
  "$(echo "$out" | grep -cE 'planned row #(10[12]|199):')"
expect "planned: a thematic break (* * *, - - -, ***) is not a row" "" "$(echo "$out" | grep -F 'no ticket number')"
mkdir -p "$pwork/nogh" && printf '#!/usr/bin/env bash\nexit 1\n' >"$pwork/nogh/gh" && chmod +x "$pwork/nogh/gh"
out=$(PATH="$pwork/nogh:$PATH" pdoctor aged)
expect "planned: without gh access one note says the rows were not checked" 1 \
  "$(echo "$out" | grep -c '^note    planned rows not checked')"
expect "planned: without gh access no row is judged by its ticket" "" "$(echo "$out" | grep -E 'planned row #')"

pconfig nodocs ''
pconfig noplanned '"aspects": {"features": "docs/features.md"}'
for name in nodocs noplanned; do
  out=$(pdoctor "$name")
  expect "planned: doctor with config $name prints no planned lines" "" "$(echo "$out" | grep -E 'planned row')"
  expect "planned: doctor with config $name makes no issue call" 0 "$(cat "$pwork/gh/calls.log" 2>/dev/null | grep -c 'gh issue list')"
done
expect "planned: the notes leave doctor's verdict unchanged" "$(pdoctor noplanned | tail -n 1)" "$(pdoctor aged | tail -n 1)"

days() { bash -c '. "$1/scripts/lib/common.sh"; . "$1/scripts/lib/docs.sh"; dl_docs_days_between "$2" "$3"' _ "$plugin" "$@"; }
expect "planned: days between dates across a leap day" 2 "$(days 2020-02-28T10:00:00Z 2020-03-01)"
expect "planned: days between dates across a year" 1 "$(days 2019-12-31T23:59:59Z 2020-01-01T00:00:00Z)"
expect "planned: days between dates across centuries" 9806 "$(days 2000-01-01 2026-11-06)"
expect "planned: days between an unreadable date and today are empty" "" "$(days soon 2026-11-06)"

cd "$work/project" || exit 1
git checkout -q -f main


# 17. docs-archive.sh (#44): journal compaction and spec archiving (dry run by default, only with "docs").
git init -q "$work/archive-project"
cd "$work/archive-project" || exit 1
mkdir -p docs/specs
printf '# Features\n' >docs/features.md
printf '# PRD\n' >docs/specs/prd.md
printf '# Old spec\n\nDone. See [web](https://example.invalid/x) and [top](#old-spec).\n' >docs/specs/old.md
printf '# Gone spec\n' >docs/specs/gone.md
printf '# Linked spec\n\nSee [the PRD](prd.md).\n' >docs/specs/linked.md
printf '# Index\n\n- [old](specs/old.md#old-spec)\n- [prd](specs/prd.md)\n' >docs/index.md
git add . && git commit -q -m "docs: start"
aconfig() { # aconfig NAME DOCS_JSON: an archive test config with that docs block (none for an empty one)
  if [ -n "$2" ]; then printf '{"base_branch": "main", "docs": %s}\n' "$2"; else echo '{"base_branch": "main"}'; fi \
    >"$work/archive-$1.json"
}
aconfig on '{"aspects": {"features": "docs/features.md"}, "prd": ["docs/specs/prd.md"], "max_lines": 15}'
aconfig log '{"aspects": {"features": "docs/features.md"}, "journals": ["docs/LOG.md"], "max_lines": 15}'
aconfig off ''
archive() { # archive CONFIG ARGS...: run docs-archive.sh with that config; sets out and rc
  out=$(DEV_LOOP_CONFIG="$work/archive-$1.json" "$plugin/scripts/docs-archive.sh" "${@:2}" 2>&1)
  rc=$?
  echo "$out"
}
# journal_fixture [crlf|no-eol] [FILE]: a 27-line journal: preamble 1-4, standing decisions 5-8, entries at
# 9-13, 14-20 (a fence holding "## "), 21-24 and 25-27; no archive folder.
journal_fixture() {
  local file=${2:-docs/DECISIONS.md}
  rm -rf docs/archive
  cat >"$work/journal.txt" <<'EOF'
# Decisions log

One entry per decision. Newest last.

## Standing decisions

- keep it simple ([entry](#2026-01-03--third))

## 2026-01-01 — First

- **Decision:** a.
See [web](https://example.invalid/x) and [top](#first).

## 2026-01-02 — Second with a fence

```sh
## not a heading
echo hi
```

## 2026-01-03 — Third

- c

## 2026-01-04 — Fourth

- d
EOF
  case ${1:-} in
    crlf) awk '{printf "%s\r\n", $0}' "$work/journal.txt" >"$file" ;;
    no-eol) printf '%s' "$(cat "$work/journal.txt")" >"$file" ;;
    *) cp "$work/journal.txt" "$file" ;;
  esac
  cp "$file" "$work/journal-original"
}
# round_trip LIVE ARCHIVE: the live file's first 8 lines, the archive, then the rest equal the original.
round_trip() {
  { head -n 8 "$1"; cat "$2"; tail -n +9 "$1"; } | cmp -s - "$work/journal-original"
}
arch1=docs/archive/DECISIONS-2026-01-01--2026-01-02.md

archive off journal --apply
expect "docs-archive without docs is a config error" 2 "$rc"
journal_fixture
archive off journal --apply
cmp -s docs/DECISIONS.md "$work/journal-original" && [ ! -e docs/archive ] &&
  pass "without docs docs-archive writes nothing" || fail "docs-archive wrote without docs"
archive on
expect "docs-archive without a command is a usage error" 2 "$rc"
archive on journal --keep many
expect "docs-archive with a bad --keep is a usage error" 2 "$rc"

archive on journal
expect "the journal dry run exits 0" 0 "$rc"
cmp -s docs/DECISIONS.md "$work/journal-original" && [ ! -e docs/archive ] &&
  pass "the journal dry run is the default and writes nothing" || fail "the dry run wrote"
echo "$out" | grep -F "would move 2 entries" | grep -qF "$arch1" &&
  pass "the dry run names the entry count and the archive file" || fail "dry run output: $out"
printf '%s\n' "$out" | grep -qF -- "## 2026-01-02 — Second with a fence" &&
  ! printf '%s\n' "$out" | grep -qF -- "## not a heading" &&
  pass "the dry run lists each entry, and a fenced ## is not an entry" || fail "dry run entries: $out"

archive on journal --apply
expect "the journal apply exits 0" 0 "$rc"
expect "the live file is within max_lines" 15 "$(awk 'END {print NR}' docs/DECISIONS.md)"
[ -f "$arch1" ] && round_trip docs/DECISIONS.md "$arch1" &&
  pass "byte-exact round trip: preamble and standing decisions, archive, rest equal the original" ||
  fail "round trip failed"
expect "the oldest whole entries moved, the fenced entry whole" "2026-01-01 2026-01-02 1" \
  "$(grep -o '^## 2026-01-0[0-9]' "$arch1" | cut -c4- | paste -sd' ' -) $(grep -c '^## not a heading' "$arch1")"
expect "the preamble and standing decisions stay in place" "# Decisions log|## Standing decisions|## 2026-01-03 — Third" \
  "$(sed -n '1p;5p;9p' docs/DECISIONS.md | paste -sd'|' -)"
cp "$arch1" "$work/arch1-copy"

# A second run appends a new archive file and never edits the first.
printf '\n## 2026-01-05 — Fifth\n\n- e\n\n## 2026-01-06 — Sixth\n\n- f\n' >>docs/DECISIONS.md
cp docs/DECISIONS.md "$work/journal-second"
archive on journal --apply
arch2=docs/archive/DECISIONS-2026-01-03--2026-01-04.md
expect "a second run writes a new archive file" "0 yes" "$rc $([ -f "$arch2" ] && echo yes)"
cmp -s "$arch1" "$work/arch1-copy" && pass "a second run leaves the first archive untouched" ||
  fail "the first archive changed"
{ head -n 8 docs/DECISIONS.md; cat "$arch2"; tail -n +9 docs/DECISIONS.md; } | cmp -s - "$work/journal-second" &&
  pass "the second run round-trips too" || fail "second round trip failed"

# An archive name that exists is never overwritten: the next free name is used.
journal_fixture
mkdir -p docs/archive && echo existing >"$arch1"
archive on journal --apply
expect "an existing archive name gets a -2 suffix" "0 existing" \
  "$rc $(cat "$arch1")"
round_trip docs/DECISIONS.md docs/archive/DECISIONS-2026-01-01--2026-01-02-2.md &&
  pass "the suffixed archive round-trips" || fail "suffixed archive round trip failed"

journal_fixture crlf
archive on journal --apply
expect "a CRLF journal is compacted" 0 "$rc"
round_trip docs/DECISIONS.md "$arch1" && pass "byte-exact round trip with CRLF line ends" || fail "CRLF round trip"
journal_fixture no-eol
archive on journal --apply
round_trip docs/DECISIONS.md "$arch1" && [ "$(tail -c 1 docs/DECISIONS.md)" = d ] &&
  pass "byte-exact round trip without a trailing newline" || fail "no-eol round trip"

journal_fixture
archive on journal --apply --keep 100
expect "a journal under budget is a no-op" "0 yes" \
  "$rc $(cmp -s docs/DECISIONS.md "$work/journal-original" && [ ! -e docs/archive ] && echo yes)"
echo "$out" | grep -qi "within" && pass "the no-op says the journal is within budget" || fail "no-op output: $out"
archive on journal docs/DECISIONS.md --keep 22 --apply
expect "--keep sets the budget (one entry moves)" "0 2026-01-01" \
  "$rc $(grep -o '^## 2026-01-0[0-9]' docs/archive/DECISIONS-2026-01-01--2026-01-01.md | cut -c4- | paste -sd' ' -)"

# The dangerous direction: a failed verification leaves every file untouched; links that would break refuse.
journal_fixture
DEV_LOOP_ARCHIVE_TEST_CORRUPT=1 archive on journal --apply
expect "a failed verification exits non-zero" 1 "$rc"
cmp -s docs/DECISIONS.md "$work/journal-original" && [ ! -e docs/archive ] &&
  pass "a failed verification leaves every file untouched" || fail "files changed after a failed verification"
echo "$out" | grep -qi "verif" && pass "the failure says the verification failed" || fail "verification output: $out"
journal_fixture
awk '$0 == "- **Decision:** a." {$0 = "- **Decision:** a, see [features](features.md)."} 1' "$work/journal-original" >docs/DECISIONS.md
cp docs/DECISIONS.md "$work/journal-original"
archive on journal --apply
expect "a relative link that would break in the archive refuses" 1 "$rc"
echo "$out" | grep -qF "(features.md)" && pass "the refusal names the link" || fail "link refusal: $out"
cmp -s docs/DECISIONS.md "$work/journal-original" && [ ! -e docs/archive ] &&
  pass "a link refusal writes nothing" || fail "a link refusal wrote"
git checkout -q -- docs && git clean -qfd docs

# docs.journals names the journals; docs/DECISIONS.md is the default only without it.
journal_fixture "" docs/LOG.md
journal_fixture
archive log journal --apply
expect "docs.journals picks the journal to compact" "0 yes no" \
  "$rc $([ -f docs/archive/LOG-2026-01-01--2026-01-02.md ] && echo yes) $([ -e "$arch1" ] && echo yes || echo no)"
cmp -s docs/DECISIONS.md "$work/journal-original" && pass "a journal not in docs.journals is untouched" ||
  fail "docs/DECISIONS.md changed"
rm -rf docs/archive docs/LOG.md

# Code fences follow CommonMark: a ~~~ block holding ``` closes only on ~~~, a fence indented 4 spaces is
# not one; the link rule shares the fence rule.
rm -rf docs/archive
printf '# Log\n\n## 2026-02-01 — Tilde\n\n~~~\n```\n## fake\n~~~\n\n## 2026-02-02 — Indented\n\n    ```\n\n## 2026-02-03 — Real\n\n- r\n\n## 2026-02-04 — Last\n' \
  >docs/DECISIONS.md
cp docs/DECISIONS.md "$work/journal-original"
archive on journal --keep 1
expect "the entries are the headings outside CommonMark fences" "2026-02-01 2026-02-02 2026-02-03" \
  "$(printf '%s\n' "$out" | grep -o '^docs-archive:   ## [^ ]*' | awk '{print $3}' | paste -sd' ' -)"
printf '%s\n' "$out" | grep -qF "## fake" && fail "a ## inside a ~~~ block holding \`\`\` was taken for an entry" ||
  pass "a \`\`\` line does not close a ~~~ fence"
expect "the link rule uses the same fences" "real.md" \
  "$(printf '~~~\n```\n[a](fake.md)\n~~~\n    ```\n[b](real.md)\n' |
    bash -c '. "$1/scripts/lib/common.sh" && . "$1/scripts/lib/docs.sh" && dl_docs_links' _ "$plugin" | paste -sd' ' -)"

# The newest entry always stays; a newest-first journal is refused.
archive on journal --keep 1 --apply
expect "the newest entry stays in the live file" "0 2026-02-04" \
  "$rc $(grep -o '^## 2026-02-0[0-9]' docs/DECISIONS.md | cut -c4- | paste -sd' ' -)"
{ head -n 2 docs/DECISIONS.md; cat docs/archive/DECISIONS-2026-02-01--2026-02-03.md; tail -n +3 docs/DECISIONS.md; } |
  cmp -s - "$work/journal-original" && pass "the CommonMark-fence journal round-trips" || fail "fence round trip"
rm -rf docs/archive
printf '## 2026-04-01 — a\n## 2026-04-02 — b\n## Standing decisions\n- s\n' >docs/DECISIONS.md
archive on journal --keep 1 --apply
expect "the newest entry stays when the standing decisions come last" "0 2026-04-02" \
  "$rc $(grep -o '^## 2026-04-0[0-9]' docs/DECISIONS.md | cut -c4- | paste -sd' ' -)"
rm -rf docs/archive
printf '# Log\n\n## 2026-03-02 — Newer\n\n- b\n\n## 2026-03-01 — Older\n\n- a\n' >docs/DECISIONS.md
cp docs/DECISIONS.md "$work/journal-original"
archive on journal --keep 1 --apply
expect "a newest-first journal is refused" "1 yes" \
  "$rc $(cmp -s docs/DECISIONS.md "$work/journal-original" && [ ! -e docs/archive ] && echo yes)"
echo "$out" | grep -qi "newest last" && pass "the refusal says the journal must be newest last" || fail "newest-first: $out"

# doctor notes a journal over max_lines.
journal_fixture
out=$(DEV_LOOP_CONFIG="$work/archive-on.json" "$plugin/scripts/doctor.sh" 2>&1)
echo "$out" | grep -qF "journal docs/DECISIONS.md has 27 lines, over max_lines 15 (compact it: docs-archive.sh journal)" &&
  pass "doctor notes a journal over max_lines" || fail "doctor journal note: $out"
expect "doctor without docs notes no journal" 0 \
  "$(DEV_LOOP_CONFIG="$work/archive-off.json" "$plugin/scripts/doctor.sh" 2>&1 | grep -c "journal docs/")"
rm -f docs/DECISIONS.md
# The setup template compacts like any journal: its standing decisions stay in the live file.
tjournal="$work/template-journal"
git init -q "$tjournal" && mkdir -p "$tjournal/docs" && cp "$plugin/templates/DECISIONS.md" "$tjournal/docs/"
printf '\n## 2026-02-0%s — Entry %s\n\n- x\n- y\n' 1 1 2 2 3 3 >>"$tjournal/docs/DECISIONS.md"
expect "the DECISIONS template's standing decisions stay in place when its journal is compacted" \
  "0 ## Standing decisions" "$(cd "$tjournal" && archive on journal --apply >/dev/null; echo "$rc $(sed -n 5p docs/DECISIONS.md)")"

# spec: refuse a file the config names; report links to it; move it verbatim and leave a pointer.
archive on spec docs/specs/prd.md --apply
expect "spec refuses a file docs.prd names" "1 yes" \
  "$rc $(git diff --quiet && [ ! -e docs/archive ] && echo yes)"
echo "$out" | grep -qF "docs.prd" && pass "the refusal names docs.prd" || fail "prd refusal: $out"
archive on spec docs/features.md --apply
expect "spec refuses a current-state aspect" "1 yes" "$rc $(git diff --quiet && [ ! -e docs/archive ] && echo yes)"
archive on spec docs/specs/linked.md --apply
expect "spec refuses a spec whose relative link would break" "1 yes" \
  "$rc $(git diff --quiet && [ ! -e docs/archive ] && echo yes)"
echo "$out" | grep -qF "(prd.md)" && pass "the spec link refusal names the link" || fail "spec link refusal: $out"
archive on spec docs/specs/old.md
expect "the spec dry run writes nothing" "0 yes" "$rc $(git diff --quiet && [ ! -e docs/archive ] && echo yes)"
echo "$out" | grep -F "docs/index.md" | grep -qF "specs/old.md" && pass "links in other docs to the spec are reported" ||
  fail "no link report: $out"
echo "$out" | grep -qF "docs/archive/specs/old.md" && pass "the spec dry run names the destination" || fail "spec dry run: $out"
DEV_LOOP_ARCHIVE_TEST_CORRUPT=1 archive on spec docs/specs/old.md --apply
expect "a failed spec verification writes nothing" "1 yes" \
  "$rc $(git diff --quiet && [ ! -e docs/archive/specs/old.md ] && echo yes)"
mkdir -p docs/archive
DEV_LOOP_ARCHIVE_TEST_CORRUPT=1 archive on spec docs/specs/old.md --apply
expect "a failed spec move removes only the folders it created" "1 yes no" \
  "$rc $([ -d docs/archive ] && echo yes) $([ -e docs/archive/specs ] && echo yes || echo no)"
rmdir docs/archive
aconfig dot '{"aspects": {"features": "./docs/features.md"}, "prd": ["./docs/specs/prd.md"]}'
archive dot spec docs/specs/prd.md
expect "spec matches a config path written with ./" 1 "$rc"
archive dot spec docs/features.md
expect "spec matches an aspect written with ./" 1 "$rc"
archive on spec docs/specs/old.md --apply
expect "spec moves the file verbatim" "0 yes" \
  "$rc $(git show HEAD:docs/specs/old.md | cmp -s - docs/archive/specs/old.md && echo yes)"
expect "spec leaves a one-line pointer that links the archive" "1 yes" \
  "$(awk 'END {print NR}' docs/specs/old.md) $(grep -qF '](../archive/specs/old.md)' docs/specs/old.md && echo yes)"
git show HEAD:docs/specs/old.md >docs/specs/old.md
archive on spec docs/specs/old.md --apply
expect "spec never overwrites an archived spec" "1 yes" \
  "$rc $(git show HEAD:docs/specs/old.md | cmp -s - docs/archive/specs/old.md && echo yes)"
archive on spec docs/specs/gone.md --no-pointer --apply
expect "spec --no-pointer leaves no file behind" "0 no yes" \
  "$rc $([ -e docs/specs/gone.md ] && echo yes || echo no) $([ -f docs/archive/specs/gone.md ] && echo yes)"
archive on spec docs/specs/prd.md --force --apply
expect "spec --force archives a file the config names" "0 yes" "$rc $([ -f docs/archive/specs/prd.md ] && echo yes)"
cd "$work/project" || exit 1
# 19. Docs adoption (#46): doctor notes when the current-state docs are off (a note, never MISSING)
# and the planned-row parser follows CommonMark fences.
awork="$work/adopt"
git init -q --bare "$awork/origin.git"
git clone -q "$awork/origin.git" "$awork/project" 2>/dev/null
cd "$awork/project" || exit 1
mkdir -p docs
printf '# Features\n' >docs/features.md
printf '# Project\n' >CLAUDE.md
git add . && git commit -q -m "chore: start" && git push -q -u origin main
# adoctor NAME DOCS_MEMBERS: doctor's output with a config holding a docs block of these members (none if empty).
adoctor() {
  printf '{"base_branch": "main", "checks": [{"name": "unit", "command": "true", "heavy": false}]%s}\n' \
    "${2:+, \"docs\": {$2}}" >"$awork/$1.json"
  DEV_LOOP_HOME="$awork/home" DEV_LOOP_CONFIG="$awork/$1.json" "$plugin/scripts/doctor.sh" 2>&1
}
docs_off_note="note    current-state docs off: no docs check, no doc audit, no planned list; adopt them with the setup skill's step 3b"
off_out=$(adoctor off "")
on_out=$(adoctor on '"aspects": {"features": "docs/features.md"}')
expect "adopt: doctor without docs prints the docs-off note" "$docs_off_note" \
  "$(echo "$off_out" | grep -F 'current-state docs off')"
expect "adopt: doctor with empty aspects prints the docs-off note" "$docs_off_note" \
  "$(adoctor empty '"aspects": {}' | grep -F 'current-state docs off')"
expect "adopt: doctor with docs prints no docs-off note" "" "$(echo "$on_out" | grep -F 'current-state docs off')"
expect "adopt: the docs-off note is never MISSING" "" "$(echo "$off_out" | grep -E '^MISSING .*docs off')"
expect "adopt: the docs-off note adds no problem to the doctor's verdict" "$(echo "$on_out" | tail -n 1)" \
  "$(echo "$off_out" | tail -n 1)"

# The planned-row parser uses the shared CommonMark fence helper: a ``` line inside a ~~~ block does not
# end the fence, and an indented ``` (4 spaces) does not open one.
printf '# Planned\n\n~~~\n```\n- Fenced (#150)\n~~~\n- Real (#7)\n\n    ```\n- After an indented line (#8)\n' \
  >docs/planned.md
planned_rows() { # planned_rows FILE: the ticket numbers of the planned rows dl_docs_planned_rows finds
  DL_ROOT="$awork/project" bash -c '. "$1/scripts/lib/common.sh" && . "$1/scripts/lib/docs.sh" &&
    dl_docs_planned_rows "$2"' _ "$plugin" "$1" | cut -f3 | paste -sd' ' -
}
expect "adopt: a \`\`\` line inside a ~~~ fence does not end it early" "7 8" "$(planned_rows docs/planned.md)"
printf '# Planned\n\n````\n```\n- Fenced (#151)\n````\n- Real (#9)\n' >docs/planned.md
expect "adopt: a fence closes only on a run at least as long" "9" "$(planned_rows docs/planned.md)"

# 20. Permissions (#54): permissions.sh merges the loop's allow, ask and deny rules into the project's
# .claude/settings.json (and the plugin-script rules, which hold this machine's plugin path, into
# .claude/settings.local.json), only adding; doctor reads only the project's two files and reports a deny
# that blocks a loop command (MISSING) and a missing or stale allow list (notes).
mwork="$work/perm"
git init -q --bare "$mwork/origin.git"
git clone -q "$mwork/origin.git" "$mwork/project" 2>/dev/null
cd "$mwork/project" || exit 1
printf '# Project\n' >CLAUDE.md
mkdir -p "$mwork/cache/mk/dev-loop" "$mwork/home/.claude"
ln -s "$plugin" "$mwork/cache/mk/dev-loop/9.9.9"
mroot="$mwork/cache/mk/dev-loop/9.9.9"
mscripts="$mwork/cache/mk/dev-loop/*/scripts"
# A user-level settings file that would block the loop: doctor must never read it.
printf '{"permissions": {"deny": ["Bash(gh pr:*)"]}}\n' >"$mwork/home/.claude/settings.json"
git add . && git commit -q -m "chore: start" && git push -q -u origin main
# mconfig FAST_CHECK [BASE]: write the project config with this fast check, two checks (one compound) and the
# base branch BASE (default main).
mconfig() {
  printf '{"base_branch": "'"${2:-main}"'", "fast_check": "%s", "checks": [{"name": "unit", "command": "make check"}, "./e2e.sh --all | tee e2e.log"]}\n' \
    "$1" >"$mwork/config.json"
}
mconfig "test -x run.sh && make lint"
# mperm ARGS: permissions.sh from the plugin's cache-layout path, in the project.
mperm() {
  (cd "$mwork/project" && HOME="$mwork/home" DEV_LOOP_HOME="$mwork/state" DEV_LOOP_CONFIG="$mwork/config.json" \
    "$mroot/scripts/permissions.sh" "$@" 2>&1)
}
# mdoctor: doctor's output from the plugin's cache-layout path, in the project.
mdoctor() {
  (cd "$mwork/project" && HOME="$mwork/home" DEV_LOOP_HOME="$mwork/state" DEV_LOOP_CONFIG="$mwork/config.json" \
    "$mroot/scripts/doctor.sh" 2>&1)
}
# mrules FILE LIST: the rules of permissions.LIST in FILE, one per line.
mrules() {
  bash -c '. "$1/scripts/lib/common.sh" && . "$1/scripts/lib/permissions.sh" && dl_perm_rules "$2" "$3"' _ \
    "$plugin" "$1" "$2"
}
# mdecide COMMAND: deny, ask, allow or none for COMMAND under the project's two settings files.
mdecide() {
  bash -c '. "$1/scripts/lib/common.sh" && . "$1/scripts/lib/permissions.sh" && dl_perm_decision "$2" "$3" "$4"' _ \
    "$plugin" "$1" "$mwork/project/.claude/settings.json" "$mwork/project/.claude/settings.local.json"
}

# Doctor without .claude/settings.json: one note, and otherwise the same output as with complete rules.
no_settings=$(mdoctor)
expect "perm: without .claude/settings.json doctor prints exactly one permissions line" 1 \
  "$(printf '%s\n' "$no_settings" | grep -c 'permissions: ')"
printf '%s\n' "$no_settings" | grep -q '^note    permissions: no .claude/settings.json' &&
  pass "perm: the missing settings file is a note" || fail "perm: no note for a missing .claude/settings.json"

# The merge keeps every existing rule and key, adds the loop's rules, and only adds.
mkdir -p "$mwork/project/.claude"
cat >"$mwork/project/.claude/settings.json" <<'EOF'
{
  "model": "custom",
  "permissions": {
    "allow": ["Bash(npm test)", "WebFetch"],
    "ask": ["Bash(git push origin main)"],
    "deny": ["Bash(curl *)", "Bash(sudo:*)"],
    "defaultMode": "default"
  },
  "hooks": {"Stop": [{"hooks": [{"type": "command", "command": "true"}]}]}
}
EOF
printf '{"permissions": {"allow": ["Bash(ls *)"]}}\n' >"$mwork/project/.claude/settings.local.json"
cp "$mwork/project/.claude/settings.json" "$mwork/before.json"
cp "$mwork/project/.claude/settings.local.json" "$mwork/before-local.json"
dry=$(mperm)
cmp -s "$mwork/project/.claude/settings.json" "$mwork/before.json" &&
  cmp -s "$mwork/project/.claude/settings.local.json" "$mwork/before-local.json" &&
  pass "perm: permissions.sh without --apply changes nothing" || fail "perm: the dry run changed a settings file"
printf '%s\n' "$dry" | grep -qF '.claude/settings.json: + allow Bash(make lint)' &&
  printf '%s\n' "$dry" | grep -qF ".claude/settings.local.json: + allow Bash($mscripts/gate-train.sh *)" &&
  printf '%s\n' "$dry" | tail -n 1 | grep -q 'dry run' && pass "perm: the dry run lists the rules it would add" ||
  fail "perm: the dry run does not list the rules ($dry)"
for nojq in "" 1; do
  label=${nojq:+ (python3)}
  cp "$mwork/before.json" "$mwork/project/.claude/settings.json"
  cp "$mwork/before-local.json" "$mwork/project/.claude/settings.local.json"
  DEV_LOOP_NO_JQ=$nojq mperm --apply >/dev/null
  expect "perm: the merge keeps every existing allow rule first, in order$label" "Bash(npm test) WebFetch" \
    "$(mrules "$mwork/project/.claude/settings.json" allow | head -n 2 | paste -sd' ' -)"
  expect "perm: the merge keeps the existing ask and deny rules$label" "Bash(git push origin main)|Bash(curl *) Bash(sudo:*)" \
    "$(mrules "$mwork/project/.claude/settings.json" ask | head -n 1)|$(mrules "$mwork/project/.claude/settings.json" deny |
      head -n 2 | paste -sd' ' -)"
  expect "perm: the merge keeps the other keys$label" "custom default true" \
    "$(json_get_py() { python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d["model"], d["permissions"]["defaultMode"], d["hooks"]["Stop"][0]["hooks"][0]["command"])' "$1"; }
      json_get_py "$mwork/project/.claude/settings.json")"
  expect "perm: no rule is duplicated (sudo deny stays once)$label" 1 \
    "$(mrules "$mwork/project/.claude/settings.json" deny | grep -cxF 'Bash(sudo:*)')"
  missing_rules=""
  for list in allow ask deny; do
    while IFS= read -r rule; do
      mrules "$mwork/project/.claude/settings.json" "$list" | grep -qxF -- "$rule" || missing_rules="$missing_rules $list:$rule"
    done < <(mrules "$plugin/templates/settings.json" "$list")
  done
  expect "perm: every template rule is in the merged settings$label" "" "$missing_rules"
  for rule in "Bash(test -x run.sh)" "Bash(make lint)" "Bash(make check)" "Bash(./e2e.sh --all)" "Bash(tee e2e.log)" \
    "Bash(git push -u origin HEAD)"; do
    mrules "$mwork/project/.claude/settings.json" allow | grep -qxF -- "$rule" &&
      pass "perm: the project allow list has $rule$label" ||
      fail "perm: the project allow list lacks $rule$label"
  done
  expect "perm: the local file keeps its own rule first and gets the plugin scripts$label" \
    "Bash(ls *) Bash($mscripts/gate-train.sh)" \
    "$(mrules "$mwork/project/.claude/settings.local.json" allow | head -n 2 | paste -sd' ' -)"
  mrules "$mwork/project/.claude/settings.json" allow | grep -qF "$mwork" &&
    fail "perm: the shared settings file holds a machine path$label" ||
    pass "perm: the shared settings file holds no machine path$label"
  expect "perm: a second run adds nothing$label" "permissions: complete" "$(DEV_LOOP_NO_JQ=$nojq mperm --apply | tail -n 1)"
done
git -C "$mwork/project" check-ignore -q .claude/settings.local.json && pass "perm: the local settings file is ignored by git" ||
  fail "perm: .claude/settings.local.json is not ignored"
printf '{"permissions": [' >"$mwork/broken.json"
cp "$mwork/broken.json" "$mwork/project/.claude/settings.json"
mperm --apply >/dev/null
expect "perm: an invalid settings file is refused and left untouched" "0" \
  "$(cmp -s "$mwork/project/.claude/settings.json" "$mwork/broken.json"; echo $?)"
cp "$mwork/before.json" "$mwork/project/.claude/settings.json"
mperm --apply >/dev/null

# The decision for each command under the merged rules: the loop's commands are allowed, the dangerous ones
# are denied, ask or are refused by the git guard (in every mode, bypass included), and the rest is at least not
# allowed (it prompts in the default mode).
# mguard COMMAND: the exit status of the git guard for COMMAND of the main session in the project (2: refused).
mguard() {
  python3 -I -c 'import json, sys; print(json.dumps({"tool_name": "Bash", "cwd": sys.argv[1],
    "tool_input": {"command": sys.argv[2]}}))' "$mwork/project" "$1" |
    HOME="$mwork/home" CLAUDE_PROJECT_DIR="$mwork/project" DEV_LOOP_CONFIG="$mwork/config.json" \
      "$plugin/hooks/guard-role.sh" 2>/dev/null
  echo $?
}
# mstrict LABEL COMMAND...: each COMMAND is denied, asks or is refused by the guard.
mstrict() {
  local label=$1 cmd decision
  shift
  for cmd in "$@"; do
    decision=$(mdecide "$cmd")
    case $decision in allow | none) [ "$(mguard "$cmd")" = 2 ] && decision=refused ;; esac
    case $decision in
      deny | ask | refused) pass "perm: \"$cmd\" is $decision$label" ;;
      *) fail "perm: \"$cmd\" is $decision$label" ;;
    esac
  done
}
for cmd in "git fetch origin" "git fetch" "git fetch origin main" "git fetch -q --prune origin" "git log --oneline" \
  "git diff --stat" "git status" "git push -u origin HEAD" "git rebase origin/main" "git rebase --continue" \
  "git rebase --abort" "git rebase --skip" \
  "git merge --ff-only origin/main" "git tag -l" "git tag -l v1*" "git tag --list" "gh release list --limit 3" \
  "gh release view v1.0" \
  "git worktree add ../p-54 -b feat/54-x origin/main" "gh issue view 54" "gh issue create --title x --body y" \
  "gh pr create --title x --body-file n.md" "gh pr comment 3 --body ok" "gh pr list" "make lint" "make check" \
  "$mroot/scripts/gate-train.sh feat/1-a feat/2-b" "$mroot/scripts/doctor.sh" "$mroot/scripts/cleanup.sh" \
  "$mroot/scripts/repush.sh feat/1-a" "$mroot/scripts/permissions.sh" "$mroot/scripts/heavy.sh make check" \
  "$mroot/scripts/status.sh --json --no-gh" "$mroot/scripts/event.sh agent-started ticket=55" \
  "$mroot/scripts/as-role.sh implementer git push -u origin HEAD"; do
  expect "perm: the loop command \"$cmd\" is allowed" allow "$(mdecide "$cmd")"
done
mstrict "" "git push --force origin feat/1-a" "git push -f origin feat/1-a" "git push -u origin HEAD --force" \
  "git push -u origin HEAD --force-with-lease" "git push -u origin HEAD -f" "git push -u origin +HEAD" \
  "git push origin HEAD:+feat/1-a" "git -c a=b push --force" "git -C . push -f" "git --git-dir=x push +main" \
  "git push -u origin HEAD --tags" "git push origin --follow-tags" "git push -u origin HEAD refs/tags/v1" \
  "git push -u origin feat/x:refs/heads/main" "git push -u origin feat/x:main -q" "git push origin HEAD:refs/heads/main" \
  "git push -u origin main" "git push origin main --quiet" "git push -u origin feat/a :feat/b" \
  "git push origin --delete feat/b" "git push origin -d feat/b" "git push --mirror origin" "git push --all origin" \
  "git tag v1.0" "git tag -a v1 -m x" "git tag -s 1.0 -m x" "git tag -f v1.0" "git tag -d v1.0" "git tag --delete v1.0" \
  "git tag --annotate -m x 1.0" "git tag --sign 1.0" "git tag -u key 1.0" "git tag --local-user=key 1.0" \
  "git tag --message=x 1.0" "git tag --file=n.md 1.0" "gh release new v1.0" "$mroot/scripts/heavy.sh gh release new v1" \
  "gh release -R o/r create v1" "gh release --repo o/r delete v1" \
  "$mroot/scripts/heavy.sh gh release create v1" "$mroot/scripts/as-role.sh orchestrator gh release create v1" \
  "git push origin refs/tags/v1.0" "gh release create v1.0" "gh release edit v1.0 --draft" "gh release delete v1.0 --yes" \
  "gh release delete-asset v1.0 a.zip" "gh release upload v1.0 a.zip" "gh repo delete o/r --yes" "gh pr merge --admin 3" \
  "gh pr merge 3 --squash --admin" "$mroot/scripts/as-role.sh implementer git push --force" \
  "$mroot/scripts/as-role.sh implementer git push origin HEAD:main" \
  "$mroot/scripts/heavy.sh git push origin HEAD:refs/heads/main" "$mroot/scripts/cleanup.sh --apply --include closed" \
  "git worktree remove --force ../p-54" "git worktree remove -f ../p-54" "git worktree remove -f -f ../p-54" \
  "git -C . worktree remove --force ../p-54" "git rebase --exec 'make test' origin/main" "git rebase -x 'rm -rf x' main" \
  "git -C . rebase --exec=true main" "git fetch --upload-pack='touch x' origin" "git pull --upload-pack=x origin" \
  "git -c core.sshCommand=x fetch origin" "git -c protocol.ext.allow=always pull origin"
for cmd in "git push origin v1.0" "git push -u origin feat/1-a" "git push -u origin feat/1-a main" \
  "git rebase main" "git rebase --onto origin/main feat/1-a main" "git rebase origin/main main" \
  "git merge --ff-only feat/1-a" \
  "$mroot/scripts/heavy.sh rm -rf build" "$mroot/scripts/as-role.sh orchestrator gh api -X DELETE x"; do
  decision=$(mdecide "$cmd")
  case $decision in deny | ask | none) pass "perm: \"$cmd\" is not allowed ($decision)" ;; *) fail "perm: \"$cmd\" is $decision" ;; esac
done
# A fetch refspec with a destination writes a local ref: it asks, so the owner can still restore a branch (#135).
for cmd in "git fetch . +feat/x:main" "git fetch . feat/x:main" "git fetch --update-head-ok . feat/x:main" \
  "git fetch origin +feat/x:feat/x" "git fetch -q origin 'feat/x:main'" \
  "git fetch cleanup.bundle refs/heads/feat/1-x:refs/heads/feat/1-x"; do
  expect "perm: \"$cmd\" asks" ask "$(mdecide "$cmd")"
done
# A project that has the rules of an older version gets only the new rule.
python3 -I -c 'import json, sys
settings = json.load(open(sys.argv[1]))
settings["permissions"]["ask"].remove("Bash(git fetch *:**)")
json.dump(settings, open(sys.argv[1], "w"))' "$mwork/project/.claude/settings.json"
expect "perm: a project with the older rules gets only the new fetch rule" \
  ".claude/settings.json: + ask Bash(git fetch *:**)|permissions: added 1 rules" "$(mperm --apply | paste -sd'|' -)"
# A command that only writes text about git asks nothing.
expect "perm: a here-document that names pushes, tags and releases does not ask" none \
  "$(mdecide "cat >notes.md <<'EOF'
Run git push origin main --tags, then git tag v1.0 and gh release create v1.0.
EOF")"

# The rules follow the mode. mfactory MEMBERS: the project config with these members added.
mfactory() {
  printf '{"base_branch": "main", "fast_check": "make lint", "checks": ["make check"]%s}\n' "${1:+, $1}" \
    >"$mwork/config.json"
}
mshared="$mwork/project/.claude/settings.json"
mlocal="$mwork/project/.claude/settings.local.json"
# masks FILE: the ask rules of FILE on one line.
masks() { mrules "$1" ask | paste -sd'|' -; }
# mset_asks FILE JSON: make JSON the ask list of FILE.
mset_asks() {
  python3 -I -c 'import json, sys
settings = json.load(open(sys.argv[1]))
settings["permissions"]["ask"] = json.loads(sys.argv[2])
json.dump(settings, open(sys.argv[1], "w"))' "$1" "$2"
}
mcleanup="Bash($mscripts/cleanup.sh *--apply*)"
mwrapped="Bash($mscripts/heavy.sh gh release *)|Bash($mscripts/as-role.sh * gh release *)"
# The 26 shared ask rules that 0.11.0 wrote, between two rules of the owner.
mold_asks='["Bash(git push origin main)", "Bash(git tag *)", "Bash(*gh release *)", "Bash(*git*push*--tags*)",
  "Bash(*git*push*--follow-tags*)", "Bash(*git*push*refs/*)", "Bash(*git*push*--mirror*)", "Bash(*git*push*--all*)",
  "Bash(*git*push*--delete*)", "Bash(*git*push* -d *)", "Bash(*git*push* -d)", "Bash(*git*worktree*remove*--force*)",
  "Bash(*git*worktree*remove* -f*)", "Bash(*git*rebase*--exec*)", "Bash(*git*rebase* -x*)",
  "Bash(*git*fetch*--upload-pack*)", "Bash(*git*pull*--upload-pack*)", "Bash(*git* -c *fetch*)", "Bash(*git* -c *pull*)",
  "Bash(*git*push* main)", "Bash(*git*push* main *)", "Bash(*git*push*:main)", "Bash(*git*push*:main *)",
  "Bash(*git*push* :feat/*)", "Bash(*git*push* :fix/*)", "Bash(*git*push* :chore/*)", "Bash(*git*push* :docs/*)",
  "Bash(*git*push* prod)"]'
mfactory ""
mperm --apply >/dev/null
mset_asks "$mshared" "$mold_asks"
cp "$mshared" "$mwork/old.json"
cp "$mlocal" "$mwork/old-local.json"
for nojq in "" 1; do
  label=${nojq:+ (python3)}
  mfactory ""
  cp "$mwork/old.json" "$mshared"
  cp "$mwork/old-local.json" "$mlocal"
  out=$(DEV_LOOP_NO_JQ=$nojq mperm)
  expect "perm: the dry run shows the 26 old ask rules it would remove, and writes nothing$label" "26 0" \
    "$(printf '%s\n' "$out" | grep -c '^.claude/settings.json: - ask Bash(') $(cmp -s "$mshared" "$mwork/old.json"; echo $?)"
  DEV_LOOP_NO_JQ=$nojq mdoctor | grep -F 'ask rule Bash(git tag *) in .claude/settings.json stops "git tag -l' |
    grep -qF 'permissions.sh --apply' && pass "perm: doctor names an old ask rule that stops a loop step, with the owner's command$label" ||
    fail "perm: doctor does not name the old rule Bash(git tag *) with the apply line$label"
  DEV_LOOP_NO_JQ=$nojq mperm --apply >/dev/null
  expect "perm: the upgrade removes the old ask rules and keeps the owner's$label" \
    "Bash(git push origin main)|Bash(*git*push* prod)|$(masks "$plugin/templates/settings.json")" "$(masks "$mshared")"
  expect "perm: after the upgrade nothing is left to do$label" "permissions: complete" "$(DEV_LOOP_NO_JQ=$nojq mperm)"
  expect "perm: collaborative keeps the question for cleanup.sh --apply$label" "$mcleanup" \
    "$(masks "$mlocal" | tr '|' '\n' | grep cleanup)"

  # Dark: no question for cleanup.sh --apply. Doctor names the rule until the owner applies the new set.
  mfactory '"factory": "dark"'
  DEV_LOOP_NO_JQ=$nojq mdoctor | grep -F "ask rule $mcleanup in .claude/settings.local.json stops" |
    grep -qF 'permissions.sh --apply' && pass "perm: dark: doctor names the cleanup rule with the owner's command$label" ||
    fail "perm: dark: doctor does not name the cleanup rule$label"
  DEV_LOOP_NO_JQ=$nojq mperm | grep -qxF ".claude/settings.local.json: - ask $mcleanup" &&
    pass "perm: dark: the dry run shows the cleanup rule it would remove$label" || fail "perm: dark: no removal in the dry run$label"
  DEV_LOOP_NO_JQ=$nojq mperm --apply >/dev/null
  expect "perm: dark: no ask rule for cleanup.sh --apply$label" "$mwrapped|allow" \
    "$(masks "$mlocal")|$(mdecide "$mroot/scripts/cleanup.sh --apply")"
  mset_asks "$mshared" "$(mrules "$plugin/templates/settings.json" ask | jq -Rn '[inputs]')"
  expect "perm: dark: doctor has nothing to say about the applied rules$label" "" "$(mdoctor | grep 'permissions')"
  mstrict " (dark)$label" "git tag v1.0" "gh release create v1.0" "git push origin main" "git push -u origin HEAD --force" \
    "gh pr merge 3 --admin" "git push origin v1.0 --tags"

  # Back to a mode that asks: doctor says that the rules do not fit the mode, and --apply brings the rule back.
  mfactory '"factory": "grey"'
  DEV_LOOP_NO_JQ=$nojq mdoctor | grep -F 'permissions: the ask rules do not fit' | grep -F grey | grep -qF 'permissions.sh --apply' &&
    pass "perm: grey: doctor says that the ask rules do not fit the mode$label" || fail "perm: grey: no note about the mode$label"
  DEV_LOOP_NO_JQ=$nojq mperm --apply >/dev/null
  expect "perm: grey keeps the question for cleanup.sh --apply$label" "$mcleanup" \
    "$(masks "$mlocal" | tr '|' '\n' | grep cleanup)"
done

# The commands that the skills tell the loop to run in dark mode: no rule asks or denies, and the guard lets each pass.
mfactory '"factory": "dark"'
mperm --apply >/dev/null
for cmd in "git fetch origin" "git merge --ff-only origin/main" "git worktree list" "git worktree prune" \
  "git worktree add ../p-54 -b feat/54-x origin/main" "git status --porcelain" "git log --oneline v1.0..origin/main" \
  "git diff origin/main...HEAD" "git range-diff origin/main feat/1-a feat/1-a-v2" "git rebase origin/main" \
  "git rebase --onto origin/main abc123 feat/1-a" "git branch -D feat/1-a" "git tag -l" "git add -A" \
  "git commit -F msg.txt" "git push -u origin HEAD" "gh release list" "gh release view v1.0" "gh issue list --state open" \
  "gh issue view 54" "gh issue create --title x --body-file b.md" "gh issue comment 54 --body x" "gh issue close 54" \
  "gh issue edit 54 --add-label x" "gh pr view 3" "gh pr list" "gh pr comment 3 --body x" "gh pr close 3" "make lint" \
  "$mroot/scripts/doctor.sh" "$mroot/scripts/cleanup.sh" "$mroot/scripts/cleanup.sh --verbose" \
  "$mroot/scripts/cleanup.sh --apply" "$mroot/scripts/cleanup.sh --apply --include worktrees" \
  "$mroot/scripts/decisions.sh report" "$mroot/scripts/decisions.sh add cleanup what='x' why='y'" \
  "$mroot/scripts/schedule.sh check" "$mroot/scripts/event.sh waiting detail=x" "$mroot/scripts/status.sh --json" \
  "$mroot/scripts/paths.sh worktree 54" "$mroot/scripts/open-pr.sh feat/1-a" "$mroot/scripts/repush.sh feat/1-a" \
  "$mroot/scripts/gate-train.sh feat/1-a feat/2-b" "$mroot/scripts/merge-train.sh feat/1-a feat/2-b" \
  "$mroot/scripts/arch-evidence.sh" "$mroot/scripts/arch-check.sh HEAD" "$mroot/scripts/permissions.sh" \
  "$mroot/scripts/docs-check.sh origin/main HEAD n.md" "$mroot/scripts/docs-archive.sh journal --apply" \
  "$mroot/scripts/heavy.sh make check" "$mroot/scripts/as-role.sh implementer git push -u origin HEAD"; do
  git -C "$mwork/project" checkout -q -B feat/54-x
  case "$(mdecide "$cmd") $(mguard "$cmd")" in
    "allow 0" | "none 0") pass "perm: dark: \"$cmd\" runs without a question of a rule" ;;
    *) fail "perm: dark: \"$cmd\" is $(mdecide "$cmd"), guard $(mguard "$cmd")" ;;
  esac
done
git -C "$mwork/project" checkout -q main

# release.unattended allows to make a tag and a release, only in dark. A change or a deletion of one still asks.
munattended='"factory": "dark", "release": {"unattended": true}'
# mcreations: the decisions, on one line, for the commands that make a tag or a release.
mcreations() {
  local cmd
  for cmd in "gh release create v1.0 --target abc" "gh release new v1.0" "git tag v1.0" \
    "git tag -a v1.0 -m x" "git tag -s v1.0 -F n.md"; do
    mdecide "$cmd"
  done | paste -sd' ' -
}
# msorted: the allow and the ask rules of the shared file, each list sorted.
msorted() {
  mrules "$mshared" allow | LC_ALL=C sort
  mrules "$mshared" ask | LC_ALL=C sort
}
for nojq in "" 1; do
  label=${nojq:+ (python3)}
  for members in '"factory": "grey", "release": {"unattended": true}' '"factory": "dark", "release": {"unattended": false}' \
    '"factory": "dark", "release": {"unattended": "true"}' '"factory": "dark"'; do
    mfactory "$members"
    DEV_LOOP_NO_JQ=$nojq mperm --apply >/dev/null
    expect "perm: a release and a tag ask with $members$label" "ask ask ask ask ask" "$(mcreations)"
    rules_before=$(msorted)
    mfactory "$munattended"
    DEV_LOOP_NO_JQ=$nojq mperm --apply >/dev/null
    expect "perm: with release.unattended in dark, a release and a tag are allowed$label" \
      "allow allow allow allow allow" "$(mcreations)"
    mfactory "$members"
    DEV_LOOP_NO_JQ=$nojq mperm --apply >/dev/null
    expect "perm: the rules of release.unattended go when it has no effect ($members)$label" "$rules_before" \
      "$(msorted)"
  done
done
mfactory "$munattended"
mperm --apply >/dev/null
expect "perm: doctor accepts the applied rules of release.unattended" "" "$(mdoctor | grep 'permissions: ')"
for cmd in "gh release delete v1.0 --yes" "gh release delete-asset v1.0 a.zip" "gh release edit v1.0 --draft" \
  "gh release upload v1.0 a.zip" "gh release upload v1.0 a.zip --clobber" "gh release upload --clobber v1.0 a.zip" \
  "gh release -R o/r delete v1.0" "$mroot/scripts/heavy.sh gh release create v1.0" \
  "git tag -d v1.0" "git tag --delete v1.0" "git tag -f v1.0" "git tag --force v1.0" "git tag -a v1.0 -f -m x" \
  "git tag v1.0 -f" "git tag v1.0 --force" "git tag -af v1.0 -m x" "git tag -s -d v1.0" "git tag v1.0 --del" \
  "git tag -a -m x --forc v1.0" "git tag v1.0 -af -m x" "git fetch . feat/x:main"; do
  expect "perm: with release.unattended, \"$cmd\" still asks" ask "$(mdecide "$cmd")"
done
expect "perm: with release.unattended, the list of the tags with a format does not ask" allow \
  "$(mdecide "git tag -l --format=%(refname) --sort=-creatordate")"
mstrict " (unattended)" "git push origin main" "git push --force origin v1.0" "gh pr merge 3 --admin" "gh repo delete o/r"
# The owner removed one rule in that mode: this is not the removal of all, so the questions return with the mode.
mset_asks "$mshared" "$(mrules "$mshared" ask | grep -vF 'git fetch' | jq -Rn '[inputs]')"
mfactory ""
mperm --apply >/dev/null
expect "perm: one rule removed with release.unattended does not stop the questions of the next mode" \
  "ask ask ask ask ask" "$(mcreations)"
# An allow rule for a release that the owner wrote stays.
python3 -I -c 'import json, sys
settings = json.load(open(sys.argv[1]))
settings["permissions"]["allow"].append("Bash(gh release create *)")
json.dump(settings, open(sys.argv[1], "w"))' "$mshared"
expect "perm: the owner's own allow rule for a release stays" "permissions: complete" "$(mperm --apply)"
cp "$mwork/old.json" "$mshared"

# Without the guard, nothing else stops a push of the base or of tags: the ask rules for them stay.
mfactory '"guard": false'
mset_asks "$mshared" "$mold_asks"
mperm --apply >/dev/null
for cmd in "git push origin HEAD:main" "git push origin --tags" "git push origin :feat/a" "git worktree remove --force ../p" \
  "git rebase --exec x origin/main" "git -c a=b fetch origin"; do
  expect "perm: with guard false, \"$cmd\" asks" ask "$(mdecide "$cmd")"
done
# In identity mode the role check still refuses some pushes with guard false, but not a push of the base branch.
mfactory ""
mperm --apply >/dev/null
mfactory '"guard": false, "identities": {"implementer": {"login": "bot", "type": "pat"}}'
mperm --apply >/dev/null
expect "perm: with guard false and identities, a push of the base asks" ask "$(mdecide "git push origin HEAD:main")"
# The same when python3 is there but cannot run the guard (too old).
mkdir -p "$mwork/oldpy"
printf '#!/bin/sh\ncase "$*" in *guard-role.py*) exit 1 ;; esac\nexec "%s" "$@"\n' "$(command -v python3)" >"$mwork/oldpy/python3"
chmod +x "$mwork/oldpy/python3"
mfactory ""
mperm --apply >/dev/null
expect "perm: with a guard that works, no ask rule repeats it" none "$(mdecide "git push origin HEAD:main")"
PATH="$mwork/oldpy:$PATH" mperm --apply >/dev/null
expect "perm: with a python3 that cannot run the guard, a push of the base asks" ask "$(mdecide "git push origin HEAD:main")"

# A rule that the owner wrote stays, also with the text of one old rule.
mfactory ""
mperm --apply >/dev/null
mset_asks "$mshared" "$(mrules "$mshared" ask | jq -Rn '["Bash(git tag *)", "Bash(*git*push* prod)", inputs]')"
expect "perm: the owner's own ask rules stay in a file without the old set" "permissions: complete" "$(mperm --apply)"

# The owner removed every ask rule of the plugin: they do not return, and the dry run says so.
for owner_asks in '["Bash(curl *)"]' '[]' null; do
  mset_asks "$mshared" "$owner_asks"
  printf '{"permissions": {"allow": ["Bash(ls *)"]}}\n' >"$mlocal"
  mperm | grep -q '^permissions: ask rules not added: ' && pass "perm: the dry run says that removed ask rules stay out ($owner_asks)" ||
    fail "perm: the dry run is silent about the removed ask rules ($owner_asks)"
  mperm --apply >/dev/null
  expect "perm: --apply does not bring back the ask rules that the owner removed ($owner_asks)" "0 0 allow" \
    "$(mrules "$mshared" ask | grep -cv curl) $(mrules "$mlocal" ask | grep -c .) $(mdecide "$mroot/scripts/cleanup.sh")"
  expect "perm: doctor accepts the owner's choice ($owner_asks)" "" "$(mdoctor | grep 'permissions: .*ask rule')"
done
mfactory '"guard": false'
mdoctor | grep '^note    permissions: ' | grep -qF 'nothing stops a push' &&
  pass "perm: doctor notes that neither the guard nor an ask rule stops a push" ||
  fail "perm: no note about a project without the guard and without ask rules"
cp "$mwork/before.json" "$mshared"
cp "$mwork/before-local.json" "$mlocal"
mconfig "test -x run.sh && make lint"
mperm --apply >/dev/null

# A base branch not named main: the base rules follow base_branch.
mconfig "test -x run.sh && make lint" master
mperm --apply >/dev/null
mstrict " (base master)" "git push -u origin feat/x HEAD:master" "git push origin master" "git push -u origin HEAD:master -q" \
  "git push origin HEAD:refs/heads/master"
expect "perm: the loop push stays allowed with base master" allow "$(mdecide "git push -u origin HEAD")"
expect "perm: the loop rebase follows base master" allow "$(mdecide "git rebase origin/master")"
mconfig "test -x run.sh && make lint"
# Over the template alone: no allow rule matches a force push, a repository delete, a release, a tag or an
# admin merge at all.
template_allow=$(mrules "$plugin/templates/settings.json" allow)
for cmd in "git push --force" "git push -f origin main" "gh repo delete o/r" "gh release create v1" "git tag v1" \
  "git push origin --tags" "gh pr merge --admin 3" "gh pr merge 3"; do
  hit=$(printf '%s\n' "$template_allow" | while IFS= read -r rule; do
    bash -c '. "$1/scripts/lib/common.sh" && . "$1/scripts/lib/permissions.sh" && dl_perm_match "$2" "$3"' _ \
      "$plugin" "$rule" "$cmd" && echo "$rule"
  done)
  expect "perm: no template allow rule matches \"$cmd\"" "" "$hit"
done
# The rule matcher follows the documented syntax: :* and a trailing " *" match the bare command, a word
# boundary holds, * matches spaces, and other glob characters are literal.
mmatch() { bash -c '. "$1/scripts/lib/common.sh" && . "$1/scripts/lib/permissions.sh" && dl_perm_match "$2" "$3" && echo y || echo n' _ "$plugin" "$1" "$2"; }
expect "perm: matcher semantics" "y y y n y n y n y y n" "$(mmatch 'Bash(ls *)' ls) $(mmatch 'Bash(ls:*)' 'ls -la') \
$(mmatch 'Bash(ls *)' 'ls -la') $(mmatch 'Bash(ls *)' lsof) $(mmatch 'Bash(ls*)' lsof) $(mmatch 'Bash(git * main)' 'git push') \
$(mmatch 'Bash(git * main)' 'git push origin main') $(mmatch 'Bash(a?)' ab) $(mmatch Bash anything) \
$(mmatch 'Bash(make lint)' 'make lint') $(mmatch 'Read(./.env)' 'cat .env')"

# Doctor: complete rules print nothing new; the same output as without settings, less the one note.
complete_out=$(mdoctor)
expect "perm: doctor prints nothing about complete permissions" "" "$(printf '%s\n' "$complete_out" | grep 'permissions')"
# The TMPDIR line reports live free space and inodes, so it can differ between two runs: left out of both.
expect "perm: doctor output without settings is the complete output plus one note and the uncovered notes dir" \
  "$(printf '%s\n' "$complete_out" | grep -v 'project Stop hooks\|^doctor: \|^[a-zA-Z]* *TMPDIR ')" \
  "$(printf '%s\n' "$no_settings" | grep -v '^note    permissions: \|^MISSING notes: \|^doctor: \|^[a-zA-Z]* *TMPDIR ')"
# A stale allow list: the fast check changed.
mconfig "make fmt-check lint"
printf '%s\n' "$(mdoctor)" | grep -qF 'note    permissions: the allow list lacks the project commands: Bash(make fmt-check lint)' &&
  pass "perm: doctor notes a fast_check missing from the allow list" || fail "perm: no note for a stale allow list"
mconfig "test -x run.sh && make lint"
# Missing loop rules: a plugin script rule removed.
cp "$mwork/project/.claude/settings.local.json" "$mwork/local-full.json"
printf '{"permissions": {"allow": ["Bash(ls *)"]}}\n' >"$mwork/project/.claude/settings.local.json"
printf '%s\n' "$(mdoctor)" | grep -qE '^note    permissions: the allow list lacks [0-9]+ of the loop.s rules' &&
  pass "perm: doctor notes missing loop rules" || fail "perm: no note for missing loop rules"
# No allow list at all.
printf '{"permissions": {"deny": ["Bash(sudo:*)"], "additionalDirectories": ["%s"]}}\n' "$mwork/state/project/notes" \
  >"$mwork/project/.claude/settings.json"
rm "$mwork/project/.claude/settings.local.json"
out=$(mdoctor)
printf '%s\n' "$out" | grep -qF 'note    permissions: no allow list' && pass "perm: doctor notes a missing allow list" ||
  fail "perm: no note for a missing allow list"
expect "perm: a missing allow list adds no problem to the doctor's verdict" "$(printf '%s\n' "$complete_out" | tail -n 1)" \
  "$(printf '%s\n' "$out" | tail -n 1)"
# A deny rule that blocks a loop command is MISSING, in either project file; the user's file is never read.
cp "$mwork/before.json" "$mwork/project/.claude/settings.json"
cp "$mwork/local-full.json" "$mwork/project/.claude/settings.local.json"
mperm --apply >/dev/null
printf '{"permissions": {"allow": [], "deny": ["Bash(gh pr:*)"]}}\n' >"$mwork/project/.claude/settings.local.json"
out=$(mdoctor)
printf '%s\n' "$out" | grep -qF 'MISSING permissions: deny rule Bash(gh pr:*) in .claude/settings.local.json blocks "gh pr' &&
  pass "perm: doctor reports a deny on gh pr as MISSING" || fail "perm: no MISSING for a deny on gh pr"
[ "$(printf '%s\n' "$out" | tail -n 1)" != "$(printf '%s\n' "$complete_out" | tail -n 1)" ] &&
  pass "perm: a blocking deny adds a problem to the doctor's verdict" || fail "perm: a blocking deny left the verdict unchanged"
cp "$mwork/local-full.json" "$mwork/project/.claude/settings.local.json"
python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1])); d["permissions"]["deny"].append("Bash(*/scripts/gate-train.sh*)"); json.dump(d, open(sys.argv[1], "w"))' \
  "$mwork/project/.claude/settings.json"
printf '%s\n' "$(mdoctor)" | grep -qF 'MISSING permissions: deny rule Bash(*/scripts/gate-train.sh*) in .claude/settings.json blocks' &&
  pass "perm: doctor reports a deny on a plugin script as MISSING" || fail "perm: no MISSING for a deny on the plugin scripts"
cp "$mwork/before.json" "$mwork/project/.claude/settings.json"
mperm --apply >/dev/null
expect "perm: the user's own settings are never read (their deny on gh pr is not reported)" "" \
  "$(mdoctor | grep 'permissions')"

# 21. Never force-push (#53): repush.sh re-pushes a rebased branch as <branch>-vN (notes carried over, a plain
# -u push), open-pr.sh closes the superseded PRs, the gate and merge take the new name, cleanup.sh deletes a
# superseded branch only when a later version merged. Its own project, origin and fake GitHub.
export FAKE_GH_DIR="$work/gh-repush"
git init -q --bare "$work/repush.git"
git clone -q "$work/repush.git" "$work/repush" 2>/dev/null
cd "$work/repush" || exit 1
printf '{"base_branch": "main", "checks": [{"name": "unit", "command": "true", "heavy": false}]}\n' >.dev-loop.json
echo one >src.txt
git add . && git commit -q -m "chore: start" && git push -q -u origin main
rnotes() { "$plugin/scripts/paths.sh" notes "$1"; }
remote_tip() { git ls-remote origin "refs/heads/$1" | cut -f1; }
rbranch() { # rbranch NAME: a branch from origin/main with one commit of its own, pushed; back on main
  git checkout -q -B "$1" origin/main && echo "$1" >"f-${1//\//_}.txt" && git add . &&
    git commit -q -m "feat: $1" && git push -q -u origin "$1" && git checkout -q main
}
repush() { # repush DIR ARGS...: run repush.sh in DIR; sets out (stdout) and rc
  out=$(cd "$1" && shift && "$plugin/scripts/repush.sh" "$@" 2>"$work/repush.err")
  rc=$?
}
pr_state() { cat "$FAKE_GH_DIR/${1//\//_}.state" 2>/dev/null; }
rclass() { awk -F'\t' -v s="$2" -v b="$3" '$2 == s && $3 == b {print $1}' "$1"; }

# A branch in its worktree, pushed with its notes; the base moves and the branch is rebased locally.
git worktree add -q -b fix/701-thing "$work/repush-701" origin/main
(cd "$work/repush-701" && echo a >a.txt && git add a.txt && git commit -q -m "fix: a (Refs #701)" &&
  git push -q -u origin fix/701-thing)
printf 'fix(x): the thing (#701)\n\n## Summary\n- a\n\nCloses #701\n' >"$(rnotes fix/701-thing)"
old_head=$(git rev-parse fix/701-thing)
gh pr create --head fix/701-thing --title "fix(x): the thing (#701)" --body-file /dev/null >/dev/null
echo two >>src.txt && git commit -q -am "chore: the base moves" && git push -q origin main
(cd "$work/repush-701" && git fetch -q origin && git rebase -q origin/main)
rebased=$(git rev-parse fix/701-thing)

echo dirty >"$work/repush-701/dirty.txt"
repush "$work/repush-701" fix/701-thing
[ "$rc" -ne 0 ] && pass "repush: refuses a dirty tree" || fail "repush pushed from a dirty tree"
expect "repush: a refused run pushes nothing" "" "$(git ls-remote origin 'refs/heads/fix/701-thing-v*')"
rm "$work/repush-701/dirty.txt"
repush "$work/repush-701" main
[ "$rc" -ne 0 ] && pass "repush: refuses the base branch" || fail "repush re-pushed the base branch"
repush "$work/repush-701" fix/799-missing
[ "$rc" -ne 0 ] && pass "repush: refuses a branch that does not exist" || fail "repush took a missing branch"

repush "$work/repush-701" fix/701-thing
expect "repush: exit 0 on a clean rebased branch" 0 "$rc"
expect "repush: prints the new name as its last line" fix/701-thing-v2 "$(printf '%s\n' "$out" | tail -n 1)"
expect "repush: the new name is on the remote at the rebased head" "$rebased" "$(remote_tip fix/701-thing-v2)"
expect "repush: the old remote branch is never moved" "$old_head" "$(remote_tip fix/701-thing)"
expect "repush: the old local branch is kept" "$rebased" "$(git rev-parse fix/701-thing)"
expect "repush: the worktree continues on the new branch" fix/701-thing-v2 \
  "$(git -C "$work/repush-701" rev-parse --abbrev-ref HEAD)"
expect "repush: a plain -u push, the new branch tracks its own remote branch" origin/fix/701-thing-v2 \
  "$(git -C "$work/repush-701" rev-parse --abbrev-ref '@{upstream}')"
expect "repush: the notes file is carried over to the new name" "fix(x): the thing (#701)" \
  "$(head -n 1 "$(rnotes fix/701-thing-v2)" 2>/dev/null)"
grep -qF 'Closes #701' "$(rnotes fix/701-thing-v2)" 2>/dev/null &&
  grep -qF "Supersedes \`fix/701-thing\` at $rebased $old_head " "$(rnotes fix/701-thing-v2)" &&
  pass "repush: the new notes keep the ticket and record what they supersede, at its local and remote tips" ||
  fail "repush: notes without the Supersedes record"
[ -f "$(rnotes fix/701-thing)" ] && pass "repush: the old notes file is kept" || fail "repush removed the old notes"

# The next free suffix: a version already on the remote, or a notes file of that name, is never reused.
git push -q origin "$old_head:refs/heads/fix/701-thing-v3"
echo stray >"$(rnotes fix/701-thing-v4)"
echo three >>src.txt && git commit -q -am "chore: the base moves again" && git push -q origin main
(cd "$work/repush-701" && git fetch -q origin && git rebase -q origin/main)
repush "$work/repush-701"
expect "repush: without a name it takes the checked-out branch and skips used suffixes" fix/701-thing-v5 \
  "$(printf '%s\n' "$out" | tail -n 1)"
expect "repush: an existing remote version is never overwritten" "$old_head" "$(remote_tip fix/701-thing-v3)"
expect "repush: an existing notes file of a candidate name is never overwritten" stray "$(cat "$(rnotes fix/701-thing-v4)")"
rm -f "$(rnotes fix/701-thing-v4)"
grep -qF 'Supersedes `fix/701-thing-v2`' "$(rnotes fix/701-thing-v5)" 2>/dev/null &&
  pass "repush: a second re-push supersedes the previous version" || fail "repush: v5 notes do not name v2"
grep -nE -- '--force|push[^|]* -f( |$)|[[:space:]]\+refs/|--mirror' "$plugin/scripts/repush.sh" >/dev/null &&
  fail "repush.sh has a forced push" || pass "repush.sh has no forced push"

# The tooling takes <type>/<n>-<slug>-vN names.
expect "names: dl_loop_branch takes a -vN name (default patterns)" yes \
  "$(bash -c '. "$1/scripts/lib/common.sh"; dl_load_config; dl_loop_branch "$2" && echo yes' _ "$plugin" fix/701-thing-v5)"
printf '{"base_branch": "main", "checks": [{"name": "unit", "command": "true"}], "github": {"feature_patterns": ["fix/*"]}}\n' \
  >"$work/repush-patterns.json"
expect "names: dl_loop_branch takes a -vN name (configured patterns)" yes \
  "$(DEV_LOOP_CONFIG="$work/repush-patterns.json" bash -c '. "$1/scripts/lib/common.sh"; dl_load_config; dl_loop_branch "$2" && echo yes' _ "$plugin" fix/701-thing-v5)"
expect "names: the ticket of a -vN branch without notes is its number" 701 \
  "$(bash -c '. "$1/scripts/lib/common.sh"; dl_notes_ticket /nonexistent "$2"' _ "$plugin" fix/701-thing-v5)"
expect "names: paths.sh notes of a -vN branch" pr-fix_701-thing-v5.md "$(basename "$(rnotes fix/701-thing-v5)")"

# open-pr.sh opens the new PR and closes the open PRs of the versions it supersedes, pointing to it.
gh pr create --head fix/701-thing-v2 --title "v2" --body-file /dev/null >/dev/null
"$plugin/scripts/open-pr.sh" fix/701-thing-v5 >/dev/null
expect "open-pr: the new version's PR is open" OPEN "$(pr_state fix/701-thing-v5)"
expect "open-pr: the superseded PRs are closed" "CLOSED CLOSED" "$(pr_state fix/701-thing) $(pr_state fix/701-thing-v2)"
new_pr=$(cat "$FAKE_GH_DIR/fix_701-thing-v5.number")
grep -qF "#$new_pr" "$FAKE_GH_DIR/fix_701-thing.comment" 2>/dev/null &&
  grep -qF "fix/701-thing-v5" "$FAKE_GH_DIR/fix_701-thing.comment" &&
  pass "open-pr: the closed PR's comment points to the new PR" || fail "open-pr: no comment pointing to the new PR"
gh pr create --head fix/702-other --title "other" --body-file /dev/null >/dev/null 2>&1
"$plugin/scripts/open-pr.sh" fix/702-other >/dev/null
expect "open-pr: a branch without a version suffix closes nothing" OPEN "$(pr_state fix/702-other)"
rm -f "$FAKE_GH_DIR"/fix_702-other.*
# A name that only looks like a version closes nothing: neither a Supersedes line nor ancestry links it.
rbranch feat/708-api && gh pr create --head feat/708-api --title api --body-file /dev/null >/dev/null
rbranch feat/708-api-v2 && printf 'feat: api v2 (#708)\n\nCloses #708\n' >"$(rnotes feat/708-api-v2)"
"$plugin/scripts/open-pr.sh" feat/708-api-v2 >/dev/null 2>"$work/openpr.err"
expect "open-pr: an unrelated PR whose name looks like an earlier version stays open" OPEN "$(pr_state feat/708-api)"
grep -qF "left the PR of feat/708-api open" "$work/openpr.err" && pass "open-pr: says why it left that PR open" ||
  fail "open-pr: no warning for the PR it left open"
# Ancestry alone is enough: the new version builds on the old PR's head.
rbranch feat/710-grow && gh pr create --head feat/710-grow --title grow --body-file /dev/null >/dev/null
git checkout -q -B feat/710-grow-v2 feat/710-grow && echo more >>f-feat_710-grow.txt && git commit -q -am "feat: more" &&
  git push -q -u origin feat/710-grow-v2 && git checkout -q main
printf 'feat: grow (#710)\n\nCloses #710\n' >"$(rnotes feat/710-grow-v2)"
"$plugin/scripts/open-pr.sh" feat/710-grow-v2 >/dev/null 2>&1
expect "open-pr: an earlier version whose head the new one contains is closed" CLOSED "$(pr_state feat/710-grow)"
# Without the new PR's number nothing is closed, with a warning.
rbranch feat/709-n && gh pr create --head feat/709-n --title n --body-file /dev/null >/dev/null
rbranch feat/709-n-v2 && printf 'feat: n (#709)\n\nSupersedes `feat/709-n`\n' >"$(rnotes feat/709-n-v2)"
FAKE_GH_FAIL_NUMBER=1 "$plugin/scripts/open-pr.sh" feat/709-n-v2 >/dev/null 2>"$work/openpr.err"
expect "open-pr: without the new PR's number no superseded PR is closed" "OPEN OPEN" \
  "$(pr_state feat/709-n) $(pr_state feat/709-n-v2)"
grep -qF "could not read the PR number of feat/709-n-v2" "$work/openpr.err" &&
  pass "open-pr: warns when it cannot read the new PR's number" || fail "open-pr: no warning without the PR number"

# repush.sh warns visibly when the notes copy fails; the push stands.
git worktree add -q -b fix/711-ro "$work/repush-711" origin/main
(cd "$work/repush-711" && echo r >r.txt && git add r.txt && git commit -q -m "fix: r" && git push -q -u origin fix/711-ro)
printf 'fix: ro (#711)\n' >"$(rnotes fix/711-ro)"
chmod a-w "$("$plugin/scripts/paths.sh" notes-dir)"
repush "$work/repush-711" fix/711-ro
chmod u+w "$("$plugin/scripts/paths.sh" notes-dir)"
expect "repush: a failed notes copy does not undo the push" "0 fix/711-ro-v2" "$rc $(remote_tip fix/711-ro-v2 | sed 's/.\{1,\}/fix\/711-ro-v2/')"
grep -qF "notes file could not be written" "$work/repush.err" &&
  pass "repush: warns visibly when the notes copy fails" || fail "repush: no warning for a failed notes copy"
git worktree remove --force "$work/repush-711"

# The gate and merge take the new name; merge-train opens the PR from the new branch's notes.
out=$("$plugin/scripts/gate-train.sh" fix/701-thing-v5 2>&1)
expect "gate: a -vN branch gates green" 0 "$?"
out=$("$plugin/scripts/merge-train.sh" fix/701-thing-v5 2>&1)
expect "merge: a -vN branch merges" 0 "$?"
expect "merge: the -vN PR is merged" MERGED "$(pr_state fix/701-thing-v5)"
git fetch -q --prune origin

# cleanup.sh: superseded only when a later version merged (ledger or merged PR); the dangerous directions.
git push -q origin "$old_head:refs/heads/fix/701-thing-v6"            # a later version, not merged
rbranch feat/702-other && rbranch feat/702-other-v2                    # successor with an open PR
gh pr create --head feat/702-other-v2 --title v2 --body-file /dev/null >/dev/null
printf 'feat: other (#702)\n\nCloses #702\n' >"$(rnotes feat/702-other)"
rbranch feat/703-gone && rbranch feat/703-gone-v2                      # successor closed unmerged
gh pr create --head feat/703-gone-v2 --title v2 --body-file /dev/null >/dev/null && echo CLOSED >"$FAKE_GH_DIR/feat_703-gone-v2.state"
rbranch feat/704-d && rbranch feat/704-d-v2                            # successor merged by PR only
printf 'feat: d (#704)\n\nSupersedes `feat/704-d` at %s (re-pushed)\n' "$(git rev-parse feat/704-d)" >"$(rnotes feat/704-d-v2)"
rbranch feat/712-api && rbranch feat/712-api-v2                        # same-name successor, no record
gh pr create --head feat/712-api-v2 --title v2 --body-file /dev/null >/dev/null && gh pr merge feat/712-api-v2 --squash >/dev/null
rbranch feat/713-m && rbranch feat/713-m-v2                            # the old branch moved on (locally)
printf 'feat: m (#713)\n\nSupersedes `feat/713-m` at %s\n' "$(git rev-parse feat/713-m)" >"$(rnotes feat/713-m-v2)"
gh pr create --head feat/713-m-v2 --title v2 --body-file /dev/null >/dev/null && gh pr merge feat/713-m-v2 --squash >/dev/null
git branch -q feat/714-c origin/main && rbranch feat/714-c-v2          # contained in the base, no record
gh pr create --head feat/714-c-v2 --title v2 --body-file /dev/null >/dev/null && gh pr merge feat/714-c-v2 --squash >/dev/null
git checkout -q feat/713-m && echo later >>f-feat_713-m.txt && git commit -q -am "feat: after the re-push" && git checkout -q main
gh pr create --head feat/704-d-v2 --title v2 --body-file /dev/null >/dev/null && gh pr merge feat/704-d-v2 --squash >/dev/null
rbranch feat/706-e && gh pr create --head feat/706-e --title e --body-file /dev/null >/dev/null
rbranch feat/706-e-v2 && gh pr create --head feat/706-e-v2 --title v2 --body-file /dev/null >/dev/null &&
  gh pr merge feat/706-e-v2 --squash >/dev/null                        # merged, but the old PR is still open
rbranch feat/707-api && rbranch feat/7070-api-v2                       # another ticket's name is no successor
gh pr create --head feat/7070-api-v2 --title x --body-file /dev/null >/dev/null && gh pr merge feat/7070-api-v2 --squash >/dev/null
rbranch feat/705-plan-v2 && printf '705\tOPEN\t\n' >"$FAKE_GH_DIR/issues.tsv"
git fetch -q origin

out=$("$plugin/scripts/cleanup.sh" 2>&1)
report=$(echo "$out" | sed -n 's/^report: //p')
for row in "superseded local fix/701-thing" "superseded remote fix/701-thing" "superseded local fix/701-thing-v2" \
  "superseded remote fix/701-thing-v2" "keep remote fix/701-thing-v3" "keep remote fix/701-thing-v6" \
  "keep local feat/702-other" "keep remote feat/702-other" "keep local feat/703-gone" "superseded local feat/704-d" \
  "superseded remote feat/704-d" "keep local feat/706-e" "keep local feat/707-api" "keep local feat/705-plan-v2" \
  "keep local feat/712-api" "keep remote feat/712-api" "keep local feat/713-m" "superseded remote feat/713-m" "merged local feat/714-c"; do
  read -r want scope name <<<"$row"
  expect "cleanup: $scope $name is $want" "$want" "$(rclass "$report" "$scope" "$name")"
done
grep -q "^superseded"$'\t'"local"$'\t'"fix/701-thing"$'\t'".*fix/701-thing-v5" "$report" &&
  pass "cleanup: a superseded branch names the version that merged" || fail "cleanup: no successor in the reason"
grep -q "feat/712-api"$'\t'".*no Supersedes record" "$report" &&
  pass "cleanup: a same-name later version without a Supersedes record keeps the branch, and says why" ||
  fail "cleanup: no 'no Supersedes record' reason"
grep -q "^keep"$'\t'"local"$'\t'"feat/713-m"$'\t'".*moved on since the re-push" "$report" &&
  pass "cleanup: a branch with commits after the re-push is kept, and says why" ||
  fail "cleanup: no 'moved on since the re-push' reason"
grep -q "feat/705-plan-v2.*issue #705 is open" "$report" &&
  pass "cleanup: the ticket number of a -vN name is found" || fail "cleanup: no ticket for feat/705-plan-v2"
echo "$out" | grep -q "^superseded local  *fix/701-thing " &&
  pass "cleanup: the dry run lists the superseded branches" || fail "cleanup: the dry run does not list them"
expect "cleanup: the dry run deletes nothing" "$old_head" "$(remote_tip fix/701-thing)"

out=$("$plugin/scripts/cleanup.sh" --apply 2>&1)
echo "$out"
expect "cleanup --apply: superseded branches are deleted locally" "" \
  "$(git branch --list fix/701-thing fix/701-thing-v2 feat/704-d)"
expect "cleanup --apply: superseded branches are deleted on the remote" "" \
  "$(git ls-remote origin refs/heads/fix/701-thing refs/heads/fix/701-thing-v2 refs/heads/feat/704-d)"
expect "cleanup --apply: unrecorded and moved-on originals are kept" "feat/712-api feat/713-m" \
  "$(git branch --list --format='%(refname:short)' feat/712-api feat/713-m | paste -sd' ' -)"
expect "cleanup --apply: a same-name branch without a record is kept on the remote" "$old_head" "$(remote_tip fix/701-thing-v3)"
expect "cleanup --apply: an unmerged successor keeps the original, locally and remotely" "feat/702-other feat/702-other" \
  "$(git branch --list --format='%(refname:short)' feat/702-other) $(git ls-remote origin refs/heads/feat/702-other | sed 's:.*refs/heads/::')"
expect "cleanup --apply: originals of unmerged, open or foreign successors are kept" \
  "feat/703-gone feat/706-e feat/707-api" \
  "$(git branch --list --format='%(refname:short)' feat/703-gone feat/706-e feat/707-api | paste -sd' ' -)"
expect "cleanup --apply: a later unmerged version is kept" "$old_head" "$(remote_tip fix/701-thing-v6)"
bundle=$(echo "$out" | sed -n 's/^archived [0-9]* tips to //p')
git fetch -q "$bundle" "refs/remotes/origin/fix/701-thing:refs/heads/restored701" 2>/dev/null &&
  expect "cleanup --apply: the bundle restores a superseded branch" "$old_head" "$(git rev-parse restored701)" ||
  fail "cleanup: the bundle lacks the superseded remote branch"
git branch -q -D restored701 2>/dev/null
[ -f "$("$plugin/scripts/paths.sh" notes-dir)/merged/pr-fix_701-thing.md" ] &&
  pass "cleanup --apply: the notes of a deleted superseded branch move to notes/merged" ||
  fail "cleanup: the superseded notes file was not archived"
[ -f "$(rnotes feat/702-other)" ] && pass "cleanup --apply: the notes of a kept original stay" || fail "cleanup moved kept notes"

# A notes file that ends with the PR footer keeps it last: the Supersedes line goes before it (#76).
git worktree add -q -b fix/730-footer "$work/repush-730" origin/main
(cd "$work/repush-730" && echo f >f730.txt && git add f730.txt && git commit -q -m "fix: f (Refs #730)" &&
  git push -q -u origin fix/730-footer)
printf 'fix: footer (#730)\n\n## Summary\n- f\n\n\360\237\244\226 Generated with [Claude Code](https://claude.com/claude-code)\n' \
  >"$(rnotes fix/730-footer)"
repush "$work/repush-730" fix/730-footer
expect "repush: a notes file with a footer is carried over" "0 fix/730-footer-v2" "$rc $(printf '%s\n' "$out" | tail -n 1)"
expect "repush: the footer stays the last line, once, after the Supersedes line" \
  "Supersedes|blank|footer|1" \
  "$(tail -n 3 "$(rnotes fix/730-footer-v2)" | awk '/^Supersedes `fix\/730-footer` at / {print "Supersedes"; next}
    /^$/ {print "blank"; next} /Generated with \[Claude Code\]/ {print "footer"; next} {print "other: " $0}' |
    paste -sd'|' -)|$(grep -c 'Generated with' "$(rnotes fix/730-footer-v2)")"
expect "repush: the body before the footer is kept" "- f" "$(sed -n 4p "$(rnotes fix/730-footer-v2)")"
git worktree remove --force "$work/repush-730"
# CRLF notes stay CRLF and notes without a final newline still end without one (#82): the changes are
# the Supersedes line and its blank line before the footer, the blank lines before the footer becoming one
# and the blank lines after it dropped; every other byte is the original's.
rfooter=$'\360\237\244\226 Generated with [Claude Code](https://claude.com/claude-code)'
# rcheck NAME BRANCH EOL BODY FOOTER [PREFIX [AFTER]]: notes BODY+FOOTER re-pushed must be PREFIX, the
# Supersedes line, then (with a footer) EOL EOL AFTER; PREFIX is BODY with a footer, else BODY EOL EOL, and
# AFTER is FOOTER.
rcheck() {
  local sup prefix
  rbranch "$2" && printf '%s%s' "$4" "$5" >"$(rnotes "$2")"
  repush "$work/repush" "$2"
  expect "repush: $1 notes are carried over" "0 $2-v2" "$rc $(printf '%s\n' "$out" | tail -n 1)"
  sup=$(grep -a '^Supersedes `' "$(rnotes "$2-v2")" | tr -d '\r')
  printf '%s\n' "$sup" | grep -qE "^Supersedes \`$2\` at [0-9a-f]{40} \\(" &&
    pass "repush: $1 notes get the Supersedes line" || fail "repush: $1 notes Supersedes line: $sup"
  if [ -n "$5" ]; then
    prefix=${6-$4}
    printf '%s%s%s%s%s' "$prefix" "$sup" "$3" "$3" "${7-$5}" >"$work/repush.expected"
  else
    prefix=${6-$4$3$3}
    printf '%s%s' "$prefix" "$sup" >"$work/repush.expected"
  fi
  cmp -s "$work/repush.expected" "$(rnotes "$2-v2")" &&
    pass "repush: $1 notes are unchanged but for the Supersedes line" ||
    fail "repush: $1 notes differ: $(od -c "$(rnotes "$2-v2")" | tail -n 4)"
}
rcheck "CRLF" fix/731-crlf $'\r\n' $'fix: crlf (#731)\r\n\r\n## Summary\r\n- c\r\n\r\n' "$rfooter"$'\r\n'
rcheck "CRLF unterminated" fix/732-crlf-open $'\r\n' $'fix: c (#732)\r\n\r\n## Summary\r\n- c\r\n\r\n' "$rfooter"
rcheck "unterminated" fix/733-open $'\n' $'fix: open (#733)\n\n## Summary\n- o\n\n' "$rfooter"
rcheck "unterminated, no footer" fix/734-open-plain $'\n' $'fix: plain (#734)\n\n## Summary\n- p\n\nCloses #734' ""
# Mixed endings: the added lines are CRLF when any line ends in CR; the LF footer keeps its LF.
rcheck "mixed-ending" fix/735-mixed $'\r\n' $'fix: m (#735)\n\n## Summary\r\n- m\r\n\r\n' "$rfooter"$'\n'
# Two blank lines before the footer become one, blank lines after it are dropped.
rcheck "blank-padded" fix/736-blanks $'\n' $'fix: b (#736)\n\n- b\n\n\n' "$rfooter"$'\n\n\n' \
  $'fix: b (#736)\n\n- b\n\n' "$rfooter"$'\n'
rcheck "CRLF blank-padded" fix/740-crlf-blanks $'\r\n' $'fix: b (#740)\r\n\r\n- b\r\n\r\n\r\n' "$rfooter"$'\r\n' \
  $'fix: b (#740)\r\n\r\n- b\r\n\r\n'
# A last byte that is a bare CR is kept once, on a body line or on the footer.
rcheck "bare-CR, no footer" fix/737-cr $'\r\n' $'fix: r (#737)\r\n\r\nCloses #737\r' "" \
  $'fix: r (#737)\r\n\r\nCloses #737\r\n\r\n'
rcheck "bare-CR footer" fix/738-cr-footer $'\r\n' $'fix: f (#738)\r\n\r\n- f\r\n\r\n' "$rfooter"$'\r'
# A bare CR on a blank line after the footer is dropped with that line: the footer keeps its CRLF.
rcheck "CR after the footer" fix/741-cr-after $'\r\n' $'fix: t (#741)\r\n\r\n' "$rfooter"$'\r\n\r' $'fix: t (#741)\r\n\r\n' "$rfooter"$'\r\n'
# A final NUL byte is a last line without a newline: no newline is added after the Supersedes line.
rbranch fix/739-nul && { printf 'fix: n (#739)\n\nCloses #739'; printf '\000'; } >"$(rnotes fix/739-nul)"
repush "$work/repush" fix/739-nul
expect "repush: NUL-ending notes are carried over" "0 fix/739-nul-v2" "$rc $(printf '%s\n' "$out" | tail -n 1)"
expect "repush: NUL-ending notes end with the Supersedes line, no newline added" "0|Supersedes" \
  "$(tail -c 1 "$(rnotes fix/739-nul-v2)" | wc -l | tr -d ' ')|$(tail -n 1 "$(rnotes fix/739-nul-v2)" | cut -c1-10)"

# No skill or agent text tells anyone to force-push.
forced=$(grep -rnE -- 'push --force|push -f|--force-with-lease|force-push|force push' "$plugin/skills" "$plugin/agents" |
  grep -viE 'never')
expect "docs: no skill or agent text tells anyone to force-push" "" "$forced"
export FAKE_GH_DIR="$work/gh"

# 22. Status (#55): the event log (gate, merge, heavy and event.sh lines, valid JSON, rotated with one
# old file kept, write errors ignored) and status.sh (read-only: the gate, the heavy slots, the loop
# worktrees, the last merge, open tickets, the orchestrator's last event and a verdict; --json).
swork="$work/status"
shome="$swork/home"
git init -q --bare "$swork/origin.git"
git clone -q "$swork/origin.git" "$swork/project" 2>/dev/null
cd "$swork/project" || exit 1
cat >.dev-loop.json <<'EOF'
{"base_branch": "main", "checks": [{"name": "unit", "command": "sleep 4; echo unit ok", "heavy": false}],
 "heavy": {"slots": 2, "poll_seconds": 1}}
EOF
echo one >src.txt
git add . && git commit -q -m "chore: start" && git push -q -u origin main
sstate="$shome/project"
sevents="$sstate/events.jsonl"
# senv COMMAND...: run COMMAND with the status section's state, lock directory and fake gh store.
senv() { DEV_LOOP_HOME="$shome" DEV_LOOP_LOCK_DIR="$swork/locks" FAKE_GH_DIR="$swork/gh" "$@"; }
sstatus() { senv "$plugin/scripts/status.sh" --no-gh "$@" 2>&1; }
# valid_lines FILE: "jq|python3" counts of the lines of FILE that parse as JSON objects (all of them: "n|n").
valid_lines() {
  printf '%s|%s' "$(jq -R 'fromjson? | objects | 1' "$1" 2>/dev/null | wc -l | tr -d ' ')" \
    "$(python3 -I -c '
import json, sys
n = 0
for line in open(sys.argv[1], encoding="utf-8"):
    try:
        n += isinstance(json.loads(line), dict)
    except ValueError:
        pass
print(n)' "$1")"
}
# sjson FILTER [STATUS_ARGS...]: the jq FILTER of status.sh --json.
sjson() {
  local filter=$1
  shift
  sstatus --json "$@" | jq -r "$filter" 2>/dev/null
}
# wait_event EVENT [FILE]: wait (up to 15 s) until an event of that name is in the log.
wait_event() {
  local _i
  for _i in $(seq 1 75); do grep -q "\"event\":\"$1\"" "${2:-$sevents}" 2>/dev/null && return 0; sleep 0.2; done
  return 1
}

expect "status: paths.sh events is the event log in the state directory" "$sevents" \
  "$(senv "$plugin/scripts/paths.sh" events)"

# Idle: nothing ran yet, no event log; status reads nothing it cannot find and writes nothing.
mkdir -p "$sstate"
out=$(sstatus)
echo "$out"
expect "status: a fresh project is idle" "verdict: idle" "$(echo "$out" | tail -n 1)"
echo "$out" | grep -q '^gate: not running' && pass "status: idle shows the gate not running" ||
  fail "status: idle gate line"
expect "status: status.sh creates no event log" "" "$(ls "$sstate")"
expect "status: --json is valid for jq" idle "$(sjson .verdict.state)"
sstatus --json | python3 -I -c 'import json, sys; v = json.load(sys.stdin); sys.exit(v["verdict"]["state"] != "idle")' &&
  pass "status: --json is valid for python3" || fail "status: --json not valid for python3"
expect "status: the python3 fallback gives the same verdict" idle \
  "$(DEV_LOOP_NO_JQ=1 sstatus --json | jq -r .verdict.state)"
expect "status: --json has every top-level key" "gate heavy last_merge now open_tickets orchestrator repo verdict worktrees" \
  "$(sjson 'keys | join(" ")')"

# event.sh: one valid JSON line per call, quotes, backslashes, tabs and other scripts kept, who fixed.
senv "$plugin/scripts/event.sh" agent-started ticket=11 'detail=say "hi" \ back	tab é' who=gate t=x \
  'bad key=1' novalue
expect "status: event.sh exits 0" 0 $?
expect "status: event lines are valid JSON for jq and python3" "1|1" "$(valid_lines "$sevents")"
line=$(tail -n 1 "$sevents")
expect "status: event.sh records who orchestrator, the event and its keys" \
  'orchestrator|agent-started|11|say "hi" \ back	tab é|null|null' \
  "$(printf '%s' "$line" | jq -r '[.who, .event, .ticket, .detail, .["bad key"], .novalue] | map(tostring) | join("|")')"
printf '%s' "$line" | jq -e '.t | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$")' >/dev/null &&
  pass "status: an event has a UTC time" || fail "status: event time $line"
senv "$plugin/scripts/event.sh" 'na"me' 'detail=x"y' && expect "status: a quoted event name stays valid JSON" "2|2" \
  "$(valid_lines "$sevents")"
expect "status: event.sh without an event is a usage error" 2 "$(senv "$plugin/scripts/event.sh" 2>/dev/null; echo $?)"

# Rotation: over the cap the log moves to events.jsonl.1 (one old file kept) and a new one starts.
rot="$swork/rot"
for n in $(seq 1 30); do
  DEV_LOOP_EVENTS_MAX_BYTES=400 DEV_LOOP_HOME="$rot" "$plugin/scripts/event.sh" "step-$n" detail="event number $n"
done
[ -s "$rot/project/events.jsonl.1" ] && [ "$(wc -c <"$rot/project/events.jsonl" | tr -d ' ')" -lt 600 ] &&
  pass "status: the log rotates at the cap and keeps the old file as .1" || fail "status: no rotation"
expect "status: only one old file is kept" "events.jsonl events.jsonl.1" "$(cd "$rot/project" && echo *)"
expect "status: the newest event is in the current log" step-30 "$(tail -n 1 "$rot/project/events.jsonl" | jq -r .event)"
rot_lines=$(($(wc -l <"$rot/project/events.jsonl") + 0))
expect "status: the rotated log is valid JSON" "$(wc -l <"$rot/project/events.jsonl.1" | tr -d ' ')|$(wc -l <"$rot/project/events.jsonl.1" | tr -d ' ')" \
  "$(valid_lines "$rot/project/events.jsonl.1")"
expect "status: the current log is valid JSON" "$rot_lines|$rot_lines" "$(valid_lines "$rot/project/events.jsonl")"

# A write error never fails a step: the event log is a directory here.
bad="$swork/bad"
mkdir -p "$bad/project/events.jsonl"
err=$(DEV_LOOP_HOME="$bad" "$plugin/scripts/event.sh" agent-started 2>&1)
expect "status: event.sh ignores a write error" "0|" "$?|$err"
err=$(DEV_LOOP_HOME="$bad" DEV_LOOP_LOCK_DIR="$swork/locks" "$plugin/scripts/heavy.sh" bash -c 'echo ran' 2>/dev/null)
expect "status: heavy.sh runs its command when the event log cannot be written" "0|ran" "$?|$err"

# A real gate with a slow stage: running, its stage and log, a waiting verdict; then the merge's events.
git checkout -q -b feat/7-gated
echo two >>src.txt && git commit -q -am "feat: two (Refs #7)" && git push -q -u origin feat/7-gated
git checkout -q main
mkdir -p "$(senv "$plugin/scripts/paths.sh" notes-dir)"
printf 'feat: two (#7)\n\nCloses #7\n' >"$(senv "$plugin/scripts/paths.sh" notes feat/7-gated)"
senv "$plugin/scripts/gate-train.sh" feat/7-gated >"$swork/gate.out" 2>&1 &
gate_bg=$!
wait_event stage-started || fail "status: the gate wrote no stage-started event"
out=$(sstatus)
echo "$out"
echo "$out" | grep -qE "^gate: running, pid [0-9]+, .*train: feat/7-gated" && pass "status: shows the running gate and its train" ||
  fail "status: no running gate line"
echo "$out" | grep -qE "^  stage unit: .*output [0-9]+s ago.*log .*train-unit.log" &&
  pass "status: shows the running stage, its output age and its log" || fail "status: no stage line"
echo "$out" | tail -n 1 | grep -qE '^verdict: waiting on gate stage unit \(output [0-9]+s ago\)$' &&
  pass "status: a running gate is a waiting verdict" || fail "status: verdict while the gate runs"
expect "status: --json names the running stage" "true|unit|waiting" \
  "$(sjson '[.gate.running, .gate.stages[0].name, .verdict.state] | map(tostring) | join("|")')"
wait "$gate_bg"
expect "status: the gate stays green with events" 0 $?
grep -q '^TRAIN GREEN' "$swork/gate.out" && pass "status: the gate prints TRAIN GREEN as before" || fail "status: gate output"
expect "status: the gate's events in order" "train-started stage-started:unit stage-ended:unit:0 train-ended:0:green" \
  "$(jq -r 'select(.who == "gate") | [.event, .stage, .rc, .result] | map(select(. != null)) | join(":")' "$sevents" | paste -sd' ' -)"
expect "status: train-started records the gate's pid and branches" "feat/7-gated|yes" \
  "$(jq -r 'select(.event == "train-started") | [.branches, (.pid | test("^[0-9]+$") | if . then "yes" else "no" end)] | join("|")' "$sevents")"
expect "status: after the gate the gate is not running" "gate: not running" "$(sstatus | grep '^gate:')"
senv "$plugin/scripts/merge-train.sh" feat/7-gated >"$swork/merge.out" 2>&1
expect "status: the merge is green with events" 0 $?
expect "status: the merge's events" "merge-started:feat/7-gated merged:feat/7-gated:7 merge-ended:0" \
  "$(jq -r 'select(.who == "merge") | [.event, .branches, .branch, .ticket, .rc] | map(select(. != null)) | join(":")' "$sevents" | paste -sd' ' -)"
sstatus | grep -qE '^last merge: feat/7-gated #7, [0-9]+s ago' && pass "status: shows the last merge from the ledger" ||
  fail "status: no last merge line"
expect "status: all event lines so far are valid JSON" "$(wc -l <"$sevents" | tr -d ' ')|$(wc -l <"$sevents" | tr -d ' ')" \
  "$(valid_lines "$sevents")"

# A heavy job holds a slot: status names its slot, pid and repository; the slot is free after release.
DEV_LOOP_HOME="$shome" DEV_LOOP_LOCK_DIR="$swork/locks" "$plugin/scripts/heavy.sh" bash -c 'sleep 4' >/dev/null 2>&1 &
heavy_bg=$!
wait_event slot-acquired || fail "status: heavy.sh wrote no slot-acquired event"
out=$(sstatus)
echo "$out"
echo "$out" | grep -qE "^heavy: 1 of 2 slots in use" && pass "status: counts the heavy slots in use" || fail "status: heavy line"
echo "$out" | grep -qE "^  slot 1: pid $heavy_bg, project, [0-9]+s: bash -c sleep 4" &&
  pass "status: names the slot's holder" || fail "status: no slot holder line"
echo "$out" | tail -n 1 | grep -qE '^verdict: waiting on heavy job in slot 1 \(output [0-9]+s ago\)$' &&
  pass "status: a heavy job of this repository is a waiting verdict" || fail "status: heavy verdict"
expect "status: --json lists the holder" "1|$heavy_bg|project" \
  "$(sjson '.heavy.held[0] | [.slot, .pid, .repo] | map(tostring) | join("|")')"
wait "$heavy_bg"
expect "status: a released slot is free" "heavy: 0 of 2 slots in use" "$(sstatus | grep '^heavy:')"
expect "status: heavy.sh records acquired and released with rc" "slot-acquired:1 slot-released:1:0" \
  "$(jq -r 'select(.who == "heavy") | [.event, .slot, .rc] | map(select(. != null)) | join(":")' "$sevents" | paste -sd' ' -)"

# Loop worktrees, with and without notes; the orchestrator's events drive the verdict.
git worktree add -q -b feat/11-alpha "$swork/wt-alpha" origin/main
(cd "$swork/wt-alpha" && echo a >a.txt && git add a.txt && git commit -q -m "feat: a (Refs #11)" && git push -q -u origin feat/11-alpha)
printf 'feat: a (#11)\n\nCloses #11\n' >"$(senv "$plugin/scripts/paths.sh" notes feat/11-alpha)"
git worktree add -q -b fix/12-beta "$swork/wt-beta" origin/main
(cd "$swork/wt-beta" && echo b >b.txt && git add b.txt && git commit -q -m "fix: b (Refs #12)")
senv "$plugin/scripts/event.sh" agent-started ticket=11
out=$(sstatus)
echo "$out"
echo "$out" | grep -qE "^  feat/11-alpha #11: commit [0-9]+s ago, notes [0-9]+s ago, pushed, ahead 1 behind 0 \($swork/wt-alpha\)$" &&
  pass "status: a worktree with notes, pushed" || fail "status: alpha worktree line"
echo "$out" | grep -qE "^  fix/12-beta #12: commit [0-9]+s ago, no notes, not pushed, ahead 1 behind 0 \($swork/wt-beta\)$" &&
  pass "status: a worktree without notes, not pushed" || fail "status: beta worktree line"
echo "$out" | grep -qE '^orchestrator: agent-started #11, [0-9]+s ago$' && pass "status: shows the orchestrator's last event" ||
  fail "status: orchestrator line"
echo "$out" | grep -q '^worktrees: 2' && pass "status: the main checkout and the gate worktree are not loop worktrees" ||
  fail "status: worktree count"
expect "status: agents at work is a working verdict" "verdict: working" "$(echo "$out" | tail -n 1)"
expect "status: --json worktrees" "feat/11-alpha:11:true:true fix/12-beta:12:false:false" \
  "$(sjson '.worktrees[] | [.branch, .ticket, .pushed, (.notes_age_seconds != null)] | map(tostring) | join(":")' | paste -sd' ' -)"
senv "$plugin/scripts/event.sh" waiting detail="agents for #11 #12"
sstatus | tail -n 1 | grep -qE '^verdict: waiting on agents for #11 #12 \(output [0-9]+s ago\)$' &&
  pass "status: a waiting event of the orchestrator is a waiting verdict" || fail "status: orchestrator waiting verdict"
senv "$plugin/scripts/event.sh" waiting-review
sstatus | tail -n 1 | grep -qE '^verdict: waiting on review \(output [0-9]+s ago\)$' &&
  pass "status: waiting-<what> names what it waits on" || fail "status: waiting-<what> verdict"

# Open tickets through gh (optional): --no-gh skips it.
mkdir -p "$swork/gh"
printf '11\tOPEN\t\n12\tOPEN\t\n13\tOPEN\t\n' >"$swork/gh/issues.tsv"
expect "status: counts open tickets with gh" "open tickets: 3" \
  "$(senv "$plugin/scripts/status.sh" 2>&1 | grep '^open tickets')"
expect "status: --no-gh does not ask gh" "open tickets: not checked (--no-gh)" "$(sstatus | grep '^open tickets')"

# A stalled gate (hand-made state): the train's pid lives, but neither its log nor its events moved.
st_home="$swork/stalled"
st_state="$st_home/project"
mkdir -p "$st_state/logs"
sleep 60 &
stuck=$!
printf '%s feat/8-stuck\n' "$stuck" >"$st_state/train-running.txt"
printf 'e2e output\n' >"$st_state/logs/train-e2e.log"
printf '{"t":"2020-01-01T00:00:00Z","who":"gate","event":"train-started","pid":"%s","branches":"feat/8-stuck"}\n{"t":"2020-01-01T00:00:01Z","who":"gate","event":"stage-started","stage":"e2e","log":"%s"}\n' \
  "$stuck" "$st_state/logs/train-e2e.log" >"$st_state/events.jsonl"
touch -t 202001010000 "$st_state/logs/train-e2e.log" "$st_state/events.jsonl" "$st_state/train-running.txt"
git worktree remove --force "$swork/wt-alpha" && git worktree remove --force "$swork/wt-beta"
stat_st() { DEV_LOOP_HOME="$st_home" DEV_LOOP_LOCK_DIR="$swork/locks" "$plugin/scripts/status.sh" --no-gh "$@" 2>&1; }
out=$(stat_st)
echo "$out"
echo "$out" | grep -qE "^gate: running, pid $stuck, " && pass "status: a stalled gate still shows as running" ||
  fail "status: stalled gate line"
echo "$out" | tail -n 1 | grep -qE '^verdict: possibly stalled: no event or output for [0-9]+ min$' &&
  pass "status: a stage log that stopped growing is possibly stalled" || fail "status: stalled verdict"
expect "status: --json stalled" "stalled|e2e" "$(stat_st --json | jq -r '[.verdict.state, .gate.stages[0].name] | join("|")')"
# While the gate runs, an implementer's fresh commit and notes do not hide the frozen stage.
git worktree add -q -b feat/13-busy "$swork/wt-busy" origin/main
(cd "$swork/wt-busy" && echo c >c.txt && git add c.txt && git commit -q -m "feat: c (Refs #13)")
DEV_LOOP_HOME="$st_home" "$plugin/scripts/paths.sh" notes feat/13-busy >/dev/null
printf 'feat: c (#13)\n\nCloses #13\n' >"$(DEV_LOOP_HOME="$st_home" "$plugin/scripts/paths.sh" notes feat/13-busy)"
stat_st | tail -n 1 | grep -qE '^verdict: possibly stalled: no event or output for [0-9]+ min$' &&
  pass "status: a frozen stage with a fresh worktree commit is still possibly stalled" || fail "status: worktree activity hid a frozen stage"
# A fresh heavy event of this repository (an implementer's heavy job) does not hide the frozen stage either.
cp "$st_state/events.jsonl" "$swork/stalled-events.keep"
printf '{"t":"%s","who":"heavy","event":"queued","pid":"999999","detail":"implementer tests"}\n' \
  "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >>"$st_state/events.jsonl"
stat_st | tail -n 1 | grep -qE '^verdict: possibly stalled: no event or output for [0-9]+ min$' &&
  pass "status: a frozen stage with a fresh heavy event of this repository is still possibly stalled" ||
  fail "status: a heavy event hid a frozen stage"
cp -p "$swork/stalled-events.keep" "$st_state/events.jsonl"
touch -t 202001010000 "$st_state/events.jsonl"
# The gate's own job queued in heavy.sh (gate_pid is the running gate's pid) is waiting, never stalled; an
# implementer's queued job (no gate_pid, or another gate's) leaves the frozen stage possibly stalled.
# qbg COMMAND... &: run COMMAND in the background with one heavy slot (exec, so $! is the command's pid).
qbg() { DEV_LOOP_HOME="$st_home" DEV_LOOP_LOCK_DIR="$swork/locks-q" DEV_LOOP_HEAVY_SLOTS=1 exec "$@"; }
qbg "$plugin/scripts/heavy.sh" sleep 60 >/dev/null 2>&1 &
q_holder=$!
wait_event slot-acquired "$st_state/events.jsonl" || fail "status: the slot holder wrote no slot-acquired event"
DL_GATE_PID=$stuck qbg "$plugin/scripts/heavy.sh" true >/dev/null 2>&1 &
q_gate=$!
wait_event queued "$st_state/events.jsonl" || fail "status: the gate's queued job wrote no queued event"
expect "status: heavy.sh records the gate's pid in its queued event" "$stuck" \
  "$(jq -r 'select(.event == "queued") | .gate_pid' "$st_state/events.jsonl" | tail -n 1)"
out=$(stat_st)
echo "$out"
expect "status: the gate's own job queued for a heavy slot is waiting, not stalled" \
  "verdict: waiting on heavy slot (queued)" "$(echo "$out" | tail -n 1)"
expect "status: --json names the gate's queued job" "waiting|$q_gate|$stuck" \
  "$(stat_st --json | jq -r '[.verdict.state, .heavy.waiting[0].pid, .heavy.waiting[0].gate_pid] | map(tostring) | join("|")')"
kill "$q_gate" 2>/dev/null
wait "$q_gate" 2>/dev/null
qbg "$plugin/scripts/heavy.sh" true >/dev/null 2>&1 &
q_impl=$!
for _i in $(seq 1 75); do [ "$(grep -c '"event":"queued"' "$st_state/events.jsonl")" -ge 2 ] && break; sleep 0.2; done
stat_st | tail -n 1 | grep -qE '^verdict: possibly stalled: no event or output for [0-9]+ min$' &&
  pass "status: an implementer's queued heavy job plus a frozen stage stays possibly stalled" ||
  fail "status: an implementer's queued job hid a frozen stage"
sleep 60 &
q_other_gate=$!
printf '{"t":"%s","who":"heavy","event":"queued","pid":"%s","gate_pid":"%s","detail":"another gate"}\n' \
  "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$q_other_gate" "$q_other_gate" >>"$st_state/events.jsonl"
stat_st | tail -n 1 | grep -qE '^verdict: possibly stalled: no event or output for [0-9]+ min$' &&
  pass "status: a queued job of another gate pid does not hide a frozen stage" ||
  fail "status: another gate's queued job hid a frozen stage"
mkdir -p "$st_home/other"
printf '{"t":"%s","who":"heavy","event":"queued","pid":"%s","gate_pid":"%s","detail":"same pid, other repo"}\n' \
  "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$q_other_gate" "$stuck" >"$st_home/other/events.jsonl"
stat_st | tail -n 1 | grep -qE '^verdict: possibly stalled: no event or output for [0-9]+ min$' &&
  pass "status: another repository's queued job naming this gate's pid does not hide a frozen stage" ||
  fail "status: another repository's queued job with this gate's pid hid a frozen stage"
rm -rf "$st_home/other"
kill "$q_impl" "$q_other_gate" 2>/dev/null
wait "$q_impl" "$q_other_gate" 2>/dev/null
pkill -P "$q_holder" 2>/dev/null
wait "$q_holder" 2>/dev/null
cp -p "$swork/stalled-events.keep" "$st_state/events.jsonl"
touch -t 202001010000 "$st_state/events.jsonl"
# Another repository sharing the heavy queue: its live slot and fresh event show, but never count here.
sleep 60 &
other=$!
mkdir -p "$st_home/other"
printf '{"t":"%s","who":"heavy","event":"slot-acquired","slot":"2","pid":"%s","detail":"other e2e"}\n' \
  "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$other" >"$st_home/other/events.jsonl"
out=$(stat_st)
echo "$out" | grep -qE "^  slot 2: pid $other, other, [0-9]+s: other e2e$" && pass "status: lists another repository's slot holder" ||
  fail "status: no slot line for the other repository"
echo "$out" | tail -n 1 | grep -qE '^verdict: possibly stalled: no event or output for [0-9]+ min$' &&
  pass "status: another repository's fresh heavy event does not mask a stall" || fail "status: other repository masked the stall"
git worktree remove --force "$swork/wt-busy"
mv "$st_state/train-running.txt" "$swork/train-running.keep"
expect "status: another repository's live slot is not this repository's activity" idle \
  "$(stat_st --json | jq -r .verdict.state)"
mv "$swork/train-running.keep" "$st_state/train-running.txt"
kill "$other" 2>/dev/null
wait "$other" 2>/dev/null
rm -rf "$st_home/other"
printf '{"watchdog": {"stall_minutes": 99999999}, "checks": ["true"]}\n' >"$swork/patient.json"
DEV_LOOP_CONFIG="$swork/patient.json" stat_st | tail -n 1 | grep -qE '^verdict: waiting on gate stage e2e' &&
  pass "status: watchdog.stall_minutes sets the threshold" || fail "status: stall_minutes ignored"
printf 'more\n' >>"$st_state/logs/train-e2e.log"
stat_st | tail -n 1 | grep -qE '^verdict: waiting on gate stage e2e \(output [0-9]+s ago\)$' &&
  pass "status: a growing stage log is waiting again" || fail "status: growing log verdict"
kill "$stuck" 2>/dev/null
wait "$stuck" 2>/dev/null
stat_st | grep -qE "^gate: not running \(train-running.txt names pid $stuck, which has ended\)" &&
  pass "status: a dead gate pid is not running" || fail "status: dead gate pid"
expect "status: a dead gate is said in the idle verdict" "verdict: idle (the last gate died: train-running.txt is stale)" \
  "$(stat_st | tail -n 1)"
expect "status: --json flags the dead gate" "idle|true|true" \
  "$(stat_st --json | jq -r '[.verdict.state, .verdict.gate_died, .gate.stale] | map(tostring) | join("|")')"
expect "status: --json without a dead gate has the flags false" "false|false" \
  "$(sjson '[.verdict.gate_died, .gate.stale] | map(tostring) | join("|")')"

# The verdict follows what is moving (#67): a wait ended by later evidence is over, a fresh event alone is
# not work, and the orchestrator's idle event is honoured (hand-made event logs, times relative to now).
vhome="$swork/verdict"
vstate="$vhome/project"
mkdir -p "$vstate"
vstat() { DEV_LOOP_HOME="$vhome" DEV_LOOP_LOCK_DIR="$swork/locks" "$plugin/scripts/status.sh" --no-gh "$@" 2>&1; }
vverdict() { vstat | tail -n 1; }
vevent() { DEV_LOOP_HOME="$vhome" "$plugin/scripts/event.sh" "$@"; }
# ago SECONDS: the UTC time that many seconds ago.
ago() { jq -n -r --argjson s "$1" 'now - $s | floor | todate'; }
# vlog WHO EVENT SECONDS_AGO [KEY VALUE]...: append one hand-made event to the verdict section's log.
vlog() {
  local who=$1 event=$2 t
  t=$(ago "$3")
  shift 3
  jq -n -c --arg t "$t" --arg who "$who" --arg event "$event" --args \
    '$ARGS.positional as $p | {t: $t, who: $who, event: $event} + ([range(0; $p | length; 2) as $i | {($p[$i]): $p[$i + 1]}] | add // {})' "$@" \
    >>"$vstate/events.jsonl"
}
# vreset: an empty event log, ledger and gate file.
vreset() { rm -f "$vstate/events.jsonl" "$vstate/merged.jsonl" "$vstate/train-running.txt"; }

#   1. A stale gate wait: the gate ran green and merge-train.sh merged that branch after the wait.
vreset
vlog orchestrator waiting 960 detail "gate chore/release-0.8.1"
vlog gate train-started 950 pid 999999 branches chore/release-0.8.1
vlog gate train-ended 760 rc 0 result green
vlog merge merge-started 730 branches chore/release-0.8.1
vlog merge merged 720 branch chore/release-0.8.1 ticket 66
vlog merge merge-ended 719 rc 0
printf '{"branch":"chore/release-0.8.1","ticket":"66","merged_at":"%s"}\n' "$(ago 720)" >"$vstate/merged.jsonl"
out=$(vstat)
echo "$out"
expect "status: a gate wait followed by the merge of its branch is over: idle" "verdict: idle" "$(echo "$out" | tail -n 1)"
expect "status: --json says the wait ended" "idle|true" \
  "$(vstat --json | jq -r '[.verdict.state, .verdict.wait_ended] | map(tostring) | join("|")')"
expect "status: the python3 fallback ends the stale wait too" idle "$(DEV_LOOP_NO_JQ=1 vstat --json | jq -r .verdict.state)"
# The ledger alone (a merge without events) ends the wait.
vreset
vlog orchestrator waiting 960 detail "gate feat/31-x"
printf '{"branch":"feat/31-x","ticket":"31","merged_at":"%s"}\n' "$(ago 720)" >"$vstate/merged.jsonl"
expect "status: a ledger merge of the waited-on branch ends the wait" "verdict: idle" "$(vverdict)"
# A gate result alone (the gate went red, nothing merged) ends the wait for that gate.
vreset
vlog orchestrator waiting 600 detail "gate feat/31-x feat/32-y"
vlog gate train-started 590 pid 999999 branches "feat/31-x feat/32-y"
vlog gate train-ended 300 rc 1 result red
expect "status: a gate result of the waited-on train ends the wait" "verdict: idle" "$(vverdict)"
# A merge or gate result of other branches, or one from before the wait, does not end it.
vreset
vlog gate train-started 900 pid 999999 branches feat/31-x
vlog gate train-ended 800 rc 0 result green
vlog orchestrator waiting 600 detail "gate feat/31-x"
vlog gate train-started 500 pid 999999 branches feat/33-z
vlog gate train-ended 400 rc 0 result green
printf '{"branch":"feat/33-z","ticket":"33","merged_at":"%s"}\n' "$(ago 300)" >"$vstate/merged.jsonl"
vverdict | grep -qE '^verdict: waiting on gate feat/31-x \(output [0-9]+s ago\)$' &&
  pass "status: only evidence of the waited-on branches, after the wait, ends it" || fail "status: unrelated evidence ended a wait"
expect "status: --json says the wait has not ended" "waiting|false" \
  "$(vstat --json | jq -r '[.verdict.state, .verdict.wait_ended] | map(tostring) | join("|")')"
# A real gate wait: the gate runs the waited-on branch, so it is waiting even after an older result.
sleep 60 &
v_gate=$!
printf '%s feat/31-x\n' "$v_gate" >"$vstate/train-running.txt"
vlog gate train-started 5 pid "$v_gate" branches feat/31-x
vverdict | grep -qE '^verdict: waiting on gate \(output [0-9]+s ago\)$' &&
  pass "status: a real gate wait (the gate runs) is still waiting" || fail "status: a running gate is not waiting"
kill "$v_gate" 2>/dev/null
wait "$v_gate" 2>/dev/null
# A wait on agents: a later orchestrator event ends the wait; the agent not yet reported is still working.
vreset
vlog orchestrator agent-started 700 ticket 41
vlog orchestrator agent-started 700 ticket 42
vlog orchestrator waiting 600 detail "agents for #41 #42"
vverdict | grep -qE '^verdict: waiting on agents for #41 #42 \(output [0-9]+s ago\)$' &&
  pass "status: a wait on agents is waiting" || fail "status: agent wait"
vlog orchestrator agent-reported 300 ticket 41
expect "status: after one report the other agent in flight is working" "verdict: working" "$(vverdict)"
vlog orchestrator agent-reported 200 ticket 42
expect "status: when every agent reported it is idle" "verdict: idle" "$(vverdict)"
# Only branch names count: punctuation around a branch is stripped; a file path or a URL never ends a wait.
vreset
vlog orchestrator waiting 600 detail "gate (feat/31-x), see docs/DECISIONS.md and https://example.invalid/a/b"
printf '{"branch":"docs/DECISIONS.md","merged_at":"%s"}\n{"branch":"https://example.invalid/a/b","merged_at":"%s"}\n' \
  "$(ago 300)" "$(ago 300)" >"$vstate/merged.jsonl"
vverdict | grep -qE '^verdict: waiting on gate \(feat/31-x\), see' &&
  pass "status: a file path or a URL in a wait's detail is not a branch" || fail "status: a path ended a wait"
printf '{"branch":"feat/31-x","merged_at":"%s"}\n' "$(ago 200)" >>"$vstate/merged.jsonl"
expect "status: a branch in parentheses in a wait's detail is matched" "verdict: idle" "$(vverdict)"

#   2. A fresh orchestrator event with nothing running and nothing in flight is idle, not working.
vreset
vevent merged detail="chore/release-0.8.1, nothing in flight"
out=$(vstat)
echo "$out"
expect "status: a fresh event with nothing running is idle" "verdict: idle" "$(echo "$out" | tail -n 1)"
# An agent recorded as started and not reported is work in flight; its report, or its merge, ends it.
vevent agent-started ticket=51
expect "status: an agent started and not reported is working" "verdict: working" "$(vverdict)"
expect "status: --json lists the agents in flight" "working|51" \
  "$(vstat --json | jq -r '[.verdict.state, (.verdict.agents | join(" "))] | join("|")')"
vstat | grep -qF 'agents in flight: #51' && pass "status: names the agents in flight" || fail "status: no agents line"
vevent agent-reported ticket=51
expect "status: a reported agent is no longer in flight" "verdict: idle" "$(vverdict)"
vevent agent-started ticket=52 branch=feat/52-m
vlog merge merged 0 branch feat/52-m ticket 52
expect "status: a merged ticket's agent is no longer in flight" "verdict: idle" "$(vverdict)"
# The ledger ends an agent too (an agent-reported never recorded): only a merge after its agent-started.
vreset
printf '{"branch":"feat/61-n","ticket":"61","merged_at":"%s"}\n' "$(ago 900)" >"$vstate/merged.jsonl"
vlog orchestrator agent-started 600 ticket 61
expect "status: a ledger merge before the agent started does not end it" "verdict: working" "$(vverdict)"
printf '{"branch":"feat/61-n","ticket":"61","merged_at":"%s"}\n' "$(ago 300)" >>"$vstate/merged.jsonl"
expect "status: a ledger merge of the agent's ticket after it started ends it" "verdict: idle" "$(vverdict)"
vreset
vlog orchestrator agent-started 600 branch feat/62-o
printf '{"branch":"feat/62-o","merged_at":"%s"}\n' "$(ago 300)" >"$vstate/merged.jsonl"
expect "status: a ledger merge of the agent's branch ends it" "verdict: idle" "$(vverdict)"
# An agent in flight with nothing moving for longer than the threshold is still possibly stalled.
vreset
vlog orchestrator agent-started 7200 ticket 53
vverdict | grep -qE '^verdict: possibly stalled: no event or output for [0-9]+ min$' &&
  pass "status: an agent that never reports is possibly stalled" || fail "status: a silent agent is not stalled"

#   3. The orchestrator's idle event is honoured: agents in flight end, an older worktree does not count.
vevent idle detail="nothing in flight"
out=$(vstat)
echo "$out"
expect "status: an idle event ends the agents in flight" "verdict: idle" "$(echo "$out" | tail -n 1)"
echo "$out" | grep -qE '^orchestrator: idle \(nothing in flight\), [0-9]+s ago$' &&
  pass "status: shows the idle event" || fail "status: idle event line"
vreset
old=$(($(date +%s) - 600))
git worktree add -q -b feat/54-left "$swork/wt-left" origin/main
(cd "$swork/wt-left" && echo l >l.txt && git add l.txt &&
  GIT_COMMITTER_DATE="$old +0000" GIT_AUTHOR_DATE="$old +0000" git commit -q -m "feat: l (Refs #54)")
expect "status: an unmerged loop worktree without an idle event is working" "verdict: working" "$(vverdict)"
vlog orchestrator idle 300 detail "after the release"
expect "status: a worktree unchanged since the idle event does not count" "verdict: idle" "$(vverdict)"
(cd "$swork/wt-left" && echo m >>l.txt && git commit -q -am "feat: m (Refs #54)")
expect "status: a worktree commit after the idle event is working" "verdict: working" "$(vverdict)"
git worktree remove --force "$swork/wt-left"
vreset

# Read-only: no file in the state directories or the lock directory changes while status runs.
snapshot() { find "$shome" "$st_home" "$swork/locks" -exec ls -ld {} + 2>/dev/null | LC_ALL=C sort | cksum; }
before=$(snapshot)
touch "$swork/marker"
sleep 1
sstatus >/dev/null
sstatus --json >/dev/null
senv "$plugin/scripts/status.sh" >/dev/null 2>&1
stat_st >/dev/null
DEV_LOOP_NO_JQ=1 sstatus --json >/dev/null
expect "status: status.sh changes no file in the state or lock directories" "$before|" \
  "$(snapshot)|$(find "$shome" "$st_home" "$swork/locks" -newer "$swork/marker" 2>/dev/null)"

# 23. Merge without a force push (#57): on an origin that refuses non-fast-forward pushes, a branch behind
# the base merges through a merge commit with the gated tree, pushed as a fast-forward of the branch; a
# re-run after a stop merges the pushed head as it is, without a second push.
mwork="$work/noforce"
git init -q --bare "$mwork/origin.git"
git -C "$mwork/origin.git" config receive.denyNonFastForwards true
git clone -q "$mwork/origin.git" "$mwork/project" 2>/dev/null
cd "$mwork/project" || exit 1
printf '{"base_branch": "main", "checks": [{"name": "unit", "command": "true", "heavy": false}]}\n' >.dev-loop.json
echo one >src.txt
git add . && git commit -q -m "chore: start" && git push -q -u origin main
export FAKE_GH_DIR="$mwork/gh"
mbranch() { # mbranch NAME TICKET: a branch from origin/main with one file of its own and its notes, pushed; back on main
  git checkout -q -B "$1" origin/main && echo "$1" >"f-${1//\//_}.txt" && git add . &&
    git commit -q -m "feat: $1" && git push -q -u origin "$1" && git checkout -q main &&
    mkdir -p "$("$plugin/scripts/paths.sh" notes-dir)" &&
    printf 'feat: %s (#%s)\n\nCloses #%s\n' "$1" "$2" "$2" >"$("$plugin/scripts/paths.sh" notes "$1")"
}
mmove() { echo "$1" >>src.txt && git commit -q -am "chore: the base moves ($1)" && git push -q origin main; }
mmove probe-base
git push -q origin "main~1:main" 2>/dev/null && fail "noforce: the origin accepted a non-fast-forward push" ||
  pass "noforce: the test origin refuses non-fast-forward pushes"

mbranch feat/801-a 801
mbranch feat/802-b 802
mmove two
a_src=$(git rev-parse origin/feat/801-a) b_src=$(git rev-parse origin/feat/802-b)
"$plugin/scripts/gate-train.sh" feat/801-a feat/802-b >/dev/null 2>&1
expect "noforce: the train behind the base gates green" 0 "$?"
gated_tree=$(git rev-parse "train-feat/802-b^{tree}")
out=$("$plugin/scripts/merge-train.sh" feat/801-a feat/802-b 2>&1)
expect "noforce: merge-train merges green on an origin that refuses non-fast-forward pushes" 0 "$?"
git fetch -q --prune origin
expect "noforce: the base's tree is the gated tree" "$gated_tree" "$(git rev-parse 'origin/main^{tree}')"
expect "noforce: both squash commits are on the base" "feat: feat/802-b (#802)|feat: feat/801-a (#801)" \
  "$(git log --format=%s -2 origin/main | paste -sd'|')"
a_head=$(cat "$FAKE_GH_DIR/feat_801-a.head") b_head=$(cat "$FAKE_GH_DIR/feat_802-b.head")
expect "noforce: the merged head of a branch behind the base is a merge commit on the gated head" \
  "$a_src $(git rev-parse origin/main~2)" "$(git log -1 --format=%P "$a_head")"
expect "noforce: the second branch's merged head builds on its gated head and the first squash" \
  "$b_src $(git rev-parse origin/main~1)" "$(git log -1 --format=%P "$b_head")"
expect "noforce: no -vN branch or PR is created" "" \
  "$(git ls-remote origin 'refs/heads/*-v*'; find "$FAKE_GH_DIR" -name '*-v[0-9]*')"
expect "noforce: the ledger keeps the gated source head" "$a_src $a_head" \
  "$(jq -r 'select(.branch == "feat/801-a") | "\(.source_head) \(.head)"' "$DEV_LOOP_HOME/project/merged.jsonl")"
expect "noforce: the merged branches are deleted locally and on the origin" "|" \
  "$(git branch --list feat/801-a feat/802-b)|$(git ls-remote origin 'refs/heads/feat/*')"

# A stop after the push (the merge refused): the re-run merges the pushed head, no second push.
mbranch feat/803-c 803
mmove three
c_src=$(git rev-parse origin/feat/803-c)
"$plugin/scripts/gate-train.sh" feat/803-c >/dev/null 2>&1
FAKE_GH_REQUIRE_APPROVAL=1 "$plugin/scripts/merge-train.sh" feat/803-c >/dev/null 2>&1
expect "noforce: a refused merge stops with exit 7" 7 "$?"
git fetch -q origin
c_pushed=$(git rev-parse origin/feat/803-c)
expect "noforce: the stopped merge pushed a fast-forward of the gated head" "$c_src" \
  "$(git log -1 --format=%P "$c_pushed" | cut -d' ' -f1)"
GH_TOKEN=reviewer gh pr review feat/803-c --approve
FAKE_GH_REQUIRE_APPROVAL=1 "$plugin/scripts/merge-train.sh" feat/803-c >/dev/null 2>&1
expect "noforce: the re-run merges" 0 "$?"
expect "noforce: the re-run merges the head pushed before, without a second push" "$c_pushed" \
  "$(cat "$FAKE_GH_DIR/feat_803-c.head")"
expect "noforce: after the re-run the ledger keeps the gated source head" "$c_src" \
  "$(jq -r 'select(.branch == "feat/803-c") | .source_head' "$DEV_LOOP_HOME/project/merged.jsonl")"
expect "noforce: after the re-run the local branch at the gated head is deleted" "" "$(git branch --list feat/803-c)"

# A run that stopped right after its push, before recording it: the re-run finds the pushed merge commit.
mbranch feat/804-d 804
mmove four
d_src=$(git rev-parse origin/feat/804-d)
"$plugin/scripts/gate-train.sh" feat/804-d >/dev/null 2>&1
FAKE_GH_REQUIRE_APPROVAL=1 "$plugin/scripts/merge-train.sh" feat/804-d >/dev/null 2>&1
git fetch -q origin
d_pushed=$(git rev-parse origin/feat/804-d)
mtrain=$(bash -c '. "$1/scripts/lib/common.sh"; dl_load_config; dl_train_file' _ "$plugin")
awk -v s="$d_src" '{$2 = s; print}' "$mtrain" >"$mtrain.tmp" && mv "$mtrain.tmp" "$mtrain"   # field 2 not recorded yet
GH_TOKEN=reviewer gh pr review feat/804-d --approve
FAKE_GH_REQUIRE_APPROVAL=1 "$plugin/scripts/merge-train.sh" feat/804-d >/dev/null 2>&1
expect "noforce: a re-run after a stop between push and record merges, not exit 6" 0 "$?"
expect "noforce: it merges the merge commit pushed before" "$d_pushed" "$(cat "$FAKE_GH_DIR/feat_804-d.head")"

export FAKE_GH_DIR="$work/gh"

cd "$work/project" || exit 1

# 24. Stall watchdog (#56): the gate's per-stage stall_minutes (off by default; a stage whose log has not
# grown for that long is stopped and red, one whose log grows is not, one queued in heavy.sh for a slot is
# not stalled) and the orchestrator heartbeat in the dev-loop skill. DEV_LOOP_STALL_UNIT_SECONDS=1 makes a
# stall "minute" one second.
wwork="$work/watchdog"
git init -q --bare "$wwork/origin.git"
git clone -q "$wwork/origin.git" "$wwork/project" 2>/dev/null
cd "$wwork/project" || exit 1
printf '{"base_branch": "main", "checks": ["true"]}\n' >.dev-loop.json
echo one >src.txt
git add . && git commit -q -m "chore: start" && git push -q -u origin main
git checkout -q -b feat/9-stall
echo two >>src.txt && git commit -q -am "feat: stall (Refs #9)" && git push -q -u origin feat/9-stall
# wgate JSON_MEMBERS: gate feat/9-stall with these config members and a 1-second stall unit; sets out, rc,
# elapsed.
wgate() {
  printf '{"base_branch": "main", %s, "heavy": {"slots": 1, "poll_seconds": 1}}\n' "$1" >"$wwork/gate.json"
  rm -f "$wwork"/stall.pids "$wwork"/marker
  local start
  start=$(date +%s)
  out=$(DEV_LOOP_HOME="$wwork/home" DEV_LOOP_LOCK_DIR="$wwork/locks" DEV_LOOP_CONFIG="$wwork/gate.json" \
    DEV_LOOP_STALL_UNIT_SECONDS=1 SMOKE_WORK="$wwork" "$plugin/scripts/gate-train.sh" feat/9-stall 2>&1)
  rc=$?
  elapsed=$(($(date +%s) - start))
  echo "$out"
  echo "(gate took $elapsed s)"
}
wlines() { echo "$out" | grep -E '^[A-Za-z0-9_.-]+ (rc=[0-9]+|stopped|skipped|stalled:)' | cut -d' ' -f1-2 | paste -sd'|'; }
wevents="$wwork/home/project/events.jsonl"

# A check that prints, then sleeps beyond stall_minutes: stopped, red, with the reason; its processes gone.
wgate '"checks": [{"name": "hang", "heavy": false, "stall_minutes": 2,
  "command": "echo $$ >\"$SMOKE_WORK/stall.pids\"; echo started; sleep 60 & echo $! >>\"$SMOKE_WORK/stall.pids\"; wait"}]'
expect "stall: a silent check is red with exit 1" "1 TRAIN RED" "$rc $(echo "$out" | tail -1)"
echo "$out" | grep -q '^hang stalled: no output for 2 min (log: ' && pass "stall: the stalled check says why" ||
  fail "stall: no 'hang stalled: no output for 2 min' line"
[ "$elapsed" -lt 15 ] && pass "stall: the silent check is stopped promptly ($elapsed s)" || fail "stall: took $elapsed s"
# shellcheck disable=SC2046  # the pid list splits on purpose
expect "stall: no process of the stalled check is left" "" "$(alive $(cat "$wwork/stall.pids" 2>/dev/null))"
grep -q '"event":"stage-ended".*"stage":"hang".*"result":"stalled"' "$wevents" 2>/dev/null &&
  pass "stall: the event log records the stalled stage" || fail "stall: no stage-ended result=stalled event"

# A check whose log keeps growing for longer than stall_minutes is never stopped.
wgate '"checks": [{"name": "busy", "heavy": false, "stall_minutes": 2,
  "command": "for i in 1 2 3 4 5 6 7 8 9 10; do echo tick $i; sleep 0.5; done"}]'
expect "stall: a check whose log grows is not stopped" "0 busy rc=0 TRAIN GREEN" "$rc $(wlines) $(echo "$out" | tail -1)"

# Without stall_minutes nothing changes: a silent check runs to its end.
wgate '"checks": [{"name": "quiet", "heavy": false, "command": "echo started; sleep 4; echo done"}]'
expect "stall: without stall_minutes a silent check runs to its end" "0 quiet rc=0" "$rc $(wlines)"

# A heavy check queued in heavy.sh behind a held slot is not stalled while it waits; its clock starts with
# the slot.
DEV_LOOP_LOCK_DIR="$wwork/locks" DEV_LOOP_CONFIG="$wwork/gate.json" "$plugin/scripts/heavy.sh" sleep 6 \
  >/dev/null 2>&1 &
holder=$!
sleep 1
wgate '"checks": [{"name": "queued", "stall_minutes": 2, "command": "echo got the slot; sleep 1; echo done"}]'
wait "$holder" 2>/dev/null
expect "stall: a check queued for a slot longer than stall_minutes is not stalled" "0 queued rc=0" "$rc $(wlines)"
[ "$elapsed" -ge 4 ] && pass "stall: the queued check did wait for the slot ($elapsed s)" ||
  fail "stall: the queued check did not wait ($elapsed s)"

# A default (heavy) check that prints, then hangs: stalled once it holds its slot; nothing is left, the
# slot is free again.
wgate '"checks": [{"name": "hheavy", "stall_minutes": 2,
  "command": "echo $$ >\"$SMOKE_WORK/stall.pids\"; echo started; sleep 60 & echo $! >>\"$SMOKE_WORK/stall.pids\"; wait"}]'
expect "stall: a silent heavy check is stalled and red" "1 hheavy stalled: TRAIN RED" "$rc $(wlines) $(echo "$out" | tail -1)"
[ "$elapsed" -lt 15 ] && pass "stall: the silent heavy check is stopped promptly ($elapsed s)" ||
  fail "stall: the heavy check took $elapsed s"
# shellcheck disable=SC2046  # the pid list splits on purpose
expect "stall: no process of the stalled heavy check is left" "" "$(alive $(cat "$wwork/stall.pids" 2>/dev/null))"
DEV_LOOP_LOCK_DIR="$wwork/locks" DEV_LOOP_CONFIG="$wwork/gate.json" "$plugin/scripts/heavy.sh" \
  bash -c 'echo "slot $DEV_LOOP_SLOT"' >"$wwork/slot.out" 2>/dev/null &
slot_job=$!
for _ in $(seq 25); do kill -0 "$slot_job" 2>/dev/null || break; sleep 0.2; done
kill "$slot_job" 2>/dev/null
wait "$slot_job" 2>/dev/null
expect "stall: the stalled heavy check's slot is free again" "slot 1" "$(cat "$wwork/slot.out" 2>/dev/null)"
# heavy.sh's "acquired" line is the one the gate waits for (both use common.sh's definitions).
acquired_re=$(bash -c '. "$1/scripts/lib/common.sh"; printf "%s" "$DL_HEAVY_ACQUIRED_RE"' _ "$plugin")
DEV_LOOP_LOCK_DIR="$wwork/locks" DEV_LOOP_CONFIG="$wwork/gate.json" "$plugin/scripts/heavy.sh" true 2>&1 |
  grep -qE "$acquired_re" && [ -n "$acquired_re" ] && pass "stall: heavy.sh prints the line the gate's stall clock waits for" ||
  fail "stall: heavy.sh's acquired line does not match DL_HEAVY_ACQUIRED_RE ('$acquired_re')"

# An invalid DEV_LOOP_STALL_UNIT_SECONDS falls back to 60 with a warning; the gate still runs to its end.
for unit in abc 0; do
  printf '{"base_branch": "main", "checks": [{"name": "unit", "heavy": false, "stall_minutes": 1, "command": "echo started; sleep 3"}]}\n' \
    >"$wwork/gate.json"
  out=$(DEV_LOOP_HOME="$wwork/home" DEV_LOOP_LOCK_DIR="$wwork/locks" DEV_LOOP_CONFIG="$wwork/gate.json" \
    DEV_LOOP_STALL_UNIT_SECONDS=$unit "$plugin/scripts/gate-train.sh" feat/9-stall 2>&1)
  rc=$?
  expect "stall: DEV_LOOP_STALL_UNIT_SECONDS=$unit falls back to 60" "0 unit rc=0" "$rc $(wlines)"
  echo "$out" | grep -q "DEV_LOOP_STALL_UNIT_SECONDS \"$unit\" is not a positive whole number; using 60" &&
    pass "stall: DEV_LOOP_STALL_UNIT_SECONDS=$unit is named" || fail "stall: no warning for DEV_LOOP_STALL_UNIT_SECONDS=$unit"
done

# Sequential with fail_fast: a stalled check fails the train like a failure, the next is skipped.
wgate '"fail_fast": true, "checks": [
  {"name": "hang", "heavy": false, "stall_minutes": 1, "command": "echo started; sleep 60"},
  {"name": "next", "heavy": false, "command": "touch \"$SMOKE_WORK/marker\""}]'
expect "stall: with fail_fast the checks after a stalled one are skipped" "1 hang stalled:|next skipped no" \
  "$rc $(wlines) $([ -e "$wwork/marker" ] && echo yes || echo no)"

# Parallel: only the silent stage stalls; a growing sibling ends green; the train is red.
wgate '"parallel": true, "checks": [
  {"name": "hang", "heavy": false, "stall_minutes": 2, "command": "echo started; sleep 60"},
  {"name": "busy", "heavy": false, "stall_minutes": 2, "command": "for i in 1 2 3 4 5 6 7 8; do echo tick $i; sleep 0.5; done"}]'
expect "stall: in parallel only the silent check is stalled" "1 hang stalled:|busy rc=0" "$rc $(wlines)"
[ "$elapsed" -lt 15 ] && pass "stall: the parallel gate ends promptly ($elapsed s)" || fail "stall: parallel took $elapsed s"

# The affected stage takes stall_minutes too.
wgate '"affected": {"command": "echo started; sleep 60", "heavy": false, "stall_minutes": 1},
  "checks": [{"name": "unit", "heavy": false, "command": "true"}]'
expect "stall: a silent affected stage is stalled" "1 affected stalled:|unit rc=0" "$rc $(wlines)"

# A stall_minutes that is not a positive whole number is off, with a warning.
wgate '"checks": [{"name": "odd", "heavy": false, "stall_minutes": "soon", "command": "echo started; sleep 3"}]'
expect "stall: an invalid stall_minutes is off" "0 odd rc=0" "$rc $(wlines)"
echo "$out" | grep -q 'stall_minutes' && pass "stall: an invalid stall_minutes is named" ||
  fail "stall: no warning for an invalid stall_minutes"

# 25. Marketplace pin (#64): doctor reports the marketplace source and pin in user, managed and project
# settings (fake files under $work), notes a pin older than the installed plugin, and reports MISSING with
# the exact add command when a settings entry does not match the configured marketplace. Nothing without entries.
cd "$work/project" || exit 1
mroot=$(git rev-parse --show-toplevel)
mkdir -p .claude
mdir="$DEV_LOOP_CLAUDE_DIR"
mpin() { # mpin REF: an extraKnownMarketplaces entry for the plugin, pinned to REF (none: no ref)
  if [ "$1" = none ]; then
    printf '{"extraKnownMarketplaces": {"claude-dev-loop": {"source": {"source": "github", "repo": "wentbackward/claude-dev-loop"}}}, "env": {"SECRET_LIKE": "do-not-print-me"}}\n'
  else
    printf '{"extraKnownMarketplaces": {"claude-dev-loop": {"source": {"source": "github", "repo": "wentbackward/claude-dev-loop", "ref": "%s"}}}, "env": {"SECRET_LIKE": "do-not-print-me"}}\n' "$1"
  fi
}
mknown() { # mknown REF: the marketplace as Claude Code configured it (none: no ref)
  mkdir -p "$mdir/plugins"
  if [ "$1" = none ]; then
    printf '{"claude-dev-loop": {"source": {"source": "github", "repo": "wentbackward/claude-dev-loop"}, "installLocation": "/x"}}\n'
  else
    printf '{"claude-dev-loop": {"source": {"source": "github", "repo": "wentbackward/claude-dev-loop", "ref": "%s"}, "installLocation": "/x"}}\n' "$1"
  fi >"$mdir/plugins/known_marketplaces.json"
}
minstalled() { # minstalled VERSION PROJECT: the plugin installed at project scope for PROJECT
  mkdir -p "$mdir/plugins"
  printf '{"version": 2, "plugins": {"dev-loop@claude-dev-loop": [{"scope": "project", "projectPath": "%s", "version": "%s"}]}}\n' \
    "$2" "$1" >"$mdir/plugins/installed_plugins.json"
}
mreset() { rm -rf "$mdir" "$DEV_LOOP_MANAGED_SETTINGS" .claude/settings.local.json; mkdir -p "$mdir"; }
mdoctor() { "$plugin/scripts/doctor.sh" 2>&1; }

mreset
out=$(mdoctor)
expect "marketplace: without any entries doctor prints no marketplace line" 0 "$(printf '%s\n' "$out" | grep -ci marketplace)"

mreset
mpin v0.8.0 >"$mdir/settings.json"
mknown v0.8.0
out=$(mdoctor)
printf '%s\n' "$out" | grep -qE '^ +marketplace +user settings: wentbackward/claude-dev-loop@v0.8.0 \(github\)$' &&
  pass "marketplace: doctor reports the user settings source and pin" || fail "marketplace: no user settings line in: $out"
printf '%s\n' "$out" | grep -qE '^ +marketplace +configured: wentbackward/claude-dev-loop@v0.8.0 \(github\)$' &&
  pass "marketplace: doctor reports the configured marketplace" || fail "marketplace: no configured line"
expect "marketplace: a matching pin is no problem" 0 "$(printf '%s\n' "$out" | grep -c '^MISSING marketplace')"
expect "marketplace: doctor prints no other settings content" 0 "$(printf '%s\n' "$out" | grep -c 'do-not-print-me\|SECRET_LIKE')"

mknown none
out=$(mdoctor)
expect "marketplace: a settings pin that does not match the configured marketplace is MISSING with the add command" \
  "MISSING marketplace claude-dev-loop: the user settings entry (wentbackward/claude-dev-loop@v0.8.0) does not match the configured marketplace (wentbackward/claude-dev-loop), so marketplace add fails: claude plugin marketplace add wentbackward/claude-dev-loop@v0.8.0" \
  "$(printf '%s\n' "$out" | grep '^MISSING marketplace')"
printf '%s\n' "$out" | tail -n 1 | grep -q 'problem' && pass "marketplace: a mismatch counts as a problem" ||
  fail "marketplace: a mismatch does not count"

mreset
mknown v0.8.0
mpin v0.7.0 >"$DEV_LOOP_MANAGED_SETTINGS"
out=$(mdoctor)
printf '%s\n' "$out" | grep -qE '^ +marketplace +managed settings: wentbackward/claude-dev-loop@v0.7.0 \(github\)$' &&
  pass "marketplace: doctor reports the managed settings pin" || fail "marketplace: no managed settings line"
printf '%s\n' "$out" | grep -qF 'MISSING marketplace claude-dev-loop: the managed settings entry (wentbackward/claude-dev-loop@v0.7.0)' &&
  pass "marketplace: a managed settings mismatch is MISSING" || fail "marketplace: no managed mismatch"

mreset
mknown v0.8.0
mpin v0.8.0 >.claude/settings.local.json
out=$(mdoctor)
printf '%s\n' "$out" | grep -qE '^ +marketplace +project settings \(\.claude/settings\.local\.json\): wentbackward/claude-dev-loop@v0\.8\.0 \(github\)$' &&
  pass "marketplace: doctor reports the project settings pin" || fail "marketplace: no project settings line in: $out"
rm -f .claude/settings.local.json

mreset
mpin v0.8.0 >"$mdir/settings.json"
out=$(mdoctor)
expect "marketplace: a settings entry not added yet is a note with the add command" \
  "note    marketplace claude-dev-loop is in the user settings but not added yet: claude plugin marketplace add wentbackward/claude-dev-loop@v0.8.0" \
  "$(printf '%s\n' "$out" | grep '^note    marketplace')"
expect "marketplace: not added yet is no problem" 0 "$(printf '%s\n' "$out" | grep -c '^MISSING marketplace')"

mreset
mpin v0.7.0 >"$mdir/settings.json"
mknown v0.7.0
minstalled 0.8.0 "$mroot"
out=$(mdoctor)
printf '%s\n' "$out" | grep -qE '^ +marketplace +installed: dev-loop 0\.8\.0$' &&
  pass "marketplace: doctor reports the installed plugin version" || fail "marketplace: no installed line in: $out"
expect "marketplace: a pin older than the installed plugin is a note" \
  "note    marketplace claude-dev-loop is pinned to v0.7.0, older than the installed plugin 0.8.0 (move the ref to v0.8.0, then claude plugin marketplace add wentbackward/claude-dev-loop@v0.8.0)" \
  "$(printf '%s\n' "$out" | grep '^note    marketplace' | sort -u)"
minstalled 0.7.0 "$mroot"
expect "marketplace: a pin equal to the installed plugin is no note" 0 "$(mdoctor | grep -c '^note    marketplace')"
minstalled 0.9.0 "/elsewhere/other-project"
expect "marketplace: an install for another project is not this project's version" 0 "$(mdoctor | grep -c 'installed: dev-loop')"

mreset
mpin none >"$mdir/settings.json"
mknown none
out=$(mdoctor)
printf '%s\n' "$out" | grep -qE '^ +marketplace +user settings: wentbackward/claude-dev-loop \(github\)$' &&
  pass "marketplace: an unpinned entry is reported without a ref" || fail "marketplace: no unpinned line"
expect "marketplace: an unpinned match is no problem" 0 "$(printf '%s\n' "$out" | grep -c '^MISSING marketplace')"
mreset

# Unreadable files are skipped quietly (not as root: root reads them anyway).
if [ "$(id -u)" != 0 ]; then
  mreset
  mpin v0.8.0 >"$mdir/settings.json"
  mknown v0.8.0
  minstalled 0.8.0 "$mroot"
  chmod 000 "$mdir/settings.json" "$mdir/plugins/known_marketplaces.json" "$mdir/plugins/installed_plugins.json"
  out=$(mdoctor)
  chmod 644 "$mdir/settings.json" "$mdir/plugins/known_marketplaces.json" "$mdir/plugins/installed_plugins.json"
  expect "marketplace: unreadable settings and plugin files print no error" 0 \
    "$(printf '%s\n' "$out" | grep -ci 'permission denied\|marketplace')"
fi

# A tab or newline in a source value never splits a doctor line.
mreset
printf '{"extraKnownMarketplaces": {"claude-dev-loop": {"source": {"source": "github", "repo": "wentbackward/claude-dev-loop\\nMISSING fake", "ref": "v0.8.0\\tx"}}}}\n' \
  >"$mdir/settings.json"
out=$(mdoctor)
expect "marketplace: control characters in a source are dropped" \
  "        marketplace   user settings: wentbackward/claude-dev-loopMISSING fake@v0.8.0x (github)|0" \
  "$(printf '%s\n' "$out" | grep 'marketplace   user')|$(printf '%s\n' "$out" | grep -c '^MISSING fake')"
mreset

# 25b. Script help (#75): -h / --help print the usage and exit 0 without touching anything; an unknown option
# of a script that takes branches is a usage error (exit 2), never a branch name.
git init -q --bare "$work/help-origin.git"
git clone -q "$work/help-origin.git" "$work/helpproj" 2>/dev/null
cd "$work/helpproj" || exit 1
printf '{"base_branch": "main", "checks": [{"name": "unit", "command": "true"}]}\n' >.dev-loop.json
git add . && git commit -q -m "chore: start" && git push -q origin main
hstate="$DEV_LOOP_HOME/helpproj"
hrefs=$(git for-each-ref | git hash-object --stdin)
for hscript in gate-train merge-train repush; do
  for hflag in --help -h; do
    hout=$("$plugin/scripts/$hscript.sh" "$hflag" 2>&1)
    expect "help: $hscript.sh $hflag exits 0" 0 $?
    printf '%s\n' "$hout" | head -n 1 | grep -q "^Usage: $hscript.sh" && pass "help: $hscript.sh $hflag prints its usage" ||
      fail "help: $hscript.sh $hflag did not print its usage: $hout"
  done
done
[ ! -e "$hstate" ] && pass "help: --help writes no state (no gate worktree, no events, no logs)" ||
  fail "help: --help wrote $(find "$hstate" | head -n 5 | tr '\n' ' ')"
expect "help: --help changes no ref and no file" "$hrefs|" "$(git for-each-ref | git hash-object --stdin)|$(git status --porcelain)"
expect "help: --help adds no worktree" 1 "$(git worktree list | wc -l | tr -d ' ')"
for hscript in gate-train merge-train repush open-pr; do
  hout=$("$plugin/scripts/$hscript.sh" --bogus 2>&1)
  expect "help: $hscript.sh --bogus exits 2" 2 $?
  printf '%s\n' "$hout" | grep -q "Usage: $hscript.sh" && pass "help: $hscript.sh --bogus prints its usage" ||
    fail "help: $hscript.sh --bogus did not print its usage: $hout"
done
hout=$("$plugin/scripts/gate-train.sh" feat/x --bogus 2>&1)
expect "help: gate-train.sh refuses an unknown option after a branch" 2 $?
hout=$("$plugin/scripts/gate-train.sh" -- feat/x 2>&1)
expect "help: gate-train.sh refuses a bare --" 2 $?
printf '%s\n' "$hout" | grep -qF 'branch names never start with "-"' &&
  pass "help: a bare -- is named as no branch (branch names never start with -)" || fail "help: bare -- message: $hout"
[ ! -e "$hstate" ] && pass "help: an unknown option writes no state" || fail "help: --bogus wrote state"
for hpath in "$plugin"/scripts/*.sh; do
  hscript=$(basename "$hpath")
  hout=$("$hpath" --help 2>&1)
  hcode=$?
  [ "$hcode" -eq 0 ] && printf '%s\n' "$hout" | head -n 1 | grep -q "^Usage: $hscript" &&
    pass "help: $hscript --help prints its usage" || fail "help: $hscript --help (exit $hcode): $(printf '%s\n' "$hout" | head -n 2)"
done
[ ! -e "$hstate" ] && pass "help: no script's --help writes state" || fail "help: a script's --help wrote $(ls "$hstate")"
expect "help: no script's --help changes the repository" "$hrefs|" "$(git for-each-ref | git hash-object --stdin)|$(git status --porcelain)"
# heavy.sh and as-role.sh pass -h / --help on to their command when it is not the first argument (#76).
# The command is bash's printf builtin: the uutils /usr/bin/printf reads --help as its own option (#141).
for hflag in -h --help; do
  expect "help: heavy.sh passes a later $hflag to its command" "$hflag" \
    "$("$plugin/scripts/heavy.sh" bash -c 'printf "%s\n" "$1"' _ "$hflag" 2>/dev/null)"
  expect "help: as-role.sh passes a later $hflag to its command" "$hflag" \
    "$("$plugin/scripts/as-role.sh" implementer bash -c 'printf "%s\n" "$1"' _ "$hflag" 2>/dev/null)"
done
# tests/smoke.sh runs chosen sections (#76): the shared setup, the sections they need, in a new work dir.
hsmoke="$plugin/tests/smoke.sh"
hout=$("$hsmoke" --help 2>&1)
expect "smoke: --help exits 0" 0 $?
printf '%s\n' "$hout" | head -n 1 | grep -q '^Usage: tests/smoke.sh' && pass "smoke: --help prints the usage" ||
  fail "smoke: --help did not print the usage: $hout"
hout=$("$hsmoke" --list 2>&1)
expect "smoke: --list exits 0" 0 $?
expect "smoke: --list names sections 1, 11, 20 and 25b" "1|11|20|25b" \
  "$(printf '%s\n' "$hout" | awk '$1 == "1" || $1 == "11" || $1 == "20" || $1 == "25b" {print $1}' | paste -sd'|' -)"
"$hsmoke" --section nope >/dev/null 2>&1
expect "smoke: an unknown section is a usage error" 2 $?
"$hsmoke" --section >/dev/null 2>&1
expect "smoke: --section without a name is a usage error" 2 $?
"$hsmoke" --bogus >/dev/null 2>&1
expect "smoke: an unknown option is a usage error" 2 $?
mkdir -p "$work/nested"
hout=$(cd "$work/nested" && env -u DEV_LOOP_CONFIG TMPDIR="$work/nested" "$hsmoke" --section 2 2>&1)
expect "smoke: --section 2 passes" 0 $?
printf '%s\n' "$hout" | grep -qxF 'PASS format hook without config exits 0' &&
  printf '%s\n' "$hout" | grep -qxF 'PASS stop gate passes on a clean tree with a green fast check' &&
  pass "smoke: --section 2 runs section 2 and the section it needs (1)" || fail "smoke: --section 2 output: $hout"
printf '%s\n' "$hout" | grep -qF 'heavy.sh exports the slot port' && fail "smoke: --section 2 ran section 3" ||
  pass "smoke: --section 2 runs no later section"
printf '%s\n' "$hout" | head -n 1 | grep -qF "started smoke (work dir $work/nested/dev-loop-smoke." &&
  pass "smoke: a section run has its own work dir under TMPDIR" || fail "smoke: section run work dir: $(printf '%s\n' "$hout" | head -n 1)"
expect "smoke: a green section run removes its work dir" "(work dir removed) " \
  "$(printf '%s\n' "$hout" | tail -n 1 | grep -oF '(work dir removed)') $(cd "$work/nested" && for d in dev-loop-smoke.*; do [ -e "$d" ] && echo "$d"; done)"
hout=$(cd "$work/nested" && env -u DEV_LOOP_CONFIG TMPDIR="$work/nested" "$hsmoke" --section 'Hooks without config' 2>&1)
expect "smoke: a section chosen by name passes" 0 $?
printf '%s\n' "$hout" | grep -qxF 'PASS format hook without config exits 0' &&
  ! printf '%s\n' "$hout" | grep -qF 'stop gate passes on a clean tree' &&
  pass "smoke: a name selects the section whose comments contain it" || fail "smoke: --section by name output: $hout"
# A section numbered below the previous one is an error (#85), not part of the one before it.
expect "smoke: --list names every section header of the file" \
  "$(awk -v hdr="$smoke_header" -v foot_re="$smoke_foot" '$0 ~ foot_re { exit } match($0, hdr) { print substr($0, 3, RLENGTH - 4) }' "$hsmoke" | paste -sd' ' -)" \
  "$("$hsmoke" --list | cut -f1 | paste -sd' ' -)"
"$hsmoke" --list | cut -f1 | awk 'p == "22" { print; exit } { p = $1 }' | grep -qx 23 &&
  pass "smoke: section 22's inner list is not taken for sections" || fail "smoke: section 22 is not followed by 23 in --list"
horder="$work/order"
mkdir -p "$horder/tests" "$horder/tmp"
cp "$plugin/Makefile" "$horder/Makefile"
{
  sed -n '1,/^# 1\. /p' "$hsmoke" | sed '$d'
  printf '%s\n' '# 26. Twenty-six' 'true' '# 28. Twenty-eight' 'true' '# 27. Twenty-seven' 'true'
  sed -n "/$smoke_foot/,\$p" "$hsmoke"
} >"$horder/tests/smoke.sh"
chmod +x "$horder/tests/smoke.sh"
grep -qE "$smoke_foot" "$horder/tests/smoke.sh" && pass "smoke: the out-of-order copy has the shared summary" ||
  fail "smoke: the out-of-order copy has no summary (the summary marker moved?)"
hout=$("$horder/tests/smoke.sh" --list 2>&1)
expect "smoke: --list on sections 26, 28, 27 exits 2" 2 $?
printf '%s\n' "$hout" | grep -qF '# 27. Twenty-seven' && ! printf '%s\n' "$hout" | grep -q '^26' &&
  pass "smoke: --list names the out-of-order header 27 and lists nothing" || fail "smoke: out-of-order --list output: $hout"
hout=$(TMPDIR="$horder/tmp" "$horder/tests/smoke.sh" --section 26 2>&1)
expect "smoke: --section on an out-of-order file exits 2" 2 $?
printf '%s\n' "$hout" | grep -qF '# 27. Twenty-seven' && pass "smoke: --section names the out-of-order header" ||
  fail "smoke: out-of-order --section output: $hout"
hout=$(TMPDIR="$horder/tmp" "$horder/tests/smoke.sh" --section nope 2>&1)
expect "smoke: --section with an unknown name on an out-of-order file exits 2" 2 $?
printf '%s\n' "$hout" | grep -qF '# 27. Twenty-seven' && pass "smoke: --section with an unknown name names the out-of-order header" ||
  fail "smoke: out-of-order --section nope output: $hout"
TMPDIR="$horder/tmp" "$horder/tests/smoke.sh" >/dev/null 2>&1
expect "smoke: a full run of an out-of-order file exits 2" 2 $?
expect "smoke: an out-of-order file runs nothing (no work dir)" "" "$(ls -A "$horder/tmp")"
hout=$(make -C "$horder" lint 2>&1) && hrc=0 || hrc=$?
[ "$hrc" -ne 0 ] && printf '%s\n' "$hout" | grep -qF '# 27. Twenty-seven' &&
  pass "smoke: make lint fails on an out-of-order smoke.sh" || fail "smoke: make lint on an out-of-order file: $hout"
mkdir -p "$horder/sorted/tests"
{
  sed -n '1,/^# 1\. /p' "$hsmoke" | sed '$d'
  printf '%s\n' '# 26. Twenty-six' 'true' '# 27. Twenty-seven' 'true'
  sed -n "/$smoke_foot/,\$p" "$hsmoke"
  printf '%s\n' '# 1. After the summary'
} >"$horder/sorted/tests/smoke.sh"
chmod +x "$horder/sorted/tests/smoke.sh"
expect "smoke: the order check stops at the summary (a header after it is not a section)" "26 27" \
  "$("$horder/sorted/tests/smoke.sh" --list 2>&1 | cut -f1 | paste -sd' ' -)"
# An argument that is a section id and also text in an earlier section's title selects the id (#82).
mkdir -p "$horder/idfirst/tests" "$horder/idfirst/tmp"
ln -s "$plugin/scripts" "$horder/idfirst/scripts" # the shared setup sources its libraries
{
  sed -n '1,/^# 1\. /p' "$hsmoke" | sed '$d'
  printf '%s\n' '# 17. Seventeen, before section 19' 'echo "ran section 17"' '# 19. Nineteen' 'echo "ran section 19"'
  sed -n "/$smoke_foot/,\$p" "$hsmoke"
} >"$horder/idfirst/tests/smoke.sh"
chmod +x "$horder/idfirst/tests/smoke.sh"
hout=$(TMPDIR="$horder/idfirst/tmp" "$horder/idfirst/tests/smoke.sh" --section 19 2>&1)
expect "smoke: --section 19 (also in section 17's title) passes" 0 $?
expect "smoke: an id is matched before a title (19 runs section 19, not 17)" "ran section 19" \
  "$(printf '%s\n' "$hout" | grep '^ran section ')"
hout=$(TMPDIR="$horder/idfirst/tmp" "$horder/idfirst/tests/smoke.sh" --section 'before section' 2>&1)
expect "smoke: a text that is no id still selects by title" "ran section 17" \
  "$(printf '%s\n' "$hout" | grep '^ran section ')"

# 26. Worktrees dir (#70): "worktrees_dir" puts the implementer worktrees in <dir>/<n> and the gate in
# <dir>/gate, one directory permissions.sh lists in permissions.additionalDirectories (auto mode edits
# there without a prompt); doctor reports an uncovered one. Without the key nothing changes.
wwork="$work/wtd"
git init -q --bare "$wwork/origin.git"
git clone -q "$wwork/origin.git" "$wwork/project" 2>/dev/null
cd "$wwork/project" || exit 1
printf '# Project\n' >"$wwork/project/CLAUDE.md"
printf '{"base_branch": "main", "checks": [{"name": "unit", "command": "true", "heavy": false}]}\n' >"$wwork/plain.json"
printf '{"base_branch": "main", "checks": ["true"], "worktrees_dir": "../project-worktrees/"}\n' >"$wwork/wtd.json"
printf '{"base_branch": "main", "checks": ["true"], "worktrees_dir": "../project-worktrees", "gate_worktree": "../elsewhere-gate"}\n' \
  >"$wwork/wtd-gate.json"
printf '{"base_branch": "main", "checks": ["true"], "worktrees_dir": ".."}\n' >"$wwork/wtd-parent.json"
git -C "$wwork/project" add . && git -C "$wwork/project" commit -q -m "chore: start" &&
  git -C "$wwork/project" push -q -u origin main
wroot=$("$plugin/scripts/paths.sh" root)
wparent=$(dirname "$wroot")
wdir="$wparent/project-worktrees"
wnotes="$wwork/home/project/notes"
# Every settings file this section writes or removes is under the throwaway project, by absolute path.
wclaude="$wwork/project/.claude"
# wenv CONFIG COMMAND...: run COMMAND in the project with the config CONFIG and the section's own state.
wenv() { local c=$1; shift; (cd "$wwork/project" && DEV_LOOP_HOME="$wwork/home" DEV_LOOP_CONFIG="$wwork/$c.json" "$@" 2>&1); }
wpaths() { local c=$1; shift; wenv "$c" "$plugin/scripts/paths.sh" "$@"; }

# paths.sh: the old layout without the key, the worktrees dir with it; an explicit gate_worktree wins.
expect "wtd: without worktrees_dir paths.sh worktree 12 is the sibling <parent>/<repo>-12" "$wparent/project-12" \
  "$(wpaths plain worktree 12)"
expect "wtd: without worktrees_dir paths.sh gate is unchanged" "$wroot/../project-gate" "$(wpaths plain gate)"
expect "wtd: without worktrees_dir paths.sh worktrees is the project's parent (the sibling layout)" "$wparent" \
  "$(wpaths plain worktrees)"
expect "wtd: with worktrees_dir paths.sh worktree 12 is <dir>/12" "$wdir/12" "$(wpaths wtd worktree 12)"
expect "wtd: with worktrees_dir paths.sh gate is <dir>/gate" "$wdir/gate" "$(wpaths wtd gate)"
expect "wtd: with worktrees_dir paths.sh worktrees is the absolute dir" "$wdir" "$(wpaths wtd worktrees)"
expect "wtd: an explicit gate_worktree still wins" "$wroot/../elsewhere-gate" "$(wpaths wtd-gate gate)"
wpaths wtd worktree >/dev/null && fail "wtd: paths.sh worktree without a number succeeded" ||
  pass "wtd: paths.sh worktree without a number is a usage error"
wpaths wtd worktree x1 >/dev/null && fail "wtd: paths.sh worktree accepted a non-number" ||
  pass "wtd: paths.sh worktree refuses a non-number"
printf '{"base_branch": "main", "checks": ["true"], "worktrees_dir": "%s/abs-wt"}\n' "$wwork" >"$wwork/wtd-abs.json"
expect "wtd: an absolute worktrees_dir is used as it is" "$wwork/abs-wt/7" "$(wpaths wtd-abs worktree 7)"

# permissions.sh: the dry run lists the additionalDirectories entry, --apply writes it into the local
# settings (absolute, per machine), keeps every other key and rule, and a second run adds nothing.
wperm() { local c=$1; shift; wenv "$c" "$plugin/scripts/permissions.sh" "$@"; }
wdirs() { # wdirs FILE: the additionalDirectories of FILE, space separated
  bash -c '. "$1/scripts/lib/common.sh" && . "$1/scripts/lib/permissions.sh" && dl_perm_rules "$2" additionalDirectories' _ \
    "$plugin" "$1" | paste -sd' ' -
}
expect "wtd: without worktrees_dir permissions.sh adds only the notes dir to additionalDirectories" \
  ".claude/settings.local.json: + additionalDirectories $wnotes" "$(wperm plain | grep additionalDirectories)"
mkdir -p "$wclaude"
printf '{"model": "custom", "permissions": {"allow": ["Bash(ls *)"], "additionalDirectories": ["%s/docs-elsewhere"]}, "env": {"A": "1"}}\n' \
  "$wwork" >"$wwork/local-before.json"
for nojq in "" 1; do
  label=${nojq:+ (python3)}
  rm -f "$wclaude/settings.json"
  cp "$wwork/local-before.json" "$wclaude/settings.local.json"
  out=$(DEV_LOOP_NO_JQ=$nojq wperm wtd)
  cmp -s "$wclaude/settings.local.json" "$wwork/local-before.json" && pass "wtd: the dry run changes nothing$label" ||
    fail "wtd: the dry run changed the local settings$label"
  expect "wtd: the dry run lists the notes dir and the worktrees dir once, not the gate inside it$label" \
    ".claude/settings.local.json: + additionalDirectories $wnotes|.claude/settings.local.json: + additionalDirectories $wdir" \
    "$(printf '%s\n' "$out" | grep additionalDirectories | paste -sd'|' -)"
  DEV_LOOP_NO_JQ=$nojq wperm wtd --apply >/dev/null
  expect "wtd: --apply appends the absolute notes and worktrees dirs after the existing entry$label" \
    "$wwork/docs-elsewhere $wnotes $wdir" \
    "$(wdirs "$wclaude/settings.local.json")"
  expect "wtd: --apply keeps the other keys and rules$label" "custom 1 Bash(ls *)" \
    "$(python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d["model"], d["env"]["A"], d["permissions"]["allow"][0])' "$wclaude/settings.local.json")"
  expect "wtd: the shared settings get no machine path$label" "" "$(grep -F "$wwork" "$wclaude/settings.json")"
  expect "wtd: a second run adds nothing$label" "permissions: complete" "$(DEV_LOOP_NO_JQ=$nojq wperm wtd --apply | tail -n 1)"
done
out=$(wperm wtd-gate)
expect "wtd: a gate_worktree outside the worktrees dir is listed too" \
  ".claude/settings.local.json: + additionalDirectories $wparent/elsewhere-gate" "$(printf '%s\n' "$out" | grep additionalDirectories)"
cp "$wwork/local-before.json" "$wclaude/settings.local.json"
printf '{"permissions": {"additionalDirectories": ["%s"]}}\n' "$wparent/project-worktrees/" >"$wclaude/settings.json"
expect "wtd: an entry in the shared settings (trailing slash) already covers the dir" \
  ".claude/settings.local.json: + additionalDirectories $wnotes" "$(wperm wtd | grep additionalDirectories)"
rm "$wclaude/settings.json"
out=$(wperm wtd-parent --apply)
expect "wtd: the project's parent directory is never added" "$wwork/docs-elsewhere $wnotes" "$(wdirs "$wclaude/settings.local.json")"
printf '%s\n' "$out" | grep -q "worktrees_dir.*holds the project" && pass "wtd: permissions.sh warns about a worktrees_dir that holds the project" ||
  fail "wtd: no warning for a worktrees_dir that holds the project ($out)"

# doctor: MISSING for an uncovered worktrees dir, quiet once covered, a note for old-layout siblings,
# MISSING for uncovered sibling loop worktrees without the key; the worktrees are never moved.
wdoctor() { wenv "$1" "$plugin/scripts/doctor.sh"; }
cp "$wwork/local-before.json" "$wclaude/settings.local.json"
expect "wtd: without worktrees_dir and without sibling worktrees doctor prints nothing about worktrees" "" \
  "$(wdoctor plain | grep -i 'worktrees')"
out=$(wdoctor wtd)
printf '%s\n' "$out" | grep -F "MISSING worktrees: $wdir is outside the working directory and not in permissions.additionalDirectories" |
  grep -qF "(the owner runs: ! $plugin/scripts/permissions.sh --apply)" && pass "wtd: doctor reports an uncovered worktrees dir as MISSING with the fix" ||
  fail "wtd: no MISSING for an uncovered worktrees dir ($out)"
wperm wtd --apply >/dev/null
out=$(wdoctor wtd)
expect "wtd: doctor is quiet once the worktrees dir is covered" "" "$(printf '%s\n' "$out" | grep -E '^(MISSING|note) +worktrees')"
printf '%s\n' "$out" | grep -qE "^ +worktrees +$wdir\$" && pass "wtd: doctor prints the worktrees dir" ||
  fail "wtd: doctor does not print the worktrees dir"
git -C "$wwork/project" worktree add -q "$wparent/project-31" -b feat/31-old origin/main
out=$(wdoctor wtd)
printf '%s\n' "$out" | grep -qE '^note    worktrees: 1 loop worktrees? of the old layout' &&
  pass "wtd: doctor notes a sibling worktree of the old layout" || fail "wtd: no note for an old-layout worktree ($out)"
[ -d "$wparent/project-31" ] && pass "wtd: doctor leaves the old worktree where it is" || fail "wtd: the old worktree moved"
rm "$wclaude/settings.local.json"
out=$(wdoctor plain)
printf '%s\n' "$out" | grep -qF 'MISSING worktrees: 1 loop worktrees outside the working directory' &&
  printf '%s\n' "$out" | grep -qF '"worktrees_dir"' && pass "wtd: without the key doctor reports uncovered sibling worktrees with the fix" ||
  fail "wtd: no MISSING for uncovered sibling worktrees ($out)"
printf '{"permissions": {"additionalDirectories": ["%s"]}}\n' "$wparent/project-31" >"$wclaude/settings.local.json"
expect "wtd: a sibling worktree covered by additionalDirectories is fine" "" "$(wdoctor plain | grep -i 'worktrees')"
out=$(wdoctor wtd-parent)
printf '%s\n' "$out" | grep -qF 'MISSING worktrees_dir: ' && pass "wtd: doctor reports a worktrees_dir that holds the project" ||
  fail "wtd: no MISSING for a worktrees_dir that holds the project"
git -C "$wwork/project" worktree remove "$wparent/project-31" && git -C "$wwork/project" branch -q -D feat/31-old

# The notes dir: implementers write their notes file there with the Write tool, so it is listed too, with or
# without worktrees_dir; doctor reports it MISSING while uncovered; a notes_dir inside the project needs nothing.
rm -f "$wclaude/settings.json" "$wclaude/settings.local.json"
out=$(wdoctor plain)
printf '%s\n' "$out" | grep -F "MISSING notes: $wnotes is outside the working directory and not in additionalDirectories" |
  grep -qF "(the owner runs: ! $plugin/scripts/permissions.sh --apply)" && pass "wtd: doctor reports an uncovered notes dir as MISSING with the fix" ||
  fail "wtd: no MISSING for an uncovered notes dir ($out)"
wperm plain --apply >/dev/null
expect "wtd: --apply lists the notes dir without worktrees_dir" "$wnotes" "$(wdirs "$wclaude/settings.local.json")"
expect "wtd: doctor is quiet once the notes dir is covered" "" "$(wdoctor plain | grep '^MISSING notes')"
printf '{"base_branch": "main", "checks": ["true"], "notes_dir": "notes"}\n' >"$wwork/notes-inside.json"
rm "$wclaude/settings.local.json"
expect "wtd: a notes_dir inside the project is not added" "" "$(wperm notes-inside | grep additionalDirectories)"
expect "wtd: a notes_dir inside the project is not reported" "" "$(wdoctor notes-inside | grep '^MISSING notes')"

# Status, cleanup and merge-train (dl_worktree_of) find a worktree of the new layout.
wt12=$(wpaths wtd worktree 12)
git -C "$wwork/project" worktree add -q "$wt12" -b feat/12-new origin/main
[ -d "$wdir/12" ] && pass "wtd: git worktree add creates the worktrees dir" || fail "wtd: no worktree at $wdir/12"
wenv wtd "$plugin/scripts/status.sh" --no-gh | grep -qF "feat/12-new #12: " && pass "wtd: status lists a worktree of the new layout" ||
  fail "wtd: status does not list the new-layout worktree"
wenv wtd "$plugin/scripts/cleanup.sh" >/dev/null
wreport=$(find "$wwork/home/project/logs" -name 'cleanup-*.tsv' 2>/dev/null | head -n 1)
grep -qF "checked out in $wt12" "$wreport" 2>/dev/null && pass "wtd: cleanup keeps a branch checked out in the new layout" ||
  fail "wtd: cleanup did not find the new-layout worktree"
expect "wtd: dl_worktree_of (merge-train) finds the new-layout worktree" "$wt12" \
  "$(cd "$wwork/project" && DEV_LOOP_CONFIG="$wwork/wtd.json" common_fn dl_worktree_of feat/12-new)"
git -C "$wwork/project" worktree remove "$wt12"

# 26b. Owner steps (#73): permissions.sh's dry run ends with the one command the owner runs to apply it (the
# agent never edits its own permission settings); doctor reports a deny rule in the project's settings that
# blocks a tag, a release or a tag push as MISSING, with the fix: move it to ask. Quiet with the template.
owork="$work/owner"
git init -q --bare "$owork/origin.git"
git clone -q "$owork/origin.git" "$owork/project" 2>/dev/null
cd "$owork/project" || exit 1
printf '# Project\n' >"$owork/project/CLAUDE.md"
printf '{"base_branch": "main", "fast_check": "make lint", "checks": ["make check"]}\n' >"$owork/config.json"
git -C "$owork/project" add . && git -C "$owork/project" commit -q -m "chore: start" &&
  git -C "$owork/project" push -q -u origin main
# Every settings file this section writes or removes is under the throwaway project, by absolute path.
oclaude="$owork/project/.claude"
mkdir -p "$owork/home/.claude"
# A user-level deny on tags: doctor must never read it.
printf '{"permissions": {"deny": ["Bash(git tag:*)"]}}\n' >"$owork/home/.claude/settings.json"
# oenv COMMAND...: run COMMAND in the project with the section's config, state and home.
oenv() { (cd "$owork/project" && HOME="$owork/home" DEV_LOOP_HOME="$owork/state" DEV_LOOP_CONFIG="$owork/config.json" "$@" 2>&1); }
oapply="! $plugin/scripts/permissions.sh --apply"
for nojq in "" 1; do
  label=${nojq:+ (python3)}
  rm -f "$oclaude/settings.json" "$oclaude/settings.local.json"
  out=$(DEV_LOOP_NO_JQ=$nojq oenv "$plugin/scripts/permissions.sh")
  printf '%s\n' "$out" | tail -n 1 | grep -qF -- "$oapply" &&
    pass "owner: the dry run ends with the owner's apply command$label" ||
    fail "owner: the dry run does not end with \"$oapply\"$label ($(printf '%s\n' "$out" | tail -n 1))"
  printf '%s\n' "$out" | tail -n 1 | grep -q '\-\-apply$' && pass "owner: the apply command is the end of the line$label" ||
    fail "owner: the dry run's last line does not end with --apply$label"
  [ ! -e "$oclaude/settings.json" ] && pass "owner: the dry run writes nothing$label" || fail "owner: the dry run wrote settings$label"
  out=$(DEV_LOOP_NO_JQ=$nojq oenv "$plugin/scripts/permissions.sh" --apply)
  printf '%s\n' "$out" | grep -qF -- "$oapply" && fail "owner: --apply prints the apply command$label" ||
    pass "owner: --apply does not print the apply command$label"
  out=$(DEV_LOOP_NO_JQ=$nojq oenv "$plugin/scripts/permissions.sh")
  expect "owner: with nothing missing the dry run prints only complete$label" "permissions: complete" "$out"
done

# Doctor: quiet with the template's ask rules (and the user's own deny on tags is never read).
odoctor() { DEV_LOOP_NO_JQ=${1:-} oenv "$plugin/scripts/doctor.sh"; }
clean_verdict=$(odoctor | tail -n 1)
expect "owner: doctor is quiet about releases with the template's rules" "" "$(odoctor | grep -i 'release')"
cp "$oclaude/settings.json" "$owork/shared-full.json"
cp "$oclaude/settings.local.json" "$owork/local-full.json"
# oadd_deny FILE RULE: append RULE to permissions.deny of FILE.
oadd_deny() {
  python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1])); d.setdefault("permissions", {}).setdefault("deny", []).append(sys.argv[2]); json.dump(d, open(sys.argv[1], "w"))' \
    "$1" "$2"
}
for nojq in "" 1; do
  label=${nojq:+ (python3)}
  for rule in "Bash(git tag:*)" "Bash(git tag *)" "Bash(*gh release *)" "Bash(*git*push*--tags*)" \
    "Bash(git push --tags:*)" "Bash(git push --tags)" "Bash(git push --tags origin)" "Bash(git push --follow-tags:*)" \
    "Bash(*--follow-tags*)" "Bash(git push origin refs/tags/*)" "Bash(git push origin tag *)" "Bash(git tag -s:*)" \
    "Bash(git tag -m:*)"; do
    cp "$owork/shared-full.json" "$oclaude/settings.json"
    oadd_deny "$oclaude/settings.json" "$rule"
    out=$(odoctor "$nojq")
    printf '%s\n' "$out" | grep -F "MISSING permissions: deny rule $rule in .claude/settings.json blocks" | grep -qF 'move it to ask' &&
      pass "owner: doctor reports deny $rule as MISSING with the fix$label" ||
      fail "owner: no MISSING with the fix for deny $rule$label ($out)"
  done
  # A broad deny that also blocks a loop command is reported once, by the loop-command check.
  cp "$owork/shared-full.json" "$oclaude/settings.json"
  oadd_deny "$oclaude/settings.json" "Bash(git push:*)"
  out=$(odoctor "$nojq")
  expect "owner: a deny on all pushes is reported once$label" "1" \
    "$(printf '%s\n' "$out" | grep -cF 'deny rule Bash(git push:*) in .claude/settings.json')"
  printf '%s\n' "$out" | grep -F 'deny rule Bash(git push:*) in .claude/settings.json' | grep -qF 'a command the loop runs' &&
    pass "owner: the one report of a deny on all pushes is the loop-command one$label" ||
    fail "owner: a deny on all pushes is not reported as blocking a loop command$label ($out)"
  cp "$owork/shared-full.json" "$oclaude/settings.json"
  oadd_deny "$oclaude/settings.local.json" "Bash(git push origin v*)"
  out=$(odoctor "$nojq")
  printf '%s\n' "$out" | grep -F 'MISSING permissions: deny rule Bash(git push origin v*) in .claude/settings.local.json blocks' |
    grep -qF 'move it to ask' && pass "owner: doctor reports deny git push origin v* in the local file$label" ||
    fail "owner: no MISSING for deny git push origin v* in the local file$label ($out)"
  [ "$(printf '%s\n' "$out" | tail -n 1)" != "$clean_verdict" ] && pass "owner: a deny on tag pushes adds a problem$label" ||
    fail "owner: a deny on tag pushes left the verdict unchanged$label"
  cp "$owork/local-full.json" "$oclaude/settings.local.json"
done
# Only the local file, no shared settings: a broad deny that blocks loop commands is reported exactly once.
rm -f "$oclaude/settings.json"
printf '{"permissions": {"deny": ["Bash(git push:*)"]}}\n' >"$oclaude/settings.local.json"
expect "owner: a broad deny in the local file alone is reported exactly once" "1" \
  "$(odoctor | grep -c 'MISSING permissions: deny rule Bash(git push:\*) in .claude/settings.local.json')"
odoctor | grep -F 'MISSING permissions: deny rule Bash(git push:*) in .claude/settings.local.json' |
  grep -qF 'a command the loop runs' && pass "owner: the one report of a broad deny in the local file is the loop-command one" ||
  fail "owner: a broad deny in the local file alone is not reported as blocking a loop command"
# A remote other than origin: a deny on pushes of tags to the literal origin is still reported.
printf '{"base_branch": "main", "remote": "origin2", "fast_check": "make lint", "checks": ["make check"]}\n' >"$owork/config2.json"
printf '{"permissions": {"deny": ["Bash(git push origin v*)"]}}\n' >"$oclaude/settings.local.json"
(cd "$owork/project" && HOME="$owork/home" DEV_LOOP_HOME="$owork/state" DEV_LOOP_CONFIG="$owork/config2.json" \
  "$plugin/scripts/doctor.sh" 2>&1) | grep -qF 'MISSING permissions: deny rule Bash(git push origin v*) in .claude/settings.local.json' &&
  pass "owner: a deny on tag pushes to origin is reported when the remote is origin2" ||
  fail "owner: no MISSING for a deny on tag pushes to origin with the remote origin2"
# Only the local file, no shared settings: a tag deny there is still reported.
rm -f "$oclaude/settings.json"
printf '{"permissions": {"deny": ["Bash(git tag:*)"]}}\n' >"$oclaude/settings.local.json"
odoctor | grep -qF 'MISSING permissions: deny rule Bash(git tag:*) in .claude/settings.local.json blocks' &&
  pass "owner: a tag deny in the local file is reported without a shared settings file" ||
  fail "owner: no MISSING for a tag deny in the local file alone"
# An ask on tags (the template's) and an unrelated deny are not reported.
printf '{"permissions": {"ask": ["Bash(git tag:*)"], "deny": ["Bash(curl *)"]}}\n' >"$oclaude/settings.local.json"
expect "owner: an ask on tags and an unrelated deny are not reported" "" "$(odoctor | grep 'MISSING permissions')"
rm -f "$oclaude/settings.local.json"

# Doctor's notes on missing or empty permission settings name the owner's apply line, never a bare --apply.
rm -f "$oclaude/settings.json" "$oclaude/settings.local.json"
odoctor | grep -F 'permissions: no .claude/settings.json' | grep -qF -- "$oapply" &&
  pass "owner: the no-settings note names the owner's apply line" || fail "owner: the no-settings note lacks \"$oapply\""
printf '{}\n' >"$oclaude/settings.json"
odoctor | grep -F 'permissions: no allow list' | grep -qF -- "$oapply" &&
  pass "owner: the no-allow-list note names the owner's apply line" || fail "owner: the no-allow-list note lacks \"$oapply\""
expect "owner: no doctor note says the setup skill runs --apply" "" "$(odoctor | grep -F 'permissions step')"
rm -f "$oclaude/settings.json"
# A plugin path with a space: the printed apply line quotes the path and still ends with --apply.
mkdir -p "$owork/sp ace"
cp -R "$plugin/scripts" "$plugin/templates" "$owork/sp ace/"
out=$(oenv "$owork/sp ace/scripts/permissions.sh" | tail -n 1)
ospace="! $(printf '%q' "$owork/sp ace/scripts/permissions.sh") --apply"
printf '%s\n' "$out" | grep -qF -- "$ospace" && printf '%s\n' "$out" | grep -q '\-\-apply$' &&
  pass "owner: the apply line quotes a plugin path with a space" || fail "owner: the apply line does not quote the path ($out)"

cd "$work/project" || exit 1

# 27. Forced failure (#80): red only when DEV_LOOP_SMOKE_FORCE_FAIL=1, so section 27b can run a red suite.
expect "work dirs: the forced failure is off" "" "${DEV_LOOP_SMOKE_FORCE_FAIL:-}"

# 27b. Test work dirs (#80): a green suite removes its work dir, a red one or DEV_LOOP_KEEP_WORK=1 keeps it
# and names it; removal touches only the suite's own mktemp dir in TMPDIR; the gate keeps the newest red
# work dir of each suite named by its logs and removes the older ones, nothing else.
kwork="$work/workdirs"
ktmp="$kwork/tmp"
mkdir -p "$ktmp/other-dir" "$kwork/elsewhere/dev-loop-smoke.abc123" "$kwork/target" "$ktmp/sub/dev-loop-smoke.abc123"
echo keep >"$ktmp/other.txt"
echo keep >"$ktmp/other-dir/file"
echo keep >"$kwork/target/file"
ln -s "$kwork/target" "$ktmp/dev-loop-smoke.link12"
mkdir "$ktmp/dev-loop-smoke.abc123" "$ktmp/dev-loop-identity.abc123" "$ktmp/dev-loop-smoke.x" "$ktmp/not-a-suite.abc123"
# kremove PATH PREFIX: dl_remove_work_dir with TMPDIR=$ktmp; prints its exit status.
kremove() { (TMPDIR="$ktmp" && . "$plugin/scripts/lib/workdirs.sh" && dl_remove_work_dir "$1" "$2"; echo $?); }
expect "work dirs: a path not under TMPDIR is refused" 1 "$(kremove "$kwork/elsewhere/dev-loop-smoke.abc123" dev-loop-smoke)"
[ -d "$kwork/elsewhere/dev-loop-smoke.abc123" ] && pass "work dirs: the dir outside TMPDIR stays" || fail "work dirs: removed a dir outside TMPDIR"
expect "work dirs: a dir in a subdirectory of TMPDIR is refused" 1 "$(kremove "$ktmp/sub/dev-loop-smoke.abc123" dev-loop-smoke)"
expect "work dirs: a symlink is refused" 1 "$(kremove "$ktmp/dev-loop-smoke.link12" dev-loop-smoke)"
[ -L "$ktmp/dev-loop-smoke.link12" ] && [ -f "$kwork/target/file" ] && pass "work dirs: the symlink and its target stay" ||
  fail "work dirs: the symlink or its target went"
expect "work dirs: another suite's prefix is refused" 1 "$(kremove "$ktmp/dev-loop-identity.abc123" dev-loop-smoke)"
expect "work dirs: an unknown prefix is refused" 1 "$(kremove "$ktmp/not-a-suite.abc123" not-a-suite)"
expect "work dirs: a name that is not PREFIX.XXXXXX is refused" 1 "$(kremove "$ktmp/dev-loop-smoke.x" dev-loop-smoke)"
expect "work dirs: TMPDIR itself is refused" 1 "$(kremove "$ktmp" dev-loop-smoke)"
expect "work dirs: a path ending in /.. is refused" 1 "$(kremove "$ktmp/dev-loop-smoke.abc123/.." dev-loop-smoke)"
# A symlink in TMPDIR that points out of it: `..` after it and a dir under it are both outside TMPDIR on disk.
mkdir -p "$kwork/outside/inner" "$kwork/outside/dev-loop-smoke.abc123" "$kwork/outside/inner/dev-loop-smoke.abc123"
ln -s "$kwork/outside/inner" "$ktmp/link"
expect "work dirs: a path through a symlink and .. is refused" 1 "$(kremove "$ktmp/link/../dev-loop-smoke.abc123" dev-loop-smoke)"
[ -d "$kwork/outside/dev-loop-smoke.abc123" ] && pass "work dirs: the dir outside TMPDIR behind symlink/.. stays" ||
  fail "work dirs: removed a dir outside TMPDIR through symlink/.."
expect "work dirs: a dir whose parent is a symlink out of TMPDIR is refused" 1 "$(kremove "$ktmp/link/dev-loop-smoke.abc123" dev-loop-smoke)"
[ -d "$kwork/outside/inner/dev-loop-smoke.abc123" ] && pass "work dirs: the dir behind a symlinked parent stays" ||
  fail "work dirs: removed a dir behind a symlinked parent"
expect "work dirs: a path with a . component is refused" 1 "$(kremove "$ktmp/./dev-loop-identity.abc123" dev-loop-identity)"
[ -d "$ktmp/dev-loop-identity.abc123" ] && pass "work dirs: the dir named through . stays" || fail "work dirs: removed a dir named through ."
rm "$ktmp/link"
expect "work dirs: an empty path is refused" 1 "$(kremove "" dev-loop-smoke)"
expect "work dirs: a missing dir is refused" 1 "$(kremove "$ktmp/dev-loop-smoke.zzz999" dev-loop-smoke)"
# A relative path is refused even where it names the suite's own dir from the current directory (#86).
mkdir "$ktmp/dev-loop-smoke.rel123"
expect "work dirs: a relative path is refused" 1 "$(cd "$kwork" && kremove tmp/dev-loop-smoke.rel123 dev-loop-smoke)"
expect "work dirs: a bare dir name is refused" 1 "$(cd "$ktmp" && kremove dev-loop-smoke.rel123 dev-loop-smoke)"
[ -d "$ktmp/dev-loop-smoke.rel123" ] && pass "work dirs: the dir named by a relative path stays" ||
  fail "work dirs: removed a dir named by a relative path"
rmdir "$ktmp/dev-loop-smoke.rel123"
expect "work dirs: the suite's own dir is removed" 0 "$(kremove "$ktmp/dev-loop-smoke.abc123" dev-loop-smoke)"
[ ! -e "$ktmp/dev-loop-smoke.abc123" ] && pass "work dirs: the suite's own dir is gone" || fail "work dirs: the dir is still there"
expect "work dirs: everything else in TMPDIR stays" \
  "dev-loop-identity.abc123 dev-loop-smoke.link12 dev-loop-smoke.x not-a-suite.abc123 other-dir other.txt sub" \
  "$(cd "$ktmp" && for f in *; do echo "$f"; done | paste -sd' ' -)"
[ -f "$ktmp/other-dir/file" ] && [ -d "$ktmp/sub/dev-loop-smoke.abc123" ] && pass "work dirs: other files keep their content" ||
  fail "work dirs: other files lost content"

# dl_make_work_dir, called directly: no suite ever runs past its work dir guard here.
mkdir -p "$kwork/mk/run" "$kwork/mk/a/rel" "$kwork/mk/b/rel"
# kmake VAR=VALUE... -- PREFIX [SHELL CODE]: from $kwork/mk/a, with these variables, run SHELL CODE (e.g. a
# fake mktemp) and then dl_make_work_dir PREFIX; prints its output and exit status.
kmake() {
  local vars=()
  while [ "$1" != -- ]; do vars+=("$1") && shift; done
  shift
  (cd "$kwork/mk/a" && env "${vars[@]}" bash -c '. "$1" && eval "${3:-}"; dl_make_work_dir "$2"; echo "rc=$?"' _ \
    "$plugin/scripts/lib/workdirs.sh" "$@" 2>/dev/null)
}
kmk=$(cd -P "$kwork/mk/a" && pwd -P)
expect "work dirs: no work dir in a missing TMPDIR" "rc=1" "$(kmake TMPDIR="$kwork/mk/missing" -- dev-loop-smoke)"
mkdir "$kwork/mk/ro" && chmod 555 "$kwork/mk/ro"
if [ -w "$kwork/mk/ro" ]; then
  echo "SKIP work dirs: no work dir in a read-only TMPDIR (it is writable here, as root)"
else
  expect "work dirs: no work dir in a read-only TMPDIR" "rc=1" "$(kmake TMPDIR="$kwork/mk/ro" -- dev-loop-smoke)"
fi
chmod 755 "$kwork/mk/ro"
expect "work dirs: no work dir for an unknown prefix" "rc=1" "$(kmake TMPDIR="$kwork/mk/run" -- not-a-suite)"
expect "work dirs: no work dir when mktemp prints /" "rc=1" "$(kmake TMPDIR="$kwork/mk/run" -- dev-loop-smoke 'mktemp() { echo /; }')"
expect "work dirs: no work dir when mktemp prints nothing" "rc=1" "$(kmake TMPDIR="$kwork/mk/run" -- dev-loop-smoke 'mktemp() { :; }')"
expect "work dirs: no work dir when mktemp prints a relative path" "rc=1" \
  "$(kmake TMPDIR="$kwork/mk/run" -- dev-loop-smoke 'mktemp() { echo rel/dev-loop-smoke.abc123; }')"
expect "work dirs: nothing is made in the failed TMPDIRs" "" "$(cd "$kwork/mk" && for d in run/* ro/*; do [ -e "$d" ] && echo "$d"; done)"
kmade=$(kmake TMPDIR=rel CDPATH="$kwork/mk/b" -- dev-loop-identity)
kdir=${kmade%%$'\n'*}
case $kdir in "$kmk/rel/dev-loop-identity."??????) [ -d "$kdir" ] && [ "${kmade#*$'\n'}" = rc=0 ] ;; *) false ;; esac &&
  pass "work dirs: a relative TMPDIR with CDPATH exported gets an absolute work dir in the local dir" ||
  fail "work dirs: dl_make_work_dir with a relative TMPDIR and CDPATH: $kmade"
expect "work dirs: nothing is made in the CDPATH dir" "" "$(cd "$kwork/mk/b/rel" && for d in *; do [ -e "$d" ] && echo "$d"; done)"
# kguard: 1 while both suites keep their work dir guard; the nested suite runs below need it.
kguard=1
for ksuite_name in smoke identity; do
  if awk -v p="dev-loop-$ksuite_name" '/^dl_tmpdir_absolute$/ { a = NR }
    index($0, "work=$(dl_make_work_dir " p ") || { echo \"cannot make a work dir\" >&2; exit 1; }") == 1 { if (a) ok = 1 }
    /^work=[$][(]mktemp/ { bad = 1 } END { exit !(ok && !bad) }' "$plugin/tests/$ksuite_name.sh"; then
    pass "work dirs: $ksuite_name.sh makes TMPDIR absolute, then its work dir through dl_make_work_dir, or stops"
  else
    fail "work dirs: $ksuite_name.sh does not make its work dir through dl_make_work_dir with the guard"
    kguard=0
  fi
done
grep -q 'dl_suite_end identity "\$work" "\$passed" "\$failed"' "$plugin/tests/identity.sh" &&
  pass "work dirs: identity.sh ends through dl_suite_end" || fail "work dirs: identity.sh does not end through dl_suite_end"

# kexisting FILE: the dirs listed in FILE (one per line) that still exist.
kexisting() { while IFS= read -r d; do [ -d "$d" ] && echo "$d"; done <"$1"; }

# The nested suite runs only run when the guard checks above are green: a suite without its guard is never run.
if [ "$kguard" = 1 ]; then
  # A whole suite run (section 27, by name) in its own TMPDIR: green removes its dir, red and DEV_LOOP_KEEP_WORK=1 keep it.
  # ksuite NAME [VAR=VALUE...]: run tests/smoke.sh --section 'Forced failure' with TMPDIR=$kwork/NAME; sets kout and
  # kleft (the dev-loop-smoke.* dirs left in it).
  ksuite() {
    local dir="$kwork/$1"
    shift
    mkdir -p "$dir"
    kout=$(env TMPDIR="$dir" DEV_LOOP_SMOKE_FORCE_FAIL= DEV_LOOP_KEEP_WORK= "$@" "$plugin/tests/smoke.sh" --section 'Forced failure' 2>&1 | tail -n 1)
    kleft=$(cd "$dir" && for d in dev-loop-smoke.*; do [ -d "$d" ] && echo "$d"; done)
  }
  ksuite green
  expect "work dirs: a green suite says its work dir is removed" "smoke: 1 passed, 0 failed (work dir removed)" "$kout"
  expect "work dirs: a green suite leaves no dev-loop-smoke.* dir" "" "$kleft"
  ksuite red DEV_LOOP_SMOKE_FORCE_FAIL=1
  [ -n "$kleft" ] && [ -d "$kwork/red/$kleft" ] && pass "work dirs: a red suite keeps its work dir" || fail "work dirs: a red suite removed its dir"
  expect "work dirs: a red suite names its work dir" "smoke: 0 passed, 1 failed (work dir $kwork/red/$kleft)" "$kout"
  ksuite keep DEV_LOOP_KEEP_WORK=1
  [ -n "$kleft" ] && pass "work dirs: DEV_LOOP_KEEP_WORK=1 keeps a green suite's dir" || fail "work dirs: DEV_LOOP_KEEP_WORK=1 did not keep it"
  expect "work dirs: DEV_LOOP_KEEP_WORK=1 names the dir" "smoke: 1 passed, 0 failed (work dir $kwork/keep/$kleft)" "$kout"
  # A relative TMPDIR (#86): the suite makes it absolute before mktemp, so a green run still removes its dir.
  mkdir -p "$kwork/relrun/rel"
  kout=$(cd "$kwork/relrun" && env TMPDIR=rel DEV_LOOP_SMOKE_FORCE_FAIL= DEV_LOOP_KEEP_WORK= "$plugin/tests/smoke.sh" \
    --section 'Forced failure' 2>&1)
  expect "work dirs: a relative TMPDIR names an absolute work dir" "started smoke (work dir $(cd -P "$kwork/relrun/rel" && pwd -P)/dev-loop-smoke." \
    "$(printf '%s\n' "$kout" | head -n 1 | sed 's/dev-loop-smoke\.[A-Za-z0-9]*)$/dev-loop-smoke./')"
  expect "work dirs: a relative TMPDIR's green suite says its work dir is removed" "smoke: 1 passed, 0 failed (work dir removed)" \
    "$(printf '%s\n' "$kout" | tail -n 1)"
  expect "work dirs: a relative TMPDIR's green suite leaves no dir" "" "$(cd "$kwork/relrun/rel" && for d in *; do [ -e "$d" ] && echo "$d"; done)"
  # CDPATH exported, with a dir of the same name in it, and a TMPDIR that looks like an option (#86).
  mkdir -p "$kwork/cdp/a/rel" "$kwork/cdp/b/rel" "$kwork/cdp/a/-x"
  # kabs VAR=VALUE...: from $kwork/cdp/a with these variables exported, print [TMPDIR] after dl_tmpdir_absolute
  # and [dl_tmp_dir].
  kabs() {
    (cd "$kwork/cdp/a" && env "$@" bash -c '. "$1" && dl_tmpdir_absolute && printf "[%s] [%s]\n" "$TMPDIR" "$(dl_tmp_dir)"' _ \
      "$plugin/scripts/lib/workdirs.sh")
  }
  kcdp=$(cd -P "$kwork/cdp/a" && pwd -P)
  expect "work dirs: a relative TMPDIR ignores an exported CDPATH" "[$kcdp/rel] [$kcdp/rel]" "$(kabs TMPDIR=rel CDPATH="$kwork/cdp/b")"
  expect "work dirs: dl_tmp_dir ignores an exported CDPATH" "[rel] [$kcdp/rel]" \
    "$(cd "$kwork/cdp/a" && TMPDIR=rel CDPATH="$kwork/cdp/b" bash -c '. "$1" && printf "[%s] [%s]\n" "$TMPDIR" "$(dl_tmp_dir)"' _ \
      "$plugin/scripts/lib/workdirs.sh")"
  expect "work dirs: a TMPDIR like -x is a dir, not an option" "[$kcdp/-x] [$kcdp/-x]" "$(kabs TMPDIR=-x)"
  kout=$(cd "$kwork/cdp/a" && env TMPDIR=rel CDPATH="$kwork/cdp/b" DEV_LOOP_SMOKE_FORCE_FAIL= DEV_LOOP_KEEP_WORK= \
    "$plugin/tests/smoke.sh" --section 'Forced failure' 2>&1 | tail -n 1)
  expect "work dirs: a suite with CDPATH exported is green and removes its dir" "smoke: 1 passed, 0 failed (work dir removed)" "$kout"
  expect "work dirs: the CDPATH suite leaves nothing in either rel" "" "$(cd "$kwork/cdp" && for d in a/rel/* b/rel/*; do [ -e "$d" ] && echo "$d"; done)"
else
  fail "work dirs: SKIP the nested suite runs: a suite does not make its work dir through dl_make_work_dir with the guard"
fi

# The gate: a red check that names its work dir, three times; then a green one.
gtmp="$kwork/gtmp"
mkdir -p "$gtmp" "$kwork/gout/dev-loop-smoke.out123"
mkdir "$gtmp/dev-loop-smoke.decoy1" "$gtmp/dev-loop-identity.decoy1"
echo keep >"$gtmp/other.txt"
ln -s "$kwork/target" "$gtmp/dev-loop-smoke.link12"
git init -q --bare "$kwork/origin.git"
git clone -q "$kwork/origin.git" "$kwork/project" 2>/dev/null
cd "$kwork/project" || exit 1
printf '{"base_branch": "main", "checks": ["true"]}\n' >.dev-loop.json
echo one >src.txt
git add . && git commit -q -m "chore: start" && git push -q -u origin main
git checkout -q -b feat/80-dirs
echo two >>src.txt && git commit -q -am "feat: dirs (Refs #80)" && git push -q -u origin feat/80-dirs
# kgate COMMAND: gate feat/80-dirs with one check running COMMAND (a JSON string), TMPDIR=$gtmp; sets out and rc.
# KSETTLE (in the environment) sets DEV_LOOP_WORK_DIR_SETTLE_MINUTES, default 0 (no settle window).
kgate() {
  kgate_with '"checks": [{"name": "suites", "heavy": false, "command": '"$1"'}]'
}
# kgate_with JSON_MEMBERS: gate feat/80-dirs with these config members, TMPDIR=$gtmp; sets out and rc.
kgate_with() {
  printf '{"base_branch": "main", %s}\n' "$1" >"$kwork/gate.json"
  out=$(TMPDIR="$gtmp" DEV_LOOP_HOME="$kwork/home" DEV_LOOP_LOCK_DIR="$kwork/locks" DEV_LOOP_CONFIG="$kwork/gate.json" \
    DEV_LOOP_WORK_DIR_SETTLE_MINUTES="${KSETTLE:-0}" KWORK="$kwork" "$plugin/scripts/gate-train.sh" feat/80-dirs 2>&1)
  rc=$?
}
kred='"s=$(mktemp -d \"$TMPDIR/dev-loop-smoke.XXXXXX\"); i=$(mktemp -d \"$TMPDIR/dev-loop-identity.XXXXXX\"); echo \"smoke: 0 passed, 1 failed (work dir $s)\"; echo \"identity: 0 passed, 1 failed (work dir $i)\"; echo $s >>\"$KWORK/smoke.made\"; echo $i >>\"$KWORK/identity.made\"; exit 1"'
kgate '"echo \"smoke: 0 passed, 1 failed (work dir $KWORK/gout/dev-loop-smoke.out123)\"; echo \"smoke: (work dir $TMPDIR/dev-loop-smoke.link12)\"; exit 1"'
kgate "$kred"
kgate "$kred"
kgate "$kred"
expect "work dirs: the red gate is red" "1 TRAIN RED" "$rc $(echo "$out" | tail -1)"
expect "work dirs: the gate keeps only the newest red smoke dir" "$(tail -n 1 "$kwork/smoke.made")" \
  "$(kexisting "$kwork/smoke.made")"
expect "work dirs: the gate keeps only the newest red identity dir" "$(tail -n 1 "$kwork/identity.made")" \
  "$(kexisting "$kwork/identity.made")"
[ -d "$gtmp/dev-loop-smoke.decoy1" ] && [ -d "$gtmp/dev-loop-identity.decoy1" ] && [ -f "$gtmp/other.txt" ] &&
  pass "work dirs: the gate leaves dirs its logs never named and other files alone" || fail "work dirs: the gate removed a decoy"
[ -d "$kwork/gout/dev-loop-smoke.out123" ] && pass "work dirs: the gate leaves a named dir outside TMPDIR alone" ||
  fail "work dirs: the gate removed a dir outside TMPDIR"
[ -L "$gtmp/dev-loop-smoke.link12" ] && [ -f "$kwork/target/file" ] && pass "work dirs: the gate leaves a named symlink alone" ||
  fail "work dirs: the gate removed a symlink or its target"
kgate '"echo \"smoke: 3 passed, 0 failed (work dir removed)\""'
expect "work dirs: a green gate keeps the newest red dir" "0 $(tail -n 1 "$kwork/smoke.made")" \
  "$rc $(kexisting "$kwork/smoke.made")"
# A run that dies before its summary (a crash, a signal, a stall) is recorded from its start line; a green run
# that removed its own dir drops out of the record.
kgate '"s=$(mktemp -d \"$TMPDIR/dev-loop-smoke.XXXXXX\"); echo \"started smoke (work dir $s)\"; echo $s >>\"$KWORK/smoke.made\"; kill -9 $$"'
expect "work dirs: the gate keeps a crashed run's dir, named only by its start line, as the newest" \
  "1 $(tail -n 1 "$kwork/smoke.made")" "$rc $(kexisting "$kwork/smoke.made")"
kgate '"s=$(mktemp -d \"$TMPDIR/dev-loop-smoke.XXXXXX\"); echo \"started smoke (work dir $s)\"; rmdir \"$s\"; echo \"smoke: 1 passed, 0 failed (work dir removed)\""'
expect "work dirs: a green run's own removed dir drops out, the newest red one stays" \
  "0 $(tail -n 1 "$kwork/smoke.made")" "$rc $(kexisting "$kwork/smoke.made")"
grep -c '/dev-loop-smoke\.[^/]*$' "$kwork/home/project/gate-work-dirs.txt" | grep -qx 1 &&
  pass "work dirs: the record holds only the kept smoke dir" || fail "work dirs: record: $(cat "$kwork/home/project/gate-work-dirs.txt")"
[ -z "$(find "$kwork/home/project" -name 'gate-work-dirs.txt.tmp.*')" ] && pass "work dirs: no temporary record file is left" ||
  fail "work dirs: a gate-work-dirs.txt.tmp.* file is left"
rm -rf "$gtmp"/dev-loop-smoke.?????? "$gtmp"/dev-loop-identity.??????
kgate '"true"'
expect "work dirs: the record forgets dirs that are gone" "" "$(cat "$kwork/home/project/gate-work-dirs.txt" 2>/dev/null)"

# A skipped stage's log is left over from an earlier run: the dir it names must not cost this run's red dir.
mkdir "$gtmp/dev-loop-smoke.stale1"
printf 'smoke: 0 passed, 1 failed (work dir %s)\n' "$gtmp/dev-loop-smoke.stale1" >"$kwork/home/project/logs/train-two.log"
kgate_with '"fail_fast": true, "checks": [
  {"name": "one", "heavy": false, "command": "s=$(mktemp -d \"$TMPDIR/dev-loop-smoke.XXXXXX\"); echo \"started smoke (work dir $s)\"; echo $s >>\"$KWORK/smoke.made\"; exit 1"},
  {"name": "two", "heavy": false, "command": "true"}]'
expect "work dirs: a skipped stage's stale log does not cost this run's red dir" \
  "1 $(tail -n 1 "$kwork/smoke.made")" "$rc $(kexisting "$kwork/smoke.made")"
[ -d "$gtmp/dev-loop-smoke.stale1" ] && ! grep -qF stale1 "$kwork/home/project/gate-work-dirs.txt" &&
  pass "work dirs: the dir named only by a skipped stage's log is neither recorded nor removed" ||
  fail "work dirs: the skipped stage's dir was recorded or removed"
rmdir "$gtmp/dev-loop-smoke.stale1"

# The settle window (default 10 minutes): an older recorded dir that changed lately is kept for a later run.
KSETTLE=10 kgate "$kred"
expect "work dirs: a recorded dir that changed within the settle window is kept" 2 "$(kexisting "$kwork/smoke.made" | wc -l | tr -d ' ')"
kgate "$kred"
expect "work dirs: without the window the older dirs go on the next run" "$(tail -n 1 "$kwork/smoke.made")" "$(kexisting "$kwork/smoke.made")"

# This project's summary pattern shows the suites' results and Validation, not the start lines.
kgate_with '"checks": [{"name": "check", "heavy": false, "summary": "Validation (passed|failed)|^(smoke|identity): ",
  "command": "echo Validation passed; echo \"started smoke (work dir $TMPDIR/dev-loop-smoke.gone01)\"; echo \"smoke: 3 passed, 0 failed (work dir removed)\"; echo \"started identity (work dir $TMPDIR/dev-loop-identity.gone01)\"; echo \"identity: 2 passed, 0 failed (work dir removed)\""}]'
expect "work dirs: the gate summary shows Validation, smoke and identity, not the start lines" \
  "0|Validation passed|smoke: 3 passed, 0 failed (work dir removed)|identity: 2 passed, 0 failed (work dir removed)|TRAIN GREEN" \
  "$rc|$(echo "$out" | grep -E 'Validation|^(smoke|identity): |^started |^TRAIN' | paste -sd'|' -)"
rm -rf "$gtmp"/dev-loop-smoke.?????? "$gtmp"/dev-loop-identity.??????

# 27c. doctor's TMPDIR check (#80): free space and inodes of TMPDIR's filesystem (df -P, df -i), a note
# under 10% free, MISSING under 2%, with the count of leftover test work dirs; no inode part where df -i fails.
dwork="$work/doctor-tmp"
dtmp="$dwork/tmp"
mkdir -p "$dtmp/dev-loop-smoke.aaaaaa" "$dtmp/dev-loop-identity.bbbbbb" "$dtmp/dev-loop-smoke.cccccc" "$dwork/fakedf"
cat >"$dwork/fakedf/df" <<'DF'
#!/usr/bin/env bash
case " $* " in
  *" -i "*)
    [ -n "${FAKE_DF_INODES:-}" ] || exit 1
    echo "Filesystem      Inodes  IUsed  IFree IUse% Mounted on"
    echo "tmpfs          ${FAKE_DF_INODES} /tmp" ;;
  *)
    echo "Filesystem     1024-blocks    Used Available Capacity Mounted on"
    echo "${FAKE_DF_FS:-tmpfs}          ${FAKE_DF_SPACE} /tmp" ;;
esac
DF
chmod +x "$dwork/fakedf/df"
# kdoctor SPACE INODES: doctor.sh's TMPDIR line with fake df fields (total used free use%); INODES empty: no df -i.
# KTMP and FAKE_DF_FS (in the environment) override TMPDIR and the filesystem name; also prints awk errors.
kdoctor() {
  (cd "$dwork" && PATH="$dwork/fakedf:$PATH" TMPDIR="${KTMP:-$dtmp}" FAKE_DF_SPACE="$1" FAKE_DF_INODES="$2" \
    "$plugin/scripts/doctor.sh" 2>&1 | grep -E 'TMPDIR|awk|division')
}
expect "doctor tmp: plenty of space and inodes is ok, with the leftover count" \
  "ok      TMPDIR $dtmp: 80% space free, 90% inodes free; 3 leftover test work dirs (dev-loop-smoke.*, dev-loop-identity.*)" \
  "$(kdoctor "1000 200 800 20%" "1000 100 900 10%")"
expect "doctor tmp: under 10% free inodes is a note" \
  "note    TMPDIR $dtmp: 80% space free, 5% inodes free; 3 leftover test work dirs (dev-loop-smoke.*, dev-loop-identity.*)" \
  "$(kdoctor "1000 200 800 20%" "1000 950 50 95%")"
expect "doctor tmp: under 2% free space is MISSING" \
  "MISSING TMPDIR $dtmp: 1% space free, 90% inodes free; 3 leftover test work dirs (dev-loop-smoke.*, dev-loop-identity.*)" \
  "$(kdoctor "1000 990 10 99%" "1000 100 900 10%")"
expect "doctor tmp: without df -i the inode part is left out quietly" \
  "note    TMPDIR $dtmp: 5% space free; 3 leftover test work dirs (dev-loop-smoke.*, dev-loop-identity.*)" \
  "$(kdoctor "1000 950 50 95%" "")"
rm -rf "$dtmp"/dev-loop-*
expect "doctor tmp: no leftovers, no count" "ok      TMPDIR $dtmp: 80% space free" "$(kdoctor "1000 200 800 20%" "")"
expect "doctor tmp: a filesystem without inode counts (0) leaves the inode part out" "ok      TMPDIR $dtmp: 80% space free" \
  "$(kdoctor "1000 200 800 20%" "0 0 0 -")"
expect "doctor tmp: a filesystem name with spaces is read from the end of the line" "ok      TMPDIR $dtmp: 80% space free" \
  "$(FAKE_DF_FS="map auto home" kdoctor "1000 200 800 20%" "")"
expect "doctor tmp: a filesystem with no blocks (macOS map auto_home) is skipped without an error" "" \
  "$(FAKE_DF_FS="map auto_home" kdoctor "0 0 0 100%" "")"
expect "doctor tmp: TMPDIR=/ is checked as /" "ok      TMPDIR /: 80% space free" "$(KTMP=/ kdoctor "1000 200 800 20%" "")"
cd "$work/project" || exit 1
# 29. Kept worktrees (#83): cleanup.sh lists the worktrees of merged branches that merge-train kept for
# their changes (a dry run changes nothing); --apply --include worktrees archives each one's patch, staged
# patch and untracked files first, checks the archive and the worktree again, and then removes it. Never an
# unmerged branch's, a locked one, the main checkout, the gate worktree (also through a symlink), one
# holding another worktree, ignored files that are not build output, skip-worktree files or unreadable
# folders, one changed in the last 10 minutes, or one that changed during the run.
kwork="$work/kwt"
git init -q --bare "$kwork/origin.git"
git clone -q "$kwork/origin.git" "$kwork/project" 2>/dev/null
cd "$kwork/project" || exit 1
printf '{"base_branch": "main", "checks": ["true"]}\n' >.dev-loop.json
printf 'one\n' >src.txt && printf 'a\000bin' >logo.bin
git add . && git commit -q -m "chore: start" && git push -q -u origin main
khome="$kwork/home"
# kenv COMMAND...: run COMMAND in the project with the section's own state; KSETTLE (default 0) is the
# settle window in minutes (0: no time check, since a test cannot backdate a file's ctime).
kenv() {
  (cd "$kwork/project" && DEV_LOOP_HOME="$khome" FAKE_GH_DIR="$kwork/gh" \
    DEV_LOOP_WORKTREE_SETTLE_MINUTES="${KSETTLE:-0}" "$@" 2>&1)
}
# kbranch NAME [merged]: a pushed branch with one commit; "merged" records its tip in the merge ledger.
kbranch() {
  git -C "$kwork/project" checkout -q -B "$1" origin/main && echo "$1" >"$kwork/project/k-${1##*/}.txt" &&
    git -C "$kwork/project" add . && git -C "$kwork/project" commit -q -m "feat: $1" &&
    git -C "$kwork/project" push -q -u origin "$1" && git -C "$kwork/project" checkout -q main
  [ "${2:-}" != merged ] || {
    mkdir -p "$khome/project"
    printf '{"branch":"%s","source_head":"%s","head":"%s"}\n' "$1" "$(git -C "$kwork/project" rev-parse "$1")" \
      "$(git -C "$kwork/project" rev-parse "$1")" >>"$khome/project/merged.jsonl"
  }
}
# kold DIR: backdate the mtime of every file of DIR (their ctime stays now).
kold() { find "$1" -exec touch -t 202001010000 {} +; }
# kwt NAME PATH: a worktree of NAME at PATH with an untracked file, a staged change and unstaged text and
# binary changes.
kwt() {
  git -C "$kwork/project" worktree add -q "$2" "$1" && echo "scratch ${1##*/}" >"$2/scratch.txt" &&
    printf 'b\000changed' >"$2/logo.bin" && echo more >>"$2/src.txt" && git -C "$2" add src.txt &&
    echo unstaged >>"$2/src.txt"
}
kexclude() { printf '%s\n' "$1" >>"$(git -C "$kwork/project" rev-parse --git-common-dir)/info/exclude"; }
# kledger NAME: record the tip of NAME in the merge ledger.
kledger() {
  mkdir -p "$khome/project" &&
    printf '{"branch":"%s","source_head":"%s","head":"%s"}\n' "$1" "$(git -C "$kwork/project" rev-parse "$1")" \
      "$(git -C "$kwork/project" rev-parse "$1")" >>"$khome/project/merged.jsonl"
}
kbranch feat/1-untracked merged && kwt feat/1-untracked "$kwork/wt1"
kbranch feat/2-unmerged && kwt feat/2-unmerged "$kwork/wt2"
kbranch feat/3-locked merged && kwt feat/3-locked "$kwork/wt3" && git -C "$kwork/project" worktree lock "$kwork/wt3"
kbranch feat/5-gate merged && kwt feat/5-gate "$kwork/project-gate"
kbranch feat/6-env merged && kwt feat/6-env "$kwork/wt6" && kexclude .env && echo SECRET=x >"$kwork/wt6/.env"
kbranch feat/7-spaced merged && kwt feat/7-spaced "$kwork/wt with spaces"
kbranch feat/8-recent merged && kwt feat/8-recent "$kwork/wt8"
# A fresh branch at the base (no commits of its own) is "merged" by containment only: an agent's new work.
git -C "$kwork/project" branch -q feat/9-fresh origin/main && kwt feat/9-fresh "$kwork/wt9"
# The gate under a worktrees_dir, reached through a symlink (dl_gate_dir names the link, git the real path).
kbranch feat/10-gate merged && mkdir -p "$kwork/realwt" && ln -s "$kwork/realwt" "$kwork/wtlink" &&
  kwt feat/10-gate "$kwork/realwt/gate"
printf '{"base_branch": "main", "checks": ["true"], "worktrees_dir": "../wtlink"}\n' >"$kwork/link.json"
printf '{"base_branch": "main", "checks": ["true"], "worktrees_dir": "../realwt"}\n' >"$kwork/real.json"
# A merged worktree holding an unmerged one in its ignored dist/ folder (build output by name).
kbranch feat/11-outer merged && kwt feat/11-outer "$kwork/wt11" && kexclude dist/ && mkdir -p "$kwork/wt11/dist" &&
  kbranch feat/12-inner && git -C "$kwork/project" worktree add -q "$kwork/wt11/dist/inner" feat/12-inner &&
  echo work >"$kwork/wt11/dist/inner/work.txt"
# Local changes hidden by skip-worktree; an unreadable folder.
kbranch feat/13-skip merged && kwt feat/13-skip "$kwork/wt13" && git -C "$kwork/wt13" update-index --skip-worktree k-13-skip.txt &&
  echo hidden >>"$kwork/wt13/k-13-skip.txt"
kbranch feat/14-unreadable merged && kwt feat/14-unreadable "$kwork/wt14" && mkdir -p "$kwork/wt14/locked-away" &&
  echo x >"$kwork/wt14/locked-away/f.txt" && chmod 000 "$kwork/wt14/locked-away"
# Two branch names that map to one archive name.
kbranch feat/30/a merged && kwt feat/30/a "$kwork/wt30a"
kbranch feat/30_a merged && kwt feat/30_a "$kwork/wt30b"
# A submodule with a local commit and an uncommitted change (its git dir belongs to the worktree).
git init -q --bare "$kwork/subrepo.git" && git clone -q "$kwork/subrepo.git" "$kwork/subsrc" 2>/dev/null &&
  echo s >"$kwork/subsrc/s.txt" && git -C "$kwork/subsrc" add . && git -C "$kwork/subsrc" commit -q -m sub &&
  git -C "$kwork/subsrc" push -q origin HEAD:main
git -C "$kwork/project" worktree add -q -b feat/40-sub "$kwork/wt40" origin/main &&
  git -C "$kwork/wt40" -c protocol.file.allow=always submodule add -q "$kwork/subrepo.git" sub >/dev/null 2>&1 &&
  git -C "$kwork/wt40" commit -q -m "feat: sub" && git -C "$kwork/wt40" push -q -u origin feat/40-sub && kledger feat/40-sub &&
  echo edit >>"$kwork/wt40/sub/s.txt" && git -C "$kwork/wt40/sub" commit -q -am "local" && echo dirty >>"$kwork/wt40/sub/s.txt"
ksublocal=$(git -C "$kwork/wt40/sub" rev-parse HEAD)
# Per-worktree refs (refs/worktree/*, refs/bisect/*) live in the worktree's git dir.
kbranch feat/24-wtref merged && kwt feat/24-wtref "$kwork/wt24" && git -C "$kwork/wt24" update-ref refs/worktree/mark HEAD
kbranch feat/25-bisect merged && kwt feat/25-bisect "$kwork/wt25" && git -C "$kwork/wt25" update-ref refs/bisect/bad HEAD
# A branch merged with a merge commit: the base contains its tip, so the bundle does not hold it.
kbranch feat/41-mergecommit merged && kwt feat/41-mergecommit "$kwork/wt41"
ktip41=$(git -C "$kwork/project" rev-parse feat/41-mergecommit)
kmerge=$(git -C "$kwork/project" commit-tree "$(git -C "$kwork/project" rev-parse "$ktip41^{tree}")" -p origin/main -p "$ktip41" \
  -m "Merge feat/41-mergecommit") && git -C "$kwork/project" push -q origin "$kmerge:refs/heads/main" &&
  git -C "$kwork/project" fetch -q origin
# The main checkout has a merged branch checked out, with an untracked file.
kbranch feat/4-main merged && git -C "$kwork/project" checkout -q feat/4-main && echo mine >"$kwork/project/mine.txt"
kold "$kwork/wt1"
# kindex WORKTREE: the checksum of the worktree's index file.
kindex() { cksum <"$(cd "$1" && cd "$(dirname "$(git rev-parse --git-path index)")" && pwd)/index"; }
kindex1=$(kindex "$kwork/wt1")

# The settle window: an old mtime does not hide a fresh ctime; a fresh file keeps its worktree.
out=$(KSETTLE=10 kenv "$plugin/scripts/cleanup.sh")
kline() { printf '%s\n' "$out" | grep -F -- "$1" | head -n 1; }
case "$(kline "$kwork/wt1 ")" in keep*"last 10 minutes"*) pass "kwt: a backdated mtime with a fresh ctime keeps its worktree" ;;
  *) fail "kwt: wt1 under the settle window: $out" ;; esac
case "$(kline "$kwork/wt8 ")" in keep*"last 10 minutes"*) pass "kwt: a worktree changed in the last 10 minutes is kept" ;;
  *) fail "kwt: wt8: $out" ;; esac

out=$(kenv "$plugin/scripts/cleanup.sh")
case "$(kline "$kwork/wt1 ")" in
  remove*feat/1-untracked*"2 modified, 1 untracked: "*scratch.txt*) pass "kwt: the dry run lists a merged worktree with its changes and file names, to remove" ;;
  *) fail "kwt: wt1 not listed for removal: $out" ;;
esac
[ -f "$kwork/wt1/scratch.txt" ] && [ -n "$(git -C "$kwork/project" branch --list feat/1-untracked)" ] &&
  [ ! -d "$khome/project/archive" ] && pass "kwt: the dry run changes nothing and archives nothing" || fail "kwt: the dry run changed something"
expect "kwt: an unmerged branch's worktree is not listed" "" "$(kline "$kwork/wt2 ")"
expect "kwt: a fresh branch the base contains (no ledger, no PR) is not listed" "" "$(kline "$kwork/wt9")"
case "$(kline "$kwork/wt3 ")" in keep*locked*) pass "kwt: a locked worktree is kept" ;; *) fail "kwt: wt3: $out" ;; esac
case "$(kline "$kwork/project-gate ")" in keep*"the gate worktree"*) pass "kwt: the gate worktree is kept" ;; *) fail "kwt: gate: $out" ;; esac
case "$(kline "$kwork/project ")" in keep*"the main checkout"*) pass "kwt: the main checkout is kept" ;; *) fail "kwt: main: $out" ;; esac
case "$(kline "$kwork/wt6 ")" in keep*"not build output (.env)"*) pass "kwt: a worktree with an ignored .env is kept" ;; *) fail "kwt: wt6: $out" ;; esac
case "$(kline "$kwork/wt with spaces ")" in remove*feat/7-spaced*) pass "kwt: a worktree path with spaces is listed" ;; *) fail "kwt: spaces: $out" ;; esac
case "$(kline "$kwork/wt11 ")" in keep*"another worktree"*) pass "kwt: a worktree holding another worktree is kept" ;; *) fail "kwt: wt11: $out" ;; esac
case "$(kline "$kwork/wt13 ")" in keep*skip-worktree*) pass "kwt: a worktree with skip-worktree files is kept" ;; *) fail "kwt: wt13: $out" ;; esac
expect "kwt: the dry runs leave a worktree's index alone (no optional locks)" "$kindex1" "$(kindex "$kwork/wt1")"
case "$(kline "$kwork/wt40 ")" in keep*"has submodules"*) pass "kwt: a worktree with a submodule is kept" ;; *) fail "kwt: wt40: $out" ;; esac
case "$(kline "$kwork/wt24 ")" in keep*"per-worktree refs"*) pass "kwt: a worktree with refs/worktree refs is kept" ;; *) fail "kwt: wt24: $out" ;; esac
case "$(kline "$kwork/wt25 ")" in keep*"per-worktree refs"*) pass "kwt: a worktree in a bisect is kept" ;; *) fail "kwt: wt25: $out" ;; esac
case "$(kline "$kwork/wt14 ")" in keep*"could not be read"*) pass "kwt: a worktree with an unreadable folder is kept" ;; *) fail "kwt: wt14: $out" ;; esac
for kcfg in real link; do
  out=$(kenv env DEV_LOOP_CONFIG="$kwork/$kcfg.json" "$plugin/scripts/cleanup.sh")
  case "$(kline "$kwork/realwt/gate ")" in keep*"the gate worktree"*) pass "kwt: the worktrees_dir gate is kept ($kcfg path)" ;;
    *) fail "kwt: worktrees_dir gate ($kcfg): $out" ;; esac
done
git -C "$kwork/project" worktree remove --force "$kwork/realwt/gate"

out=$(kenv "$plugin/scripts/cleanup.sh" --apply)
[ -d "$kwork/wt1" ] && [ -n "$(git -C "$kwork/project" branch --list feat/1-untracked)" ] &&
  pass "kwt: --apply without --include worktrees removes no worktree" || fail "kwt: --apply removed wt1: $out"

# The user's diff config must not change the patch.
git -C "$kwork/project" config diff.noprefix true && git -C "$kwork/project" config color.diff always
out=$(kenv "$plugin/scripts/cleanup.sh" --apply --include worktrees)
git -C "$kwork/project" config --unset diff.noprefix && git -C "$kwork/project" config --unset color.diff
archive=$(printf '%s\n' "$out" | sed -n 's/^archived worktree .* to //p' | head -n 1)
[ ! -d "$kwork/wt1" ] && [ ! -d "$kwork/wt with spaces" ] && pass "kwt: --apply --include worktrees removes the merged worktrees" ||
  fail "kwt: not removed: $out"
expect "kwt: their branches are deleted at the merged tip" "" \
  "$(git -C "$kwork/project" branch --list --format='%(refname:short)' feat/1-untracked feat/7-spaced)"
k1=$(dirname "$archive")/feat_1-untracked
if [ -f "$k1/changes.patch" ] && [ -f "$k1/staged.patch" ] && [ -f "$k1/untracked.tar" ] && [ -f "$k1/manifest.txt" ]; then
  pass "kwt: the archive holds the patches, the untracked files and a manifest"
else
  fail "kwt: archive incomplete ($archive): $out"
fi
expect "kwt: the archived tar holds the untracked file" "scratch.txt" "$(tar -tf "$k1/untracked.tar" 2>/dev/null)"
grep -q '^GIT binary patch' "$k1/changes.patch" && grep -q '^+unstaged' "$k1/changes.patch" &&
  grep -q '^diff --git a/src.txt b/src.txt' "$k1/changes.patch" && ! grep -q $'\033' "$k1/changes.patch" &&
  pass "kwt: the patch holds the binary and the text change, plain, whatever diff.noprefix and color.diff say" ||
  fail "kwt: patch: $(head -n 5 "$k1/changes.patch")"
grep -q '^+more' "$k1/staged.patch" && ! grep -q '^+unstaged' "$k1/staged.patch" &&
  pass "kwt: the staged patch holds the index's change only" || fail "kwt: staged patch: $(cat "$k1/staged.patch")"
grep -qF "feat/1-untracked" "$k1/manifest.txt" && grep -qF "scratch.txt" "$k1/manifest.txt" &&
  pass "kwt: the manifest names the branch and the untracked files" || fail "kwt: manifest: $(cat "$k1/manifest.txt" 2>&1)"
# Restore: a worktree at the archived tip (from the bundle), the index, the changes and the files back.
bundle=$(printf '%s\n' "$out" | sed -n 's/^archived [0-9]* tips to //p')
git -C "$kwork/project" fetch -q "$bundle" refs/heads/feat/1-untracked:refs/heads/restored1 &&
  git -C "$kwork/project" worktree add -q "$kwork/restored1" restored1 &&
  git -C "$kwork/restored1" apply --cached "$k1/staged.patch" &&
  git -C "$kwork/restored1" apply --binary "$k1/changes.patch" && tar -xf "$k1/untracked.tar" -C "$kwork/restored1" &&
  expect "kwt: the archive restores the index, the changes and the files" "more unstaged scratch 1-untracked" \
    "$(git -C "$kwork/restored1" show :src.txt | tail -n 1) $(tail -n 1 "$kwork/restored1/src.txt") $(cat "$kwork/restored1/scratch.txt")" ||
  fail "kwt: restore failed: $out"
kd=$(dirname "$archive")
grep -qF "git fetch <bundle> refs/heads/feat/1-untracked:refs/heads/feat/1-untracked" "$k1/manifest.txt" &&
  grep -qF "the base does not contain $(sed -n 's/^tip: //p' "$k1/manifest.txt")" "$k1/manifest.txt" &&
  pass "kwt: a squash-merged worktree's manifest restores from the bundle" || fail "kwt: k1 restore line: $(cat "$k1/manifest.txt")"
grep -qF "restore: git worktree add <path> $ktip41" "$kd/feat_41-mergecommit/manifest.txt" &&
  grep -qF "the base contains $ktip41" "$kd/feat_41-mergecommit/manifest.txt" && ! grep -q "fetch <bundle>" "$kd/feat_41-mergecommit/manifest.txt" &&
  git -C "$kwork/project" worktree add -q --detach "$kwork/restored41" "$ktip41" &&
  pass "kwt: a merge-commit-merged worktree's manifest restores from the base's tip" ||
  fail "kwt: k41 restore line: $(cat "$kd/feat_41-mergecommit/manifest.txt" 2>&1)"
[ -f "$kwork/wt40/sub/s.txt" ] && [ "$(tail -n 1 "$kwork/wt40/sub/s.txt")" = dirty ] &&
  git -C "$kwork/wt40/sub" cat-file -e "$ksublocal^{commit}" 2>/dev/null &&
  pass "kwt: a submodule's local commit and uncommitted change survive" || fail "kwt: the submodule's work went"
expect "kwt: two branches with one archive name get an archive each" "scratch a|scratch 30_a" \
  "$(cat "$kd/feat_30_a/manifest.txt" "$kd/feat_30_a-2/manifest.txt" >/dev/null 2>&1 &&
    tar -xOf "$kd/feat_30_a/untracked.tar" scratch.txt | tr '\n' '|'; tar -xOf "$kd/feat_30_a-2/untracked.tar" scratch.txt)"
for d in wt2 wt3 project-gate wt6 wt9 wt11 wt13 wt14 wt24 wt25; do
  [ -f "$kwork/$d/scratch.txt" ] || fail "kwt: --include worktrees removed $d"
done
[ -f "$kwork/wt11/dist/inner/work.txt" ] && pass "kwt: the inner worktree's work stays" || fail "kwt: the inner worktree went"
[ -f "$kwork/project/mine.txt" ] && [ "$(git -C "$kwork/project" branch --show-current)" = feat/4-main ] &&
  pass "kwt: the kept worktrees, the gate and the main checkout are untouched" || fail "kwt: main checkout changed"
expect "kwt: the kept worktrees' branches stay" \
  "feat/11-outer feat/12-inner feat/13-skip feat/14-unreadable feat/2-unmerged feat/24-wtref feat/25-bisect feat/3-locked feat/4-main feat/40-sub feat/5-gate feat/6-env feat/9-fresh" \
  "$(git -C "$kwork/project" branch --list --format='%(refname:short)' 'feat/*' | LC_ALL=C sort | paste -sd' ' -)"

# Refusals during the run: a worktree that changes after it was archived (a tar that writes after archiving),
# a branch that moves after the listing (a find that commits on its second call), a file name the archive
# cannot hold (a newline), and an archive directory that cannot be written: each worktree and branch stay.
kbranch feat/20-late merged && kwt feat/20-late "$kwork/wt20"
kbranch feat/21-moved merged && kwt feat/21-moved "$kwork/wt21"
kbranch feat/22-newline merged && kwt feat/22-newline "$kwork/wt22" && echo x >"$kwork/wt22/$(printf 'a\nb')"
kbranch feat/23-aside merged && kwt feat/23-aside "$kwork/wt23"
mkdir -p "$kwork/shim"
cat >"$kwork/shim/tar" <<SHIM
#!/usr/bin/env bash
"$(type -P tar)" "\$@"; rc=\$?
case " \$* " in *" -cf "*) if [ "\$PWD" = "$kwork/wt20" ] && [ ! -f "$kwork/shim/tar.done" ]; then
  : >"$kwork/shim/tar.done"; echo late >>"$kwork/wt20/k-20-late.txt"; echo late >"$kwork/wt20/late.txt"; fi ;; esac
exit \$rc
SHIM
cat >"$kwork/shim/find" <<SHIM
#!/usr/bin/env bash
if [ "\$1" = "$kwork/wt21" ]; then
  n=\$(( \$(cat "$kwork/shim/find.n" 2>/dev/null || echo 0) + 1 )); echo "\$n" >"$kwork/shim/find.n"
  [ "\$n" != 2 ] || git -C "$kwork/wt21" commit -q --allow-empty -m "feat: more" >/dev/null 2>&1
fi
case "\$1" in "$kwork/wt23.removing-"*)
  [ -f "$kwork/shim/find23.done" ] || { : >"$kwork/shim/find23.done"; echo late >"\$1/late.txt"; } ;;
esac
exec "$(type -P find)" "\$@"
SHIM
chmod +x "$kwork/shim/tar" "$kwork/shim/find"
out=$(PATH="$kwork/shim:$PATH" kenv "$plugin/scripts/cleanup.sh" --apply --include worktrees)
echo "$out" | grep -qF "kept worktree $kwork/wt20: it changed while it was archived" && [ -f "$kwork/wt20/late.txt" ] &&
  [ -n "$(git -C "$kwork/project" branch --list feat/20-late)" ] &&
  pass "kwt: a worktree changed after its archive was taken is kept, with its branch" || fail "kwt: wt20: $out"
echo "$out" | grep -qF "kept worktree $kwork/wt21: it changed since the classification" && [ -d "$kwork/wt21" ] &&
  [ -n "$(git -C "$kwork/project" branch --list feat/21-moved)" ] &&
  pass "kwt: a branch that moved after the listing keeps its worktree and branch" || fail "kwt: wt21: $out"
echo "$out" | grep -qF "kept worktree $kwork/wt22: its archive could not be written or checked" && [ -d "$kwork/wt22" ] &&
  [ -n "$(git -C "$kwork/project" branch --list feat/22-newline)" ] &&
  pass "kwt: a worktree whose archive does not verify is kept, with its branch" || fail "kwt: wt22: $out"
echo "$out" | grep -qF "kept worktree $kwork/wt23: it changed after it was moved aside" && [ -f "$kwork/wt23/late.txt" ] &&
  [ -z "$(ls -d "$kwork/wt23.removing-"* 2>/dev/null)" ] && [ "$(git -C "$kwork/project" worktree list --porcelain | grep -c "^worktree $kwork/wt23$")" = 1 ] &&
  [ -n "$(git -C "$kwork/project" branch --list feat/23-aside)" ] &&
  pass "kwt: a worktree that changes after it was moved aside is moved back and kept" || fail "kwt: wt23: $out"
[ -z "$(find "$khome/project/archive" -name 'feat_2[0-3]-*' 2>/dev/null)" ] &&
  pass "kwt: a worktree kept during the run leaves no archive folder behind" ||
  fail "kwt: archive folders left: $(find "$khome/project/archive" -name 'feat_2[0-3]-*' 2>/dev/null)"
rm -rf "$kwork/wt22/$(printf 'a\nb')"
chmod 555 "$khome/project/archive"
out=$(kenv "$plugin/scripts/cleanup.sh" --apply --include worktrees)
chmod 755 "$khome/project/archive"
echo "$out" | grep -qF "kept worktree $kwork/wt22: its archive could not be written or checked" && [ -d "$kwork/wt22" ] &&
  [ -n "$(git -C "$kwork/project" branch --list feat/22-newline)" ] &&
  pass "kwt: an archive directory that cannot be written keeps the worktree and its branch" || fail "kwt: unwritable: $out"

# The settle window above 0 after the move: renaming the worktree sets its own folder's ctime to now, which
# must not count as a change. A find shim turns -mmin/-cmin into -newer/-cnewer against a file touched right
# after the setup (no sleep: a setup file is at most as new, never newer), so only a later change is recent;
# the move comes many git calls later. The test relies on find -newer being strict and on file times finer
# than one second: with 1-second timestamps (older macOS HFS+) the move can share settle.ref's second, look
# older than the window, and the test passes without exercising the move-aside check.
kbranch feat/50-settle merged && kwt feat/50-settle "$kwork/wt50"
: >"$kwork/settle.ref"
mkdir -p "$kwork/shim2"
cat >"$kwork/shim2/find" <<SHIM
#!/usr/bin/env bash
case "\$1" in "$kwork/wt50"*) ;; *) exec "$(type -P find)" "\$@" ;; esac
args=()
while [ \$# -gt 0 ]; do
  case "\$1" in
    -mmin) args+=(-newer "$kwork/settle.ref"); shift ;;
    -cmin) args+=(-cnewer "$kwork/settle.ref"); shift ;;
    *) args+=("\$1") ;;
  esac
  shift
done
exec "$(type -P find)" "\${args[@]}"
SHIM
chmod +x "$kwork/shim2/find"
out=$(PATH="$kwork/shim2:$PATH" KSETTLE=10 kenv "$plugin/scripts/cleanup.sh" --apply --include worktrees)
[ ! -d "$kwork/wt50" ] && [ -z "$(ls -d "$kwork/wt50.removing-"* 2>/dev/null)" ] &&
  [ -z "$(git -C "$kwork/project" branch --list feat/50-settle)" ] && ! echo "$out" | grep -qF "moved aside" &&
  [ -n "$(find "$khome/project/archive" -name feat_50-settle 2>/dev/null)" ] &&
  pass "kwt: with a settle window, the move aside does not count as a change: the worktree is removed" ||
  fail "kwt: wt50 under a settle window: $out"

# Two runs in the same second (a date shim) with a mkdir that also succeeds on a folder that exists, as a
# racing mkdir can (#164): the second run drops its own failed archive and writes its own bundle, and must
# not touch those of the first. Both branch names map to one archive name.
kbranch feat/70/a merged && kwt feat/70/a "$kwork/wt70a"
ktip70=$(git -C "$kwork/project" rev-parse feat/70/a)
mkdir -p "$kwork/shim4"
cat >"$kwork/shim4/date" <<SHIM
#!/usr/bin/env bash
[ "\$*" != "+%Y%m%d-%H%M%S" ] || { echo 20260101-000000; exit 0; }
exec "$(type -P date)" "\$@"
SHIM
cat >"$kwork/shim4/mkdir" <<SHIM
#!/usr/bin/env bash
if [ \$# = 1 ] && [ -d "\$1" ]; then exit 0; fi
exec "$(type -P mkdir)" "\$@"
SHIM
chmod +x "$kwork/shim4/date" "$kwork/shim4/mkdir"
out=$(PATH="$kwork/shim4:$PATH" kenv "$plugin/scripts/cleanup.sh" --apply --include worktrees)
kslot=$(printf '%s\n' "$out" | sed -n "s|^archived worktree $kwork/wt70a to ||p")
bundle=$(printf '%s\n' "$out" | sed -n 's/^archived [0-9]* tips to //p')
kreport=$(printf '%s\n' "$out" | sed -n 's/^report: //p')
kbranch feat/70_a merged && kwt feat/70_a "$kwork/wt70b" && echo x >"$kwork/wt70b/$(printf 'a\nb')"
kbranch feat/71-plain merged
out=$(PATH="$kwork/shim4:$PATH" kenv "$plugin/scripts/cleanup.sh" --apply --include worktrees)
echo "$out" | grep -qF "kept worktree $kwork/wt70b: its archive could not be written or checked" &&
  [ ! -d "$kwork/wt70a" ] && [ "$(tar -xOf "$kslot/untracked.tar" scratch.txt 2>/dev/null)" = "scratch a" ] &&
  pass "kwt: a second run in the same second does not delete the first run's archive" ||
  fail "kwt: the first run's archive ($kslot) is lost: $out"
echo "$out" | grep -q '^archived [0-9]* tips to ' &&
  git -C "$kwork/project" bundle list-heads "$bundle" 2>/dev/null | grep -qF "$ktip70 refs/heads/feat/70/a" &&
  grep -qF "feat/70/a" "$kreport" &&
  pass "kwt: a second run in the same second does not overwrite the first run's bundle or report" ||
  fail "kwt: the first run's bundle ($bundle) or report ($kreport) lost feat/70/a: $out"
rm -f "$kwork/wt70b/$(printf 'a\nb')"

# A move aside that fails half-way (a git shim renames the folder and fails) names both paths and removes
# nothing; the next dry run notes the folder. A merge in progress (with --no-commit, or with a conflict) keeps
# its worktree.
kbranch feat/51-halfmove merged && kwt feat/51-halfmove "$kwork/wt51"
kbranch feat/52-merging merged && git -C "$kwork/project" worktree add -q "$kwork/wt52" feat/52-merging &&
  git -C "$kwork/wt52" merge -q --no-commit --no-ff feat/2-unmerged >/dev/null 2>&1
kbranch feat/53-conflict merged && git -C "$kwork/project" worktree add -q "$kwork/wt53" feat/53-conflict &&
  git -C "$kwork/project" checkout -q -b side53 origin/main && echo other >"$kwork/project/k-53-conflict.txt" &&
  git -C "$kwork/project" add k-53-conflict.txt && git -C "$kwork/project" commit -q -m "chore: side" &&
  git -C "$kwork/project" checkout -q main
git -C "$kwork/wt53" merge -q side53 >/dev/null 2>&1
out=$(kenv "$plugin/scripts/cleanup.sh")
case "$(kline "$kwork/wt52 ")" in keep*"merge/rebase/cherry-pick is in progress"*) pass "kwt: a worktree in a merge --no-commit is kept" ;;
  *) fail "kwt: wt52: $out" ;; esac
case "$(kline "$kwork/wt53 ")" in keep*"merge/rebase/cherry-pick is in progress"*) pass "kwt: a worktree in a conflicted merge is kept" ;;
  *) fail "kwt: wt53: $out" ;; esac
mkdir -p "$kwork/shim3"
cat >"$kwork/shim3/git" <<SHIM
#!/usr/bin/env bash
if [ "\$1 \$2 \$3" = "worktree move $kwork/wt51" ]; then mv "\$3" "\$4"; exit 1; fi
exec "$(type -P git)" "\$@"
SHIM
chmod +x "$kwork/shim3/git"
out=$(PATH="$kwork/shim3:$PATH" kenv "$plugin/scripts/cleanup.sh" --apply --include worktrees)
kaside=""
for d in "$kwork/wt51.removing-"*; do [ ! -d "$d" ] || kaside=$d; done
echo "$out" | grep -F "kept worktree $kwork/wt51:" | grep -qF "$kaside" && [ -n "$kaside" ] &&
  [ -f "$kaside/scratch.txt" ] && [ -n "$(git -C "$kwork/project" branch --list feat/51-halfmove)" ] &&
  pass "kwt: a move aside that fails half-way names both paths and removes nothing" || fail "kwt: wt51: $out"
[ -f "$kwork/wt52/.git" ] && git -C "$kwork/wt52" rev-parse -q --verify MERGE_HEAD >/dev/null &&
  [ -n "$(git -C "$kwork/wt53" ls-files -u)" ] &&
  pass "kwt: worktrees with a merge in progress stay, with the merge" || fail "kwt: wt52/wt53 went: $out"
out=$(kenv "$plugin/scripts/cleanup.sh")
echo "$out" | grep -F "$kwork/wt51 " | grep -qF "$kaside" &&
  pass "kwt: the next dry run notes a missing worktree whose folder was moved aside" || fail "kwt: no note for wt51: $out"
[ -z "$kaside" ] || mv "$kaside" "$kwork/wt51"

# A worktree path with a newline: the porcelain line cut at the newline names another worktree (wt60, of
# feat/61), which must not be listed under the newline worktree's branch.
knl="$kwork/wt60$(printf '\nx')"
kbranch feat/60-newline merged && kwt feat/60-newline "$knl"
kbranch feat/61-cut merged && kwt feat/61-cut "$kwork/wt60"
# It is skipped with a note on stderr (#93); stdout, what is listed, kept and removed, stays byte for byte
# what a copy of the scripts without the note prints, in the dry run and with --apply.
# ksplit NAME DIR ARGS...: DIR/cleanup.sh ARGS with stdout (the report's time cut) in $kwork/NAME.out and
# stderr in $kwork/NAME.err.
ksplit() {
  local name=$1 dir=$2
  shift 2
  (cd "$kwork/project" && DEV_LOOP_HOME="$khome" FAKE_GH_DIR="$kwork/gh" DEV_LOOP_WORKTREE_SETTLE_MINUTES=0 \
    "$dir/cleanup.sh" "$@" 2>"$kwork/$name.err" | sed 's/cleanup-[0-9-]*\.tsv$/cleanup.tsv/' >"$kwork/$name.out")
}
cp -R "$plugin/scripts" "$kwork/nonote"
sed 's/^skip_note() {$/skip_note() { return 0/' "$plugin/scripts/cleanup.sh" >"$kwork/nonote/cleanup.sh"
cmp -s "$plugin/scripts/cleanup.sh" "$kwork/nonote/cleanup.sh" && fail "kwt: the copy without the note is unchanged"
# Settle first: this --apply removes what earlier blocks left, so the compared runs below all start from one state.
kenv "$plugin/scripts/cleanup.sh" --apply >/dev/null
ksplit nldry "$plugin/scripts" && ksplit nlapply "$plugin/scripts" --apply
ksplit nlrefdry "$kwork/nonote" && ksplit nlrefapply "$kwork/nonote" --apply
out=$(cat "$kwork/nldry.out")
! grep -qF "feat/60-newline" "$kwork/nldry.out" && kline "$kwork/wt60 " | grep -qF feat/61-cut &&
  pass "kwt: a worktree path with a newline is not listed under another worktree's path" || fail "kwt: wt60: $out"
knote="note: skipped worktree $kwork/wt60 (feat/60-newline): it has feat/61-cut checked out, not feat/60-newline"
for kmode in nldry nlapply; do
  grep -qF "$knote" "$kwork/$kmode.err" &&
    pass "kwt: a worktree skipped as not matching gets a note on stderr ($kmode)" ||
    fail "kwt: no skip note on stderr ($kmode): $(cat "$kwork/$kmode.err")"
done
cmp -s "$kwork/nldry.out" "$kwork/nlrefdry.out" && cmp -s "$kwork/nlapply.out" "$kwork/nlrefapply.out" &&
  pass "kwt: the skip note leaves stdout byte-identical, in the dry run and with --apply" ||
  fail "kwt: stdout changed: $(diff "$kwork/nlrefdry.out" "$kwork/nldry.out"; diff "$kwork/nlrefapply.out" "$kwork/nlapply.out")"
expect "kwt: stderr gains only the skip note" "$knote|$knote" \
  "$(diff "$kwork/nlrefdry.err" "$kwork/nldry.err" | sed -n 's/^> //p')|$(diff "$kwork/nlrefapply.err" "$kwork/nlapply.err" | sed -n 's/^> //p')"
git -C "$kwork/project" worktree remove --force "$knl"

# merge-train's kept line names the command.
kept=$(bash -c '. "$1/scripts/lib/common.sh"; dl_load_config; dl_remove_merged_local feat/2-unmerged "$(git rev-parse feat/2-unmerged)"' \
  _ "$plugin" 2>&1)
case "$kept" in
  *"kept local feat/2-unmerged: its worktree $kwork/wt2 has changes"*"cleanup.sh --apply --include worktrees"*)
    pass "kwt: the kept line names cleanup.sh --apply --include worktrees" ;;
  *) fail "kwt: kept line: $kept" ;;
esac
git -C "$kwork/project" checkout -q main
git -C "$kwork/project" worktree unlock "$kwork/wt3"
chmod 755 "$kwork/wt14/locked-away"
for d in wt2 wt3 project-gate wt6 wt9 wt11/dist/inner wt11 wt13 wt14 wt20 wt21 wt22 wt23 wt24 wt25 wt40 wt50 wt51 wt52 wt53 wt60 restored1 restored41; do
  [ ! -d "$kwork/$d" ] || git -C "$kwork/project" worktree remove --force "$kwork/$d"
done
cd "$work/project" || exit 1

# 30. Ask rules (#84): doctor tests each ask rule of the project's settings and of the user settings
# (DEV_LOOP_CLAUDE_DIR; only permissions.ask) against the loop's commands and the configured ones (fast_check,
# checks, affected, gate_setup, format). A match stalls auto mode, so it is a note with the rule, the file, the
# command and the fix; the template's ask rules match nothing. Doctor never edits a settings file.
qwork="$work/askrules"
git init -q --bare "$qwork/origin.git"
git clone -q "$qwork/origin.git" "$qwork/project" 2>/dev/null
cd "$qwork/project" || exit 1
printf '# Project\n' >"$qwork/project/CLAUDE.md"
cat >"$qwork/config.json" <<'JSON'
{"base_branch": "main", "fast_check": "make lint", "format": "gofmt -w {file}", "gate_setup": "npm ci",
 "affected": {"command": "scripts/affected.sh"},
 "checks": ["make check", {"name": "build", "command": "go build -o bin/app ./..."}, "npm test", "cargo test"]}
JSON
git -C "$qwork/project" add . && git -C "$qwork/project" commit -q -m "chore: start" &&
  git -C "$qwork/project" push -q -u origin main
qclaude="$qwork/project/.claude"
quser="$qwork/claude"
mkdir -p "$quser"
# qenv COMMAND...: run COMMAND in the project with the section's config, state and user settings folder.
qenv() {
  (cd "$qwork/project" && HOME="$qwork/home" DEV_LOOP_HOME="$qwork/state" DEV_LOOP_CONFIG="$qwork/config.json" \
    DEV_LOOP_CLAUDE_DIR="$quser" "$@" 2>&1)
}
# qdoctor [NOJQ]: doctor's output without the live TMPDIR line.
qdoctor() { DEV_LOOP_NO_JQ=${1:-} qenv "$plugin/scripts/doctor.sh" | grep -v 'TMPDIR'; }
# qadd_ask FILE RULE: append RULE to permissions.ask of FILE (created when missing).
qadd_ask() {
  python3 -I -c 'import json,os,sys
d=json.load(open(sys.argv[1])) if os.path.exists(sys.argv[1]) else {}
d.setdefault("permissions", {}).setdefault("ask", []).append(sys.argv[2]); json.dump(d, open(sys.argv[1], "w"))' "$1" "$2"
}
qenv "$plugin/scripts/permissions.sh" --apply >/dev/null
cp "$qclaude/settings.json" "$qwork/shared-full.json"
cp "$qclaude/settings.local.json" "$qwork/local-full.json"
# The template's ask rules and the project's own: no note, also against make check, go build -o, npm and cargo.
for nojq in "" 1; do
  label=${nojq:+ (python3)}
  expect "ask rules: the template's ask rules produce no note$label" "" "$(qdoctor "$nojq" | grep -F 'ask rule')"
done
qclean=$(qdoctor | tail -n 1)
qtemplate=$(DEV_LOOP_NO_JQ='' bash -c '. "$1/scripts/lib/common.sh"; . "$1/scripts/lib/permissions.sh"
  dl_perm_rules "$1/templates/settings.json" ask' _ "$plugin")
[ -n "$qtemplate" ] && pass "ask rules: the template has ask rules to test" || fail "ask rules: no template ask rules read"
qhits=$(bash -c '. "$1/scripts/lib/common.sh"; . "$1/scripts/lib/permissions.sh"
  while IFS= read -r rule; do
    for cmd in "make check" "make lint" "go build -o bin/app ./..." "go test ./..." "npm test" "npm run build" \
      "cargo test" "cargo build --release" "pytest -q" "uv run pytest"; do
      dl_perm_match "$rule" "$cmd" && echo "$rule ~ $cmd"
    done
  done' _ "$plugin" <<<"$qtemplate")
expect "ask rules: no template ask rule matches a typical project command" "" "$qhits"

# A project ask rule that matches a configured check is a note with the rule, the file, the command and the fix.
for nojq in "" 1; do
  label=${nojq:+ (python3)}
  cp "$qwork/shared-full.json" "$qclaude/settings.json"
  qadd_ask "$qclaude/settings.json" "Bash(*go * -o*)"
  out=$(qdoctor "$nojq")
  line=$(printf '%s\n' "$out" | grep -F 'ask rule Bash(*go * -o*)')
  printf '%s\n' "$line" | grep -qF 'note    permissions: ask rule Bash(*go * -o*) in .claude/settings.json stops "go build -o bin/app ./..."' &&
    pass "ask rules: a project ask rule matching a check is noted with the file and the command$label" ||
    fail "ask rules: no note for Bash(*go * -o*) stopping the build check$label ($out)"
  printf '%s\n' "$line" | grep -qF 'narrow it' && printf '%s\n' "$line" | grep -qF 'ask beats allow' &&
    pass "ask rules: the note names the fix$label" || fail "ask rules: the note lacks the fix$label ($line)"
  printf '%s\n' "$line" | grep -qF 'matches inside other words' &&
    pass "ask rules: a leading * with a short token is said to match inside other words$label" ||
    fail "ask rules: no 'matches inside other words' for Bash(*go * -o*)$label ($line)"
  expect "ask rules: one rule is noted once$label" 1 "$(printf '%s\n' "$out" | grep -cF 'ask rule Bash(*go * -o*)')"
  expect "ask rules: a matching ask rule is a note, not a problem$label" "$qclean" "$(printf '%s\n' "$out" | tail -n 1)"
done
cp "$qwork/shared-full.json" "$qclaude/settings.json"

# The local file, the configured gate_setup, affected and format commands, and the user settings, under jq and
# python3. The gate and the format hook run gate_setup, affected and format outside the Bash tool, so their
# note says they stop only when an agent runs the command itself through the Bash tool.
qadd_ask "$qclaude/settings.local.json" "Bash(npm ci*)"
qadd_ask "$qclaude/settings.local.json" "Bash(scripts/affected.sh)"
qadd_ask "$qclaude/settings.local.json" "Bash(gofmt *)"
printf '{"permissions": {"ask": ["Bash(make lint)"], "deny": ["Bash(make check)"], "allow": ["Bash(npm test)"]}}\n' \
  >"$quser/settings.json"
qhook='a command the gate or the format hook runs outside the Bash tool: it stops auto mode only when an agent runs that command itself through the Bash tool'
for nojq in "" 1; do
  label=${nojq:+ (python3)}
  out=$(qdoctor "$nojq")
  printf '%s\n' "$out" | grep -F 'ask rule Bash(npm ci*) in .claude/settings.local.json matches "npm ci"' | grep -qF "$qhook" &&
    pass "ask rules: an ask rule in the local file matching gate_setup is noted as stopping only an agent's own run$label" ||
    fail "ask rules: no gate_setup note worded for the gate$label ($out)"
  printf '%s\n' "$out" | grep -F 'ask rule Bash(scripts/affected.sh) in .claude/settings.local.json matches "scripts/affected.sh"' |
    grep -qF "$qhook" && pass "ask rules: an ask rule matching the affected command is noted as stopping only an agent's own run$label" ||
    fail "ask rules: no affected note worded for the gate$label ($out)"
  printf '%s\n' "$out" | grep -F 'ask rule Bash(gofmt *) in .claude/settings.local.json matches "gofmt -w ' | grep -F "$qhook" |
    grep -qF 'narrow it' && pass "ask rules: an ask rule matching the format command is noted as stopping only an agent's own run$label" ||
    fail "ask rules: no format note worded for the format hook$label ($out)"
  printf '%s\n' "$out" | grep -qF "ask rule Bash(make lint) in the user settings ($quser/settings.json) stops \"make lint\", a command the loop runs" &&
    pass "ask rules: an ask rule in the user settings is noted, naming the file$label" ||
    fail "ask rules: no note for the user ask rule$label ($out)"
  expect "ask rules: a command an agent runs (fast_check) is not worded as run by the gate$label" "" \
    "$(printf '%s\n' "$out" | grep -F 'ask rule Bash(make lint)' | grep -F 'outside the Bash tool')"
  expect "ask rules: the user settings' deny and allow rules are not read$label" "" \
    "$(printf '%s\n' "$out" | grep -F 'make check' | grep -F 'user settings')"
  expect "ask rules: a rule without a wildcard prefix is not said to match inside other words$label" "" \
    "$(printf '%s\n' "$out" | grep -F 'Bash(npm ci*)' | grep -F 'inside other words')"
done
cp "$qwork/local-full.json" "$qclaude/settings.local.json"

# dl_perm_rules gives the same rules under jq and python3: a list that is not an array yields none on both paths.
# qrules NOJQ FILE LIST: dl_perm_rules FILE LIST, with python3 when NOJQ is set.
qrules() {
  DEV_LOOP_NO_JQ=$1 bash -c '. "$1/scripts/lib/common.sh"; . "$1/scripts/lib/permissions.sh"; dl_perm_rules "$2" "$3"' \
    _ "$plugin" "$2" "$3"
}
printf '%s\n' '{"permissions": {"ask": {"a": "Bash(make lint)"}, "allow": "Bash(make lint)", "deny": 3}}' >"$qwork/nonlist.json"
printf '%s\n' '{"permissions": {"ask": ["Bash(make lint)", 3, {"a": "b"}, "Bash(npm ci)"]}}' >"$qwork/mixed.json"
for nojq in "" 1; do
  label=${nojq:+ (python3)}
  for list in ask allow deny; do
    expect "ask rules: dl_perm_rules gives no $list rules for a non-array list$label" "" "$(qrules "$nojq" "$qwork/nonlist.json" "$list")"
  done
  expect "ask rules: dl_perm_rules gives the string rules of an array$label" "Bash(make lint)|Bash(npm ci)" \
    "$(qrules "$nojq" "$qwork/mixed.json" ask | paste -sd'|' -)"
done

# A malformed user settings.json and a non-list ask print no note and leave the exit status unchanged.
# qstatus [NOJQ]: doctor's exit status.
qstatus() { DEV_LOOP_NO_JQ=${1:-} qenv "$plugin/scripts/doctor.sh" >/dev/null; echo $?; }
rm -f "$quser/settings.json"
for nojq in "" 1; do
  label=${nojq:+ (python3)}
  qstatus0=$(qstatus "$nojq")
  printf '{"permissions": {"ask": ["Bash(make lint)"]\n' >"$quser/settings.json"
  expect "ask rules: a malformed user settings.json prints no note$label" "" "$(qdoctor "$nojq" | grep -F 'ask rule')"
  expect "ask rules: a malformed user settings.json leaves the exit status unchanged$label" "$qstatus0" "$(qstatus "$nojq")"
  printf '{"permissions": {"ask": {"rule": "Bash(make lint)"}}}\n' >"$quser/settings.json"
  expect "ask rules: a non-list ask in the user settings prints no note$label" "" "$(qdoctor "$nojq" | grep -F 'ask rule')"
  expect "ask rules: a non-list ask leaves the exit status unchanged$label" "$qstatus0" "$(qstatus "$nojq")"
  python3 -I -c 'import json,sys
d=json.load(open(sys.argv[1])); d["permissions"]["ask"]={"rule": "Bash(make lint)"}; json.dump(d, open(sys.argv[1], "w"))' \
    "$qclaude/settings.local.json"
  expect "ask rules: a non-list ask in the local file is not read as rules$label" "" "$(qdoctor "$nojq" | grep -F 'ask rule Bash')"
  expect "ask rules: a non-list ask in the local file leaves the exit status unchanged$label" "$qstatus0" "$(qstatus "$nojq")"
  cp "$qwork/local-full.json" "$qclaude/settings.local.json"
  rm -f "$quser/settings.json"
done

# A narrow ask rule (the paths it guards) and another tool's rule are not noted.
qadd_ask "$qclaude/settings.json" "Bash(go build -o /*)"
qadd_ask "$qclaude/settings.json" "Read(./secrets/**)"
expect "ask rules: a narrow ask rule and another tool's rule are not noted" "" "$(qdoctor | grep -F 'ask rule')"

# Read only: doctor never edits the project or user settings.
qadd_ask "$qclaude/settings.json" "Bash(*go * -o*)"
qadd_ask "$qclaude/settings.local.json" "Bash(npm ci*)"
printf '{"permissions": {"ask": ["Bash(make lint)"]}}\n' >"$quser/settings.json"
qsum() { cksum "$qclaude/settings.json" "$qclaude/settings.local.json" "$quser/settings.json"; }
qbefore=$(qsum)
qdoctor >/dev/null
qdoctor 1 >/dev/null
expect "ask rules: doctor leaves the settings files unchanged" "$qbefore" "$(qsum)"

cd "$work/project" || exit 1
# 31. Remote protection (#88): on a GitHub remote, doctor reads (read only) whether the base branch needs a
# PR and blocks force pushes and deletion (branch protection or rulesets) and whether active tag rulesets
# restrict creating, updating and deleting release tags (v*), with no exemption for the current gh login:
# one ok line, else a note with the owner step; anything it cannot check is a note.
rwork="$work/protection"
git init -q --bare "$rwork/origin.git"
git clone -q "$rwork/origin.git" "$rwork/project" 2>/dev/null
printf '# Project\n' >"$rwork/project/CLAUDE.md"
printf '{"base_branch": "main", "checks": ["make check"]}\n' >"$rwork/config.json"
git -C "$rwork/project" add . && git -C "$rwork/project" commit -q -m "chore: start" &&
  git -C "$rwork/project" push -q -u origin main
rprot=repos/example/project/branches/main/protection
rrules="repos/example/project/rules/branches/main?per_page=100"
rlist="repos/example/project/rulesets?per_page=100"
rset=repos/example/project/rulesets
# rdoctor [NOJQ]: doctor's output in the section's project, without the live TMPDIR line.
rdoctor() {
  (cd "$rwork/project" && FAKE_GH_DIR="$rwork/gh" HOME="$rwork/home" DEV_LOOP_HOME="$rwork/state" \
    DEV_LOOP_CONFIG="${rconfig:-$rwork/config.json}" DEV_LOOP_NO_JQ=${1:-} "$plugin/scripts/doctor.sh" 2>&1) | grep -v 'TMPDIR'
}
# rapi PATH BODY [FAILURE]: fake gh answers gh api PATH with BODY; with FAILURE (e.g. "Not Found (HTTP 404)")
# it fails with that message, as gh does for an HTTP error.
rapi() {
  local file
  file="$rwork/gh/api/$(printf '%s' "$1" | tr '/' '_')"
  mkdir -p "$rwork/gh/api"
  printf '%s\n' "$2" >"$file"
  if [ -n "${3:-}" ]; then printf '%s\n' "$3" >"$file.fail"; else rm -f "$file.fail"; fi
}
# rreset: no canned answers, no calls logged, gh logged in.
rreset() { rm -rf "$rwork/gh" && mkdir -p "$rwork/gh" && : >"$rwork/gh/logged-in"; }
# rbypass BYPASS: the current_user_can_bypass field with BYPASS, or nothing for "none".
rbypass() { [ "$1" = none ] || printf '"current_user_can_bypass": "%s", ' "$1"; }
# rtagset ID BYPASS INCLUDE RULES [ENFORCEMENT]: the tag ruleset ID (rule types as a JSON list of names;
# BYPASS "none" leaves out current_user_can_bypass).
rtagset() {
  local rules
  rules=$(printf '%s' "$4" | sed 's/"\([a-z_]*\)"/{"type": "\1"}/g')
  rapi "$rset/$1" "{\"id\": $1, \"name\": \"tags-$1\", \"target\": \"tag\", \"enforcement\": \"${5:-active}\",
    $(rbypass "$2")\"conditions\": {\"ref_name\": {\"include\": $3, \"exclude\": []}}, \"rules\": $rules}"
}
# rprotected: classic protection of main that includes admins (PR, no force push, no deletion) and an active
# v* tag ruleset restricting creation, update and deletion that the current login cannot bypass.
rprotected() {
  rapi "$rprot" '{"required_pull_request_reviews": {"required_approving_review_count": 1}, "enforce_admins": {"enabled": true},
    "allow_force_pushes": {"enabled": false}, "allow_deletions": {"enabled": false}}'
  rapi "$rrules" '[]'
  rapi "$rlist" '[{"id": 7, "name": "tags-7", "target": "tag", "enforcement": "active"}]'
  rtagset 7 never '["refs/tags/v*"]' '["creation", "update", "deletion"]'
}
# rbaserules BYPASS: no classic protection; ruleset 5 on main (PR, no force push, no deletion) with BYPASS
# ("none" leaves the field out).
rbaserules() {
  rapi "$rprot" '{"message": "Branch not protected"}' 'Branch not protected (HTTP 404)'
  rapi "$rrules" '[{"type": "pull_request", "ruleset_id": 5}, {"type": "non_fast_forward", "ruleset_id": 5},
    {"type": "deletion", "ruleset_id": 5}]'
  rapi "$rset/5" "{$(rbypass "$1")\"id\": 5, \"name\": \"base\", \"target\": \"branch\", \"enforcement\": \"active\"}"
}
rnotes() { printf '%s\n' "$1" | grep -E '^(ok|note|MISSING) +remote protection'; }
# rkinds OUTPUT: the kinds (ok, note, MISSING) of the protection lines, space separated.
rkinds() { rnotes "$1" | cut -d' ' -f1 | paste -sd' ' -; }

# A remote that is not on GitHub: one note that it was not checked, and no gh call.
rreset
out=$(rdoctor)
rbase=$(printf '%s\n' "$out" | tail -n 1)
printf '%s\n' "$out" | grep -E '^note +remote protection: ' | grep -qF 'not a GitHub remote' &&
  pass "protection: a remote that is not on GitHub is a note, not checked" || fail "protection: no not-GitHub note ($out)"
expect "protection: no gh api call for a remote that is not on GitHub" 0 "$(cat "$rwork/gh/calls.log" 2>/dev/null | grep -c 'gh api')"
git -C "$rwork/project" remote set-url origin https://github.com/example/project.git

for nojq in "" 1; do
  label=${nojq:+ (python3)}
  # Protected base and a tag ruleset: one ok line, no note.
  rreset
  rprotected
  out=$(rdoctor "$nojq")
  expect "protection: a protected base and a tag ruleset print one ok line$label" "ok" "$(rkinds "$out")"
  expect "protection: the check leaves doctor's verdict unchanged$label" "$rbase" "$(printf '%s\n' "$out" | tail -n 1)"
  # Classic protection that does not include administrators: admins push past it.
  rapi "$rprot" '{"required_pull_request_reviews": {}, "enforce_admins": {"enabled": false},
    "allow_force_pushes": {"enabled": false}, "allow_deletions": {"enabled": false}}'
  rnotes "$(rdoctor "$nojq")" | grep -E '^note ' | grep -F 'main' | grep -qF 'admins can push past' &&
    pass "protection: classic protection without enforce_admins is a note that admins push past it$label" ||
    fail "protection: enforce_admins off counted as protected$label"
  # A locked branch (classic lock_branch) blocks updates: no PR rule needed.
  rapi "$rprot" '{"lock_branch": {"enabled": true}, "enforce_admins": {"enabled": true},
    "allow_force_pushes": {"enabled": false}, "allow_deletions": {"enabled": false}}'
  expect "protection: a locked base branch counts as blocking updates$label" "ok" "$(rkinds "$(rdoctor "$nojq")")"
  # Rulesets only (no classic protection): the base branch's ruleset and a ~ALL tag ruleset; an org ruleset.
  rreset
  rprotected
  rbaserules never
  rapi "$rlist" '[{"id": 11, "name": "org-tags", "target": "tag", "enforcement": "active", "source_type": "Organization"}]'
  rtagset 11 never '["~ALL"]' '["creation", "update", "deletion"]'
  out=$(rdoctor "$nojq")
  expect "protection: rulesets alone (base rules, an org ~ALL tag ruleset) print one ok line$label" "ok" "$(rkinds "$out")"
  # Classic protection unreadable (403), but the rulesets cover everything: ok.
  rapi "$rprot" '{"message": "Resource not accessible by integration"}' 'Resource not accessible by integration (HTTP 403)'
  expect "protection: unreadable classic protection with complete rulesets is ok$label" "ok" "$(rkinds "$(rdoctor "$nojq")")"
  # A base ruleset the current gh login can bypass does not count.
  rbaserules always
  line=$(rnotes "$(rdoctor "$nojq")" | grep -F 'main')
  printf '%s\n' "$line" | grep -E '^note ' | grep -qF 'can bypass ruleset "base"' &&
    pass "protection: a base ruleset the current login can bypass is a note$label" || fail "protection: bypassable base ruleset counted$label ($line)"
  # A base ruleset whose bypass is not stated, or unrecognised, could not be checked: no ok line.
  for rvalue in none sometimes; do
    rbaserules "$rvalue"
    out=$(rdoctor "$nojq")
    expect "protection: a base ruleset with bypass \"$rvalue\" gives no ok line$label" "note" "$(rkinds "$out")"
    rnotes "$out" | grep -F 'main' | grep -F 'could not be checked' | grep -qF 'the bypass of ruleset "base" could not be read' &&
      pass "protection: a base ruleset with bypass \"$rvalue\" could not be checked$label" || fail "protection: base bypass $rvalue counted$label ($out)"
  done
  # A base rule that names no ruleset could not be checked.
  rbaserules never
  rapi "$rrules" '[{"type": "pull_request"}, {"type": "non_fast_forward"}, {"type": "deletion"}]'
  rnotes "$(rdoctor "$nojq")" | grep -F 'main' | grep -qF 'could not be checked' &&
    pass "protection: a base rule without a ruleset_id could not be checked$label" || fail "protection: a rule without ruleset_id counted$label"
  # Unprotected: a note naming the three gaps and the owner step, and one for the tags.
  rreset
  rapi "$rprot" '{"message": "Branch not protected"}' 'Branch not protected (HTTP 404)'
  rapi "$rrules" '[]'
  rapi "$rlist" '[]'
  out=$(rdoctor "$nojq")
  line=$(rnotes "$out" | grep -F 'main')
  printf '%s\n' "$line" | grep -E '^note ' | grep -F 'pull request' | grep -F 'force push' | grep -qF 'deletion' &&
    pass "protection: an unprotected base is a note naming what is missing$label" || fail "protection: no gap note$label ($out)"
  printf '%s\n' "$line" | grep -F 'https://github.com/example/project/settings/rules' |
    grep -qF 'gh api -X POST repos/example/project/rulesets' &&
    pass "protection: the base note names the owner step$label" || fail "protection: the base note lacks the owner step$label ($line)"
  rnotes "$out" | grep -E '^note ' | grep -F 'release tags (v*)' | grep -F 'creation, update, deletion' | grep -qF 'settings/rules' &&
    pass "protection: no tag ruleset is a note naming the tag rules and the owner step$label" || fail "protection: no tag note$label ($out)"
  expect "protection: an unprotected remote is never MISSING$label" 0 "$(rnotes "$out" | grep -c '^MISSING')"
  expect "protection: an unprotected remote leaves doctor's verdict unchanged$label" "$rbase" "$(printf '%s\n' "$out" | tail -n 1)"
  # A base that blocks force pushes only: the note names just the other two.
  rapi "$rrules" '[{"type": "non_fast_forward", "ruleset_id": 6}]'
  rapi "$rset/6" '{"id": 6, "name": "no-force", "target": "branch", "enforcement": "active", "current_user_can_bypass": "never"}'
  line=$(rnotes "$(rdoctor "$nojq")" | grep -F 'main')
  printf '%s\n' "$line" | grep -F 'pull request' | grep -F 'deletion' | grep -qvF 'force push' &&
    pass "protection: the note names only what is missing$label" || fail "protection: wrong gaps$label ($line)"
  # Protected base, tag rule missing: a branch ruleset, a tag ruleset for other tags, a disabled and an
  # evaluate-only v* one, a pattern without refs/tags/.
  rreset
  rprotected
  rapi "$rlist" '[{"id": 7, "target": "tag", "enforcement": "active"}, {"id": 8, "target": "branch", "enforcement": "active"},
    {"id": 9, "target": "tag", "enforcement": "disabled"}, {"id": 10, "target": "tag", "enforcement": "evaluate"},
    {"id": 12, "target": "tag", "enforcement": "active"}]'
  rtagset 7 never '["refs/tags/release-*"]' '["creation", "update", "deletion"]'
  rapi "$rset/8" '{"id": 8, "target": "branch", "enforcement": "active", "current_user_can_bypass": "never",
    "conditions": {"ref_name": {"include": ["~ALL"], "exclude": []}}, "rules": [{"type": "creation"}]}'
  rtagset 9 never '["refs/tags/v*"]' '["creation", "update", "deletion"]' disabled
  rtagset 10 never '["refs/tags/v*"]' '["creation", "update", "deletion"]' evaluate
  rtagset 12 never '["v*"]' '["creation", "update", "deletion"]'
  out=$(rdoctor "$nojq")
  expect "protection: a missing tag rule is one note and no base note$label" "note" "$(rkinds "$out")"
  rnotes "$out" | grep -qF 'release tags (v*)' && pass "protection: the note names the release tags$label" ||
    fail "protection: the tag note lacks release tags$label ($out)"
  # A v* tag ruleset that excludes the release tags does not cover them.
  rapi "$rlist" '[{"id": 7, "target": "tag", "enforcement": "active"}]'
  rapi "$rset/7" '{"id": 7, "target": "tag", "enforcement": "active", "current_user_can_bypass": "never",
    "conditions": {"ref_name": {"include": ["~ALL"], "exclude": ["refs/tags/v*"]}}, "rules": [{"type": "creation"}]}'
  rnotes "$(rdoctor "$nojq")" | grep -qF 'release tags (v*)' &&
    pass "protection: a tag ruleset that excludes v* does not cover release tags$label" || fail "protection: excluded v* counted$label"
  # Rules matter: deletion only, creation only; and a ruleset the current login can bypass.
  rtagset 7 never '["refs/tags/v*"]' '["deletion"]'
  rnotes "$(rdoctor "$nojq")" | grep -F 'release tags (v*)' | grep -qF 'protected against creation, update (' &&
    pass "protection: a deletion-only tag ruleset is a note naming creation and update$label" || fail "protection: deletion-only counted$label"
  rtagset 7 never '["refs/tags/v*"]' '["creation"]'
  rnotes "$(rdoctor "$nojq")" | grep -F 'release tags (v*)' | grep -qF 'protected against update, deletion (' &&
    pass "protection: a creation-only tag ruleset is a note naming update and deletion$label" || fail "protection: creation-only counted$label"
  rtagset 7 always '["refs/tags/v*"]' '["creation", "update", "deletion"]'
  rnotes "$(rdoctor "$nojq")" | grep -F 'release tags (v*)' | grep -qF 'can bypass ruleset "tags-7"' &&
    pass "protection: a tag ruleset the current login can bypass is a note$label" || fail "protection: bypassable tag ruleset counted$label"
  for rvalue in none sometimes; do
    rtagset 7 "$rvalue" '["refs/tags/v*"]' '["creation", "update", "deletion"]'
    out=$(rdoctor "$nojq")
    expect "protection: a tag ruleset with bypass \"$rvalue\" gives no ok line$label" "note" "$(rkinds "$out")"
    rnotes "$out" | grep -F 'tag rulesets' | grep -F 'could not be checked' | grep -qF 'the bypass of ruleset "tags-7" could not be read' &&
      pass "protection: a tag ruleset with bypass \"$rvalue\" could not be checked$label" || fail "protection: tag bypass $rvalue counted$label ($out)"
  done
  # Pagination: the v* ruleset is the 35th of the list.
  rtagset 7 never '["refs/tags/v*"]' '["creation", "update", "deletion"]'
  rlong=$(for i in $(seq 100 133); do printf '{"id": %s, "target": "branch", "enforcement": "active"},' "$i"; done)
  rapi "$rlist" "[$rlong {\"id\": 7, \"target\": \"tag\", \"enforcement\": \"active\"}]"
  expect "protection: a v* ruleset past the first 30 of the list counts$label" "ok" "$(rkinds "$(rdoctor "$nojq")")"
  # An answer that is not JSON, or not the expected shape, with exit 0: could not be checked, never unprotected.
  rreset
  rprotected
  rapi "$rprot" '<html><body>502 Bad Gateway</body></html>'
  rapi "$rlist" 'warning: something
[]'
  out=$(rdoctor "$nojq")
  expect "protection: non-JSON answers are two could-not-check notes$label" "2" \
    "$(rnotes "$out" | grep -E '^note ' | grep -cF 'could not be checked')"
  expect "protection: a non-JSON answer is never reported as unprotected$label" "" \
    "$(rnotes "$out" | grep -E 'does not |are not protected')"
  rapi "$rprot" '"text"'
  rapi "$rlist" '{"message": "ok"}'
  expect "protection: answers of the wrong shape are two could-not-check notes$label" "2" \
    "$(rnotes "$(rdoctor "$nojq")" | grep -E '^note ' | grep -cF 'could not be checked')"
  # The API refusing (403) or not finding the repository (404): a note that it could not be checked.
  for refusal in 'Resource not accessible by integration (HTTP 403)' 'Not Found (HTTP 404)'; do
    rreset
    for path in "$rprot" "$rrules" "$rlist"; do
      rapi "$path" '{"message": "refused"}' "$refusal"
    done
    out=$(rdoctor "$nojq")
    rnotes "$out" | grep -E '^note ' | grep -F 'could not be checked' | grep -qF "$refusal" &&
      pass "protection: $refusal is a note that it could not be checked$label" || fail "protection: no could-not-check note for $refusal$label ($out)"
    expect "protection: $refusal prints no ok line and no MISSING$label" 0 "$(rnotes "$out" | grep -vc '^note ')"
    expect "protection: $refusal leaves doctor's verdict unchanged$label" "$rbase" "$(printf '%s\n' "$out" | tail -n 1)"
  done
done

# A hung call: doctor stops at the first timeout (DEV_LOOP_GH_TIMEOUT), reports the rest as not checked.
rreset
rprotected
printf '6.5\n' >"$rwork/gh/api/$(printf '%s' "$rprot" | tr '/' '_').sleep"
rstart=$SECONDS
out=$(DEV_LOOP_GH_TIMEOUT=1 rdoctor)
relapsed=$((SECONDS - rstart))
[ "$relapsed" -lt 5 ] && pass "protection: a hung gh call does not block doctor" || fail "protection: doctor waited ${relapsed}s for a hung call"
rnotes "$out" | grep -F 'main' | grep -F 'could not be checked' | grep -qF 'no answer from GitHub within 1 seconds' &&
  pass "protection: a hung call is a note that it could not be checked" || fail "protection: no timeout note ($out)"
expect "protection: after a timeout no further call is made" 1 "$(grep -c 'gh api' "$rwork/gh/calls.log")"
expect "protection: after a timeout the tags are noted as not checked" 1 \
  "$(rnotes "$out" | grep -F 'tag rulesets' | grep -cF 'could not be checked')"
# rleftover PATTERN: the number of processes matching PATTERN, after giving a TERM up to 5 s to land.
rleftover() {
  local tries=0
  while [ "$(pgrep -f "$1" | wc -l | tr -d ' ')" -gt 0 ] && [ "$tries" -lt 50 ]; do
    sleep 0.1
    tries=$((tries + 1))
  done
  pgrep -f "$1" | wc -l | tr -d ' '
}
expect "protection: a killed hung fake gh leaves no sleep behind" 0 "$(rleftover 'sleep 6\.5$')"
# Calls that answer in time leave no watchdog sleep behind.
rreset
rprotected
DEV_LOOP_GH_TIMEOUT=37 rdoctor >/dev/null
expect "protection: the watchdog leaves no sleep behind" 0 "$(rleftover 'sleep 37$')"

# A fake gh value flag without a value ends (it used to loop forever).
(FAKE_GH_DIR="$rwork/gh" "$plugin/tests/fake-gh" api -X >/dev/null 2>&1) &
rpid=$!
(sleep 5 & s=$!; trap 'kill "$s" 2>/dev/null; exit 0' TERM; wait "$s" && kill "$rpid" 2>/dev/null) >/dev/null 2>&1 &
rwatch=$!
wait "$rpid"
rrc=$?
kill "$rwatch" 2>/dev/null
wait "$rwatch" 2>/dev/null
expect "protection: fake gh ends on a value flag without a value" 0 "$rrc"

# GitHub Enterprise (github.api_url set elsewhere): a note, no call, no github.com link.
rreset
rprotected
printf '{"base_branch": "main", "checks": ["make check"], "github": {"api_url": "https://ghe.example.invalid/api/v3"}}\n' \
  >"$rwork/ghe.json"
out=$(rconfig="$rwork/ghe.json" rdoctor)
rnotes "$out" | grep -E '^note ' | grep -F 'github.api_url' | grep -qvF 'github.com' &&
  pass "protection: a GitHub Enterprise api_url is a note, without a github.com link" || fail "protection: no enterprise note ($out)"
expect "protection: no gh api call for GitHub Enterprise" 0 "$(grep -c 'gh api' "$rwork/gh/calls.log")"

# github.api_url https://api.github.com/ (a trailing slash) is github.com: checked.
printf '{"base_branch": "main", "checks": ["make check"], "github": {"api_url": "https://api.github.com/"}}\n' >"$rwork/gh-slash.json"
expect "protection: github.api_url with a trailing slash is still github.com" "ok" "$(rkinds "$(rconfig="$rwork/gh-slash.json" rdoctor)")"

# gh not logged in: a note, and no API call.
rreset
rprotected
rm -f "$rwork/gh/logged-in"
out=$(rdoctor)
rnotes "$out" | grep -E '^note ' | grep -F 'could not be checked' | grep -qF 'not logged in' &&
  pass "protection: gh not logged in is a note that it could not be checked" || fail "protection: no not-logged-in note ($out)"
expect "protection: no gh api call when gh is not logged in" 0 "$(grep -c 'gh api' "$rwork/gh/calls.log")"

# No gh on PATH: a note that it could not be checked, besides the gh line it already reports.
rnogh="$rwork/nogh"
mkdir -p "$rnogh"
rpath=""
old_ifs=$IFS
IFS=:
for dir in $PATH; do
  if [ -e "$dir/gh" ]; then
    mirror="$rnogh/$(printf '%s' "$dir" | cksum | cut -d' ' -f1)"
    mkdir -p "$mirror"
    for file in "$dir"/*; do [ "${file##*/}" = gh ] || ln -s "$file" "$mirror/${file##*/}" 2>/dev/null; done
    dir=$mirror
  fi
  rpath="${rpath:+$rpath:}$dir"
done
IFS=$old_ifs
rreset
rprotected
out=$(PATH="$rpath" rdoctor)
rnotes "$out" | grep -E '^note ' | grep -F 'could not be checked' | grep -qF 'gh is not installed' &&
  pass "protection: no gh on PATH is a note that it could not be checked" || fail "protection: no no-gh note ($out)"
expect "protection: no gh on PATH adds no MISSING of its own" 0 "$(rnotes "$out" | grep -c '^MISSING')"
rm -rf "$rnogh"

# Read only: every API call doctor makes is a plain GET, and the lists ask for 100 entries a page.
rreset
rprotected
rdoctor >/dev/null
expect "protection: doctor's API calls are reads" "" \
  "$(grep -F 'gh api' "$rwork/gh/calls.log" | grep -E -- ' -X | --method | -f | -F | --input| --field| --raw-field')"
[ "$(grep -c 'gh api' "$rwork/gh/calls.log")" -ge 3 ] && pass "protection: doctor reads the protection, rules and rulesets" ||
  fail "protection: too few API calls ($(cat "$rwork/gh/calls.log"))"
expect "protection: the rules and rulesets lists ask for 100 a page" 2 "$(grep -c 'gh api .*?per_page=100' "$rwork/gh/calls.log")"

cd "$work/project" || exit 1

# 32. Union logs (#95): with merge.union_files, branches that each add a CHANGELOG and a decisions entry at
# the same spot gate together and merge in order with no rebase, both entries kept whole (base first, then
# the branch; also with shared lines and CRLF; a heading both added, such as ## Unreleased, once (#117)),
# also in the merge replay; what git merges cleanly merges as
# git does (a same change once); a conflict hunk that changes or deletes existing lines (amend vs prepend,
# delete vs modify), a failing awk in the driver, a conflict in any other file, a listed file the repository's
# .gitattributes gives another merge driver, and the option off still stop the train. The user's global
# attributes still apply; the user's and the repository's git config are never changed.
uwork="$work/union"
git init -q --bare "$uwork/origin.git"
git clone -q "$uwork/origin.git" "$uwork/unionproj" 2>/dev/null
cd "$uwork/unionproj" || exit 1
printf '{"base_branch": "main", "checks": [{"name": "unit", "command": "true", "heavy": false}]}\n' >.dev-loop.json
printf '{"base_branch": "main", "checks": [{"name": "unit", "command": "true", "heavy": false}], "merge": {"union_files": ["CHANGELOG.md", "docs/DECISIONS.md", "docs/CRLF.md"]}}\n' \
  >"$uwork/union.json"
mkdir -p docs "$uwork/tmp"
printf '# Changelog\n\n## Unreleased\n\n- start\n' >CHANGELOG.md
printf '# Decisions\n\n## start\n' >docs/DECISIONS.md
printf 'start\n' >user.log
echo one >src.txt
git add . && git commit -q -m "chore: start" && git push -q -u origin main
export FAKE_GH_DIR="$uwork/gh"
# The user's own global attributes (core.attributesFile) must still apply while the union ones are added.
printf '/user.log merge=union\n' >"$uwork/user-attributes"
cp "$GIT_CONFIG_GLOBAL" "$uwork/gitconfig"
git config --file "$uwork/gitconfig" core.attributesFile "$uwork/user-attributes"
ugit_snapshot() { # the user's global config, the repository's config and its info/attributes
  GIT_CONFIG_GLOBAL="$uwork/gitconfig" git config --global --list
  git config --local --list | grep -v "^branch\."   # (the test's own branches add upstreams)
  cat "$(git rev-parse --git-common-dir)/info/attributes" 2>/dev/null
  cat .gitattributes 2>/dev/null
}
ugit_before=$(ugit_snapshot)
ubranch() { # ubranch NAME TICKET: from origin/main, a CHANGELOG entry at the top, a decisions entry, a file
  git checkout -q -B "$1" origin/main &&
    awk -v e="- $1" '{ print } /^## Unreleased$/ { getline; print; print e }' CHANGELOG.md >CHANGELOG.tmp &&
    mv CHANGELOG.tmp CHANGELOG.md && printf '## %s\n' "$1" >>docs/DECISIONS.md &&
    echo "$1" >"f-${1//\//_}.txt" && git add . && git commit -q -m "feat: $1" && git push -q -u origin "$1" &&
    git checkout -q main && mkdir -p "$("$plugin/scripts/paths.sh" notes-dir)" &&
    printf 'feat: %s (#%s)\n\nCloses #%s\n' "$1" "$2" "$2" >"$("$plugin/scripts/paths.sh" notes "$1")"
}
ugate() { TMPDIR="$uwork/tmp" GIT_CONFIG_GLOBAL="$uwork/gitconfig" "$plugin/scripts/gate-train.sh" "$@" 2>&1; }
umerge() { TMPDIR="$uwork/tmp" GIT_CONFIG_GLOBAL="$uwork/gitconfig" "$plugin/scripts/merge-train.sh" "$@" 2>&1; }

ubranch feat/901-a 901
ubranch feat/902-b 902
out=$(ugate feat/901-a feat/902-b)
expect "union: without merge.union_files two appended entries conflict as before" \
  "3 TRAIN rebase conflict at feat/902-b" "$? $(echo "$out" | tail -n 1)"

out=$(DEV_LOOP_CONFIG="$uwork/union.json" ugate feat/901-a feat/902-b)
expect "union: with merge.union_files the two branches gate green" "0 TRAIN GREEN" "$? $(echo "$out" | tail -n 1)"
expect "union: the gated CHANGELOG keeps both entries once each, base first" \
  "# Changelog||## Unreleased||- feat/901-a|- feat/902-b|- start" \
  "$(git show train-feat/902-b:CHANGELOG.md | paste -sd'|' -)"
expect "union: the gated decisions log keeps both entries once each, base first" \
  "# Decisions||## start|## feat/901-a|## feat/902-b" "$(git show train-feat/902-b:docs/DECISIONS.md | paste -sd'|' -)"
gated_tree=$(git rev-parse "train-feat/902-b^{tree}")
out=$(DEV_LOOP_CONFIG="$uwork/union.json" umerge feat/901-a feat/902-b)
expect "union: the train merges in order with no rebase" 0 "$?"
git fetch -q --prune origin
expect "union: the base's tree is the gated tree" "$gated_tree" "$(git rev-parse 'origin/main^{tree}')"
expect "union: both squash commits are on the base" "feat: feat/902-b (#902)|feat: feat/901-a (#901)" \
  "$(git log --format=%s -2 origin/main | paste -sd'|' -)"
expect "union: no -vN branch is created" "" "$(git ls-remote origin 'refs/heads/*-v*')"

# The replay: the base gains an entry after the gate -> the tree differs (re-gate), not a replay conflict.
git checkout -q main && git merge -q --ff-only origin/main
ubranch feat/903-c 903
out=$(DEV_LOOP_CONFIG="$uwork/union.json" ugate feat/903-c)
expect "union: a branch behind an appended base gates green" "0 TRAIN GREEN" "$? $(echo "$out" | tail -n 1)"
awk '{ print } /^## Unreleased$/ { getline; print; print "- base moved" }' CHANGELOG.md >CHANGELOG.tmp &&
  mv CHANGELOG.tmp CHANGELOG.md && git commit -q -am "docs: base entry" && git push -q origin main
out=$(DEV_LOOP_CONFIG="$uwork/union.json" umerge feat/903-c)
expect "union: the replay keeps both sides and asks for a re-gate (exit 4), not a rebase" 4 "$?"
out=$(DEV_LOOP_CONFIG="$uwork/union.json" ugate feat/903-c)
expect "union: the re-gate is green" "0 TRAIN GREEN" "$? $(echo "$out" | tail -n 1)"
out=$(DEV_LOOP_CONFIG="$uwork/union.json" umerge feat/903-c)
expect "union: the re-gated branch merges" 0 "$?"
git fetch -q origin
expect "union: the merged CHANGELOG has every entry once" \
  "- base moved|- feat/903-c|- feat/901-a|- feat/902-b|- start" "$(git show origin/main:CHANGELOG.md | grep '^- ' | paste -sd'|' -)"

# Any other conflict still stops the train, even when the listed files merge.
git checkout -q main && git merge -q --ff-only origin/main
ubranch feat/904-d 904
ubranch feat/905-e 905
for b in feat/904-d feat/905-e; do
  git checkout -q "$b" && echo "$b" >src.txt && git commit -q -am "feat: src ($b)" && git push -q origin "$b"
done
git checkout -q main
out=$(DEV_LOOP_CONFIG="$uwork/union.json" ugate feat/904-d feat/905-e)
expect "union: a conflict in another file still stops the train" "3 TRAIN rebase conflict at feat/905-e" \
  "$? $(echo "$out" | tail -n 1)"

# The user's global attributes still apply (user.log is union only through them), and win where they set a driver.
for b in feat/906-f feat/907-g; do
  ubranch "$b" "${b#feat/}" && git checkout -q "$b" && echo "$b" >>user.log && git commit -q -am "feat: log ($b)" &&
    git push -q origin "$b" && git checkout -q main
done
out=$(DEV_LOOP_CONFIG="$uwork/union.json" ugate feat/906-f feat/907-g)
expect "union: the user's global attributes still apply" "0 TRAIN GREEN" "$? $(echo "$out" | tail -n 1)"
printf '/user.log merge=union\n/CHANGELOG.md merge=binary\n' >"$uwork/user-attributes"
out=$(DEV_LOOP_CONFIG="$uwork/union.json" ugate feat/906-f feat/907-g)
expect "union: a merge driver in the user's global attributes wins over the listed files" \
  "3 TRAIN rebase conflict at feat/907-g" "$? $(echo "$out" | tail -n 1)"

# Entries that share lines (a CHANGELOG entry prepended at the top, a decisions entry appended with a blank
# separator) stay whole: git's own merge=union would fold the shared lines into one copy.
printf '/user.log merge=union\n' >"$uwork/user-attributes"
uentry() { # uentry NAME TICKET: a branch whose two entries share lines with the other branch's
  git checkout -q -B "$1" origin/main &&
    awk -v e="- $1" '{ print } /^## Unreleased$/ { getline; print; print e; print "  Shared detail." }' CHANGELOG.md \
      >CHANGELOG.tmp && mv CHANGELOG.tmp CHANGELOG.md &&
    printf '\n## %s\n\n- **Decision:** %s\n- **Alternatives:** none.\n' "$1" "$1" >>docs/DECISIONS.md &&
    git commit -q -am "feat: $1" && git push -q -u origin "$1" && git checkout -q main &&
    printf 'feat: %s (#%s)\n\nCloses #%s\n' "$1" "$2" "$2" >"$("$plugin/scripts/paths.sh" notes "$1")"
}
uentry feat/910-j 910
uentry feat/911-k 911
out=$(DEV_LOOP_CONFIG="$uwork/union.json" ugate feat/910-j feat/911-k)
expect "union: entries that share lines gate green" "0 TRAIN GREEN" "$? $(echo "$out" | tail -n 1)"
expect "union: prepended CHANGELOG entries that share a line stay whole, base first" \
  "- feat/910-j|  Shared detail.|- feat/911-k|  Shared detail.|- base moved" \
  "$(git show train-feat/911-k:CHANGELOG.md | awk '/^## Unreleased$/ { on = 1; getline; next } on' | head -n 5 | paste -sd'|' -)"
expect "union: appended decisions entries with a blank separator stay whole, base first" \
  "|## feat/910-j||- **Decision:** feat/910-j|- **Alternatives:** none.||## feat/911-k||- **Decision:** feat/911-k|- **Alternatives:** none." \
  "$(git show train-feat/911-k:docs/DECISIONS.md | tail -n 10 | paste -sd'|' -)"
# Changes git merges cleanly without the option merge as git merges them: both branches make the same change
# to a line (and add the same decisions entry) next to their own entries; it is green, each once.
for b in feat/912-l feat/913-m; do
  git checkout -q -B "$b" origin/main &&
    awk -v e="- $b" '/^- start$/ { $0 = "- start, fixed" } { print } /^## Unreleased$/ { getline; print; print e }' \
      CHANGELOG.md >CHANGELOG.tmp && mv CHANGELOG.tmp CHANGELOG.md && printf '## same entry\n' >>docs/DECISIONS.md &&
    { [ "$b" = feat/912-l ] || { awk 'NR == 1 { print; print "<!-- m -->"; next } { print }' docs/DECISIONS.md >d.tmp &&
      mv d.tmp docs/DECISIONS.md; }; } &&
    git commit -q -am "feat: $b" && git push -q -u origin "$b" && git checkout -q main &&
    printf 'feat: %s\n\nCloses #1\n' "$b" >"$("$plugin/scripts/paths.sh" notes "$b")"
done
out=$(DEV_LOOP_CONFIG="$uwork/union.json" ugate feat/912-l feat/913-m)
expect "union: the same change on both sides next to their own entries gates green" "0 TRAIN GREEN" \
  "$? $(echo "$out" | tail -n 1)"
expect "union: the shared change is merged once, both entries kept" "- feat/912-l|- feat/913-m|1" \
  "$(git show train-feat/913-m:CHANGELOG.md | grep -E '^- feat/91[23]' | paste -sd'|' -)|$(git show train-feat/913-m:CHANGELOG.md | grep -c '^- start, fixed$')"
expect "union: the same decisions entry added by both is kept once, as git merges it without the option" "1" \
  "$(git show train-feat/913-m:docs/DECISIONS.md | grep -c '^## same entry$')"
# A CRLF log keeps its CRs and loses no conflict marker into the result.
git checkout -q main && git merge -q --ff-only origin/main && printf 'h\r\n' >docs/CRLF.md && git add docs/CRLF.md &&
  git commit -q -m "docs: crlf log" && git push -q origin main
for b in feat/914-n feat/915-o; do
  git checkout -q -B "$b" origin/main && printf '%s\r\nshared\r\n' "$b" >>docs/CRLF.md &&
    git commit -q -am "feat: $b" && git push -q -u origin "$b" && git checkout -q main &&
    printf 'feat: %s\n\nCloses #1\n' "$b" >"$("$plugin/scripts/paths.sh" notes "$b")"
done
out=$(DEV_LOOP_CONFIG="$uwork/union.json" ugate feat/914-n feat/915-o)
expect "union: CRLF entries gate green" "0 TRAIN GREEN" "$? $(echo "$out" | tail -n 1)"
printf 'h\r\nfeat/914-n\r\nshared\r\nfeat/915-o\r\nshared\r\n' >"$uwork/crlf.expected"
git show train-feat/915-o:docs/CRLF.md | cmp -s - "$uwork/crlf.expected" &&
  pass "union: CRLF entries stay whole with their CRs and no marker line" ||
  fail "union: CRLF result: $(git show train-feat/915-o:docs/CRLF.md | od -c | head -n 4)"
# Only conflict hunks where both sides only added lines are kept whole: a branch that amends an existing
# entry while the other prepends one next to it stops the train, as without the option.
git checkout -q main && git merge -q --ff-only origin/main &&
  awk '{ print } /^## Unreleased$/ { getline; print; print "- feat X: does x." }' CHANGELOG.md >CHANGELOG.tmp &&
  mv CHANGELOG.tmp CHANGELOG.md && git commit -q -am "docs: feat X" && git push -q origin main
git checkout -q -B feat/916-p origin/main &&
  sed 's/^- feat X: does x\.$/- feat X: does x, fixed (#2)./' CHANGELOG.md >CHANGELOG.tmp && mv CHANGELOG.tmp CHANGELOG.md &&
  git commit -q -am "fix: feat X" && git push -q -u origin feat/916-p && git checkout -q main &&
  printf 'fix: feat X\n\nCloses #1\n' >"$("$plugin/scripts/paths.sh" notes feat/916-p)"
git checkout -q -B feat/917-q origin/main &&
  awk '/^- feat X: does x\.$/ { print "- feat B" } { print }' CHANGELOG.md >CHANGELOG.tmp && mv CHANGELOG.tmp CHANGELOG.md &&
  git commit -q -am "feat: B" && git push -q -u origin feat/917-q && git checkout -q main &&
  printf 'feat: B\n\nCloses #1\n' >"$("$plugin/scripts/paths.sh" notes feat/917-q)"
out=$(DEV_LOOP_CONFIG="$uwork/union.json" ugate feat/916-p feat/917-q)
expect "union: an amended entry next to a prepended one stops the train" "3 TRAIN rebase conflict at feat/917-q" \
  "$? $(echo "$out" | tail -n 1)"
expect "union: the amend-vs-prepend conflict names the changelog" "TRAIN conflict in: CHANGELOG.md" \
  "$(echo "$out" | tail -n 2 | head -n 1)"
# The driver itself: a delete against a modify is a conflict, and a failing awk never empties the result.
udrv="$uwork/driver" && mkdir -p "$udrv/bin" "$udrv/tmp"
udriver_files() { # udriver_files BASE OURS THEIRS: write the three sides
  printf '%b' "$1" >"$udrv/base" && printf '%b' "$2" >"$udrv/ours" && printf '%b' "$3" >"$udrv/theirs"
}
udriver() { TMPDIR="$udrv/tmp" "$plugin/scripts/union-merge.sh" "$udrv/base" "$udrv/ours" "$udrv/theirs" 2>/dev/null; }
udriver_files 'a\nb\nc\n' 'a\nc\n' 'a\nB\nc\n'
udriver
expect "union: the driver stops a delete against a modify, the file unchanged" "1|a|c" \
  "$?|$(paste -sd'|' - <"$udrv/ours")"
udriver_files 'a\n' 'a\nours\n' 'a\ntheirs\n'
udriver
expect "union: the driver keeps both sides of lines only added" "0|a|ours|theirs" "$?|$(paste -sd'|' - <"$udrv/ours")"
real_awk=$(command -v awk)
# awk fails when it reads stdin (keep_both), or when it is given files (marker_like; with status 2 or 1).
printf '#!/bin/sh\nfor a; do [ -f "$a" ] && exec %s "$@"; done\nexit 2\n' "$real_awk" >"$udrv/bin/awk-stdin"
printf '#!/bin/sh\nfor a; do [ -f "$a" ] && exit 2; done\nexec %s "$@"\n' "$real_awk" >"$udrv/bin/awk-files"
printf '#!/bin/sh\nfor a; do [ -f "$a" ] && exit 1; done\nexec %s "$@"\n' "$real_awk" >"$udrv/bin/awk-files1"
chmod +x "$udrv/bin/awk-stdin" "$udrv/bin/awk-files" "$udrv/bin/awk-files1"
for shim in awk-stdin awk-files awk-files1; do
  ln -sf "$udrv/bin/$shim" "$udrv/bin/awk"
  udriver_files 'a\n' 'a\nours\n' 'a\ntheirs\n'
  PATH="$udrv/bin:$PATH" udriver
  rc=$?
  [ "$rc" -ne 0 ] && [ "$(paste -sd'|' - <"$udrv/ours")" = "a|ours" ] &&
    pass "union: a failing awk ($shim) stops the driver, the file unchanged" ||
    fail "union: with a failing awk ($shim) the driver gave $rc and: $(paste -sd'|' - <"$udrv/ours")"
done
# The driver diffs as git's own merge does (histogram): what merge-tree merges cleanly is clean, and what
# stops a plain rebase stops the driver too (myers would decide both the other way).
udriver_files 'x\na\na\n' 'b\na\nx\na\n}\n' 'x\nx\na\na\n'
udriver
expect "union: a merge git does cleanly (histogram) is clean in the driver, with git's result" "0|b|a|x|x|a|}" \
  "$?|$(paste -sd'|' - <"$udrv/ours")"
udriver_files 'b\na\n}\nb\nb\nb\na\nb\n' 'a\n}\nb\na\nb\na\nb\n' 'b\na\nb\nb\nb\n}\na\nb\n'
udriver
expect "union: a merge that stops a plain rebase stops the driver, the file unchanged" "1|a|}|b|a|b|a|b" \
  "$?|$(paste -sd'|' - <"$udrv/ours")"
# A git whose merge-file lacks --diff-algorithm (before 2.43) makes the driver stop, never fall back.
mkdir -p "$udrv/oldgit"
printf '#!/bin/sh\nfor a; do case $a in --diff-algorithm*) echo "error: unknown option" >&2; exit 129 ;; esac; done\nexec %s "$@"\n' \
  "$(command -v git)" >"$udrv/oldgit/git" && chmod +x "$udrv/oldgit/git"
udriver_files 'a\n' 'a\nours\n' 'a\ntheirs\n'
PATH="$udrv/oldgit:$PATH" udriver
expect "union: a git without merge-file --diff-algorithm stops the driver, the file unchanged" "1|a|ours" \
  "$?|$(paste -sd'|' - <"$udrv/ours")"
# add/add: both sides created the file with different content (an empty base) is a conflict.
udriver_files '' 'a\n' 'b\n'
udriver
expect "union: an add/add with different content stops the driver, the file unchanged" "1|a" \
  "$?|$(paste -sd'|' - <"$udrv/ours")"
# Both sides add the same heading at the same spot (#117): the heading is kept once, then ours' entries, then
# theirs', each with all its lines; a heading-led block of paragraphs keeps a blank line between the entries.
udriver_files '# C\n\n## 1.0\n\n- old\n' '# C\n\n## Unreleased\n\n- A\n  more A\n\n## 1.0\n\n- old\n' \
  '# C\n\n## Unreleased\n\n- B\n  more B\n\n## 1.0\n\n- old\n'
udriver
expect "union: a heading both sides added is kept once, then ours' and theirs' entries whole" \
  "0|# C||## Unreleased||- A|  more A|- B|  more B||## 1.0||- old" "$?|$(paste -sd'|' - <"$udrv/ours")"
udriver_files '# D\n\n## 1\n' '# D\n\n## Notes\n\nPara A.\n\n## 1\n' '# D\n\n## Notes\n\nPara B.\n\n## 1\n'
udriver
expect "union: paragraph entries under a heading both added keep a blank line between them" \
  "0|# D||## Notes||Para A.||Para B.||## 1" "$?|$(paste -sd'|' - <"$udrv/ours")"
# Only a shared heading is folded: different headings, or a shared first line that is no heading, stay whole.
udriver_files '# C\n\n## 1.0\n' '# C\n\n## A\n\n- a\n\n## 1.0\n' '# C\n\n## B\n\n- b\n\n## 1.0\n'
udriver
expect "union: insertions led by different headings are both kept whole" \
  "0|# C||## A||- a||## B||- b||## 1.0" "$?|$(paste -sd'|' - <"$udrv/ours")"
udriver_files 'a\n' 'a\n- same\nours\n' 'a\n- same\ntheirs\n'
udriver
expect "union: a shared first line that is no heading is kept on both sides" "0|a|- same|ours|- same|theirs" \
  "$?|$(paste -sd'|' - <"$udrv/ours")"
expect "union: the driver removes its temporary files" "" "$(ls -A "$udrv/tmp")"
# Through the gate: a marker-like line in a listed file, an amended decision next to an appended one, and
# overlapping edits each stop the train and name the file.
ucase() { # ucase BRANCH FILE AWK-PROGRAM: a branch from origin/main whose FILE is rewritten by AWK-PROGRAM
  git checkout -q -B "$1" origin/main && awk "$3" "$2" >"$2.tmp" && mv "$2.tmp" "$2" &&
    git commit -q -am "feat: $1" && git push -q -u origin "$1" && git checkout -q main &&
    printf 'feat: %s\n\nCloses #1\n' "$1" >"$("$plugin/scripts/paths.sh" notes "$1")"
}
ustops() { # ustops DESCRIPTION FILE BRANCH1 BRANCH2: the gate stops at BRANCH2 and names FILE
  out=$(DEV_LOOP_CONFIG="$uwork/union.json" ugate "$3" "$4")
  expect "$1" "3 TRAIN rebase conflict at $4|TRAIN conflict in: $2" \
    "$? $(echo "$out" | tail -n 1)|$(echo "$out" | tail -n 2 | head -n 1)"
}
git checkout -q main && git merge -q --ff-only origin/main &&
  printf '\n## X\n\n- **Alternatives:** none (X).\n' >>docs/DECISIONS.md && printf 'a\nb\nc\nd\n' >>CHANGELOG.md &&
  git commit -q -am "docs: fixtures" && git push -q origin main
ucase feat/918-r CHANGELOG.md '{ print } /^## Unreleased$/ { getline; print; print "- feat R"; print "================================" }'
ucase feat/919-s CHANGELOG.md '{ print } /^## Unreleased$/ { getline; print; print "- feat S" }'
ustops "union: a marker-like line in a listed file stops the train" CHANGELOG.md feat/918-r feat/919-s
ucase feat/920-t docs/DECISIONS.md '/^- \*\*Alternatives:\*\* none \(X\)\.$/ { $0 = "- **Alternatives:** x." } { print }'
ucase feat/921-u docs/DECISIONS.md '{ print } END { print ""; print "## U"; print ""; print "- **Alternatives:** none." }'
ustops "union: an amended decision next to an appended one stops the train" docs/DECISIONS.md feat/920-t feat/921-u
ucase feat/922-v CHANGELOG.md '/^b$/ { $0 = "B1" } /^c$/ { $0 = "C1" } { print }'
ucase feat/923-w CHANGELOG.md '/^c$/ { $0 = "C2" } /^d$/ { $0 = "D2" } { print }'
ustops "union: overlapping edits in a listed file stop the train" CHANGELOG.md feat/922-v feat/923-w
out=$(DEV_LOOP_CONFIG="$uwork/union.json" ugate feat/904-d feat/905-e)
expect "union: another conflict names its file" "TRAIN conflict in: src.txt" "$(echo "$out" | tail -n 2 | head -n 1)"
# A wildcard entry is refused: entries are literal paths.
printf '{"base_branch": "main", "checks": [{"name": "unit", "command": "true", "heavy": false}], "merge": {"union_files": ["*.md"]}}\n' \
  >"$uwork/wild.json"
out=$(DEV_LOOP_CONFIG="$uwork/wild.json" ugate feat/910-j feat/911-k 2>&1)
echo "$out" | grep -qF "merge.union_files: skipping '*.md'" && pass "union: a wildcard entry is skipped with a warning" ||
  fail "union: no warning for a wildcard entry: $out"
# An inherited DL_UNION_ATTRIBUTES is never removed by the scripts.
printf 'keep\n' >"$uwork/inherited"
DL_UNION_ATTRIBUTES="$uwork/inherited" ugate feat/910-j >/dev/null
DL_UNION_ATTRIBUTES="$uwork/inherited" umerge feat/no-such-branch >/dev/null
[ -f "$uwork/inherited" ] && pass "union: an inherited DL_UNION_ATTRIBUTES path is not removed" ||
  fail "union: the scripts removed an inherited DL_UNION_ATTRIBUTES path"
# After a release (no Unreleased section), two branches each add "## Unreleased" and an entry (#117): the
# gated changelog has the heading once and both entries, in branch order.
git checkout -q main && git merge -q --ff-only origin/main &&
  printf '# Changelog\n\n## 1.0.0\n\n- released\n' >CHANGELOG.md && git commit -q -am "chore: release 1.0.0" &&
  git push -q origin main
for b in feat/924-x feat/925-y; do
  ucase "$b" CHANGELOG.md "/^## 1\\.0\\.0\$/ { print \"## Unreleased\"; print \"\"; print \"- $b\"; print \"\" } { print }"
done
out=$(DEV_LOOP_CONFIG="$uwork/union.json" ugate feat/924-x feat/925-y)
expect "union: two branches that each add the Unreleased heading gate green with it once, entries in order" \
  "0 TRAIN GREEN|# Changelog||## Unreleased||- feat/924-x|- feat/925-y||## 1.0.0||- released" \
  "$? $(echo "$out" | tail -n 1)|$(git show train-feat/925-y:CHANGELOG.md | paste -sd'|' -)"
printf '# Changelog\n\n## Unreleased\n\n- start\n' >CHANGELOG.md && git commit -q -am "docs: unreleased again" &&
  git push -q origin main

expect "union: the user's and the repository's git config are unchanged" "$ugit_before" "$(ugit_snapshot)"
expect "union: the gate's git config is unchanged" "" \
  "$(git -C "$("$plugin/scripts/paths.sh" gate)" config --list --local | grep -i attributes)"
expect "union: the temporary attributes files are removed" "" "$(ls -A "$uwork/tmp")"

# A listed file that the repository's .gitattributes gives another merge driver keeps it.
printf '/CHANGELOG.md merge=binary\n' >.gitattributes
git add .gitattributes && git commit -q -m "chore: changelog driver" && git push -q origin main
ubranch feat/908-h 908
ubranch feat/909-i 909
out=$(DEV_LOOP_CONFIG="$uwork/union.json" ugate feat/908-h feat/909-i)
expect "union: the repository's own merge driver for a listed file wins" "3 TRAIN rebase conflict at feat/909-i" \
  "$? $(echo "$out" | tail -n 1)"

cd "$work/project" || exit 1

# 33. Targeted commands (#72): "targeted" lists the command prefixes implementers run while working. Each must
# start with an accepted runner form (go test, pytest, make <target>, npm run <script>, ...); permissions.sh
# writes Bash(<prefix> *) for each and refuses the rest with the reason. The guard checks the parsed arguments
# of every command of those runners: plain paths, packages and patterns inside the project, or flags on the
# runner's safe list; anything else is refused. doctor notes wildcard allow rules for runners and
# interpreters. Without the key nothing changes.
twork="$work/targeted"
git init -q --bare "$twork/origin.git"
git clone -q "$twork/origin.git" "$twork/proj" 2>/dev/null
cd "$twork/proj" || exit 1
printf '# Project\n' >CLAUDE.md
mkdir -p tests pkg && printf 'x\n' >tests/test_x.py
cat >"$twork/proj/.dev-loop.json" <<'JSON'
{"base_branch": "main", "fast_check": "make lint", "checks": ["go test -coverprofile=c.out ./..."],
 "targeted": ["go test ./", "go vet ./", "gofmt -l", "gofmt -w", "pytest tests/", "python -m pytest tests/",
              "uv run pytest", "npm test", "npm run lint", "pnpm test", "yarn test", "cargo test", "cargo fmt --check",
              "make test", "ruff check", "ruff format"]}
JSON
git add . && git commit -q -m "chore: start" && git push -q -u origin main
git worktree add -q -b feat/1-x "$twork/proj-1" 2>/dev/null
mkdir -p "$twork/other"
tproj="$twork/proj-1"
printf '{"base_branch": "main", "fast_check": "make lint", "checks": ["make check"]}\n' >"$twork/plain.json"
python3 -I -c 'import json, sys; c = json.load(open(sys.argv[1])); c["guard"] = False; json.dump(c, open(sys.argv[2], "w"))' \
  "$twork/proj/.dev-loop.json" "$twork/off.json"
# tguard COMMAND [CONFIG] [CWD]: the guard's exit status on a Bash call of the implementer (CWD: the worktree).
tguard() {
  local event
  event=$(python3 -I -c 'import json, sys; print(json.dumps({"tool_name": "Bash", "cwd": sys.argv[1],
    "agent_type": "dev-loop:implementer", "tool_input": {"command": sys.argv[2]}}))' "${3:-$tproj}" "$1")
  # shellcheck disable=SC2069  # the refusal (stderr) is kept, stdout dropped
  (cd "${3:-$tproj}" && printf '%s\n' "$event" |
    CLAUDE_PROJECT_DIR="$twork/proj" DEV_LOOP_CONFIG="${2:-}" "$plugin/hooks/guard-role.sh" 2>&1 >/dev/null)
  echo "status=$?"
}
trefused() { # trefused COMMAND...: each COMMAND is refused, and the refusal says to ask the owner
  local cmd out
  for cmd in "$@"; do
    out=$(tguard "$cmd")
    case $out in *"ask the owner"*"status=2") pass "targeted guard: refuses \"$cmd\"" ;;
      *) fail "targeted guard: does not refuse \"$cmd\" ($out)" ;; esac
  done
}
tpassed() { # tpassed COMMAND...: each COMMAND passes
  local cmd
  for cmd in "$@"; do expect "targeted guard: lets \"$cmd\" pass" "status=0" "$(tguard "$cmd" | tail -n 1)"; done
}
# go: options that run another program, write outside the project or are not on the safe list, in every spelling.
trefused "go test ./pkg -toolexec=x" "go test ./pkg -toolexec x" "go test ./pkg --toolexec=x" "go test ./pkg -exec /tmp/x" \
  "go test ./pkg -vettool=x" "go test ./pkg -ldflags=-extld=x" "go test ./pkg -gcflags=x" "go test ./pkg -asmflags=x" \
  "go test ./pkg -o /tmp/bin" "go test ./pkg -coverprofile=/tmp/c" "go test ./pkg -trace=t" "go test ./pkg -outputdir=/tmp" \
  "go test ./pkg -pkgdir=/tmp" "go test ./pkg -overlay=o.json" "go test ./pkg -test.testlogfile=/tmp/x" \
  "go test ./pkg -compiler=x" "go test ./pkg -args -x" "go test ./pkg '-o' /tmp/x" "go test ./pkg -toolexe''c=x" \
  "go test ./pkg -tool\\exec=x" "go test ./pkg -C ../other" "go	test ./pkg	-toolexec=x" "time go test ./pkg -toolexec=x" \
  "nice -n 5 go test ./pkg -exec=x" "GOFLAGS=-toolexec=x go test ./pkg" "env GOFLAGS=-toolexec=x go test ./pkg" \
  "go test ./pkg -v=true" "go test ./pkg -- -x" "go vet -vettool=x ./" "gofmt -l -r 'a -> b' x.go" "/usr/bin/go test ./pkg -exec x"
# make: abbreviations, bundles, directories, other makefiles and variable overrides.
trefused "make test --eval=x" "make --ev=x test" "make test --dir ../other" "make test -E x" "make -C ../other test" \
  "make -f ../other/Makefile test" "make test CC=evil" "make -kC.. test" "make test --directory=../other" "make -e test" \
  "make test '--eval=x'" "MAKEFLAGS=--eval=x make test"
# pytest, npm, cargo, ruff: options outside the safe lists.
trefused "pytest tests/ --basetemp=/tmp/x" "pytest tests/ -p evil" "pytest tests/ -pevil" "pytest tests/ -vp evil" \
  "pytest tests/ -c /tmp/x.ini" "pytest tests/ --rootdir=/" "pytest tests/ -o addopts=x" "python -m pytest tests/ -p x" \
  "uv run pytest --basete=/tmp/x" "pytest tests/ --confcutdir=/" "npm test --prefix=../other" "npm test --script-shell=x" \
  "npm test -- --x" "npm run lint --script-shell x" "pnpm test --dir ../x" "yarn test --cwd ../x" \
  "cargo test --target-dir /tmp/x" "cargo test -Z x" "cargo test --config x" "cargo test --manifest-path ../other/Cargo.toml" \
  "cargo test -- --logfile /tmp/x" "ruff check --config /tmp/x.toml" "ruff format --config=x"
# Paths that leave the project, directories outside it, writes outside it, globs and lines that are not plain.
trefused "pytest /etc/passwd" "pytest ../other/tests" "pytest tests/../../other" "pytest ~/x" "gofmt -w $twork/other/x.go" \
  "cd ../other && make test" "cd /tmp; go test ./..." "go test ./... > /tmp/out" "make test >>../other/log" \
  "go test ./pkg/*" "go test ./pkg -run \$(echo x)" "go test ./pkg \`x\`" "make test \${X}" "xargs go test" \
  "command go test ./pkg -exec x" "bash -c 'go test ./pkg -exec x'" "sh -c 'make --eval=x test'"
out=$(tguard "go test ./pkg -run X -toolexec=evil")
case $out in *"-toolexec=evil"*"go test"*"ask the owner"*) pass "targeted guard: the refusal names the argument and the runner" ;;
  *) fail "targeted guard: the refusal does not name the argument: $out" ;; esac
# The safe forms pass: test selection, verbosity, parallelism, plain paths inside the project, pipes, redirects inside.
tpassed "go test ./pkg -run TestX -count=1 -v" "go test -race -short ./..." "go test ./... -run 'TestA|TestB'" \
  "go test ./pkg --run TestX" "go vet ./..." "gofmt -l main.go" "gofmt -w ./pkg/x.go" \
  "pytest tests/test_x.py -k 'a and not b' -x -q" "pytest -xvs tests/" "pytest tests/test_x.py::test_a -k y" \
  "python -m pytest tests/ -k y" "uv run pytest tests/ -q" "npm test" "npm run lint" "pnpm test" "yarn test" \
  "cargo test parser --release" "cargo fmt --check" "make test" "make -j4 test" "make -k -j 8 test" "ruff check src/" \
  "ruff format --check src" "go test ./pkg > out.txt 2>&1" "go test ./... | tail -5" "cd pkg && go test ./..." \
  "pytest $tproj/tests/test_x.py" "go test -coverprofile=c.out ./..." "make lint" "echo \$HOME" "ls -la"
expect "targeted guard: without the key a runner's options are not checked" "status=0" \
  "$(tguard "make --eval=x test" "$twork/plain.json" | tail -n 1)"
expect "targeted guard: \"guard\": false keeps the targeted check" "status=2" "$(tguard "make --eval=x test" "$twork/off.json" | tail -n 1)"
expect "targeted guard: a runner outside the targeted forms is not checked" "status=0" "$(tguard "cargo build --config x" | tail -n 1)"
# Review round 2: a second make target, response files, variables exported earlier in the line, the exact
# configured commands outside the project, an unreadable config, a crash.
trefused "make test deploy" "make test release" "make -j4 test deploy" "pytest @args.txt" "pytest tests/ -k @args.txt" \
  "pytest tests/ -k@args.txt" "pytest tests/ --tb=@x" "go test ./pkg @args" "cargo test @args" "ruff check @args" "npm test @args" \
  "export MAKEFLAGS=--eval=x; make test" "export GOFLAGS=-toolexec=x && go test ./..." "declare -x MAKEFLAGS=x; make test" \
  "set -a; MAKEFLAGS=x; make test" "set -o allexport; MAKEFLAGS=x; make test" "MAKEFLAGS=x; make test" \
  "typeset -x MAKEFLAGS=x; make test" "readonly MAKEFLAGS=x; make test" "cd /tmp && make lint" "make lint > /tmp/x"
tpassed "set -e; make test" "set -euo pipefail; go test ./..." "npm run lint src"
# Review round 3: wrapped or indirect cd, export and source, other builtins that set variables, exec with
# redirections; the test harness options after cargo test -- and go test -args.
trefused "builtin cd /tmp; make test" "command cd /tmp; make test" "eval cd /tmp; make test" "eval 'cd /tmp'; make test" \
  "builtin pushd /tmp; make test" "builtin export MAKEFLAGS=x; make test" "command export MAKEFLAGS=x; make test" \
  "builtin declare -x MAKEFLAGS=x; make test" "source ./env.sh; make test" ". ./env.sh; make test" \
  "read PATH <<< ./bin; make test" "printf -v PATH %s ./bin; make test" "readarray -t PATH < f; make test" \
  "mapfile -t PATH < f; make test" "let x=1; make test" "getopts ab PATH; make test" "exec > /tmp/x; make test" \
  "exec 2>/dev/null; make test" "make test; builtin cd /tmp" "cargo test -- --logfile /tmp/x" "cargo test -- --format json" \
  "cargo test -- -Z unstable-options" "cargo test -- --test-threads" "go test ./pkg -args -test.testlogfile=/tmp/x" \
  "go test ./pkg -args -test.run" "go test ./pkg -args ./other"
tpassed "printf '%s' x; make test" "echo x && make test" "cargo test -- --nocapture" \
  "cargo test parser -- --test-threads=1 --exact" "cargo test -- --ignored" "cargo test -- --include-ignored --show-output" \
  "cargo test -- parser" "go test ./pkg -args -test.v" "go test ./pkg -args -test.run=X -test.count=1"
# Review round 4: a value given as a separate word may not start with - or + (pytest reads -p anywhere before
# its own parser, cargo may read the word as its own option); go packages are relative paths, not import paths
# (std, a dependency); --test-threads takes 1 to 256.
trefused "python -m pytest tests/ -k -p evil" "python -m pytest tests/ -k -pevil" "pytest tests/ --tb -pevil" \
  "pytest tests/ -m -p evil" "pytest tests/ -r -p" "pytest tests/ --maxfail -p evil" "pytest tests/ --durations -pevil" \
  "python -m pytest tests/ -n -p evil" "pytest tests/ -k +x" "cargo test --test -Zx" "cargo test -p --config x" \
  "cargo test -F --config=x" "cargo test --features -Zx" "go test ./pkg -run -toolexec=x" \
  "cargo test -- --test-threads -x" "go test ./pkg -args -test.run -x" \
  "go test std" "go test golang.org/x/tools/..." "go test all" "go test pkg" "go vet fmt" "go test ./pkg cmd/go" \
  "cargo test -- --test-threads=0" "cargo test -- --test-threads=257" "cargo test -- --test-threads=x" \
  "cargo test -- --test-threads 1x" "cargo test -- --test-threads=+4"
tpassed "pytest tests/ -k foo" "pytest tests/ -k=-slow" "pytest tests/ -kslow" "go test ./pkg -run=-x" \
  "go test ." "go test ./pkg/..." "go vet ./pkg" "go test ./pkg ./..." "cargo test -- --test-threads 4" \
  "cargo test -- --test-threads=256" "cargo test -p mycrate" "make -j 4 test"
# #105: a bundled short flag's hint names the flag letter, not the bundle; a go package word starting with
# - or + is refused as an option, not as an import path; .. is the parent of the worktree root, so it and
# ../... are refused there, while .. from a subdirectory is the worktree root.
thint() { # thint NAME COMMAND WANTED UNWANTED: the refusal of COMMAND holds WANTED and not UNWANTED
  local out
  out=$(tguard "$2")
  case $out in *"$4"*) fail "targeted guard: $1 ($out)" ;;
    *"$3"*"status=2") pass "targeted guard: $1" ;;
    *) fail "targeted guard: $1 ($out)" ;; esac
}
thint "a bundled flag's hint names the flag letter" "pytest tests/ -vk -p" "attach it, -k=...)" "-vk=..."
thint "a bundled flag without its value names the flag letter" "pytest tests/ -vk" "-vk needs a value for -k" "import path"
thint "a go package starting with + is refused as an option" "go test +x" "+x is not on the safe list" "import path"
thint "a go package - is refused as an option" "go test ./pkg -" "- is not on the safe list" "import path"
trefused "go test .." "go test ../..." "go vet .."
expect "targeted guard: go test .. from a subdirectory (the worktree root) passes" "status=0" \
  "$(tguard "go test .." "" "$tproj/tests" | tail -n 1)"
printf '{"targeted": ["make test"], broken\n' >"$twork/broken.json"
out=$(tguard "make test --eval=x" "$twork/broken.json")
case $out in *"ask the owner"*"status=2") pass "targeted guard: an unreadable config with targeted fails closed" ;;
  *) fail "targeted guard: an unreadable config with targeted lets it pass ($out)" ;; esac
tcrash=$(printf '{"tool_name": "Bash", "cwd": 123, "tool_input": {"command": "make test --eval=x"}}' |
  (cd "$tproj" && CLAUDE_PROJECT_DIR="$twork/proj" "$plugin/hooks/guard-role.sh" 2>&1 >/dev/null); echo "status=$?")
case $tcrash in *"cannot check"*"ask the owner"*"status=2") pass "targeted guard: a crash while checking refuses the call" ;;
  *) fail "targeted guard: a crash while checking does not refuse ($tcrash)" ;; esac

# permissions.sh: an allow rule per accepted entry, no ask rules for runner options; refused entries with the reason.
cat >"$twork/entries.json" <<'JSON'
{"base_branch": "main", "fast_check": "make lint", "checks": ["make check"],
 "targeted": ["go test ./", "pytest tests/", "gofmt  -l", "make test", "npm run lint", "cargo fmt --check",
              "make", "go", "npm run", "./make test", "/usr/bin/go test", "python -c x", "python script.py", "node x.js",
              "bash -c x", "sh x.sh", "git stash", "npx prettier", "find . -name x", "go run ./x", "go test -toolexec=x",
              "make test CC=x", "pytest; rm -rf x", "go test $(x)", "go test ./*", "make -s", "make -j", "npm run --silent",
              "pytest @args", ""]}
JSON
tclaude="$twork/proj/.claude"
tenv() { local c=$1; shift; (cd "$twork/proj" && DEV_LOOP_HOME="$twork/home" DEV_LOOP_CONFIG="$c" "$@" 2>&1); }
tperm() { local c=$1; shift; tenv "$c" "$plugin/scripts/permissions.sh" "$@"; }
tdoctor() { tenv "$1" "$plugin/scripts/doctor.sh" | grep -v TMPDIR; }
trules() { # trules FILE LIST: the rules of permissions.LIST in FILE, one per line
  bash -c '. "$1/scripts/lib/common.sh" && . "$1/scripts/lib/permissions.sh" && dl_perm_rules "$2" "$3"' _ "$plugin" "$1" "$2"
}
tperm "$twork/plain.json" --apply >/dev/null
cp "$tclaude/settings.json" "$twork/plain-settings.json"
expect "targeted: without the key no runner rule is written" "" \
  "$(trules "$tclaude/settings.json" allow | grep -E '^Bash\((go|pytest|gofmt|npm|cargo) ')"
out=$(tperm "$twork/entries.json")
cmp -s "$tclaude/settings.json" "$twork/plain-settings.json" && pass "targeted: the dry run changes nothing" ||
  fail "targeted: the dry run changed the shared settings"
for line in "+ allow Bash(go test ./*)" "+ allow Bash(pytest tests/*)" "+ allow Bash(gofmt -l *)" "+ allow Bash(make test *)" \
  "+ allow Bash(npm run lint *)" "+ allow Bash(cargo fmt --check *)"; do
  printf '%s\n' "$out" | grep -qF ".claude/settings.json: $line" && pass "targeted: the dry run lists $line" ||
    fail "targeted: the dry run does not list $line ($out)"
done
expect "targeted: no ask rule is written for runner options" "" "$(printf '%s\n' "$out" | grep -E '\+ ask Bash\((go|make|npm|pytest|cargo)')"
for pair in "make|target" "go|accepted runner form" "npm run|script" "./make test|path" "/usr/bin/go test|path" \
  "python -c x|interpreter" "python script.py|interpreter" "node x.js|interpreter" "bash -c x|shell" "sh x.sh|shell" \
  "git stash|git" "npx prettier|npx" "find . -name x|accepted runner form" "go run ./x|accepted runner form" \
  "go test -toolexec=x|-toolexec=x" "make test CC=x|CC=x" "pytest; rm -rf x|metacharacters" 'go test $(x)|metacharacters' \
  "go test ./*|metacharacters" "make -s|plain name" "make -j|plain name" "npm run --silent|plain name" "pytest @args|@"; do
  entry=${pair%|*}
  printf '%s\n' "$out" | grep -F "targeted \"$entry\" not written: " | grep -qF -- "${pair#*|}" &&
    pass "targeted: the entry \"$entry\" is refused with the reason (${pair#*|})" ||
    fail "targeted: no refusal with the reason for \"$entry\" ($out)"
done
for rule in "Bash(make -s *)" "Bash(make -j *)" "Bash(npm run --silent *)" "Bash(make *)" "Bash(go *)" "Bash(npm run *)" "Bash(./make test *)" "Bash(python -c x *)" "Bash(bash -c x *)" \
  "Bash(git stash *)" "Bash(npx prettier *)" "Bash(go run ./x *)" "Bash( *)"; do
  printf '%s\n' "$out" | grep -qF -- "+ allow $rule" && fail "targeted: the refused rule $rule is listed" ||
    pass "targeted: the refused rule $rule is not listed"
done
for nojq in "" 1; do
  label=${nojq:+ (python3)}
  cp "$twork/plain-settings.json" "$tclaude/settings.json"
  DEV_LOOP_NO_JQ=$nojq tperm "$twork/entries.json" --apply >/dev/null
  expect "targeted: --apply writes the six accepted rules$label" 6 \
    "$(trules "$tclaude/settings.json" allow | grep -cE '^Bash\((go test|pytest|gofmt|make test|npm run lint|cargo fmt)')"
  expect "targeted: a second run adds nothing$label" "permissions: complete" \
    "$(DEV_LOOP_NO_JQ=$nojq tperm "$twork/entries.json" --apply | tail -n 1)"
  expect "targeted: no rule is written twice$label" "" "$(trules "$tclaude/settings.json" allow | sort | uniq -d)"
  expect "targeted: the targeted rules are not in the local settings$label" "" \
    "$(trules "$tclaude/settings.local.json" allow | grep -F 'go test')"
done
# Without python3 no entry is written: the guard that checks their arguments runs on python3. The PATH holds
# links to every program of this PATH but python*.
tnopy="$twork/nopy"
mkdir -p "$tnopy"
tifs=$IFS
IFS=:
for tdir in $PATH; do
  for tprog in "$tdir"/*; do
    case ${tprog##*/} in python*) continue ;; esac
    [ -x "$tprog" ] && [ ! -e "$tnopy/${tprog##*/}" ] && ln -s "$tprog" "$tnopy/${tprog##*/}"
  done
done
IFS=$tifs
cp "$twork/plain-settings.json" "$tclaude/settings.json"
out=$(PATH="$tnopy" tperm "$twork/entries.json")
printf '%s\n' "$out" | grep -qF 'targeted "make test" not written: the guard that checks its arguments needs python3' &&
  pass "targeted: without python3 an entry is refused with the reason" || fail "targeted: no python3 refusal ($out)"
expect "targeted: without python3 no targeted rule is listed" "" "$(printf '%s\n' "$out" | grep -F '+ allow Bash(make test *)')"
tperm "$twork/entries.json" --apply >/dev/null

# doctor: quiet about the rules permissions.sh wrote; a note per wildcard allow rule for a runner, an interpreter
# or a git subcommand with destructive options, in either project file, with the reason; refused entries noted.
expect "targeted: doctor notes no wildcard for the rules permissions.sh wrote" "" "$(tdoctor "$twork/entries.json" | grep 'is a wildcard')"
expect "targeted: doctor notes each refused targeted entry" 23 \
  "$(tdoctor "$twork/entries.json" | grep -c '^note    permissions: targeted ".*" not written: ')"
# tadd FILE RULE...: append the RULEs to permissions.allow of FILE.
tadd() {
  python3 -I -c 'import json, sys
d = json.load(open(sys.argv[1])); d.setdefault("permissions", {}).setdefault("allow", []).extend(sys.argv[2:])
json.dump(d, open(sys.argv[1], "w"))' "$@"
}
cp "$tclaude/settings.json" "$twork/entries-settings.json"
cp "$tclaude/settings.local.json" "$twork/entries-local.json"
out=$(tdoctor "$twork/plain.json")
printf '%s\n' "$out" | grep -F 'allow rule Bash(make test *) in .claude/settings.json is a wildcard: ' | grep -qF '"targeted"' &&
  pass "targeted: without the key doctor notes a runner rule the guard does not check" ||
  fail "targeted: no note for Bash(make test *) without the key ($out)"
tadd "$tclaude/settings.json" "Bash(make deploy *)"
tdoctor "$twork/entries.json" | grep -F 'allow rule Bash(make deploy *) in .claude/settings.json is a wildcard: ' |
  grep -qF 'no "targeted" entry lists' && pass "targeted: doctor says a runner wildcard runs what no entry lists" ||
  fail "targeted: the note for Bash(make deploy *) does not say it runs what no entry lists"
cp "$twork/plain-settings.json" "$tclaude/settings.json"
twild_list=("Bash(make *)" "Bash(go *)" "Bash(go:*)" "Bash(go test *)" "Bash(go env *)" "Bash(npm *)" "Bash(npm run *)"
  "Bash(npm test *)" "Bash(npx *)" "Bash(pnpm *)" "Bash(yarn *)" "Bash(cargo *)" "Bash(python *)" "Bash(python3 *)"
  "Bash(node *)" "Bash(uv run *)" "Bash(pytest *)" "Bash(bash *)" "Bash(sh *)" "Bash(git branch *)" "Bash(git checkout *)"
  "Bash(git restore *)" "Bash(git switch *)")
tlocal_list=("Bash(git stash *)" "Bash(git reset *)" "Bash(git clean *)")
tadd "$tclaude/settings.json" "${twild_list[@]}"
tadd "$tclaude/settings.local.json" "${tlocal_list[@]}"
out=$(tdoctor "$twork/plain.json")
for rule in "${twild_list[@]}"; do
  printf '%s\n' "$out" | grep -F "note    permissions: allow rule $rule in .claude/settings.json is a wildcard: " | grep -qE ': [a-z].{10,}' &&
    pass "targeted: doctor notes the wildcard $rule with its reason" || fail "targeted: no note for the wildcard $rule"
done
for rule in "${tlocal_list[@]}"; do
  printf '%s\n' "$out" | grep -qF "note    permissions: allow rule $rule in .claude/settings.local.json is a wildcard: " &&
    pass "targeted: doctor notes the wildcard $rule in the local file" || fail "targeted: no note for the wildcard $rule"
done
expect "targeted: one note per wildcard rule" $((${#twild_list[@]} + ${#tlocal_list[@]})) "$(printf '%s\n' "$out" | grep -c 'is a wildcard: ')"
printf '%s\n' "$out" | grep -F 'allow rule Bash(go env *)' | grep -q 'go env -w' &&
  printf '%s\n' "$out" | grep -F 'allow rule Bash(git stash *)' | grep -q 'drop' &&
  printf '%s\n' "$out" | grep -F 'allow rule Bash(python3 *)' | grep -q 'any code' &&
  pass "targeted: the reason names the dangerous form" || fail "targeted: the reasons do not name the dangerous form ($out)"
expect "targeted: a wildcard that is an accepted targeted rule is not noted" "" \
  "$(tdoctor "$twork/proj/.dev-loop.json" | grep -F 'allow rule Bash(npm test *)')"
tverdict=$(tdoctor "$twork/plain.json" | tail -n 1)
cp "$twork/plain-settings.json" "$tclaude/settings.json"
cp "$twork/entries-local.json" "$tclaude/settings.local.json"
expect "targeted: the wildcard notes add no problem to the doctor's verdict" "$(tdoctor "$twork/plain.json" | tail -n 1)" "$tverdict"
mkdir -p "$twork/home/.claude"
printf '{"permissions": {"allow": ["Bash(make *)"]}}\n' >"$twork/home/.claude/settings.json"
expect "targeted: the user's own settings are never read for wildcards" "" \
  "$(HOME="$twork/home" tdoctor "$twork/plain.json" | grep 'is a wildcard')"

cd "$work/project" || exit 1
# 34. Durable schedule (#111): schedule.sh keeps time-bound items in ~/.dev-loop/<repo>/schedule.md (paths.sh
# schedule), classifies them OVERDUE, DUE or UPCOMING in schedule.timezone, and the SessionStart hook, status.sh
# and doctor.sh show them when the config has "schedule". Without the key the hook is silent and nothing changes.
swork="$work/sched"
git init -q --bare "$swork/origin.git"
git clone -q "$swork/origin.git" "$swork/sched" 2>/dev/null
cd "$swork/sched" || exit 1
printf '# Project\n' >CLAUDE.md
printf '{"base_branch": "main", "fast_check": "true", "checks": ["true"]}\n' >.dev-loop.json
git add . && git commit -q -m "chore: start" && git push -q -u origin main
sfile="$DEV_LOOP_HOME/sched/schedule.md"
ssched() { "$plugin/scripts/schedule.sh" "$@"; }
shook() { echo '{"hook_event_name":"SessionStart"}' | CLAUDE_PROJECT_DIR="$swork/sched" "$plugin/hooks/session-start.sh"; }
sjson_schedule() { "$plugin/scripts/status.sh" --json --no-gh | python3 -I -c 'import json, sys; print(json.dumps(json.load(sys.stdin).get("schedule", "absent")))'; }
expect "schedule: paths.sh schedule names the file under the loop's state dir" "$sfile" "$("$plugin/scripts/paths.sh" schedule)"
ssched --help | grep -q '^Usage: schedule.sh add' && pass "schedule: --help prints the usage" || fail "schedule: no usage on --help"

# Off by default: a due item in the file, but no "schedule" key: the hook prints nothing, status and doctor unchanged.
mkdir -p "$(dirname "$sfile")"
printf -- '- 2001-01-01 09:00 | #1 | - | long overdue\n' >"$sfile"
out=$(shook)
expect "schedule off: the SessionStart hook exits 0" 0 $?
expect "schedule off: the SessionStart hook prints nothing (no context added to projects without the key)" "" "$out"
expect "schedule off: status --json has no schedule key (the object is unchanged)" '"absent"' "$(sjson_schedule)"
"$plugin/scripts/status.sh" --no-gh | grep -q '^schedule' && fail "schedule off: status prints a schedule line" ||
  pass "schedule off: status prints no schedule line"
"$plugin/scripts/doctor.sh" 2>&1 | grep -qi 'schedule' && fail "schedule off: doctor mentions the schedule" ||
  pass "schedule off: doctor says nothing about the schedule"
rm -f "$sfile"

printf '{"base_branch": "main", "fast_check": "true", "checks": ["true"], "schedule": {"days": 7}}\n' >.dev-loop.json
git commit -q -am "chore: schedule on"
# Empty: no file and an empty file are both silent.
expect "schedule empty: check prints nothing without a file" "" "$(DEV_LOOP_NOW="2026-12-28 10:00" ssched check)"
expect "schedule empty: the hook prints nothing without a file" "" "$(DEV_LOOP_NOW="2026-12-28 10:00" shook)"
ssched list | grep -q '^no scheduled items' && pass "schedule empty: list says there are none" || fail "schedule empty: list output"

# add: valid items once, invalid ones refused with the file unchanged.
ssched add 2026-12-27 18:00 '#5' - rerun the nightly import check >/dev/null
ssched add 2026-12-28 09:30 12 business measure latency again >/dev/null
ssched add 2026-12-28 11:00 - business open-hours run >/dev/null
ssched add 2027-01-03 08:00 '#7' - re-measure after new year >/dev/null
ssched add 2027-01-05 08:00 '#8' - beyond the horizon >/dev/null
out=$(ssched add 2026-12-28 09:30 '#12' business measure latency again)
case $out in "already scheduled"*) pass "schedule add: the same item twice is written once" ;; *) fail "schedule add: duplicate ($out)" ;; esac
expect "schedule add: one line per distinct item" 1 "$(grep -c 'measure latency again' "$sfile")"
before=$(cat "$sfile")
ssched add 2026-12-28 10:00 '#1' - "tab$(printf '\t')inside" >/dev/null 2>&1
expect "schedule add: refuses a tab in a field (it would split the rows)" 2 $?
for bad in "2026-02-30 10:00 #1 -" "2026-12-28 24:00 #1 -" "2026-12-28 9:30 #1 -" "2026-12-28 10:00 x1 -" "2026-12-28 10:00 #1 two|words"; do
  # shellcheck disable=SC2086  # the fields are split on purpose
  ssched add $bad "do something" >/dev/null 2>&1
  expect "schedule add: refuses \"$bad\" (exit 2)" 2 $?
done
expect "schedule add: refused items leave the file unchanged" "$before" "$(cat "$sfile")"

# check: classes at a fixed clock, across a month and year boundary; LATER items are not shown.
out=$(DEV_LOOP_NOW="2026-12-28 10:00" ssched check)
printf '%s\n' "$out" | grep -q '^OVERDUE  2026-12-27 18:00 | #5 | - | rerun the nightly import check' &&
  pass "schedule check: an item of an earlier day is OVERDUE" || fail "schedule check: no OVERDUE ($out)"
printf '%s\n' "$out" | grep -q '^DUE      2026-12-28 09:30 | #12 | business | measure latency again' &&
  pass "schedule check: an item earlier today is DUE" || fail "schedule check: no DUE ($out)"
printf '%s\n' "$out" | grep -q '^UPCOMING 2026-12-28 11:00 | - | business | open-hours run' &&
  pass "schedule check: an item later today is UPCOMING, not due" || fail "schedule check: later today ($out)"
printf '%s\n' "$out" | grep -q '^UPCOMING 2027-01-03 08:00 | #7' &&
  pass "schedule check: an item within the days across the new year is UPCOMING" || fail "schedule check: horizon over the year end ($out)"
printf '%s\n' "$out" | grep -q 'beyond the horizon' && fail "schedule check: shows an item past schedule.days" ||
  pass "schedule check: an item past schedule.days is not shown"
printf '%s\n' "$(DEV_LOOP_NOW="2026-12-28 10:00" ssched check --days 8)" | grep -q 'beyond the horizon' &&
  pass "schedule check: --days widens the horizon" || fail "schedule check: --days ignored"
expect "schedule check: items in time order" "OVERDUE DUE UPCOMING UPCOMING" "$(printf '%s\n' "$out" | awk 'NR > 1 { printf "%s%s", s, $1; s = " " }')"

# A malformed hand edit is ignored, named on stderr, and does not hide the other items.
printf -- '- 2026-13-01 10:00 | #9 | - | bad month\n- tomorrow | #9 | - | no date\n' >>"$sfile"
out=$(DEV_LOOP_NOW="2026-12-28 10:00" ssched check 2>"$swork/err")
printf '%s\n' "$out" | grep -q 'bad month\|no date' && fail "schedule malformed: a malformed line is shown as an item" ||
  pass "schedule malformed: malformed lines are not items"
expect "schedule malformed: the other items still show" 4 "$(printf '%s\n' "$out" | grep -c '^[A-Z]')"
grep -q 'malformed lines ignored: 9, 10' "$swork/err" && pass "schedule malformed: stderr names the ignored lines" ||
  fail "schedule malformed: no warning ($(cat "$swork/err"))"

# The SessionStart hook puts the items and what to do into the context.
out=$(DEV_LOOP_NOW="2026-12-28 10:00" shook)
expect "schedule hook: exits 0 with items" 0 $?
printf '%s\n' "$out" | grep -q '^OVERDUE  2026-12-27 18:00' && printf '%s\n' "$out" | grep -q '^UPCOMING 2027-01-03' &&
  pass "schedule hook: prints the due and upcoming items" || fail "schedule hook: items missing ($out)"
printf '%s\n' "$out" | grep -q 'first.*in-session timer' && pass "schedule hook: says to do the due items first and re-create timers" ||
  fail "schedule hook: no instruction ($out)"

# status.sh and doctor.sh show the overdue items.
sj=$(DEV_LOOP_NOW="2026-12-28 10:00" sjson_schedule)
expect "schedule status: --json counts overdue, due and upcoming" "1 1 2" \
  "$(printf '%s' "$sj" | python3 -I -c 'import json, sys; s = json.load(sys.stdin); print(s["overdue"], s["due"], s["upcoming"])')"
expect "schedule status: --json item fields" "OVERDUE 2026-12-27 18:00 5 None rerun the nightly import check" \
  "$(printf '%s' "$sj" | python3 -I -c 'import json, sys; i = json.load(sys.stdin)["items"][0]; print(i["class"], i["time"], i["ticket"], i["window"], i["what"])')"
out=$(DEV_LOOP_NOW="2026-12-28 10:00" "$plugin/scripts/status.sh" --no-gh)
printf '%s\n' "$out" | grep -q '^schedule: 1 overdue, 1 due, 2 upcoming' && printf '%s\n' "$out" | grep -q '^  OVERDUE 2026-12-27 18:00' &&
  pass "schedule status: the text names the overdue item" || fail "schedule status: text ($out)"
expect "schedule status: the verdict stays the last line" verdict "$(printf '%s\n' "$out" | tail -n 1 | cut -d: -f1)"
out=$(DEV_LOOP_NOW="2026-12-28 10:00" "$plugin/scripts/doctor.sh" 2>&1)
printf '%s\n' "$out" | grep -q '^note    schedule: overdue since 2026-12-27 18:00: #5 rerun the nightly import check' &&
  pass "schedule doctor: notes the overdue item" || fail "schedule doctor: no overdue note ($out)"
printf '%s\n' "$out" | grep -q '^note    schedule: line 9 .* ignored' && pass "schedule doctor: notes a malformed line" ||
  fail "schedule doctor: no malformed note"
printf '%s\n' "$out" | grep -q '^note    schedule: overdue.*#12' && fail "schedule doctor: a due item (today) is noted as overdue" ||
  pass "schedule doctor: only overdue items are noted"

# done: by line, by ticket; done items leave check; nothing to mark is exit 1.
line=$(grep -n 'rerun the nightly' "$sfile" | cut -d: -f1)
ssched "done" "$line" >/dev/null
grep -q '^- \[x\] 2026-12-27 18:00 | #5' "$sfile" && pass "schedule done: marks the item on that line done" || fail "schedule done: by line"
ssched "done" '#12' >/dev/null
out=$(DEV_LOOP_NOW="2026-12-28 10:00" ssched check 2>/dev/null)
printf '%s\n' "$out" | grep -q 'nightly\|latency' && fail "schedule done: done items still show in check" ||
  pass "schedule done: done items leave check"
ssched "done" '#12' >/dev/null 2>&1
expect "schedule done: nothing left to mark is exit 1" 1 $?
ssched "done" 1 >/dev/null 2>&1
expect "schedule done: a line that is not a pending item is exit 1" 1 $?

# A hand edit without a final newline: the next add starts its own line, so both items fire.
rm -f "$sfile"
printf -- '- 2026-12-28 08:00 | - | - | hand edited' >"$sfile"
ssched add 2026-12-28 09:00 - - added after >/dev/null
out=$(DEV_LOOP_NOW="2026-12-28 10:00" ssched check 2>/dev/null)
printf '%s\n' "$out" | grep -q '| hand edited (line 1)' && printf '%s\n' "$out" | grep -q '| added after (line 2)' &&
  pass "schedule add: an item added to a file without a final newline is its own line" ||
  fail "schedule add: glued onto the last line ($out)"

# Time zone: "now" is read in schedule.timezone. An item at the current clock time of UTC+13 is an hour past in
# UTC+14 (due or overdue) and still a day ahead in UTC-12 (upcoming).
rm -f "$sfile"
# shellcheck disable=SC2046  # date and time are two arguments
ssched add $(TZ=Etc/GMT-13 date '+%Y-%m-%d %H:%M') - - zone probe >/dev/null
stz() { # stz ZONE: the class of the probe item with schedule.timezone ZONE
  printf '{"base_branch": "main", "checks": ["true"], "schedule": {"timezone": "%s", "days": 3}}\n' "$1" >"$swork/tz.json"
  DEV_LOOP_CONFIG="$swork/tz.json" ssched check | awk '/zone probe/ { print $1 }'
}
case $(stz Etc/GMT-14) in DUE | OVERDUE) pass "schedule timezone: an hour-old item is due in UTC+14" ;;
  *) fail "schedule timezone: UTC+14 class '$(stz Etc/GMT-14)'" ;; esac
expect "schedule timezone: the same item is upcoming in UTC-12" UPCOMING "$(stz Etc/GMT+12)"
printf '{"base_branch": "main", "checks": ["true"], "schedule": {"timezone": "Not/AZone"}}\n' >"$swork/tz.json"
DEV_LOOP_CONFIG="$swork/tz.json" "$plugin/scripts/doctor.sh" 2>&1 | grep -q '^MISSING schedule.timezone: "Not/AZone"' &&
  pass "schedule timezone: doctor reports an unknown zone" || fail "schedule timezone: doctor accepts an unknown zone"
# An unknown zone silently reads the clock in UTC: check, the hook and status must say so.
DEV_LOOP_CONFIG="$swork/tz.json" ssched check 2>&1 >/dev/null | grep -q 'warning: schedule.timezone "Not/AZone" is not a known time zone' &&
  pass "schedule timezone: check warns about an unknown zone" || fail "schedule timezone: check is silent about an unknown zone"
echo '{}' | DEV_LOOP_CONFIG="$swork/tz.json" CLAUDE_PROJECT_DIR="$swork/sched" "$plugin/hooks/session-start.sh" 2>/dev/null |
  grep -q 'warning: schedule.timezone "Not/AZone"' && pass "schedule timezone: the hook's output carries the warning" ||
  fail "schedule timezone: the hook does not warn about an unknown zone"
DEV_LOOP_CONFIG="$swork/tz.json" "$plugin/scripts/status.sh" --no-gh | grep -q '^schedule: .*warning: not a known time zone' &&
  pass "schedule timezone: status warns about an unknown zone" || fail "schedule timezone: status is silent about an unknown zone"
cd "$work/project" || exit 1
# 35. Schedule windows and the overdue safety net (#114): schedule.windows names windows ("Mon-Fri 09:30-16:00",
# in schedule.timezone); add and check warn about an item outside its window. check --overdue prints only the
# overdue items (exit 1 when there are any), and --issue opens or updates one issue labelled scheduled-due.
wwork="$work/win"
git init -q --bare "$wwork/origin.git"
git clone -q "$wwork/origin.git" "$wwork/win" 2>/dev/null
cd "$wwork/win" || exit 1
printf '{"base_branch": "main", "checks": ["true"], "schedule": {}}\n' >.dev-loop.json
git add . && git commit -q -m "chore: start" && git push -q -u origin main
wfile="$DEV_LOOP_HOME/win/schedule.md"
wsched() { "$plugin/scripts/schedule.sh" "$@"; }
# wadd DATE TIME WINDOW: add an item tagged WINDOW and print what add says on stderr (its warnings).
wadd() { wsched add "$1" "$2" - "$3" "item at $1 $2 in $3" 3>&1 1>/dev/null 2>&3; }

# Without schedule.windows a tag is only a label: no warning, whatever the time (projects without the key unchanged).
expect "windows off: a tagged item is not checked without schedule.windows" "" "$(wadd 2027-01-02 03:00 business)"
rm -f "$wfile"

printf '%s\n' '{"base_branch": "main", "checks": ["true"], "schedule": {"timezone": "UTC", "windows": {' \
  '"business": "Mon-Fri 09:30-16:00", "night": "Fri 22:00-02:00", "broken": "Mon-Fry 09:00-17:00"}}}' >.dev-loop.json
# 2026-12-28 is a Monday, 2026-12-31 a Thursday, 2027-01-01 a Friday, 2027-01-02 a Saturday.
expect "windows: an item inside its window gets no warning" "" "$(wadd 2026-12-28 09:30 business)"
wadd 2026-12-28 16:00 business | grep -q 'outside window business (Mon-Fri 09:30-16:00)' &&
  pass "windows: the end of a window is outside it" || fail "windows: an item at the window's end is accepted"
wadd 2027-01-02 10:00 business | grep -q 'outside window business' &&
  pass "windows: a Saturday is outside Mon-Fri (weekday across the year end)" || fail "windows: Saturday accepted in Mon-Fri"
expect "windows: Friday 23:00 is inside Fri 22:00-02:00" "" "$(wadd 2027-01-01 23:00 night)"
expect "windows: Saturday 01:30 is inside Fri 22:00-02:00 (across midnight)" "" "$(wadd 2027-01-02 01:30 night)"
wadd 2026-12-31 23:00 night | grep -q 'outside window night' &&
  pass "windows: Thursday night is outside a Friday-night window" || fail "windows: Thursday accepted in a Friday window"
wadd 2027-01-02 02:30 night | grep -q 'outside window night' &&
  pass "windows: after the end past midnight is outside" || fail "windows: Saturday 02:30 accepted in Fri 22:00-02:00"
wadd 2026-12-28 10:00 broken | grep -q 'window broken is not .*"Mon-Fry 09:00-17:00"' &&
  pass "windows: a malformed window is named, not silently accepted" || fail "windows: no warning for a malformed window"
grep -q 'item at 2026-12-28 16:00 in business' "$wfile" && pass "windows: an item outside its window is still scheduled" ||
  fail "windows: an item outside its window was not written"

# check shows the warning under the item it concerns, not under the others.
out=$(DEV_LOOP_NOW="2026-12-28 12:00" wsched check --days 7 2>/dev/null)
printf '%s\n' "$out" | grep -A1 '2026-12-28 16:00 | - | business' | grep -q 'outside window business' &&
  pass "windows check: the warning follows the item outside its window" || fail "windows check: no warning ($out)"
printf '%s\n' "$out" | grep -A1 '2026-12-28 09:30 | - | business' | tail -n 1 | grep -q 'outside' &&
  fail "windows check: a warning under an item inside its window" || pass "windows check: no warning under an item inside its window"

# doctor notes an item whose tag names no window.
wsched add 2026-12-29 10:00 - lunch "unknown tag" >/dev/null 2>&1
DEV_LOOP_NOW="2026-12-28 12:00" "$plugin/scripts/doctor.sh" 2>&1 | grep -q '^note    schedule: line [0-9]* uses window lunch, which schedule.windows does not name' &&
  pass "windows doctor: an unknown window tag is a note" || fail "windows doctor: no note for an unknown tag"

# --overdue: only the overdue items, exit 1; none overdue is silent, exit 0.
rm -f "$wfile"
wsched add 2026-12-27 09:00 '#3' - overdue one >/dev/null
wsched add 2026-12-28 08:00 '#4' - due today >/dev/null
wsched add 2026-12-29 08:00 '#5' - upcoming >/dev/null
out=$(DEV_LOOP_NOW="2026-12-28 12:00" wsched check --overdue 2>/dev/null)
expect "overdue: exit 1 when an item is overdue" 1 $?
expect "overdue: prints only the overdue items (not due or upcoming)" "OVERDUE  2026-12-27 09:00 | #3 | - | overdue one (line 4)" "$out"
out=$(DEV_LOOP_NOW="2026-12-27 12:00" wsched check --overdue 2>/dev/null)
expect "overdue: exit 0 when nothing is overdue" 0 $?
expect "overdue: prints nothing when nothing is overdue" "" "$out"

# --issue, with a fake GitHub that has no scheduled-due label yet: one issue opened, then updated, never a second.
export FAKE_GH_DIR="$wwork/gh"
wissue() { DEV_LOOP_NOW="$1" wsched check --overdue --issue >/dev/null 2>&1; }
wissue "2026-12-27 12:00"
expect "overdue issue: nothing overdue opens nothing" 0 "$(cat "$FAKE_GH_DIR/calls.log" 2>/dev/null | grep -c 'issue create')"
wissue "2026-12-28 12:00"
expect "overdue issue: the run exits 1 (items overdue)" 1 $?
expect "overdue issue: one issue opened" 1 "$(grep -c 'gh issue create' "$FAKE_GH_DIR/calls.log")"
grep -q 'scheduled-due' "$FAKE_GH_DIR/issues/1.labels" && pass "overdue issue: labelled scheduled-due (label created first)" ||
  fail "overdue issue: not labelled ($(cat "$FAKE_GH_DIR/calls.log"))"
grep -q 'overdue one' "$FAKE_GH_DIR/issues/1.body" && pass "overdue issue: the body lists the overdue item" ||
  fail "overdue issue: body ($(cat "$FAKE_GH_DIR/issues/1.body"))"
wissue "2026-12-30 12:00"
expect "overdue issue: the next run opens no second issue" 1 "$(grep -c 'gh issue create' "$FAKE_GH_DIR/calls.log")"
grep -q 'due today' "$FAKE_GH_DIR/issues/1.body" && pass "overdue issue: the next run updates the open issue's list" ||
  fail "overdue issue: not updated ($(cat "$FAKE_GH_DIR/issues/1.body"))"
# A failed filing (an expired token) must not look like "overdue and filed": exit 2, on update and on create.
FAKE_GH_FAIL_ISSUE=1 wissue "2026-12-30 12:00"
expect "overdue issue: a failed update exits 2, not 1" 2 $?
export FAKE_GH_DIR="$wwork/gh-fail"
FAKE_GH_FAIL_ISSUE=1 wissue "2026-12-30 12:00"
expect "overdue issue: a failed create exits 2, not 1" 2 $?
export FAKE_GH_DIR="$work/gh"
cd "$work/project" || exit 1

# 36. doctor outside a git repository (#129): it says what to do, also for a new project, and exits 1.
mkdir -p "$work/no-repo"
out=$(cd "$work/no-repo" && GIT_CEILING_DIRECTORIES="$work" "$plugin/scripts/doctor.sh" 2>&1)
expect "doctor outside a git repository exits 1" 1 $?
expect "doctor outside a git repository says what to do, also for a new project" \
  "MISSING a git repository (run inside the project; for a new project, create the repository and its GitHub remote, then run the setup skill)" \
  "$(echo "$out" | grep -F 'a git repository')"

# 37. Stacked branches and union logs (#152): with merge.union_files, a branch stacked on an earlier branch of
# the train replays only its own commits, so an entry of the lower branch is in the log once, and the gate names
# the commits it leaves out. All other commits replay: when the lower branch merged in an earlier train, a double
# entry stops the train and names the file, and no change is lost after a revert or with a -vN branch. Different
# entries that have equal lines stay whole.
swork="$work/stacked"
git init -q --bare "$swork/origin.git"
git clone -q "$swork/origin.git" "$swork/stackproj" 2>/dev/null
cd "$swork/stackproj" || exit 1
printf '{"base_branch": "main", "checks": [{"name": "unit", "command": "true", "heavy": false}]}\n' >.dev-loop.json
printf '{"base_branch": "main", "checks": [{"name": "unit", "command": "true", "heavy": false}], "merge": {"union_files": ["CHANGELOG.md", "DECISIONS.md"]}}\n' \
  >"$swork/union.json"
printf '# Changelog\n\n## Unreleased\n\n- start\n' >CHANGELOG.md
printf '# Decisions\n\n## start\n\n- **Alternatives:** none.\n' >DECISIONS.md
git add . && git commit -q -m "chore: start" && git push -q -u origin main
export FAKE_GH_DIR="$swork/gh"
sgate() { DEV_LOOP_CONFIG="$swork/union.json" "$plugin/scripts/gate-train.sh" "$@" 2>&1; }
smerge() { DEV_LOOP_CONFIG="$swork/union.json" "$plugin/scripts/merge-train.sh" "$@" 2>&1; }
slanded() { sgate "$@" >/dev/null && smerge "$@" >/dev/null && ssync; } # gate, merge and pull a train
ssync() { git fetch -q --prune origin && git checkout -q main && git merge -q --ff-only origin/main; }
snotes() { # snotes BRANCH [LINE]: the notes of BRANCH, with LINE at the end
  mkdir -p "$("$plugin/scripts/paths.sh" notes-dir)" &&
    printf 'feat: %s\n\nCloses #1\n\n%s\n' "$1" "${2:-}" >"$("$plugin/scripts/paths.sh" notes "$1")"
}
sadd() { # sadd TEXT: put the changelog entry TEXT at the top of the Unreleased section
  awk -v e="- $1" '{ print } /^## Unreleased$/ { getline; print; print e }' CHANGELOG.md >"$swork/log" &&
    cat "$swork/log" >CHANGELOG.md
}
sentry() { # sentry NAME: commit a changelog entry, a decision that shares lines with the others, and a file
  sadd "$1" &&
    printf '\n## %s\n\n- **Decision:** %s\n- **Alternatives:** none.\n\n### Status\n\n- Accepted.\n' "$1" "$1" >>DECISIONS.md &&
    echo "$1" >"f-$1.txt" && git add . && git commit -q -m "feat: $1"
}
sbranch() { # sbranch BRANCH START ENTRY...: a branch from START with one commit for each entry, pushed, with notes
  local name=$1 entry
  git checkout -q -B "$name" "$2" && shift 2
  for entry in "$@"; do sentry "$entry"; done
  git push -q -u origin "$name" && git checkout -q main && snotes "$name"
}
slog() { # slog REF: the entries of both logs of REF, in order
  printf '%s / %s\n' "$(git show "$1:CHANGELOG.md" | sed -n 's/^- //p' | paste -sd' ' -)" \
    "$(git show "$1:DECISIONS.md" | sed -n 's/^## //p' | paste -sd' ' -)"
}
sreset() { # sreset: new logs on the base, so each scenario starts with one entry
  printf '# Changelog\n\n## Unreleased\n\n- start\n' >CHANGELOG.md &&
    printf '# Decisions\n\n## start\n' >DECISIONS.md && git commit -q -am "chore: new logs" && git push -q origin main
}
sgreen() { # sgreen DESCRIPTION LOGS BRANCH...: the train gates green and the logs at its top have these entries
  local what=$1 logs=$2
  shift 2
  out=$(sgate "$@")
  expect "$what" "0 TRAIN GREEN|$logs" "$? $(echo "$out" | tail -n 1)|$(slog "train-${!#}")"
}
sstops() { # sstops DESCRIPTION FILE BRANCH...: the gate stops at the last BRANCH and names the files FILE
  local what=$1 file=$2
  shift 2
  out=$(sgate "$@")
  expect "$what" "3|TRAIN conflict in: $file|TRAIN rebase conflict at ${!#}" \
    "$?|$(echo "$out" | tail -n 2 | paste -sd'|' -)"
}

# The lower branch is in the same train, not directly below the upper one; the train merges in two parts.
sbranch feat/a origin/main a1 a2
sbranch feat/b origin/feat/a b1 b2
sbranch feat/c origin/main c1
out=$("$plugin/scripts/gate-train.sh" feat/a feat/c feat/b 2>&1)
expect "stacked: without merge.union_files the train conflicts as before" "3 TRAIN rebase conflict at feat/c" \
  "$? $(echo "$out" | tail -n 1)"
sgreen "stacked: with the lower branch in the train, each entry is in the logs once" \
  "b2 b1 a2 a1 c1 start / start a1 a2 c1 b1 b2" feat/a feat/c feat/b
expect "stacked: the gate names the commits it leaves out" \
  "left out of feat/b: 2 commit(s) that an earlier branch of the train has: $(git log --reverse --format=%h \
    origin/main..origin/feat/a | paste -sd' ' -)" "$(echo "$out" | grep '^left out of ')"
expect "stacked: entries with equal lines stay whole" "6 5" \
  "$(git show train-feat/b:DECISIONS.md | grep -c '^- \*\*Alternatives:\*\* none\.$') $(git show train-feat/b:DECISIONS.md |
    grep -c '^- Accepted\.$')"
expect "stacked: the upper branch replays all of its own commits and no other" "feat: b1|feat: b2" \
  "$(git log --reverse --format=%s train-feat/c..train-feat/b | paste -sd'|' -)"
gated_tree=$(git rev-parse 'train-feat/b^{tree}')
"$plugin/scripts/open-pr.sh" feat/a >/dev/null 2>&1
GH_TOKEN=reviewer gh pr review feat/a --approve
FAKE_GH_REQUIRE_APPROVAL=1 smerge feat/a feat/c feat/b >/dev/null
expect "stacked: the merge stops after the first branch" 7 "$?"
smerge feat/c feat/b >/dev/null
expect "stacked: the rest of the train merges after the stop" 0 "$?"
ssync
expect "stacked: the merged tree is the gated tree" "$gated_tree" "$(git rev-parse 'origin/main^{tree}')"

# The lower branch merged by squash in an earlier train: its commits replay, and the double stops the train.
sreset
sbranch feat/d origin/main d1
git checkout -q -B feat/e origin/feat/d && sadd e1 && git commit -q -am "feat: e1" && git push -q -u origin feat/e &&
  git checkout -q main && snotes feat/e
sbranch feat/f origin/main f1
lower=$(git rev-parse origin/feat/d)
slanded feat/d feat/f
sstops "stacked: with the lower branch merged before, a double entry stops the train" "CHANGELOG.md DECISIONS.md" feat/e
git checkout -q -B feat/e-v2 feat/e && git rebase -q --onto origin/main "$lower" && git push -q -u origin feat/e-v2 &&
  git checkout -q main && snotes feat/e-v2
sgreen "stacked: after a rebase --onto, each entry is in the logs once" "e1 d1 f1 start / start d1 f1" feat/e-v2

# The lower branch gets a commit after the fork, and the upper one merges a newer base into itself.
sreset
sbranch feat/g origin/main g1
sbranch feat/h origin/feat/g h1
echo base >base.txt && git add . && git commit -q -m "chore: base file" && git push -q origin main
git checkout -q feat/h && git merge -q --no-edit origin/main && echo late >late.txt && git add . &&
  git commit -q -m "feat: late" && git push -q origin feat/h
git checkout -q feat/g && sentry g2 && git push -q origin feat/g && git checkout -q main
sbranch feat/i origin/main i1
sgreen "stacked: a lower branch that moved after the fork is in the logs once" \
  "g2 h1 g1 i1 start / start g1 g2 i1 h1" feat/g feat/i feat/h
expect "stacked: an upper branch that merged the base replays its own commits before and after the merge" \
  "feat: h1|feat: late" "$(git log --reverse --format=%s train-feat/i..train-feat/h | paste -sd'|' -)"

# The -v2 of the lower branch does not have s2: the upper branch still brings it.
sbranch feat/s origin/main s1 s2
sbranch feat/t origin/feat/s t1
sbranch feat/s-v2 origin/main s1
snotes feat/s-v2 "Supersedes \`feat/s\` at $(git rev-parse origin/feat/s) (re-pushed under a new name)."
sgreen "stacked: a commit that the -v2 of the lower branch dropped stays in the upper branch" \
  "t1 s2 s1 start / start s1 s2 t1" feat/s-v2 feat/t
expect "stacked: the file of the dropped commit is in the gated tree" s2 "$(git show train-feat/t:f-s2.txt)"
sgate feat/t feat/s | grep -qxF 'NOTE feat/s replays no commits: it adds nothing to the train' &&
  pass "stacked: the gate says when a branch replays no commits" || fail "stacked: no note for a branch without commits"

# The upper branch has the lower one's entry and its own in one commit, so no commit only repeats an entry.
sbranch feat/n origin/main n1
git checkout -q -B feat/o origin/main && sadd n1 && sadd o1 && git commit -q -am "feat: o" && git push -q -u origin feat/o &&
  git checkout -q main && snotes feat/o
sbranch feat/p origin/main p1
sstops "stacked: a repeated entry in a commit that also adds a new one stops the train" CHANGELOG.md feat/n feat/p feat/o
echo "$out" | grep -qxF 'TRAIN double entry in CHANGELOG.md: - n1' && pass "stacked: the double entry is named" ||
  fail "stacked: the double entry is not named: $out"

# The driver alone: the entry is below a released heading on the base now, so the headings do not match.
printf '## U\n\n- old\n' >"$swork/base" && printf '## U\n\n## 1.0\n\n- A\n  more\n- old\n' >"$swork/ours" &&
  printf '## U\n\n- A\n  more\n- old\n' >"$swork/theirs"
"$plugin/scripts/union-merge.sh" "$swork/base" "$swork/ours" "$swork/theirs" 2>/dev/null
expect "stacked: the driver stops when the base already has the full entry of the branch" "1|1" \
  "$?|$(grep -c '^- A$' "$swork/ours")"

# The lower branch merged and was reverted, then its file came back with one equal line: its commits replay.
sbranch feat/q origin/main q1
sbranch feat/r origin/feat/q r1
slanded feat/q
git revert --no-edit HEAD >/dev/null && printf 'q1\nother\n' >f-q1.txt && git add . &&
  git commit -q -m "feat: other q1" && git push -q origin main
sstops "stacked: the commits of a reverted lower branch are never dropped silently" f-q1.txt feat/r
export FAKE_GH_DIR="$work/gh"

# 38. Parallel parts (#151): tests/run-parts.sh runs the suites in parts at the same time; it is red when a part
# fails, dies or does not start and when a section ran in no part; all parts finish first. Here it runs a
# copy of itself on fake suites.
pwork="$work/parts"
mkdir -p "$pwork/tree/tests" "$pwork/tmp"
ln -s "$plugin/scripts" "$pwork/tree/scripts"
cp "$plugin/tests/run-parts.sh" "$pwork/tree/tests/run-parts.sh"
printf 'validate:\n\t@echo "Validation passed"\nlint lint-scripts:\n\t@test ! -e "$(PARTS)/bad-lint"\nlint-suite:\n\t@test ! -e "$(PARTS)/calls"\n' >"$pwork/tree/Makefile"
# The fake suites: a part logs its name and TMPDIR, then does what the file $PARTS/do-<part> says. "meet" waits
# until the part identity is running too, so it is green only when the two run at the same time.
cat >"$pwork/tree/tests/smoke.sh" <<'EOF'
#!/usr/bin/env bash
[ "${1:-}" != --list ] || { cat "$PARTS/list"; exit; }
part=${2:-all}
echo "$part $TMPDIR" >>"$PARTS/calls"
echo "started smoke (work dir $TMPDIR/x)"
echo "sections: $(awk -v p="$part" 'p == "all" || $1 == p { print $1; $1 = $2 = ""; print }' "$PARTS/list" | tr '\n' ' ')"
case $(cat "$PARTS/do-$part" 2>/dev/null) in
  fail) echo "FAIL broken $part"; echo "smoke: 1 passed, 1 failed (work dir $TMPDIR/x)"; exit 1 ;;
  die) kill -9 $$ ;;
  stop-early) exit 0 ;;
  bad-status) echo "smoke: 2 passed, 0 failed (work dir removed)"; exit 3 ;;
  meet) for _ in $(seq 100); do grep -q '^identity ' "$PARTS/calls" && break; sleep 0.1; done
    grep -q '^identity ' "$PARTS/calls" || { echo "FAIL $part ran alone"; exit 1; } ;;
esac
echo "smoke: 2 passed, 0 failed (work dir removed)"
EOF
printf '#!/usr/bin/env bash\necho "identity $TMPDIR" >>"$PARTS/calls"\necho "identity: 5 passed, 0 failed (work dir removed)"\n' \
  >"$pwork/tree/tests/identity.sh"
chmod +x "$pwork/tree/tests/smoke.sh" "$pwork/tree/tests/identity.sh"
# parts JOBS [PART...]: run the copy with JOBS parts at the same time; sets out and rc.
parts() {
  local jobs=$1
  shift
  rm -f "$pwork/calls"
  out=$(cd "$pwork" && PARTS="$pwork" TMPDIR="$pwork/tmp" DEV_LOOP_KEEP_WORK='' DEV_LOOP_TEST_JOBS="$jobs" \
    "$pwork/tree/tests/run-parts.sh" "$@" 2>&1)
  rc=$?
}
parts_ran() { cut -d' ' -f1 "$pwork/calls" | LC_ALL=C sort | paste -sd' ' -; }
parts_gate() { printf '%s\n' "$out" | grep -E 'Validation (passed|failed)|^(smoke|identity): ' | tail -n 3 | sed 's/ (.*//' | paste -sd'|' -; }
printf '1\tneeds: \tOne\n2\tneeds: 1\tTwo\n3\tneeds: 1 2\tThree\n4\tneeds: \tFour\n' >"$pwork/list"

echo meet >"$pwork/do-3"
parts 4
rm "$pwork/do-3"
expect "parts: a green run exits 0: lint-suite ran before all suites, a smoke part at the same time as identity" 0 "$rc"
expect "parts: each section no other one needs is a part, and it brings the sections it needs" "3 4 identity" "$(parts_ran)"
expect "parts: each part has its own TMPDIR" 3 "$(cut -d' ' -f2 "$pwork/calls" | sort -u | wc -l | tr -d ' ')"
expect "parts: the gate's summary shows Validation and the two totals" \
  "Validation passed|smoke: 4 passed, 0 failed|identity: 5 passed, 0 failed" "$(parts_gate)"
expect "parts: a green run leaves no work dir" "" "$(ls -A "$pwork/tmp")"
parts 1
expect "parts: one job runs smoke.sh once with all its sections, then identity.sh" "0 all identity" \
  "$rc $(cut -d' ' -f1 "$pwork/calls" | paste -sd' ' -)"

# parts_red DESCRIPTION PATTERN: the last run is red, printed a line that matches PATTERN and ran every part.
parts_red() {
  [ "$rc" = 1 ] && printf '%s\n' "$out" | grep -qE -- "$2" && [ "$(parts_ran)" = "3 4 identity" ] && pass "parts: $1" ||
    fail "parts: $1 (exit $rc, ran $(parts_ran)): $out"
  rm -rf "$pwork/tmp"/dev-loop-smoke.*
}
echo fail >"$pwork/do-3"
parts 2
expect "parts: a failed check is in the smoke total, and identity still reports" \
  "Validation passed|smoke: 3 passed, 1 failed|identity: 5 passed, 0 failed" "$(parts_gate)"
[ -d "$(printf '%s\n' "$out" | sed -n 's/^smoke: .*(work dir \([^)]*\)).*/\1/p')" ] && pass "parts: a red run keeps its work dir and names it" ||
  fail "parts: no work dir after a red run: $out"
parts_red "a failed part makes the run red, with its FAIL line, after all parts ran" '^FAIL broken 3$'
for how in die stop-early bad-status; do
  echo "$how" >"$pwork/do-3"
  parts 2
  parts_red "a part that ends badly ($how) makes the run red" '^smoke: [24] passed, 1 failed '
done
rm "$pwork/do-3"
touch "$pwork/bad-lint"
parts 2
parts_red "a red lint makes the run red" '^red parts: lint-scripts$'
rm "$pwork/bad-lint"
chmod -x "$pwork/tree/tests/identity.sh"
parts 2 smoke identity
[ "$rc" = 1 ] && printf '%s\n' "$out" | grep -q '^identity: 0 passed, 1 failed ' && pass "parts: a part that cannot start makes the run red" ||
  fail "parts: a part that cannot start (exit $rc): $out"
rm -rf "$pwork/tmp"/dev-loop-smoke.*
chmod +x "$pwork/tree/tests/identity.sh"
# Sections 5 and 6 need each other, so both are needed and neither becomes a part.
printf '5\tneeds: 6\tFive\n6\tneeds: 5\tSix\n' >>"$pwork/list"
parts 2
parts_red "a section that ran in no part makes the run red" '^FAIL smoke section 5 ran in no part$'
: >"$pwork/list"
parts 2
expect "parts: an empty section list is red" 1 "$rc"
parts 0
expect "parts: a job number that is not positive is a usage error" 2 "$rc"

# 39. Critical decisions (#154): decisions.sh keeps the critical decisions and the waiting questions in
# ~/.dev-loop/<repo>/decisions.jsonl until they are reported or answered; the SessionStart hook and status.sh
# show them, and a dark gate records each branch that changes .dev-loop.json.
dwork="$work/decide"
git init -q --bare "$dwork/origin.git"
git clone -q "$dwork/origin.git" "$dwork/decide" 2>/dev/null
cd "$dwork/decide" || exit 1
printf '{"base_branch": "main", "checks": [{"name": "unit", "command": "true", "heavy": false}]}\n' >.dev-loop.json
git add . && git commit -q -m "chore: start" && git push -q -u origin main
dfile="$DEV_LOOP_HOME/decide/decisions.jsonl"
decide() { "$plugin/scripts/decisions.sh" "$@"; }
# dhook [SOURCE]: the output of the SessionStart hook for this source (none: an input without "source").
dhook() {
  printf '{"hook_event_name":"SessionStart"%s}\n' "${1:+,\"source\":\"$1\"}" |
    CLAUDE_PROJECT_DIR="$dwork/decide" "$plugin/hooks/session-start.sh" 2>&1
}
# dids: the ids that the report's own "reported" command names.
dids() { decide report | sed -n 's/.*decisions\.sh reported //p'; }
# dheads: the first line of each entry of the report.
dheads() { decide report | grep -E '^[0-9]+\. '; }
dline() { "$plugin/scripts/status.sh" --no-gh | grep '^critical decisions:'; }
expect "decisions: paths.sh decisions names the file under the loop's state dir" "$dfile" "$("$plugin/scripts/paths.sh" decisions)"
expect "decisions: with none, the report says so in one line" "critical decisions: none to report" "$(decide report)"
expect "decisions: with none and no mode set, the hook and status print nothing" "|" "$(dhook)|$(dline)"

# Free text that could break the format: quotes, a tab, a line break, JSON, a backslash, not ASCII.
hostile=$(printf 'drop "lint"\tnow\n{"type": "reported"} \\n \303\251')
decide add cleanup ticket=3 what="deleted feat/3-old" why="stale" alternative="keep it" reverse="fetch the bundle" >/dev/null
decide add gate ticket='#12' what="$hostile" why="too slow" alternative="a faster lint" reverse="revert PR 40" >/dev/null
decide add prd what="export is CSV only" why="simplest" alternative="also PDF" reverse="new ticket" >/dev/null
before=$(cat "$dfile")
for bad in "gate what=x why=y alternative=z" "gate what=x why=y alternative=z reverse=" \
  "nokind what=x why=y alternative=z reverse=r" "gate ticket=abc what=x why=y alternative=z reverse=r" \
  "gate what=x why=y alternative=z reverse=r extra=1"; do
  # shellcheck disable=SC2086  # the words are the arguments
  decide add $bad >/dev/null 2>&1
  expect "decisions: add refuses an incomplete or unknown entry ($bad)" 2 $?
done
expect "decisions: a refused entry writes nothing" "$before" "$(cat "$dfile")"
out=$(decide report)
expect "decisions: the report puts the gate change first, whatever the order of recording" \
  "1. [gate] #12 2. [prd] export 3. [cleanup] #3" "$(dheads | awk '{print $1, $2, $3}' | paste -sd' ' -)"
expect "decisions: hostile text stays one readable entry" \
  "$(printf '1. [gate] #12 drop "lint" now {"type": "reported"} \\n \303\251')" "$(dheads | head -n 1)"
expect "decisions: an entry shows why, the alternative and how to reverse it" "too slow|a faster lint|revert PR 40" \
  "$(echo "$out" | sed -n '/^1\. /,/^2\. /p' | sed -n -e 's/^ *why: //p' -e 's/^ *alternative: //p' -e 's/^ *reverse: //p' | paste -sd'|' -)"
expect "decisions: python3 prints the same report as jq" "$out" "$(DEV_LOOP_NO_JQ=1 decide report)"
expect "decisions: the hook gives a new session what the last one did not report" 3 "$(dhook | grep -cE '^[0-9]+\. ')"
# A compaction is in the middle of a run: the user may be away, so nothing may tell the session to show and mark.
for source in "" compact other; do
  hook=$(dhook "$source")
  expect "decisions: the hook with source '$source' gives the entries only as context, to report when the loop stops" "3 1 0 0" \
    "$(echo "$hook" | grep -cE '^[0-9]+\. ') $(echo "$hook" | grep -c 'when the loop stops') $(
      echo "$hook" | grep -c 'decisions\.sh reported') $(echo "$hook" | grep -c 'Show the user')"
done
for source in startup resume clear; do
  hook=$(dhook "$source")
  expect "decisions: the hook of a new session ($source) has the user see the entries, and marks nothing at the start" "3 1 1 0" \
    "$(echo "$hook" | grep -cE '^[0-9]+\. ') $(echo "$hook" | grep -c 'Show the user') $(
      echo "$hook" | grep -c 'only the report at the stop marks') $(echo "$hook" | grep -c 'decisions\.sh reported')"
done
expect "decisions: neither the report nor the hook marks anything" "$out" "$(decide report)"

# Marking: only the entries that were shown; one recorded in between stays.
ids=$(dids)
decide add architecture what="split the store" why="cycle" alternative="an interface" reverse="move it back" >/dev/null
# shellcheck disable=SC2086  # the ids are separate arguments
decide reported $ids nonsense >/dev/null 2>&1
expect "decisions: reported with an unknown id fails and marks nothing" "1 4" "$? $(dheads | grep -c .)"
# shellcheck disable=SC2086
decide reported $ids >/dev/null
expect "decisions: a decision recorded after the report is still reported next time" \
  "1. [architecture] split the store" "$(dheads)"
expect "decisions: status counts what is not reported" "critical decisions: 1 not reported, 0 questions waiting" "$(dline)"

# Questions wait on disk until they are answered.
decide ask gate what="drop lint?" >/dev/null 2>&1
expect "decisions: a question needs a recommendation" 2 $?
decide ask gate ticket=12 what="Remove the lint check?" recommend="keep it" why="it finds real bugs" >/dev/null
qid=$(decide report | sed -n 's/.*decisions\.sh answer \([^ ]*\) .*/\1/p')
out=$(dhook)
echo "$out" | grep -qF '1. [gate] #12 Remove the lint check?' && echo "$out" | grep -qF 'recommended: keep it' &&
  pass "decisions: a new session gets the waiting question with its recommendation" || fail "no question in: $out"
expect "decisions: status counts the waiting questions, also in --json" \
  'critical decisions: 1 not reported, 1 question waiting {"unreported":1,"waiting":1}' \
  "$(dline) $("$plugin/scripts/status.sh" --json --no-gh | jq -c .decisions)"
decide reported "$qid" >/dev/null 2>&1
expect "decisions: a question cannot be marked as reported" 1 $?
decide answer "$qid" "no, keep it" >/dev/null
expect "decisions: an answered question no longer waits, and list keeps the answer" "0 1" \
  "$(decide report | grep -c 'Remove the lint') $(decide list | grep -c '^answered .*Remove the lint check?.*no, keep it')"
decide answer "$qid" again >/dev/null 2>&1
expect "decisions: an answered question cannot be answered again" 1 $?
# A question with a key is asked once: not while it waits, and not after the answer.
ask_old() { decide ask cleanup ticket=26 what="Delete feat/26-old?" recommend=yes key="cleanup feat/26-old abc" 2>&1; }
ask_old >/dev/null
again=$(ask_old)
rc=$?
expect "decisions: the same question is refused while it waits, with its ticket" "1 1 1" \
  "$rc $(echo "$again" | grep -c 'waiting.*#26') $(dheads | grep -c 'Delete feat/26-old')"
decide answer "$(decide report | sed -n 's/.*decisions\.sh answer \([^ ]*\) .*/\1/p')" "no, I need it" >/dev/null
again=$(ask_old)
rc=$?
expect "decisions: the same question is refused after its answer, with the answer" "1 1 0" \
  "$rc $(echo "$again" | grep -c 'answered.*no, I need it') $(dheads | grep -c 'Delete feat/26-old')"
decide add cleanup what="deleted feat/26-old" why=w alternative=a reverse=r key="cleanup feat/26-old abc" >/dev/null
expect "decisions: a decision is recorded also when a question had the same key" 1 "$(dheads | grep -c 'deleted feat/26-old')"

# Writers at the same time, with long text: every entry survives whole.
long=$(printf '%020000d' 0)
writers=()
for n in 1 2 3 4 5 6 7 8; do
  decide add prd ticket="$n" what="parallel $long" why=w alternative=a reverse=r >/dev/null &
  writers+=("$!")
done
wait "${writers[@]}"
expect "decisions: entries written at the same time are all kept, and every line is JSON" "8 0" \
  "$(dheads | grep -c '#[1-8] parallel') $(jq -R 'fromjson? // "BAD"' "$dfile" | grep -c '"BAD"')"
printf '{"type": "decision", "id": "torn' >>"$dfile"
decide add prd what="after a torn line" why=w alternative=a reverse=r >/dev/null
out=$(decide report)
expect "decisions: a torn line does not swallow the next entry, and the report says that a line is unreadable" "1 1" \
  "$(echo "$out" | grep -c 'after a torn line') $(echo "$out" | grep -c '^warning: 1 unreadable line')"
printf '{"type": "decision"\n' >"$dfile"
hook=$(dhook startup)
expect "decisions: with only an unreadable line, the hook names the file and claims no list" "1 0" \
  "$(echo "$hook" | grep -cF "$dfile") $(echo "$hook" | grep -c 'above')"

# The lock: a waiter removes the lock of a dead writer, never that of a live one.
true &
dead=$!
wait "$dead"
# dlock PID: take a lock that this process holds, without the waits; "taken" or "refused", and the holder after it.
dlock() {
  echo "$1" >"$dwork/lock"
  bash -c '. "$0/scripts/lib/common.sh"; . "$0/scripts/lib/decisions.sh"; sleep() { :; }
    if _dl_decisions_lock "$1"; then echo taken; else echo "refused $(cat "$1")"; fi' "$plugin" "$dwork/lock"
}
expect "decisions: a waiter takes the lock of a dead writer, and never removes the lock of a live one" \
  "taken refused $$" "$(dlock "$dead") $(dlock "$$" 2>/dev/null)"
expect "decisions: a writer that gives up names the lock file and its process" 1 \
  "$(dlock "$$" 2>&1 >/dev/null | grep -F "$dwork/lock" | grep -cw "$$")"

# The gate, per mode: only dark records, once per change, and only for a green train.
rm -f "$dfile"
git checkout -q -b feat/7-rules
jq '.fail_fast = true | .architecture = {"max_lines": 900}' .dev-loop.json >"$dwork/rules.json"
cp "$dwork/rules.json" .dev-loop.json && git commit -q -am "chore: rules (Refs #7)" && git push -q -u origin feat/7-rules
git checkout -q -b feat/8-plain origin/main && echo x >x.txt && git add x.txt && git commit -q -m "feat: x" &&
  git push -q -u origin feat/8-plain
git checkout -q main
printf 'chore: rules\n\n## Config\nStop early to save time.\n\n## Architecture\nThe parser is big.\n\n## Docs\nnone\n' \
  >"$("$plugin/scripts/paths.sh" notes feat/7-rules)"
# dgate MODE [COMMAND]: gate $dtrain in MODE with this check; prints the last line.
dtrain="feat/7-rules feat/8-plain"
dgate() {
  jq --arg m "$1" --arg c "${2:-true}" '. + {factory: $m, scenarios: false} | .checks[0].command = $c' \
    .dev-loop.json >"$dwork/mode.json"
  # shellcheck disable=SC2086  # the branches are separate arguments
  DEV_LOOP_CONFIG="$dwork/mode.json" "$plugin/scripts/gate-train.sh" $dtrain 2>&1 | tail -n 1
}
drecorded() { if [ -s "$dfile" ]; then echo recorded; else echo none; fi; }
for mode in collaborative grey Dark; do
  expect "decisions: the gate records nothing in mode $mode" "TRAIN GREEN none" "$(dgate "$mode") $(drecorded)"
done
expect "decisions: a red dark train records nothing (nothing can merge)" "TRAIN RED none" "$(dgate dark false) $(drecorded)"
dgate dark >/dev/null
expect "decisions: a dark gate records the branch that changes .dev-loop.json, with its keys and ticket, and no other" \
  "1. [gate] #7 feat/7-rules changes .dev-loop.json (fail_fast, architecture)" "$(dheads)"
expect "decisions: the gate's entry gives the reasons of the notes" "Stop early to save time. The parser is big." \
  "$(decide report | sed -n 's/^ *why: //p')"
dgate dark >/dev/null
expect "decisions: a second gate of the same head records it once" 1 "$(dheads | grep -c .)"
# shellcheck disable=SC2046  # the ids are separate arguments
decide reported $(dids) >/dev/null
dgate dark >/dev/null
expect "decisions: a gate run after the report does not report the same change again" \
  "critical decisions: none to report" "$(decide report)"

# A branch that takes the file away changes every rule.
git checkout -q -b fix/9-deleted origin/main && git rm -q .dev-loop.json && git commit -q -m "fix: rm" &&
  git push -q -u origin fix/9-deleted
git checkout -q -b fix/10-renamed origin/main && git mv .dev-loop.json old.json && git commit -q -m "fix: mv" &&
  git push -q -u origin fix/10-renamed
git checkout -q main
for dtrain in fix/9-deleted fix/10-renamed; do
  printf 'fix: rules\n\n## Config\nThe loop moves elsewhere.\n' >"$("$plugin/scripts/paths.sh" notes "$dtrain")"
  rm -f "$dfile"
  expect "decisions: a dark gate records a branch that takes .dev-loop.json away ($dtrain)" \
    "TRAIN GREEN 1. [gate] #${dtrain//[!0-9]/} $dtrain changes .dev-loop.json (base_branch, checks)" "$(dgate dark) $(dheads)"
done

# A store that cannot be read or written is never "no decisions", and never a green dark train.
dtrain="feat/7-rules"
rm -f "$dfile" && mkdir "$dfile"
decide add gate what=x why=y alternative=z reverse=r >/dev/null 2>&1
rc=$?
decide report >/dev/null 2>&1
expect "decisions: add and report fail when the store cannot be used" "2 2" "$rc $?"
hook=$(dhook startup)
expect "decisions: the hook then names the file and claims no list" "yes 0" \
  "$(echo "$hook" | grep -qF "$dfile" && echo yes) $(echo "$hook" | grep -c 'above')"
expect "decisions: a dark gate that cannot record is not green, and leaves no train to merge" "0 no train" \
  "$(dgate dark | grep -c 'TRAIN GREEN') $([ -e "$DEV_LOOP_HOME/decide/train-green.txt" ] && echo train || echo no train)"
rmdir "$dfile"

# 40. Changes in merge commits (#159): the replay leaves out merge commits, so the train stops at a merge commit
# that has a change of its own, and names it. A merge that git can make again without help replays as before,
# also a merge commit that merge-train.sh recorded. The gate makes the merges in a temporary worktree of its own,
# so work in its worktree stays. A file in the way of a checkout is an error, not a green train. The gate and the
# merge refuse a gate_worktree that is not their own, before their first change (#166).
mwork="$work/mergecommits"
git init -q --bare "$mwork/origin.git"
git clone -q "$mwork/origin.git" "$mwork/mergeproj" 2>/dev/null
cd "$mwork/mergeproj" || exit 1
printf '{"base_branch": "main", "checks": [{"name": "unit", "command": "true", "heavy": false}]}\n' >.dev-loop.json
printf 'top\n1\n2\n3\n4\n5\n6\nend\n' >code.txt
git add . && git commit -q -m "chore: start" && git push -q -u origin main
mstart=$(git rev-parse HEAD)
export FAKE_GH_DIR="$mwork/gh"
mkdir "$mwork/tmp"
# In a temporary worktree of the gate, this filter logs the path and, when $mwork/kill exists, stops the gate. In
# another worktree, in the middle of a rebase, it logs the branch that git recorded for the rebase.
printf '#!/bin/sh\ncat\ncase $(pwd -P) in */dev-loop-merge.*) pwd -P >>"%s/made" ;;\n*) cat "$(git rev-parse --git-path rebase-merge/head-name)" >>"%s/replays" 2>/dev/null; exit 0 ;; esac\n[ ! -e "%s/kill" ] || kill -TERM "$(cut -d" " -f1 "%s")"\n' \
  "$mwork" "$mwork" "$mwork" "$("$plugin/scripts/paths.sh" state)/train-running.txt" >"$mwork/watch"
git config filter.watch.smudge "sh '$mwork/watch'"
mkdir -p .git/info && echo 'code.txt filter=watch' >>.git/info/attributes && echo .trees >>.git/info/exclude
git config rebase.backend apply # it records the branch only when the rebase stops
# This hook of the project needs a checkout that is set up: it fails in the temporary worktree, without a message.
printf '#!/bin/sh\ncase $(pwd -P) in */dev-loop-merge.*) exit 1 ;; esac\n' >.git/hooks/post-checkout
chmod +x .git/hooks/post-checkout
mgate() { TMPDIR="$mwork/tmp" "$plugin/scripts/gate-train.sh" "$@" 2>&1; }
# mtemporary: how many temporary worktrees the last gate made, and what is left of them on disk and in git.
mtemporary() {
  echo "$(sort -u "$mwork/made" | wc -l | tr -d ' ')$(ls -A "$mwork/tmp")$(git worktree list | grep dev-loop-merge)"
  rm -f "$mwork/made"
}
mcommit() { # mcommit BRANCH SED_SCRIPT: commit an edit of code.txt and a new file, with notes for BRANCH
  sed "$2" code.txt >"$mwork/code" && cat "$mwork/code" >code.txt &&
    echo "$1" >"${1##*/}.txt" && git add . && git commit -q -m "feat: $1" &&
    mkdir -p "$("$plugin/scripts/paths.sh" notes-dir)" &&
    printf 'feat: %s\n\nCloses #1\n' "$1" >"$("$plugin/scripts/paths.sh" notes "$1")"
}
mbranch() { git checkout -q -B "$1" "$mstart" && mcommit "$@"; } # mbranch BRANCH SED_SCRIPT: from the first commit
mstops() { # mstops DESCRIPTION BRANCH: the gate stops at BRANCH, and one line names it, its head and repush.sh
  git push -q origin "$2"
  out=$(mgate "$2")
  expect "merge commits: $1" "3|TRAIN rebase conflict at $2|1" "$?|$(echo "$out" | tail -n 1)|$(echo "$out" |
    grep -F "$2" | grep -F "$(git rev-parse --short "$2")" | grep -c 'repush\.sh')"
}

mbranch main 's/^top$/top of main/' && git push -q origin main
mbranch side/a 's/^3$/3a/'
mbranch side/b ''
mbranch feat/clean 's/^end$/end of clean/'
git merge -q --no-edit origin/main && git merge -q --no-edit side/a side/b >/dev/null 2>&1 && git push -q origin feat/clean
git config merge.verifySignatures true
out=$(mgate feat/clean)
expect "merge commits: clean merges of the base and of two branches at once replay, also with merge.verifySignatures and a hook that fails" \
  "0|TRAIN GREEN|2|$(git rev-parse 'feat/clean^{tree}')" \
  "$?|$(echo "$out" | tail -n 1)|$(git rev-list --count --merges origin/main..feat/clean)|$(git rev-parse 'train-feat/clean^{tree}')"
git config --unset merge.verifySignatures
expect "merge commits: one temporary worktree for the two merges, and none after a green run" 1 "$(mtemporary)"

# The subject is the one of merge-train.sh, but merge-train.sh did not record this commit.
mbranch feat/extra 's/^end$/end of extra/'
git merge -q --no-commit origin/main >/dev/null 2>&1
echo only >only-in-merge.txt && git add . && git commit -q -m "Merge main into feat/extra"
mstops "a new file in a merge commit stops the train" feat/extra
expect "merge commits: no temporary worktree stays after a stop" 1 "$(mtemporary)"
touch "$mwork/kill"
mgate feat/extra >/dev/null
rm "$mwork/kill"
expect "merge commits: no temporary worktree stays after a signal" 1 "$(mtemporary)"

mbranch feat/solved 's/^top$/top of solved/'
git merge -q origin/main >/dev/null 2>&1
sed '/^[<=>]\{7\}/d' code.txt >"$mwork/code" && cat "$mwork/code" >code.txt && git commit -q -am "Merge main"
mstops "a merge commit that solves a conflict is named" feat/solved

mbranch feat/ours 's/^end$/end of ours/'
git merge -q --no-edit -s ours origin/main
mstops "a merge that drops the changes of the other side stops the train" feat/ours

# A file that git does not track is in the way in the gate worktree: a.txt is in feat/a, not on the base.
mgatedir=$("$plugin/scripts/paths.sh" gate)
echo mine >"$mgatedir/a.txt"
git push -q origin side/a:refs/heads/feat/a
out=$(mgate feat/a)
expect "merge commits: a file in the way of the checkout stops the gate with the cause" "2|yes|0|mine" \
  "$?|$(echo "$out" | grep -qw 'a\.txt' && echo yes)|$(echo "$out" | grep -cE 'TRAIN GREEN|rebase conflict')|$(cat "$mgatedir/a.txt")"
rm "$mgatedir/a.txt"

# Work that is not committed: an edit in the gate worktree.
echo "by hand" >>"$mgatedir/code.txt"
mgate feat/clean >/dev/null
expect "merge commits: an edit by hand in the gate worktree stays" "by hand" "$(tail -n 1 "$mgatedir/code.txt")"
git -C "$mgatedir" checkout -q -- code.txt

# gate_worktree names a worktree that is not the gate's own, while the green train of feat/clean waits to merge.
mgate feat/clean >/dev/null
mperson="$mwork/a person"
mconfig() { # mconfig KEY PATH: a config that gives the gate worktree this place
  printf '{"base_branch": "main", "checks": [{"name": "unit", "command": "true", "heavy": false}], "%s": "%s"}\n' \
    "$1" "$2" >"$mwork/config.json"
}
mstate() { # mstate DIR: what both scripts must not change: HEAD and the unfinished work in DIR, and the green train
  git -C "$1" status
  git -C "$1" rev-parse HEAD
  git -C "$1" diff HEAD
  cat "$("$plugin/scripts/paths.sh" state)/train-green.txt"
}
mrefuses() { # mrefuses DESCRIPTION DIR TEXT: both scripts exit with 2 and one line with DIR and TEXT, and change nothing
  local before after result
  mconfig gate_worktree "$2"
  before=$(mstate "$2")
  out=$(DEV_LOOP_CONFIG="$mwork/config.json" mgate feat/clean)
  result="$? $(echo "$out" | grep -F "$2" | grep -cF "$3")"
  out=$(DEV_LOOP_CONFIG="$mwork/config.json" "$plugin/scripts/merge-train.sh" feat/clean 2>&1)
  result+="|$? $(echo "$out" | grep -F "$2" | grep -cF "$3")"
  after=$(mstate "$2")
  [ "$before" = "$after" ] || result+="|changed to: $after"
  [ -s "$("$plugin/scripts/paths.sh" state)/train-green.txt" ] || result+="|no green train"
  expect "gate worktree: $1 is refused and stays" "2 1|2 1" "$result"
}
mreset() { # mreset CHECKOUT_ARGS...: end the unfinished work of the person, then check this out
  git -C "$mperson" rebase --abort >/dev/null 2>&1
  git -C "$mperson" am --quit >/dev/null 2>&1
  git -C "$mperson" cherry-pick --quit >/dev/null 2>&1
  git -C "$mperson" reset -q --hard &&git -C "$mperson" checkout -q "$@"
}
git worktree add -q -b person "$mperson" origin/main
mrefuses "a worktree on another branch" "$mperson" "branch person"
for args in "-B person" --detach; do
  text="unfinished merge"
  [ "$args" = --detach ] || text="branch person"
  # shellcheck disable=SC2086  # separate arguments
  mreset $args origin/main
  git -C "$mperson" merge -q --no-commit --no-ff side/a >/dev/null 2>&1
  echo "by a person" >>"$mperson/code.txt"
  mrefuses "an unfinished merge ($args)" "$mperson" "$text"
  # shellcheck disable=SC2086
  mreset $args feat/solved
  git -C "$mperson" rebase -q origin/main >/dev/null 2>&1
  echo "by a person" >>"$mperson/code.txt"
  mrefuses "an unfinished rebase ($args)" "$mperson" "unfinished rebase"
done
mreset --detach origin/main
git -C "$mperson" cherry-pick feat/solved^1 side/a >/dev/null 2>&1
mrefuses "a cherry-pick with a conflict" "$mperson" "unfinished cherry-pick."
git -C "$mperson" commit -q -am "picked by a person"
mrefuses "a cherry-pick between two commits" "$mperson" "unfinished cherry-pick or revert."
mreset --detach feat/solved^1
git -C "$mperson" revert --no-edit origin/main >/dev/null 2>&1
mrefuses "a revert with a conflict" "$mperson" "unfinished revert."
mreset --detach origin/main
git format-patch -1 --stdout feat/solved^1 >"$mwork/patch"
git -C "$mperson" am "$mwork/patch" >/dev/null 2>&1
mrefuses "a git am that failed" "$mperson" "unknown branch"
mreset --detach origin/main
git -C "$mperson" bisect start -q origin/main "$mstart" >/dev/null 2>&1
mrefuses "a bisect" "$mperson" "unfinished bisect"
git checkout -q --detach
mrefuses "the main worktree, also with a detached HEAD," "$PWD" "main worktree"
git checkout -q main

# The usual places of the gate worktree: the first run makes it, the second run uses it again.
mkdir "$mwork/real" && ln -s "$mwork/real" "$mwork/link"
for place in "gate_worktree $mwork/link/my gate" "worktrees_dir .trees"; do
  mconfig "${place%% *}" "${place#* }"
  runs=""
  for _ in 1 2; do runs+="$(DEV_LOOP_CONFIG="$mwork/config.json" mgate feat/clean | tail -n 1)|"; done
  expect "gate worktree: made by the first run and used by the second (${place%% *})" "TRAIN GREEN|TRAIN GREEN|" "$runs"
done
[ -e "$mwork/real/my gate/code.txt" ] && [ -e .trees/gate/code.txt ] &&
  pass "gate worktree: it is where the config puts it" || fail "gate worktree: not where the config puts it"

# A train that was killed in the middle of a rebase (HEAD is detached then), or on its train branch.
minterrupt() { # minterrupt BRANCH [GIT_OPTION...]: leave a rebase of BRANCH with a conflict in the gate worktree; prints 1
  local branch=$1
  shift
  git -C "$mgatedir" checkout -q -B "$branch" feat/solved
  git -C "$mgatedir" "$@" rebase -q origin/main >/dev/null 2>&1
  git -C "$mgatedir" symbolic-ref -q HEAD || git -C "$mgatedir" status | grep -c "rebasing branch '$branch'"
}
expect "gate worktree: the gate takes back its own, stopped in the middle of a rebase" "1 TRAIN GREEN" \
  "$(minterrupt train-feat/solved -c rebase.backend=merge) $(mgate feat/clean | tail -n 1)"
git -C "$mgatedir" checkout -q train-feat/clean
expect "gate worktree: the gate takes back its own, stopped on a train branch" "TRAIN GREEN" \
  "$(mgate feat/clean | tail -n 1)"

# merge-train.sh pushed its merge commit to the upper branch and stopped; the base moves, and the gate runs again.
mbranch feat/lower 's/^6$/lower/' && git push -q origin feat/lower
git checkout -q -B feat/upper && mcommit feat/upper 's/^lower$/upper/' && git push -q origin feat/upper && git checkout -q main
mgate feat/lower feat/upper >/dev/null
"$plugin/scripts/open-pr.sh" feat/lower >/dev/null 2>&1
GH_TOKEN=reviewer gh pr review feat/lower --approve
FAKE_GH_REQUIRE_APPROVAL=1 "$plugin/scripts/merge-train.sh" feat/lower feat/upper >/dev/null 2>&1
git fetch -q origin && git checkout -q -B main origin/main && echo later >later.txt && git add . &&
  git commit -q -m "chore: later" && git push -q origin main
out=$(mgate feat/upper)
expect "merge commits: a stacked branch with the merge commit of merge-train.sh gates again" \
  "0|TRAIN GREEN|1|upper" "$?|$(echo "$out" | tail -n 1)|$(git rev-list --count --merges \
    origin/main..origin/feat/upper)|$(git show train-feat/upper:code.txt | sed -n 7p)"
stopped=$(minterrupt replay-feat/upper -c rebase.backend=apply)
out=$("$plugin/scripts/merge-train.sh" feat/upper 2>&1)
expect "gate worktree: the merge takes back its own, stopped in the middle of a replay" "1|0|1" \
  "$stopped|$?|$(echo "$out" | grep -c '^merged feat/upper ')"
expect "gate worktree: git records the branch during each replay, so a kill there leaves a known rebase" \
  "refs/heads/replay-feat/upper refs/heads/train-feat/clean" \
  "$(sort -u "$mwork/replays" | grep -xE 'refs/heads/(train-feat/clean|replay-feat/upper)' | paste -sd' ' -)"
export FAKE_GH_DIR="$work/gh"


cd "$work/project" || exit 1
dl_suite_end smoke "$work" "$passed" "$failed"
