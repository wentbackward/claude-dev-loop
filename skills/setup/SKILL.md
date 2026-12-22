---
name: setup
description: Bootstrap a project for the dev loop. It writes CLAUDE.md from the template, docs/DECISIONS.md, .dev-loop.json (check, format and gate commands), the loop's permission rules in .claude/settings.json and missing Makefile targets, and asks only for what cannot be inferred. Use when starting the dev loop in a new or existing repository, or when doctor.sh reports missing setup.
---

# Set up a project for the dev loop

The templates are in `${CLAUDE_PLUGIN_ROOT}/templates/`. Never overwrite an existing file wholesale. Merge
into it and show the user what changed.

## 1. Inspect (do not ask what you can find out)

- The repository: `git rev-parse --show-toplevel`, `git remote -v`, the default branch
  (`git symbolic-ref refs/remotes/origin/HEAD`), `gh repo view --json nameWithOwner,visibility`.
- The language and toolchain, from the files present:
  - `pyproject.toml`/`uv.lock` (Python, uv);
  - `package.json` + lock file (Node: npm, pnpm, yarn, bun);
  - `Cargo.toml` (Rust), `go.mod` (Go), `Gemfile`, `pom.xml` or `build.gradle`;
  - a `Makefile`, `.pre-commit-config.yaml`, and CI workflows (they show the real check commands).
- The linter: a configuration file, a dependency, or a command in the Makefile, the scripts or the CI. Also look
  for the other tools of step 2a, and for an earlier choice about them in `docs/DECISIONS.md`.
- The spec: `docs/*SPEC*.md`, `SPEC.md`, `docs/spec/`, or a design doc that the README links.
- An existing `CLAUDE.md`, `.claude/settings.json`, `.dev-loop.json`, `docs/DECISIONS.md`.
- The results of the optional `brainstorm` skill: entries `Agreed in the brainstorm` in `docs/DECISIONS.md`, possibly
  not committed yet.
  - Use each agreed point, also in steps 2, 2a, 3, 3b to 3d and 5, and do not ask again. When two entries differ on a
    point, the newest one is valid. You can change a point under `Defaults that the user accepted` for a good reason.
    Then tell the user. Never change the cost cap or the dangers yourself.
  - A point under `Still open` is not an answer. Use its default, and ask when a step needs the answer.
  - Do not propose again what is under `Declined`. An option that is off needs no proposal.
  - For an option that is on, do its step, and ask only for what the entry does not have. The conditions of steps 3 and
    3d for `dark` still apply.
- Leftovers of a hand-built loop: the project ran its own loop before the plugin, or started from an early
  copy of it. See step 3a. Look for these:
  - `.claude/agents/` files named `implementer`, `code-reviewer`, `test-engineer` or `verifier`: they shadow
    the plugin's agents. Also agents that do the same job under another name (a data or QA auditor is an early
    `verifier`).
  - Hooks in `.claude/settings.json` and scripts in `.claude/hooks/` that format on edit or gate the Stop. The
    plugin brings its own, so both would run.
  - Gate, merge-train, heavy-queue or PR-opening scripts that the project or `CLAUDE.md` refers to, inside or
    outside the repository, and the notes and logs they keep.
  - `CLAUDE.md` workflow sections that describe their own gate or merge (full checks per branch, a merge with
    `gh pr merge` by hand, a private script path).
  - The project's Claude memories (`~/.claude/projects/<project path with / as ->/memory/`) that tell the
    session to use that tooling.
  - Worktrees: `git worktree list`, `.claude/worktrees/` and `../<repo>-*` directories of merged work.

## 2. Ask once, only for what is still unknown

Ask in one question round (AskUserQuestion if available). Give your inferred answer as the default option.
Skip any question whose answer you already have. When the spec is missing, unclear or large, say in one line that the
user can run `/dev-loop:brainstorm` first (optional). Ask for:

- the language or toolchain, if it is ambiguous;
- the fast check and the full check commands, if no Makefile or CI shows them;
- the linter and the optional quality tools, see step 2a;
- the spec location, if you found none;
- the cost cap and the project-specific dangers, for the stop conditions;
- the operating mode, once, default `collaborative`. Offer the three modes, each in one line:
  - collaborative: you may read every PR;
  - grey: you review scenarios and outcomes, not code. The gate also judges the running system against holdout
    scenarios. The loop asks you before each critical decision (the `dev-loop` skill, section 8b);
  - dark: as grey, but the loop makes the critical decisions, and reports them when it stops.

