#!/usr/bin/env bash
# Gate a batch of ready branches with ONE full run of the project's checks (a merge train).
#
# Usage: gate-train.sh <branch> [<branch> ...]          (branches in merge order)
#
# In the gate worktree, stacks each <remote>/<branch> on the latest <remote>/<base> in order, keeping each
# branch's rebased head as train-<branch>. A branch already stacked on the previous one in the train replays
# only its own commits (rebase --onto), so no branch ever carries foreign commits. With "merge":
# {"union_files": [...]} (off by default) the rebase keeps both conflicting hunks of those files whole when
# both sides only added lines (the base side first, then the branch; any other conflict hunk stops; what git
# merges cleanly stays git's own result; scripts/union-merge.sh, passed with a temporary core.attributesFile
# for that command only, see dl_union_attributes); a conflict in any other file stops the train as before,
# and a conflict names its files. With "merge.union_files", a branch stacked on any earlier branch of this train
# also replays only its own commits (lib/stack.sh); the commits of a branch that merged in another train replay.
# An entry that is in a listed file more times after the replay than before it stops the train as a conflict in
# that file ("TRAIN double entry in <file>: <entry>"). The gate prints the commits it leaves out of a branch, and
# a note for a branch that replays no commits. The replay leaves out merge commits: a merge commit that is not
# what git makes of its parents (a new file, a solved conflict, "-s ours") stops the train and is named
# ("TRAIN merge commit of <branch> has a change of its own: <commit> ..."), unless merge-train.sh made and recorded
# it. The gate makes these merges in a temporary worktree of its own and removes it. When git cannot make a merge
# for another reason, or cannot check out a branch (an untracked file in the gate worktree is in the way), the gate
# ends with exit 2 and the error of git. Then it runs every check
# of .dev-loop.json "checks" once on the top of the stack; heavy checks run through heavy.sh, so the
# machine-wide slot limit and memory cap apply.
#
# Right after stacking, a branch that changes its .dev-loop.json (any top-level key, compared as normalized JSON
# with the train ref below it) needs a reason under "## Config" in its notes, else it is named with the keys
# and the train ends TRAIN RED; "architecture" has its own rule below, and the first .dev-loop.json on a base
# (the setup branch) is not judged.
#
# Options (.dev-loop.json, all off by default):
#   "affected": {"command", "summary", "heavy"} (or a plain command): run first, after gate_setup, with
#     DL_CHANGED_FILES naming a file that lists the paths the train changes against the base, one per line
#     (train-changed-files.txt in the logs directory, kept until the next train; also set for gate_setup
#     and the checks). Without "affected" the list is not made and the variable is not set.
#   "parallel": true    run the checks at the same time (each heavy one in its own heavy.sh slot), each in
#                       its own process group; the results print in config order once all have ended.
#   "fail_fast": true   after the first failure (affected or a check), skip the checks not started yet and
#                       stop the running ones (SIGTERM to their process groups, SIGKILL after
#                       DEV_LOOP_STOP_GRACE_SECONDS, default 10); they print as "<name> stopped", or
#                       with their rc when they had ended with 0. A SIGTERM, SIGINT or SIGHUP to this
#                       script in parallel mode stops the running checks the same way (TRAIN RED).
#   "docs": {"aspects", "map", ...}  right after stacking, run docs-check.sh for each branch on its own
#                       commits (from the train ref below it, or the base) with its notes file; a red branch
#                       is named and the train ends TRAIN RED before gate_setup and the checks.
#   "architecture": {"check", "cards", "baseline", "budget"}  after gate_setup and before the checks: a
#                       branch whose commits add baseline entries, change card headers so that violations
#                       disappear or change "architecture" in .dev-loop.json needs a reason under "## Architecture" in its notes; then arch-check.sh
#                       on the train's top. With a new violation, or a baseline entry the train fixed but
#                       kept, each branch's train ref is checked in order and named; TRAIN RED.
#   "scenarios": {"dir", "run", "judge", ...}  the stage "scenarios" (scenario-stage.sh) after the checks
#                       pass, or alongside them with "parallel": judges the train's top against the holdout
#                       scenarios; its unsatisfied and sealed lines print in full in the summary.
#   "stall_minutes": n  in a check entry, "affected" or "scenarios": the stage runs in its own process group
#                       and is stopped (as fail_fast stops one) when its log has not grown for n minutes; it
#                       prints "<name> stalled: no output for <n> min" and the train is red. A heavy stage
#                       waiting in heavy.sh for a slot is not stalled: its clock starts with the slot.
#                       DEV_LOOP_STALL_UNIT_SECONDS (default 60) is the length of one such minute (tests).
#
# Before stacking, it deletes the train-<branch> refs of earlier trains (red ones, or those of branches no
# longer in a train) for loop branches (github.feature_patterns); it keeps those of this train and of a
# green train still waiting to merge, and never touches other branches whose names start with train-. While it
# runs, the train is recorded in train-running.txt, so cleanup.sh leaves its refs alone.
#
# After the checks, the test work dirs named in the logs of the stages that ran ("(work dir PATH)", as
# tests/smoke.sh and tests/identity.sh print when they start and at the end of a red run) are recorded in
# gate-work-dirs.txt in the state directory; of each suite's (dev-loop-smoke.*, dev-loop-identity.*) only
# the newest recorded one is kept, the older ones are removed unless something in them changed in the last
# DEV_LOOP_WORK_DIR_SETTLE_MINUTES (default 10) (lib/workdirs.sh: only a suite's own mktemp dir in TMPDIR,
# owned by the user, never a symlink).
#
# With "factory": "dark", a green train records each of its branches that changes .dev-loop.json as a critical
# decision (decisions.sh), so the user's report does not depend on the orchestrator.
#
# Exit: 0 TRAIN GREEN (recorded for merge-train.sh), 1 TRAIN RED, 2 usage/config, 3 rebase conflict, double entry
# or a change that only a merge commit has (the output names the branch: drop it from the train, rebase it after the others merge).
set -u
scripts_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/common.sh
. "$scripts_dir/lib/common.sh"
# shellcheck source=lib/stack.sh
. "$scripts_dir/lib/stack.sh"
dl_branch_args "$0" "$@"

