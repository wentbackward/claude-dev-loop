#!/usr/bin/env bash
# Run the plugin's own checks in parts, several at the same time, and print one result (make check, make test).
#
# Usage: tests/run-parts.sh [validate] [lint] [smoke] [identity]     (none: all four)
#
# validate and lint are the make targets (lint-suite, which needs the memory for itself, runs alone and first;
# lint-scripts runs with the other parts), identity is tests/identity.sh. smoke is one part for each section of
# tests/smoke.sh that no other section needs: --section adds the sections it needs, so a new section gets a part
# by itself. Each part has its own TMPDIR and log in the run's work dir. A green run removes that dir.
#
# The run is red when a part fails, dies or does not start, and when a smoke section ran in no part. All parts
# finish first. The output has the FAIL lines, one line for each part, and at the end one total line each for
# smoke and identity ("smoke: <n> passed, <n> failed ..."; a check that ran in two parts counts twice).
#
# Environment: DEV_LOOP_TEST_JOBS is the number of parts at the same time. The default is half of the processors,
# from 1 to 8: the heavy queue has two slots, each with a memory cap. 1 gives the plain sequence: validate, lint,
# smoke.sh with all its sections, identity.sh. DEV_LOOP_KEEP_WORK=1 keeps the work dir.
set -u
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=../scripts/lib/workdirs.sh
. "$root/scripts/lib/workdirs.sh"

max_default_jobs=8
# The sections that take the longest start first, in this order, so that none of them runs alone at the end. A
# section that is not in this list starts after them: the list changes the time only, not what runs.
slow_first="30 26b 31 33 29 12 16d 16 14c 20 24 16f 26"

# usage_error MESSAGE: say what is wrong and exit 2.
usage_error() {
  echo "run-parts: $1 (usage: tests/run-parts.sh [validate] [lint] [smoke] [identity])" >&2
  exit 2
}

# default_jobs: half of the processors, from 1 to max_default_jobs.
default_jobs() {
  local jobs
  jobs=$(getconf _NPROCESSORS_ONLN 2>/dev/null)
  case $jobs in '' | *[!0-9]*) jobs=2 ;; esac
  jobs=$((jobs / 2))
  [ "$jobs" -ge 1 ] || jobs=1
  [ "$jobs" -le "$max_default_jobs" ] || jobs=$max_default_jobs
  echo "$jobs"
}

# smoke_parts: the ids of the smoke sections that no other section needs, the slow ones first.
smoke_parts() {
  printf '%s\n' "$sections" | awk -F'\t' -v slow="$slow_first" '
    { ids[NR] = $1; sub(/^needs: */, "", $2); n = split($2, need, " "); for (i = 1; i <= n; i++) needed[need[i]] = 1 }
    function part(id) { if (!(id in needed) && !(id in done)) print id; done[id] = 1 }
    END {
      for (i = 1; i <= NR; i++) known[ids[i]] = 1
      n = split(slow, first, " ")
      for (i = 1; i <= n; i++) if (first[i] in known) part(first[i])
      for (i = 1; i <= NR; i++) part(ids[i])
    }'
}

# start_part NAME COMMAND...: run COMMAND in the background with its own TMPDIR and log.
start_part() {
  local name=$1
  shift
  mkdir "$run/$name" || return 1
  # A background command ignores SIGINT; the trap gives it back, so that Ctrl-C stops the part.
  (trap - INT; cd "$root" && TMPDIR="$run/$name" exec "$@") </dev/null >"$run/$name.log" 2>&1 &
  running="$running $name:$!:$SECONDS"
}

# launch NAME: start the part NAME (validate, lint, lint-suite, lint-scripts, identity, smoke or
# smoke-<section>).
launch() {
  case $1 in
    validate | lint | lint-*) start_part "$1" "${MAKE:-make}" --no-print-directory "$1" ;;
    identity) start_part "$1" tests/identity.sh ;;
    smoke) start_part "$1" tests/smoke.sh ;;
    smoke-*) start_part "$1" tests/smoke.sh --section "${1#smoke-}" ;;
  esac || finish_part "$1" 1 0
}

# suite_counts SUITE LOG: "<passed> <failed>" from the suite's summary, which is the last line of LOG; nothing
# when the suite did not reach it.
suite_counts() {
  tail -n 1 "$2" 2>/dev/null | sed -n "s/^$1: \([0-9][0-9]*\) passed, \([0-9][0-9]*\) failed .*/\1 \2/p"
}

