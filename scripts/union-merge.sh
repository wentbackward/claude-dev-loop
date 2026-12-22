#!/usr/bin/env bash
# The git merge driver for merge.union_files (gate-train.sh and merge-train.sh pass it per command only:
# -c merge.dl-union.driver=..., with an attributes file naming it; it is never written to any git config).
#
# Usage: union-merge.sh BASE OURS THEIRS   (git's %O %A %B; the result is written to OURS)
#
# A file that git merges without a conflict gets git's own result (git merge-file with the histogram diff,
# the one git's own merge in a rebase uses), exactly as without the option. merge-file takes
# --diff-algorithm from git 2.43 on; an older git refuses the option, and the driver then stops (exit 1)
# rather than diff another way. Only a merge with conflicts is resolved here, and only when the base is not
# empty (an add/add, both sides creating the file differently, stops) and in every conflict hunk both sides
# only added lines (the hunk's base part is empty): git merge-file in diff3 style, whose hunks are not
# refined the way merge=union's are (merge=union would fold lines two entries share into one copy), each
# conflict hunk kept whole, ours (in a rebase: the base being stacked on) first, then theirs (the branch).
# When both parts of a hunk begin with the same Markdown heading line (one that starts with #, such as the
# "## Unreleased" two branches add after a release), that heading is kept once: the heading, ours' blank
# lines after it, ours' entries, theirs' entries (after one blank line unless theirs' first line is a list
# item), then the longer of the two trailing blank runs. Only theirs' repeated heading and blank lines at
# the edges of the parts are dropped; every other line of both parts is kept. A
# conflict hunk where a side changed or deleted existing lines, a hunk where ours already has all the lines of
# theirs in one block (the branch adds an entry the base has: a stacked branch, #152), a line that starts with 32 of one of git's
# marker characters (<, |, =, >) in any side, or any failure is a conflict (exit 1, OURS unchanged), so the
# train stops as it would without the option. Lines of CRLF files keep their CR; the result of a merge with
# conflicts always ends with a newline, even when a side's last line has none.
set -u
# shellcheck source=lib/common.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/common.sh"
dl_help "$0" "${1:-}"
[ $# -eq 3 ] || { echo "usage: union-merge.sh BASE OURS THEIRS" >&2; exit 2; }
base=$1 ours=$2 theirs=$3
size=32

# marker_scan FILE...: print "clean" when no line of a FILE starts with $size of one of git's marker
# characters; prints nothing when one does (or when awk fails, which the caller sees in the status too).
marker_scan() {
  awk -v n="$size" 'BEGIN { split("< | = >", c, " "); for (i in c) { m = sprintf("%" n "s", ""); gsub(/ /, c[i], m); mk[m] = 1 } }
    substr($0, 1, n) in mk { found = 1; exit }
    END { if (!found) print "clean" }' "$@"
}

# keep_both: merge-file's diff3 output on stdin with each conflict kept as ours, then theirs (a heading both
# parts begin with once, see the header); fails (exit 1) when a conflict hunk's base part is not empty (a
# side changed or deleted existing lines), or when ours already has all of theirs.
keep_both() {
  awk -v n="$size" '
    function run(ch,   m) { m = sprintf("%" n "s", ""); gsub(/ /, ch, m); return m }
    function bare(s) { sub(/\r$/, "", s); return s }
    function blank(s) { return bare(s) == "" }
    function item(s) { return bare(s) ~ /^[ \t]*([-*+]|[0-9]+[.)])([ \t]|$)/ }
    function span(a, from, to,   i) { for (i = from; i <= to; i++) print a[i] }
    # fold: the hunk whose parts both begin with the same heading: that heading once, then both entries.
    function fold(   i, oe, j, te) {
      print o[1]
      for (i = 2; i <= no && blank(o[i]); i++) print o[i]
      for (oe = no; oe >= i && blank(o[oe]); oe--) ;
      for (j = 2; j <= nt && blank(t[j]); j++) ;
      for (te = nt; te >= j && blank(t[te]); te--) ;
      span(o, i, oe)
      if (oe >= i && te >= j && !item(t[j])) print (t[j] ~ /\r$/ ? "\r" : "")
      span(t, j, te)
      if (no - oe >= nt - te) span(o, oe + 1, no); else span(t, te + 1, nt)
    }
    # repeated: the lines of theirs, without a shared first heading and blank edges, are one block of ours.
    function repeated(   from, to, i, k) {
      from = (no > 0 && bare(o[1]) == bare(t[1]) && bare(o[1]) ~ /^#/) ? 2 : 1
      for (to = nt; to >= from && blank(t[to]); to--) ;
      while (from <= to && blank(t[from])) from++
      if (from > to) return 0
      for (i = 1; i + to - from <= no; i++) {
        for (k = 0; from + k <= to && bare(o[i + k]) == bare(t[from + k]); k++) ;
        if (from + k > to) return 1
      }
      return 0
    }
    # hunk_end: print the finished conflict hunk, ours then theirs.
    function hunk_end() {
      if (repeated()) bad = 1
      if (no > 0 && nt > 0 && bare(o[1]) == bare(t[1]) && bare(o[1]) ~ /^#/) fold()
      else { span(o, 1, no); span(t, 1, nt) }
      no = 0; nt = 0
    }
    BEGIN { lt = run("<"); bar = run("|"); eq = run("="); gt = run(">"); part = ""; bad = 0; no = 0; nt = 0 }
    { line = $0; sub(/\r$/, "", line); head = substr(line, 1, n); rest = substr(line, n + 1) }
    head == lt && (rest == "" || rest ~ /^ /) { part = "ours"; next }
    head == bar && (rest == "" || rest ~ /^ /) { part = "base"; next }
    head == eq && rest == "" { part = "theirs"; next }
    head == gt && (rest == "" || rest ~ /^ /) { part = ""; hunk_end(); next }
    part == "base" { bad = 1; next }
    part == "ours" { o[++no] = $0; next }
    part == "theirs" { t[++nt] = $0; next }
    { print }
    END { if (part != "") bad = 1; exit bad }'
}

result="" raw=""
trap '[ -z "$result" ] || rm -f "$result"; [ -z "$raw" ] || rm -f "$raw"' EXIT
result=$(mktemp "${TMPDIR:-/tmp}/dev-loop-union-result.XXXXXX") || exit 1
raw=$(mktemp "${TMPDIR:-/tmp}/dev-loop-union-raw.XXXXXX") || exit 1
algo=--diff-algorithm=histogram
git merge-file -p "$algo" "$ours" "$base" "$theirs" >"$result"
rc=$?
[ "$rc" -le 127 ] || exit 1
[ "$rc" -ne 0 ] || { cat "$result" >"$ours"; exit 0; }
[ -s "$base" ] || exit 1
scan=$(marker_scan "$base" "$ours" "$theirs") && [ "$scan" = clean ] || exit 1
git merge-file -p "$algo" --diff3 --marker-size="$size" "$ours" "$base" "$theirs" >"$raw"
[ $? -le 127 ] || exit 1
keep_both <"$raw" >"$result" || exit 1
cat "$result" >"$ours"