[ $# -gt 0 ] || dl_die "usage: gate-train.sh <branch> [<branch> ...]"
dl_load_train_config "$1"
[ "$(cfg_len checks)" -gt 0 ] || dl_die "no \"checks\" in $DL_CONFIG"

gate=$(dl_ensure_gate_worktree) || exit 2
logs=$(dl_logs_dir)
mkdir -p "$logs" "$DL_STATE" || dl_die "cannot create $logs"
train_file=$(dl_train_file)
running_file=$(dl_running_file)
printf '%s %s\n' "$$" "$*" >"$running_file"
# train_ended RC: on exit, forget the running train and record its end with the exit status and outcome.
# shellcheck disable=SC2329  # called from the EXIT trap
train_ended() {
  local result=error
  rm -f "$running_file" "${DL_UNION_ATTRIBUTES:-}"
  dl_remove_merge_worktree
  case $1 in 0) result=green ;; 1) result=red ;; 3) result=conflict ;; esac
  dl_event gate train-ended rc="$1" result="$result"
}
DL_UNION_ATTRIBUTES="" DL_MERGE_WORKTREE="" # set below; never inherited paths for the trap to remove
trap 'train_ended $?' EXIT
dl_event gate train-started pid="$$" branches="$*"
# The stages' heavy.sh jobs name this gate in their events, so status.sh can tell them from other jobs.
export DL_GATE_PID=$$

# Stale train refs: everything but this train and the unmerged branches of a waiting green train.
keep_train=" $* "
[ -f "$train_file" ] && keep_train+=$(awk '$4 != "merged" {printf "%s ", $1}' "$train_file")
rm -f "$train_file"
cd "$gate" || exit 2

git fetch -q --prune "$DL_REMOTE" || dl_die "git fetch $DL_REMOTE failed"
git rebase --abort >/dev/null 2>&1
DL_UNION_ATTRIBUTES=$(dl_union_attributes) || dl_die "cannot write the attributes file for merge.union_files"
git checkout -q --detach "$DL_REMOTE/$DL_BASE" || dl_die "cannot check out $DL_REMOTE/$DL_BASE"
git for-each-ref --format='%(refname:strip=2)' refs/heads | while read -r ref; do # (a ref glob stops at "/")
  [[ "$ref" == train-* && "$keep_train" != *" ${ref#train-} "* ]] && dl_loop_branch "${ref#train-}" &&
    git branch -q -D "$ref" >/dev/null 2>&1
done

base_ref="$DL_REMOTE/$DL_BASE"
previous=""
stacked=()
records=""

# upstream_of BRANCH: the commit after which the branch's own commits start; only with merge.union_files does
# it look below the previous branch (without it, a repeated commit conflicts or changes nothing).
upstream_of() {
  if [ -n "$DL_UNION_ATTRIBUTES" ]; then
    dl_own_start "$DL_REMOTE/$1" "$DL_REMOTE/$DL_BASE" ${stacked[@]+"${stacked[@]}"}
  elif [ -n "$previous" ] && git merge-base --is-ancestor "$DL_REMOTE/$previous" "$DL_REMOTE/$1"; then
    git rev-parse "$DL_REMOTE/$previous"
  else
    git merge-base "$DL_REMOTE/$1" "$DL_REMOTE/$DL_BASE"
  fi
}

