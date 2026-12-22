# shellcheck shell=bash
# The commits a train branch owns when it is stacked on another branch, and the check for double entries in
# the merge.union_files logs. Used by gate-train.sh. Source scripts/lib/common.sh first; run the functions in
# the gate worktree.
#
# A squash merge gives the changes of a branch a new commit on the base, so a branch stacked on it still has
# the original commits. To replay them again makes a union merge add their entries twice. A commit is not the
# branch's own when it is reachable from one of these heads:
#   - an earlier branch of the train;
#   - a branch the merge ledger records as merged into this base, while the base still has its changes;
#   - an old version of such a branch, as "Supersedes `<branch>` at <sha>" in the notes of its -vN records it.
# Hashes decide, never a comparison of texts. What the history does not show, dl_double_entry catches.

# dl_superseded_tips VERSION: the old heads that the notes (live or in notes/merged) of a -vN branch record.
dl_superseded_tips() {
  local key file dir
  [[ "$1" =~ -v[0-9]+$ ]] || return 0
  key=${1//\//_}
  dir=$(dl_notes_dir)
  for file in "$dir/pr-$key.md" "$dir/merged/pr-$key.md" \
    "$dir/merged/pr-$key"-[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]-[0-9][0-9][0-9][0-9][0-9][0-9]-*.md; do
    [ -f "$file" ] || continue
    awk '/^Supersedes `[^`]+` at / {
        n = split($0, word, / /)
        for (i = 4; i <= n && word[i] ~ /^[0-9a-f]+$/ && length(word[i]) >= 40; i++) print word[i]
      }' "$file"
  done
}

# dl_shared_commits BRANCH_HEAD OWN HEAD...: the newest commits that BRANCH_HEAD shares with each HEAD, only
# those in OWN (one hash per line): the others are on the base already. A HEAD that is not here has none.
dl_shared_commits() {
  local branch_head=$1 own=$'\n'$2$'\n' head commit
  shift 2
  for head in "$@"; do
    git merge-base --all "$branch_head" "$head" 2>/dev/null | while read -r commit; do
      case "$own" in *$'\n'"$commit"$'\n'*) printf '%s\n' "$commit" ;; esac
    done
  done
}

# dl_new_line_on_base COMMIT FILE BASE: BASE still has, in FILE, a line that COMMIT brought into it.
dl_new_line_on_base() {
  awk '{ sub(/\r$/, "") } /^[ \t]*$/ { next }
    side == 1 { old[$0] = 1; next }
    side == 2 { if (!($0 in old)) added[$0] = 1; next }
    $0 in added { found = 1; exit }
    END { exit !found }' \
    side=1 <(git show "$1^:$2" 2>/dev/null) side=2 <(git show "$1:$2" 2>/dev/null) \
    side=3 <(git show "$3:$2" 2>/dev/null)
}

# dl_still_on_base COMMIT BASE: the squash COMMIT is on BASE, and BASE still has its changes: to apply COMMIT
# again changes no file, or it conflicts in a file that still has a line of COMMIT. A revert fails this, and
# so does any doubt: the commits of that branch then replay as they did before.
dl_still_on_base() {
  local commit=$1 base=$2 out tree conflicts file
  git merge-base --is-ancestor "$commit" "$base" 2>/dev/null || return 1
  out=$(git -c core.quotePath=false merge-tree --write-tree --name-only --no-messages \
    --merge-base="$commit^" "$base" "$commit" 2>/dev/null)
  [ $? -le 1 ] || return 1
  tree=${out%%$'\n'*}
  [ -n "$tree" ] || return 1
  conflicts=$'\n'${out#"$tree"}$'\n'
  while IFS= read -r file; do
    [ -n "$file" ] || continue
    case "$conflicts" in *$'\n'"$file"$'\n'*) ;; *) return 1 ;; esac
    dl_new_line_on_base "$commit" "$file" "$base" || return 1
  done <<<"$(git -c core.quotePath=false diff-tree -r --name-only "$base" "$tree")"
}

# dl_foreign_commits BRANCH_HEAD BASE [EARLIER_BRANCH...]: the newest commits of BRANCH_HEAD that belong to
# EARLIER_BRANCH... (branches on the remote) or to a merged branch, one hash per line.
dl_foreign_commits() {
  local branch_head=$1 base=$2 own name heads merge_commit shared
  shift 2
  own=$(git rev-list "$branch_head" "^$base")
  [ -n "$own" ] || return 0
  for name in "$@"; do
    # shellcheck disable=SC2046  # one word for each hash
    dl_shared_commits "$branch_head" "$own" "$DL_REMOTE/$name" $(dl_superseded_tips "$name")
  done
  while read -r name merge_commit heads; do
    [ -n "$heads" ] || continue
    # shellcheck disable=SC2046,SC2086  # one word for each hash
    shared=$(dl_shared_commits "$branch_head" "$own" $heads $(dl_superseded_tips "$name"))
    [ -n "$shared" ] && dl_still_on_base "$merge_commit" "$base" && printf '%s\n' "$shared"
  done <<<"$(dl_ledger_merges)"
  return 0
}

