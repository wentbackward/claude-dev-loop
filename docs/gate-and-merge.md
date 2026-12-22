# Review, gate and merge

This page gives the details of steps 2 to 5 of [the loop](../README.md#the-loop), the heavy-job queue and the
stop gate. `<plugin>` is the folder of the installed plugin: see
[The plugin path](../README.md#the-plugin-path).

Contents: [implementers](#implementers) · [notes file](#the-notes-file) · [review](#review) ·
[batch gate](#the-batch-gate) · [gate options](#gate-options) · [`## Config` reason](#the--config-reason) ·
[union merge](#union-merge-of-append-only-logs) · [merge](#the-merge) ·
[heavy-job queue](#the-heavy-job-queue) · [stop gate](#the-stop-gate)

## Implementers

- A maximum of 3 implementers work at the same time. Each one has one ticket and its own worktree
  (`feat/<n>-<slug>`).
- An implementer writes the failing tests first, then the code.
- It runs only the targeted tests (the tests for what it changed) and the fast check.
- The tests use public interfaces. They never read source files, comments or other tests.
- The tests are the minimum set that guards against the probable regressions. This rule is the test economy.
- It makes small Conventional Commits (`Refs #n`), pushes its branch and writes a notes file.
- It never opens or merges a PR.

## The notes file

The notes file is the text of the PR. It is outside git, in `~/.dev-loop/<repo>/notes` by default. It
contains, in this order:

1. a plain title on the first line;
2. a summary;
3. `Closes #n`;
4. the changes to the docs, under `## Docs`;
5. the reasons for new architecture exceptions, under `## Architecture`, when there are any;
6. the reason for a change to `.dev-loop.json`, under `## Config`, when there is one;
7. the test evidence.

To print the path of a notes file, run `<plugin>/scripts/paths.sh notes <branch>`.

## Review

The `code-reviewer` agent reviews each branch. It does not depend on the implementer's own review.

- It reproduces suspected bugs as temporary tests.
- It uses a deeper checklist for paths that touch money, orders, authentication or the deletion of data.
- Each finding gives a failure scenario: an input or a state, and the wrong outcome.
- Each finding has a severity, which is the likelihood multiplied by the impact:

| Severity | Meaning |
|----------|---------|
| MUST-FIX | A plausible failure with a real impact. It blocks the branch. |
| SHOULD-FIX | An improbable failure, or a low impact. |
| NIT | No failure scenario. |

MUST-FIX findings go back to the implementer. The review repeats until `VERDICT: APPROVE`.

Findings about only tests, comments or docs go to one polish-backlog issue for each ticket, one time. The
review of a polish-backlog ticket never opens another one.

## The batch gate

```bash
<plugin>/scripts/gate-train.sh <branch-1> <branch-2> ...
```

A **train** is the list of approved branches, in merge order. The gate does these steps:

1. It stacks the branches on the latest base, in the gate's own worktree.
2. It checks each branch that changes `.dev-loop.json` for [a `## Config` reason](#the--config-reason).
3. With `docs`, it runs the [docs check](current-state-docs.md) for each branch.
4. It runs `gate_setup`.
5. With `architecture.check`, it runs the [architecture check](architecture.md).
6. With `affected`, it runs the tests for the changed files.
7. It runs the configured checks one time, on the top of the stack.
8. With `scenarios`, it runs the [scenario stage](scenarios.md#the-scenario-stage). With `parallel`, this stage
   runs at the same time as the checks.

The exit status gives the result:

| Exit | Result |
|------|--------|
| 0 | `TRAIN GREEN`. The merge can start. |
| 1 | `TRAIN RED`. |
| 2 | A usage or configuration error, or a git step that failed. |
| 3 | A rebase conflict, a double entry in a file of `merge.union_files`, or a [change in a merge commit](#changes-in-merge-commits). |

**Never merge a red train**, also when the failure looks like a flake (a test that fails at random). Run the
gate again. If it is still red, bisect: gate a half of the train, then the other half, until you find the
branch.

**A branch that conflicts** leaves the train. The output names the files (`TRAIN conflict in: ...`). After the
other branches merge, the implementer rebases the branch and publishes it as `<branch>-v2` with `repush.sh`.
The loop never force-pushes.

### The gate worktree

The gate and the merge work in one worktree, `gate_worktree`. They abort a rebase and check out other commits there.
Thus both scripts refuse a worktree that is not the gate's own. They stop with exit 2 before their first change, and
the message names the path and the cause:

- It is the main worktree of the repository, or a directory in it.
- It is on a branch that is not `train-*` or `replay-*`.
- It has an unfinished rebase of a different branch, or of a detached HEAD.
- It has an unfinished `git am`, or a rebase for which git recorded no branch.
- It has an unfinished merge, cherry-pick, revert or bisect.

Set `gate_worktree` to a path that only the gate uses, or remove the key to use the default. If the worktree is the
gate's, someone worked in it: end that work, then run `git checkout --detach` there.

After a crash or a kill, the scripts take back the gate's own worktree, also in the middle of a rebase that this
version started. With `rebase.backend=apply`, a killed gate of version 0.11.0 or earlier can leave a rebase of an
unknown branch, which the scripts refuse. Do these steps in the gate worktree:

1. Make sure that this is not the work of a person.
2. Run `git rebase --quit`. For this state, `git rebase --abort` and `git checkout --detach` do not help.
3. Run `git status`, and restore the files that the rebase left changed.

A detached worktree without unfinished work looks the same as the gate's own. The scripts accept it, so never give the
gate the path of such a worktree.

### Changes in merge commits

The gate replays the commits of a branch with `git rebase`, which leaves out merge commits. A merge commit can
have a change of its own: a new file, the solution of a conflict, or a merge with `-s ours`. The replay would lose
this change.

To prevent this, the gate makes each merge commit of the branch again from its parents. When the result is not the
same, the train stops with exit 3 before the replay of that branch:

```
TRAIN merge commit of <branch> has a change of its own: <commit> (<subject>). The replay leaves out merge commits: ...
TRAIN rebase conflict at <branch>
```

What to do:

1. Write down the old head of the branch, then rebase the branch. This rebase also leaves out the merge commit.
2. Compare the two heads: `git diff <old head> <new head>`. Only new changes of the base may stay in this diff.
3. Put each other difference in a normal commit. If the merge commit removed something, for example with `-s ours`,
   the rebase brings it back: add a normal commit that removes it again. `git show <commit>` does not show such a
   removal.
4. Publish the branch with `repush.sh`.

More facts:

- A merge that git can make again without help, such as a clean merge of the base, does not stop the train.
- `merge-train.sh` records the full hash of each merge commit that it makes, in `merge-commits.txt` in the state
  directory (`paths.sh state`). The gate accepts exactly these commits, because their tree is a gated tree. On a
  different machine, or without this file, such a commit can stop the train.
- The gate makes the merges in a temporary worktree, `dev-loop-merge.*` in `TMPDIR`. It makes one only when a branch
  has a merge commit to check, and removes it before the checks or when the gate stops. After `kill -9` it can stay:
  delete the directory. git then removes the entry itself (`git worktree prune`, which `git gc` also runs). The hooks
  of the repository do not run in this worktree.
- git can fail to make the merge for a different reason, for example a full disk. The gate then ends with exit 2 and
  prints the error of git. The branch does not need a rebase.
- The train also stops when a later commit of the branch removed the change again.
- The merge step does not need this check: it replays the gated commits, which contain no merge commit.

## Gate options

These options are off by default. The `gate` skill gives more details.

- **`affected`** runs the tests for the files that the train changes, before all other checks.
- **`parallel`** runs the checks at the same time. Each heavy check has its own slot.
- **`fail_fast`** stops the train at the first failure. It stops the process groups of the checks that run, so
  their servers and slots become free. (A process group is a command and the processes that it started.)
- **`stall_minutes`** stops a check that hangs. You set it in a check entry, in `affected` or in `scenarios`.
  - The gate stops a stage when its log does not grow for that number of minutes. It stops the full process
    group, as `fail_fast` does.
  - It prints `<name> stalled: no output for <n> min`, and the train is red.
  - The gate never stops a check whose log continues to grow.
  - A heavy check that waits in `heavy.sh` for a slot is not stalled. Its clock starts when it gets the slot.

## The `## Config` reason

The gate reads its rules from the `.dev-loop.json` in the main checkout, not from the branch. Thus a change on
a branch has no check of its own before it merges. For this reason, a branch that changes the file must give a
reason under `## Config` in its notes file.

- The rule applies to every key. Each key runs, routes or deletes something (`checks`, `deploy`, `format`,
  `heavy.clean_temp`, `notes_dir`, `remote`, ...). There is no list of harmless keys, and the rule also
  applies to a new key.
- Without a reason, the gate names the branch and the changed top-level keys. The train ends `TRAIN RED`
  immediately after the stacking.
- `architecture` has only its own rule: a reason under `## Architecture`. See
  [The ratchet](architecture.md#the-ratchet).
- The gate does not judge the first `.dev-loop.json` on a base (the setup branch). It prints
  `first .dev-loop.json on <base>, not judged: the user reviews it (<branch>)`.

How the gate compares the files:

- It compares the files as JSON with sorted keys. A change of format only is not a change.
- A deleted file changes every key.
- It compares every key, also `""`. A key that is not a plain name prints as its JSON string. Examples are
  `""`, or a key with a quote, a backslash or a control character such as a newline.
- A file must contain exactly one JSON document. A file with more text or two documents counts as unparseable,
  with jq and with python3.
- Two different unparseable files are a change with the name `.dev-loop.json`.

The rules for placeholders are the same as for `## Architecture`: see
[Placeholders are not reasons](architecture.md#placeholders-are-not-reasons). The filter stops only lazy
placeholders; `ok` or `see above` pass it. The reviewer reads and judges each `## Architecture` and
`## Config` reason. In collaborative and grey mode, a change that loosens the rules of the gate needs the
approval of the user. Examples are a weaker check, a removed check or a narrower docs map. In dark mode, the
gate records each branch of a green train that changes `.dev-loop.json`, and the loop reports it to the user: see
[Critical decisions](scenarios.md#critical-decisions). In grey mode, a looser architecture rule also needs the
approval of the user.

## Union merge of append-only logs

Every branch adds an entry to some files, for example to `## Unreleased` in `CHANGELOG.md` or to
`docs/DECISIONS.md`. These entries conflict. To prevent this, list the files in `merge.union_files`:

```json
"merge": {"union_files": ["CHANGELOG.md", "docs/DECISIONS.md"]}
```

The option is off by default. The paths are literal paths from the root of the repository. Do not use spaces,
wildcards or backslashes: the gate skips such an entry and prints a warning.

The gate and the merge then use the merge driver of the plugin, `scripts/union-merge.sh`, for these files. A
merge driver is a program that git calls to merge a file.

### What the driver does

- **A merge without a conflict:** the result is the result of git, the same as without the option. The driver
  uses the histogram diff, as the merge of git does.
- **A merge with a conflict:** the driver resolves it only when, in every conflict hunk, both sides only added
  lines. (A conflict hunk is one block of lines that git cannot merge.) It keeps both sides whole: the lines
  of the base first, then the lines of the branch. The lines outside the hunks merge as git merges them.
- **The same heading on both sides:** the two sides can start with the same Markdown heading line (a line that
  starts with `#`). An example is the `## Unreleased` that two branches add after a release. The driver keeps
  that heading one time, then the entries of the base, then the entries of the branch. The blank lines are
  those of a normal changelog. The driver drops only the second heading and blank lines, never a line of an
  entry.

The driver does not merge lines inside the two sides. The `merge=union` of git does: it folds a line that both
entries contain, such as `- **Alternatives:** none.`, into one copy.

When both sides made the same change, git keeps one copy only in a merge without a conflict. If the sides also
have their own entries next to that change, git sees a conflict and the train stops.

### When the train still stops

- The base already has the full entry that the branch adds. See
  [Stacked branches](#stacked-branches-and-the-logs).
- In a hunk, a side changed or deleted existing lines. Examples are a changed entry next to a new one, or a
  deletion against a change.
- Both sides created the file with different content (add/add).
- A line in the file starts with 32 or more of one of the conflict marker characters of git (`<`, `|`, `=`,
  `>`).
- The driver fails.
- git is older than 2.43. Each merge of a listed file is then a conflict, never a different diff.
- The conflict is in a file that is not in the list.

### Stacked branches and the logs

Branch B is stacked on branch A when B starts from a commit of A. A squash merge gives the changes of A a new
commit on the base, but B still has the original commits of A. A second replay of these commits would add the
entries of A to the logs two times.

With `merge.union_files`, the gate leaves out the commits that B shares with an earlier branch of the same train.
A can be anywhere below B in the train, and it can get new commits after B started from it. The shared commits are
already in the stack, so no change is lost. The gate compares commit hashes, not texts. It prints the commits:

```
left out of <branch>: <n> commit(s) that an earlier branch of the train has: <short hashes>
```

When no commit of a branch stays after its replay, the gate prints
`NOTE <branch> replays no commits: it adds nothing to the train`. The train continues.

The merge starts from the gated commits (`train-<branch>`). Thus it replays the same commits as the gate, also
when a train merges in parts.

All other commits replay. This includes the commits of A when A merged in an earlier train, and the commits of the
old version of a `-vN` branch. The gate cannot know that the base still has these changes, for example after a
revert. Two checks prevent a double entry:

- The merge driver stops when the base already has all the lines that the branch adds in a hunk, as one block.
- After the replay of each branch, the gate counts the entries in the listed files. The train stops when an
  entry is there more times than on the base and more times than on the branch. The output is
  `TRAIN double entry in <file>: <entry>`.

An entry is a list item at the start of a line, with its indented lines, or a full Markdown section. The gate
compares entries only below the same headings. Thus two decisions that both contain
`- **Alternatives:** none.` stay whole. The train can also stop when no entry is double:

- Two branches add exactly the same entry.
- Two branches add different entries below exactly the same headings, and the entries have an equal list item. An
  example is `- Accepted.` below `## 2026-01-31` and `### Status` in both. Give each entry its own heading.

These checks do not find an entry of A when the base changed its text or moved it below a different heading after B
started from A. In that case, rebase B.

For a double entry, the train stops with exit 3 and names the files. Rebase B with
`git rebase --onto <remote>/<base> <old head of A> <B>`, and publish it with `repush.sh`.

### Other facts

- Files with CRLF line ends keep their CR characters.
- The scripts pass the driver and a temporary `core.attributesFile` to that one rebase with `git -c`. They
  never change the git config of the user or the repository, or `.gitattributes`.
- Another merge driver for a listed file wins over this one. It can come from `.gitattributes` or
  `.git/info/attributes` in the repository, or from the global attributes of the user.
- Two branches that create exactly the same file need no merge. git keeps one copy, with or without the
  option.
- The checks run on the merged result, as on any other result.

## The merge

```bash
<plugin>/scripts/merge-train.sh <branch-1> <branch-2> ...
```

Give the same branches in the same order as for the gate. After a stop, give only the branches that are not
merged yet, in the same order.

For each branch, the script does these steps:

1. It replays the branch on the current base.
2. It makes sure that the tree (the full set of files) is exactly the gated tree. If the base moved and the
   tree is different, it asks for a new gate.
3. It prepares the head of the branch:
   - If the branch already contains the base and has that tree, it stays as it is.
   - If the branch is behind the base, the script adds a merge commit with the gated tree. The parents are the
     gated head and the base. The script records the hash, so a later gate accepts the commit. It pushes the commit as a plain fast-forward (a push that only adds commits),
     never forced.
4. It opens the PR from the notes file, if there is none. It removes a `#` at the start of the title.
5. It squash-merges exactly that head. The squash commit has the gated tree.

The replay takes the commits of the branch from `train-<branch>`. It uses the same driver for `merge.union_files` as the gate. If the base got a new log entry after the
gate, the tree is different. You must then run the gate again, but a rebase is not necessary.

| Exit | Meaning |
|------|---------|
| 0 | All branches merged. |
| 2 | A usage or configuration error, or a git step that failed (for example the fetch). |
| 3 | A conflict in the replay. |
| 4 | The tree is different from the gated tree. Run the gate again. |
| 5 | The notes file is missing, and the branch has no PR. |
| 6 | The branch changed after the gate. |
| 7 | The PR did not merge. |
| 8 | The train has no green gate, or the list of branches is not the same as the branches of the green train that are not merged yet, or `train-<branch>` is no longer the gated head. |
| 9 | The approval is missing on the pushed head (identity mode). |

The `merge` skill tells what to do for each exit status.

## The heavy-job queue

Many agents that run full test suites at the same time can use all the memory of a machine. The machine then
swaps (uses the disk as memory), or the kernel stops processes. The plugin permits one heavy job for each
slot.

```bash
<plugin>/scripts/heavy.sh <command>
```

- **The queue is for the full machine.** `heavy.sh` waits for one of the `heavy.slots` slots (default 2). Then
  it runs the command. All repositories, worktrees and Claude sessions of the user share the slots. A third
  command waits (`all 2 slots busy, waiting`) until a slot is free.
- **The locks** are not in a repository. They are in the folder `$XDG_RUNTIME_DIR/dev-loop-heavy-slots`.
  Without `XDG_RUNTIME_DIR` (for example on macOS), the folder is in `$TMPDIR`, else in `/tmp`.
  - With `flock`, the system releases the lock when `heavy.sh` stops.
  - Without `flock`, bash creates the file `slot<n>.d/pid` with the process number of the owner. If the owner
    stops without a release, the next job that tries the slot removes the file.
- **The memory cap.** With `heavy.memory_max` (for example `"8G"`), the command runs in a temporary systemd
  user scope (`systemd-run --user --scope -p MemoryMax=...`). The cap applies to the command and all its child
  processes. The system stops a suite that uses too much, and the machine continues to operate. Without a
  systemd user session, the command runs without the cap, with a warning.
- **A port for each slot.** With `heavy.port_env`, each slot exports its own port
  (`port_base + slot * port_step`). Thus two e2e servers never use the same port. Implementers use ports
  outside that range.
- **Old temporary files.** Before each run, `heavy.sh` deletes these entries:
  - the matches of the `heavy.clean_temp` globs that are older than `heavy.clean_temp_minutes`;
  - the pytest base directories, but not the newest 5.

Other rules keep the load low:

- **One full run for each batch.** `gate-train.sh` runs each heavy check through `heavy.sh`. A train of N
  branches needs one full run. A check of each branch before and after its rebase needs 2N runs.
- **Implementers run only targeted tests** and the fast check. A heavy command goes through `heavy.sh`, or the
  gate runs it.
- **The Stop hook runs only `fast_check`**, which takes seconds. A full suite at each stop would delay each
  reply.

## The stop gate

The Stop hook blocks the end of a reply in two cases. After 5 consecutive blocks
(`stop_gate.max_blocks`) it gives up.

- `fast_check` is red.
- Work is not committed: a changed tracked file, or an untracked file that is not older than the session.

Changed tracked files always block. For untracked files, the hook compares the modification time with the
start of the session:

- The start is the first timestamp in the transcript of the session. If there is no transcript or no
  timestamp, it is the first run of the hook in that session. The hook then protects only the files that you
  create after the first stop.
- The start is a marker in the git directory of the repository, in `dev-loop-sessions/`.
- Older untracked files do not block. Examples are the notes of an owner or a file of another session. The
  hook lists them as a note, one time for each session.
- A file with an old modification time counts as older, also when the session made it. `cp -p`, `mv` and an
  extracted archive can cause this.
- Without a session id in the hook input, every untracked file blocks.

`stop_gate.require_clean_tree: false` turns the check for uncommitted work off.
