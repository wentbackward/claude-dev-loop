# shellcheck shell=bash
# Permission rules the loop needs in Claude Code settings: the rules of templates/settings.json, the project's
# own commands (.dev-loop.json), and the plugin's scripts at this machine's plugin path. Shared by
# permissions.sh (which merges them into the project's settings) and doctor.sh (which checks them).
# Needs common.sh. Rules follow the Claude Code syntax: Bash(<command>), where * matches any text (spaces
# and slashes too) and a trailing ":*" is the same as a trailing " *" (see docs/DECISIONS.md).

# The plugin scripts the loop runs through the Bash tool with any arguments. heavy.sh and as-role.sh run the
# command they are given, so they get exact rules for the loop's own uses only (dl_perm_plugin_rules).
DL_PERM_SCRIPTS="gate-train merge-train doctor cleanup paths docs-check docs-archive arch-check arch-evidence
open-pr repush permissions status event schedule decisions"

# dl_perm_valid FILE: true when FILE holds a JSON object.
dl_perm_valid() {
  if dl_have_jq; then
    jq -e 'type == "object" and ((.permissions // {}) | type == "object")' "$1" >/dev/null 2>&1
  else
    python3 -I -c '
import json, sys
try:
    value = json.load(open(sys.argv[1]))
except (OSError, ValueError):
    sys.exit(1)
sys.exit(0 if isinstance(value, dict) and isinstance(value.get("permissions") or {}, dict) else 1)
' "$1" 2>/dev/null
  fi
}

# dl_perm_rules FILE LIST: the string rules of permissions.LIST (allow, ask, deny) in FILE, one per line;
# nothing for a missing or invalid file or a LIST that is not an array (the same under jq and python3).
dl_perm_rules() {
  [ -f "$1" ] || return 0
  if dl_have_jq; then
    jq -r --arg l "$2" 'try (.permissions[$l] | if type == "array" then .[] else empty end | strings) catch empty' \
      "$1" 2>/dev/null
  else
    python3 -I -c '
import json, sys
try:
    rules = json.load(open(sys.argv[1]))["permissions"][sys.argv[2]]
except (OSError, ValueError, KeyError, TypeError):
    sys.exit(0)
for rule in rules if isinstance(rules, list) else []:
    if isinstance(rule, str):
        print(rule)
' "$1" "$2" 2>/dev/null
  fi
}