# stop_at BRANCH: leave the branch that cannot stack, name it and end the gate.
stop_at() {
  git checkout -q --detach "$DL_REMOTE/$DL_BASE"
  echo "TRAIN rebase conflict at $1"
  exit 3
}

for branch in "$@"; do
  git rev-parse -q --verify "$DL_REMOTE/$branch^{commit}" >/dev/null ||
    dl_die "$DL_REMOTE/$branch does not exist (push the branch first)"
  source_head=$(git rev-parse "$DL_REMOTE/$branch")
  git branch -q -f "train-$branch" "$source_head"
  git checkout -q "train-$branch" || dl_die "cannot check out $branch in the gate worktree $gate (see the git error above)"
  start=$(upstream_of "$branch")
  dl_report_merge_changes "$branch" "$start" "$source_head" "$DL_REMOTE/$DL_BASE" || stop_at "$branch"
  if ! dl_git_union rebase -q --merge --onto "$base_ref" "$start" >/dev/null 2>&1; then
    dl_conflict_files "TRAIN"
    git rebase --abort >/dev/null 2>&1
    stop_at "$branch"
  fi
  if [ -n "$DL_UNION_ATTRIBUTES" ]; then
    dl_report_doubles "TRAIN" "$base_ref" "$source_head" HEAD || stop_at "$branch"
  fi
  dl_report_replay "$branch" "$DL_REMOTE/$DL_BASE" "$start" "$base_ref" HEAD
  base_ref="train-$branch"
  previous=$branch
  stacked+=("$DL_REMOTE/$branch")
  records+="$branch $source_head $(git rev-parse HEAD) pending"$'\n'
  echo "stacked $branch -> $(git rev-parse --short HEAD)"
done
dl_remove_merge_worktree

# shellcheck source=lib/reasons.sh
. "$scripts_dir/lib/reasons.sh"
# shellcheck source=lib/workdirs.sh
. "$scripts_dir/lib/workdirs.sh"

# check_rules: a branch that changes its .dev-loop.json in any key but "architecture" (compared as normalized
# JSON with the train ref below it, or the base) needs a reason under "## Config" in its notes: the gate reads
# the main checkout's config, so the change would apply unchecked once merged. A red branch is named with its
# keys and the train ends before the docs stage and the checks. A branch that adds the first .dev-loop.json
# (the setup branch) is not judged, and the gate says so.
check_rules() {
  local branch from="$DL_REMOTE/$DL_BASE" keys red=""
  for branch in "$@"; do
    if ! git cat-file -e "$from:.dev-loop.json" 2>/dev/null &&
      git cat-file -e "train-$branch:.dev-loop.json" 2>/dev/null; then
      echo "first .dev-loop.json on $DL_BASE, not judged: the user reviews it ($branch)"
    fi
    keys=$(dl_gate_rules_changed "$from" "train-$branch" | paste -sd, - | sed 's/,/, /g')
    if [ -n "$keys" ] && ! dl_notes_reason "$(dl_note_file "$branch")" config; then
      echo "config-check red for $branch: it changes .dev-loop.json ($keys) without a reason under \"## Config\" in its notes"
      red=yes
    fi
    from="train-$branch"
  done
  [ -z "$red" ] && return 0
  git checkout -q --detach "$DL_REMOTE/$DL_BASE"
  echo "TRAIN RED"
  exit 1
}
check_rules "$@"

# shellcheck source=lib/docs.sh
. "$scripts_dir/lib/docs.sh"

# check_docs: with "docs" configured, docs-check.sh on each branch's own commits (from the train ref below
# it, or the base, to its train ref) with its notes file; a red branch ends the train before the checks.
check_docs() {
  local branch from="$DL_REMOTE/$DL_BASE" out rc red=""
  for branch in "$@"; do
    out=$("$scripts_dir/docs-check.sh" "$from" "train-$branch" "$(dl_note_file "$branch")" 2>&1)
    rc=$?
    if [ "$rc" -ne 0 ]; then
      echo "docs-check red for $branch ($(git rev-parse --short "$from")..$(git rev-parse --short "train-$branch")):"
      printf '%s\n' "$out" | sed 's/^/  /'
      [ "$rc" -eq 1 ] || { git checkout -q --detach "$DL_REMOTE/$DL_BASE"; exit 2; }
      red=yes
    fi
    from="train-$branch"
  done
  if [ -n "$red" ]; then
    git checkout -q --detach "$DL_REMOTE/$DL_BASE"
    echo "TRAIN RED"
    exit 1
  fi
  echo "docs-check green for $# branch(es)"
}
dl_docs_on && check_docs "$@"