# dl_own_start BRANCH_HEAD BASE [EARLIER_BRANCH...]: the commit after which the branch's own commits start.
# When no single commit has all the others below it (the branch merged the base into itself), it is a new
# merge commit with all of them as parents, so a rebase leaves out everything they reach.
dl_own_start() {
  local branch_head=$1 base=$2 starts commit parents=()
  starts=$(git merge-base --all "$branch_head" "$base"; dl_foreign_commits "$@")
  # shellcheck disable=SC2086  # one word for each hash
  starts=$(git merge-base --independent $starts) || return 1
  case "$starts" in
    *$'\n'*)
      for commit in $starts; do parents+=(-p "$commit"); done
      git commit-tree "$branch_head^{tree}" "${parents[@]}" -m "Commits below $branch_head that are not its own"
      ;;
    *) printf '%s\n' "$starts" ;;
  esac
}

# dl_double_entry FILE BELOW HEAD RESULT: the first line of an entry that FILE has more times in RESULT (the
# replayed branch) than in BELOW (the train under it) and in HEAD (the branch as pushed); nothing when there
# is none. An entry is a list item at the start of a line with its indented lines, or a whole Markdown section.
# Equal entries count only below the same headings and the same line of text, so a line that two different
# entries share ("- **Alternatives:** none." below two headings) is not a double.
dl_double_entry() {
  awk '
    function count(key, title) {
      if (side < 3) { if (++seen[side, key] > most[key]) most[key] = seen[side, key]; return }
      if (++seen[side, key] > 1 && seen[side, key] > most[key] && double == "") double = title
    }
    function end_item() { if (item != "") count(path "\n" text "\n" item, item_title); item = "" }
    function end_section() { end_item(); if (body != "") count(path body, section_title); body = ""; text = "" }
    function heading(   level, i) {
      end_section()
      match($0, /^#+/); level = RLENGTH; head[level] = $0; section_title = $0; path = ""
      for (i = level + 1; i <= deepest; i++) head[i] = ""
      if (level > deepest) deepest = level
      for (i = 1; i <= level; i++) path = path "\n" head[i]
    }
    # end_side: finish the last entry of the version before, and forget its headings.
    function end_side(   now, i) {
      now = side; side = last; end_section(); side = now
      for (i = 1; i <= deepest; i++) head[i] = ""
      path = ""; section_title = ""; fenced = 0
    }
    side != last { end_side(); last = side }
    { sub(/\r$/, "") }
    /^[ \t]*$/ { next }
    !fenced && /^#+([ \t]|$)/ { heading(); next }
    { body = body "\n" $0 }
    /^[ \t]*(```|~~~)/ { fenced = !fenced; if (item != "") item = item "\n" $0; next }
    fenced || /^[ \t]/ { if (item != "") item = item "\n" $0; next }
    /^([-*+]|[0-9]+[.)])[ \t]/ && !/^[-*+ \t]+$/ { end_item(); item = item_title = $0; next }
    { end_item(); text = $0 }
    END { end_side(); if (double != "") print double }' \
    side=1 <(git show "$2:$1" 2>/dev/null) side=2 <(git show "$3:$1" 2>/dev/null) \
    side=3 <(git show "$4:$1" 2>/dev/null)
}

# dl_union_paths: the paths of merge.union_files in use, one per line (from the file of dl_union_attributes).
dl_union_paths() {
  sed -n 's,^/\(.*\) merge=dl-union$,\1,p' "$DL_UNION_ATTRIBUTES"
}

# dl_report_doubles PREFIX BELOW HEAD RESULT: name each merge.union_files log of RESULT that has a double
# entry (dl_double_entry), as a conflict is named; fails when there is one, or when the check cannot run.
dl_report_doubles() {
  local file entry files=""
  while IFS= read -r file; do
    [ -n "$file" ] || continue
    entry=$(dl_double_entry "$file" "$2" "$3" "$4") || entry="(the check failed)"
    [ -n "$entry" ] || continue
    printf '%s double entry in %s: %s\n' "$1" "$file" "$entry"
    files+=" $file"
  done <<<"$(dl_union_paths)"
  [ -z "$files" ] || { printf '%s conflict in:%s\n' "$1" "$files"; return 1; }
}