# dl_perm_match RULE COMMAND: true when the Bash permission RULE matches the single COMMAND (Bash and Bash(*)
# match all; other tools' rules match nothing).
dl_perm_match() {
  local body pat stars
  case $1 in
    Bash | "Bash()" | "Bash(*)") return 0 ;;
    "Bash("*")") body=${1#Bash(} && body=${body%)} ;;
    *) return 1 ;;
  esac
  case $body in *:\*) body="${body%:\*} *" ;; esac
  stars=${body//[^*]/}
  # A trailing " *" that is the rule's only wildcard also matches the bare command.
  [ "${#stars}" -eq 1 ] && [ "${body% \*}" != "$body" ] && [ "$2" = "${body% \*}" ] && return 0
  pat=${body//\\/\\\\}
  pat=${pat//\?/\\?}
  pat=${pat//\[/\\[}
  pat=${pat//\]/\\]}
  # shellcheck disable=SC2053  # the rule is a pattern on purpose
  [[ $2 == $pat ]]
}

# dl_perm_decision COMMAND FILE...: deny, ask, allow or none for COMMAND under the rules of the FILEs, in
# Claude Code's order (any deny, then any ask, then any allow).
dl_perm_decision() {
  local cmd=$1 list file rule
  shift
  for list in deny ask allow; do
    for file in "$@"; do
      while IFS= read -r rule; do
        dl_perm_match "$rule" "$cmd" && { echo "$list"; return 0; }
      done < <(dl_perm_rules "$file" "$list")
    done
  done
  echo none
}

# dl_perm_script_dir ROOT: the scripts directory of the plugin at ROOT as a rule pattern. In the plugin cache
# (.../dev-loop/<version>) the version is a wildcard, so the rules outlive plugin updates.
dl_perm_script_dir() {
  if [ "$(basename "$(dirname "$1")")" = dev-loop ]; then
    printf '%s/*/scripts\n' "$(dirname "$1")"
  else
    printf '%s/scripts\n' "$1"
  fi
}

# dl_perm_split COMMAND: the simple commands of a compound COMMAND (split on && || ; | &), one per line,
# without surrounding spaces, subshell parentheses, braces or "!" (Claude Code checks each one).
dl_perm_split() {
  printf '%s\n' "$1" | awk '{
    gsub(/\|\||&&|\|&|;|\||&/, "\n")
    n = split($0, parts, "\n")
    for (i = 1; i <= n; i++) {
      s = parts[i]
      while (s ~ /^[ \t({!]/) s = substr(s, 2)
      while (s ~ /[ \t)}]$/) s = substr(s, 1, length(s) - 1)
      if (s != "") print s
    }
  }'
}

# dl_perm_project_commands: the simple commands of the project's fast_check and checks, one per line, once each.
dl_perm_project_commands() {
  local i command
  {
    [ -n "$(cfg fast_check "")" ] && dl_perm_split "$(cfg fast_check)"
    for ((i = 0; i < $(cfg_len checks); i++)); do
      case $(cfg "checks.$i" "") in
        "{"*) command=$(cfg "checks.$i.command" "") ;;
        *) command=$(cfg "checks.$i" "") ;;
      esac
      [ -n "$command" ] && dl_perm_split "$command"
    done
  } | awk '!seen[$0]++'
}

# dl_perm_configured_commands: the simple commands of every command the project configures in .dev-loop.json
# (fast_check, checks, affected, gate_setup, and format with {file} as src/example), one per line, once each.
dl_perm_configured_commands() {
  local command
  {
    dl_perm_project_commands
    case $(cfg affected "") in
      "{"*) command=$(cfg affected.command "") ;;
      *) command=$(cfg affected "") ;;
    esac
    [ -n "$command" ] && dl_perm_split "$command"
    command=$(cfg gate_setup "")
    [ -n "$command" ] && dl_perm_split "$command"
    command=$(cfg format "")
    case $command in *"{file}"*) command=${command//\{file\}/src/example} ;; ?*) command="$command src/example" ;; esac
    [ -n "$command" ] && dl_perm_split "$command"
  } | awk '!seen[$0]++'
}

# dl_perm_feature_patterns: the loop's branch patterns (github.feature_patterns, default feat/* fix/* chore/*
# docs/*), one per line.
dl_perm_feature_patterns() {
  local i count
  count=$(cfg_len github.feature_patterns)
  [ "$count" -eq 0 ] && { printf '%s\n' 'feat/*' 'fix/*' 'chore/*' 'docs/*'; return; }
  for ((i = 0; i < count; i++)); do cfg "github.feature_patterns.$i"; done
}

# dl_perm_project_rules: "<list><TAB><rule>" lines for the project's shared settings beyond the template: the
# one exact push the loop makes (the checked-out branch to the remote; a wildcard would also allow any extra
# argument), the one exact rebase (onto the remote base), the one exact update of the local base, and one exact
# rule per project command. No rule ends in ":*", which Claude Code reads as a trailing " *".
dl_perm_project_rules() {
  local command
  printf 'allow\t%s\n' "$(dl_perm_push_rule)"
  printf 'allow\tBash(git rebase %s/%s)\n' "$DL_REMOTE" "$DL_BASE"
  printf 'allow\tBash(git merge --ff-only %s/%s)\n' "$DL_REMOTE" "$DL_BASE"
  while IFS= read -r command; do
    printf 'allow\tBash(%s)\n' "$command"
  done < <(dl_perm_project_commands)
}

# dl_perm_push_rule: the allow rule of the loop's one push. Each version of permissions.sh wrote it, so it also
# shows that the rules were applied before (dl_perm_asks_declined).
dl_perm_push_rule() {
  printf 'Bash(git push -u %s HEAD)\n' "$DL_REMOTE"
}

# dl_perm_guard_answer ROOT COMMAND: the exit status of the plugin's guard hook for COMMAND (plain text without
# quotes) in this project: 0 lets it pass, 2 refuses it.
dl_perm_guard_answer() {
  printf '{"tool_name": "Bash", "tool_input": {"command": "%s"}}' "$2" |
    CLAUDE_PROJECT_DIR=$DL_ROOT DEV_LOOP_CONFIG=$DL_CONFIG "$1/hooks/guard-role.sh" >/dev/null 2>&1
  echo $?
}