if [ -n "$(cfg affected "")" ]; then
  DL_CHANGED_FILES="$logs/train-changed-files.txt"
  git diff --name-only --no-renames "$DL_REMOTE/$DL_BASE" HEAD >"$DL_CHANGED_FILES" ||
    dl_die "cannot list the changed files"
  export DL_CHANGED_FILES
fi

setup=$(cfg gate_setup "")
if [ -n "$setup" ]; then
  dl_event gate stage-started stage=gate_setup log="$logs/train-setup.log"
  bash -c "$setup" >"$logs/train-setup.log" 2>&1
  setup_rc=$?
  dl_event gate stage-ended stage=gate_setup rc="$setup_rc"
  if [ "$setup_rc" -ne 0 ]; then
    echo "gate_setup failed (log: $logs/train-setup.log)"
    echo "TRAIN RED"
    exit 1
  fi
fi

# shellcheck source=lib/arch.sh
. "$scripts_dir/lib/arch.sh"

# arch_lines OUTPUT: the new violations and errors of an arch-check.sh output.
arch_lines() {
  printf '%s\n' "$1" | grep -E '^arch-check: (new|error:) '
}

# arch_entries OUTPUT TAG...: the entries an arch-check.sh output prints with these tags (new, known, fixed).
arch_entries() {
  local output=$1 tag
  shift
  for tag in "$@"; do
    printf '%s\n' "$output" | sed -n "s/^arch-check: $tag //p" | sed 's/ (remove it from the baseline)$//'
  done
}

# arch_loosened FROM BRANCH: a branch without a reason in its notes may not change card headers so that
# violations disappear (checked only when a header changed); red prints why and returns 1.
arch_loosened() {
  local hidden rc
  dl_arch_notes_reason "$(dl_note_file "$2")" && return 0
  dl_arch_headers_changed "$1" "train-$2" || return 0
  git checkout -q "train-$2" 2>/dev/null
  hidden=$("$scripts_dir/arch-check.sh" --loosened "$1" "train-$2" 2>&1)
  rc=$?
  [ "$rc" -eq 0 ] && return 0
  if [ "$rc" -ne 1 ]; then
    echo "arch-check error for $2 (--loosened):"
    printf '%s\n' "$hidden" | sed 's/^/  /'
    git checkout -q --detach "$DL_REMOTE/$DL_BASE"
    exit 2
  fi
  echo "arch-check red for $2: its card header edits hide violations, without a reason under \"## Architecture\" in its notes:"
  printf '%s\n' "$hidden" | sed -n 's/^arch-check: hidden by a card edit: /  /p'
  echo "  (a renamed or removed component's violations show here under its old name)"
  return 1
}

# arch_config_changed FROM BRANCH: a branch without a reason in its notes may not change the "architecture"
# block of its .dev-loop.json (the gate reads the main checkout's, so the change would apply unchecked once
# merged); red prints why and returns 1.
arch_config_changed() {
  local before after
  before=$(git show "$1:.dev-loop.json" 2>/dev/null | dl_json_normalized architecture)
  after=$(git show "train-$2:.dev-loop.json" 2>/dev/null | dl_json_normalized architecture)
  [ "$before" = "$after" ] && return 0
  dl_arch_notes_reason "$(dl_note_file "$2")" && return 0
  echo "arch-check red for $2: it changes \"architecture\" in .dev-loop.json without a reason under \"## Architecture\" in its notes:"
  echo "  before: ${before:-none}"
  echo "  after:  ${after:-none}"
  return 1
}

# arch_stale TOP_OUTPUT TOP: the baseline entries the top reports as fixed that occurred at the base: the train
# fixed them, so it must remove them (checks out the base in place, then the train's top again).
arch_stale() {
  local fixed base_out gone rc
  fixed=$(arch_entries "$1" fixed)
  [ -n "$fixed" ] || return 0
  git checkout -q --detach "$DL_REMOTE/$DL_BASE" 2>/dev/null
  base_out=$("$scripts_dir/arch-check.sh" "$DL_REMOTE/$DL_BASE" 2>&1)
  rc=$?
  if [ "$rc" -ne 0 ] && [ "$rc" -ne 1 ]; then
    echo "arch-check error on the base, needed to judge the fixed entries at the train's top:"
    printf '%s\n' "$base_out" | sed 's/^/  /'
    return 2
  fi
  git checkout -q "train-$2"
  gone=$(dl_arch_compare <(printf '%s\n' "$fixed") <(arch_entries "$base_out" new known) | dl_arch_tagged fixed)
  printf '%s\n' "$fixed" | grep -vxF -f <(printf '%s\n' "$gone")
  return 0
}