## 2a. Linter and quality tools (propose; the user decides)

Read `${CLAUDE_PLUGIN_ROOT}/docs/quality-tools.md`. It has the tools for each language, the commands, and when a
tool is not worth its cost. Offer only tools for the languages of this repository. Ask in the question round of
step 2, not in a second round.

- **No linter found:** tell the user that the repository has no linter. Propose one, with its rule set and its
  `fast_check` command. If the page has no linter for the language, say so, and ask which one they use.
- **A linter found:** show its active rules (the page has the command). Offer extra rules as an option, for
  example the security rules. Never remove or weaken a rule that exists.
- **The other tools** (coverage, dead code, security, mutation tests, churn): ask one compact question for all of
  them. Give your recommendation, and one line for each tool: what it finds and its place (`fast_check`,
  `checks` or periodic). All are off by default. For a small project, recommend none.
- **An earlier choice counts.** Do not ask about a tool that the project already uses, or about tools that
  `docs/DECISIONS.md` says the user selected or declined.

Install nothing and change no linter configuration before the user agrees. This step only collects the choice.
Write it as part of step 3, on the setup branch:

1. Add the agreed tools with the package manager of the project.
2. When step 3 makes `.dev-loop.json` from the template, put the commands into `fast_check` and `checks`,
   or add them to the existing file. Do not add a mutation test to `checks`.
3. If a tool reports old findings, accept them in a baseline, as the page describes. Start a coverage limit at
   the present value.
4. When step 3 has made `docs/DECISIONS.md`, record the choice there, also the tools that the user declined.
5. For a periodic tool, add an item with `${CLAUDE_PLUGIN_ROOT}/scripts/schedule.sh`, after `.dev-loop.json`
   exists. An item occurs one time, so write "then add the next item" in its text. Keep the `schedule` block.

If the user wants no linter, leave `fast_check` out. `doctor.sh` then prints a note and stays ready.

## 3. Write

1. **`.dev-loop.json`** from `templates/dev-loop.json`:
   - `fast_check` (with the linter of step 2a): it takes seconds, e.g. format check + lint (`make fmt-check lint`, `npm run lint`,
     `cargo fmt --check && cargo clippy -q`, `gofmt -l . | (! grep .) && go vet ./...`).
   - `format`: it formats one file, and `{file}` is the path (`uv run ruff format {file}`,
     `npx prettier --write {file}`, `rustfmt {file}`, `gofmt -w {file}`). Set `format_extensions` with it.
   - `checks`: the full checks in order (`make check`, `make e2e`, ...). Give quick ones `"heavy": false`.
     Give each a `summary` regex that picks the result lines from the log.
   - `affected`, `parallel`, `fail_fast`: off unless the user wants faster red trains (see the `gate` skill).
     `affected` needs a project command that maps the changed files (`$DL_CHANGED_FILES`) to the tests they
     touch. `parallel` needs `heavy.slots` and `memory_max` that fit all the checks at once.
   - `heavy`: set `slots` to 2 and `memory_max` to about half the machine's RAM (`free -g`). Set `port_env` if
     e2e servers read their port from an environment variable.
   - `models`: keep the template's choice per agent unless the user named models. `inherit` means the main
     session's model.
   - `docs`: the layout and map of the current-state docs, see step 3b. Leave `aspects` empty (docs off) until
     the user agrees on a layout.
   - `architecture`: the component cards and the dependency check, see step 3c. Leave `check` empty (off)
     until the user confirms the component map.
   - `schedule`: keep the template's block (the machine's time zone, 7 days ahead). Then every session starts
     with the due and upcoming items of the durable schedule. Set `timezone` when the project's times follow
     another zone (a market's or a service's). Remove the block for a project with no time-bound work
     and no periodic tool (step 2a).
   - `"scenarios": {}`: only when the user wants holdout scenarios in `collaborative` mode. Then also do point 2 of
     step 3d. `grey` and `dark` have them on without this key.
   - `"factory"`: the mode that the user chose. Leave it out for `collaborative`. For `grey` or `dark`, do
     step 3d before the first gate. Leave `dark` out for now when the user wants to keep closed or stale
     branches (steps 3a and 3d), or when the main checkout has no `.dev-loop.json` yet (step 3d).
   - `"worktrees_dir": "../<repo>-worktrees"` for a new project, with the repository's name for `<repo>`. The
     implementer worktrees go to `<dir>/<n>` and the gate to `<dir>/gate`. Step 4 lists this one directory in
     `permissions.additionalDirectories`, so auto mode edits there without a prompt. For an existing project,
     offer it. Its sibling worktrees (`../<repo>-<n>`) stay where they are and finish there.
   - `targeted`: the command prefixes that implementers run while they work (targeted tests, one-file
     formatting). Infer them from the toolchain. Show the list to the user with the dry run of step 4:

     | Toolchain | `targeted` |
     |-----------|------------|
     | go | `"go test ./"`, `"go vet ./"`, `"gofmt -l"`, `"gofmt -w"` |
     | python | `"uv run pytest"` (or `"pytest tests/"`, `"python -m pytest tests/"`), `"uv run ruff check"`, `"uv run ruff format"` |
     | node | `"npm test"` (or `"pnpm test"`, `"yarn test"`), `"npm run lint"` for each script the loop runs |
     | rust | `"cargo test"`, `"cargo fmt --check"` |
     | make | the test and format targets the Makefile has, each its own entry: `"make test"`, `"make fmt"` |

     - The template's `targeted` list is an example, not a default. Confirm the entries with the user before
       you write them. Leave the key out when the user does not want it: nothing changes then.
     - Each entry must start with an accepted runner form (README: Targeted commands). It becomes one allow
       rule `Bash(<prefix> *)`.
     - The guard then checks every argument after the runner. It accepts plain paths, packages and patterns
       inside the project, and flags on that runner's safe list. It refuses the rest.
     - Never list a runner wildcard, an interpreter, a shell, `npx` or git. `make`, `go`, `npm run`, `python`,
       `npx` or `bash -c` alone would run anything. `permissions.sh` refuses those entries with the reason.
     - Tell the user plainly: a targeted test still runs the project's own test code (a test, a Makefile
       recipe, an npm script). The guard keeps out other programs and paths, not what the project's code does.
   - Remove keys that you do not need (`gate_setup`, `deploy`, `identities`, ...). Leave `notes_dir` empty:
     the notes then live in `~/.dev-loop/<repo>/notes`, outside git and shared by all worktrees.
