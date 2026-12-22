# dev-loop: an autonomous multi-agent development loop for Claude Code

`dev-loop` is a Claude Code plugin. It runs a project as a small, disciplined team does.

- The main session is the **orchestrator**. It divides the spec into tickets (GitHub issues).
- An **implementer** agent does each ticket. It writes the tests first, in its own git worktree (a second
  working folder of the same repository).
- An independent **code-reviewer** agent examines each branch until it approves the branch.
- The **gate** runs the full checks one time on a batch of approved branches. This batch is a **train**.
- The orchestrator merges the branches in order, with one squash merge (one commit) for each ticket.
- Then it runs the merged work and verifies the result.

The rules come from months of work on real projects:

- The reviewer is independent of the implementer.
- The loop never merges a red gate (a gate with a failed check).
- The full test suite runs one time for each batch, not one time for each branch.
- Heavy jobs wait in a queue, so that the machine does not run out of memory.
- When the spec does not give an answer, the loop makes a decision and writes it in a log.
- The user gets the results in plain language.

## Contents

- [Quick start](#quick-start)
- [Install](#install)
- [Project prerequisites](#project-prerequisites)
- [The spec](#the-spec)
- [Set up a project](#set-up-a-project)
- [The loop](#the-loop)
- [Components](#components)
- [Reference](#reference)
- [Safety notes](#safety-notes)
- [Developing the plugin](#developing-the-plugin)

## Quick start

Do these steps in this sequence. Each step links to its details.

1. [Install](#install) the tools and the plugin.
2. Make sure that the project has a git repository, a GitHub remote and a first commit. See
   [Project prerequisites](#project-prerequisites).
3. Write [the spec](#the-spec), if you can: setup looks for it. If you have only an idea, or the spec is unclear or
   large, start Claude Code in the project and run `/dev-loop:brainstorm`. This is optional.
4. Start Claude Code in the project. Run `/dev-loop:setup` and answer its questions.
5. Apply the permission rules. This is your step, because an agent must not change its own permissions. Setup
   shows you the exact line. Type it at the Claude Code prompt, with the `!`:

   ```text
   ! <plugin>/scripts/permissions.sh --apply
   ```

   `<plugin>` is the folder of the installed plugin. See [The plugin path](#the-plugin-path).
6. Run `/dev-loop:doctor`. Correct each `MISSING` line until the last line is `doctor: ready`.
7. Make sure that the spec is complete.
8. Run `/dev-loop:dev-loop`. The loop makes the tickets and starts the work.

## Install

### Platforms

| Platform | Support |
|----------|---------|
| Linux | Supported. |
| macOS | Supported, with the differences below. Nobody has tested it on a real Mac yet. [#143](https://github.com/wentbackward/claude-dev-loop/issues/143) asks for help with that test. |
| Windows | Native Windows is not supported. The plugin needs `bash` and Unix tools. |
| WSL (Linux on Windows) | Not tested. No test in this repository covers it. The Linux requirements apply there. |

On macOS:

- There is no systemd. Thus `heavy.memory_max` (the memory cap for heavy jobs) has no effect. `heavy.sh`
  prints a warning and runs the command without the cap.
- When `flock` (a file lock tool) is not installed, `heavy.sh` uses lock files that bash creates.
  The queue operates in the same way.
- When `setsid` is not installed, the scripts use `perl` to put a check in its own process group.
- The optional daily timer uses `launchd`, not systemd. See
  [the daily timer](docs/schedule.md#daily-overdue-safety-net).

### Requirements

You must have:

- `git` 2.31 or later. The option `merge.union_files` needs git 2.43 or later.
- `gh` (the GitHub command line tool), logged in to GitHub.
- `bash`.
- `jq` or `python3`, to read JSON. Install `python3` in all cases: without it, the role guard hook does
  nothing.

These tools are optional:

- `flock`, for the locks of the heavy-job queue.
- A systemd user session (`systemd-run --user`), for the memory cap of the queue.
- `openssl` and `curl`, for identity mode (`setup-identities.sh`, and `as-role.sh` with GitHub Apps).

### Install the plugin

Pin the marketplace to a release tag. The latest tag is `v0.11.0`. In Claude Code, run:

```text
/plugin marketplace add wentbackward/claude-dev-loop@v0.11.0
/plugin install dev-loop@claude-dev-loop
```

From a terminal, run:

```bash
claude plugin marketplace add wentbackward/claude-dev-loop@v0.11.0
claude plugin install dev-loop@claude-dev-loop
```

To enable the plugin for one project only, add `--scope project` to the `install` command.

### The plugin path

In this README and in `docs/`, `<plugin>` is the folder of the installed plugin:

```text
~/.claude/plugins/cache/claude-dev-loop/dev-loop/<version>
```

To find `<version>`, run `claude plugin list`. Replace `<plugin>` with the full path in each command. The
version is part of the path, so the path changes after a plugin update.

`${CLAUDE_PLUGIN_ROOT}` is the same folder, but Claude Code sets it only inside hooks and skills. It is empty
in your terminal, so do not use it there.

Run the plugin commands from a folder inside the project.

### Settings that already name the marketplace

The user, managed or project settings can already declare the marketplace in `extraKnownMarketplaces`.
Settings from another machine are an example. Claude Code then accepts `marketplace add` only from the same
source as that entry, with the same `ref`. A different source fails with this message:

```text
Error: Cannot add marketplace "claude-dev-loop": its source doesn't match its extraKnownMarketplaces entry in user or managed settings; add it from the source that entry lists, or change the entry.
```

To correct this, do one of these steps:

- Add the marketplace from the source in the entry. For example, an entry has
  `"repo": "wentbackward/claude-dev-loop"` and `"ref": "v0.11.0"`. Run
  `claude plugin marketplace add wentbackward/claude-dev-loop@v0.11.0`.
- Change the `"ref"` in the entry first. Then add the marketplace from that ref.

`/dev-loop:doctor` prints the entries that it finds. When an entry does not match the configured marketplace,
it also prints the exact command.

### Move to a new release

1. If a settings entry names the marketplace, change its `"ref"` to the new tag.
2. Run `claude plugin marketplace add wentbackward/claude-dev-loop@<new tag>`.
3. Run `claude plugin update dev-loop@claude-dev-loop`.

## Project prerequisites

The project must have:

- **A git repository.** The scripts run inside it.
- **A GitHub remote with issues enabled.** Tickets are GitHub issues, and merges are pull requests (PRs). The
  default remote name is `origin`.
- **A base branch on the remote, with at least one commit.** The base branch is the branch that all work
  merges into. Its default name is `main`. The gate makes its worktree from `<remote>/<base>`, so an empty
  repository is not sufficient.

For a new project, run these commands in the project folder:

```bash
git init -b main
git commit --allow-empty -m "chore: first commit"
gh repo create <name> --private --source=. --remote=origin --push
```

For an existing repository, make sure that issues are on:

```bash
gh repo edit --enable-issues
```

**Without a repository or a remote:** do not start setup yet. Setup reads the repository and the remote first,
but it does not create them. It has no step for a folder without them.

- Without a repository, `doctor.sh` prints `MISSING a git repository (run inside the project)`. The exit
  status is 1.
- Without a remote, `doctor.sh` prints `MISSING git remote origin` after the project has a `.dev-loop.json`.
  The loop cannot push branches, open PRs or run the gate.

## The spec

The loop needs a spec: a document that says what to build. The orchestrator makes the tickets from it.

Put the spec in one of the locations that setup finds:

- `docs/*SPEC*.md`, for example `docs/SPEC.md`
- `SPEC.md`
- `docs/spec/`
- a design document that the README of your project links

If setup finds no spec, it asks you for the location. Setup writes the location in `CLAUDE.md`, and the loop
reads it from there.

No script checks the format of the spec. Include at least these items:

- **The goal:** what the software does, and for whom.
- **The work items:** for each item, the acceptance criteria and its dependencies on other items. Write each
  criterion as a behaviour that a user can see.
- **The limits:** the technology, the external services, and what is out of scope.
- **The definition of done:** how you know that the project is complete.

A short example:

```markdown
# Spec: expense tracker

Goal: one person records expenses in the terminal and sees the total for each month.

## Work items
1. Add an expense. `expense add 12.50 food` stores the expense and prints its number.
   A negative amount prints an error, and nothing is stored.
2. Monthly total (depends on 1). `expense total 2026-01` prints the sum for that month.
   A month without expenses prints `0.00`.

## Limits
Python 3.12, one local file for the data, no network. Budgets are out of scope.

## Definition of done
Both items are merged, and the commands operate on a new machine.
```

**To prepare the spec with Claude**, run `/dev-loop:brainstorm`. It is optional. You can use it before setup, or
later for a large new part.

- It reads the files first. Then it asks only a few questions, each with a recommended answer.
- It agrees with you how to prove that the product works, the large design choices, the options of the loop, the
  quality tools and the first tickets.
- It writes nothing before you approve one summary. You can stop at any time and keep the agreed points.
- Before setup, it writes only the spec and `docs/DECISIONS.md`. Setup then uses your answers and does not ask again.
  After setup, it makes tickets, and the loop does the changes through its normal gate.

**The spec and `docs.prd`:** `docs.prd` is an optional key in `.dev-loop.json`. It names the spec files again,
for the optional [current-state docs](docs/current-state-docs.md). A PRD (product requirements document) is a
spec for this purpose. Without `docs.prd`, the loop uses the spec that `CLAUDE.md` names. With it, the loop
[updates the PRD first](docs/current-state-docs.md#when-a-requirement-changes) when you give, change or drop a
requirement.

When `docs` has at least one aspect, the loop compares the spec with the list of built features. It then makes
tickets for the next part of the difference. Without an aspect, it makes all the tickets of the spec at the
start.

For a new project or a large new part of the spec, the `architect` agent first
[proposes a design](docs/architecture.md#design-before-the-first-ticket). In `dark` mode, the loop uses the
recommended answers. In the other modes, it shows you the proposal and its questions before it makes code tickets.
You can also refuse the design. For a very small spec, the loop can skip this step, and tells you.

## Set up a project

In the project, run `/dev-loop:setup`, or ask Claude to run the **setup** skill. Setup examines the repository
first: the language, the tools, the Makefile, the CI and the spec. Then it asks only for what it did not find.
If there is no linter, setup proposes one. It also offers other [quality tools](docs/quality-tools.md), for
example coverage. It installs nothing before you agree.

Setup writes:

- **`CLAUDE.md`**, from the template. It contains the operating mode, the stop conditions, the workflow, the
  engineering standard, and the engineering, test and safety rules. The engineering standard is strict about
  correctness and evidence, not about form.
- **`docs/DECISIONS.md`**, the log of decisions (date, decision, reason, alternatives).
- **`.dev-loop.json`**, the project configuration. See [Configuration](#configuration).
- **Makefile targets** that are missing: `fmt`, `fmt-check`, `lint`, `typecheck`, `test`, `cov`, `check`,
  `e2e`.

Setup does not write the **permission rules**. It shows you the missing rules and one command. You, the owner,
apply them with `permissions.sh --apply`. The rules go into `.claude/settings.json` and
`.claude/settings.local.json`:

- The commands that the loop runs are allowed.
- Releases and tags ask for your approval. With `release.unattended` in `dark` mode, only to change or delete one asks.
- Force pushes, `sudo`, `.env` files and role credentials are denied.

See [Permission modes](#permission-modes).

Setup commits its files on a branch, and the loop merges that branch.

If the project already has a `CLAUDE.md`, setup adds only the missing sections and keeps your text. A plugin
update never changes `CLAUDE.md`. If you set up the project before the engineering standard existed, copy the
standard from `templates/CLAUDE.md` manually.

**Doctor.** `/dev-loop:doctor` checks the machine and the project. From a terminal, run
`<plugin>/scripts/doctor.sh`. It prints:

- the prerequisites, and each problem as a `MISSING` line;
- the paths that the scripts use;
- the marketplace source and pin of the plugin in the user, managed and project settings. It only reads these
  files, and it prints only those entries.

`DEV_LOOP_CLAUDE_DIR` (default `CLAUDE_CONFIG_DIR`, else `~/.claude`) and `DEV_LOOP_MANAGED_SETTINGS` give
doctor other locations for the settings files.

## The loop

To start the loop, run `/dev-loop:dev-loop`, or say "work through the open tickets".

1. **Tickets.** The orchestrator makes one GitHub issue for each work item, with acceptance criteria and
   dependencies. The criteria describe behaviour. A criterion that is a file check or a `grep` is verified one
   time, at review. It never becomes a permanent test. When
   [current-state docs](docs/current-state-docs.md) are on (at least one aspect), it makes the tickets in small
   parts. Otherwise, it makes all the tickets of the spec at the start.
2. **Implementers.** A maximum of 3 implementers work at the same time. Each one has one ticket and one
   worktree (branch `feat/<n>-<slug>`). It writes the failing tests, then the code. It runs only the
   targeted tests and the fast check (format and lint, which take seconds). It pushes the branch and writes a
   [notes file](docs/gate-and-merge.md#the-notes-file) for the PR. It never opens or merges a PR.
3. **Review.** The `code-reviewer` examines each branch. It gives each finding a severity: MUST-FIX,
   SHOULD-FIX or NIT. The implementer corrects each MUST-FIX finding. The review repeats until
   `VERDICT: APPROVE`. See [Review](docs/gate-and-merge.md#review).
4. **Batch gate.** `gate-train.sh` puts the approved branches on the latest base, in merge order. It runs the
   full checks one time on the result. The loop never merges a red train. See
   [The batch gate](docs/gate-and-merge.md#the-batch-gate).
5. **Merge.** `merge-train.sh` merges the branches in order. It makes sure that each merged tree (the full set
   of files) is the same as the gated tree. If the
   base changed after the gate, it asks for a new gate. See
   [The merge](docs/gate-and-merge.md#the-merge).
6. **Run and verify.** The orchestrator runs the jobs that a merged ticket added. The `verifier` agent checks
   the outputs. A deploy occurs only when the user is not in the middle of work with the system. The loop
   checks the system after the deploy.
7. **Keep the queue full.** After each merge or report, the next ticket starts. Long jobs run in the
   background.

The loop stops only for a stop condition:

- missing credentials;
- a cost cap;
- a contradiction in the spec that changes stored data;
- an unsafe or irreversible action.

## Components

This table is complete. It lists each skill, agent, hook and script of the plugin.

| Kind | Name | Job |
|------|------|-----|
| skill | `dev-loop` | The workflow of the orchestrator, with the prompts for the implementer and the reviewer. |
| skill | `brainstorm` | Talks with you about the spec before the first ticket or a large new part. Writes only what you approve. Optional. See [The spec](#the-spec). |
| skill | `setup` | Prepares a project (`CLAUDE.md`, `DECISIONS.md`, `.dev-loop.json`, permission rules, Makefile). |
| skill | `gate` | Runs the batch gate and reads the result. |
| skill | `merge` | Runs the merge in order and reads the result. |
| skill | `doctor` | Checks the machine and the project, and explains how to correct each problem. |
| skill | `status` | Shows what the loop does now, and does not wake its session. See [Status](docs/status.md). |
| agent | `implementer` | Does one ticket, test first, in its worktree. Pushes the branch and writes the notes file. |
| agent | `code-reviewer` | Reviews correctness and evidence independently. Gives findings and a verdict. |
| agent | `test-engineer` | Writes the minimum set of failing behaviour tests for a ticket, before the code. |
| agent | `verifier` | Checks the outputs of a real run. Read-only. |
| agent | `doc-auditor` | Compares the current-state docs and component cards with the code. Opens one ticket for each difference. Lists housekeeping in its report. Read-only. |
| agent | `architect` | Reviews the architecture from the merge evidence. Proposes refactoring tickets and steps on the extraction ladder (from a clean layer, to a package, to a separate service). In design mode, proposes a design from the PRD [before the first ticket](docs/architecture.md#design-before-the-first-ticket). Read-only. |
| agent | `scenario-writer` | Writes the holdout scenarios for a ticket, from the spec. These are user scenarios that the coding agents never see. See [Scenarios](docs/scenarios.md). |
| agent | `scenario-judge` | Judges one holdout scenario against the running system. The gate runs it. Never changes the project. Changes data only in the system that it judges and its fakes. |
| hook | SessionStart (`session-start.sh`) | When a session starts, shows the [critical decisions](docs/scenarios.md#critical-decisions) that are not reported, the questions that wait, and the overdue, due and upcoming items of the [schedule](docs/schedule.md). |
| hook | PreToolUse (`guard-role.sh`), the role guard | Refuses git commands that a stop condition forbids. With `targeted`, checks the arguments of targeted commands. With scenarios on, hides the scenario store from the coding agents. In identity mode, lets GitHub writes through only with the role of the agent. See [Permissions](docs/permissions.md). |
| hook | PostToolUse (`format-on-edit.sh`) | Runs `format` on each edited file. |
| hook | Stop (`stop-gate.sh`), the stop gate | Blocks the stop while `fast_check` is red or work is not committed. Gives up after 5 consecutive blocks. See [The stop gate](docs/gate-and-merge.md#the-stop-gate). |
| script | `gate-train.sh` | Runs the batch gate on a train of branches. |
| script | `merge-train.sh` | Merges a green train in order. |
| script | `heavy.sh` | Runs a heavy command in a queue for the full machine. |
| script | `scenario-stage.sh` | The scenario stage of the gate. |
| script | `union-merge.sh` | The merge driver for `merge.union_files`. The gate and the merge pass it to git for one command. |
| script | `open-pr.sh` | Opens the PR of a branch from its notes file. |
| script | `repush.sh` | Publishes a rebased branch as `<branch>-vN`, without a force push. |
| script | `cleanup.sh` | Classifies each branch, and removes merged and abandoned branches. |
| script | `doctor.sh` | Checks the machine and the project. |
| script | `status.sh` | Shows the status and a verdict. Read-only. |
| script | `event.sh` | Records a step of the orchestrator in the event log. |
| script | `paths.sh` | Prints the paths that the loop uses for this project. |
| script | `schedule.sh` | Keeps the durable schedule. |
| script | `decisions.sh` | Keeps the critical decisions until the user has seen them, and the questions that wait for the user. |
| script | `permissions.sh` | Adds the permission rules of the loop to the project settings, and removes its own old ask rules. Dry run by default. |
| script | `docs-check.sh` | Checks that a range of commits keeps the current-state docs true. |
| script | `docs-archive.sh` | Moves old journal entries and finished specs to `docs/archive/`. Dry run by default. |
| script | `arch-check.sh` | Checks a commit against the component cards and the baseline. |
| script | `arch-evidence.sh` | Prints the architecture signals from the merge ledger, the cards and git. |
| script | `as-role.sh` | Runs one command with the GitHub identity of a role. |
| script | `setup-identities.sh` | Creates the GitHub identities of the roles. |
| script | `github-protect.sh` | Creates the GitHub rulesets (rules for branches on the server) for identity mode. Dry run by default. |

The files in `scripts/lib/` are shared functions, not commands. `hooks/guard-role.py` contains the logic of
the role guard.

- Each script prints its usage for `-h` or `--help` as the first argument. It then exits with 0 and changes
  nothing.
- `gate-train.sh`, `merge-train.sh`, `repush.sh` and `open-pr.sh` take branch names. They refuse any other
  argument that starts with `-`: they print the usage and exit with 2.
- All hooks do nothing in a project without `.dev-loop.json`. Thus you can install the plugin for all
  projects.

## Reference

| Page | Contents |
|------|----------|
| [Configuration](docs/configuration.md) | Each key of `.dev-loop.json`, the models, the environment variables |
| [Gate and merge](docs/gate-and-merge.md) | Notes file, review, gate, union merge, merge, heavy-job queue, stop gate |
| [Quality tools](docs/quality-tools.md) | Linter rules, security, coverage, dead code and mutation tests for each language, and where to run them |
| [Permissions](docs/permissions.md) | Permission modes, the git guard, targeted commands |
| [Status](docs/status.md) | Status, verdict, event log, heartbeat |
| [Schedule](docs/schedule.md) | Work at a set time, windows, the daily timer |
| [Branch lifecycle](docs/branch-lifecycle.md) | When branches, worktrees, notes and logs go away |
| [Current-state docs](docs/current-state-docs.md) | Docs that each merge keeps true, journals and the archive |
| [Architecture](docs/architecture.md) | Component cards, the ratchet (a check that refuses new violations without a written reason), the architect |
| [Scenarios](docs/scenarios.md) | Holdout scenarios, the `factory` preset (`collaborative`, `grey` or `dark`), critical decisions |
| [Identities](docs/identities.md) | One GitHub identity for each role |

### Configuration

`.dev-loop.json` is in the root of the repository, and you commit it. Each key is optional, but the gate needs
`checks`. See [Configuration](docs/configuration.md) for all keys and defaults, which include the architecture
thresholds.

### Operating modes

The key `factory` selects how much the loop decides without you:

- `collaborative` (default): you can read each PR, and the loop asks before it makes a gate rule weaker.
- `grey`: you review scenarios and results, not code. The loop asks you before each critical decision.
- `dark`: as `grey`, but the loop makes the critical decisions, and reports them when it stops.

The stop conditions are the same in all modes. See
[Factory preset](docs/scenarios.md#factory-preset-collaborative-grey-or-dark).

### Permission modes

The loop operates in the default, auto and bypass permission modes of Claude Code. The owner applies the rules
with `<plugin>/scripts/permissions.sh --apply`. See [Permission modes](docs/permissions.md#permission-modes)
for the purpose of each rule, and [The git guard](docs/permissions.md#the-git-guard) for the check on git
commands.

The rules follow the operating mode: in `dark`, `cleanup.sh --apply` does not ask. Tags and releases ask in all modes.
With [`release.unattended`](docs/configuration.md#factory-and-scenarios) in `dark`, to make one does not ask, but to
change or delete one still asks. Run
`permissions.sh --apply` again after an update of the plugin and after a change of the mode.

### Targeted commands

The key `targeted` lists the test and format commands that implementers run while they work. Each entry must
start with an accepted runner form, for example `go test` or `make <target>`. See
[Targeted commands](docs/permissions.md#targeted-commands) for the forms and the safe flags.

### Daily overdue safety net

A daily timer can file overdue schedule items on GitHub when no session starts. Nothing installs it: you add
the timer. See [Daily overdue safety net](docs/schedule.md#daily-overdue-safety-net).

### Per-role identities in 5 minutes

By default, the loop uses your own GitHub login. Optionally, each role gets its own GitHub App. Run
`<plugin>/scripts/setup-identities.sh` in your own terminal. See
[Per-role identities in 5 minutes](docs/identities.md#per-role-identities-in-5-minutes).

## Safety notes

- Agents never read `.env` or credential files. They never write secrets or personal identifiers (real user
  names, account numbers, emails, private hostnames) into the repository, commits, issues or PRs.
- Only `merge-train.sh` merges, after a green gate. It never uses `--admin`.
- The role guard refuses git commands that a stop condition forbids. A different spelling of an option does
  not change this. `"guard": false` turns this check off. See
  [The git guard](docs/permissions.md#the-git-guard).
- With `targeted`, the role guard refuses arguments that are not on the safe list of the runner, or that leave
  the project. **A targeted test still runs the test code of the project.** See
  [Targeted commands](docs/permissions.md#targeted-commands).
- The guard and the permission rules are not a full barrier. The real protection is the branch and tag
  protection of the remote. Set it up.
- The plugin changes only these locations:
  - the repository, its gate worktree and the worktrees of the loop;
  - `~/.dev-loop/<repo>/`;
  - the lock directory of the heavy-job slots;
  - the old temporary files that `heavy.sh` deletes (`heavy.clean_temp` and pytest folders);
  - in identity mode, `~/.config/dev-loop/` and the cache of the installation tokens. The cache is
    `$XDG_RUNTIME_DIR/dev-loop-tokens/<repo>`. Without `XDG_RUNTIME_DIR`, it is inside `~/.dev-loop/<repo>/`.
- `status.sh` only reads these locations.
- The scripts never push directly to the base branch, and the loop never force-pushes. The merge pushes a
  feature branch only as a fast-forward of the gated head. Thus the remote refuses the push when someone
  pushed commits after the gate. Agents publish a rebased branch as `<branch>-vN` with `repush.sh`.

## Developing the plugin

```bash
make check     # manifests, shellcheck, ruff, smoke and identity tests, in parallel (DEV_LOOP_TEST_JOBS=1: in sequence)
```

`tests/smoke.sh` makes a temporary repository with a local bare origin and a fake `gh`. It covers:

- the hooks;
- the heavy queue (3 jobs on 2 slots, the slot of a killed job);
- the gate and its options (`affected`, `parallel`, `fail_fast`), a red train and a conflict;
- the merge, the tree check and a branch that moved;
- `status.sh` with the event log.

`tests/identity.sh` adds a fake GitHub API, a fake browser and a fake `gh`. It covers `as-role.sh`, app JWTs
(signed login tokens) and access tokens, the guard, the ruleset plan, the manifest flow and the merges in
identity mode.

Each run makes its own work directory in `TMPDIR`:

- When all tests pass, the run removes the directory.
- When a test fails, the run keeps the directory and prints its path.
- `DEV_LOOP_KEEP_WORK=1` always keeps it.
- The gate keeps only the newest red work directory of each suite.

To run a part of the smoke test, name the sections:

```bash
tests/smoke.sh --list                    # the id, the needed sections and the title of each section
tests/smoke.sh --section 20 --section 'Script help'
```

`--section` takes a section number (`11`, `11b`) or text from a comment line of the section. It runs the
shared setup, the earlier sections that this section needs, and the section. Then it prints the summary.

Rules for the sections of `tests/smoke.sh`:

- If a new section uses the state or the helpers of an earlier section, add a line to `smoke_needs` in the
  script header.
- A section starts at a `# <n>. ` or `# <n><letter>. ` line in column 0.
- A section must not have a lower number than the section before it. If it does, each mode prints that header
  and exits with 2, and no test runs. `make lint` runs `tests/smoke.sh --list` to find this error.
- Indent a numbered list inside a section (`#   1. `). Also indent a `# <n>. ` line inside a here-document
  (text inside a shell command). In column 0, such a line counts as a header, and the check fails.

## License

MIT, see [LICENSE](LICENSE).