# dl_perm_guard_on ROOT: true when the git guard of the plugin at ROOT works in this project: it lets a harmless
# command pass and refuses one that only the git check refuses, not the role check of identity mode (not with
# "guard": false or a python3 that cannot run it). The first answer stays in DL_PERM_GUARD, so call it once before
# a subshell needs it.
dl_perm_guard_on() {
  [ -n "${DL_PERM_GUARD:-}" ] ||
    DL_PERM_GUARD="$(dl_perm_guard_answer "$1" "git status") $(dl_perm_guard_answer "$1" "git -c a=b status")"
  [ "$DL_PERM_GUARD" = "0 2" ]
}

# dl_perm_release_key: true when "release.unattended" is the JSON value true (not the string).
dl_perm_release_key() {
  cfg release | grep -qE '"unattended": *true *[,}]'
}

# dl_perm_release_unattended: true when the loop may publish without a question ("release.unattended", only in
# dark mode).
dl_perm_release_unattended() {
  dl_factory_decides && dl_perm_release_key
}

# dl_perm_creation_rules ROOT: the template's ask rules for the commands that make a tag or a release, one per
# line. With release.unattended they are allow rules.
dl_perm_creation_rules() {
  dl_perm_rules "$1/templates/settings.json" ask |
    grep -E '^Bash\((git tag (v|-[asumF]|--(annotate|sign|local-user|message|file))\*|gh release (create|new|upload) \*)\)$'
}

# dl_perm_unattended_asks: the ask rules, one per line, for a command that an allowed creation rule matches and that
# replaces or deletes a tag or a release file: the option comes later in the command, in a bundle or shortened.
dl_perm_unattended_asks() {
  printf 'Bash(%s)\n' "git tag * -f*" "git tag * --forc*" "git tag * -d*" "git tag * --d*" "git tag *-af*" \
    "git tag *-sf*" "gh release upload * --clobber*"
}

# dl_perm_guard_asks: ask rules, one per line, for what the git guard refuses (pushes of tags, of the base branch
# and of deletions, commands that git runs for an option, a forced worktree removal). They match text and not
# commands, so they also stop a harmless command that quotes one. Wanted only without the guard.
dl_perm_guard_asks() {
  local pattern
  printf 'Bash(%s)\n' "*git*push*--tags*" "*git*push*--follow-tags*" "*git*push*refs/*" "*git*push*--mirror*" \
    "*git*push*--all*" "*git*push*--delete*" "*git*push* -d *" "*git*push* -d" "*git*worktree*remove*--force*" \
    "*git*worktree*remove* -f*" "*git*rebase*--exec*" "*git*rebase* -x*" "*git*fetch*--upload-pack*" \
    "*git*pull*--upload-pack*" "*git* -c *fetch*" "*git* -c *pull*" \
    "*git*push* $DL_BASE" "*git*push* $DL_BASE *" "*git*push*:$DL_BASE" "*git*push*:$DL_BASE *"
  while IFS= read -r pattern; do
    [ "$pattern" = "*" ] || printf 'Bash(*git*push* :%s)\n' "$pattern"
  done < <(dl_perm_feature_patterns)
}

# dl_perm_cleanup_ask ROOT: the ask rule for cleanup.sh --apply of the plugin at ROOT (it deletes branches).
dl_perm_cleanup_ask() {
  printf 'Bash(%s/cleanup.sh *--apply*)\n' "$(dl_perm_script_dir "$1")"
}

# dl_perm_wrapped_asks ROOT: the ask rules for a release through the scripts of the plugin at ROOT that run the
# command they are given.
dl_perm_wrapped_asks() {
  local dir
  dir=$(dl_perm_script_dir "$1")
  printf 'Bash(%s/heavy.sh gh release *)\nBash(%s/as-role.sh * gh release *)\n' "$dir" "$dir"
}

# dl_perm_known_asks ROOT KIND: every ask rule that this or an earlier version of permissions.sh writes into the
# KIND settings (shared or local) in some mode, one per line.
dl_perm_known_asks() {
  if [ "$2" = local ]; then dl_perm_cleanup_ask "$1"; dl_perm_wrapped_asks "$1"; return; fi
  printf '%s\n' "Bash(git tag *)" "Bash(*gh release *)"
  dl_perm_rules "$1/templates/settings.json" ask
  dl_perm_guard_asks
  dl_perm_unattended_asks
}

