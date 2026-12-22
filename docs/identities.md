# Per-role GitHub identities (optional)

By default, everything runs with your own GitHub login, and no setup is necessary. In **identity mode**, each
role has its own GitHub identity. GitHub then enforces the limits of each role, with token permissions and
repository rulesets (rules for branches and tags on the server). Prompts do not enforce them.

`<plugin>` is the folder of the installed plugin: see [The plugin path](../README.md#the-plugin-path).

| Role | Who | Permissions |
|------|-----|-------------|
| implementer | `implementer` agent | Contents write (a ruleset limits it to feature branches), pull requests write (open PRs). It cannot push the base branch, and it cannot approve its own PRs. |
| tester | `test-engineer`, `verifier`, `doc-auditor`, `architect` | Issues write, contents read. It opens tickets and never pushes code. |
| reviewer | `code-reviewer` | Pull requests write (approve or request changes), contents read. |
| gate | only `gate-train.sh` and `merge-train.sh` | Statuses write (the required `dev-loop/gate` status), contents write, merges. |
| orchestrator | main session | Issues write, read for the rest. |

The test-engineer commits its tests locally in the worktree. The implementer identity pushes them.

## Per-role identities in 5 minutes

Before you start:

- Install `openssl` and `curl`.
- Log in to `gh` as an owner or admin of the repository.
- Use your own terminal, not Claude, and go to the repository.

The `setup` skill can print the exact command: ask Claude "set up per-role identities". Then run it:

```bash
<plugin>/scripts/setup-identities.sh
```

1. For each of the 5 roles, a browser tab opens the "Register new GitHub App" form of GitHub. The name and
   permissions are filled in, and there is no webhook. **Click "Create GitHub App".** You do this 5 times.
2. For each app, its install page opens. **Choose "Only select repositories", select this repository, and
   click "Install".** You do this 5 times.
3. The script stores each private key in `~/.config/dev-loop/<owner>/` (mode 0600, only you can read it). It
   writes the `identities` block to `.dev-loop.json`, with only the paths of the keys. Then it prints the plan
   for the rulesets. **Answer `y`** to apply the plan.
4. Commit `.dev-loop.json`.

You can stop the script and run it again. It uses the apps, keys and installations that exist. The apps belong
to the owner, so the next repository of the same owner needs only the install clicks.

| Option | Meaning |
|--------|---------|
| `--roles "implementer reviewer gate"` | Only these roles. |
| `--yes` | Does not ask before it applies the plan. |
| `--no-protect` | Does not set up the rulesets. |

## The rulesets

`<plugin>/scripts/github-protect.sh` creates the rulesets. It is a dry run by default, and `--apply` applies
the plan. You can run it again without a problem: it finds rulesets by name.

**Base branch:**

- A pull request with 1 approval is required.
- A new push removes old approvals. A different identity must approve the most recent push, so the last pusher
  cannot approve.
- Only squash merges are permitted.
- The `dev-loop/gate` status is required, only from the gate app (its integration id).
- The branch must be up to date.
- Force pushes and deletion are not permitted.
- No one can bypass these rules. With `--admin-bypass`, repository admins can bypass them through a PR, for
  emergencies.

**Feature branches** (`feat/*`, `fix/*`, `chore/*`, `docs/*`): only the implementer app and the gate app can
create, update or delete them.

**Other branches:** no one can create a new branch outside the base and the feature patterns.

Thus a PR cannot reach the base branch without the approval of the reviewer identity and the status of the
gate identity. Local actions of an agent cannot change this.

**GitHub plans:** rulesets operate on public repositories with every plan. A private repository needs GitHub
Pro, Team or Enterprise.

## How the scripts use the identities

`<plugin>/scripts/as-role.sh <role> <command...>` runs one command with the credentials of a role.

- It sets `GH_TOKEN` for `gh`. For git, it sets a credential helper and rewrites SSH addresses to HTTPS,
  through `GIT_CONFIG_*` environment variables. These variables exist only for that command.
- The configuration never contains token values. It contains the paths of credential files outside the
  repository.
- Apps get installation tokens with a short life. The script makes them from the private key of the app, with
  `openssl` and `curl`. It keeps them in a cache that only the user can read, until shortly before they
  expire.

| Action | Identity |
|--------|----------|
| Post the status and merge | `gate` |
| Push a feature branch | `implementer` |
| Open a PR (`open-pr.sh`) | `implementer` |
| Submit the review (`gh pr review --approve/--request-changes`) | `reviewer` |

**Exit 9 of `merge-train.sh`:** for a branch behind the base, the script pushes a merge commit, and this can
remove the approval. The script then stops with exit 9.

1. The reviewer makes sure that the merge commit brings in only the base: `git diff <base> <head>` is the
   change of the branch.
2. The reviewer approves again.
3. Run the script again. It merges the head that is already pushed, without a new push.

## Types of identity

- **GitHub Apps** are recommended. Each app has its own permissions and short-lived tokens. It shows as
  `name[bot]` and needs no seat (a paid user place).
- **Machine users** (GitHub accounts for programs) with fine-grained personal access tokens also operate:
  `{"type": "token", "token_file": "..."}`. The bypass lists of rulesets accept apps but not single users.
  Thus, with machine users, only the token permissions protect the feature branches and the source of the
  status.

```json
"identities": {
  "implementer": {"type": "app", "app_id": 123, "installation_id": 456,
                  "key_file": "~/.config/dev-loop/<owner>/implementer.pem"},
  "reviewer":    {"type": "token", "token_file": "~/.config/dev-loop/<owner>/reviewer.token"}
}
```

## The limits

With one OS user, each agent could read each credential file that this user can read. The plugin makes this
more difficult, but it does not prevent it:

- **Deny rules** protect the credential directory and the token cache (`templates/settings.json`).
- **The role guard** (PreToolUse) refuses `git push`, `gh pr create/merge/review`, `gh issue ...` and `gh api`
  writes, unless they run through `as-role.sh` with a permitted role:

  | Agent | Role |
  |-------|------|
  | `implementer` | implementer |
  | `code-reviewer` | reviewer |
  | `test-engineer`, `verifier`, `doc-auditor`, `architect` | tester |
  | main session | orchestrator |

- The guard also refuses the direct use of the gate role, each merge, ruleset or auth command, and each
  mention of the credential paths. With `scenarios`, it also
  [hides the scenario store](scenarios.md#isolation-the-agent-type-guard). It reads shell commands, but it
  cannot see inside scripts that an agent writes.
- **For strong isolation**, run each role as its own OS user or container that has only its own credentials.

The guarantees come from GitHub, not from the local guard. The token permissions decide what each identity can
do. The rulesets decide what can reach the base branch.

**One known gap:** the implementer app has contents write. Thus it could merge a PR that already has the
approval of the reviewer and the status of the gate. This is the same merge that the gate would make.
