#!/usr/bin/env bash
# Merge the permission rules the loop needs into the project's Claude Code settings: the template's
# and the project's rules (its commands, and one Bash(<prefix> *) per accepted "targeted" entry, whose arguments
# the guard checks; a refused entry is a warning) into .claude/settings.json, the plugin-script rules (this
# machine's plugin path) into .claude/settings.local.json, with the absolute notes directory, worktrees_dir and gate directory in its
# permissions.additionalDirectories (so auto mode edits there without a prompt). It removes only the rules that
# it wrote itself, now or in an earlier version, and that the present version and mode ("factory",
# "release.unattended", "guard") do not want; every other rule stays. When the owner removed all ask rules of the
# plugin, it does not add them again and says so. A dry run by default, ending with the owner's apply command when
# anything changes; --apply writes.
#
# Usage: permissions.sh [--apply]
set -u
scripts_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/common.sh
. "$scripts_dir/lib/common.sh"
dl_help "$0" "${1:-}"
# shellcheck source=lib/permissions.sh
. "$scripts_dir/lib/permissions.sh"

# perm_lists_json RULES: "<list><TAB><rule>" lines as {"allow": [...], "ask": [...], "deny": [...],
# "additionalDirectories": [...]} (lists with entries only).
perm_lists_json() {
  local list out=""
  for list in allow ask deny additionalDirectories; do
    [ -n "$(printf '%s\n' "$1" | awk -F'\t' -v l="$list" '$1 == l')" ] || continue
    out="${out:+$out,}\"$list\":$(printf '%s\n' "$1" | awk -F'\t' -v l="$list" '$1 == l { print $2 }' | dl_json_list)"
  done
  printf '{%s}' "$out"
}

# perm_merge FILE ADD_JSON REMOVE_JSON: append the ADD_JSON lists to FILE's permissions and take the rules of the
# REMOVE_JSON lists out of the same lists there, keeping every other key and rule.
perm_merge() {
  local tmp="$1.dev-loop.tmp"
  if dl_have_jq; then
    jq --argjson add "$2" --argjson remove "$3" '.permissions = ((.permissions // {}) as $p
      | reduce ($add | keys_unsorted[]) as $k ($p; .[$k] = ((.[$k] // []) + $add[$k]))
      | reduce ($remove | keys_unsorted[]) as $k (.;
          .[$k] |= map(select(. as $r | any($remove[$k][]; . == $r) | not))))' "$1" >"$tmp"
  else
    python3 -I -c '
import json, sys
settings = json.load(open(sys.argv[1]))
permissions = settings["permissions"] = settings.get("permissions") or {}
for key, rules in json.loads(sys.argv[2]).items():
    permissions[key] = (permissions.get(key) or []) + rules
for key, gone in json.loads(sys.argv[3]).items():
    permissions[key] = [rule for rule in permissions[key] if rule not in gone]
sys.stdout.write(json.dumps(settings, indent=2, ensure_ascii=False) + "\n")
' "$1" "$2" "$3" >"$tmp"
  fi && cat "$tmp" >"$1"
  local status=$?
  rm -f "$tmp"
  return $status
}

apply=""
case ${1:-} in
  --apply) apply=yes ;;
  "") ;;
  *) dl_die "usage: permissions.sh [--apply]" ;;
esac
dl_load_config
[ -n "$DL_ROOT" ] || dl_die "not inside a git repository"
root=$(cd "$scripts_dir/.." && pwd)
wdir=$(dl_worktrees_dir) && dl_perm_holds_root "$wdir" &&
  dl_warn "worktrees_dir $wdir holds the project: not added to additionalDirectories (it would open every sibling project; use a dedicated directory such as ../$DL_REPO-worktrees)"
while IFS=$'\t' read -r entry reason; do
  dl_warn "targeted \"$entry\" not written: $reason"
done < <(dl_perm_targeted_refused "$root")
dl_perm_guard_on "$root" # asked once here, for the subshells below
dl_perm_asks_declined "$root" &&
  echo "permissions: ask rules not added: the owner removed all of them from .claude/settings.json (to get them back, add one of them there, such as \"Bash(git fetch *:**)\" in \"ask\", and run this again)"
total=0
removed=0
status=0
for kind in shared local; do
  rel=.claude/settings.json
  [ "$kind" = local ] && rel=.claude/settings.local.json
  file="$DL_ROOT/$rel"
  if [ -f "$file" ] && ! dl_perm_valid "$file"; then
    dl_warn "$rel is not a JSON object with a permissions object; left unchanged"
    status=2
    continue
  fi
  missing=$(dl_perm_missing "$root" "$kind" "$file")
  obsolete=$(dl_perm_obsolete "$root" "$kind" "$file")
  [ -n "$missing$obsolete" ] || continue
  printf '%s\n' "$missing" | awk -F'\t' -v f="$rel" 'NF { printf "%s: + %s %s\n", f, $1, $2 }'
  printf '%s\n' "$obsolete" | awk -F'\t' -v f="$rel" 'NF { printf "%s: - %s %s\n", f, $1, $2 }'
  total=$((total + $(printf '%s\n' "$missing" | grep -c .)))
  removed=$((removed + $(printf '%s\n' "$obsolete" | grep -c .)))
  [ -n "$apply" ] || continue
  mkdir -p "$DL_ROOT/.claude"
  [ -f "$file" ] || echo '{}' >"$file"
  perm_merge "$file" "$(perm_lists_json "$missing")" "$(perm_lists_json "$obsolete")" || { dl_warn "could not write $rel"; status=2; }
done
# The local file holds this machine's plugin path: keep it out of git.
if [ -n "$apply" ] && [ -f "$DL_ROOT/.claude/settings.local.json" ] &&
  ! git -C "$DL_ROOT" check-ignore -q .claude/settings.local.json; then
  [ -n "$(tail -c 1 "$DL_ROOT/.gitignore" 2>/dev/null)" ] && echo >>"$DL_ROOT/.gitignore"
  echo ".claude/settings.local.json" >>"$DL_ROOT/.gitignore"
  echo ".gitignore: + .claude/settings.local.json"
fi
if [ $((total + removed)) -eq 0 ]; then
  echo "permissions: complete"
elif [ -n "$apply" ]; then
  removal=""
  [ "$removed" -eq 0 ] || removal=", removed $removed"
  echo "permissions: added $total rules$removal"
else
  removal=""
  [ "$removed" -eq 0 ] || removal=", $removed to remove"
  # The agent may not change its own permissions: the owner runs the apply (the ! prefix runs it as the owner).
  echo "permissions: $total rules to add$removal (dry run). The owner applies them in the session with: $(dl_perm_apply_line "$scripts_dir")"
fi
exit "$status"