# check_arch: with "architecture" configured, a branch may add baseline entries, change card headers so
# that violations disappear, or change "architecture" in .dev-loop.json, only with a reason in its notes' "## Architecture" section; then arch-check.sh
# on the train's top (HEAD). When the top is red, or reports as fixed baseline entries that occurred at the
# base (the branch that fixes an entry removes it), each branch's train ref is checked in order and named
# for the new lines it brings, or the kept fixed entries, first.
check_arch() {
  local branch from="$DL_REMOTE/$DL_BASE" added out rc red="" top seen="" branch_out fresh stale kept named=""
  local rc_stale
  for branch in "$@"; do
    added=$(dl_arch_baseline_growth "$from" "train-$branch")
    if [ -n "$added" ] && ! dl_arch_notes_reason "$(dl_note_file "$branch")"; then
      echo "arch-check red for $branch: it adds baseline entries without a reason under \"## Architecture\" in its notes:"
      printf '%s\n' "$added" | sed 's/^/  /'
      red=yes
    fi
    arch_loosened "$from" "$branch" || red=yes
    arch_config_changed "$from" "$branch" || red=yes
    from="train-$branch"
    top=$branch
  done
  git checkout -q "train-$top"
  out=$("$scripts_dir/arch-check.sh" HEAD 2>&1)
  rc=$?
  if [ "$rc" -ne 0 ] && [ "$rc" -ne 1 ]; then
    echo "arch-check error on the train's top ($top):"
    printf '%s\n' "$out" | sed 's/^/  /'
    git checkout -q --detach "$DL_REMOTE/$DL_BASE"
    exit 2
  fi
  stale=$(arch_stale "$out" "$top")
  rc_stale=$?
  if [ "$rc_stale" -ne 0 ]; then
    printf '%s\n' "$stale"
    git checkout -q --detach "$DL_REMOTE/$DL_BASE"
    exit 2
  fi
  if [ "$rc" -eq 1 ] || [ -n "$stale" ]; then
    for branch in "$@"; do
      if [ "$branch" = "$top" ]; then
        branch_out=$out
      else
        # In place (where gate_setup ran) when the checkout works, else in a temporary worktree.
        git checkout -q "train-$branch" 2>/dev/null
        branch_out=$("$scripts_dir/arch-check.sh" "train-$branch" 2>&1)
      fi
      fresh=$(arch_lines "$branch_out" | grep -vxF -f <(printf '%s\n' "$seen"))
      if [ -n "$fresh" ]; then
        echo "arch-check red for $branch ($(git rev-parse --short "train-$branch")):"
        printf '%s\n' "$fresh" | sed 's/^/  /'
        seen+="$fresh"$'\n'
      fi
      kept=$(arch_entries "$branch_out" fixed | grep -xF -f <(printf '%s\n' "$stale") |
        grep -vxF -f <(printf '%s\n' "$named"))
      if [ -n "$kept" ]; then
        echo "arch-check red for $branch: it fixes baseline entries but keeps them; remove them from the baseline:"
        printf '%s\n' "$kept" | sed 's/^/  /'
        named+="$kept"$'\n'
      fi
    done
    git checkout -q "train-$top"
    if [ -z "$seen$named" ]; then
      echo "arch-check red on the train's top ($top):"
      printf '%s\n' "$out" | sed 's/^/  /'
      [ -z "$stale" ] || printf '  fixed at the top but kept in the baseline: %s\n' "$stale"
    fi
    red=yes
  else
    printf '%s\n' "$out" | grep -E '^arch-check: (fixed|note:) ' | sed 's/^/  /'
  fi
  if [ -n "$red" ]; then
    git checkout -q --detach "$DL_REMOTE/$DL_BASE"
    echo "TRAIN RED"
    exit 1
  fi
  echo "arch-check green on the train's top: $(printf '%s\n' "$out" | tail -n 1 | sed 's/^arch-check: ok ([^)]*): //')"
}
dl_arch_on && check_arch "$@"