# finish_part NAME STATUS SECONDS: print the result of a part that ended and add it to the totals.
finish_part() {
  local name=$1 rc=$2 took=$3 log="$run/$1.log" suite counts p=0 f=0 result=green
  suite=${name%%-*}
  case $suite in
    smoke | identity)
      counts=$(suite_counts "$suite" "$log")
      if [ -n "$counts" ]; then
        p=${counts% *}
        f=${counts#* }
      fi
      # A part that died, or that has a bad status and no failed check, counts as one failure.
      if [ -z "$counts" ] || { [ "$rc" -ne 0 ] && [ "$f" -eq 0 ]; }; then f=$((f + 1)); fi
      [ "$f" -eq 0 ] || result=red
      if [ "$suite" = smoke ]; then
        smoke_passed=$((smoke_passed + p))
        smoke_failed=$((smoke_failed + f))
        ran="$ran $(sed -n 's/^sections: //p' "$log" 2>/dev/null | head -n 1)"
      else
        identity_passed=$((identity_passed + p))
        identity_failed=$((identity_failed + f))
      fi
      grep -E '^(FAIL|SKIP) ' "$log" 2>/dev/null
      if [ "$result" = red ] && ! grep -q '^FAIL ' "$log" 2>/dev/null; then
        echo "FAIL part $name ended with status $rc and no failed check; the end of its log:"
        tail -n 20 "$log" 2>/dev/null
      fi
      ;;
    *)
      [ "$rc" -eq 0 ] || result=red
      cat "$log" 2>/dev/null
      ;;
  esac
  if [ "$result" = red ]; then
    red="$red $name"
    echo "part $name: red, $p passed, $f failed, status $rc, $took s (log $log)"
  else
    case $suite in
      smoke | identity) echo "part $name: green, $p passed, $took s" ;;
      *) echo "part $name: green, $took s" ;;
    esac
  fi
}

# reap: finish every running part that has ended.
reap() {
  local entry pid rest still=""
  for entry in $running; do
    rest=${entry#*:}
    pid=${rest%%:*}
    if kill -0 "$pid" 2>/dev/null; then
      still="$still $entry"
    else
      wait "$pid"
      finish_part "${entry%%:*}" $? $((SECONDS - ${rest#*:}))
    fi
  done
  running=$still
}

# wait_below N: wait until fewer than N parts run, and finish each part that ends.
wait_below() {
  reap
  while [ "$(count "$running")" -ge "$1" ]; do
    sleep 0.2
    reap
  done
}

# stop_parts STATUS: on a signal, stop the running parts and exit with STATUS.
stop_parts() {
  local entry pid
  for entry in $running; do
    pid=${entry#*:}
    kill -TERM "${pid%%:*}" 2>/dev/null
  done
  wait
  echo "run-parts: stopped by a signal (work dir $run)"
  exit "$1"
}

# count LIST: the number of words in LIST.
count() {
  # shellcheck disable=SC2086  # the list splits on purpose
  set -- $1
  echo $#
}

# has WORD LIST: true when the space separated LIST holds WORD.
has() { case " $2 " in *" $1 "*) return 0 ;; esac; return 1; }

for part in "$@"; do
  has "$part" "validate lint smoke identity" || usage_error "unknown part '$part'"
done
wanted="${*:-validate lint smoke identity}"
jobs=${DEV_LOOP_TEST_JOBS:-$(default_jobs)}
case $jobs in 0* | *[!0-9]*) usage_error "DEV_LOOP_TEST_JOBS must be a positive whole number, not '$jobs'" ;; esac

sections=""
if has smoke "$wanted"; then
  sections=$("$root/tests/smoke.sh" --list) && [ -n "$sections" ] || {
    echo "FAIL tests/smoke.sh --list names no sections"
    echo "smoke: 0 passed, 1 failed (nothing ran)"
    exit 1
  }
fi

# The parts in the order they start: the plain sequence for one job, else the long ones first.
queue=""
for part in validate lint smoke identity; do
  has "$part" "$wanted" || continue
  case $jobs:$part in
    1:*) queue="$queue $part" ;;
    *:lint) queue="lint-suite$queue lint-scripts" ;;
    *:smoke) for id in $(smoke_parts); do queue="$queue smoke-$id"; done ;;
    *) queue="$queue $part" ;;
  esac
done

dl_tmpdir_absolute
run=$(dl_make_work_dir dev-loop-smoke) || { echo "run-parts: cannot make a work dir" >&2; exit 1; }
# Named at once, so the gate records the dir of a run that never reaches its summary.
echo "started $(count "$queue") parts, $jobs at the same time (work dir $run)"

running="" red="" ran=""
smoke_passed=0 smoke_failed=0 identity_passed=0 identity_failed=0
trap 'stop_parts 143' TERM
trap 'stop_parts 130' INT
trap 'stop_parts 129' HUP
for part in $queue; do
  wait_below "$jobs"
  launch "$part"
  [ "$part" != lint-suite ] || wait_below 1
done
wait_below 1
trap - TERM INT HUP

# Every section of the list must have run (each part says which sections it ran).
for id in $(printf '%s\n' "$sections" | cut -f1); do
  has "$id" "$ran" && continue
  echo "FAIL smoke section $id ran in no part"
  smoke_failed=$((smoke_failed + 1))
  has coverage "$red" || red="$red coverage"
done

where="work dir $run"
if [ -z "$red" ] && [ "${DEV_LOOP_KEEP_WORK:-}" != 1 ] && dl_remove_work_dir "$run" dev-loop-smoke; then
  where="work dir removed"
fi
[ -z "$red" ] || echo "red parts:$red"
if has smoke "$wanted"; then
  echo "smoke: $smoke_passed passed, $smoke_failed failed ($where) ($(printf '%s\n' "$sections" | wc -l | tr -d ' ') sections, $SECONDS s)"
fi
if has identity "$wanted"; then
  echo "identity: $identity_passed passed, $identity_failed failed ($where)"
fi
[ -z "$red" ]
