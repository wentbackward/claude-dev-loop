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
# the project's heavy.clean_temp globs, old pytest base directories (the 5 newest are kept), dead locks.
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
  for entry in "$lock_dir"/slot*.d; do
    [ -d "$entry" ] || continue
    if ! kill -0 "$(cat "$entry/pid" 2>/dev/null || echo 0)" 2>/dev/null; then rm -rf -- "$entry"; fi
  done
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

# try_slot_mkdir SLOT COMMAND...: the same with a lock directory, for systems without flock (macOS).
try_slot_mkdir() {
  local slot=$1 rc=0 slot_dir="$lock_dir/slot$1.d" release
  shift
  if mkdir "$slot_dir" 2>/dev/null; then
    ran=yes
    echo $$ >"$slot_dir/pid"
    release="rm -rf -- $(printf '%q' "$slot_dir")"
    # shellcheck disable=SC2064  # the path is expanded now on purpose
    trap "$release" EXIT
    release_on_signal "$release"
    run_in_slot "$slot" "$@"
    rc=$?
    rm -rf -- "$slot_dir"
    trap - EXIT TERM INT HUP
  elif [ ! -w "$lock_dir" ]; then
    dl_die "cannot write to $lock_dir"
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
      try_slot_mkdir "$slot" "$@"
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