2. **`CLAUDE.md`** from `templates/CLAUDE.md`: fill every `{{...}}` placeholder from what you found and the
   answers. Delete lines that do not apply. With an existing CLAUDE.md, add only the missing sections and keep
   the project's own rules. The sections are: operating mode and stop conditions, workflow loop, parallel
   work, the engineering standard, secrets and safety. The engineering standard goes in verbatim.
3. **`docs/DECISIONS.md`** from `templates/DECISIONS.md` if it is missing. Add a first entry that records the
   setup choices you made without asking.
4. **Permissions** (`.claude/settings.json` and `.claude/settings.local.json`), after `.dev-loop.json`:
   1. Run `${CLAUDE_PLUGIN_ROOT}/scripts/permissions.sh`. It is a dry run that lists the rules to add (`+`) and to
      remove (`-`).
   2. Show the owner the list and the dry run's last line, the one command
      `! ${CLAUDE_PLUGIN_ROOT}/scripts/permissions.sh --apply` (with the plugin's absolute path). The `!`
      prefix runs it in the session as the owner.
   3. Wait until the owner has run it.

   To apply the rules is the owner's step: the agent may not change its own permissions (auto mode refuses
   it). Never edit `.claude/settings.json` or `.claude/settings.local.json` yourself, and never run `--apply`.

   `permissions.sh` adds these rules. It removes only ask rules that it wrote itself and that the present version and
   mode do not need:
   - Into `.claude/settings.json`: the allow, ask and deny rules of `templates/settings.json`, the loop's one
     push (`git push -u <remote> HEAD`) and rebase (`git rebase <remote>/<base>`), one exact rule per
     `fast_check` and `checks` command, and one `Bash(<prefix> *)` per accepted `targeted` entry.
   - Into `.claude/settings.local.json` (added to `.gitignore`): the plugin's scripts at this machine's plugin
     path. Its `permissions.additionalDirectories` gets the absolute notes directory and `worktrees_dir` (and
     a gate worktree outside it).

   Run it again whenever `fast_check`, `checks`, `targeted`, `factory`, `release.unattended` or `guard` change, and
   after an update of the plugin (`doctor.sh` notes a stale list).

   The project's settings may already hold runner or interpreter wildcards (`Bash(make *)`, `Bash(go *)`,
   `Bash(python3 *)`, `Bash(git stash *)`, ...). `doctor.sh` notes each with the reason. Propose `targeted`
   entries instead, and let the owner remove the wildcards (setup never removes a rule).

   The README section "Permission modes" says what each rule is for. The plugin's hooks come with the plugin:
   do not copy them into the project. A push to another public repository that the project depends on (a fork,
   a shared library) is an owner step too. Show the owner the command and wait. Never push there yourself.
