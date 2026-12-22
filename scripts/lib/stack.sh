# shellcheck shell=bash
# The commits a train branch owns when it is stacked on another branch, and the checks for changes that only a
# merge commit has and for double entries in the merge.union_files logs. Used by gate-train.sh. Source
# scripts/lib/common.sh first; run the functions in the gate worktree.
#
# A squash merge gives the changes of a branch a new commit on the base, so a branch stacked on it still has
# the original commits. To replay them again makes a union merge add their entries twice. The gate leaves out a
# commit only when it is reachable from an earlier branch of the same train: that commit is in the stack, so
# nothing is lost. All other commits replay, also those of a branch that merged before; dl_double_entry and
# union-merge.sh then stop a double entry.

# dl_own_start BRANCH BASE [EARLIER_BRANCH...]: the commit after which the own commits of BRANCH start (all of
# them refs). When no single commit has all the shared ones below it (BRANCH merged the base into itself), it
# is a new merge commit with all of them as parents, so a rebase leaves out exactly what they reach.
dl_own_start() {
  local branch=$1 ref starts commit parents=()
  shift
  starts=$(for ref in "$@"; do git merge-base --all "$branch" "$ref"; done)
  # shellcheck disable=SC2086  # one word for each hash
  starts=$(git merge-base --independent $starts) || return 1
  case "$starts" in
    *$'\n'*)
      for commit in $starts; do parents+=(-p "$commit"); done
      git commit-tree "$branch^{tree}" "${parents[@]}" -m "Commits below $branch that are not its own"
      ;;
    *) printf '%s\n' "$starts" ;;
  esac
}

# dl_report_replay NAME BASE START BELOW RESULT: name the commits that the replay of branch NAME left out (from
# BASE to START), and say when RESULT has no commit on top of BELOW.
dl_report_replay() {
  local left count
  left=$(git log --no-merges --reverse --format=%h "$2..$3" | paste -sd' ' -)
  if [ -n "$left" ]; then
    count=$(printf '%s\n' "$left" | wc -w | tr -d ' ')
    echo "left out of $1: $count commit(s) that an earlier branch of the train has: $left"
  fi
  [ "$(git rev-list --count "$4..$5")" -gt 0 ] || echo "NOTE $1 replays no commits: it adds nothing to the train"
}

# dl_make_merge_worktree COMMIT: make the temporary worktree of this gate run (DL_MERGE_WORKTREE/tree), one time.
# Merges go there and never into the gate worktree, which can hold work that is not committed. The hooks of the
# repository do not run there: they can need a checkout that is set up, and their failure would end the gate.
dl_make_merge_worktree() {
  [ -z "$DL_MERGE_WORKTREE" ] || return 0
  DL_MERGE_WORKTREE=$(mktemp -d "${TMPDIR:-/tmp}/dev-loop-merge.XXXXXX") || dl_die "cannot make a temporary directory"
  git -c core.hooksPath=/dev/null worktree add -q --detach "$DL_MERGE_WORKTREE/tree" "$1" >/dev/null || dl_die "cannot make a temporary worktree"
}

# dl_remove_merge_worktree: remove the temporary worktree and its entry in git, when this run made one. The second
# --force is for an entry that is still locked, when a signal stops "git worktree add".
dl_remove_merge_worktree() {
  [ -n "$DL_MERGE_WORKTREE" ] || return 0
  git worktree remove --force --force "$DL_MERGE_WORKTREE/tree" >/dev/null 2>&1
  rm -rf "$DL_MERGE_WORKTREE"
  DL_MERGE_WORKTREE=""
}

# dl_merge_tree COMMIT OTHER...: the tree that git makes when it merges each OTHER into COMMIT, in the temporary
# worktree; fails with 1 on a conflict, and with 2 and the output of git when git cannot do the merge. It is a real
# merge that is not committed, because "git merge-tree --write-tree" needs git 2.38.
dl_merge_tree() {
  local commit=$1 tree="$DL_MERGE_WORKTREE/tree" out rc=2
  shift
  if out=$(git -C "$tree" -c core.hooksPath=/dev/null checkout -q --force --detach "$commit" 2>&1); then
    if out=$(git -C "$tree" -c core.hooksPath=/dev/null merge --no-ff --no-commit --no-verify-signatures \
      --allow-unrelated-histories "$@" 2>&1); then
      out=$(git -C "$tree" write-tree 2>&1) && rc=0
    elif [ -n "$(git -C "$tree" ls-files --unmerged)" ] ||
      git -C "$tree" rev-parse -q --verify MERGE_HEAD >/dev/null; then
      out="" rc=1
    fi
  fi
  printf '%s\n' "$out"
  return "$rc"
}

# dl_report_merge_changes NAME START HEAD BASE: name each merge commit of branch NAME, from START to HEAD and not
# on BASE, that is not what git makes of its parents: it has a change of its own, and a replay leaves out merge
# commits. The merge commits that merge-train.sh recorded are accepted by their hash: their tree is a gated one.
# Fails when a commit is named; ends the script when git cannot list or make the merges.
dl_report_merge_changes() {
  local merges commit parents made tree rc=0
  merges=$(git rev-list --merges --parents --reverse "$2..$3" "^$4") || dl_die "cannot list the merge commits of $1"
  while read -r commit parents; do
    [ -n "$commit" ] || continue
    grep -qxF -- "$commit" "$(dl_merge_commits_file)" 2>/dev/null && continue
    tree=$(git rev-parse "$commit^{tree}") || dl_die "cannot read the merge commit $commit of $1"
    dl_make_merge_worktree "$commit"
    # shellcheck disable=SC2086  # one word for each parent
    made=$(dl_merge_tree $parents)
    [ $? -ne 2 ] || dl_die "git cannot make the merge commit $commit of $1 again: $made"
    [ "$made" != "$tree" ] || continue
    echo "TRAIN merge commit of $1 has a change of its own: $(git log -1 --format='%h (%s)' "$commit")." \
      "The replay leaves out merge commits. Rebase the branch, and compare: git diff <old head> <new head>." \
      "Put each change of the merge commit in a normal commit, also a removal. Then publish the branch with repush.sh"
    rc=1
  done <<<"$merges"
  return "$rc"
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
