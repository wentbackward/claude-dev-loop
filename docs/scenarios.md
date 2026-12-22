# Holdout scenarios and the factory preset (optional)

The gate proves that the tests pass. It does not prove that the software does what its users need. **Holdout
scenarios** are end-to-end user scenarios outside the codebase, which the coding agents never see. The gate
judges each train against them, on the running system.

`<plugin>` is the folder of the installed plugin: see [The plugin path](../README.md#the-plugin-path).

```json
"scenarios": {
  "dir": "~/.dev-loop/<repo>/scenarios",
  "run": "make scenario-env",
  "judge": "<command; default: the scenario-judge agent>",
  "pass": 0.8,
  "min_satisfaction": 0.9,
  "sealed": 0.2
}
```

Without a `scenarios` key, nothing changes. `"scenarios": {}` turns the scenarios on with the defaults.
`"scenarios": false` or `null` keeps them off. `"factory": "dark"` turns them on by default: see
[Factory preset](#factory-preset-collaborative-or-dark).

## The scenario store

The store is the folder `scenarios.dir`. The default is `~/.dev-loop/<repo>/scenarios`, outside every
worktree. `<plugin>/scripts/paths.sh scenarios` prints the full path. The scripts expand `~` and `<repo>`. A
relative path starts at the root of the repository.

Each scenario is one Markdown file (`*.md`), at any depth of the store but not in `.git`. A symlink to a file
counts. A UTF-8 byte order mark is ignored. The file starts with front matter (header lines between two `---`
lines):

| Field | Meaning |
|-------|---------|
| `id` | Unique in the store. |
| `title` | The title. |
| `spec` | The spec sections that the scenario covers. |
| `tags` | Tags. |
| `required` | `true` or `false`. Required scenarios must pass. The others only get a score. |

The body describes:

- the user and the goal;
- the preconditions and fixtures (prepared data);
- the steps;
- what "satisfied" means for the user.

Write scenarios from the spec, never from the code. For an example, see
[`templates/scenario.md`](../templates/scenario.md).

The front matter is a small part of YAML: `key: value` lines, lists as `[a, b]`, values with or without
quotes, and ` # comments` after a value without quotes. The scripts do not read nested keys or values on more
than one line.

**A scenario is invalid when:**

- it has no front matter, or the front matter is not closed;
- `id` or `title` is missing;
- its `id` is a duplicate (reported on each file after the first, in the order of the paths);
- `required` is missing, or is not `true` or `false`;
- the body is empty.

`doctor.sh` prints the store, the settings, and the number of scenarios and of required scenarios.

- It reports each invalid file as `MISSING scenario <file>: <reason>`.
- It reports a `pass`, `min_satisfaction` or `sealed` that is not a number from 0 to 1.
- It notes a store that does not exist, or a store inside the repository, where the coding agents can read it.

The functions for the store are in `scripts/lib/scenarios.sh`: `dl_scenarios_on`, `dl_scenarios_dir`,
`dl_scenarios_files`, `dl_scenario_front`, `dl_scenario_field`, `dl_scenario_list`, `dl_scenario_problems`,
`dl_scenarios_validate`, `dl_scenarios_count`, `dl_scenarios_required_count` and `dl_scenarios_share_ok`. The
functions for the stage are `dl_scenarios_judge_command`, `dl_scenario_sealed`, `dl_scenario_affected` and
`dl_scenario_verdict`.

## The scenario stage

When scenarios are on, `gate-train.sh` runs `scripts/scenario-stage.sh` as the stage `scenarios`.

**When it runs:**

- It runs after the checks pass. If a check fails, the gate prints `scenarios skipped`.
- With `parallel`, it runs at the same time as the checks. `fail_fast` stops it like a check.
- It runs in the gate worktree, on the top of the train. It is a heavy job, unless the `scenarios` block has
  `"heavy": false`.
- An empty store starts nothing and judges nothing. In a dark factory, an empty store is red.

### Start the system: `scenarios.run`

`scenarios.run` starts the system against fakes, in its own process group (a command and the processes that it
started).

- The first line that it prints tells how to connect to the system (a URL or a command). The judge gets it as
  `DL_SCENARIO_TARGET`.
- The command can continue to run (a server in the foreground), or it can exit after it prints.
- The stage is red when the command ends before it prints a line. It is also red when it prints nothing in
  `scenarios.run_seconds` (default 120).
- Without `run`, the target is empty.

### Judge a scenario: `scenarios.judge`

The judge command runs one time for each scenario, with `DL_SCENARIO_FILE`, `DL_SCENARIO_ID` and
`DL_SCENARIO_TARGET`. Its last line that starts with `{` is the verdict:
`{"id", "satisfied": 0..1, "required", "evidence", "missing"}`.

The default judge is Claude Code without a user interface, with the
[`scenario-judge`](../agents/scenario-judge.md) agent and the model `models.scenario-judge`:

```text
claude -p "<prompt>" --agent dev-loop:scenario-judge --model <model> --permission-mode dontAsk --allowedTools=Read,Grep,Glob,Bash --add-dir=<the scenario's folder> ...
```

The prompt is immediately after `-p`. The options with more than one value use `=`, so that they do not take
the prompt as a value.

A run without a valid verdict counts as 0:

- there is no JSON object, or it has a different id;
- `satisfied` is not from 0 to 1;
- the exit status is not 0;
- the run takes longer than `scenarios.judge_seconds` (default 600). The stage then stops its process group.

A scenario below `scenarios.pass` is judged one more time, and the better run counts. Thus it fails only when
both runs fail.

### The result

**Green** needs both of these conditions:

- each required scenario has a score of `>= scenarios.pass`;
- the mean of all judged scenarios is `>= scenarios.min_satisfaction`.

**Red** prints these lines, and then `TRAIN RED`:

- `scenario <id> unsatisfied (<score>, required|scored): <missing>` for each unsatisfied scenario that is not
  sealed;
- `scenarios red: <n> judged, <k> required unsatisfied, mean ...`. `<k>` counts only required scenarios that
  are not sealed.

The `missing` text goes back to the implementer. The text of the scenario never does, and the stage never
prints it.

**An invalid scenario file** makes the stage red: `scenarios red: <n> invalid scenario file(s)`. The stage
does not name the files, but `doctor.sh` does.

### Sealed scenarios

`scenarios.sealed` is the share of scenarios that the stage only counts:
`scenarios sealed: <n> judged, <k> unsatisfied`. It never names or describes them. They show whether the work
is only fitted to the feedback.

- A required sealed scenario that fails makes the train red through this count only. It is not in the required
  count of the red line.
- A scenario is sealed when the checksum of its id modulo 1000 is below `sealed * 1000`. Thus the choice
  depends only on the id.
- `dl_scenario_sealed <file|id> [share]` (default `scenarios.sealed`) tells whether a scenario is sealed.

### With `affected`

The stage runs each required scenario. It runs another scenario only when one of its `spec` or `tags` items
occurs in a path that the train changes (`DL_CHANGED_FILES`, upper or lower case).

### The logs

The logs are in the logs directory (`paths.sh logs`):

| Log | Contents |
|-----|----------|
| `train-scenarios.log` | The lines of the stage. You can show them to the user. For the coding agents, see the warning below. |
| `train-scenario-results.jsonl` | One line for each judge run: `scenario`, `run`, `sealed`, `valid`, and the `result` JSON of the judge or the `error`. |
| `train-scenario-judge/` | The output of each judge run. |
| `train-scenarios-run.log` | The output of `scenarios.run`. |

**Warning: never show the last three logs, or the logs directory, to an implementer, a test-engineer or a
code-reviewer.** They contain the evidence of the judge, the sealed ids and their results, and the output of
the system. They are for the human. From `train-scenarios.log`, forward only the `missing` text of a
`scenario <id> unsatisfied` line.

### How the stage stops

When the stage ends, or when the gate stops it (`fail_fast` or a signal), it stops the process groups of the
system and of the judge. It sends SIGTERM, then SIGKILL after 2 s. This must fit in the grace period of the
gate (`DEV_LOOP_STOP_GRACE_SECONDS`, default 10). With a grace period below 3 s, the gate can stop the stage
first, and the system continues to run.

The stop reaches only the process group that `scenarios.run` started. A daemon (background server) that starts
its own session, with `setsid` or a double fork, continues to run. To prevent this, do one of these:

- Keep the servers of `scenarios.run` in the foreground, as its child processes.
- Let `scenarios.run` stop its own daemons: a `trap` on TERM that stops them, or a pid file that the next run
  reads.

## Isolation: the agent-type guard

The role guard hook (PreToolUse) keeps the store from the coding agents. It operates when scenarios are on: a
`scenarios` block, or `"factory": "dark"` without `"scenarios": false`. Identity mode is not necessary.

- **Refused:** `Read`, `Grep`, `Glob`, `Edit`, `Write`, `MultiEdit`, `NotebookEdit` and Bash calls of the
  `implementer`, `test-engineer` and `code-reviewer` that name a path inside `scenarios.dir`.
- **The path forms that it finds:**
  - an absolute path, `~` or `$HOME`;
  - a path relative to the working directory, also after a `cd` in the same command;
  - a symlink into the store;
  - a shell glob that matches a file in the store.
- **Allowed:** the main session, the `scenario-judge`, the `scenario-writer` and all other agent types.

With scenarios off, it refuses nothing. The guard finds the store in the same way as `paths.sh scenarios`.

`templates/settings.json` has no deny rule for the store, on purpose. Deny rules apply to all agents, so they
would also stop the judge.

**The limits.** The guard reads the command line, not what runs. It does not find:

- a script that the agent writes and that opens the store;
- a path that a command builds while it runs;
- a recursive search of a directory above the store (`grep -r x ~/.dev-loop`).

Keep the store outside every worktree (the default), so that normal searches never reach it. For strong
isolation, run the coding agents as an OS user that cannot read the store.

**In identity mode**, keep the scenarios in their own private repository, with a clone at `scenarios.dir`. Do
not install the implementer, tester and reviewer apps on it. Their tokens then cannot read it, also outside
the local guard.

## Write scenarios

When scenarios are on, the orchestrator runs the `scenario-writer` agent (`models.scenario-writer`) after it
makes a ticket and before the implementer starts. See the `dev-loop` skill, section 1b.

- **The writer** reads the ticket and its spec sections, never the code. It writes the scenario files in the
  store. It never implements and never changes the repository. It stops when the store is inside the
  repository. Its brief limits it to the store, but its tools include Bash and Write, which could write in
  other locations.
- **The issue** gets only the `id`, the title, `required`, and "new" or "changed" for each scenario. It never
  gets the text or the result. Sealed scenarios are only a count. The user reviews and changes the scenarios
  in the store.
- **A red scenario** goes back to the implementer as one line in user terms: the behaviour that was missing.
  The line never contains the id or the title, and does not say which scenario of the issue is red. Thus the
  implementer corrects the behaviour, and does not fit the code to a scenario. A sealed scenario is only
  counted.
- **Isolation:** the orchestrator never puts the path of the store or the text of a scenario in the prompts of
  the coding agents. Their briefs never name the store, so they do not look for it. The smoke tests check the
  briefs.
- **`doctor.sh`** lists `scenario-writer` in its models line when scenarios are on or `models.scenario-writer`
  is set.

## Factory preset: collaborative or dark

The plugin has two operating modes. The core loop is the same in both: tickets, implementers in worktrees, the
batch gate, ordered merges, the heavy-job queue, identity mode and the role guard. Dark mode adds the scenario
stage. It also changes what the human reviews.

```json
"factory": "dark"
```

| | `collaborative` (default) | `dark` |
|---|---|---|
| `scenarios` | Off. | On. The gate is red until the store has at least one valid required scenario. |
| What the human reviews | PRs, the text of the spec, decisions. | Scenarios (new and changed, in the issue), results, the reports of the verifier. |
| PR review | The `code-reviewer` agent. The human can read any PR. | Only the `code-reviewer` agent. The orchestrator does not ask the human about diffs. |
| Scenario changes | Optional. | The `scenario-writer` writes them when a ticket is made. A ticket starts only when its scenarios exist. |
| `cleanup.sh --apply` | Deletes closed and stale branches only with `--include` (the approval of the user). | Also deletes them. |
| Stale planned tickets (docs maintenance) | Closed as not planned after the approval of the user. | Closed without a question. |

- **The preset only sets defaults.** An explicit option always wins. `"scenarios": false` or `null` keeps
  scenarios off in a dark factory. A `scenarios` block sets the store and the stage as usual.
- **These are the same in both modes:** the time of deploys, and the stop conditions. The stop conditions are:
  - credentials and the cost cap;
  - contradictions in the spec that change stored data or behaviour that users rely on;
  - real money or orders, and production data;
  - the deletion of history, and security settings.
- Dark means that no human reviews the code. It does not mean that no human is responsible.
- **`doctor.sh`** prints `factory <mode>, scenarios on|off (preset|explicit|default)` when `factory` is set.
  - It reports any other value as `MISSING factory: ...`.
  - It reports a dark factory without a valid required scenario as `MISSING factory dark: ...`. The scenario
    stage then ends red with
    `scenarios red: factory dark needs a scenario store with at least one valid required scenario`.
- **The role guard** uses the same rule. In a dark factory, it hides the default store from the coding agents,
  unless `scenarios` is explicitly off.

**To change to dark mode**, make a normal configuration change on a branch. The go-dark step of the `setup`
skill first shows the closed and stale branches, because dark mode deletes them. If the user wants to keep one,
the step stops there, and the project stays `collaborative`. Otherwise, the step checks the store and runs the
`scenario-writer` for the open tickets. It records the change in `docs/DECISIONS.md`.

The functions are `dl_factory` and `cfg_has` (`scripts/lib/common.sh`), and `dl_scenarios_setting` and
`dl_scenarios_ready` (`scripts/lib/scenarios.sh`).