# entry_field PATH FIELD DEFAULT: a field of the check entry at PATH; a plain string entry is its command.
entry_field() {
  local entry
  entry=$(cfg "$1" "")
  case "$entry" in
    "{"*) cfg "$1.$2" "$3" ;;
    *) if [ "$2" = command ]; then printf '%s\n' "$entry"; else printf '%s\n' "$3"; fi ;;
  esac
}

# stall_value NAME VALUE: VALUE when it is a positive whole number of minutes; else nothing, with a
# warning for a value that is set (the stall timeout is then off for that stage).
stall_value() {
  case $2 in
    "") return 0 ;;
    *[!0-9]*) ;;
    *) [ $((10#$2)) -gt 0 ] && printf '%s\n' $((10#$2)) && return 0 ;;
  esac
  dl_warn "$1: stall_minutes \"$2\" is not a positive whole number; no stall timeout"
}

# The stages in order: the affected stage (if configured) first, then the checks.
names=() commands=() heavies=() patterns=() results=() pids=() stalls=()
add_stage() { # add_stage CONFIG_PATH DEFAULT_NAME
  names+=("$(entry_field "$1" name "$2")")
  commands+=("$(entry_field "$1" command "")")
  heavies+=("$(entry_field "$1" heavy true)")
  patterns+=("$(entry_field "$1" summary "")")
  stalls+=("$(stall_value "${names[${#names[@]} - 1]}" "$(entry_field "$1" stall_minutes "")")")
  results+=("")
  pids+=("")
}
first_check=0
if [ -n "$(cfg affected "")" ]; then
  add_stage affected affected
  first_check=1
fi
count=$(cfg_len checks)
for ((i = 0; i < count; i++)); do add_stage "checks.$i" "check-$((i + 1))"; done
checks_end=${#names[@]}
scenario_stage=""
# shellcheck source=lib/scenarios.sh
. "$scripts_dir/lib/scenarios.sh"
if dl_scenarios_on; then # the scenario stage: after the checks pass, or alongside them with parallel
  scenario_stage=$checks_end
  names+=(scenarios) commands+=("$(printf '%q' "$scripts_dir/scenario-stage.sh")")
  heavies+=("$(cfg scenarios.heavy true)") patterns+=("$DL_SCENARIOS_SUMMARY") results+=("") pids+=("")
  stalls+=("$(stall_value scenarios "$(cfg scenarios.stall_minutes "")")")
fi
stages=${#names[@]}
parallel=$(cfg parallel false)
fail_fast=$(cfg fail_fast false)
grace=${DEV_LOOP_STOP_GRACE_SECONDS:-10}
stall_unit=${DEV_LOOP_STALL_UNIT_SECONDS:-60}
case $stall_unit in
  *[!0-9]* | "") stall_unit=0 ;;
  *) stall_unit=$((10#$stall_unit)) ;;
esac
if [ "$stall_unit" -le 0 ]; then
  dl_warn "DEV_LOOP_STALL_UNIT_SECONDS \"${DEV_LOOP_STALL_UNIT_SECONDS:-}\" is not a positive whole number; using 60"
  stall_unit=60
fi
failed=""
log_sizes=() log_changed=()

log_of() { printf '%s/train-%s.log\n' "$logs" "${names[$1]//[^A-Za-z0-9_.-]/_}"; }

# stage_command INDEX: the argv that runs a stage (heavy stages through heavy.sh).
stage_command() {
  if [ "${heavies[$1]}" = false ]; then
    stage_argv=(bash -c "${commands[$1]}")
  else
    stage_argv=("$scripts_dir/heavy.sh" bash -c "${commands[$1]}")
  fi
}

# result_line INDEX: the line printed for a stage's outcome.
result_line() {
  case "${results[$1]}" in
    skipped) echo "${names[$1]} skipped" ;;
    stopped) echo "${names[$1]} stopped (log: $(log_of "$1"))" ;;
    stalled) echo "${names[$1]} stalled: no output for ${stalls[$1]} min (log: $(log_of "$1"))" ;;
    *) echo "${names[$1]} ${results[$1]} (log: $(log_of "$1"))" ;;
  esac
}

# record INDEX RC: store a stage's exit status; a failure under fail_fast stops the train.
record() {
  results[$1]="rc=$2"
  dl_event gate stage-ended stage="${names[$1]}" rc="$2"
  if [ "$2" -ne 0 ]; then
    all_green=""
    [ "$fail_fast" = true ] && failed=yes
  fi
}

# run_sequential FROM TO: run stages FROM..TO-1 one after the other, printing each result as it ends.
run_sequential() {
  local i
  for ((i = $1; i < $2; i++)); do
    if [ -n "$failed" ]; then
      results[i]=skipped
    elif [ -n "${stalls[i]}" ]; then
      run_parallel "$i" $((i + 1)) # in its own process group, so a stall can stop it
      continue
    else
      stage_command "$i"
      dl_event gate stage-started stage="${names[i]}" log="$(log_of "$i")"
      "${stage_argv[@]}" >"$(log_of "$i")" 2>&1
      record "$i" $?
    fi
    result_line "$i"
  done
}

# collect INDEX: if the stage's process has ended, record its status (bash keeps it for wait).
collect() {
  [ -n "${pids[$1]}" ] || return 1
  kill -0 "${pids[$1]}" 2>/dev/null && return 1
  wait "${pids[$1]}"
  record "$1" $?
  pids[$1]=""
}

# stop_stages RESULT INDEX...: stop these running stages' process groups (TERM, then KILL after the grace
# period) and mark them RESULT (stopped or stalled; a stall counts as a failure for fail_fast). A stage
# whose process still ended with 0 (it had finished just before the TERM came, a race within the poll
# interval) prints rc=0 instead of stopped or stalled; the train stays red, since the stop was decided.
stop_stages() {
  local result=$1 i deadline alive
  shift
  for i in "$@"; do
    kill -TERM -- "-${pids[i]}" 2>/dev/null
    results[i]=$result
    dl_event gate stage-ended stage="${names[i]}" result="$result"
    all_green=""
    [ "$result" = stalled ] && [ "$fail_fast" = true ] && failed=yes
  done
  deadline=$(($(date +%s) + grace))
  while true; do
    alive=""
    for i in "$@"; do kill -0 -- "-${pids[i]}" 2>/dev/null && alive=yes; done
    [ -n "$alive" ] && [ "$(date +%s)" -lt "$deadline" ] || break
    sleep 0.2
  done
  for i in "$@"; do
    kill -KILL -- "-${pids[i]}" 2>/dev/null
    wait "${pids[i]}" 2>/dev/null && results[i]="rc=0"
    pids[i]=""
  done
}

# stop_running: stop every stage still running.
stop_running() {
  local i running=()
  for ((i = 0; i < stages; i++)); do
    [ -n "${pids[i]}" ] || continue
    collect "$i" && continue
    running+=("$i")
  done
  [ ${#running[@]} -eq 0 ] || stop_stages stopped "${running[@]}"
}

# stop_stalled FROM TO: stop the running stages of FROM..TO-1 with a stall_minutes whose log has not grown
# for that long. A heavy stage counts from the moment heavy.sh gave it a slot (its "acquired" line,
# DL_HEAVY_ACQUIRED_RE), so a stage queued for a slot is never stalled; one whose line never appears is never
# stopped (on purpose: when in doubt the stage runs on, as without stall_minutes).
stop_stalled() {
  local i now size stalled=()
  now=$(date +%s)
  for ((i = $1; i < $2; i++)); do
    [ -n "${pids[i]}" ] && [ -n "${stalls[i]}" ] || continue
    size=$(wc -c <"$(log_of "$i")" 2>/dev/null | tr -d ' ')
    if [ "${heavies[i]}" != false ] &&
      ! grep -qE "$DL_HEAVY_ACQUIRED_RE" "$(log_of "$i")" 2>/dev/null; then
      size=queued
    fi
    if [ "$size" = queued ] || [ "$size" != "${log_sizes[i]}" ]; then
      log_sizes[i]=$size
      log_changed[i]=$now
    elif [ $((now - log_changed[i])) -ge $((stalls[i] * stall_unit)) ]; then
      stalled+=("$i")
    fi
  done
  [ ${#stalled[@]} -eq 0 ] && return 0
  for i in "${stalled[@]}"; do echo "${names[i]}: no output for ${stalls[i]} min, stopping it"; done
  stop_stages stalled "${stalled[@]}"
}

# interrupted FROM TO: this script got a signal while stages FROM..TO-1 ran: stop them, report, exit red.
# shellcheck disable=SC2329  # called from the signal trap in run_parallel
interrupted() {
  local i
  stop_running
  for ((i = $1; i < $2; i++)); do [ -z "${results[i]}" ] || result_line "$i"; done
  git checkout -q --detach "$DL_REMOTE/$DL_BASE"
  echo "TRAIN RED"
  exit 1
}

# run_parallel FROM TO: start stages FROM..TO-1 at once, each in its own process group; wait for all,
# or stop the rest after the first failure under fail_fast; then print the results in config order.
run_parallel() {
  local i running
  # shellcheck disable=SC2064  # the range is expanded now on purpose
  trap "interrupted $1 $2" TERM INT HUP
  for ((i = $1; i < $2; i++)); do
    if [ -n "$failed" ]; then
      results[i]=skipped
      continue
    fi
    stage_command "$i"
    dl_event gate stage-started stage="${names[i]}" log="$(log_of "$i")"
    dl_new_session "${stage_argv[@]}" </dev/null >"$(log_of "$i")" 2>&1 &
    pids[i]=$!
    log_sizes[i]="" log_changed[i]=$(date +%s)
  done
  while true; do
    stop_stalled "$1" "$2"
    running=""
    for ((i = $1; i < $2; i++)); do
      collect "$i" || { [ -n "${pids[i]}" ] && running=yes; }
    done
    if [ -n "$failed" ] && [ -n "$running" ]; then
      echo "fail_fast: a check failed, stopping the others"
      stop_running
      running=""
    fi
    [ -n "$running" ] || break
    sleep 0.5
  done
  trap - TERM INT HUP
  for ((i = $1; i < $2; i++)); do result_line "$i"; done
}

# record_decisions BRANCH...: in dark mode, record each branch that changes its .dev-loop.json (any key,
# "architecture" too) as a critical decision for the user's report, with the reasons of its notes. The key is the
# branch and the content of the file, so another gate of the same head, or of a -vN of it, records nothing new.
# The first .dev-loop.json on a base is not recorded: the user reviews the setup.
record_decisions() {
  local branch from="$DL_REMOTE/$DL_BASE" keys note ticket why
  dl_factory_decides || return 0
  for branch in "$@"; do
    keys=$(dl_gate_rules_changed "$from" "train-$branch")
    if git cat-file -e "$from:.dev-loop.json" 2>/dev/null &&
      [ "$(git show "$from:.dev-loop.json" | dl_json_normalized architecture)" != \
        "$(git show "train-$branch:.dev-loop.json" 2>/dev/null | dl_json_normalized architecture)" ]; then
      keys+="${keys:+$'\n'}architecture"
    fi
    if [ -n "$keys" ]; then
      note=$(dl_note_file "$branch")
      ticket=$(dl_notes_ticket "$note" "$branch")
      why=$(dl_notes_section "$note" config; dl_notes_section "$note" architecture)
      "$scripts_dir/decisions.sh" add gate ticket="$ticket" \
        what="$branch changes .dev-loop.json ($(printf '%s\n' "$keys" | paste -sd, - | sed 's/,/, /g'))" \
        why="${why:-no reason in the notes}" alternative="do not merge the branch" \
        reverse="revert its merge, or put back these keys from: git show $(git rev-parse "$DL_REMOTE/$DL_BASE"):.dev-loop.json" \
        key="gate-config $(printf '%s' "$branch" | sed -E 's/-v[0-9]+$//') $(git rev-parse -q --verify "$DL_REMOTE/$branch:.dev-loop.json" || echo deleted)" >/dev/null ||
        dl_die "cannot record the critical decision of $branch"
    fi
    from="train-$branch"
  done
}

all_green=yes
run_sequential 0 "$first_check"
if [ "$parallel" = true ]; then
  run_parallel "$first_check" "$stages"
else
  run_sequential "$first_check" "$checks_end"
  [ -n "$all_green" ] || failed=yes # the scenario stage runs only after the checks pass
  run_sequential "$checks_end" "$stages"
fi

summary=""
for ((i = 0; i < stages; i++)); do
  case "${results[i]}" in rc=*) ;; *) continue ;; esac
  log=$(log_of "$i")
  if [ "$i" = "$scenario_stage" ]; then
    summary+="$(grep -E -- "${patterns[i]}" "$log")"$'\n'
  elif [ -n "${patterns[i]}" ]; then
    summary+="$(grep -E -- "${patterns[i]}" "$log" | tail -n 3)"$'\n'
  else
    summary+="$(tail -n 2 "$log")"$'\n'
  fi
done
printf '%s' "$summary" | sed '/^$/d'
# Only the logs of stages that ran in this run: a skipped stage's log is left over from an earlier run.
stage_logs=()
for ((i = 0; i < stages; i++)); do
  case "${results[i]}" in rc=* | stopped | stalled) stage_logs+=("$(log_of "$i")") ;; esac
done
dl_prune_work_dirs "$DL_STATE/gate-work-dirs.txt" ${stage_logs[@]+"${stage_logs[@]}"}

git checkout -q --detach "$DL_REMOTE/$DL_BASE"
if [ -n "$all_green" ]; then
  record_decisions "$@"
  printf '%s' "$records" >"$train_file"
  echo "TRAIN GREEN"
  exit 0
fi
echo "TRAIN RED"
exit 1