5. **Makefile targets**: add only the missing ones, as thin wrappers around the toolchain: `setup`, `fmt`,
   `fmt-check`, `lint`, `typecheck`, `test`, `cov`, `check`, `e2e`. For example (Python with uv):
   `fmt-check: ; uv run ruff format --check .`, `check: fmt-check lint typecheck cov`. Skip this step for
   projects whose scripts (npm scripts, cargo aliases) already cover the commands. Point `.dev-loop.json` at
   those instead.
6. Add `.dev-loop/` to `.gitignore` when `notes_dir` or `logs_dir` point inside the repository.

## 3a. Migrate a hand-built loop (only when step 1 found leftovers)

The plugin replaces the copies. The project-specific knowledge in them stays.

1. Before you delete a copy, move what is specific to this project into `CLAUDE.md` (a "Process specifics"
   section): extra tests to run before every push, reserved ports, browser or environment quirks, the
   verification commands and spot checks of an old QA agent, the deploy procedure. Put the settings of the old
   gate (checks, slots, memory cap, port variable, temp cleanup, setup commands) into `.dev-loop.json`.
2. Inside the repository, on the setup branch:
   - Delete the shadowing agents.
   - Retire the duplicate hooks. Their `hooks` entries in `.claude/settings.json` are the owner's step, as in
     step 3: never edit that file yourself.
     1. Show the owner the exact entries to delete.
     2. Wait until the owner has deleted them.
     3. Then delete the hook scripts that no entry uses any more.
   - Delete stale `.gitignore` lines for their state files.
   - Replace the `CLAUDE.md` workflow sections with the template's.
   - Tell the session in `CLAUDE.md` to work through the `dev-loop` skill, and not to write gate, merge, queue
     or worktree tooling of its own.
3. Outside the repository, show the user the list and ask before you change anything:
   - Old scripts, notes and logs: move them to an archive directory; do not delete them. Keep files that a
     procedure still reads (for example a deploy log used as a `find -newer` marker).
   - Memories that describe the old tooling: rewrite them to point at the plugin, or delete them.
   - Worktrees: only when no agent is running.
     1. Save the uncommitted changes of each one (`git diff HEAD` and the untracked files) to the archive.
     2. Keep every branch.
     3. Ask the user to run `! git worktree remove --force --force <path>` for each one (locked ones
        included). The `!` prefix runs it in the session as the owner. The git guard refuses a forced worktree
        removal from the agent.
     4. Run `git worktree prune`.
   - Branches: `--apply` saves every deleted tip to a bundle first.
     1. Run `${CLAUDE_PLUGIN_ROOT}/scripts/cleanup.sh --verbose` (a dry run). Without `--verbose`, it prints at
        most 40 lines of the lists.
     2. Show the user the counts and the closed and stale lists. Ask which of the two lists to delete. A list
        with a branch that they want to keep is declined.
     3. If the user declines a list, do not set `"factory": "dark"` yet, and remove it if it is set. In dark
        mode, every `--apply` deletes both lists without a question. Keep `collaborative` or `grey` until the
        user has sorted the branches. Then go dark with step 3d.
     4. Run the dry run again. Its last line names the mode that `--apply` uses. After a declined list, continue
        only when it says `collaborative factory` or `grey factory`.
     5. Run it with `--apply`. Add `--include closed` or `--include stale` only for a list that the user agreed
        to delete.
4. Record the migration in `docs/DECISIONS.md`: what was retired, and where the project specifics went.

## 3b. Current-state docs (propose; the user decides)

The current-state docs say what the system does now. There is one source of truth per aspect, and every merge
keeps it true. Specs and the PRD (the product requirements document) are proposals. `docs/DECISIONS.md` stays
the only history (why).

1. **Propose the layout** from what the repository already has: one file or folder per aspect, e.g. `features`
   (`docs/features/`, from `templates/FEATURES.md`), `architecture`, `design`, `security`, `operations`, and
   `user` docs if the project has them. A folder holds an index and one file per area, each under
   `docs.max_lines` (default 1000).
