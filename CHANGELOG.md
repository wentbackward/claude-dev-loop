# Changelog

All notable changes to this plugin. Versions follow [Semantic Versioning](https://semver.org/).

## 0.12.0 — 2026-12-22

- A new optional skill, `/dev-loop:brainstorm` (#138). It talks with the user about the PRD before the first ticket, or
  before a large new part.
  - It reads the files first. Then it asks at most 4 questions in one round, each with a recommended answer. A small
    project gets at most two rounds before the approval. The options and the tools are defaults in the summary.
  - It agrees how to prove that the product works, the large design choices (with the design mode of the `architect`),
    the options of the loop, the quality tools and the first tickets. When there is no check harness, the first ticket
    builds it.
  - It writes nothing before the user approves one summary. The user can stop at any time and keep the agreed points.
  - Before setup, it writes only the spec and one entry in `docs/DECISIONS.md`. `setup` uses the entry, does not ask
    these questions again, and commits both files. After setup, it creates tickets, and the loop does the changes.
  - The entry keeps apart what the user decided and the defaults that the user accepted. The loop can change such a
    default for a good reason, and then says so.
  - It writes no product code and starts no implementer. The loop and `dark` mode never start it or wait for it. `setup`
    names it in one line when the spec is missing, unclear or large.
- The `architect` agent has a design mode (#136). It reads the PRD and proposes a design before the first ticket
  exists.
  - The proposal has the open questions with recommended answers, options for the large choices, the components
    as card headers, the proof that the product works, the growth, and what is left out on purpose. A small PRD
    gets a small design.
  - It needs no merges, no cards and no `architecture` block. The agent edits no files and opens no tickets.
  - The `dev-loop` skill uses it for a new project, for a large new part of the PRD, and when the user asks
    (section 7d). In `collaborative` and `grey` mode, the user agrees to the proposal before the loop creates
    code tickets. A `docs/` ticket keeps the proposal and waits for the answers. In `dark` mode, the loop uses the
    recommended answers, records them as critical decisions, and reports them when it stops.
  - The architect never adds a requirement. With `docs.prd`, an answer of the user that gives or changes a requirement
    changes the PRD first (#140).
  - The user can refuse the design. For a very small PRD, the loop can skip it, and tells the user. A question or
    a choice with a stop condition goes to the user in every mode.
  - After the agreement, a `docs/` ticket writes the decisions, and the design under `## Planned (not built yet)`
    in the Architecture doc. Without an Architecture doc, the design is in `docs/DECISIONS.md`. The ticket that
    adds the code of a component creates its card and removes that part from the planned section.
  - The `doc-auditor` and the `code-reviewer` know the planned section. `templates/CLAUDE.md` names it.
  - Review mode and its cadence do not change. A design run does not write the architect marker.
- The guard hook reads long commands faster, and it stops itself before the timeout of the hook (#158).
  - Before, some long commands took longer than the 20 seconds of the hook. Examples are a word of 100,000
    characters (such as base64 text) and 5000 here-documents without an end line. The time of these checks now
    grows with the length of the command, not with its square.
  - A check that takes more than 10 seconds now refuses the call. The message says how to write the command.
  - In identity mode, the guard refuses a command with more `eval` levels than it can read. Before, a
    `gh pr merge` after 1100 `eval` words passed.
  - The guard reads a set in a glob as bash does. It finds the name git in `g[^a]t`, `[!G]it` and
    `g[[:alpha:]]t`. Before, a path with such a glob passed.
  - Quotes do not change this. Thus a regular expression such as `'g[^a]t'` now also counts, and a command that is
    not plain (with `$(...)`, for example) is refused because of it. The message names the pattern. Expressions such
    as `'[^\t]*'` still pass, because they have no letter of git outside the negated set.
- The loop no longer stops for questions about safe steps, and the permission rules follow the mode (#170).
  - **Owner step:** after the update, and after each change of `factory`, run `permissions.sh --apply` again. Without
    it, the old rules stay. `doctor.sh` says when the rules and the mode do not fit.
  - `permissions.sh` now removes the ask rules that it wrote in an earlier version and that are no longer necessary.
    The dry run shows each one. Rules of the owner stay. But a rule with exactly the text of an old plugin rule goes,
    so read the dry run first.
  - The set has 22 ask rules in place of 27, and each starts with the exact command. The git guard already refuses
    what the removed rules asked about: pushes of tags, of the base branch and of deletions, `git -c`,
    `--upload-pack`, `rebase --exec` and a forced worktree removal. When the guard does not work (`"guard": false`, no
    `python3`, or a Python older than 3.9), those rules stay.
  - The guard refuses more pushes: a tag that the same line makes (`git tag 1.2.0 && git push origin 1.2.0`), and a
    remote ref under `refs/` that is not a branch (`refs/notes/...`, `refs/for/...`).
  - The guard runs with Python 3.9, the version of macOS. Before, it ended with an error there, and each git command
    passed. When `python3` cannot run the guard, the hook now refuses a Bash command that may run git.
  - A command that only writes text such as `git push origin main` does not ask.
  - `git tag -l`, `git tag --list`, `gh release list`, `gh release view` and `git merge --ff-only <remote>/<base>` are
    allowed. To make, change or delete a tag or a release still asks.
  - In `dark`, `cleanup.sh --apply` does not ask.
  - The new key `release.unattended` (default `false`) lets a project in `dark` make a tag or a release without a
    question. To change, replace or delete one still asks, and so does `gh release upload`.
  - When the owner removed all ask rules of the plugin, `permissions.sh` does not add them again, and says so.
  - The deny rules do not change.
- The git guard no longer stops with "cannot check this tool call (ValueError)" on text with `$'` and a `\x`, `\u`
  or `\U` without a digit after it (#153).
  - Such text passes in a here-document with a quoted end word, when no shell or unknown program reads it.
  - In all other places, the guard refuses it with a reason. It also refuses a `$'` with a later escape for a zero
    byte, such as `\0`. Bash can end the string there, so `gi$'\0x't` is git. Before, such commands passed. The
    full word `$'\0'` still passes, as in `read -d $'\0'`.
  - `docs/permissions.md` shows harmless commands that are refused, and the plain form to use.
  - The guard now checks the here-document of a git command that goes into a pipe. For example, it refuses
    `git commit -F - <<'E' | sed ...` when the message names git, because `sed` may run text. Run the commit
    without the pipe. A pipe to a program that only shows text, such as `tail`, passes.
  - The guard also finds the name git in `gi$'t'` and `gi$"t"`.
  - In identity mode, the role checks read `$"..."` as `"..."`. Before, `g$"h" pr merge` passed.
  - The message after an internal error now says how to write the command. A NUL character has its own message.
- Two gaps in the permission rules are closed (#135).
  - A new ask rule, `Bash(git fetch *:**)`, asks before a fetch that writes a local ref, such as
    `git fetch . feat/x:main`. The owner adds it to an existing project with `permissions.sh --apply`.
  - The git guard refuses `--output` also for `git blame` and `git range-diff`. It already refused it for
    `git diff`, `git log` and `git show`.
- Two runs of `cleanup.sh --apply` in the same second no longer share an archive (#164).
  - Before, one run could delete the worktree archive of the other run, or overwrite its branch bundle.
  - The names now contain the process number: `worktrees-<time>-<pid>/` and `branches-<time>-<pid>.bundle` in
    `~/.dev-loop/<repo>/archive/`. Archives with the old names stay, and you restore them as before.
  - The cleanup report has the same change: `cleanup-<time>-<pid>.tsv` in the logs directory. Before, one run
    could read its list of deletions from the report of the other run.
- The loop keeps the PRD up to date (#140). This applies only with `docs.prd`.
  - When the user gives, changes or drops a requirement, the PRD changes first, then the tickets. Section 1c of the
    `dev-loop` skill has the rule. The loop writes only what the user asked for.
  - In `collaborative` and `grey` mode, the user sees the exact text and agrees before it merges. In `dark` mode,
    the loop records the change as a critical decision and reports it.
  - A small change of one ticket is in the first commit of its branch. Other changes get their own `docs/` branch.
  - Each ticket has a `PRD:` line: its PRD section, or `none`. The loop adds it to older tickets before their work
    starts.
  - The `code-reviewer` compares a feature branch with that section. The `doc-auditor` reports features without a
    PRD section, and PRD sections that contradict Features.
  - Before the loop closes a ticket as not planned, it checks that the PRD holds the intent, or that the user
    dropped it.
  - With scenarios, the `scenario-writer` switches off the scenarios of a dropped requirement that no ticket builds,
    or of a ticket that closes as not planned. It renames the file to `<name>.md.off` and deletes nothing.
- `setup` checks for a linter and offers quality tools (#160).
  - The new page [`docs/quality-tools.md`](docs/quality-tools.md) has the tools for Python, JavaScript, TypeScript,
    Rust and Go: the commands, the place of each tool (`fast_check`, `checks` or periodic), when a tool is not worth
    its cost, and how to start with old findings.
  - When there is no linter, `setup` says so and proposes one. For a linter that exists, it shows the active rules
    and offers more. It never removes a rule, and it installs nothing before the user agrees.
  - All other tools are off by default. `setup` asks one question about them.
  - `doctor.sh` prints a note when `fast_check` is not set. The exit status does not change.
- The gate and the merge refuse a `gate_worktree` that is not the gate's own (#166).
  - Before, a wrong path could end an unfinished merge or rebase of a person. Now both scripts stop with exit 2
    before their first change. The message names the path and the cause.
  - They refuse the main worktree, a worktree on a branch that is not `train-*` or `replay-*`, and a worktree with
    unfinished work that the gate did not start.
  - After a kill in the middle of a replay, `merge-train.sh` can run again immediately. Before, the next run ended
    with a false replay conflict.
- The hooks of the repository do not run in the temporary worktree where the gate checks merge commits (#166).
  Before, a `post-checkout` hook that failed there ended the gate with exit 2, without the cause.

## 0.11.0 — 2026-12-22

- The gate does not lose a change that is only in a merge commit of a branch (#159).
  - The gate replays a branch without its merge commits. Before, a new file or a solved conflict in a merge
    commit could disappear from a green train.
  - Now the train stops with exit 3 and prints `TRAIN merge commit of <branch> has a change of its own: <commit>`.
    Rebase the branch, put the change in a normal commit, and publish the branch with `repush.sh`.
  - A merge that git can make again without help, such as a clean merge of the base, replays as before. So does a
    merge commit of `merge-train.sh`, which now records the hash of each one in `merge-commits.txt` in the state
    directory.
- The gate ends with exit 2 when git cannot check out a branch in the gate worktree (#159). Before, a file in the
  way could give a green train without the branch.
- Without `flock`, the heavy-job queue gives each slot to only one job (#163; not run on macOS).
  - Before, the lock was a directory that `mkdir` creates. The `mkdir` of uutils coreutils 0.10.0 can succeed
    for two processes at once. More jobs than `heavy.slots` could then run.
  - Now bash creates the lock file `slot<n>.d/pid`, and the system lets only one process create it.
  - A job that waits also gets the slot of a job that crashed. Before, only a new `heavy.sh` released it.
  - When `heavy.sh` cannot write its lock file (for example on a full disk), it stops with an error.
  - A process never removes the lock of another live process. With `flock`, the queue is as before.
- A stacked branch does not add a log entry twice (#152).
  - The rule applies with `merge.union_files`. The gate leaves out the commits that a branch shares with an
    earlier branch of the same train. It prints their number and hashes.
  - All other commits replay, also those of a lower branch that merged in an earlier train. When this makes a
    double entry, the train stops with exit 3 and names the file. Rebase the branch with `git rebase --onto`.
  - The gate prints `TRAIN double entry in <file>: <entry>` when it finds the double after the replay.
  - The gate prints a note when a branch replays no commits.
- A `grey` factory mode that asks, and a report of the critical decisions in `dark` mode (#154).
  - `"factory": "grey"` has the defaults of `dark` for scenarios. It asks the user before a critical decision,
    and only the work that depends on the answer waits. `cleanup.sh --apply` deletes closed and stale branches
    only with `--include`, as in `collaborative`.
  - Section 8b of the `dev-loop` skill has the one list of critical decisions.
  - The new script `decisions.sh` keeps the decisions and the waiting questions in
    `~/.dev-loop/<repo>/decisions.jsonl`. In `dark`, the loop reports them when it stops, gate changes first. An
    entry stays until the user has seen it.
  - The SessionStart hook shows what is not reported and what waits. Only the report at the stop marks a decision
    as reported. `status.sh` prints the numbers.
  - In `grey`, a looser architecture rule (a baseline entry or a card header) also needs the user's OK.
  - In `dark`, the gate records each branch of a green train that changes `.dev-loop.json`.
  - `doctor.sh` names the three modes when the value is unknown. Without `factory`, or with `collaborative`,
    nothing changes.
  - The permission rules of the loop include `decisions.sh`. After the update, the owner runs
    `permissions.sh --apply` again.
- The doctor says what to do outside a git repository (#129). The `MISSING a git repository` line now also
  gives the steps for a new project: create the repository and its GitHub remote, then run the `setup`
  skill. The fix table of the `doctor` skill has a row for this line. The exit status stays 1.
- The skills, the agent briefs and the docs no longer contradict each other (#139).
  - In a migration, the owner deletes the duplicate hook entries in `.claude/settings.json`.
  - When `docs` has at least one aspect, the loop creates tickets in small parts. Otherwise, it creates all of
    them at the start.
  - The feedback for a red scenario never names the scenario.
  - In dark mode, the loop deletes the branch of a dropped ticket without a question.
  - The go-dark step of `setup` shows the closed and stale branches first, because dark mode deletes them.
  - The user's OK for a looser gate rule applies in collaborative mode.
  - The `scenario-judge` can change data in the system under test and its fakes, and nowhere else.
  - The `merge` skill lists every "kept local" reason and exit 2.
  - The `gate` and `dev-loop` skills follow the new rules for stacked branches (#152).
- The docs say how to read a cleanup bundle without its report, and give a second cause of merge exit 8 (#142).
  The README says that nobody has tested macOS on a real Mac yet (#143).
- Short README, reference pages under `docs/` (#122, #123, #124, #125, #126, #127, #128, #130). The README and
  its new reference pages use Simplified Technical English.
  - The README keeps the overview. It has a new quick start, the project prerequisites, the spec and its
    location, the supported platforms and a complete Components table.
  - The reference is in `docs/configuration.md`, `docs/gate-and-merge.md`, `docs/permissions.md`,
    `docs/status.md`, `docs/schedule.md`, `docs/branch-lifecycle.md`, `docs/current-state-docs.md`,
    `docs/architecture.md`, `docs/scenarios.md` and `docs/identities.md`.
  - Commands for a terminal use `<plugin>`, the folder of the installed plugin. `${CLAUDE_PLUGIN_ROOT}` is
    empty in a terminal.
- The heavy-job queue no longer needs bash 4.1 (#137; not run on bash 3.2). `scripts/heavy.sh` opened its
  slot lock with `exec {fd}>`, which bash 3.2 (the stock macOS bash) does not know, so the queue could fail
  on macOS when `flock` was installed. The lock now uses the fixed descriptor 9. Slots, waiting and release
  are the same.
  Descriptor 9 is reserved: a command run through `heavy.sh` no longer inherits a descriptor 9 of its caller.
  Without `flock`, a lock directory that is not writable is now an error; before, `heavy.sh` waited forever.

## 0.10.0 — 2026-11-22

- Union merge keeps a heading both sides added once (#117).
  - The rule applies with `merge.union_files`, to a conflict hunk where both sides only added lines. Both
    sides must begin with the same Markdown heading line. A heading line starts with `#`. An example is the
    `## Unreleased` that two branches add after a release.
  - `scripts/union-merge.sh` then keeps that heading once. The entries of the base side come next, then the
    entries of the branch, with the blank lines of a normal changelog. Before, the heading appeared twice.
  - Insertions that begin with different lines are kept whole, as before.
  - Every other conflict still stops the train.
  - The `CHANGELOG.md` of this repository had two `## Unreleased` sections from that bug. They are one section
    again.
- Schedule windows and a daily overdue safety net (#114).
  - `schedule.windows` gives names to windows, such as `{"business": "Mon-Fri 09:30-16:00"}`. The days are
    `daily`, `Mon` to `Sun`, ranges and comma lists. A window with an end before its start runs past midnight.
    The times are in `schedule.timezone`.
  - A tagged item can be outside its window, or its window can fail to parse. In both cases `schedule.sh add`
    gives a warning on stderr, and `schedule.sh check` gives a warning under the item.
  - `doctor.sh` reports a malformed window. It gives a note for a tag that names no window.
  - `schedule.sh check --overdue` prints only the overdue items. It exits 1 when there are any, else 0.
  - `--issue` also opens an issue with the label `scheduled-due`, or updates the body of the one that is
    already open. It creates the label when the label is missing. It exits 2 when that filing fails. It does
    not touch GitHub at all when nothing is overdue.
  - The README documents a daily systemd user timer and a launchd agent that run the check. Nothing installs
    them.
  - Without `schedule.windows` and without the timer, nothing changes.
  - `tests/fake-gh` gains `issue create`, `issue edit`, `label create` and `issue list --label`.
- This repository adopts the engineering standard (#113).
  - `.claude/CLAUDE.md` carries the standard. Its words fit the bash scripts and the smoke and identity
    suites.
  - `tests/smoke.sh` drops its source-shape checks. These were greps of script source, and greps of skill,
    agent, README, CHANGELOG, decisions and template text.
  - This changes only the plugin's own suite. It does not affect projects that use the plugin.
- Engineering standard: pedantic about correctness, not form (#112).
  - `templates/CLAUDE.md` carries a new `## Engineering standard` section, with these rules:
    - Tests verify behaviour through public interfaces. They never read source files, comments, file layout or
      other tests.
    - Grep and file-check acceptance criteria are verified once at review and quoted. They are never pinned as
      permanent tests.
    - Every review finding states a failure scenario (input or state -> wrong outcome).
    - Severity is likelihood x impact: MUST-FIX, SHOULD-FIX or NIT. Only MUST-FIX blocks.
    - Test economy: use the minimum set that guards the likely regressions. Each test names the regression
      that it prevents.
    - Findings about tests, comments or docs alone go to the polish backlog once. A review of a polish-backlog
      ticket never creates another.
  - The `code-reviewer`, `implementer`, `test-engineer` and `architect` briefs follow the standard. The
    `dev-loop` skill also follows it (ticket writing, the implementer and reviewer prompts, the review loop).
  - The blocking rules of the reviewer stay blocking, each with the failure that it prevents. They are:
    - secrets and safety;
    - data;
    - the deeper safety checklist;
    - false docs and cards;
    - the gate's rules loosened without the user's OK.
  - The `VERDICT: APPROVE` and `VERDICT: CHANGES REQUIRED` lines are unchanged.
  - Setup adds the standard to a `CLAUDE.md` that it writes or completes. A plugin update never rewrites an
    existing `CLAUDE.md`.
  - For a project that is already on the loop, do these steps:
    1. Update the plugin.
    2. Merge the `## Engineering standard` section from `templates/CLAUDE.md` into the project's own
       `CLAUDE.md`. Qualify its "Test first" step the same way.
    3. Raise one cleanup ticket: "remove source-shape tests and redundant tests; keep or replace only those
       that guard real behaviour; report suite size and run time before/after".
- Durable schedule (#111).
  - `scripts/schedule.sh add|done|list|check` keeps time-bound loop work in `~/.dev-loop/<repo>/schedule.md`
    (`paths.sh schedule`). Each item has one line (`- YYYY-MM-DD HH:MM | #ticket | window | what to do`). The
    times are in `schedule.timezone`.
  - With `schedule` in `.dev-loop.json`:
    - A new SessionStart hook prints the overdue, due and upcoming items into the session.
    - `status.sh` shows them (`schedule` in `--json`).
    - `doctor.sh` gives a note for the overdue ones.
  - The `dev-loop` skill acts on due items at session start. When it schedules work, it adds a line, an
    in-session timer and a ticket comment.
  - Without the key, nothing changes.

## 0.9.0 — 2026-11-09

- Targeted refusal hints (#105).
  - For a bundled short flag, the hint of the guard names the flag letter. `pytest -vk -p` says
    `attach it, -k=...`. `pytest -vk` says `-vk needs a value for -k`.
  - A `go test` or `go vet` word that starts with `-` or `+` is refused as an option that is not on the safe
    list, not as an import path.
  - Only the texts change. The same commands are refused and the same commands pass.
- Guard fails closed on any exception (#96).
  - `hooks/guard-role.py` reads the hook event inside its error handler. The handler now catches every
    exception but `SystemExit`. Refusals and normal exits keep their code.
  - In a project with `.dev-loop.json`, an interrupt (`KeyboardInterrupt`) or another error refuses the call
    in two cases:
    - The event read so far names git or a targeted runner.
    - Nothing was read yet.
  - Stdin that cannot be read at all (closed, `<&-`) is refused there too. Before, it exited 1.
  - Without `.dev-loop.json`, the hook ends as before.
- Remote protection (#88).
  - `doctor.sh` reads the protection and rules of the base branch and the tag rulesets of a github.com remote.
    It only reads.
  - It uses `gh api` GETs, with lists at 100 a page. A watchdog stops each call after `DEV_LOOP_GH_TIMEOUT`
    seconds (default 10). After one timeout it makes no further call.
  - It prints one `ok` line when all these conditions are true:
    - The base branch requires a pull request (or is locked), and blocks force pushes and deletion.
    - Active tag rulesets on `v*` restrict creation, update and deletion.
    - The current gh login can bypass none of it.
  - Classic protection counts only when it includes administrators. A ruleset does not count when doctor
    cannot read its bypass.
  - Otherwise it prints a note. The note names what is missing and the owner step (the repository's rules
    settings page, or the `gh api` call).
  - In these cases it prints a note that it could not do the check, never `MISSING`:
    - There is no `gh`, or `gh` is not logged in.
    - GitHub refuses (403, 404), the answer is not JSON, or there is no answer.
    - The remote is elsewhere, or there is a `github.api_url` (GitHub Enterprise).
  - The Permission modes section of the README says why. The guard and the permission rules are tripwires. The
    protection of the remote is the boundary.
  - `tests/fake-gh` answers `gh api` from canned files.
- Ask-rule follow-ups (#91).
  - `dl_perm_rules` reads a permission list that is not an array (an object or a string) as no rules under jq
    too. With python3 it already did so. Thus doctor no longer gives notes for the values of an object `ask`
    list.
  - An ask rule that matches only `gate_setup`, `affected` or `format` has its own wording. The gate and the
    format hook run these commands outside the Bash tool. Thus the rule stops only an agent that runs the
    command itself through the Bash tool.
  - The DECISIONS entry of #84 names the characters of the short-word remark (letters, digits, `_`, `-`).
- Union logs (#95).
  - `merge.union_files` (off by default) lists the append-only logs that every branch adds to, as literal
    paths. An example is `["CHANGELOG.md", "docs/DECISIONS.md"]`.
  - The gate's stacking (`gate-train.sh`) and the merge replay (`merge-train.sh`) merge those files with the
    merge driver of the plugin, `scripts/union-merge.sh`.
  - What git merges without a conflict is git's own result, as without the option. The driver diffs with
    histogram, as git's own merge does. It needs git 2.43 or later. An older git makes the merge a conflict.
  - Only conflict hunks where both sides only added lines are kept whole. The lines of the base side come
    first, then the lines of the branch. No lines are merged inside them. This is unlike git's `merge=union`,
    which folds shared lines into one copy.
  - Anything else stops the train as today:
    - a hunk where a side changed or deleted existing lines (an amended entry next to a new one);
    - an add/add (both sides create the file);
    - a file with a line like a long conflict marker (32 or more `<`, `|`, `=` or `>`);
    - a driver that fails.
  - CRLF files keep their CRs.
  - Two branches that each add an entry gate together and merge in order, without a rebase or a `-vN` push. A
    base that gained an entry after the gate is a re-gate (exit 4), not a replay conflict.
  - `git -c` passes the driver and a temporary attributes file to that one rebase. The user's own global
    attributes follow in that file. No git config or `.gitattributes` is changed. A merge driver that the
    repository or the user set for a listed file wins.
  - A conflict in any other file stops the train as before. A conflict now names its files
    (`TRAIN conflict in: ...`, `MERGE conflict in: ...`).
  - Entries with spaces, wildcards or a backslash are skipped with a warning.
- Targeted commands (#72).
  - A new `.dev-loop.json` key `targeted` lists the command prefixes that implementers run while they work.
    Examples are `"go test ./"`, `"pytest tests/"`, `"make test"` and `"npm run lint"`. Thus targeted tests no
    longer prompt in auto mode.
  - Each entry must start with an accepted runner form: `go test`, `go vet`, `gofmt`, `pytest`,
    `python -m pytest`, `uv run pytest`, `npm test`, `npm run <script>`, `pnpm`/`yarn` `test` and
    `run <script>`, `cargo test`, `cargo fmt`, `make <target>`, `ruff check` or `ruff format`.
  - `permissions.sh` writes one `Bash(<prefix> *)` allow rule per accepted entry. It refuses the rest with the
    reason: a path as the program, an interpreter, a shell, `npx`, git, a bare `make` or `npm run`, an
    argument off the safe list, or shell metacharacters.
  - The role guard then checks the parsed arguments of every command of those runners. Each argument must be
    one of these:
    - a plain path, package or pattern inside the project;
    - a flag on the safe list of that runner (with its value).
  - The guard refuses anything else. It names the argument and says "ask the owner". Examples of refused text
    are:
    - `make --ev=...`, `go test -toolexec`, `pytest -p`, `npm test --script-shell`, `cargo test --config`,
      `VAR=value`, `@file` and a second make target;
    - a variable that is exported or set by a builtin in the same line;
    - `builtin`/`command`/`eval`/`exec`/`source` anywhere in the line;
    - `--` (except the test harness's own options after `cargo test --` and `go test -args`);
    - a flag value in its own word that starts with `-` or `+` (`pytest -k -p evil`);
    - a go import path instead of a relative package (`go test std`);
    - a path or `cd` outside the project, or a write outside it;
    - a line that is not plain.
  - `doctor.sh` gives a note for each refused entry. It also gives a note for each wildcard allow rule for a
    runner, an interpreter or a git subcommand with destructive options (`make *`, `go *`, `npm run *`,
    `npx *`, `python3 *`, `node *`, `uv run *`, `pytest *`, `bash *`, `git stash *`, ...).
  - The setup skill infers `targeted` per toolchain.
  - A targeted test still runs the project's own test code.
  - Without the key, nothing changes.
- Ask rules (#84).
  - `doctor.sh` gives a note for each ask rule that matches a command that the loop runs, or a command that
    `.dev-loop.json` configures (`fast_check`, `checks`, `affected`, `gate_setup`, `format`).
  - It reads the ask rules of the project's `.claude/settings.json` and `.claude/settings.local.json`, and of
    the user settings (only their `permissions.ask`).
  - Auto mode stops for confirmation on such a rule every time, and ask beats allow.
  - The note names the file, the rule, the command and the fix (make the rule narrower, e.g. only the paths
    that it guards). For a rule such as `Bash(*go * -o*)`, the note also says that it matches inside other
    words.
  - The ask rules of the template match nothing.
  - Doctor stays read only.
- Repush notes (#82).
  - `repush.sh` keeps a CRLF notes file CRLF. The Supersedes line and its blank line take CRLF when any line
    of the notes ends in CR. A CR-only line before the footer counts as blank.
  - Notes without a final newline still end without one, also notes that end in a bare CR. For notes that end
    in a NUL byte, no newline is added (BSD awk drops the NUL itself).
  - Besides the added Supersedes line, the blank lines before the footer become one, and blank lines after it
    are dropped. Every other byte is kept.
  - `tests/smoke.sh --section` already matched a section id before a title. A test now covers it.
- Work dir removal (#86).
  - `scripts/lib/workdirs.sh` refuses a work dir that has a relative path as its name.
  - The suites make a relative `TMPDIR` absolute (symlinks resolved) before `mktemp`. Thus their green dir is
    still removed.
  - With `TMPDIR=/`, nothing is ever removed. This is on purpose (the header of the file documents it).
  - Its `cd`s ignore an exported `CDPATH`. They take a `TMPDIR` such as `-x` as a dir name.
  - A suite must make a work dir (`dl_make_work_dir`) with an absolute path other than `/`. A suite that
    cannot do this stops at once (`cannot make a work dir`). It does not run with paths under `/`.
- Test work dirs (#80).
  - `tests/smoke.sh` and `tests/identity.sh` name their work dir on their first line
    (`started smoke (work dir PATH)`). The summary patterns `^(smoke|identity): ` do not match this form.
  - A green run removes its work dir at the end (the summary says `work dir removed`). A red run keeps it and
    names it, as before. `DEV_LOOP_KEEP_WORK=1` always keeps it.
  - Removal (`scripts/lib/workdirs.sh`) only touches the suite's own `mktemp -d` dir. All these conditions
    apply:
    - It is a real directory (not a symlink) that the user owns.
    - It is directly in `TMPDIR` on disk (no `.` or `..` in the path, symlinks resolved).
    - Its name is `dev-loop-smoke.XXXXXX` or `dev-loop-identity.XXXXXX`.
  - After the checks, `gate-train.sh` records work dirs in `gate-work-dirs.txt` in the state directory. It
    takes those that the logs of the stages that ran in this run name (`(work dir PATH)`). This includes a run
    that crashed or was stopped before its summary.
  - It keeps only the newest recorded work dir of each suite and removes the older ones under the same rule.
    It does not remove one when something in it changed in the last 10 minutes
    (`DEV_LOOP_WORK_DIR_SETTLE_MINUTES`). Dirs that those logs never named are left alone.
  - `doctor.sh` reports the free space (`df -P`) and the free inodes of TMPDIR, with the count of leftover
    test work dirs. It skips the inodes (`df -i`) where that command does not work. Under 10% free is a note.
    Under 2% is MISSING.
- Owner steps (#73).
  - The dry run of `permissions.sh` ends with the one command that the owner runs to apply it,
    `! <plugin>/scripts/permissions.sh --apply` (the absolute path of the plugin).
  - The setup and doctor skills show the owner that line and wait. They never edit `.claude/settings*.json`
    themselves (an agent may not change its own permissions).
  - `doctor.sh` reports a deny rule in the project's `.claude/settings.json` or `settings.local.json` that
    blocks a tag, a release or a tag push. It reports it as MISSING, with the fix: move it to `ask`.
  - The forms tested are:
    - `git tag v1.2.3` and `git tag -a|-s|-m`;
    - `gh release create v1.2.3`;
    - `git push <remote> v1.2.3|refs/tags/v1.2.3|tag v1.2.3|--tags|--follow-tags`;
    - `git push --tags [<remote>]` and `git push --follow-tags`.
  - `<remote>` is the configured remote, and also `origin` when it differs.
  - A deny that also blocks a loop command is reported once, as blocking the loop, in either settings file.
  - The printed apply line shell-quotes the path. The permission notes of doctor name that line.
  - For the setup skill, a push to another public repository that the project depends on is also an owner
    step.

- Smoke sections in order (#85, developer-facing).
  - A `# <n>. ` section header in `tests/smoke.sh` with a number below that of the previous section is now an
    error (two appended sections merged in the wrong order). It is not part of the section before it.
  - `--list`, `--section` and a full run print the header and its line, and exit 2 before they run anything.
  - `make lint` runs `tests/smoke.sh --list`. Thus the Stop hook and the gate catch the error.
  - The numbered list inside section 22 is indented (`#   1. `), so that it is not a header.
- Kept worktrees (#83).
  - `cleanup.sh` lists the worktrees of merged branches (ledger or merged PR) that `merge-train.sh` kept for
    their changes. It shows their modified and untracked files. Each is `remove` or `keep`, with the reason.
  - `--apply --include worktrees` does these steps for each `remove` one:
    1. It archives the worktree first, in a new `~/.dev-loop/<repo>/archive/worktrees-<time>/<branch>/`, and
       checks the archive. The files are `changes.patch` and `staged.patch` against `HEAD`, `untracked.tar`,
       and `manifest.txt` with a restore line.
    2. It checks that the worktree still matches the archive.
    3. It moves the worktree aside and checks again.
    4. It removes the worktree and deletes its branch at the merged tip.
  - These are always kept:
    - the main checkout and the gate worktree (real paths);
    - locked worktrees, and ones with submodules;
    - ones with per-worktree refs (`refs/worktree/*`, `refs/bisect/*`), or with another worktree inside;
    - ones with a merge, rebase, cherry-pick or revert in progress;
    - ones with assume-unchanged or skip-worktree files;
    - ones with ignored files that are not build output, or with an unreadable folder;
    - ones changed in the last 10 minutes (mtime or ctime; `DEV_LOOP_WORKTREE_SETTLE_MINUTES`).
  - The "kept local ... has changes" line of merge-train and the dev-loop and merge skills name that command.
    They no longer name `git worktree remove --force`.
- Skipped worktrees (#93).
  - `cleanup.sh` skips a worktree that does not match its listing. There are two causes. The worktree has
    another branch checked out, as when a path with a newline is cut and names another folder. Or its real
    path is not its top folder.
  - Such a worktree now gets a `note: skipped worktree <path> (<branch>): <reason>` line on stderr, in the dry
    run and with `--apply`. Before, it disappeared silently.
  - What is listed, kept and removed does not change.
- Stop gate (#74).
  - An untracked file blocks the stop only when its mtime is not older than the start of the session. The
    start is the first timestamp in the transcript of the session. Without it, the start is the first run of
    the hook in the session, kept as a marker in `dev-loop-sessions/` in the git directory.
  - Older untracked files (an owner's notes, a file of another session) are listed once per session as a note.
    They do not block.
  - Modified tracked files still block.
  - A hook input without a session id blocks on every untracked file, as before.
  - `stop_gate.require_clean_tree: false` still turns the tree check off.
- Script help (#75).
  - `-h` / `--help` as the first argument of any script under `scripts/` prints its usage (the `# Usage:`
    block of its header) and exits 0. It touches nothing. `gate-train.sh --help` no longer takes `--help` as a
    branch.
  - `gate-train.sh`, `merge-train.sh`, `repush.sh` and `open-pr.sh` refuse any other argument that starts with
    `-` (exit 2, with the usage). Before, they looked for a branch of that name.
- Worktrees dir (#70).
  - A new `.dev-loop.json` key `worktrees_dir` puts the implementer worktrees in `<dir>/<n>` and the gate in
    `<dir>/gate`. An explicit `gate_worktree` still wins. Without the key, nothing changes (`../<repo>-<n>`,
    `../<repo>-gate`).
  - `paths.sh worktree <n>` prints the worktree path in either layout. `paths.sh worktrees` prints the
    directory. The launch step of the dev-loop skill uses it.
  - `permissions.sh --apply` adds the absolute notes directory to `permissions.additionalDirectories` in
    `.claude/settings.local.json`. With the key, it also adds the worktrees dir (and a gate outside it). Thus
    auto mode and acceptEdits edit there without a prompt. It never adds the parent of the project.
  - `doctor.sh` reports an uncovered notes dir, worktrees dir or sibling loop worktrees as MISSING. It gives a
    note for old-layout worktrees (never moved).
  - The setup skill writes `"worktrees_dir": "../<repo>-worktrees"` for new projects.
- Review follow-ups (#76).
  - The stop gate clamps the session start to the current time. Thus a transcript with its first timestamp in
    the future no longer lets every untracked file through.
  - A bare `--` given to `gate-train.sh`, `merge-train.sh`, `repush.sh` or `open-pr.sh` is refused. The
    message says that branch names never start with `-`.
  - `repush.sh` puts its `Supersedes` line before the closing `Generated with` footer of the notes. Thus the
    PR body still ends with the footer.
  - `tests/smoke.sh --section <id or name>` (repeatable) runs the shared setup, that section and the earlier
    sections that it needs, in a new work dir. `--list` lists the sections.
  - The implementer and code-reviewer briefs point at such selectors instead of ad-hoc runners.
  - Smoke sections 11 and 20 write and remove `.claude/` files only by absolute paths in their throwaway
    projects.
- Git guard (#71).
  - The role guard hook now checks git commands in every project with `.dev-loop.json`, not only in those with
    scenarios or identities. `"guard": false` turns it off.
  - It fails closed. A Bash command that names git (any case, `GIT_*`, a glob that may match git) passes only
    as a plain command line. A plain command line has literal words joined by `&&`, `||`, `;`, `|` or
    newlines, plain redirections, and here-documents that expand nothing.
  - These are refused with "write it plainly": `$` and backtick expansions, braces, subshells, functions,
    compound commands, `alias`, `eval`, `sudo`, `xargs`, shells given a command string, `find -exec`,
    `rg --pre`, `man -H`, and git text handed to an unknown program.
  - On plain lines the guard does these things:
    - It follows `cd`, `pushd`, `popd`, `env -C` and `git -C`. A `cd` that may fail keeps the old directory in
      the check.
    - It skips assignments and wrappers (`env`, `nice`, `timeout`, `stdbuf`, `time`, `nohup`, `as-role.sh`,
      `heavy.sh`).
    - It expands bundled short flags. It resolves long-option prefixes for `fetch`, `pull`, `rebase`, `diff`,
      `log`, `show`, `worktree remove` and `push`.
  - It refuses the commands below with the reason and "ask the owner":
    - `-c`/`--config-env`, `--exec-path=`, `GIT_*`/`PATH`/`HOME` assignments and `git config` writes;
    - `submodule foreach`, `bisect run`, `filter-branch`, `--upload-pack` and `--receive-pack`;
    - `rebase --exec`/`-x`, and a rebase of the base branch;
    - `--output` and `worktree remove --force`;
    - a push that forces, deletes, tags (`tag <name>` included) or pushes everything (a glob refspec
      included);
    - a push that has more than 50 refspecs, or runs with `--git-dir`/`--work-tree`;
    - a push whose source or destination is the base branch (`git push -u <remote> HEAD` from a checkout of
      the base included).
  - Text checks run before any git process. Git is asked once per directory.
  - A crash of the guard on a command that names git refuses the command. A Bash hook event that the guard
    cannot read (truncated, not UTF-8) is also refused when its text names git.
  - A differential test (`tests/guard-diff.py`, in `make check`) holds the guard to bash's reading of a fixed
    corpus and of seeded random shell texts.
  - The identity and scenario checks split commands on newlines too. They refuse a command that names git and
    that they cannot parse.
  - Commit messages go in as `git commit -F - <<'EOF'` (the implementer and test-engineer briefs say so).
  - The README calls the guard a tripwire and lists its limits. The branch and tag protection of the remote is
    the boundary.
  - The setup skill has the owner run `! git worktree remove --force --force <path>`.
  - The `git rebase *` allow of the template becomes `git rebase --continue`, `--abort` and `--skip`.
    `permissions.sh` adds the exact `git rebase <remote>/<base>`. Any other rebase asks.

## 0.8.2 — 2026-11-08

- Status verdict (#67).
  - `status.sh` no longer trusts a stale `waiting` event. This applies to a wait that names branches
    (`waiting detail="gate feat/12-x"`). With the gate not running, the wait is over when one of these came
    after it (from the event log or the ledger):
    - a gate result of a train with one of the branches;
    - a merge of one of the branches.
  - The orchestrator line then says `the wait is over: ...`.
  - `working` now needs something in flight. These count as in flight:
    - a loop worktree with unmerged work;
    - an agent recorded with `agent-started` (or `watchdog-resumed`) and not yet `agent-reported`, merged (a
      `merged` event or the ledger) or ended.
  - A recent event on its own is `idle`.
  - A new `event.sh idle` event ends every agent in flight. It also leaves loop worktrees that are unchanged
    since then out of the verdict.
  - The dev-loop skill records `idle` at the end of a session or after a release. It records `agent-reported`
    when an agent reports.
  - `--json` adds `verdict.wait_ended` and `verdict.agents`. `stalled` is unchanged.

## 0.8.1 — 2026-11-08

- Marketplace pin (#64).
  - The README installs from a release tag (`/plugin marketplace add wentbackward/claude-dev-loop@v0.8.0`).
  - It explains the error that Claude Code gives when an `extraKnownMarketplaces` entry in the settings lists
    another source. The fix is to add the marketplace from the source of the entry, or to change the `ref` of
    the entry.
  - It explains how to move to a new release: change the `ref`, add from the new tag, then
    `claude plugin update dev-loop@claude-dev-loop`.
  - `doctor.sh` prints the marketplace source and pin that it finds in the user, managed and project settings.
    It also prints the marketplace that Claude Code configured and the installed version. It is read only and
    prints nothing else from those files.
  - An entry that does not match the configured marketplace is MISSING, with the exact
    `claude plugin marketplace add <source>`.
  - An entry that is not added yet is a note. A pin older than the installed plugin is also a note.
  - Without any entry, nothing new is printed.
  - `DEV_LOOP_CLAUDE_DIR` and `DEV_LOOP_MANAGED_SETTINGS` point `doctor.sh` at other files.

## 0.8.0 — 2026-11-07

- Merge without a force push (#57).
  - `merge-train.sh` no longer force-pushes the replayed branch.
  - A branch that already contains the base, with the gated tree, merges as it is.
  - A branch behind the base gets a merge commit with the gated tree. Its parents are the gated head and the
    base. It is pushed as a plain fast-forward of the branch. Thus the PR, its review thread and its number
    stay.
  - An origin that refuses non-fast-forward pushes (or a ruleset that forbids force pushes) merges green.
  - The squash of that head is the gated tree.
  - The train file keeps the gated head (a fifth field) once the branch moved. Thus a re-run after exit 9 or 7
    merges the head that is already pushed, without another push.
  - The merge commit is recorded before its push (a sixth field). Thus a run that stopped right after the push
    resumes too.
  - The ledger and the local-branch cleanup use the gated head.
  - Exit codes are unchanged. The advice of exit 9 now says how to confirm the merge commit.
- Stall watchdog (#56).
  - `stall_minutes` is a key of a gate check entry (and of `affected` and `scenarios`). It is off by default.
  - It runs that stage in its own process group. It stops the stage when its log has not grown for that many
    minutes. The stop is SIGTERM, then SIGKILL after the grace period, as `fail_fast` does.
  - It then prints `<name> stalled: no output for <n> min (log: ...)` and records `stage-ended` with
    `result: stalled`. The train is red. With `fail_fast`, the checks that are not started are skipped.
  - A stage with a log that grows is never stopped. A heavy stage queued in `heavy.sh` for a slot is not
    stalled (its clock starts with the slot).
  - A value that is not a positive whole number is off, with a warning.
  - `DEV_LOOP_STALL_UNIT_SECONDS` (default 60) makes the minute shorter for tests.
  - The `dev-loop` skill has a heartbeat (section 2a). While the orchestrator only waits, it records `waiting`
    with `event.sh`. It also schedules a fallback wake-up in `watchdog.wake_minutes` (default 25).
  - When it wakes, it runs `status.sh --json`. It waits again when something moved.
  - On `stalled` it first confirms (CPU of the processes of the stage, changes in the agent worktree). Then it
    stops a hung loop command (only the gate's own stage processes), or it resumes or replaces an agent per
    section 3a. It records what it did.
  - `"watchdog": false` turns the heartbeat off.
- Permissions (#54).
  - `scripts/permissions.sh` merges the rules that the loop needs into the settings of the project. It only
    adds. It is a dry run by default, and `--apply` writes.
  - `templates/settings.json` gains an allow list: the read-only git commands, `git fetch`, `git worktree`,
    `git rebase`, `git add`, `git commit`, and the `gh issue` and `gh pr` reads and writes that the loop uses.
  - It gains ask rules: `git tag`, `gh release`, tag, `refs/`, mirror, all and delete pushes, and
    `git worktree remove --force` or `-f`.
  - Its deny rules now catch force pushes, `gh repo delete` and `gh pr merge --admin` anywhere in a command,
    also after `git -C` or `git -c`.
  - The script adds these to `.claude/settings.json`:
    - the one exact push that the loop makes (`git push -u <remote> HEAD`; the implementer brief and the
      `dev-loop` skill now push in this form);
    - prompts for a push that names the base branch or deletes a loop branch;
    - one exact rule per `fast_check` and `checks` command.
  - The script adds the scripts of the plugin to `.claude/settings.local.json`, at the plugin path of this
    machine. The version is a wildcard. `heavy.sh` and `as-role.sh` are only for the loop's own uses. It adds
    that file to `.gitignore`.
  - `doctor.sh` reads the `permissions` of those two project files only:
    - A deny rule that blocks a loop command is `MISSING`.
    - A missing or stale allow list is a note.
    - Complete rules print nothing.
    - Without `.claude/settings.json`, it prints one note.
  - Step 4 of the setup skill is now "Permissions". The README has a "Permission modes" section.
- Never force-push (#53).
  - A branch rebased after it was pushed is published under a new name. The causes are a gate rebase conflict,
    a merge replay conflict, and a stacked branch whose lower branch merged.
  - The new `scripts/repush.sh [<branch>]` does this:
    - It picks the next free `<branch>-v2` (`-v3`, ...).
    - It pushes it with a plain `git push -u` (as the implementer in identity mode).
    - It switches the worktree to it.
    - It copies the notes file with a ``Supersedes `<branch>` at <sha>`` line. The line records the local and
      remote tips of the old branch.
    - It refuses a dirty worktree and the base branch.
    - It never deletes or moves the old branch.
  - `open-pr.sh` (also from `merge-train.sh`) closes the open PRs of the earlier versions that a `-vN` branch
    supersedes, with a comment that points to the new PR. An earlier version is one that a `Supersedes` line
    of its notes names, or one whose head it contains.
  - `cleanup.sh` has a new class, `superseded`. It is a branch whose later version merged (ledger or merged
    PR) and recorded its current tip. `--apply` deletes it like a merged one, archived first. Its notes move
    to `notes/merged/`.
  - Without a record, or after new commits, the branch is kept until the user deletes it by hand (`--include`
    does not touch it). A branch whose later version has not merged is never touched.
  - The dev-loop, gate and merge skills and the implementer brief say to re-push with the helper and never to
    force-push.
- Status (#55).
  - `scripts/status.sh` and the `/dev-loop:status` skill show what the loop does, without waking its session.
    They are read-only. They show:
    - the gate (pid alive, train, each running stage with its elapsed time, log and seconds since the log last
      grew);
    - the heavy slots in use and their holders;
    - each loop worktree (ticket, commit and notes age, pushed, ahead/behind);
    - the last merge;
    - the open tickets (`--no-gh` skips `gh`);
    - the last event of the orchestrator.
  - Then they show a verdict:
    - `idle`;
    - `working`;
    - `waiting on <what> (output <n>s ago)`;
    - `waiting on heavy slot (queued)`: the gate's own job waits for a heavy slot (`heavy.sh` records the pid
      of the gate as `gate_pid`);
    - `possibly stalled: no event or output for <n> min` (new key `watchdog.stall_minutes`, default 30; raise
      it for stages that print nothing for longer).
  - `--json` is for machines.
  - There is a new event log, `~/.dev-loop/<repo>/events.jsonl` (`paths.sh events`). `gate-train.sh`,
    `merge-train.sh` and `heavy.sh` append one JSON line per step. The orchestrator appends through the new
    `scripts/event.sh`.
  - The log is rotated at 1 MiB to `events.jsonl.1`. A failed write is ignored.
  - `permissions.sh` allows `status.sh` and `event.sh` with the other plugin scripts.
  - Nothing else changes without new config.
- Docs maintenance (#47; only with `docs` configured).
  - On the cadence of the doc audit, right after the audit, the orchestrator opens one `docs: maintenance`
    ticket.
  - The ticket comes from the docs notes of `doctor.sh` and the new maintenance list of the auditor. The list
    has planned rows to move or remove, journals over budget, finished specs, and at most one oversized doc to
    split per ticket.
  - The ticket is implemented, reviewed and gated like any ticket. It is skipped when it is empty.
  - Stale planned tickets are closed as not planned with a comment. In collaborative mode this is on the
    user's OK. In dark mode it is without asking.
  - The `doc-auditor` lists housekeeping in its report instead of opening a ticket for each. Real drift still
    gets one ticket each. The auditor stays read-only.
- Docs adoption (#46).
  - Without `docs`, `doctor.sh` prints one note,
    `current-state docs off: no docs check, no doc audit, no planned list; adopt them with the setup skill's step 3b`.
    It is a note, so `doctor: ready` is unchanged.
  - Setup step 3b gains a gradual adoption path for an existing project with large hand-written docs:
    - Start with Features only and an empty `map`.
    - Split a file that mixes built and planned.
    - Archive finished specs and compact the journal once (`docs-archive.sh`).
    - Add `map` rules one aspect at a time.
    - Leave oversized docs to docs maintenance tickets.
  - The planned-list rows follow CommonMark code fences. A backtick fence line inside a `~~~` block no longer
    ends it. This is the same rule as in `docs-check.sh`.
- The red line of the scenario stage (`scenarios red: <n> judged, <k> required unsatisfied, ...`) counts only
  the required scenarios that are not sealed (#40).
  - A sealed required failure is only in the `scenarios sealed` count. It still makes the train red.
  - The README and `docs/DECISIONS.md` note a limit. A daemon that `scenarios.run` starts in a session of its
    own (`setsid`) escapes the stop of the stage.
- Planned-list hygiene (#45).
  - With `docs.planned`, `doctor.sh` reads the ticket of each planned row with one `gh issue list` call. It
    gives a note for these rows:
    - rows whose ticket closed (move the row to Features, or remove it when not planned);
    - rows whose ticket does not exist;
    - rows with no ticket number.
  - A new key `docs.planned_max_days` (off by default) also gives a note for rows whose ticket is open longer
    than that with no loop branch.
  - These are notes only. Without `gh` access, one note says that the rows were not checked.
- Journal compaction and spec archiving (#44; only with `docs` configured).
  - `scripts/docs-archive.sh` is a dry run by default (`--apply` writes).
  - `journal [<file>] [--keep <lines>]` moves the oldest whole entries of a journal over `docs.max_lines`,
    verbatim, to a new `docs/archive/<NAME>-<first date>--<last date>.md`. The new key `docs.journals`
    (default `["docs/DECISIONS.md"]`) names the journals.
  - It keeps the preamble and a `## Standing decisions` section in place. It never edits an archive file. It
    writes nothing unless the live file with the archive put back equals the original byte for byte.
  - `spec <file>` moves a finished spec to `docs/archive/specs/` and leaves a one-line pointer
    (`--no-pointer`). It refuses a file that a docs aspect or `docs.prd` names (`--force`). It reports links
    to the file.
  - Moved text whose relative links would break is refused, and the link is named.
  - `doctor.sh` gives a note for a journal over `docs.max_lines`.
  - `templates/DECISIONS.md` has a `## Standing decisions` section.
  - A journal must be newest last (a newest-first one is refused). Its newest entry always stays.
- `docs-check.sh` follows CommonMark code fences (#44).
  - A backtick fence line inside a `~~~` block no longer ends it. A line indented 4 spaces is not a fence.
  - Its link helpers moved to `scripts/lib/docs.sh`, shared with `docs-archive.sh`.

## 0.7.0 — 2026-11-05

- The tool that reads NUL-separated file names (jq, python3 or bash) is chosen once per process tree (#27).
  - It is not chosen again in every pipeline and command substitution.
  - Without jq or python3, the line form (`dl_z_lines`) drops the same names with control characters as the
    JSON form (`dl_json_list_z`).
- The gate's config-change check (#25).
  - For a setup branch, the gate prints
    `first .dev-loop.json on <base>, not judged: the user reviews it (<branch>)`. Before, it said nothing. The
    reviewer reads such a first config with `deploy` or `format` commands line by line.
  - A key named `""` is compared too. A key that is not a plain name (a newline in it) is named as its JSON
    string.
  - Two different invalid files are flagged (raw text is compared when neither side parses).
  - jq and python3 agree that trailing garbage and concatenated documents are unparseable.
- A holdout scenario store (#30, part 1 of #2; off without `scenarios` in `.dev-loop.json`).
  - The keys are `scenarios.dir` (default `~/.dev-loop/<repo>/scenarios`), `run`, `pass`, `min_satisfaction`
    and `sealed`.
  - Each scenario is one Markdown file with front matter (`id`, `title`, `spec`, `tags`, `required`). There is
    an example in `templates/scenario.md`.
  - `scripts/lib/scenarios.sh` lists, reads and validates the files. `paths.sh scenarios` prints the store.
  - `doctor.sh` prints the store and the counts, and reports each invalid file.
- Scenario isolation (#31, part 2 of #2).
  - The rule applies with `scenarios` configured, identity mode or not. The role guard refuses calls by the
    `implementer`, `test-engineer` and `code-reviewer` agents that name a path inside `scenarios.dir`.
  - The calls are `Read`, `Grep`, `Glob`, `Edit`, `Write` and Bash. The path can be absolute, `~`, `$HOME`,
    relative, or through a symlink or a glob.
  - The main session, `scenario-judge` and `scenario-writer` are allowed.
  - This is best effort. The README explains the limits. It also explains that in identity mode the coding
    apps get no access to a scenarios repository.
  - `templates/settings.json` has no deny rule for the store (it would block the judge).
- A `scenario-writer` agent (#33, part 4 of #2).
  - With `scenarios` configured, the orchestrator runs it at ticket creation. It writes or updates scenarios
    in the store from the spec and the ticket, never from the code. It writes only inside the store.
  - The new section 1b of the `dev-loop` skill lists the new and changed scenarios in the issue (titles only).
    It sends a red scenario to the implementer as the missing behaviour only. It never puts the store path in
    an implementer, test-engineer or code-reviewer prompt.
  - The model key is `models.scenario-writer`. `doctor.sh` lists it in the models line when `scenarios` is on
    or the model is set.
- The scenario judge and the gate's scenario stage (#32, part 3 of #2; off without `scenarios`).
  - `gate-train.sh` runs `scripts/scenario-stage.sh` after the checks pass (or alongside them with
    `parallel`).
  - The stage starts `scenarios.run` and judges each scenario with `scenarios.judge`. The default judge is the
    new read-only `scenario-judge` agent on `models.scenario-judge`.
  - It rejudges a failure once. A judge run longer than `scenarios.judge_seconds` (default 600) is stopped and
    counts as invalid.
  - It is green only with every required scenario at `>= pass` and the mean at `>= min_satisfaction`.
  - A red train names each unsatisfied scenario with the judge's `missing` line only. The `scenarios.sealed`
    share is only counted.
  - With `affected`, only scenarios whose `spec` or `tags` match a changed path run, plus the required ones.
  - Results are recorded in `train-scenario-results.jsonl`.
  - `doctor.sh` lists `models.scenario-judge` (with `scenarios`, or when it is set). It reserves the check
    name `scenarios`.
  - `dl_scenario_sealed <file|id>` tells which scenarios are sealed. The `dev-loop` skill lists sealed
    scenarios on the issue only as a count.
- The factory preset (#34, the last part of #2): `"factory": "collaborative"` (the default) or `"dark"`.
  - Dark turns `scenarios` on by default. An explicit option wins. `"scenarios": false` or `null` now keeps
    scenarios off in every mode (before, any value turned them on).
  - A dark factory whose store has no valid required scenario is `MISSING factory dark` in `doctor.sh`. At the
    gate it is `TRAIN RED` (`scenarios red: factory dark needs ...`).
  - `doctor.sh` prints the mode and marks the scenarios setting `(preset)`, `(explicit)` or `(default)`. It
    reports any other mode.
  - The `dev-loop` skill keeps one list of stop conditions for both modes and a "Factory mode" section
    (section 8a).
  - The `setup` skill asks for the mode once and has a go-dark step (3d).
  - The role guard hook applies the same rule. Thus a dark factory hides the default store from the coding
    agents.
  - Without `factory`, nothing changes.

## 0.6.0 — 2026-11-05

- `gate-train.sh` and `merge-train.sh` merge the setup branch with the main checkout on the base (#8).
  - When the main checkout has no `.dev-loop.json` yet, they read it from the branch. For merge-train this is
    the first branch of the recorded train. They say where it came from.
- The branch-config fallback of #8 fetches the branch before it reads its config (#9).
  - A stale `<remote>/<branch>` is no longer read.
  - It stops with `the config of <ref> names remote <remote>, but <remote>/<branch> is missing` instead of
    `no config at`.
  - It names a local-only branch as `refs/heads/<branch>`.
- `doctor.sh` accepts the project instructions at `.claude/CLAUDE.md` as well as `CLAUDE.md`.
- Component cards and an architecture ratchet (off without `architecture.check` in `.dev-loop.json`):
  - The `architecture` config has these keys:
    - `cards` (default `docs/architecture/`);
    - `check`: the project's command that prints `<from> <to>` edges, paths or component names;
    - `baseline` (default `docs/architecture/baseline.txt`);
    - `budget` (default `max_lines` per component).
  - There is one component card per component (`templates/COMPONENT.md`): `component`, `layer`, `kind`
    (`component` or `composition-root`), `paths`, `depends_on`, `max_lines`.
  - `scripts/arch-check.sh <ref>` prints upward and undeclared dependencies, cycles and components over budget
    as stable lines. Each is new, known or fixed against the baseline. Files in no component are notes.
    `--baseline` writes the sorted baseline.
  - `gate-train.sh` runs it on the train's top after `gate_setup` and before the checks. It names the branch
    that brings a new violation and ends `TRAIN RED`. A branch that adds baseline entries needs a reason under
    `## Architecture` in its notes.
  - `doctor.sh` prints the component map with sizes against budgets and reports broken cards. It gives notes
    for files in no component and for the baseline size.
  - The setup, dev-loop, gate and doctor skills and the implementer and reviewer agents carry the rules.
- The architecture ratchet can't be loosened quietly (#17).
  - A branch needs a reason under `## Architecture` when its card header edits make violations disappear
    (`depends_on`, `max_lines`, `layer`, `paths`, a composition root). Baseline growth has the same rule.
    `arch-check.sh --loosened <from> <ref>` lists what the edits hide.
  - A change to `architecture` in the `.dev-loop.json` of a branch needs a reason too.
  - A branch that fixes a baseline entry that occurred at the base must remove the entry, else the gate is
    red.
  - Placeholders (`none`, `n/a`, `TODO`, `-`, also as `none (...)`) are not reasons.
  - Two cards with the same `paths` glob are a broken card.
- The gate's own rules need a reason (#22).
  - A branch that changes its `.dev-loop.json` in any key but `architecture` needs a reason under `## Config`
    in its notes. `architecture` keeps its `## Architecture` rule.
  - Without the reason, the gate names the branch and the changed keys and ends `TRAIN RED` right after
    stacking.
  - The first `.dev-loop.json` on a base (setup) is not judged.
  - The file (and `architecture`) compares as JSON with sorted keys. Thus a reformatting is no change.
  - The placeholder filter also stops filler and repeats (`none yet`, `not needed for now`, `nope`,
    `no reason`, `none none`, `-- none`). It accepts a placeholder word, a comma and three more words
    (`No, the check was redundant`).
  - The reviewer reads every `## Architecture` and `## Config` reason. In collaborative mode, loosening the
    gate's rules needs the user's OK.
- Current-state docs, kept true by every merge (off without `docs` in `.dev-loop.json`):
  - The `docs` config has `aspects` (name to a file or folder), `planned`, `map` rules
    `{"paths": [globs], "docs": [aspects]}` (`*` also matches `/`) and `max_lines` (default 1000).
  - `scripts/docs-check.sh <from> <to> [<notes file>]` is red in two cases:
    - Mapped code changed, but none of its docs changed, and the `## Docs` section of the notes has no
      `none: <reason>`.
    - A changed Markdown file has a broken relative link.
  - `gate-train.sh` runs it per branch, on the branch's own commits, right after stacking. It ends `TRAIN RED`
    and names the branch, before `gate_setup` and the checks.
  - `doctor.sh` prints the docs config and reports missing aspect paths. It gives notes for files over
    `max_lines` and for map rules that match no tracked file.
  - The implementer writes a required `## Docs` notes section. The reviewer makes a false or missing doc
    change a must fix.
  - The dev-loop and setup skills and the templates carry the rules. The templates are
    `templates/FEATURES.md`, the "Documentation" section of `templates/CLAUDE.md`, and an empty `docs` block
    in `templates/dev-loop.json`.
- `merge-train.sh` removes merged worktrees that hold self-ignoring caches (#11).
  - Examples are `.ruff_cache` and `.pytest_cache` with their own `.gitignore`.
  - A file inside a cache or dependency folder (`merge.rebuildable_caches`) counts as build output unless it
    is a secret or data file. Output folders (`build`, `out`) still count only as a whole.
  - Secret and data names match in any case. They include `*.pfx`, `id_rsa*`, `id_ed25519*`, `id_ecdsa*`,
    `id_dsa*`, `credentials*`, `secrets*` and `*.sqlite-*`.
- `merge-train.sh` no longer keeps a merged worktree for vendored files named like secrets (#15).
  - Examples are `node_modules/pkg/credentials.js` and `.venv/lib/.../secrets.py`.
  - Inside a dependency or cache folder (`merge.rebuildable_caches`), the scan looks for the strong patterns
    only: `.env`, `.env.*`, `*.env`, `*.pem`, `*.key`, `*.p12`, `*.pfx`, `*.sqlite`, `*.sqlite3`, `*.sqlite-*`
    and `*.db`. Thus `node_modules/.env` still keeps its worktree.
  - The broad names (`credentials*`, `secrets*`, `id_*`) still count for an entry that git lists one by one.
    They also count inside output folders (`build/credentials.json`).
- The slice loop and a doc-auditor (off without `docs` in `.dev-loop.json`) (#21):
  - `docs.prd` names the PRD or spec files (a path or a list). `docs.audit_every` is the doc-audit cadence in
    merges (default 10).
  - `doctor.sh` prints the PRD files (MISSING when one is absent) and the merges since the last audit. It
    counts them from the merge ledger and the audit marker (`paths.sh doc-audit`,
    `~/.dev-loop/<repo>/doc-audit.txt`). It gives the note `doc audit due` at the cadence.
  - The `dev-loop` skill keeps the gap between the PRD and Features in the planned list and slices it as it
    goes. The rules are:
    - Each ticket has one component and one implementer's context.
    - For a feature, the Features change comes first.
    - Each ticket has `Docs:` and `Components:` lines.
    - The planned entry moves to Features as the ticket merges.
  - The skill runs the doc audit on cadence and before a release. Before a release, it also checks the planned
    list and Features against the merged tickets.
  - A read-only `doc-auditor` agent compares the current-state docs and component cards with the code and the
    running system. It opens one ticket per drift. `models.doc-auditor` sets its model (doctor checks it). The
    role guard lets it act as the tester.
- Merge evidence and an `architect` agent that reads it (#19):
  - Each merge-ledger line also records these fields. Older lines stay valid.
    - the `files` that the merge changed;
    - their `components` through the cards (empty without `architecture`);
    - the `lines` added and deleted;
    - the `review_rounds`: a `Review rounds: <n>` line in the notes file, else one plus a `## Review fixes`
      heading per round;
    - the `ticket`.
  - `scripts/arch-evidence.sh [--since <n> | <time>]` is deterministic and read-only. It prints a summary
    table, then one stable line per finding. It exits 1 when a signal is over its threshold.
  - The findings are for size (budget, growth), scatter, co-change, hotspots, cycle size, misplaced shared
    code, fan-out outside composition roots, loop friction (review rounds, reopened tickets) and run time vs
    code.
  - The thresholds are `architecture.cadence` (20), `scatter` (3), `growth` (500), `co_change` (75),
    `co_change_min` (3), `hotspot` (5), `cycle` (3), `fan_out` (5) and `review_rounds` (3).
  - Cards may mark run-time components with `kind: service`, `job` or `store`.
  - A read-only `architect` agent (`models.architect`) proposes refactoring tickets and extraction-ladder
    steps. The last step (a separate repository or service) needs the user's go in every mode.
  - The `dev-loop` skill runs the evidence at the start of a session and every `architecture.cadence` merges.
    It starts the architect on a signal or the cadence. `paths.sh architect` names its marker.
  - `doctor.sh` prints the merges since its last run and the signals over their thresholds. It checks the
    model and the thresholds.
  - The role guard lets the architect act as the tester.

## 0.5.0 — 2026-11-05

- Branch lifecycle: branches are short-lived and the plugin removes what it made.
  - `merge-train.sh` records every merge in a ledger (`~/.dev-loop/<repo>/merged.jsonl`). It deletes the local
    branch after the merge (`merge.delete_local`). It removes the worktree of the branch first when that is
    clean.
  - `merge-train.sh` moves the notes file to `notes/merged/`. It deletes the train's `train-*` refs once the
    whole train merged. It names any branch that it kept, and why.
  - `gate-train.sh` deletes the `train-*` refs of earlier trains (red ones, and branches no longer in a
    train). It keeps a green train that still waits to merge. It records the train that it builds.
  - `cleanup.sh` classifies every local and remote branch (merged, helper, closed, stale, keep) from the
    ledger, the PR list and the issues. A replayed copy with the same changes counts as merged. `cleanup.sh`
    has these rules:
    - It is a dry run unless `--apply`.
    - It saves the deleted tips to a bundle and checks it before it deletes.
    - It deletes only at the classified tip.
    - It never deletes a remote branch outside the loop (`github.feature_patterns`).
    - Closed and stale branches need `--include` unless `"factory": "dark"`.
    - It removes merged notes and old gate logs and reports after `cleanup.keep_days`. It removes nothing else
      in the logs directory.
  - `doctor.sh` gives notes for leftover train/replay refs, for merged branches that are still local, and for
    more than 200 local branches.

## 0.4.0 — 2026-11-05

- Gate options, all off by default (the gate behaves exactly as before without them):
  - `affected`: a check entry (or plain command) that runs first, after `gate_setup`. `DL_CHANGED_FILES` names
    a file that lists the paths that the train changes against the base. The file is `train-changed-files.txt`
    in the logs directory, kept until the next train. Without `affected`, the list is not made.
  - `parallel`: the checks run at the same time. Each runs in its own process group, and heavy ones run in
    their own `heavy.sh` slot. Result lines print in config order.
  - `fail_fast`: after the first failure, the remaining checks are skipped and running ones are stopped. The
    stop is SIGTERM to the process group, then SIGKILL after `DEV_LOOP_STOP_GRACE_SECONDS` (default 10). They
    print as `<name> skipped` or `<name> stopped (log: ...)`. A check that had already ended with 0 keeps its
    `rc=0`.
  - In parallel mode, a SIGTERM, SIGINT or SIGHUP to the gate stops the running checks the same way and ends
    `TRAIN RED`. Without `setsid` (macOS), the process groups are made with `perl`.
  - `doctor.sh` validates `parallel`, `fail_fast` and `affected`, and prints them. It rejects duplicate check
    names and a check named `affected` (each name is a log file).
- `heavy.sh`: the command no longer inherits the slot lock.
  - Thus a server that outlives a killed heavy command no longer keeps the slot.
  - SIGTERM, SIGINT and SIGHUP release the slot once the command has ended.

## 0.3.0 — 2026-11-02

- `doctor` skill: `/dev-loop:doctor` runs `doctor.sh` in any project and explains the fix for each problem.

## 0.2.0 — 2026-10-31

- `models` in `.dev-loop.json`: the model per agent (e.g. `sonnet` for the code-reviewer, `haiku` for the
  verifier). The orchestrator passes it on every agent launch. `doctor.sh` prints and validates it.
- Agent lifetimes in the `dev-loop` skill.
  - An implementer serves exactly one ticket. A fresh one replaces it after 3 review rounds or a context
    compaction.
  - Every review round, test-engineer task and verifier task gets a fresh agent.
- Migrating a hand-built loop.
  - The `setup` skill finds the leftovers: project agents that shadow the plugin's, duplicate hooks, private
    gate scripts, old workflow sections, memories and stale worktrees.
  - It moves the project specifics into `CLAUDE.md` and `.dev-loop.json`. It archives the rest with the user's
    OK.
  - `doctor.sh` reports shadowing agents as a problem. It gives notes for duplicate hooks and agent worktrees.

## 0.1.0 — 2026-10-19

First release.

- Skills: `dev-loop` (the orchestrator workflow with implementer and reviewer prompt templates), `setup`
  (bootstrap a project), `gate` and `merge`.
- Agents: `implementer`, `code-reviewer`, `test-engineer`, `verifier`.
- Hooks: format-on-edit (PostToolUse), stop gate with a 5-block loop guard (Stop), role guard for identity
  mode (PreToolUse). All are no-ops without `.dev-loop.json`.
- Scripts:
  - `heavy.sh` (machine-wide heavy-job queue with slots, memory cap, per-slot ports and stale temp cleanup);
  - `gate-train.sh` (one full check run per train of ready branches);
  - `merge-train.sh` (ordered squash merges verified against the gated trees);
  - `open-pr.sh`, `paths.sh` and `doctor.sh`.
- Optional identity mode: `as-role.sh`, GitHub App and machine-user identities, `github-protect.sh` (rulesets,
  dry run by default), `setup-identities.sh` (GitHub App manifest flow), app manifests per role.
- Templates: `CLAUDE.md`, `DECISIONS.md`, `dev-loop.json`, `settings.json` deny rules.
- Tests: `tests/smoke.sh` and `tests/identity.sh` on throwaway repositories, with no network.
