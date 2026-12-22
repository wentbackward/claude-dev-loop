---
name: gate
description: Run the batch gate. It stacks one or more approved branches on the latest base in merge order and runs the project's full checks once on the stack, with heavy checks queued machine-wide under a memory cap. Use when branches are reviewed and approved and ready to merge.
---

# Batch gate

A train is an ordered list of ready branches. One full check run proves the whole train, so N branches cost
one run instead of 2N. The machine never runs parallel full suites.

## Run it

```bash
${CLAUDE_PLUGIN_ROOT}/scripts/gate-train.sh <branch-1> <branch-2> ...
```

- Give the branches in merge order: dependencies first, so a stacked branch comes after the branch it stacks
  on. Without `merge.union_files`, it must come right after that branch. With `merge.union_files`, other
  branches can be between them.
- Give only branches whose last review verdict is APPROVE and that are pushed to the remote.
- Run it in the background (`run_in_background: true`): it takes as long as the full checks. Continue with
  other tickets. You are notified when it ends.
- The checks are `checks` in `.dev-loop.json`. A check is heavy by default. Heavy checks run through
  `heavy.sh`: they wait for one of `heavy.slots` machine-wide slots, run under `heavy.memory_max`, and get
  their own port in `heavy.port_env`.
- `${CLAUDE_PLUGIN_ROOT}/scripts/paths.sh logs` prints the logs directory.

## Faster red trains (opt-in)

By default the checks run one after the other, and all of them run, even after a failure. Three options in
`.dev-loop.json` make a red train show sooner:

```json
"affected": {"command": "make test-affected", "summary": "passed|failed"},
"parallel": true,
"fail_fast": true
```

**`affected`** is a check entry or a plain command. It is heavy unless it has `"heavy": false`.

- It runs first, after `gate_setup`, as the stage `affected`.
- `DL_CHANGED_FILES` names a file that lists the paths the train changes against the base
  (`git diff --name-only --no-renames`). The file has one path per line. It includes deleted paths and both
  names of a rename.
- The project's command picks the tests that those paths touch.
- The variable is also set for `gate_setup` and every check.
- The list is `train-changed-files.txt` in the logs directory. It stays there until the next train.
- Without `affected`, no list is made and the variable is not set.

**`parallel`** starts the checks at the same time.

- Each check has its own process group and its own log.
- Each heavy check takes its own `heavy.sh` slot (and port). With fewer free slots, the rest wait as usual.
- The result lines print in config order once all checks have ended.

**`fail_fast`** acts after the first failure (`affected` or a check).

- Checks that have not started print as `<name> skipped`.
- Running checks are stopped. The gate sends SIGTERM to their whole process group: `heavy.sh`, the command,
  and the servers it started in that group. It sends SIGKILL after 10 s (`DEV_LOOP_STOP_GRACE_SECONDS`).
- Stopped checks print as `<name> stopped (log: ...)`. A check that had already ended with 0 prints its
  `rc=0`.
- `heavy.sh` frees its slot as soon as its command has ended.
- If the gate itself is stopped (SIGTERM, SIGINT or SIGHUP) while parallel checks run, it stops them the same
  way and ends `TRAIN RED`.
- A server that daemonizes into its own session escapes the stop. Keep e2e servers as children.

Every stage needs its own name, because the name is its log file. Two checks with the same name, or a check
named `affected`, are a configuration error (`doctor.sh` reports them).

A stopped or skipped check is not a result. After you fix the failure, the new run must pass every check
before the train is green.

## Stall timeout (opt-in)

A check that hangs (a test that waits forever, a server that never stops) keeps the train running until
someone notices. `stall_minutes` in a check entry (and in `affected` or `scenarios`) limits the silence, not
the run time:

```json
{"name": "e2e", "command": "make e2e", "stall_minutes": 20}
```

- The stage then runs in its own process group, also without `parallel`.
- When its log has not grown for that many minutes, the gate stops the group as `fail_fast` does: SIGTERM,
  then SIGKILL after the grace period.
- The gate prints `<name> stalled: no output for <n> min (log: ...)`, and the train is `TRAIN RED`. With
  `fail_fast`, the checks that have not started are skipped.
- A check whose log keeps growing is never stopped, however long it runs.
- A heavy check that waits in `heavy.sh` for a slot is not stalled. Its clock starts when it gets the slot.
- Without `stall_minutes` nothing changes. A value that is not a positive whole number is off, with a warning.
- Set a value above the longest silence of a healthy run. A suite that prints nothing until it ends needs its
  whole run time.
- `DEV_LOOP_STALL_UNIT_SECONDS` (default 60) is the length of one such minute, for tests. Anything but a
  positive whole number gives 60, with a warning.

## The gate's own rules

The gate reads its settings from the main checkout's `.dev-loop.json`. Thus a branch's edits to them would
apply unchecked once it merges. So the gate judges these edits right after stacking.

- A branch that changes any top-level key of its `.dev-loop.json` is red unless its notes say why under
  `## Config`.
- The gate prints `config-check red for <branch>: it changes .dev-loop.json (<keys>) ...`. The train ends
  `TRAIN RED` before the docs stage and the checks.