# dl_perm_obsolete_asks ROOT KIND FILE: the ask rules in FILE that permissions.sh wrote and that the present mode
# and version do not want, one per line. Bash(git tag *) can be the owner's own rule: it counts only together
# with Bash(*gh release *), which each version that wrote it wrote too.
dl_perm_obsolete_asks() {
  local rule listed known wanted
  listed=$(dl_perm_rules "$3" ask)
  known=$(dl_perm_known_asks "$1" "$2")
  wanted=$(dl_perm_wanted "$1" "$2" | awk -F'\t' '$1 == "ask" { print $2 }')
  while IFS= read -r rule; do
    printf '%s\n' "$known" | grep -qxF -- "$rule" || continue
    printf '%s\n' "$wanted" | grep -qxF -- "$rule" && continue
    [ "$rule" = "Bash(git tag *)" ] && ! printf '%s\n' "$listed" | grep -qxF "Bash(*gh release *)" && continue
    printf '%s\n' "$rule"
  done < <(printf '%s\n' "$listed" | awk 'NF && !seen[$0]++')
}

# dl_perm_obsolete ROOT KIND FILE: "<list><TAB><rule>" lines for the rules in FILE that permissions.sh wrote and that
# the present mode and version do not want: ask rules, and the allow rules of release.unattended when it has no
# effect. Those count only together with Bash(git tag --local-user*), so an owner's allow rule for a release stays.
dl_perm_obsolete() {
  local allowed
  dl_perm_obsolete_asks "$@" | awk '{ print "ask\t" $0 }'
  [ "$2" = shared ] && ! dl_perm_release_unattended || return 0
  allowed=$(dl_perm_rules "$3" allow)
  printf '%s\n' "$allowed" | grep -qxF "Bash(git tag --local-user*)" || return 0
  dl_perm_creation_rules "$1" | grep -xF -f <(printf '%s\n' "$allowed") | awk '{ print "allow\t" $0 }'
}

# dl_perm_asks_declined ROOT: true when the owner removed all ask rules of the plugin from the shared settings:
# the rules were applied before (the loop's push is allowed) and no ask rule of any version is left.
dl_perm_asks_declined() {
  local rule asks shared="$DL_ROOT/.claude/settings.json"
  dl_perm_rules "$shared" allow | grep -qxF -- "$(dl_perm_push_rule)" || return 1
  asks=$(dl_perm_rules "$shared" ask)
  while IFS= read -r rule; do
    printf '%s\n' "$asks" | grep -qxF -- "$rule" && return 1
  done < <(dl_perm_known_asks "$1" shared)
  return 0
}

# dl_perm_missing ROOT KIND FILE: the wanted rules of KIND that FILE lacks, "<list><TAB><rule>" lines, once each,
# without the ask rules when the owner declined them; an additionalDirectories entry is there when either project
# settings file lists it or a directory holding it.
dl_perm_missing() {
  local list rule declined=""
  dl_perm_asks_declined "$1" && declined=yes
  while IFS=$'\t' read -r list rule; do
    if [ "$list" = additionalDirectories ]; then
      dl_perm_dir_covered "$rule" "$DL_ROOT/.claude/settings.json" "$DL_ROOT/.claude/settings.local.json" ||
        printf '%s\t%s\n' "$list" "$rule"
    elif [ "$list" != ask ] || [ -z "$declined" ]; then
      dl_perm_rules "$3" "$list" | grep -qxF -- "$rule" || printf '%s\t%s\n' "$list" "$rule"
    fi
  done < <(dl_perm_wanted "$1" "$2") | awk '!seen[$0]++'
}

# dl_perm_targeted_entries: the project's "targeted" entries, one per line, blanks squeezed; an entry with a
# line break prints as one line holding a literal "\n" (refused as a metacharacter).
dl_perm_targeted_entries() {
  local i entry
  for ((i = 0; i < $(cfg_len targeted); i++)); do
    entry=$(cfg "targeted.$i" "")
    case $entry in *$'\n'*) entry=${entry//$'\n'/\\n} ;; esac
    entry=$(printf '%s\n' "$entry" | awk '{ $1 = $1; print }')
    [ -n "$entry" ] && printf '%s\n' "$entry"
  done
  return 0
}

