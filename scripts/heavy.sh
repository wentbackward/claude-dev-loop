#!/usr/bin/env bash
# Run a heavy command (full test suite, e2e, big build) in one of N machine-wide slots, under a memory cap.
#
# Usage: heavy.sh <command> [args...]      (blocks until a slot is free, exits with the command's status)
#
# The slots are shared by every repository, worktree and session of this user on this machine: the lock
# directory lives under the user's runtime (or temp) directory, not in a repository. Each slot exports its
# own port (heavy.port_env = heavy.port_base + slot * heavy.port_step) so two e2e servers never collide.
#
# Config (.dev-loop.json, all optional): heavy.slots (2), heavy.memory_max ("" = no cap, e.g. "8G"),
# heavy.port_env, heavy.port_base (8600), heavy.port_step (10), heavy.clean_temp (globs of stale temp
# entries to delete), heavy.clean_temp_minutes (120), heavy.poll_seconds (10).
# Environment: DEV_LOOP_LOCK_DIR overrides the lock directory, DEV_LOOP_HEAVY_SLOTS the slot count;
# DL_GATE_PID (exported by gate-train.sh to its stages) is recorded as gate_pid in the queued and
# slot-acquired events, so status.sh knows the job is the gate's.
set -u
scripts_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/common.sh
. "$scripts_dir/lib/common.sh"
dl_help "$0" "${1:-}"