- The gate compares the file with the train ref below it, as JSON with sorted keys. A reformatting is no
  change. A deleted file changes every key.
- There is no list of harmless keys: each key runs, routes or deletes something.
- The placeholder rules are those of `## Architecture` (see "Architecture ratchet" below).
- `architecture` is judged only by its own rule.
- A branch that adds the first `.dev-loop.json` on a base (setup) is not judged: the user reviews the setup.
  The gate prints `first .dev-loop.json on <base>, not judged: the user reviews it (<branch>)`.
- A key that is not a plain name (`""`, a newline in it) is named as its JSON string. Two different files that
  are not one JSON document each are named `.dev-loop.json`.
- With `"factory": "dark"`, a green train records each of its branches that changes the file, `architecture`
  included, as a critical decision (the `dev-loop` skill, section 8b). The user gets it in the report.

## Current-state docs (opt-in)

With `docs` configured in `.dev-loop.json` (at least one aspect), the gate runs
`${CLAUDE_PLUGIN_ROOT}/scripts/docs-check.sh` for each branch right after stacking. The check reads the
branch's notes file and only that branch's own commits: from the train ref below it, or the base, to
`train-<branch>`.

A branch is red in these two cases:

- It changes code that a `docs.map` rule covers without a change to one of that rule's docs, and its notes'
  `## Docs` section has no `none: <reason>` line.
- A changed Markdown file has a relative link that does not resolve.

The gate prints `docs-check red for <branch> (...)` with the problems. It ends `TRAIN RED` before `gate_setup`
and the checks. The rules come from the main checkout's `.dev-loop.json` (as every gate setting), so a branch
cannot change the rules of its own check. Without `docs` this stage does not run.

## Architecture ratchet (opt-in)

With `architecture.check` configured in `.dev-loop.json`, the gate checks the architecture. This stage runs
after `gate_setup`, so the project's dependency tool can use what `gate_setup` installs. It runs before the
checks.

**Changes that need a reason.** A branch is red for each of these, unless its notes have an `## Architecture`
section that says why:

- **Its own commits add entries to the baseline** (`architecture.baseline`, the file of known violations). The
  gate prints `arch-check red for <branch>: it adds baseline entries ...`, with the entries.
- **Its card header edits make violations disappear:** a name added to `depends_on`, a higher `max_lines` or
  `layer`, narrower `paths`, or a new composition root. The gate prints
  `arch-check red for <branch>: its card header edits hide violations ...`, with what they hide. The evidence
  is `arch-check.sh --loosened <train ref below> <train ref>`: the branch's code, judged by the cards below
  it. The violations of a renamed or removed component show there under its old name.
- **It changes the `architecture` block of its `.dev-loop.json`.** The gate reads the main checkout's block,
  so the change would apply unchecked once merged. The gate prints
  `arch-check red for <branch>: it changes "architecture" in .dev-loop.json ...`, with both blocks. Both
  blocks compare as JSON with sorted keys.

**A placeholder is not a reason.** Placeholders are words such as `none`, `n/a`, `TODO`, `-`,
`not applicable`, `nope` and `no reason`. They stay placeholders in these forms:

- repeated, as in `none none`;
- followed by filler, as in `none yet` or `not needed for now`;
- followed by punctuation, as in `none: ...` or `none (...)`.

A placeholder word, a comma and three more words (`No, the check was redundant`) is a reason. The filter only
stops lazy placeholders. The reviewer reads every reason.

**The train's top.** The gate runs `${CLAUDE_PLUGIN_ROOT}/scripts/arch-check.sh HEAD` on the train's top.

- These are red: a violation that is not in the baseline, a broken card (also two cards with the same `paths`
  glob), or a failing `architecture.check`. The gate then checks each branch's train ref in order.
  `arch-check red for <branch> (<sha>):` lists the new lines that the branch brings.
- A baseline entry that occurred at the base, and that the top reports as fixed, is red too.
  `arch-check red for <branch>: it fixes baseline entries but keeps them ...` names the first branch that
  fixes it. That branch removes the entry from the baseline.
- Entries that were already stale at the base print as `arch-check: fixed ... (remove it from the baseline)`.
  They keep the train green. When the base cannot be checked to judge them, the gate ends with exit 2
  (`arch-check error on the base`).

Red ends `TRAIN RED` before the checks. A config error (exit 2 of `arch-check.sh`) ends the gate with exit 2.
The config comes from the main checkout. The cards and the baseline come from the branch. Without
`architecture` this stage does not run.

## Holdout scenarios (opt-in)

With `scenarios` in `.dev-loop.json`, the gate adds the stage `scenarios`
(`${CLAUDE_PLUGIN_ROOT}/scripts/scenario-stage.sh`). It runs after the checks pass. A failed check prints
`scenarios skipped`. With `parallel` it runs alongside the checks, and `fail_fast` stops it like a check.

How the stage works:

1. It starts `scenarios.run` in the gate worktree on the train's top. The first line that this command prints
   is the address of the system.
2. It runs the judge once per scenario (`scenarios.judge`, default the `scenario-judge` agent on
   `models.scenario-judge`).
