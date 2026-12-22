# Current-state docs (optional)

You write the spec one time. After that, each ticket changes the system, and no document says what the system
does now. With a `docs` block in `.dev-loop.json`, the loop keeps current-state docs. Each merge keeps them
true.

`<plugin>` is the folder of the installed plugin: see [The plugin path](../README.md#the-plugin-path).

```json
"docs": {
  "aspects": {"features": "docs/features", "architecture": "docs/architecture.md", "operations": "docs/operations.md"},
  "planned": "docs/planned.md",
  "map": [
    {"paths": ["src/api/*", "src/cli.py"], "docs": ["features", "architecture"]},
    {"paths": ["deploy/*"], "docs": ["operations"]}
  ],
  "max_lines": 1000,
  "prd": ["docs/specs/prd.md"],
  "audit_every": 10,
  "planned_max_days": 60
}
```

## The parts

- **An aspect** is one subject, such as features or operations. It names a file, or a folder with an index and
  one file for each area. An aspect describes only what is built. Planned work stays in the tickets and in the
  `planned` list. One exception: the Architecture doc keeps an
  [agreed design](architecture.md#design-before-the-first-ticket) under `## Planned (not built yet)` until the
  code exists.
- **`docs/DECISIONS.md`** is the only history. Its old entries are in `docs/archive/`. See
  [Journals and the archive](#journals-and-the-archive).
- **The map** says which docs describe which code. `paths` are shell globs for the full path in the
  repository. `*` also matches `/`: `src/api/*` includes `src/api/v1/users.py`.
- **`prd`** names one or more PRD or spec files. They are the intent. Without `prd`, the intent is the spec
  that `CLAUDE.md` names. Features is the state.

## The agents

- Each ticket names the sections of the docs that it changes. For a feature, the change to Features comes
  first.
- The implementer changes the docs in the same branch. It writes a `## Docs` section in its notes, which is
  required. The section gives the changes, or `none: <reason>`.
- For the reviewer, a false or missing change to the docs is a MUST-FIX.
- After all the work of a spec merged, the loop archives the spec.

## The docs check

```bash
<plugin>/scripts/docs-check.sh <from> <to> [<notes file>]
```

The check always gives the same result for the same input. Exit 0 is green, 1 is red, 2 is a usage or
configuration error.

It is red when:

- a changed file matches a rule of the map, but none of the docs of that rule changed. A `none: <reason>` line
  in the `## Docs` section prevents this;
- a changed Markdown file has a relative link that does not resolve in `<to>`. The check reads `[x](path)`,
  `[x](path#anchor)`, `[x](<path with spaces>)` and `%20`.

It does not check links with a scheme (such as `https:`), anchors, absolute paths, links in code,
reference-style links, or targets with nested parentheses.

If `<from>` is not an ancestor of `<to>`, the check uses their merge base (the last common commit). Thus
`docs-check.sh origin/main HEAD` judges only the changes of the branch. Each message names the file, the rule
and its docs.

**The gate** runs the check for each branch immediately after the stacking, on the commits of that branch and
with its notes file. A red check ends the train with `TRAIN RED`, before `gate_setup` and the checks, and the
gate names the branch. The gate reads `docs` from the `.dev-loop.json` in the main checkout. Thus a branch
cannot change the rules of its own check.

## The slice loop

When `docs` has at least one aspect, the orchestrator divides the PRD into tickets in small parts, never the
full PRD at the start. Without an aspect, it makes all the tickets of the spec at the start.

1. It keeps the difference between the PRD and Features in the planned list. Each entry links to its ticket.
2. At the start of a session, and when the list is almost empty, it makes tickets for the next part.
3. Each ticket:
   - changes one component where possible (first the interface, then each consumer);
   - fits in the context of one implementer;
   - starts with the change to Features, for a feature;
   - names its `Docs:` and `Components:` in its text.
4. When the ticket merges, its planned entry moves to Features in the same branch.
5. When all the work of a PRD section merged, the section is marked as done or archived
   (`docs-archive.sh spec`).

## When a requirement changes

This applies only with `docs.prd`. Without it, nothing changes.

The PRD is your text. When you give a new requirement, change one or drop one, the loop updates the PRD first, and
then the tickets. You can do this at any time, also while tickets are in work. The full rule is in the
[`dev-loop` skill, section 1c](../skills/dev-loop/SKILL.md). In short:

- **The loop writes only what you asked for.** Its own choices go to `docs/DECISIONS.md`.
- **You see the change.** In `collaborative` and `grey` mode, the loop shows you the exact old and new text, and
  you agree before it merges. In `dark` mode, the loop does not ask. It reports the change when it stops: see
  [Critical decisions](scenarios.md#critical-decisions).
- **The new text replaces the old text**, so that the PRD has no contradictions. `docs/DECISIONS.md` keeps the
  reason.
- **The branch:** a change that one ticket builds, in a section that exists, is in the first commit of that
  ticket. All other changes get their own `docs/` branch first: for example a new feature, a change that another
  ticket or branch also needs, a requirement for later, or a dropped requirement that is not built.
- **An archived section** does not change. The live PRD gets a new section with the same name and a link to the
  archive.
- **Each ticket has a `PRD:` line:** for example `PRD: export` for a feature, and `PRD: none` for bug fixes,
  refactoring and maintenance. The `code-reviewer` compares a feature branch with that section.
- **Before the loop closes a ticket as not planned**, it checks that the PRD holds the intent, or that you
  dropped it.

## The doc audit

The `doc-auditor` agent compares each current-state doc and component card with the code. Where it is safe, it
also compares them with the running system (CLI help, endpoints, configuration keys, jobs).

- It opens one ticket for each difference, with the evidence. Housekeeping goes in its report as a maintenance
  list.
- With `docs.prd`, its report also has a PRD list: feature tickets and built features without a PRD section, and
  PRD sections that contradict Features. The loop asks you about them, because the intent is yours. In `dark`
  mode, the list is in the last message.
- It is read-only because its brief says so. Its tools include Bash, which can write, and the role guard
  covers only GitHub writes.
- It runs every `audit_every` merges (default 10), when the user asks, and before a release.
- Before a release, the orchestrator also compares the planned list and Features with the tickets that merged
  after the last release.
- The orchestrator records each audit in `~/.dev-loop/<repo>/doc-audit.txt` (`paths.sh doc-audit`, one UTC
  time).

## What doctor reports

`doctor.sh` prints the aspects, the planned list, the PRD files and the map. It also:

- reports a missing aspect path or PRD file as `MISSING`;
- notes files and journals over `max_lines`, and map rules that match no tracked file;
- prints the number of merges after the last audit, from the merge ledger and the audit record. At
  `audit_every`, it notes `doc audit due`.

### The planned list

A ticket is never only a reminder. The PRD contains the intent, and the planned list contains only the work in
progress.

`doctor.sh` reads the ticket (`#n`) of each planned row with one `gh issue list` call. It notes a row when:

- its ticket is closed as completed (`move it to Features`);
- its ticket is closed as not planned (`remove the row`);
- its ticket does not exist;
- it has no ticket number;
- with `planned_max_days`, its ticket is open longer than that without a loop branch (`<type>/<n>-*`, local or
  remote). Close the ticket as not planned, and remove the row.

A row is a list item or a row in the body of a table, outside code fences. The rules are those of CommonMark
(the Markdown standard), as for links; a line such as `* * *` is not a row. In a file with a heading that
starts with the word "Planned" (as at the end of `templates/FEATURES.md`), only the rows of that section
count.

These are notes, never `MISSING`. Without access to `gh`, one note says that the rows were not checked.

## Docs maintenance

The auditor finds problems, and a normal implementer corrects them. Immediately after each audit, the
orchestrator opens one `docs: maintenance` ticket. The ticket contains the docs notes of `doctor.sh` at that
time and the maintenance list of the auditor:

- planned rows to move or remove;
- journals over the budget: run `docs-archive.sh journal`, then update `## Standing decisions`;
- finished specs: run `docs-archive.sh spec`;
- at most one oversized doc to split for each ticket.

`doctor.sh` prints its notes on each run, but they become a ticket only after an audit. The loop implements,
reviews and gates the ticket like any other. If there is nothing to do, it skips the ticket. See the
`dev-loop` skill, section 7a.

Stale tickets are closed as not planned, with a comment:

- In collaborative and grey mode, this needs the approval of the user.
- With `factory: dark`, the loop does not ask. It reports the closed tickets when it stops: see
  [Critical decisions](scenarios.md#critical-decisions).
- If the user declines, the row stays, and the next `doctor.sh` run notes it again.

## Journals and the archive

A journal is an append-only Markdown file. Its `## ` headings are its entries, and the newest entry must be
last. `docs.journals` lists the journals (default `["docs/DECISIONS.md"]`).

A journal grows continuously. To keep it short, the oldest full entries move to `docs/archive/` without a
change. The recent entries stay in the live file. Finished specs move to `docs/archive/specs/` in the same
way.

A `## Standing decisions` section at the top lists the decisions that still apply, one line each. Each line
links to its entry, in the live file or in an archive file. The script keeps the section in its place. To keep
it true is the work of an agent: a maintenance ticket with a normal review.

```text
<plugin>/scripts/docs-archive.sh journal [<file>] [--keep <lines>] [--apply]
<plugin>/scripts/docs-archive.sh spec <file> [--no-pointer] [--force] [--apply]
```

**It is a dry run without `--apply`.** It then prints exactly what moves (the lines, each entry heading, the
archive file) and writes nothing. Without `docs` in the configuration, it is a configuration error and changes
nothing.

| Exit | Meaning |
|------|---------|
| 0 | Done, or nothing to do. |
| 1 | Refused. Nothing is written. |
| 2 | A usage or configuration error. |

### `journal`

The command works on `<file>`, else on each journal. A journal over its budget (`--keep`, else
`docs.max_lines`) loses its oldest entries until it is within the budget. A journal within the budget does not
change.

- The entries go to `docs/archive/<NAME>-<first date>--<last date>.md`. The dates come from the first and last
  moved headings (`## 2026-11-05 — ...`). Without a date, the name contains `undated`.
- The text before the first entry and the `## Standing decisions` section stay in place. Only the entries
  before that section move, or the entries after it when it comes first. The newest entry always stays.
- The command refuses a journal whose first dated entry is newer than its last.
- `## ` inside a code fence is not an entry. Fences follow CommonMark, as for links in `docs-check.sh`: only
  the same character closes a fence, with at least the same length. A line with an indent of 4 spaces is not a
  fence.
- It never changes an archive file. If a name is in use, it adds `-2`, `-3`, and so on.
- Before it writes, it puts the archive and the live file together again in a temporary folder. The result
  must be the same as the original, byte for byte (also CRLF and a missing last newline). If not, it writes
  nothing and exits with 1.

### `spec <file>`

- The command moves a finished spec to `docs/archive/specs/`, byte for byte. It leaves one line that links to
  the new location. With `--no-pointer`, it leaves nothing.
- It refuses a file that a docs aspect or `docs.prd` still names, unless you use `--force`.
- It refuses a destination that exists.
- It reports the links to the spec in other Markdown files.

### Links in moved text

The command refuses moved text with a relative link that does not resolve from the archive folder. It names
the link and does not rewrite it. Change the link so that it resolves from both locations, or use a URL. Then
run the command again.

For a journal over the budget, `doctor.sh` prints
`journal docs/DECISIONS.md has <n> lines, over max_lines <m> (compact it: docs-archive.sh journal)`.

## Start to use the docs

Setup proposes the layout, the map and the planned list. For an existing project, it writes the current-state
docs one time, one aspect after the other. The user reviews each one. The templates are
`templates/FEATURES.md` and the "Documentation" section of `templates/CLAUDE.md`.

A project with large, manually written docs can start in small steps, so that the loop never stops (setup step
3b.6):

1. Make the Features file from `templates/FEATURES.md`. Then add `docs` with only the Features aspect and an
   empty `map`. Nothing becomes red, and oversized files are only notes.
2. Split a file that mixes built and planned items. Built items go to Features. Items that are not built go to
   the PRD in `prd`. They go to the planned list only when they have a ticket.
3. Archive the finished specs and compact the journal one time (`docs-archive.sh`, first a dry run, then
   `--apply`). Then write the `## Standing decisions` section.
4. Add the `map` rules, one aspect at a time.
5. Leave the oversized docs to [docs maintenance](#docs-maintenance) tickets, one split for each ticket.

Without `docs`, or without an aspect as in `templates/dev-loop.json`, none of this runs. `doctor.sh` then
prints one note:
`current-state docs off: no docs check, no doc audit, no planned list; adopt them with the setup skill's step 3b`.
It is not a `MISSING` line, so `doctor: ready` does not change.
