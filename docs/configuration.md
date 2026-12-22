# Configuration: `.dev-loop.json`

`.dev-loop.json` is in the root of the repository, and you commit it. Each key is optional, unless the table
says that it is required. A key with a dot, such as `heavy.slots`, is a key inside an object.

`<repo>` is the name of the repository folder.

## Base, checks and formatting

| Key | Default | Meaning |
|-----|---------|---------|
| `base_branch` | `main` | The branch that all work merges into. |
| `remote` | `origin` | The remote that receives the branches. |
| `fast_check` | none | A check that takes seconds (format and lint). The Stop hook runs it. Without it, `doctor.sh` prints a note. See [Quality tools](quality-tools.md#linter-rules). |
| `targeted` | none | The command prefixes that implementers run while they work, for example `["go test ./", "pytest tests/", "make test"]`. Without the key, nothing changes. See [Targeted commands](permissions.md#targeted-commands). |
| `format` | none | A command that formats one file. `{file}` is the quoted path. Without `{file}`, the path goes at the end. |
| `format_extensions` | all | Format only files that end in one of these, for example `[".py"]`. |
| `checks` (required for the gate) | none | The full checks, in order. An entry is `{"name", "command", "heavy": true, "summary": "<regex>"}` or a plain command string. Each name must be unique, because it is the name of the log file. `affected` is reserved. `scenarios` is reserved when scenarios are on. |
| `affected` | none | A check entry or a plain command that runs first, after `gate_setup`. `DL_CHANGED_FILES` names a file with the paths that the train changes against the base. The gate makes this file only when `affected` is set. |
| `parallel` | `false` | Runs the checks at the same time, each in its own process group. Each heavy check has its own slot. The results print in the order of the configuration. |
| `fail_fast` | `false` | After the first failure, skips the checks that did not start (`<name> skipped`) and stops the checks that run, with their full process group (`<name> stopped`). |
| `stall_minutes` (in a check entry, `affected`, `scenarios`) | none (off) | The gate stops a stage when its log does not grow for this number of minutes. It prints `<name> stalled: no output for <n> min`, and the train is red. A stage that waits for a heavy slot is not stalled. |
| `gate_setup` | none | A command that runs one time in the gate worktree, before the checks (for example `npm ci`). |
| `deploy` | none | The deploy command that the orchestrator uses. |

See [Gate options](gate-and-merge.md#gate-options), and [Quality tools](quality-tools.md) for the tools that you can
put into `fast_check` and `checks`.

## Directories

| Key | Default | Meaning |
|-----|---------|---------|
| `gate_worktree` | `../<repo>-gate`, or `<worktrees_dir>/gate` | The worktree of the gate. The first use creates it. Only the gate can use it: see [The gate worktree](gate-and-merge.md#the-gate-worktree). |
| `worktrees_dir` | none (siblings `../<repo>-<n>`) | One directory for the worktrees of the loop. See the notes below. |
| `notes_dir` | `~/.dev-loop/<repo>/notes` | The notes files for the PRs, `pr-<branch with / as _>.md`. They are outside git, and all worktrees share them. |
| `logs_dir` | `~/.dev-loop/<repo>/logs` | The logs of the gate. |

Notes for `worktrees_dir`:

- The implementer worktrees are at `<dir>/<n>` (`paths.sh worktree <n>`). The gate is at `<dir>/gate`, unless
  `gate_worktree` is set.
- `permissions.sh --apply` adds the directory to `permissions.additionalDirectories`. Auto mode then edits
  there without a prompt.
- Setup writes `../<repo>-worktrees`. Existing sibling worktrees stay where they are.
- The scripts normalize the path as text. They remove `..` and slashes at the end, but they do not resolve
  symlinks.

## Heavy jobs

See [The heavy-job queue](gate-and-merge.md#the-heavy-job-queue).

| Key | Default | Meaning |
|-----|---------|---------|
| `heavy.slots` | `2` | The number of slots for heavy commands on the machine. |
| `heavy.memory_max` | none | The memory cap for each heavy command (systemd `MemoryMax`, for example `"8G"`). |
| `heavy.port_env`, `heavy.port_base`, `heavy.port_step` | none, `8600`, `10` | The port variable for each slot. |
| `heavy.clean_temp`, `heavy.clean_temp_minutes` | `[]`, `120` | The globs of old temporary files (`$USER` is expanded), and their age. |
| `heavy.poll_seconds` | `10` | The time between two tries of a command that waits. |

## Watchdog and stop gate

| Key | Default | Meaning |
|-----|---------|---------|
| `watchdog.stall_minutes` | `30` | The minutes without an event or output before the verdict of `status.sh` is `possibly stalled`. A suite that prints nothing until it ends can look stalled. Increase the value for such a suite. The heartbeat makes sure before it acts. |
| `watchdog.wake_minutes` | `25` | The time to the fallback wake-up of the orchestrator while it waits. See [The heartbeat](status.md#the-heartbeat). |
| `watchdog` | on | `"watchdog": false` turns the heartbeat off. `status.sh` still reads `stall_minutes` (default 30). |
| `stop_gate.require_clean_tree`, `stop_gate.max_blocks` | `true`, `5` | The rules of the Stop hook. Untracked files count only when they are not older than the session. See [The stop gate](gate-and-merge.md#the-stop-gate). |

## Merge and cleanup

| Key | Default | Meaning |
|-----|---------|---------|
| `merge.method`, `merge.delete_branch` | `squash`, `true` | How `merge-train.sh` merges, and whether it deletes the remote branch. |
| `merge.union_files` | `[]` (off) | The append-only logs whose conflicts the gate and the merge resolve, for example `["CHANGELOG.md", "docs/DECISIONS.md"]`. See [Union merge](gate-and-merge.md#union-merge-of-append-only-logs) for the rules. |
| `merge.delete_local` | `true` | `merge-train.sh` also deletes the local branch and its clean worktree after the merge. |
| `merge.rebuildable` | `node_modules dist build target out coverage .venv` and the usual caches | The ignored directories that a merged worktree can lose. See the notes below. |
| `merge.rebuildable_caches` | `node_modules .venv venv __pycache__ .pytest_cache .mypy_cache .ruff_cache .tox .next .turbo .parcel-cache` | The names in `merge.rebuildable` whose files also count one by one. See the notes below. |
| `cleanup.stale_days`, `cleanup.keep_days` | `14`, `30` | The age at which a branch without a PR or an open issue is stale. The time that merged notes and old gate logs stay. |

Notes for `merge.rebuildable`:

- `merge-train.sh` keeps a worktree with any other ignored file.
- It also keeps a worktree with a secret or data file inside these directories. Examples are `.env`, keys,
  certificates and databases, in upper or lower case.
- `id_rsa`, `credentials*` and `secrets*` also count as secrets. The search in a `merge.rebuildable_caches`
  folder skips these names, because vendored code (copied third-party code) uses them.

Notes for `merge.rebuildable_caches`:

- A cache with its own `.gitignore` ignores itself. git then lists its files, not the folder. For this reason,
  the files count one by one.
- Output folders such as `build` or `out` count only as a full folder. If git lists their files one by one,
  the worktree stays.

## Models

| Key | Default | Meaning |
|-----|---------|---------|
| `models.<agent>` | `inherit` | The model for each agent: `haiku`, `sonnet`, `opus`, `fable` or `inherit` (the model of the main session). |

The agents are `implementer`, `code-reviewer`, `test-engineer`, `verifier`, `doc-auditor`, `architect`,
`scenario-writer` and `scenario-judge`. See [Models per agent](#models-per-agent).

## GitHub, identities and guard

| Key | Default | Meaning |
|-----|---------|---------|
| `github.repo` | from the remote URL | `owner/name`. |
| `github.status_context` | `dev-loop/gate` | The name of the commit status for a green gate. `merge-train.sh` posts it in identity mode, or with `github.post_status: true`. |
| `github.feature_patterns` | `feat/* fix/* chore/* docs/*` | The branches of the loop. Implementers can push them (identity rulesets). |
| `github.api_url` | `https://api.github.com` | The address of the GitHub API, for GitHub Enterprise. With another address, `doctor.sh` does not check the remote protection. |
| `github.host` | `github.com` | The host name that `as-role.sh` uses for git credentials. |
| `github.owner_type` | from the GitHub API | `Organization` makes `setup-identities.sh` open the app form of an organization. |
| `identities` | none (mode off) | The identity of each role. See [Identities](identities.md). |
| `guard` | on | `"guard": false` turns the git check of the role guard off. An object (`guard.agents`) keeps it on. See [The git guard](permissions.md#the-git-guard). |
| `guard.agents` | built in | More agent types and their roles for the role guard. It applies to identity mode, not to the scenario isolation. |

## Schedule

See [Schedule](schedule.md).

| Key | Default | Meaning |
|-----|---------|---------|
| `schedule` | none (off) | An object turns the durable schedule on for the SessionStart hook, `status.sh` and `doctor.sh`. |
| `schedule.timezone`, `schedule.days` | the zone of the machine, `7` | The time zone of the schedule (a name in `/usr/share/zoneinfo`, for example `Europe/Berlin`). The number of days ahead for which `check` lists upcoming items. |
| `schedule.windows` | none (tags not checked) | A window name and its `"<days> HH:MM-HH:MM"`, for example `"Mon-Fri 09:30-16:00"`. `add` and `check` warn about an item outside its window. |

## Current-state docs

See [Current-state docs](current-state-docs.md).

| Key | Default | Meaning |
|-----|---------|---------|
| `docs.aspects` | none (docs off; `doctor.sh` notes it) | The name of each aspect, and its file or folder. One or more aspects turn the docs check on. |
| `docs.planned` | none | The planned list. It keeps built and planned work apart. `doctor.sh` notes rows whose ticket is closed. |
| `docs.planned_max_days` | none (off) | `doctor.sh` notes a planned row whose ticket is open longer than this, without a loop branch. `0` is off. |
| `docs.map` | `[]` | Rules `{"paths": [globs], "docs": [aspect names]}`. `*` in a glob also matches `/`. |
| `docs.max_lines` | `1000` | The line budget for each current-state file and journal. `doctor.sh` notes larger files. |
| `docs.journals` | `["docs/DECISIONS.md"]` | The append-only journals that `docs-archive.sh journal` compacts. |
| `docs.prd` | none | The PRD or spec files, a path or a list: the intent. Without it, the intent is the spec that `CLAUDE.md` names. With it, [the PRD changes before the tickets](current-state-docs.md#when-a-requirement-changes). |
| `docs.audit_every` | `10` | The number of merges between two runs of the `doc-auditor`. `doctor.sh` notes when a run is due. |

## Architecture

See [Architecture](architecture.md).

| Key | Default | Meaning |
|-----|---------|---------|
| `architecture.check` | none (off) | The command that prints the dependency edges `<from> <to>` (paths or component names). It turns the architecture ratchet on. |
| `architecture.cards` | `docs/architecture/` | The folder of the component cards. |
| `architecture.baseline` | `docs/architecture/baseline.txt` | The known violations, one on each line, sorted. |
| `architecture.budget` | none | The default `max_lines` for each component. A card can override it. |
| `architecture.cadence` | `20` | The number of merges between two runs of the `architect`. It is also the window of `arch-evidence.sh` when no architect run is recorded. |

These thresholds are for [the merge evidence](architecture.md#the-evidence-signals):

| Key | Default |
|-----|---------|
| `architecture.scatter` | `3` |
| `architecture.growth` | `500` |
| `architecture.co_change` | `75` |
| `architecture.co_change_min` | `3` |
| `architecture.hotspot` | `5` |
| `architecture.cycle` | `3` |
| `architecture.fan_out` | `5` |
| `architecture.review_rounds` | `3` |

## Factory and scenarios

See [Scenarios](scenarios.md).

| Key | Default | Meaning |
|-----|---------|---------|
| `factory` | `collaborative` | The operating mode: `collaborative`, `grey` or `dark`. `grey` and `dark` turn `scenarios` on by default. `grey` asks the user before a [critical decision](scenarios.md#critical-decisions). `dark` makes the decision and reports it, and lets `cleanup.sh --apply` delete closed and stale branches. Any other value counts as `collaborative`, and `doctor.sh` reports it. |
| `release.unattended` | `false` | `true` (the JSON value, not a string) lets the loop make tags and releases (`gh release create` and `new`) without a question, only with `"factory": "dark"`. To change, replace or delete a tag or a release still asks, and so does `gh release upload`. The owner turns it on, and then runs `permissions.sh --apply`. In the other modes, it has no effect. See [The rules and the factory mode](permissions.md#the-rules-and-the-factory-mode). |
| `scenarios` | off (on with `"factory": "grey"` or `"dark"`) | A block turns the scenario store and the scenario stage on. `false` or `null` keeps them off. |
| `scenarios.dir` | `~/.dev-loop/<repo>/scenarios` | The store of the holdout scenarios. |
| `scenarios.run` | none | The command that starts the system for the scenario stage. Its first output line tells how to connect to the system. |
| `scenarios.run_seconds` | `120` | The time that the stage waits for that first line. |
| `scenarios.judge` | the `scenario-judge` agent | The command that judges one scenario and prints its JSON verdict. |
| `scenarios.judge_seconds` | `600` | The maximum time of one judge run. The stage stops a longer run and counts it as invalid. |
| `scenarios.heavy` | `true` | Runs the scenario stage through `heavy.sh`. |
| `scenarios.pass` | `0.8` | The score that each required scenario must get. |
| `scenarios.min_satisfaction` | `0.9` | The mean score that the train must get. |
| `scenarios.sealed` | `0` | The share of scenarios that the stage never reports in detail. |

## Models per agent

Each agent runs on the model that `models` gives. Use a small model for easy work and a large model for hard
work:

```json
"models": { "implementer": "inherit", "code-reviewer": "sonnet", "test-engineer": "sonnet", "verifier": "haiku",
            "doc-auditor": "sonnet", "architect": "opus", "scenario-writer": "opus",
            "scenario-judge": "sonnet" }
```

- The orchestrator gives the model at each start of an agent (the `model` parameter of the Agent tool). This
  parameter has precedence over the `model: inherit` of the agent.
- An agent that is not in the list, or that has `inherit`, uses the model of the main session.
- A resumed agent keeps the model that it started with.
- `doctor.sh` prints the models and reports unknown names.
- The gate and the heavy-job queue are scripts and use no model. The one exception is the default judge of the
  scenario stage: it gives `models.scenario-judge` to `claude --model`.

## Environment variables

| Variable | Meaning |
|----------|---------|
| `DEV_LOOP_CONFIG` | The path of the configuration file. |
| `DEV_LOOP_HOME` | The state directory (default `~/.dev-loop`). |
| `DEV_LOOP_LOCK_DIR` | The directory of the slot locks. |
| `DEV_LOOP_HEAVY_SLOTS` | The number of heavy slots. |
| `DEV_LOOP_NO_JQ=1` | Reads JSON with python3, not with jq. |
| `DEV_LOOP_STOP_GRACE_SECONDS` | The time between SIGTERM and SIGKILL when the gate stops a stage (default 10). |
| `DEV_LOOP_STALL_UNIT_SECONDS` | The length of one `stall_minutes` minute (default 60). It is for tests. |

Other pages describe the variables for one function: [doctor](../README.md#set-up-a-project),
[cleanup](branch-lifecycle.md#worktrees-with-changes) and
[remote protection](permissions.md#the-protection-of-the-remote).

The start of each script gives its exit codes. The `gate` and `merge` skills also give them.