3. A scenario below `scenarios.pass`, or with invalid judge output, is judged once more. Its better run
   counts. A judge run longer than `scenarios.judge_seconds` (default 600) is stopped and counts as invalid.
4. The script decides, not the agent. Green needs every required scenario at `>= scenarios.pass` and the mean
   at `>= scenarios.min_satisfaction`.

With `affected`, only the scenarios whose `spec` or `tags` occur in a changed path run, plus every required
one.

A red stage prints these lines:

- `scenario <id> unsatisfied (<score>, required|scored): <missing>` for each unsatisfied scenario that is not
  sealed;
- `scenarios sealed: <n> judged, <k> unsatisfied` for the sealed share (`scenarios.sealed`, chosen by id,
  never named);
- `scenarios red: ...` with the mean.

Send the implementer only the `<missing>` text of its scenarios. Never send a scenario's id, title or file,
the judge's evidence or anything from `train-scenario-results.jsonl`, `train-scenario-judge/` or
`train-scenarios-run.log`. Those hold the evidence, the sealed ids and their results, for the human. Never
point an implementer, test-engineer or reviewer at the logs directory.

Bisect a red scenario stage like a red check. With `scenarios` on, a check may not be named `scenarios`.
Without `scenarios` this stage does not exist and the gate's output is unchanged.

## Read the result (last line)

**`TRAIN GREEN` (exit 0)**: recorded for the merge. Run the `merge` skill right away, with the same branches
in the same order.

**`TRAIN RED` (exit 1)**: **never merge a red train**, even if it looks like a flake (a test that fails at
random).

1. Read the failing check's log: the `rc=` line that is not `rc=0`. The `stopped` and `skipped` checks did not
   finish.
2. Run the gate again, once.
3. If it is still red, bisect: gate the first half, then the second, until you find the culprit branch.
4. Send the failing output to the culprit's implementer. Gate and merge the rest without that branch.
5. Open an issue for a test that is genuinely flaky.

**`TRAIN rebase conflict at <branch>` (exit 3)**, after a `TRAIN conflict in: <files>` line. A conflict in a
file that is not in `merge.union_files` always gets here. With `merge.union_files` set (e.g.
`["CHANGELOG.md", "docs/DECISIONS.md"]`), a conflict in those files gets here in these cases:

- A conflict hunk changes or deletes existing lines (an amended entry next to a new one).
- A side has a line like a long conflict marker.
- The conflict is an add/add (both sides added the file).
- The merge driver fails (git older than 2.43 too).
- A merge driver set in the repository's or the user's attributes wins.
- The base already has the full entry that the branch adds.

With `merge.union_files`, a double entry also gets here, after a `TRAIN double entry in <file>: <entry>` line.
An entry is then in the file more times than on the base and more times than on the branch. The usual cause is a
stacked branch whose lower branch merged in an earlier train: the gate leaves out only the commits that an
earlier branch of the same train has.

A change that only a merge commit of the branch has also gets here, after a
`TRAIN merge commit of <branch> has a change of its own: <commit> ...` line. Examples are a new file, the solution
of a conflict, and a merge with `-s ours`. The replay leaves out merge commits, so it would lose the change. A
merge that git can make again without help does not stop the train. The gate also accepts the merge commits that
`merge-train.sh` made and recorded.

When both sides only added lines to a file of `merge.union_files`, and no case above applies, the stacking keeps
both conflicting hunks whole, the base first, then the branch. A Markdown heading that both hunks begin with, such as `## Unreleased`, is kept once.

What to do:

1. Drop that branch and gate the others.
2. After they merge, have its implementer rebase it onto the new base. When it was stacked, use
   `git rebase --onto <remote>/<base> <old base> <branch>`. That form is not in the allow list, so it asks for
   permission. For a change in a merge commit, the implementer then compares `git diff <old head> <new head>`: the
   rebase leaves out the merge commit too. Each change of the merge commit goes into a normal commit, also a
   removal, because the rebase brings the removed work back.
3. Never force-push it. Publish it with `${CLAUDE_PLUGIN_ROOT}/scripts/repush.sh <branch>`. This pushes
   `<branch>-v2` (then `-v3`, ...) and carries the notes file over.
4. Review and gate that new name. Leave the old branch alone until `cleanup.sh` removes it as superseded.

**Exit 2**: a configuration problem, or a git step that failed. The message names it. Common causes:

- There is no `checks` in `.dev-loop.json`.
- A file in the gate worktree is in the way of a checkout. Move that file and run the gate again.
- `the gate worktree <path> is not the gate's own: <cause>`. The path can have the work of a person or an
  implementer, and the gate changed nothing. Do not end that work to make the gate pass. Correct `gate_worktree` in
  `.dev-loop.json`. If the path is the gate's own worktree, follow "The gate worktree" in
  `${CLAUDE_PLUGIN_ROOT}/docs/gate-and-merge.md`.

The gate runs in its own worktree (`gate_worktree`, default `<worktrees_dir>/gate` or `../<repo>-gate`),
detached. It never touches the main checkout or the implementers' worktrees. It rebases branches only locally,
as `train-<branch>`. The gate pushes nothing.
