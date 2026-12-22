---
name: doctor
description: Check that this machine and repository are ready for the dev loop, then explain each problem and how to fix it. It checks the prerequisites (git, gh login, jq or python3, flock, systemd scopes), the project config and its resolved paths, the models per agent, the project's permission rules, the marketplace source and pin in the settings, the current-state docs, the component map, and leftovers of a hand-built loop. Use when asked to run the doctor, check the dev-loop setup, or find out why the loop, the gate or a hook is not working.
---

# Doctor

Run it from the project. Any worktree of the project works:

```bash
${CLAUDE_PLUGIN_ROOT}/scripts/doctor.sh
```

It never changes anything. Each line starts with one of these words:

- `ok`: no problem.
- `note`: it works, but look at it.
- `MISSING`: a problem.

The last line is `doctor: ready` or `doctor: <n> problem(s)`.

## Report

1. Start with the verdict: ready, or the number of problems.
2. Then write one line for each `MISSING` and each `note`, with its fix.
3. Leave out the `ok` lines, unless the user asks for them.

**Owner steps.** A fix that changes `.claude/settings.json` or `.claude/settings.local.json` is the owner's
step. The agent may not change its own permissions. Never edit those files yourself. Show the owner one of
these, then wait:

- For the rules that `permissions.sh` adds: the last line of its dry run. That line is
  `! ${CLAUDE_PLUGIN_ROOT}/scripts/permissions.sh --apply` with the plugin's absolute path. The owner runs it
  in the session. The table calls it "the `!` apply line".
- For other fixes: the rule or the entry to move, change or delete.

Common fixes:

| line | fix |
|------|-----|
| `MISSING gh is not logged in` | The user runs `! gh auth login`. It is interactive: never run it for them. |
| `MISSING a git repository` | Run the doctor from inside the project. For a new project, create the repository and its GitHub remote, then run the `setup` skill. |
| `MISSING .dev-loop.json` or `CLAUDE.md` (neither `CLAUDE.md` nor `.claude/CLAUDE.md`) | Run the `setup` skill of this plugin. |
| `MISSING "checks"` | Add the full checks to `.dev-loop.json` (see `templates/dev-loop.json`). |
| `MISSING git remote <name>` | Set `remote` in `.dev-loop.json`, or add the remote. |
| `MISSING models.<agent>` | Use `inherit`, `haiku`, `sonnet`, `opus` or `fable`. |
| `MISSING .claude/agents/<agent>.md shadows ...` | Do the `setup` skill's "Migrate a hand-built loop" step. |
| `note project <event> hooks` | Compare them with the plugin's hooks. The owner deletes the entries that are copies (same step). |
| `note <n> agent worktrees` | Remove the merged ones (same step). Ask first, and save uncommitted work. |
| `note ... train/replay refs ..., ... merged branches still local` | Run `cleanup.sh` (dry run), then `--apply`. |
| `note <n> local branches` | Run `cleanup.sh` (dry run): it classifies them. Delete closed or stale branches only on the user's OK, unless `factory` is `dark`. |
| `note permissions: no .claude/settings.json` or `note permissions: no allow list` | Do the `setup` skill's Permissions step. Run `permissions.sh` (dry run). Then the owner runs `! ${CLAUDE_PLUGIN_ROOT}/scripts/permissions.sh --apply` (the dry run's last line, with the absolute path). |
| `note permissions: the allow list lacks the project commands: ...` or `lacks <n> of the loop's rules` | `fast_check` or `checks` changed, or the plugin moved. The owner runs the `!` apply line that the note names. |
| `MISSING worktrees: <dir> is outside the working directory and not in permissions.additionalDirectories` or `MISSING notes: <dir> ...` | The owner runs the `!` apply line that the line names. It adds the directory to `.claude/settings.local.json`. |
| `MISSING worktrees: <n> loop worktrees outside the working directory ...` | Set `"worktrees_dir": "../<repo>-worktrees"` in `.dev-loop.json`. Then the owner runs the `!` apply line that the line names. Existing worktrees stay where they are. |
| `MISSING worktrees_dir: <dir> holds the project` | Use a dedicated directory such as `../<repo>-worktrees`, never the project's parent. |
| `note worktrees: <n> loop worktrees of the old layout ...` | Do nothing: they finish where they are. In auto mode, edits there ask until they merge. |
| `MISSING permissions: deny rule <rule> in <file> blocks "<command>"` | The loop runs that command. Remove or narrow the deny rule in the project's settings file. |
| `MISSING permissions: deny rule <rule> in <file> blocks "<command>": no release can be made ...` | The rule denies `git tag`, `gh release` or a tag push. Move it to `ask` in that file. The template asks, because releases happen on the owner's go. |
| `note permissions: the ask rules do not fit this version and the <mode> mode: <n> to add, <m> to remove ...` | The plugin was updated, or the mode changed. Show the owner the dry run of `permissions.sh`. The owner runs the `!` apply line that the note names. |
| `note permissions: the git guard does not work here ... nothing stops a push of <base> or of a tag ...` | Correct `python3` (3.9 or later), or remove `"guard": false`. If the user wants no guard, the owner adds one ask rule of the plugin again and runs the `!` apply line. |
| `note permissions: release.unattended has an effect only with "factory": "dark" ...` | Remove the key, or change the mode. Only the user decides this. |
| `note permissions: ask rule <rule> in <file> stops "<command>" ... (this version and mode do not need it ...)` | `permissions.sh` wrote the rule. The owner runs the `!` apply line that the note names, which removes it. |
| `note permissions: ask rule <rule> in <file> stops "<command>" ... (narrow it ...)` | The rule asks for a command that the loop runs. Ask beats allow, so auto mode stops every time. The owner narrows the rule in that file, e.g. to the paths it guards. A `... matches inside other words` remark means a leading `*` before a short word: `*go` also catches `cargo`. |
| `note permissions: ask rule <rule> in <file> matches "<command>", a command the gate or the format hook runs outside the Bash tool ...` | The rule matches only `gate_setup`, `affected` or `format`. The gate and the format hook run these without the Bash tool. The rule stops auto mode only when an agent runs that command itself through the Bash tool. The owner narrows it the same way. |
| `note remote protection: <base> on <repo> does not require a pull request, ...` or `release tags (v*) on <repo> are not protected against creation, update, deletion` (also `... for the current gh login (it can bypass ruleset "<name>")` or `admins can push past ...`) | The remote's branch and tag protection is the boundary. The git guard and the permission rules are only tripwires. The owner adds two rulesets, both without a bypass for the loop's login. (1) A branch ruleset (or branch protection that includes administrators) that requires a pull request and blocks force pushes and deletion. (2) A tag ruleset for `refs/tags/v*` with the creation, update and deletion rules. The owner does it at the settings page that the note names, or with `gh api -X POST repos/<repo>/rulesets`. Never apply it for them. |
| `note remote protection: ... could not be checked (...)`, `... is not a GitHub remote` or `github.api_url is ...` | Nothing is wrong with the loop. `gh auth login` (the user) or the owner's access lets doctor read the rules. A hung call stops after `DEV_LOOP_GH_TIMEOUT` seconds. On `the bypass of ruleset "<name>" could not be read` (no or an unknown `current_user_can_bypass`) or `a rule ... names no ruleset`, the owner checks that ruleset's bypass list. Otherwise (GitHub Enterprise too) the owner checks the repository's rules by hand. |
| `note permissions: allow rule <rule> in <file> is a wildcard: <reason>` | The rule permits a runner, an interpreter or a destructive git command with any arguments. List the exact forms in `"targeted"`: the guard checks their arguments. Then the owner runs the `!` apply line and removes the wildcard from that file. |
| `note permissions: targeted "<entry>" not written: <reason>` | The entry is not an accepted runner form (it is a path, an interpreter, a shell, `npx`, git, a bare `make` or `npm run`), or it has an argument that is not on the runner's safe list. Replace it with an accepted prefix (`"make test"`, `"go test ./"`, `"python -m pytest tests/"`). |
| `note no fast_check: ...` | Do the `setup` skill's step 2a: propose a linter and its command from `${CLAUDE_PLUGIN_ROOT}/docs/quality-tools.md`. Install nothing before the user agrees. |
| `note current-state docs off: ...` | Nothing is wrong. To adopt the docs, do the `setup` skill's step 3b (gradual adoption for large existing docs). |
| `MISSING docs aspect <name>: <path> does not exist` | Create the doc (the `setup` skill's step 3b), or fix the path in `docs.aspects`. |
| `MISSING docs.map rule <n>: "<name>" is not in docs.aspects` | Name a configured aspect, or add the aspect. |
| `note <file> has <n> lines, over docs.max_lines` | Split it into an index and one file per area. |
| `note journal <file> has <n> lines, over max_lines <m>` | Compact it in a `docs/` ticket: `docs-archive.sh journal` (dry run), then `--apply`. |
| `note docs map rule <n> (...) matches no tracked file` | Fix the globs (`*` also matches `/`), or remove the rule. |
| `MISSING docs.prd: <path> does not exist` | Fix the path in `docs.prd`, or remove a PRD that was archived. |
| `MISSING docs.audit_every: ...` | Set a positive number of merges (default 10). |
| `MISSING docs.planned_max_days: ...` | Set a whole number of days. Use `0` (or no key) to keep the age check off. |
| `note planned row #<n>: ticket closed, move it to Features` | Move the entry to Features: it was built. |
| `note planned row #<n>: ticket closed as not planned, remove the row` | Remove the row. The PRD keeps the intent. With `docs.prd` and scenarios, then switch off its scenarios (the `dev-loop` skill's section 1c). |
| `note planned row #<n>: open <d> days with no branch ...` | Close the ticket as not planned and remove the row, or slice it now. With `docs.prd`, first check that the PRD holds the intent (the `dev-loop` skill's section 1c). |
| `note planned row #<n>: no such ticket` | Link the row's real ticket (an issue, not a PR). |
| `note planned row at <file>:<line> has no ticket number` | Open its ticket and link it, or move the item to the PRD. If the user did not give the item, first follow the `dev-loop` skill's section 1c. |
| `note planned rows not checked` | The user runs `gh auth login`. Then run the doctor again. |
| `MISSING doc audit marker ...` | Write one UTC time to it: `date -u +%Y-%m-%dT%H:%M:%SZ >"$(paths.sh doc-audit)"`. |
| `note doc audit due` | Run the `doc-auditor` (the `dev-loop` skill's section 7a). Then record the audit as the note says. |
| `MISSING architecture: <card>: ...` | Fix the card's header (see `templates/COMPONENT.md`). |
| `MISSING architecture: architecture.check failed ...` | Run the command by hand in the project and fix it. |
| `MISSING architecture.cards: ... does not exist` or `no component cards` | Do the `setup` skill's step 3c, or fix `architecture.cards`. |
| `note component over its line budget` | Split the component, or raise its `max_lines` with a reason in the decisions log. |
| `note no component: <path>` | Add the path to a card's `paths`, or leave it out of `architecture.check`. |
| `note architecture baseline: <n> entries` | These are known violations. Each ticket that fixes one removes it. |
| `note architect due` | Run the architecture review (the `dev-loop` skill's section 7b). Then record the run as the note says. |
| `MISSING architecture.<threshold>: ...` | Set a whole number (`cadence` at least 1). The defaults are in the README. |
| `MISSING architect marker ...` | Write one UTC time to it: `date -u +%Y-%m-%dT%H:%M:%SZ >"$(paths.sh architect)"`. |
| `MISSING scenario <file>: <reason>` | Fix the scenario's front matter or body (see `templates/scenario.md`). Give a duplicate id a new id. |
| `MISSING scenarios.<key>: ... is not a number from 0 to 1` | Set `pass`, `min_satisfaction` or `sealed` to a share such as `0.8`. |
| `note schedule: overdue since <time>: ...` | A scheduled item was not done on its day. Do it now (the `dev-loop` skill, section 0a), then run `schedule.sh done <line>`. If it no longer applies, mark it done. |
| `note schedule: line <n> of <file> is not an item ...` | Fix the line by hand (`- YYYY-MM-DD HH:MM \| #ticket \| window \| what`), or remove it. |
| `MISSING schedule.timezone: ...` | Set a zone name under `/usr/share/zoneinfo` such as `Europe/Berlin`, or `""` for the machine's zone. |
| `MISSING schedule.days: ...` | Set a whole number of days (default 7). |
| `MISSING schedule.windows.<name>: window <name> is not ...` | Write the window as `<days> HH:MM-HH:MM`, e.g. `Mon-Fri 09:30-16:00`. Days are `daily`, `Mon` to `Sun`, ranges, or comma lists. |
| `note schedule: line <n> uses window <tag>, which schedule.windows does not name` | Add the window to `schedule.windows`, or retag the item (edit the line, or `done` it and `add` it again). |
| `note scenario store ... does not exist yet` | Create the folder (`paths.sh scenarios`) and add scenarios written from the spec. |
| `note the scenario store ... is inside the repository` | Move it outside every worktree (the default is `~/.dev-loop/<repo>/scenarios`). |
| `MISSING factory: "<value>" is not collaborative, grey or dark` | Until it is correct, the loop works as `collaborative`. Set `"factory"` to `collaborative`, `grey` or `dark`, or remove it (collaborative). |
| `MISSING factory <mode>: no scenario store with a valid required scenario` (`grey` or `dark`) | Do step 3d of the `setup` skill: write scenarios from the spec, at least one `required: true`. Or set `"scenarios": false`. |
| `factory <mode>, scenarios on\|off (preset\|explicit\|default)` | Information: where the scenarios setting came from (the grey or dark preset, the config, or the default). |
| `MISSING marketplace <name>: the <scope> settings entry (<source>) does not match the configured marketplace (...)` | `marketplace add` fails until they match. The user runs the `claude plugin marketplace add <source>` that the line names, because it is outside the repository. Or change that entry's `ref` and add the marketplace from that ref. |
| `note marketplace <name> is in the <scope> settings but not added yet: ...` | The user runs the `claude plugin marketplace add` command that the note names, then installs the plugin. |
| `note marketplace <name> is pinned to <ref>, older than the installed plugin <version>` | Move the entry's `ref` to the tag that the note names. Add the marketplace from it. Then run `claude plugin update dev-loop@claude-dev-loop` (the README's Install section). |
| `marketplace <scope> settings: <source>`, `configured: ...`, `installed: ...` | Information: the entries found, the marketplace that Claude Code configured, and the installed version. Without entries, nothing prints. |
| `note jq`, `flock` or `systemd` | Optional: install it, or accept the fallback that the note names. |
| `note TMPDIR ...` or `MISSING TMPDIR ...` | The filesystem of TMPDIR (default `/tmp`) has under 10% (note) or 2% (MISSING) free space or inodes. Agents stop when it is full. Free some space. Leftover `dev-loop-smoke.*` / `dev-loop-identity.*` dirs of red test runs can go once no test runs. |

Fix only what the user asks you to fix. Get the user's OK before you do anything that deletes files, worktrees
or memories. After a fix, run the doctor again and report the new verdict.
