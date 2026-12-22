# Branch lifecycle

A branch lives from its first push until its ticket is resolved. Then the loop removes it, locally and on the
remote. `<plugin>` is the folder of the installed plugin: see [The plugin path](../README.md#the-plugin-path).

A squash merge puts all changes of a branch into one new commit. git then does not see that the branch is
merged. For this reason, the plugin uses its own record, never `git branch --merged`.

## When each item goes away

| Item | When it is removed |
|------|--------------------|
| remote feature branch | By `merge-train.sh` after the merge (`merge.delete_branch`). |
| local feature branch and its worktree | By `merge-train.sh` after the merge (`merge.delete_local`), under the conditions below. |
| `train-<branch>` | By `merge-train.sh` after the full train merged. The next `gate-train.sh` removes those of red trains and of branches that are no longer in a train. |
| `replay-<branch>` | By `merge-train.sh`, immediately after use. |
| notes file | Moves to `notes/merged/` at the merge. `cleanup.sh` removes it after `cleanup.keep_days`. |
| gate logs | The logs of the latest train stay. `cleanup.sh` removes older logs after `cleanup.keep_days`. |

`merge-train.sh` removes the local branch and its worktree only when:

- the local tip (the last commit) is the merged head;
- the worktree is clean;
- all its ignored files are build output (`merge.rebuildable`). A worktree with `.env`, keys or local data
  stays.

If it keeps something, it tells you what and why.

## The merge ledger

`merge-train.sh` adds each merge to a ledger, `~/.dev-loop/<repo>/merged.jsonl`. A line contains:

- the branch, its source head and pushed head, the gated head and tree, the PR, the merge commit and the time;
- the evidence for `arch-evidence.sh`: the `files` that changed, their `components` (empty without
  `architecture`), the `lines` added and deleted, the `review_rounds` and the `ticket`.

## Cleanup

`<plugin>/scripts/cleanup.sh` classifies each local and remote branch. It uses the ledger first, then the list
of PRs. (A replayed copy counts when it brings the same changes.) Then it uses the issue in the branch name
(`<type>/<n>-...`).

**It is a dry run without `--apply`.** A dry run deletes nothing, but it runs a fetch with `--prune`.

| Class | What | With `--apply` |
|-------|------|----------------|
| merged | In the ledger or a merged PR at this tip, or a replayed copy with the same changes. Also a local loop branch that the base contains. | Deleted. |
| helper | Local `train-*` and `replay-*` refs of loop branches outside a live train. Local agent worktree branches without their own commits. | Deleted. |
| superseded | A later version (`<branch>-vN`, from `repush.sh`) merged, and its notes record this tip (``Supersedes `<branch>` at <sha>``). Without a record, or after new commits, the branch stays until you delete it manually. | Deleted. |
| closed | The PR closed without a merge at this tip, or its issue closed as not planned. | Deleted with `--include closed` (the approval of the user, also with `"factory": "grey"`). Automatic with `"factory": "dark"`. |
| stale | No PR, no open issue, and no commit for `cleanup.stale_days`. On the remote, only loop branches. | Deleted with `--include stale`. Automatic with `"factory": "dark"`. |
| keep | An open PR or issue, checked out in a worktree, in a live train, recent, or with new commits after its PR. Also a remote branch outside the loop (`develop`, `release-*`). | Never deleted. |

**Loop branches** match `github.feature_patterns` (default `feat/* fix/* chore/* docs/*`). For all other
branches:

- The PRs and the ledger do not apply to them.
- Local branches can only be stale. Remote branches always stay.
- `main`, `master`, `develop`, `trunk` and the default branch of the remote always stay.
- The gate deletes only `train-*` refs of loop branches.

**Safety of a deletion:**

- Each deletion occurs only when the tip is still the classified tip. The script uses `update-ref` with the
  old value, and a push lease on the remote.
- Before a deletion, the script saves each tip that the base does not contain to a bundle (a git archive file)
  named `~/.dev-loop/<repo>/archive/branches-<time>-<pid>.bundle`. It makes sure that the bundle contains each
  of these tips.
- The count that it prints comes from the result.
- It writes the full classification to the logs directory, with the reason for each branch that it keeps.

**To restore a branch**, find its tip in the cleanup report (`cleanup-<time>-<pid>.tsv` in the logs directory,
column 4).

- If the base does not contain the tip, the tip is in the bundle. Run
  `git fetch <bundle> refs/heads/<branch>:refs/heads/<branch>`. For a branch that was only on the remote, use
  `refs/remotes/<remote>/<branch>` as the source.
- If the base contains the tip, the tip is not in a bundle. Run `git branch <branch> <tip>`.
- If the report is gone (see `cleanup.keep_days` below), `git bundle list-heads <bundle>` lists the tips in a
  bundle, and the base holds the others.

`cleanup.sh` removes old gate logs and cleanup reports after `cleanup.keep_days`. It never touches other files
in the logs directory. `doctor.sh` notes the leftovers that it can count without GitHub. Cleanup needs git 2.9
or later.

## No force push

The deny rules, the auto mode of Claude Code and the rulesets of GitHub can all refuse a force push. Thus a
branch that is rebased after its push gets a new name. This occurs after a gate rebase conflict, a merge
replay conflict, or the merge of the lower branch of a stack.

```bash
<plugin>/scripts/repush.sh [<branch>]
```

The default is the branch that is checked out. The script:

1. picks the next free name, `<branch>-v2`, then `-v3`, and so on. The name must be free on the remote,
   locally and in the notes directory;
2. pushes it with a plain `git push -u` (as the implementer in identity mode);
3. changes the worktree to the new branch;
4. copies the notes file and adds the line ``Supersedes `<branch>` at <sha> [<sha>]``. This line records the
   local and remote tips of the old branch. It goes before a `Generated with` line at the end, so that the PR
   text still ends with that line;
5. prints the new name on the last line.

It refuses a worktree with uncommitted changes, and it refuses the base branch. It never deletes or moves the
old branch.

What happens to the old versions:

- `open-pr.sh`, which `merge-train.sh` also runs, closes the open PRs of the versions that a `-vN` branch
  supersedes. The notes name them on a `Supersedes` line, or their head is an ancestor of the new head. Each
  closed PR gets a comment with the new PR. If the script cannot read the number of the new PR, it closes
  nothing.
- After the new branch merged, `cleanup.sh` deletes the old branches as `superseded`. It deletes a ref only
  while its tip is a recorded tip. It moves their notes to `notes/merged/`.
- An old version without a record, or with new commits after the new push, stays until you delete it manually.
  `--include closed` and `--include stale` do not touch it.
- The record is in the notes files. When `cleanup.keep_days` removes the archived notes, the record is gone.

Names of the form `<type>/<n>-<slug>-vN` are normal names for all scripts. They match the feature patterns,
and the ticket is still `<n>`.

## Worktrees with changes

`merge-train.sh` removes only a clean worktree. A worktree with changed or untracked files stays, and its
branch stays. The line "kept local ... has changes" then names `cleanup.sh --apply --include worktrees`.

`cleanup.sh` lists the worktrees of merged branches (in the ledger, or with a merged PR at the tip). A branch
that the base only contains is new work, and it is not in the list. For each worktree, the list shows:

- the number of changed and untracked files, and the first file names;
- `remove` or `keep`, with the reason.

The list does not lock the index (`git --no-optional-locks`).

### What `--apply --include worktrees` does

For each `remove` worktree, the script does these steps:

1. It writes an archive to a new `~/.dev-loop/<repo>/archive/worktrees-<time>-<pid>/<branch>/`. The process
   number `<pid>` gives each run its own folder. If two branch names give the same folder, it adds `-2`, `-3`.
   The archive contains:
   - `changes.patch` and `staged.patch`: the worktree and the index against `HEAD`, in binary format. The diff
     configuration of the user has no effect.
   - `untracked.tar`: the untracked files.
   - `manifest.txt`: the branch, the tip, the lists of files and a restore line.
2. It makes sure that the patches apply in reverse, and that the tar file lists each untracked file.
3. It makes sure that the changes, the index and the untracked files are still the same as the archive.
4. It moves the worktree to `<path>.removing-<pid>` and compares again. If there is a difference, it moves the
   worktree back and keeps it.
5. It removes the worktree with `git worktree remove --force`.
6. It deletes the branch at the merged tip. If the base does not contain the tip, it saves the tip to the
   bundle first.

### Worktrees that always stay

- the main checkout and the gate worktree. The script compares real paths, so a `worktrees_dir` that is a
  symlink also counts;
- a locked worktree;
- a worktree with submodules (their git directories are part of the worktree);
- a worktree with its own refs (`refs/worktree/*`, `refs/bisect/*`), or with another worktree inside it;
- a worktree in the middle of a merge, rebase, cherry-pick or revert;
- a worktree with assume-unchanged or skip-worktree files (files whose changes git hides);
- a worktree with ignored files that are not build output (`merge.rebuildable`), or with a folder that the
  script cannot read;
- a worktree with a file that changed (mtime or ctime) in the last 10 minutes, because an agent can still work
  there. `DEV_LOOP_WORKTREE_SETTLE_MINUTES` changes this time, and 0 turns it off. The ctime of the folder
  itself after the move does not count.

If the script keeps a worktree after it wrote the archive, it removes that incomplete archive. If the move
fails in the middle, it reports the two paths. The next dry run notes the `.removing-*` folder.

**Warning:** an independent repository (not a submodule) can be inside an ignored folder that counts as build
output. The script deletes it with the worktree, and its commits are lost. `merge-train.sh` does the same.

### Restore a worktree

The manifest gives the exact line:

1. If the base does not contain the tip, fetch the branch from the bundle that the run printed.
2. Run `git worktree add <path> <tip>`.
3. In the worktree, run `git apply --cached staged.patch`.
4. Run `git apply --binary changes.patch`.
5. Run `tar -xf untracked.tar`.
