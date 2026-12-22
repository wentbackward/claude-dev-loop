---
name: brainstorm
description: Talk with the user about a PRD or an idea before the first ticket, or before a large new part. It asks few questions with recommended answers, agrees how to prove that the product works, the design, the options of the loop and the first tickets, and writes only what the user approves. Use when the user asks to brainstorm, to prepare or check a PRD or a spec, or to plan a large new part. Do not use for a small change, a bug or code, or when no user can answer.
---

# Brainstorm: agree the work before the first ticket

The user's time is the scarce resource. Read much, ask little, and stop when the rest has a clear default.

- Write nothing before the approval in step 6: no file, ticket, comment or decision record. Until then, the
  texts are proposals, so section 1c starts in step 7.
- Write no product code and start no implementer. The only agent that you start is the `architect` (step 4).
- "Section" means a section of the `dev-loop` skill (`${CLAUDE_PLUGIN_ROOT}/skills/dev-loop/SKILL.md`). "Setup
  step" means a step of the `setup` skill. Read the sections and steps that you use.
- **When nobody can answer**, do steps 1 and 2. Give the summary and the questions of the first round (step 3), with
  your recommended answers, as the last message, and stop.

## 1. Read first

1. The PRD: `docs.prd` in `.dev-loop.json`, else the spec that `CLAUDE.md` names, else the locations of setup
   step 1. The user can also name a file.
2. `CLAUDE.md`, `.dev-loop.json` and `docs/DECISIONS.md`. An entry `Agreed in the brainstorm` comes from an earlier
   session. Start from its `Still open` points, and do not ask again what is agreed.
3. The code, if there is code: how it starts, its main parts, its tests, its check commands, its linter.
4. The state of the project. It decides where the results go (step 7):
   - **Before setup:** there is no `.dev-loop.json`, possibly also no git repository.
   - **After setup:** the base branch has a `.dev-loop.json`, or an open setup branch has it. Also read the open
     tickets and the branches in work.

## 2. Say what is clear and what is not

Give one summary, at most 15 lines: what the product does and for whom, what is clear, what is unclear or missing, and
the defaults that you will use. Say that the user can object to each default, and can stop at any time: you then go to
step 6 with the agreed points.

Without a PRD, first ask for the idea in the user's own words. Then make a short draft in the conversation: goal,
work items with acceptance criteria, limits, definition of done. The section "The spec" in
`${CLAUDE_PLUGIN_ROOT}/README.md` has an example.

## 3. Ask in small rounds

A round is one message with questions, at most 4. The idea in step 2 and the approval in step 6 do not count. When you
start the architect, keep one round for its questions and choices.

- **A small project** (one program that a few tickets can build): at most two rounds, also when the PRD is unclear. A
  clear PRD often needs none.
- **All others:** at most three rounds, unless the user wants to continue.
- **After that, or when the user says "you decide":** use defaults for the rest, and go to step 6.

Ask first about the biggest unknown of the product: the point that changes most of what you build. When that is the
format of the input, offer to look at a few real examples, and read them only with permission. Never copy private
content into a file, a ticket or a prompt.

Give each question a recommended answer and the effect of the choice, in plain words. Do not ask when the files have
the answer, when a default is clear, or when no answer changes the result. After each round, list the agreed points,
one line each.

Look for gaps in these subjects. This is a list to check, not a list of questions:

- **Users and goals:** who uses it, for what, and which result matters most.
- **Limits:** technology, external services, credentials, cost cap, and actions that are dangerous here.
- **Out of scope:** what a reader can expect, but does not get.
- **Quality and UX goals:** only goals that a check or a user can judge.
- **Contradictions:** in the PRD, or with an earlier decision. Show both texts.

**Always propose how to prove that the product works.** Agents build and check it without the user. Ask about a point
only when it has no clear default:

- **Operate:** how an agent starts the product and uses it as a user does (a command, HTTP, a browser), and where it
  reads the result.
- **Fast and repeatable:** how a check controls time, random values, the network and external services (fakes), and how
  long the quick check and the full check can take.
- **Test data:** where it comes from, and how a check gets back to a known state. No real personal data.
- **Who judges:** what a program can judge, what only a user can judge (for example the look), and when the user looks.
- **Acceptance criteria:** each requirement has at least one, as input or state -> outcome. A requirement that nobody
  can check is not ready: propose a text that can be checked. A number that the user did not select is a default.

When the project has no check harness, the first ticket builds it: the smallest path through the product that an agent
can operate, with one check command.

## 4. Large design choices

Use the `architect` only when a large choice is open: one that is expensive to change later, for example a new
component in an existing product, a data store that several programs share, or a public interface. The language, the
store or the screen of a small tool is not one: use the simplest option as a default. For a small project, the entry
then says `not necessary`, so section 7d does not start the architect either. For all others, leave the `Design` line out.

1. Launch a fresh `architect` agent with the prompt of section 7d, step 1. Put the agreed PRD text into it, and say
   that this text is the PRD. Before setup, omit `model`. Without a repository, leave out "on the latest
   `<remote>/<base>`". Leave out each file that does not exist.
2. Discuss its options, trade-offs and recommendations with the user. The user can refuse the design: record that.
3. When an answer changes the design, launch a fresh `architect` with the answers.

## 5. Options of the loop and the first tickets

Do not ask about these in a round: they are defaults in the summary of step 6. Recommend only what the project needs
now. Say in plain words what is on and why, one line each. Then say in one line what stays off and why. After setup,
show only what this work changes. This table is for you, not for the user:

| Option | On when | Details |
|--------|---------|---------|
| Mode: `collaborative`, else `grey` or `dark` | `grey`: the user does not want to look at code. `dark`: also wants no questions. | setup step 2, section 8a |
| `docs.prd` and current-state docs | A version is in use, and more parts will follow. | section 1c, setup step 3b |
| Component cards, architecture reviews | Code exists, with several components. | setup step 3c |
| Holdout scenarios: `"scenarios": {}` | An error that the tests miss costs money, data or users. `grey` and `dark` have them on. | setup step 3, section 1b |
| Durable schedule | Work has a fixed time. | section 0a |
| One GitHub identity per role | The user wants rules that the server enforces. | setup step 5 |

**Quality tools:** use the rules of setup step 2a and `${CLAUDE_PLUGIN_ROOT}/docs/quality-tools.md`, but not its
question round. Look at the linter and its rules, security, coverage with branches, dead code, mutation tests and churn.
Select a small set for the risk and the size: for a small project, a linter and tests. Give the place of each tool: the
quick check (`fast_check`), the gate (`checks`) or periodic. Install nothing.

**First tickets:** only the first ones, at most 5, in order. The harness is first if it is missing. The loop makes the
later tickets from the PRD.

## 6. One summary, one approval

Show everything that you will write, and where. Put a short list first, then the exact texts:

- **The PRD:** the full text of a new one, else the old and new text of each change. It has only what the user said or
  decided. Your own details (an algorithm, a database, a time limit) are defaults for the entry, not requirements.
  Replace a sentence of the user only when an answer changes or settles it, and show that. All other text stays. When
  a change contradicts an earlier decision, show that decision and its reason.
- **The entry** of step 7, with the options, the quality tools, the first tickets and what is still open.
- **After setup:** the tickets that you will create, and the open tickets that wait, change or close.

Ask for one approval. "Yes, but not X" approves the rest: remove X, show only the changed part, and write. Ask again
only when the user wants a new text, and only about that text. Put X under `Declined` when a later step can propose it
again, for example a coverage limit. Without an approval, write nothing and say so.

**The user stops earlier:** do this step with only the agreed points and the defaults that you named. Put the open
points under `Still open`. If the user leaves without an approval, nothing is stored.

## 7. Write what is approved

The entry for `docs/DECISIONS.md` has this form: one point per line, short. Leave out a part that has no content:

```markdown
## YYYY-MM-DD — Agreed in the brainstorm: <subject>

- **Decision:** the user approved this entry on YYYY-MM-DD. The PRD is <file>.
- **The user decided:**
  - <a point that the user gave or selected; always the cost cap and the dangers>. Reason: <...>. Alternative: <...>.
- **Defaults that the user accepted** (the loop can change one for a good reason, and then says so):
  - <a point: proof, toolchain, check commands, tools, options>. Reason: <...>. Alternative: <...>.
- **Declined:** <each tool or option that the user does not want>
- **Design:** <refused | not necessary (small project) | one line for each choice and each proposed card header>
- **First tickets:**
  1. <title>. Check: <input or state -> outcome>. Depends on: <number, or none>.
- **Still open:** <the question, and the default until the user answers>
```

A later session corrects this entry while it is not committed. After that, it adds a new entry with only what changed.

### Before setup

Write only the PRD (a new one goes to `docs/SPEC.md`, because setup looks there) and `docs/DECISIONS.md` with the entry.
If the second file is missing, make it from `${CLAUDE_PLUGIN_ROOT}/templates/DECISIONS.md` without the example lines.
Make nothing else: no repository, commit, `.dev-loop.json`, cards or tickets. Setup writes the options and commits both
files. The loop then creates the first tickets from the entry.

**Next step:** `/dev-loop:setup`. Without a git repository or a GitHub remote, the user first does the README section
"Project prerequisites".

### After setup

Edit no files: the base changes only through the gate. Create only tickets, with the exact texts and the lines of
section 1. Each code ticket depends on the tickets that it needs:

1. **The PRD change:** section 1c, steps 1 to 5. The approval is the agreement of its step 4: write the OK and its date
   under `## PRD change`. Hold the tickets that it contradicts. List the held, changed and dropped tickets there, with
   their new text. Without `docs.prd`, use the same form in a `docs/` ticket for the spec that `CLAUDE.md` names. The
   loop then does not read section 1c, so write the rule into this ticket and each hold comment: "Do not review, gate or
   merge a held ticket until it is released. After this ticket has merged, update the listed tickets and release them."
2. **The design:** the `docs/` ticket of section 7d, step 3, with the agreed proposal and all answers. Write the OK and
   its date in a comment. Do not add the line that says that the ticket waits.
3. **Options and tools:** one `chore/` ticket with the changes of `.dev-loop.json` and the tools (setup step 2a), and
   the user's OK with its date for `## Config` in the notes. Leave out an option whose setup step needs the user again:
   3b with existing code, 3c, 3d and 5.
4. **The first tickets.** When there is a design, follow section 7d, step 4. The loop starts the `scenario-writer`.
5. **The entry**, without `First tickets`: always in one `docs/` ticket, that of the PRD change or the design, else its
   own. Add the criterion "this branch adds the entry to `docs/DECISIONS.md`". The entry names each option that point 3
   leaves out, with its setup step. The user runs `/dev-loop:setup` for that step after this ticket has merged.

Then record the critical decisions (section 8b) with `${CLAUDE_PLUGIN_ROOT}/scripts/decisions.sh`, so that the loop
does not ask again. In `grey`, run `ask <kind> ticket=<n> ...` for each one, and immediately
`answer <id> '<the answer>'` with the id that it prints. In `dark`, run `add <kind> ticket=<n> ...`, with "the user
agreed on <date>" in `why`.

**Next step:** `/dev-loop:dev-loop`. When the loop runs in another session, ask the user to give it the numbers of the
new and the held tickets now. Without them, it can merge a held ticket.

### At the end, before and after setup

Say in a few lines what you wrote, what is still open, and the next step.