# dl_perm_targeted_checked ROOT: "<entry><TAB><reason>" for each "targeted" entry, the reason empty when the
# entry is an accepted runner form (the guard of the plugin at ROOT decides, from its one table of runner forms
# and safe flags). Without python3 every entry is refused: the guard that checks the arguments needs it.
dl_perm_targeted_checked() {
  local entries entry list=()
  entries=$(dl_perm_targeted_entries)
  [ -n "$entries" ] || return 0
  if ! command -v python3 >/dev/null 2>&1; then
    printf '%s\n' "$entries" | awk '{ print $0 "\tthe guard that checks its arguments needs python3" }'
    return 0
  fi
  while IFS= read -r entry; do list+=("$entry"); done <<<"$entries"
  python3 -I "$1/hooks/guard-role.py" --targeted-check "${list[@]}"
}

# dl_perm_targeted_refused ROOT: "<entry><TAB><reason>" lines for the "targeted" entries that are not written.
dl_perm_targeted_refused() {
  dl_perm_targeted_checked "$1" | awk -F'\t' '$2 != ""'
}

# dl_perm_targeted_rules ROOT: "allow<TAB><rule>" lines for the accepted "targeted" entries: Bash(<prefix> *),
# or Bash(<prefix>*) when the prefix ends in "/" (so "go test ./" allows "go test ./pkg"). The guard checks the
# arguments after the prefix; nothing without the key.
dl_perm_targeted_rules() {
  dl_perm_targeted_checked "$1" | awk -F'\t' '$2 == "" {
    if ($1 ~ /\/$/) printf "allow\tBash(%s*)\n", $1; else printf "allow\tBash(%s *)\n", $1
  }'
}

# dl_perm_template_rules ROOT: "<list><TAB><rule>" lines of the template's allow, ask and deny rules. When the loop
# may publish, the questions for making a tag or a release are allow rules.
dl_perm_template_rules() {
  local list rule creations=""
  if dl_perm_release_unattended; then
    creations=$(dl_perm_creation_rules "$1")
    dl_perm_unattended_asks | awk '{ print "ask\t" $0 }'
  fi
  for list in allow ask deny; do
    while IFS= read -r rule; do
      if [ "$list" = ask ] && printf '%s\n' "$creations" | grep -qxF -- "$rule"; then
        printf 'allow\t%s\n' "$rule"
      else
        printf '%s\t%s\n' "$list" "$rule"
      fi
    done < <(dl_perm_rules "$1/templates/settings.json" "$list")
  done
}

# dl_perm_plugin_rules ROOT: "<list><TAB><rule>" lines for the plugin's scripts (with and without arguments),
# heavy.sh with each project command, as-role.sh with the implementer's push, a prompt for cleanup.sh --apply,
# except in dark mode (the loop then deletes branches without a question), and prompts for a release through a
# wrapper (the loop never publishes that way).
dl_perm_plugin_rules() {
  local dir name command
  dir=$(dl_perm_script_dir "$1")
  for name in $DL_PERM_SCRIPTS; do
    printf 'allow\tBash(%s/%s.sh)\nallow\tBash(%s/%s.sh *)\n' "$dir" "$name" "$dir" "$name"
  done
  while IFS= read -r command; do
    printf 'allow\tBash(%s/heavy.sh %s)\n' "$dir" "$command"
  done < <(dl_perm_project_commands)
  printf 'allow\tBash(%s/as-role.sh implementer git push -u %s HEAD)\n' "$dir" "$DL_REMOTE"
  dl_factory_decides || printf 'ask\t%s\n' "$(dl_perm_cleanup_ask "$1")"
  dl_perm_wrapped_asks "$1" | awk '{ print "ask\t" $0 }'
}

# dl_perm_wanted ROOT KIND: the rules the loop needs in the shared (.claude/settings.json) or local
# (.claude/settings.local.json, which holds this machine's plugin path) settings, "<list><TAB><rule>" lines.
dl_perm_wanted() {
  case $2 in
    shared)
      dl_perm_template_rules "$1"
      dl_perm_project_rules
      dl_perm_targeted_rules "$1"
      dl_perm_guard_on "$1" || dl_perm_guard_asks | awk '{ print "ask\t" $0 }'
      ;;
    local)
      dl_perm_plugin_rules "$1"
      dl_perm_dirs | awk '{ print "additionalDirectories\t" $0 }'
      ;;
  esac
}