2. **Propose the `map`**: rules `{"paths": [globs], "docs": [aspect names]}` that say which docs describe
   which code (`"src/api/*"` -> `features`, `architecture`; `"deploy/*"` -> `operations`). Globs are shell
   globs on the whole path, where `*` also matches `/`.
3. **Propose the planned list** (`docs.planned`, e.g. `docs/planned.md`): planned work, one line per item that
   links its ticket, kept apart from the built state. Name the PRD or spec files in `docs.prd` (optional, one
   or several): the intent that the loop slices into tickets. `docs.audit_every` (default 10) sets how many
   merges pass between doc audits.
4. Write the agreed block into `.dev-loop.json` `docs`. Add the "Documentation" section of
   `templates/CLAUDE.md` to `CLAUDE.md`. With `docs` configured, the gate runs `docs-check.sh` per branch.
   When a brainstorm entry has an agreed design that is not built, copy it to `## Planned (not built yet)` in the
   Architecture doc, also when that doc exists already.
5. **Existing project: a one-time rebuild of the current-state docs**, one aspect at a time (Features first).
   1. Write the aspect from the specs, the merged tickets and the code. Describe only what is built.
   2. Move what is planned to the planned list.
   3. Show the aspect to the user and change it until they confirm it. Only then start the next aspect.
   4. Commit each aspect on the setup branch (or a `docs/` branch per aspect).
   5. Archive specs whose work has all merged (`docs-archive.sh spec <file>`, a dry run, then `--apply`).

   `doctor.sh` must then report no MISSING aspect. Its notes name files over the budget and map rules that
   match nothing.
