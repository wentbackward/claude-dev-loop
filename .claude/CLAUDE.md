# CLAUDE.md — claude-dev-loop

This repository is the dev-loop plugin for Claude Code: an autonomous, test-first, multi-agent development
loop. The loop has tickets, worktree implementers, independent review, a batched merge gate and ordered
merges. The plugin is mostly bash:

- skills and agent briefs in Markdown;
- scripts in `scripts/`;
- hooks in `hooks/`;
- templates in `templates/`.

The source of truth for what the plugin does is the open and closed GitHub issues, plus `README.md` and the
skills. `CHANGELOG.md` records each change.

## Operating mode: autonomous

- Work end to end without asking for approval: ticket, build, test, commit, review, gate, merge.
- The workflow is the `dev-loop` skill of this plugin, installed from the latest release. The released
  version builds the next one. Never edit the installed copy under `~/.claude/plugins/`.
- When the issue is silent, choose the simplest option that fits it. Record it in `docs/DECISIONS.md`, and
  continue.

### Stop conditions (the only reasons to stop and ask)

1. A release. The version number, the tag and the GitHub release happen only on the user's go.
2. Anything outside this repository. Other projects are read-only evidence. Never change their files,
   branches or issues. Never change the user's Claude settings or plugin installs.
3. The issue contradicts itself in a way that changes what users of the plugin rely on.
4. Anything irreversible on GitHub other than the loop's own branch and PR operations. Examples: deleting
   issues, releases or tags, or rewriting `main`.

## Workflow loop

1. **Tickets:** create one GitHub issue per piece of work, with acceptance criteria. Split large features
   into numbered parts (5a, 5b, ...), each its own issue.
2. **Branch per ticket:** `feat/<issue>-<slug>` (or `fix/`, `chore/`, `docs/`), each in its own worktree.
3. **Test first:** write failing smoke or identity tests (`tests/smoke.sh`, `tests/identity.sh`) for each
   behavioural criterion. A criterion phrased as a grep or a file check is verified once, at review.
4. **Targeted checks while implementing:** run `make lint` and the test section you touched, with
   `tests/smoke.sh --section <id or name>` (`--list` names them). Run the section from a fresh `mktemp -d`
   directory with `TMPDIR` set to it. The gate runs `make check` once per batch.
5. **Commits:** small Conventional Commits, each `Refs #<n>`.
6. **Review:** run the `code-reviewer` agent on every branch. Fix every must-fix item. Use a fresh reviewer
   per round until APPROVE.
7. **Gate and merge:** run `gate-train.sh`, then `merge-train.sh`. Never merge red.
8. **Changelog and docs:** every user-visible change gets an entry under `## Unreleased` in `CHANGELOG.md`.
   Update the README and skill text that describe it too. Do both in the same branch.

## Engineering standard

Be pedantic about *correctness and evidence*: exact behaviour, edge cases, contracts, and proof that a change
works. Do not be pedantic about form. Do good engineering, not over-engineering: every test, finding and line
of code must earn its cost.

- **What tests check.** Tests run the scripts, hooks and helpers and check what they do: output, exit status,
  and the files, branches and repositories they change.
- **No source-text tests.** Never write a test that greps a skill, an agent brief, `README.md`,
  `CHANGELOG.md`, `docs/`, a template's prose or a script's source.
- **Text a program reads.** Test it by parsing or executing it, not by grepping it. Examples: a
  `.dev-loop.json` or `settings.json` template, `hooks.json`, the plugin manifests, the section headers
  `tests/smoke.sh --list` reads.
- **Grep criteria.** Acceptance criteria phrased as greps or file checks (a skill names a step, the CHANGELOG
  has an entry) are verified once, at review, and quoted in the report. They do not become permanent tests.
- **Findings.** Every review finding states a concrete failure scenario (input/state -> wrong outcome).
- **Severity** = likelihood x impact.
  - MUST-FIX: a plausible failure with real impact (wrong behaviour, security, data loss, broken contract).
  - SHOULD-FIX: unlikely or low-impact failures.
  - NIT: no failure scenario. Batch nits; never block on them.
- **Test economy.** Write the minimum set of checks that guards the most likely real regressions.
  - Each check's description names the behaviour it guards.
  - Prefer one behaviour check over several narrow ones. A check that cannot fail for a real bug is a cost,
    not a benefit.
  - Put new checks in the section of the script they exercise, runnable alone with
    `tests/smoke.sh --section <id>`.
- **Four kinds of text check stay.** Each guards a safety property that no run of a script can show:
  - The holdout scenarios stay hidden. The coding-agent briefs and prompt templates never name the store. The
    issue lists sealed scenarios only as a count.
  - No skill or brief tells anyone to force-push.
  - Each agent's `tools:` line (config Claude Code reads) grants exactly its expected tools.
  - Section 27b checks that both suites keep their work-dir guard before it runs them nested.
- **Deletion checks.** Checks of a deletion's dangerous direction are behaviour checks, not exceptions, and
  always stay. They cover what cleanup must keep, what the guard must refuse, and what a union merge must not
  lose.
- **Polish backlog.** Findings about tests, comments or docs alone go to the polish backlog once. A review of
  a polish-backlog ticket never creates another backlog ticket.
- Deleting code or tests that add no protection is a valid improvement.

## Engineering rules

- Bash, `set -u`, shellcheck clean (`make lint`). Python helpers only with `python3 -I`, ruff clean.
- **Portable to Linux and macOS:** use bash 3.2 features only. Use no GNU-only tool options (`find -printf`,
  `xargs -r`, `sed -i` without a suffix, `touch -d`, `date -d`). Prefer plain globs, `awk`, `git`.
- Handle JSON through `json_get` and `cfg` in `scripts/lib/common.sh` (jq, else python3).
- Every option is off or backwards compatible by default. A project without the new key behaves as before.
- Anything that deletes:
  - is a dry run by default;
  - is conditional on what was classified;
  - archives first;
  - is tested for the dangerous direction (what must never be deleted).
- Tests run on throwaway repositories with a local bare origin and `tests/fake-gh`. They use no network, no
  real GitHub and nothing outside `$TMPDIR`.
- Write small functions with one job and clear names. Give each function a one-line comment that states
  intent. Leave no dead or commented-out code.

## Secrets and safety

- This repository is public. Put no personal identifiers, private project names, private paths or hostnames,
  account numbers or credentials in tracked files, commits, issues or PRs.
- Describe evidence from other projects without naming them.
- Never read `.env` files or credential files.

## Installing the plugin here

The project enables `dev-loop@claude-dev-loop` (`.claude/settings.json`). On a fresh machine:

1. Add the marketplace at the latest release tag first:
   `claude plugin marketplace add wentbackward/claude-dev-loop@<latest tag>`.
2. Then run `claude plugin install dev-loop@claude-dev-loop --scope project`.

After a release, move the pin to the new tag and run `claude plugin update`.

## Commands you will use

- `make lint` — the fast check (also the Stop hook).
- `make check` — validate, lint, smoke and identity tests (the gate runs it).
- `gh issue list --state open` — ticket status.