# dl_perm_dir_entries FILE...: the permissions.additionalDirectories of the FILEs as absolute, normalized
# paths (~ and paths relative to the project root resolved), one per line.
dl_perm_dir_entries() {
  local file entry
  for file in "$@"; do
    while IFS= read -r entry; do
      [ -n "$entry" ] && dl_normalize "$(dl_resolve "$entry")"
    done < <(dl_perm_rules "$file" additionalDirectories)
  done
}

# dl_perm_dir_covered DIR FILE...: true when an additionalDirectories entry of the FILEs is DIR or holds it.
dl_perm_dir_covered() {
  local dir=$1 entry
  shift
  while IFS= read -r entry; do
    dl_path_under "$dir" "$entry" && return 0
  done < <(dl_perm_dir_entries "$@")
  return 1
}

# dl_perm_holds_root DIR: true when DIR is the project root or one of its parents (listing it in
# additionalDirectories would open every sibling project).
dl_perm_holds_root() {
  dl_path_under "$DL_ROOT" "$1"
}

# dl_perm_dirs: the directories the loop writes with the Write and Edit tools, for
# permissions.additionalDirectories, one per line: the notes directory (implementers write their notes file
# there), and with worktrees_dir that directory and a gate worktree outside it; never one inside the project
# (the working directory already) or one that holds the project.
dl_perm_dirs() {
  local wdir gate
  dl_perm_dir_ok "$(dl_normalize "$(dl_notes_dir)")"
  wdir=$(dl_worktrees_dir) || return 0
  dl_perm_dir_ok "$wdir"
  gate=$(dl_normalize "$(dl_gate_dir)")
  dl_path_under "$gate" "$wdir" || dl_perm_dir_ok "$gate"
}

# dl_perm_dir_ok DIR: print DIR unless it is inside the project or holds it.
dl_perm_dir_ok() {
  dl_path_under "$1" "$DL_ROOT" || dl_perm_holds_root "$1" || printf '%s\n' "$1"
}

# dl_perm_apply_line SCRIPTS_DIR: the line the owner runs in the session to apply the rules (the ! prefix runs it
# as the owner); the path is shell-quoted and --apply stays the last token.
dl_perm_apply_line() {
  printf '! %q --apply\n' "$1/permissions.sh"
}

# dl_perm_loop_samples ROOT: commands the loop runs, one per line, to test deny rules against.
dl_perm_loop_samples() {
  local name
  printf '%s\n' "git fetch $DL_REMOTE" "git status --porcelain" "git log --oneline -3" \
    "git diff $DL_REMOTE/$DL_BASE...HEAD" "git merge --ff-only $DL_REMOTE/$DL_BASE" \
    "git worktree add ../wt -b feat/1-x $DL_REMOTE/$DL_BASE" \
    "git worktree list" "git rebase $DL_REMOTE/$DL_BASE" "git add -A" "git commit -m x" \
    "git push -u $DL_REMOTE HEAD" "gh issue view 1" "gh issue list --state open" "gh issue create --title x" \
    "gh issue comment 1 --body x" "gh pr view 1" "gh pr list" "gh pr create --title x" "gh pr comment 1 --body x"
  for name in $DL_PERM_SCRIPTS; do printf '%s/scripts/%s.sh\n' "$1" "$name"; done
  printf '%s/scripts/as-role.sh implementer git push -u %s HEAD\n' "$1" "$DL_REMOTE"
  dl_perm_project_commands | awk -v h="$1/scripts/heavy.sh" '{ print; print h " " $0 }'
}

# dl_perm_ask_samples ROOT: commands, one per line, that must run without a question in the present mode: the
# loop's commands, the read-only forms for tags and releases, cleanup.sh --apply in dark mode, and a tag and a
# release when the loop may publish.
dl_perm_ask_samples() {
  dl_perm_loop_samples "$1"
  printf '%s\n' "git tag -l v1.2.3" "git tag --list" "gh release list" "gh release view v1.2.3"
  dl_factory_decides && printf '%s/scripts/cleanup.sh --apply\n' "$1"
  dl_perm_release_unattended && printf '%s\n' "git tag v1.2.3" "git tag -a v1.2.3 -m x" "gh release create v1.2.3"
  return 0
}