6. **Gradual adoption**, instead of a rebuild of everything at once, so the loop never stalls. It is for an
   existing project with large hand-written docs: many files, some over `docs.max_lines`, specs mixed with
   built state. Each step is its own reviewed change. The loop keeps running between them.
   1. Create the Features file first (from `templates/FEATURES.md`, or point at the existing features file),
      so the aspect's path exists. Then start with `docs` that holds only the Features aspect and an empty
      `map` (`"docs": {"aspects": {"features": "docs/features.md"}, "map": []}`). Nothing turns red, and files
      over the budget are only notes.
   2. Split a mixed "built + planned" features file. Built items go into Features. Unbuilt items go into the
      PRD named in `docs.prd` (the intent). For an item that the user did not give, first follow the `dev-loop`
      skill's section 1c. An unbuilt item goes into the planned list only when it is sliced into a ticket.
   3. Archive finished specs (`docs-archive.sh spec <file>`) and compact the journal once
      (`docs-archive.sh journal`): a dry run first, then `--apply`. Then write the journal's
      `## Standing decisions` section (the decisions still in force, one line each, linking their entries).
   4. Add `map` rules one aspect at a time, each with its doc, so a rule turns on only for a doc that is true.
   5. Leave oversized docs to docs maintenance tickets (the `dev-loop` skill's Docs maintenance): one split
      per ticket.

   Without `docs`, `doctor.sh` prints one note (`current-state docs off: ...`) and stays ready.

## 3c. Component map and architecture ratchet (propose; the user decides)

One card per component says what it owns, its layer and what it may depend on. The gate then keeps every new
dependency inside those rules. The known violations only shrink: this is the ratchet.

1. **Draft the component map from the code.**
   - Take the top-level packages or directories, and the edges between them from the project's own dependency
     tool (import-linter or an `ast` scan for Python, dependency-cruiser or madge for JavaScript,
     `go list -deps`, `cargo metadata`...).
   - Propose the components, and a layer for each (0 at the bottom: storage, domain types; higher: services,
     UI).
   - Propose the composition roots (entry points, the CLI, the job runner, app wiring:
     `kind: composition-root`).
   - Propose the healthy core (high fan-in, low fan-out: many components use it, and it uses few).
   - The run-time map (services, jobs and the protocols between them) is a separate picture. Do not draw code
     boundaries from it.
2. **Ask the user to confirm the boundaries and the layers.** Then write one card per component in
   `docs/architecture/` from `templates/COMPONENT.md`: `paths`, `layer`, `kind`, `depends_on` where the
   allowed dependencies are known, and `max_lines` where the default budget does not fit.
3. **Write the check command** (`architecture.check`), which runs at the repository root. It prints one edge
   per line, `<from> <to>`, as repository paths (`src/app/ui/view.py src/app/storage/db.py`) or component
   names, only between the project's own files. A small script over the project's tool is enough. Set
   `architecture.budget` (the default `max_lines` per component) if the user wants one.
4. **Record the baseline:** run `${CLAUDE_PLUGIN_ROOT}/scripts/arch-check.sh --baseline`, and commit
   `docs/architecture/baseline.txt` with the cards. Every violation it lists is a known exception. Open a
   ticket per group of them: move misplaced shared code down, invert an upward dependency through an interface
   that the lower layer defines, or split a composition root per layer. `doctor.sh` then prints the component
   map with sizes and budgets.

## 3d. Go grey or dark (`"factory": "grey"` or `"dark"`; also later, when the user switches)

The change of the mode is a normal config change on a branch (`chore: go grey` or `chore: go dark`), with a
`## Config` reason in its notes. For `grey`, skip step 1: `grey` never deletes these branches without the
user's OK.

1. Run `${CLAUDE_PLUGIN_ROOT}/scripts/cleanup.sh --verbose` (a dry run) and show the user the full closed and
   stale lists. In dark mode, the loop deletes these branches, and each branch that becomes closed or stale
   later, without a question.
   - If the user wants to keep one of them, stop here. Stay in the present mode until they have sorted the
     branches. Then start this step again. `grey` is also possible.
   - If the dry run stops with exit 2 because the main checkout has no `.dev-loop.json` yet, merge the setup in
     `collaborative` first. Then start this step again.
2. Check the scenario store: `${CLAUDE_PLUGIN_ROOT}/scripts/paths.sh scenarios` prints its path (outside every
   worktree). Create it if it is missing. Keep an explicit `"scenarios": false` only if the user wants the
   mode without scenarios.
3. Run the `scenario-writer` agent (the `dev-loop` skill's section 1b) for each open ticket, so every ticket
   has its scenarios before it starts. At least one scenario must be `required: true`.
4. Run `${CLAUDE_PLUGIN_ROOT}/scripts/doctor.sh`. It must print `factory <mode>, scenarios on (...)` and no
   `MISSING factory` line.
5. Add an entry to `docs/DECISIONS.md`: the date, the switch to `grey` or `dark`, why, and what the user now
   reviews (scenarios and outcomes instead of diffs, and the critical decisions).
6. After the merge, the permission rules must follow the mode. Without this step, dark mode still stops with a
   question at `cleanup.sh --apply`. Do step 4 of section 3 again: run `permissions.sh` (a dry run), show the owner
   the list and the `!` apply line, and wait. Do this after each change of the mode, also back to `collaborative`.
7. For `dark`, tell the user that tags and releases still ask. With the key below, only a change or a deletion of
   one asks. Set `"release": {"unattended": true}` only when the
   user asks for releases without a question. Then the owner applies the rules again.

## 4. Check and commit

- Run `${CLAUDE_PLUGIN_ROOT}/scripts/doctor.sh`. It must end with `doctor: ready` (gh authenticated, config
  valid, no project agent that shadows a plugin agent). It must print no leftover notes that you have not
  dealt with.
- Run the fast check once and each full check once (through `${CLAUDE_PLUGIN_ROOT}/scripts/heavy.sh`), to
  prove that the commands work. Fix the config if they do not.
- Commit the files above on a branch: `chore: set up the dev loop`. Include the spec and `docs/DECISIONS.md` when the
  `brainstorm` skill wrote them and they are not committed. Then follow the dev loop to merge it. In a
  brand-new repository with no history, you may commit to the base directly instead.
- Keep the main checkout on the base branch. Until this merge the base has no `.dev-loop.json`, so
  `gate-train.sh` and `merge-train.sh` read it from the setup branch (merge-train: the first branch of the
  gated train). They fetch the branch first and print `config read from <remote>/<branch>:.dev-loop.json`. A
  branch that is only local prints `refs/heads/<branch>`. No `DEV_LOOP_CONFIG` is needed.

## 5. Optional: one GitHub identity per role

This is off by default: the loop works with the user's own GitHub login. The user may want server-enforced
roles: implementer, tester, reviewer, gate and orchestrator as separate GitHub Apps with repository rulesets.
If so, tell them to run this in their own terminal (not through Claude):

```bash
${CLAUDE_PLUGIN_ROOT}/scripts/setup-identities.sh
```

It needs a browser click per app ("Create GitHub App", then "Install") and writes the `identities` block.
Rulesets need a public repository, or a paid GitHub plan for a private one. See the README section "Per-role
identities in 5 minutes".
