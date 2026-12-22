# Quality tools (optional)

This page helps you to select a linter and other quality tools. The `setup` skill uses it to make its
proposal. The scripts of the plugin know none of these tools: they only run the commands that you put into
`.dev-loop.json`.

**A small project needs only a linter and tests.** Add another tool only when it finds errors that matter to
you. All tools other than the linter are off until you select them.

How to select:

1. Find the languages of the repository. Ignore the rows for other languages.
2. If there is no linter, propose one from [Linter rules](#linter-rules). If there is one, keep all its rules.
3. For each other tool, read "Not worth its cost" first. Then put it in its [place](#the-three-places).
4. If the tool reports old findings, start with a [baseline](#start-with-old-findings).

The commands are for a tool that is installed. In a project with uv, put `uv run` in front of a Python
command. `<plugin>` is the folder of the installed plugin: see
[The plugin path](../README.md#the-plugin-path).

## The three places

| Place | Use it for | Examples |
|-------|------------|----------|
| `fast_check` | A check that takes seconds. It also runs at each stop of the session. | format, linter |
| `checks` (the gate) | A check that gives the same result for the same code, and that must stay green. | type check, tests with coverage, dead code, gosec |
| periodic | A slow run, or a result that a person must judge. | mutation tests, churn, dependencies with known errors |

For periodic work, add an item to the [schedule](schedule.md). An item occurs one time: after each run, add the
next item. A finding that matters becomes a ticket.

## Linter rules

Place: `fast_check`. Start with the default rules. Then add one group at a time, and look at what it finds.

| Language | Command | Rules to start with | Then add | See the active rules |
|----------|---------|---------------------|----------|----------------------|
| Python | `ruff check .` | the defaults | `extend-select = ["B"]` (likely bugs) in the `lint` settings | `ruff check --show-settings <file>` |
| JavaScript, TypeScript | `npx eslint .` | `js.configs.recommended`; for TypeScript also `tseslint.configs.recommended` | single rules for errors that your reviews find | `npx eslint --print-config <file>` |
| Rust | `cargo clippy -- -Dwarnings` | the defaults | single `pedantic` lints, not the full group | the `[lints]` tables in `Cargo.toml`, and `#![warn(...)]` lines |
| Go | `go vet ./... && staticcheck ./...` | the defaults | - | `checks` in `staticcheck.conf` |

- **Ruff:** use `extend-select`, because `select` replaces the defaults. Since version 0.16.0, the defaults
  contain many more rules, also a part of `B`. An older version has a small default set.
- **Clippy:** `cargo clippy` alone only prints warnings. `-Dwarnings` makes them errors, also the warnings of the
  compiler. If clippy takes more than some seconds, put it into `checks`.
  - Before Cargo 1.97, use the command in the table. It makes the build cache invalid, so builds can be slower.
  - From Cargo 1.97, use `CARGO_BUILD_WARNINGS=deny cargo clippy`. An older Cargo ignores this variable and
    prints no message: the check then stays green with warnings. Look at `cargo --version` first.
- **ESLint:** a rule at the level `warn` does not make the command fail. Set the rule to `error`. As an
  alternative, add `--max-warnings 0`, but then you cannot put old findings of that rule in a
  [baseline](#start-with-old-findings).
- **Go:** `go vet` has no baseline. Correct its findings before you add it to `fast_check`.

**Not worth its cost:** a style rule for something that the formatter already corrects, and a rule that you must
suppress at most places. Do not turn on all rules at once.

## Security rules

| Language | Tool | Command or setting | What it finds | Not worth its cost |
|----------|------|--------------------|---------------|--------------------|
| Python | ruff `S` rules | `extend-select = ["B", "S"]` | risky calls, for example `exec` | A script that gets no input from other persons. |
| JavaScript, TypeScript | eslint-plugin-security | add `pluginSecurity.configs.recommended` to the ESLint configuration | risky patterns in Node.js code | A small tool. The plugin finds many false positives, as its own documentation says. Use it for a server with input from users. |
| Rust | cargo-audit | `cargo audit` | dependencies with known errors | A project with few dependencies and no users. |
| Go | gosec | `gosec ./...` | risky calls and settings | A command-line tool that only you use. |

- The security rules of ruff and ESLint run with the linter, so they go into `fast_check` with it.
  Put gosec into `checks`.
- Ruff `S101` refuses each `assert`. Ignore it for the test files with `per-file-ignores`.
- The recommended rules of eslint-plugin-security have the level `warn`. Set those that you want to `error`. See
  the ESLint note above.
- Clippy has no group for security. Its default rules are sufficient to start.
- **`cargo audit` is periodic, not a gate check.** It gets the list of known errors from the network. The same
  code can thus get a different result tomorrow, and a branch that did not cause it becomes red.

## Coverage

Place: `checks`. The command runs the tests, so it replaces the plain test command.

| Language | Command | How to set the limit |
|----------|---------|----------------------|
| Python (pytest-cov) | `pytest --cov=. --cov-branch --cov-report=term-missing` | `--cov-fail-under=<n>` |
| JavaScript, TypeScript (Vitest) | `npx vitest run --coverage` | `coverage.thresholds` in the Vitest configuration |
| JavaScript, TypeScript (Jest) | `npx jest --coverage` | `coverageThreshold` in the Jest configuration |
| Rust (cargo-llvm-cov) | `cargo llvm-cov` | `--fail-under-lines <n>` |
| Go | `go test -coverprofile=coverage.out ./...` | a small script that reads the total of `go tool cover -func=coverage.out` |

- **Coverage shows which code ran.** It does not show that a test checks the result.
  [Mutation tests](#mutation-tests) show that.
- **Start the limit at the present value**, rounded down. Increase it when the coverage increases. Do not set a
  high number as a goal: agents then write tests that run code and check nothing. To decrease the limit is a
  [critical decision](#the-baseline-only-becomes-shorter).
- With `--cov=.`, the test files can count too. Use `--cov=<package>` for only your code.
- Vitest needs the package `@vitest/coverage-v8`.
- Go counts statements, not branches. In Rust, `--branch` is unstable and needs the nightly toolchain.

**Not worth its cost:** a limit for a prototype, or for code that only connects other parts. The report without
a limit is then sufficient.

## Dead code

Place: `checks`.

| Language | Tool | Command | What it finds | Not worth its cost |
|----------|------|---------|---------------|--------------------|
| Python | vulture | `vulture <package>/ --min-confidence 100` | arguments that are not used, and code that cannot run. Without the option, it also finds functions and classes, with more false positives. | A small script. Without the option: a framework that calls your code by name. |
| JavaScript, TypeScript | knip | `npx knip` | files, exports and dependencies that are not used | A project with a few files. |
| Rust | the compiler | the clippy command above | items that are not used and not exported (`dead_code`) | It has no extra cost. |
| Rust | cargo-machete | `cargo machete` | dependencies that are not used. It is fast, but not precise. | A project with few dependencies. |
| Go | deadcode | `deadcode ./...` | functions that no `main` function can reach | A library: the tool needs a `main` package. |

`deadcode` exits with 0 when it finds dead code. For a check that becomes red, use this command:

```bash
out=$(deadcode ./...) && if [ -n "$out" ]; then echo "$out"; exit 1; fi
```

Look at each finding before you delete code. These tools do not see each use, for example a call by name.

## Mutation tests

A mutation tool makes a small change (a mutant) in the code and runs the tests. If the tests stay green, the
mutant survived: no test checks that behaviour.

Place: periodic. Mutation tests are slow, so they are not in the gate by default. Limit each run to the changed
files or to an important module. Run it through the [heavy-job queue](gate-and-merge.md#the-heavy-job-queue):

| Language | Tool | Command |
|----------|------|---------|
| Python | mutmut | `<plugin>/scripts/heavy.sh mutmut run "<module>*"` |
| JavaScript, TypeScript | Stryker | `<plugin>/scripts/heavy.sh npx stryker run --mutate 'src/<folder>/*.ts,!src/<folder>/*.spec.ts,!src/<folder>/*.test.ts'` |
| Rust | cargo-mutants | `git diff <remote>/<base>...HEAD ><diff file>`, then `<plugin>/scripts/heavy.sh cargo mutants --in-diff <diff file>` |
| Go | - | This page has no tool for Go. |

- Stryker: `--mutate` replaces the default list, which leaves out the test files. Thus exclude them in the
  command, as above. Use the file extension of the project, for example `.js` or `.tsx`.
- cargo-mutants:
  - The command in the table is for a ticket branch. On the base branch, that diff is empty, and the run tests
    nothing. For a periodic run there, use `git diff <commit of the last run> HEAD ><diff file>`, and write the
    commit of each run into the next schedule item. As an alternative, select the important module with
    `cargo mutants --file <path>`.
  - Use a new diff file for each run, outside the project, for example from `mktemp`. Two runs at the same time
    must not share a file.
- Look at each mutant that survived. Each one that matters becomes a ticket for a better test. Ignore a mutant
  that changes nothing important, for example a log text.
- Do not set a mutation score as a goal.
- The tools write reports into the project. Add those folders to `.gitignore`.

**Not worth its cost:** a project with low coverage (write the tests first), slow tests, or code without
important rules. Mutation tests are useful for calculations, permissions, money and data formats.

## Churn: files that change often

Churn shows where errors and merge conflicts are likely. Place: periodic.

- **With `architecture` in `.dev-loop.json`:** do not add a second measurement. `arch-evidence.sh` already
  prints these files as `hotspot`. See [Architecture](architecture.md).
- **Without it**, use this command:

  ```bash
  git log --format=format: --name-only | grep . | sort | uniq -c | sort -rn | head -20
  ```

**Not worth its cost:** a repository with a short history. A changelog or a lock file is often at the top. That
is not a problem.

## Start with old findings

A new tool can report many old findings. Do not correct them all first, and do not leave the check red. Accept
the present findings in a **baseline** (a stored list of known findings), and commit it. The check then stops
only new findings. Correct the old ones in small tickets.

| Tool | How to accept the present findings |
|------|-------------------------------------|
| ruff | `ruff check . --add-noqa` adds a `noqa` comment to each line with a finding. |
| ESLint | First set the rules to `error`: ESLint does not suppress a rule at the level `warn`. Then `npx eslint . --suppress-all` writes `eslint-suppressions.json`. After a correction, run `npx eslint . --prune-suppressions`, because an entry that is not necessary makes ESLint fail. |
| vulture | `vulture <package>/ --min-confidence 100 --make-whitelist >vulture_whitelist.py`, then check with `vulture <package>/ vulture_whitelist.py --min-confidence 100`. See the vulture notes below. |
| knip | `npx knip --suppress-all` writes `.knip-suppressions.json`. `npx knip --prune-suppressions` removes entries that are not necessary. |
| clippy | In `Cargo.toml`, set each lint with findings to `allow`: a clippy lint in `[lints.clippy]`, and a lint of the compiler (for example `dead_code`) in `[lints.rust]`. In a workspace, use `[workspace.lints.clippy]` and `[workspace.lints.rust]` in the root file, and `workspace = true` below `[lints]` in each member. |
| go vet | It has no baseline. Correct its findings first. |
| staticcheck | Add `//lint:ignore <check> <reason>` above the line, or remove the check with `checks` in `staticcheck.conf`. |
| gosec | Add `#nosec <rule> -- <reason>` to the line, or use `-exclude=<rule>`. |
| cargo-machete | Add the dependency to `ignored` in `[package.metadata.cargo-machete]`. |
| coverage | The limit at the present value is the baseline. |

- vulture:
  - Delete the code that cannot run first. vulture writes it into the whitelist only as a comment, so the check
    stays red.
  - Exclude the whitelist from the linter and the type checker. It contains names without a definition, which ruff
    reports as `F821`.
    - ruff: `extend-exclude = ["vulture_whitelist.py"]` at the top level of its settings (`[tool.ruff]` in
      `pyproject.toml`).
    - mypy: `exclude = ['vulture_whitelist\.py$']` in `[tool.mypy]`. This is a regular expression.
    - pyright: add `vulture_whitelist.py` to `exclude`.
- ESLint and knip need a version that has these options. If yours does not, update the tool first.
- A rule that is off for the full project (clippy, `staticcheck.conf`, `-exclude`) also hides new findings. Turn
  such rules on again, one at a time.
- `deadcode` has no baseline on this page. Delete the old dead code first, or run the tool periodically.

### The baseline only becomes shorter

These changes make a gate rule weaker: to add to a baseline later, to turn a rule off, and to decrease a limit.
Each one is a critical decision. See section 8b of the [`dev-loop` skill](../skills/dev-loop/SKILL.md). The
first baseline, when you add the tool, is part of your choice of the tool.