[ $# -gt 0 ] || dl_die "usage: heavy.sh <command> [args...]"
dl_load_config

slots=${DEV_LOOP_HEAVY_SLOTS:-$(cfg heavy.slots 2)}
memory_max=$(cfg heavy.memory_max "")
port_env=$(cfg heavy.port_env "")
port_base=$(cfg heavy.port_base 8600)
port_step=$(cfg heavy.port_step 10)
poll_seconds=$(cfg heavy.poll_seconds 10)
clean_minutes=$(cfg heavy.clean_temp_minutes 120)
lock_dir=${DEV_LOOP_LOCK_DIR:-${XDG_RUNTIME_DIR:-${TMPDIR:-/tmp}}/dev-loop-heavy-slots}
[[ "$slots" =~ ^[1-9][0-9]*$ ]] || dl_die "heavy.slots must be a positive integer (got '$slots')"
mkdir -p "$lock_dir" || dl_die "cannot create $lock_dir"

# clean_stale_temp: delete temp entries this tool knows about once they are older than clean_minutes:
# the project's heavy.clean_temp globs, old pytest base directories (the 5 newest are kept).
clean_stale_temp() {
  local count i pattern entry
  count=$(cfg_len heavy.clean_temp)
  for ((i = 0; i < count; i++)); do
    pattern=$(cfg "heavy.clean_temp.$i" "")
    [ -n "$pattern" ] || continue
    pattern=${pattern//\$USER/${USER:-$(id -un)}}
    for entry in $pattern; do
      [ -e "$entry" ] || continue
      if [ -n "$(find "$entry" -maxdepth 0 -mmin +"$clean_minutes" 2>/dev/null)" ]; then
        chmod -R u+w "$entry" 2>/dev/null
        rm -rf -- "$entry"
      fi
    done
  done
  local pytest_root=${TMPDIR:-/tmp}/pytest-of-${USER:-$(id -un)}
  if [ -d "$pytest_root" ]; then
    # shellcheck disable=SC2012  # names are pytest-<n>, no spaces
    ls -dt "$pytest_root"/pytest-[0-9]* 2>/dev/null | tail -n +6 | while read -r entry; do
      chmod -R u+w "$entry" 2>/dev/null
      rm -rf -- "$entry"
    done
  fi
}

# have_memory_cap: true when systemd can run a transient user scope with a memory limit.
have_memory_cap() {
  command -v systemd-run >/dev/null 2>&1 && systemctl --user show-environment >/dev/null 2>&1
}

# run_in_slot SLOT COMMAND...: run the command with the slot's port, under the memory cap when one is
# configured. The command does not inherit the lock descriptor, so a server it leaves behind (or one that
# escaped into its own session) never keeps the slot once this script is gone.
run_in_slot() {
  local slot=$1
  shift
  export DEV_LOOP_SLOT=$slot
  if [ -n "$port_env" ]; then
    export "$port_env=$((port_base + slot * port_step))"
  fi
  dl_heavy_acquired_line "$slot" "$slots" "$*" >&2
  dl_event heavy slot-acquired slot="$slot" pid="$$" ${DL_GATE_PID:+"gate_pid=$DL_GATE_PID"} detail="$(heavy_label "$@")"
  if [ -z "$memory_max" ]; then
    without_lock_fd "$@"
  elif have_memory_cap; then
    without_lock_fd systemd-run --user --scope --quiet -p MemoryMax="$memory_max" -- "$@"
  else
    dl_warn "heavy.sh: no systemd user manager; running without the $memory_max memory cap"
    without_lock_fd "$@"
  fi
  local rc=$?
  dl_event heavy slot-released slot="$slot" pid="$$" rc="$rc"
  return "$rc"
}

# heavy_label COMMAND...: the command as one line of at most 200 characters, for the event log.
heavy_label() {
  local label="$*"
  printf '%s' "${label:0:200}"
}

# without_lock_fd COMMAND...: run the command with the lock descriptor (9, see try_slot_flock) closed.
without_lock_fd() {
  "$@" 9>&-
}

# release_on_signal RELEASE: on SIGTERM, SIGINT or SIGHUP run RELEASE and exit 128+signal. Bash runs the
# trap once the command in the foreground has ended, so the slot is never freed while the command runs;
# the gate's fail_fast signals the whole process group, so the command ends at the same time.
release_on_signal() {
  # shellcheck disable=SC2064  # RELEASE is expanded now on purpose
  trap "$1; exit 143" TERM
  # shellcheck disable=SC2064
  trap "$1; exit 130" INT
  # shellcheck disable=SC2064
  trap "$1; exit 129" HUP
}

# try_slot_flock SLOT COMMAND...: if the slot is free, take it, run the command and set ran=yes.
# The lock is held by an open file descriptor, so the kernel frees it even if this script is killed.
# The descriptor is always 9: bash 3.2 (macOS) cannot pick a free one, and nothing else here uses 9.
try_slot_flock() {
  local slot=$1 rc=0
  shift
  exec 9>"$lock_dir/slot$slot.lock" || dl_die "cannot open $lock_dir/slot$slot.lock"
  if flock -n 9; then
    ran=yes
    release_on_signal "flock -u 9"
    run_in_slot "$slot" "$@"
    rc=$?
    flock -u 9
    trap - TERM INT HUP
  fi
  exec 9>&-
  return "$rc"
}

# Without flock (macOS), the lock of a slot is the file slot<n>.d/pid with the process number of its owner.
# The directory is not the lock: some mkdir programs report success to two processes for one directory. It
# stays because earlier versions of this script take a slot with mkdir, and read a number alone from pid.

# take_lock FILE: create FILE with our process number; fails when it exists, and ends the script when the number
# cannot be written (a full disk). With noclobber, bash opens a new file with O_EXCL, so the kernel lets one
# process create it.
take_lock() {
  local rc=0
  # shellcheck disable=SC2094  # rm removes the file that we created and could not write
  (set -C && { echo "$$" || { rm -f -- "$1"; exit 2; }; } >"$1") 2>/dev/null || rc=$?
  [ "$rc" -le 1 ] || dl_die "cannot write $1 (is the disk full?)"
  return "$rc"
}

# lock_is_dead FILE: the owner of FILE no longer runs. We ask this only when we do not own FILE, so our own
# number is that of an earlier process. The second read shows that the dead owner did not release FILE before
# it ended. An owner that wrote no number is dead after a minute.
lock_is_dead() {
  local owner
  owner=$(cat "$1" 2>/dev/null) || return 1
  if [ -z "$owner" ]; then
    [ -n "$(find "$1" -size 0 -mmin +1 2>/dev/null)" ]
    return
  fi
  if [ "$owner" != "$$" ] && kill -0 "$owner" 2>/dev/null; then return 1; fi
  [ "$(cat "$1" 2>/dev/null)" = "$owner" ]
}

# free_dead_lock FILE: remove FILE when its owner is dead. Only the process that has the lock FILE.stale does
# this, and it looks at FILE again first, so it never removes the new lock of another process. When a process
# dies with FILE.stale, that lock is freed first, in the same way.
free_dead_lock() {
  [ ! -e "$1.stale" ] || free_dead_lock "$1.stale"
  lock_is_dead "$1" && take_lock "$1.stale" || return 0
  ! lock_is_dead "$1" || rm -f -- "$1"
  rm -f -- "$1.stale"
}

# release_lock FILE: remove FILE if we own it (a signal can run this a second time, when another process has
# the slot), and its directory.
release_lock() {
  [ "$(cat "$1" 2>/dev/null)" = "$$" ] || return 0
  rm -f -- "$1"
  rmdir "$(dirname "$1")" 2>/dev/null
}

# try_slot_file SLOT COMMAND...: the same as try_slot_flock with a lock file, for systems without flock.
try_slot_file() {
  local slot=$1 rc=0 lock="$lock_dir/slot$1.d/pid" probe="$lock_dir/probe.$$" release
  shift
  free_dead_lock "$lock"
  mkdir -p "$lock_dir/slot$slot.d" 2>/dev/null
  if take_lock "$lock"; then
    ran=yes
    release="release_lock $(printf '%q' "$lock")"
    # shellcheck disable=SC2064  # the path is expanded now on purpose
    trap "$release" EXIT
    release_on_signal "$release"
    run_in_slot "$slot" "$@"
    rc=$?
    release_lock "$lock"
    trap - EXIT TERM INT HUP
  else
    # A lock that we cannot take is busy only if we can make directories here (not on a full disk). The first
    # rmdir removes the probe that an earlier process with our number left.
    rmdir "$probe" 2>/dev/null
    { mkdir "$probe" && rmdir "$probe"; } 2>/dev/null || dl_die "cannot write to $lock_dir (is the disk full?)"
  fi
  return "$rc"
}

clean_stale_temp
waiting_said=""
while true; do
  for ((slot = 1; slot <= slots; slot++)); do
    ran=""
    if command -v flock >/dev/null 2>&1; then
      try_slot_flock "$slot" "$@"
    else
      try_slot_file "$slot" "$@"
    fi
    rc=$?
    [ -z "$ran" ] || exit "$rc"
  done
  if [ -z "$waiting_said" ]; then
    echo "[heavy.sh] all $slots slots busy, waiting: $*" >&2
    dl_event heavy queued pid="$$" ${DL_GATE_PID:+"gate_pid=$DL_GATE_PID"} detail="$(heavy_label "$@")"
    waiting_said=yes
  fi
  sleep "$poll_seconds"
done
