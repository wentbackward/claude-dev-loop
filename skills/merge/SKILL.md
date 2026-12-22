---
name: merge
description: Merge a green batch-gate train in order, one squash merge per branch. It verifies that each replayed tree equals the gated one, and opens missing PRs from the notes files. Use right after the gate skill reports TRAIN GREEN.
---

# Merge a green train

A train is the ordered list of branches that the gate tested together.

```bash
${CLAUDE_PLUGIN_ROOT}/scripts/merge-train.sh <branch-1> <branch-2> ...    # same branches, same order as the gate
```

For each branch, the script does these steps:

1. It replays the branch's own commits onto the current base. It checks that the tree is exactly the tree that
   the gate tested.
2. A branch that already contains the base with that tree merges as it is. A branch behind the base gets a
   merge commit with the gated tree (parents: the gated head and the base). The script pushes that commit as a
   plain fast-forward of the branch, never forced, so the PR stays the same.
3. It opens the PR if there is none. The title is the first line of the notes file, without a leading `#`. The
   body is the rest.
4. It squash-merges exactly that head (its squash is the gated tree). It confirms that the PR is MERGED and
   deletes the branch.
5. It records the merge in the ledger (the log of merges).
6. It deletes the local branch. It removes the branch's worktree first when that is clean.
7. It moves the notes file to `notes/merged/`.

Once the whole train has merged, it deletes the train's `train-<branch>` refs. The notes files live in the
directory that `${CLAUDE_PLUGIN_ROOT}/scripts/paths.sh notes-dir` prints.

A "kept local ..." line names a branch that the script left, and why:

| reason in the line | what to do |
|--------------------|------------|
| `it has commits that were not merged` | Take the commits that are still needed to a new branch. `cleanup.sh` keeps this branch, because it moved on since its PR. After the user's OK, somebody deletes it manually (a worktree that has it checked out goes first). |
| `the main checkout has it checked out` | Check out the base branch in the main checkout. |
| `its worktree <path> is locked` | Find out who locked it, and why. Save its work as for a worktree with changes. Unlock it only when nobody uses it. |
| `its worktree <path> holds ignored files that are not build output (<file>)` | Move the files that are still needed out of the worktree. Ask the user before you delete the others. A copy is not enough: cleanup keeps the worktree while such a file is in it. Never read `.env` or credential files: ask the user to move those. Then run `cleanup.sh` (a dry run), then `cleanup.sh --apply --include worktrees`. |
| `its worktree <path> has changes` | Save the work that is still needed on a new branch. Do not commit it on this branch: cleanup then keeps the branch. Then run `cleanup.sh` (a dry run), then `cleanup.sh --apply --include worktrees`. It archives the worktree's patch and untracked files first. |
| `git branch -D failed` | Run `git branch -D <branch>` to see the error, and correct the cause. |

In all cases but the first, then let `cleanup.sh` remove the branch: a dry run, then `--apply`. When a
worktree still has the branch checked out, add `--include worktrees`. It keeps a worktree that changed in the
last 10 minutes: try again later. Never use `git worktree remove --force`.

## Exit codes

| exit | meaning | what to do |
|------|---------|------------|
| 0 | all merged | Read any "kept local" lines, comment on the issues, start the next tickets. |
| 2 | usage or configuration error, or a failed git step | Read the message. It names the cause: for example no branch given, no `gh`, no gate worktree, a `gate_worktree` that is not the gate's own (do not end the work in it: correct the path), or a failed `git fetch`. Correct it. Then run the script again with the branches not merged yet. |
| 3 | replay conflict (see "Exit 3" below) | The base changed under the train. Have the implementer rebase the branch and publish it with `repush.sh <branch>` (never a force push). Review the change. Gate the `<branch>-vN` that it reports. |
| 4 | tree differs from the gated one | The base moved since the gate. Gate the remaining branches again. |
| 5 | notes file missing, and the branch has no PR | Write it (ask the implementer), then run the script again. |
| 6 | branch changed since the gate | Someone pushed after the gate. Review the branch and gate it again. |
| 7 | PR not merged | Read the message (branch protection, checks). Fix the cause and run the script again. |
| 8 | not gated green, or `train-<branch>` is no longer the gated head | The message can name the green train still to merge. If that list is the train that you want to merge, run the script again with exactly that list. Otherwise run the gate skill first, with exactly these branches. |
| 9 | approval missing (identity mode) | The pushed merge commit dismissed the approval. Have a fresh code-reviewer confirm that it brings in only the base (`git diff <base> <head>` is the branch's own change) and approve again. Then run the script again with the branches not merged yet. It merges the pushed head, with no second push. |

**Exit 3.** The line `MERGE conflict in: <files>` names the files. A conflict in the `merge.union_files` gives
exit 3 only in these cases:

- A conflict hunk changes or deletes existing lines.
- A side has a line like a long conflict marker.
- The conflict is an add/add (both sides added the file).
- The merge driver fails (git older than 2.43 too).
- A merge driver set in the repository's or the user's attributes wins.
- The base already has the full entry that the branch adds.

Otherwise (both sides only added lines) the script keeps both hunks, as the gate does. A base that gained an
entry there is exit 4.

**Rules:**

- Never merge by hand around a failure, and never with `--admin`.
- Never merge a branch that the gate did not prove green.
- Never force-push a branch. Publish a rebased branch as `<branch>-vN` with
  `${CLAUDE_PLUGIN_ROOT}/scripts/repush.sh`.

When the PR of a `-vN` branch is opened (here or by `open-pr.sh`), the open PRs of the versions it supersedes
are closed with a comment that points to it. `cleanup.sh` deletes those branches once the new one has merged.

In identity mode (`identities` in `.dev-loop.json`), the script pushes, posts the required `dev-loop/gate`
commit status and merges as the gate identity. It opens missing PRs as the implementer. The repository
rulesets (set up with `github-protect.sh`) then refuse any merge without the reviewer's approval and the
gate's status.

## After merging

- Fast-forward the main checkout if the script did not. The script does it when the checkout is clean and on
  the base.
- Run the jobs that the merged tickets added, in the background. Then run the `verifier` agent on their
  outputs.
- Deploy only when the user is not mid-operation. Verify after the deploy.
