# Architecture (optional)

Agents add dependencies where the code suggests them. After some time, all parts of a codebase depend on each
other. With an `architecture` block in `.dev-loop.json`, each component has a card. The card says what the
component owns, its layer, and what it can use. The gate then keeps each new dependency inside these rules.

This check is a **ratchet**: without a written reason, the list of known violations can only become
shorter.

`<plugin>` is the folder of the installed plugin: see [The plugin path](../README.md#the-plugin-path).

```json
"architecture": {
  "cards": "docs/architecture/",
  "check": "python3 tools/import_edges.py",
  "baseline": "docs/architecture/baseline.txt",
  "budget": 8000
}
```

Without `architecture.check` (empty in `templates/dev-loop.json`), none of this runs.

## Component cards

A component card is one Markdown file for each component, in the `cards` folder. Make it from
`templates/COMPONENT.md`. The scripts read the header. The text after it is free (responsibility, public
interface):

```
---
component: storage
layer: 0
kind: component        # or: composition-root; service, job, store (run-time components)
paths: src/app/storage/* src/app/catalogue.py
depends_on: instruments
max_lines: 8000
---
```

| Header | Meaning |
|--------|---------|
| `layer` | A number. 0 is the bottom. A dependency must not go up to a higher layer. |
| `paths` | Globs for the paths in the repository. `*` also matches `/`. A file belongs to the card with the longest glob that matches. |
| `depends_on` | Optional. When the line is there, also when it is empty, a dependency on any other component is a violation. |
| `kind` | See below. |
| `max_lines` | Overrides `budget`. Without both, the component has no budget. |

The kinds are:

- `component`: a normal component.
- `composition-root`: code that connects the components, such as an entry point, the CLI, the job runner or
  the wiring of the application. It can depend on all lower layers, and its card does not have to list them.
  The scripts do not flag its fan-out (the number of its dependencies).
- `service`, `job` and `store`: run-time components (a process, a scheduled job, a data store). The check
  treats them as normal components. `arch-evidence.sh` reports two of them that are connected in code.

A Markdown file whose first line is not `---` is not a card (for example an index). Two cards with the same
`paths` glob are a broken card.

## The check command

`check` is your own command, for example an `ast` scan, import-linter or dependency-cruiser. It runs in the
root of the repository. It prints one edge on each line, `<from> <to>`, as repository paths or component
names. The plugin contains no dependency tool.

```bash
<plugin>/scripts/arch-check.sh <ref>
```

This script reads the cards at `<ref>` and runs `check` in a checkout of `<ref>`. It uses this worktree when
the worktree is at `<ref>` and no tracked file is changed. If not, it uses a temporary worktree. The same
input always gives the same result.

| Exit | Meaning |
|------|---------|
| 0 | Each violation is in the baseline. |
| 1 | A new violation, or an error at `<ref>` such as a broken card or a `check` that fails. |
| 2 | A usage or configuration error. |

It prints one line for each violation, as `new` or `known`:

| Line | Meaning |
|------|---------|
| `upward A -> B` | A depends on a higher layer. |
| `undeclared A -> B` | The card of A does not list B. |
| `cycle A B C` | A group of components that depend on each other. It prints one time, with sorted members. |
| `budget A <lines>/<max>` | The tracked text files of the component have too many lines. |

A baseline entry that does not occur any more prints as `fixed ... (remove it from the baseline)`. A file
without a component is a note.

## The ratchet

- `<plugin>/scripts/arch-check.sh --baseline [<ref>]` writes the current violations to the baseline file,
  sorted. Commit this file.
- A budget entry stays known while the component does not become larger than its size in the baseline.
- In the gate, a branch can add baseline entries only with a reason under `## Architecture` in its notes. Thus
  the baseline normally only becomes shorter.

These changes also need a reason under `## Architecture`:

- **A change in a card header that hides violations.** Examples are a new name in `depends_on`, a higher
  `max_lines` or `layer`, narrower `paths`, or a new composition root.
  - `<plugin>/scripts/arch-check.sh --loosened <from> <ref>` judges the code of `<ref>` with the cards of
    `<from>`. It lists what the cards of `<ref>` hide (exit 1).
  - When no header changed, it does not run `check`.
  - The violations of a renamed or removed component show there under its old name.
- **A change in the `architecture` block of `.dev-loop.json`**, because the gate reads the configuration of
  the main checkout. The gate compares the block as JSON with sorted keys. A change of format only is not a
  change.

### Placeholders are not reasons

These rules apply to `## Architecture` and to [`## Config`](gate-and-merge.md#the--config-reason):

- `none`, `n/a`, `TODO`, `-`, `not applicable`, `nope`, `no reason`, `not relevant` and similar words are not
  a reason.
- A repeated placeholder is not a reason: `none none`.
- A placeholder with filler words is not a reason: `none yet`, `not needed for now`.
- A placeholder with punctuation is not a reason: `none: ...` (the placeholder in the notes template),
  `none (...)`.
- A sentence such as `none of the edges ...` is a reason.
- A placeholder word, a comma and at least three more words are a reason: `No, the check was redundant`.

The filter stops only lazy placeholders; `ok` or `see above` pass it. The reviewer reads each reason.

## The gate

The architecture stage runs after `gate_setup` and before the checks:

1. It applies the rules for the baseline and the cards to each branch.
2. It runs `arch-check.sh` on the top of the train.
3. The top can be red, or it can report as fixed a baseline entry that occurred at the base. The gate then
   checks the train ref of each branch, in order.
4. It names the branch (`arch-check red for <branch>`), with the new lines that it brings or the fixed entries
   that it keeps. The train ends `TRAIN RED`.

The branch that corrects a violation must also remove its baseline entry. If not, a later branch could bring
the violation back as known. An entry that was already out of date at the base is only reported.

The configuration comes from the `.dev-loop.json` in the main checkout. The cards and the baseline come from
the branch.

## Doctor and the agents

`doctor.sh` prints the components by layer, with their sizes and budgets. It reports a broken card or a
`check` that fails as `MISSING`. It notes components over the budget, files without a component, and the size
of the baseline.

- **Tickets:** each ticket names its components. Where possible, it changes one component: first the
  interface, then the consumers.
- **The implementer** keeps the cards true. It adds a new dependency only through the cards, or gives the
  reason under `## Architecture`.
- **The reviewer** treats a false card as a MUST-FIX. An exception for a new upward dependency is also a
  MUST-FIX. The solution is an interface that the lower layer defines.
- **Setup** makes the first component map from the code. It asks the user to approve the boundaries and
  layers, and it records the baseline.

## Merge evidence and the architect

The ratchet keeps new code inside the cards. The `architect` agent asks whether the cards are still correct.
It uses evidence, not impressions.

### The merge ledger

For each merge, the [ledger](branch-lifecycle.md#the-merge-ledger) records:

- the `files` that changed, compared with the base of the replay;
- their `components`, from the cards of the merged head;
- the `lines` added and deleted;
- the `review_rounds`: a `Review rounds: <n>` line in the notes file, else one plus the number of
  `## Review fixes` headings;
- the `ticket`: the `Closes #n` in the notes, else the number in the branch name.

Older lines stay valid. For a line without `files`, `arch-evidence.sh` reads them from the merge commit.

### The evidence signals

```bash
<plugin>/scripts/arch-evidence.sh [--since <n> | --since <time>]
```

The script reads the ledger, the cards, the edges of `check` and git. It is read-only, and the same input
always gives the same result. By default, the window is the merges after the last architect run, else the last
`cadence` merges. It prints the window, a summary table and one line for each finding.

| Exit | Meaning |
|------|---------|
| 0 | No signal is over its threshold. |
| 1 | A signal is over its threshold, or there is an error in the cards or the check command. |
| 2 | A usage or configuration error. |

| Signal | Finding | Threshold (`architecture.*`, default) |
|--------|---------|----------------------------------------|
| size | `size budget A <lines>/<max>`, `size growth A +<n> lines` | Over the budget; more than `growth` (500) lines in the window. |
| scatter | `scatter <branch> <n> components: ...` | More than `scatter` (3) components in one merge. |
| co-change | `co-change A B <t>/<u> merges` | Together in at least `co_change` (75) % of the merges that changed one of them, and in at least `co_change_min` (3) merges. |
| hotspot | `hotspot <path> <n> merges` | A file in more than `hotspot` (5) merges. |
| cycle | `cycle <n> components: ...` | More than `cycle` (3) components. |
| misplaced | `misplaced A -> B (...)` | A lower layer that uses a component of the top layer (UI, CLI). |
| fan-out | `fan-out A <n> components: ...` | More than `fan_out` (5) dependencies. Composition roots are exempt. |
| friction | `friction rounds <branch> <n> rounds`, `friction reopened #<t> <n> merges: ...` | More than `review_rounds` (3) rounds; a ticket that merged more than one time. |
| runtime | `runtime A -> B (...)` | Two run-time components (`kind: service`, `job` or `store`) connected in code. |

### The architect

The `architect` agent (`models.architect`) reads the evidence, the cards, the current-state docs, the PRD and
the planned list. It keeps the run-time map (services, jobs, stores) apart from the code map. It proposes:

- small refactoring tickets: extract, split, merge, move behind an interface, or invert a dependency. The
  behaviour does not change, and the existing tests are the protection;
- changes to the cards and the Architecture doc, as a docs ticket;
- steps on the **extraction ladder**:
  1. a clean layer;
  2. a package with a public API in the same repository;
  3. a separate repository or service. This step needs the approval of the user in every mode.

It never changes code, and it never merges or closes tickets. It is read-only because its brief says so. Its
tools include Bash, which can write, and the role guard covers only GitHub writes.

### When it runs

- The loop runs `arch-evidence.sh` at the start of a session and every `cadence` (20) merges.
- It starts the architect when a signal is over its threshold, or at the cadence.
- It records each run in `~/.dev-loop/<repo>/architect.txt` (`paths.sh architect`, one UTC time).
- It schedules the tickets of the architect together with feature work. They go first only for a red signal.
- `doctor.sh` prints the merges after the last architect run and the signals over their thresholds. It notes
  `architect due`.

## Design before the first ticket

The section above is the **review** mode of the `architect`. In its **design** mode, the agent reads the PRD
and proposes a design before the tickets exist. Without this step, the first tickets set the architecture by
accident. Design mode needs no merges, no cards and no `architecture` block.

The loop uses it for a new project, for a large new part of the PRD, and when the user asks. The proposal
contains:

- the questions that the PRD leaves open and that change the design, each with a recommended answer;
- two or three options for each large choice, with one recommendation;
- the components, as [card headers](#component-cards);
- how to prove that the product works, and what the first code ticket must build;
- where the design can grow, and what it leaves out on purpose.

A small PRD gets a small design, possibly one component. The agent edits no files and opens no tickets.

You can also agree the design earlier, with the optional skill [`/dev-loop:brainstorm`](../README.md#the-spec). The
loop then does not ask again.

| Mode (`factory`) | What happens with the proposal |
|------------------|--------------------------------|
| `collaborative` | The loop keeps the proposal in a `docs/` ticket, and shows it to the user with its questions. That ticket waits for the agreement. The loop creates no code tickets before it. |
| `grey` | As `collaborative`. The loop also records the questions as [critical decisions](scenarios.md#critical-decisions), so that a new session asks them again. |
| `dark` | The loop uses the recommended answers, records them as critical decisions, and reports them when it stops. It stops only for the usual stop conditions. |

The architect never adds a requirement to the PRD. If the design needs one that the PRD does not have, the proposal
contains a question. With `docs.prd`, an answer that gives or changes a requirement
[changes the PRD first](current-state-docs.md#when-a-requirement-changes). In `dark` mode, the recommended answer is
a choice of the loop: it goes to `docs/DECISIONS.md`, not to the PRD.

In every mode, a question or a choice with a stop condition goes to the user. The user can refuse the design.
The loop then creates the tickets without it, and records that in `docs/DECISIONS.md`. For a very small PRD, for
example one script, the loop can skip the design. It tells the user.

After the agreement, an implementer does the `docs/` ticket. It has no scenarios. In `grey` or `dark` mode, when
scenarios are on and the store has no valid required scenario yet, the gate tests it in one train with the first
code ticket. The ticket writes:

- The choices and the answers go into `docs/DECISIONS.md`.
- The design, with the proposed card headers, goes under `## Planned (not built yet)` in the Architecture doc (the
  `architecture` aspect of [`docs`](current-state-docs.md)). Without this aspect, the design stays in the entry
  in `docs/DECISIONS.md`.

A card always describes code that exists. Thus the first ticket that adds code to a component creates its card,
and removes that part from the planned section. A planned change to an existing component is also in the planned
section, and its card changes with the code.

The planned section says how the loop will build something. The PRD says what the user wants. Thus the `PRD:` line
of a ticket always names a section of the PRD, not a planned part. When a PRD change contradicts the design, the
design changes too.

A design run does not write `architect.txt`. Thus it does not change when the next review is due.
