---
name: brainstorm
description: Talk with the user about a PRD or an idea before the first ticket, or before a large new part. It finds what is unclear, asks few questions with recommended answers, agrees how to prove that the product works, the large design choices, the options of the loop and the first tickets, and writes only what the user approves. Use when the user asks to brainstorm, to prepare or check a PRD or a spec, or to plan a large new part. Do not use for a small change, for a bug, to write code, or when no user can answer (a background run, or the loop on its own).
---

# Brainstorm: agree the work before the first ticket

The user's time is the scarce resource. Read much, ask little, and stop when the rest has a clear default.

- Write nothing before the approval in step 6: no file, ticket, comment or decision record. Until then, the
  texts are proposals, so section 1c starts in step 7.
- Write no product code and start no implementer. The only agent that you start is the `architect` (step 4).
- "Section" means a section of the `dev-loop` skill (`${CLAUDE_PLUGIN_ROOT}/skills/dev-loop/SKILL.md`). "Setup
  step" means a step of the `setup` skill. Read the sections and steps that you use. This text does not repeat them.
- **When nobody can answer**, do only steps 1 and 2. Give the summary and the questions with your recommended
  answers as the last message, and stop.

## 1. Read first

1. The PRD: `docs.prd` in `.dev-loop.json`, else the spec that `CLAUDE.md` names, else the locations of setup
   step 1. The user can also name a file.
2. `CLAUDE.md`, `.dev-loop.json` and `docs/DECISIONS.md`. An entry `Agreed in the brainstorm` comes from an earlier
   session. Start from its `Still open` line, and do not ask again what is agreed.
3. The code, if there is code: how it starts, its main parts, its tests, its check commands, its linter.
4. The state of the project. It decides where the results go (step 7):
   - **Before setup:** there is no `.dev-loop.json`, possibly also no git repository.
   - **After setup:** the base branch has a `.dev-loop.json`, or an open setup branch has it. Also read the open
     tickets and the branches in work.

## 2. Say what is clear and what is not

Give one short summary, at most 15 lines: what the product does and for whom, what is clear, what is unclear or
missing, and the defaults that you will use. Tell the user two things: they can object to each default, and they can
stop at any time and keep the results.

- **No PRD:** ask for the idea in the user's own words, if you do not have it. Then make a short draft in the
  conversation: goal, work items with acceptance criteria, limits, definition of done. `${CLAUDE_PLUGIN_ROOT}/README.md`
  has an example in its section "The spec".
- **A small and clear PRD:** ask only what is open, often nothing. Give the proof (step 3), the options and the first
  tickets (step 5) as defaults in the summary of step 6. The approval there is then the only question.

## 3. Ask in small rounds

Ask at most 4 questions in one round, the most important first (use AskUserQuestion if available). Give each question
a recommended answer and the effect of the choice. Do not ask when the files have the answer, when a default is clear,
or when no answer changes the result.

After each round, list the agreed points, one line each. After three rounds, use defaults for the rest, unless the
user wants to continue.

Look for gaps in these subjects. This is a list to check, not a list of questions:

- **Users and goals:** who uses it, for what, and which result matters most.
- **Limits:** technology, external services, credentials, cost cap, and actions that are dangerous here.
- **Out of scope:** what a reader can expect, but does not get.
- **Quality and UX goals:** only goals that a check or a user can judge, for example "an answer in 1 second".
- **Contradictions:** in the PRD, or with an earlier decision. Show both texts.

**Always agree the proof that the product works.** Agents build and check the product without the user, so this
decides how well the loop operates. Make a proposal for each point, and ask only about the open ones:

- **Operate:** how an agent starts the product and uses it as a user does (a command, HTTP, a browser), and where it
  reads the result.
- **Fast and repeatable:** how a check controls time, random values, the network and external services (fakes). How
  long the quick check and the full check can take.
- **Test data:** where it comes from, and how a check gets back to a known state. No real personal data.
- **Who judges:** what a program can judge, and what only a user can judge (for example the look or the tone). For the
  second group, say when the user looks at it.
- **Acceptance criteria:** each requirement has at least one, as input or state -> outcome. A requirement that nobody
  can check is not ready. Propose a text that can be checked.

When the project has no check harness, the first ticket builds it: the smallest path through the product that an agent
can operate, with one check command.

## 4. Large design choices

Use the `architect` only when a large choice is open. A choice is large when it is expensive to change later, for
example the language, the data store, the interface to the user, or a new component. Else state the simplest design as a
default.

1. Launch a fresh `architect` agent with the prompt of section 7d, step 1. It is read-only. Nothing is written yet, so
   put the agreed PRD text into the prompt, and say that this text is the PRD. Before setup, omit `model`, and remove
   the parts of the prompt that do not exist (remote, `CLAUDE.md`).
2. Discuss its large choices with the user: the options, the trade-offs and the recommendation. Its questions follow
   the rules of step 3.
3. An answer that changes the design: launch a fresh `architect` with the answers. An answer that gives a requirement
   changes the PRD text.

The user can refuse a design. That is also a result: record it, so that the loop does not propose one again.

## 5. Options of the loop and the first tickets

Recommend each option on or off, with one reason, in one compact table. Ask one question for the full table. After
setup, show only what this work changes.

| Option | Recommend on when | Details |
|--------|-------------------|---------|
| Mode `collaborative`, `grey` or `dark` | `collaborative` is the default. `grey`: the user reviews results, not code. `dark`: the loop also makes the critical decisions. | setup step 2, section 8a |
| `docs.prd` (the PRD stays true) | Requirements will change during the work. | section 1c |
| Current-state docs | The product lives longer than its first PRD. | setup step 3b |
| Component cards, architecture reviews | There are several components. | setup step 3c |
| Holdout scenarios | A user sees the behaviour, and a judge can operate the product. `grey` and `dark` have them on. | section 1b |
| Durable schedule | Work has a fixed time, or a quality tool is periodic. | section 0a |
| One GitHub identity per role | Only when the user wants rules that the server enforces. | setup step 5 |

**Quality tools:** follow setup step 2a with `${CLAUDE_PLUGIN_ROOT}/docs/quality-tools.md`. Look at the linter and its
rules, security, coverage with branches, dead code, mutation tests and churn. Recommend a small set for the risk and the
size of the project. For a small project, that is a linter and tests. Give the place of each tool: the quick check
(`fast_check`), the gate (`checks`) or periodic. Install nothing.

**First tickets:** propose only the first ones, at most 5, in order, with title, acceptance criteria and dependencies.
The harness is first if it is missing. The loop makes the later tickets from the PRD.

## 6. One summary, one approval

Show everything that you will write, and where. Put a short list first, then the exact texts:

- the PRD: the full text of a new one, else the exact old and new text of each change. Keep all other text of the user.
  When a change contradicts an earlier decision, show that decision and its reason;
- the decisions, each with its reason and alternatives, also the design or its refusal;
- the options and the quality tools, also the declined ones;
- the first tickets;
- what is still open, with the default that the loop will use.

Ask for one approval. Correct what the user wants to change, and show the changed parts again. A part that the user
does not approve is not written. Without an approval, write nothing and say so.

**The user stops earlier:** do this step immediately, with only the agreed points. Do not ask the open questions. Put
them under `Still open`. If the conversation ends without this step, nothing is stored, and a new session starts again
from the files.

## 7. Write what is approved

The entry for `docs/DECISIONS.md` has this form. Leave out a line that has no content:

```markdown
## YYYY-MM-DD — Agreed in the brainstorm: <subject>

- **Decision:** the user agreed to these points on YYYY-MM-DD.
  - PRD: <the file, and what changed>
  - Proof: <operate, fast and repeatable, test data, who judges>
  - Design: <the choices and the proposed card headers | refused | not necessary, with the simplest design>
  - Options: <each option on or off, with its values; toolchain, fast check, full checks, cost cap, dangers>
  - Quality tools: <each tool with its place; the declined tools>
  - First tickets: <title, acceptance criteria, dependencies>
  - Still open: <the question, and the default until the user answers>
- **Reason:** <one line for each choice>
- **Alternatives:** <the other options, and why not>
```

A later session corrects this entry while it is not committed. After that, it adds a new entry with only what changed.

### Before setup

Write only two files, in the project folder:

1. **The PRD.** Change the user's file. For a new one, use `docs/SPEC.md`, because setup looks there.
2. **`docs/DECISIONS.md`** with the entry. If the file is missing, make it from
   `${CLAUDE_PLUGIN_ROOT}/templates/DECISIONS.md`, and remove the example lines.

Do not make a repository, a commit, a `.dev-loop.json`, component cards or tickets. Setup reads the entry, writes the
options and commits both files. The loop then creates the first tickets from the entry.

**Next step:** `/dev-loop:setup`. Without a git repository or a GitHub remote, the user first does the README section
"Project prerequisites".

### After setup

Do not edit files: another session can be at work, and the base changes only through the gate. Create tickets that
contain the exact texts, as section 1 says (labels, identity mode, `Docs:`, `Components:` and `PRD:` lines). Create
only those that are necessary, in this order. Each code ticket depends on the tickets before it that it needs:

1. **The PRD change:** section 1c, steps 1 to 5. The approval of step 6 is the agreement of its step 4: write the OK
   and its date under `## PRD change`. Hold the tickets that it contradicts. Without `docs.prd`, use the same form in
   a `docs/` ticket for the spec that `CLAUDE.md` names.
2. **The design:** the `docs/` ticket of section 7d, step 3, with the agreed proposal and all answers. Write the OK and
   its date in a comment. Do not add the line that says that the ticket waits.
3. **Options and tools:** one `chore/` ticket with the keys of `.dev-loop.json` and the tools (setup step 2a), the
   agreed values, and the user's OK with its date for `## Config` in the notes. An option whose setup step needs the
   user again (3b for a project with code, 3c, 3d) gets no ticket. Name `/dev-loop:setup` with that step as a next step.
4. **The first tickets**, with section 7d, step 4, when there is a design. Do not start the `scenario-writer`: the loop
   does that before a ticket starts.

Put the text of the `docs/DECISIONS.md` entry into the first of these tickets, without `First tickets` and without the
lines that another ticket writes. If only `Still open` has content, make a `docs/` ticket for it.

Then record the critical decisions (section 8b) with `${CLAUDE_PLUGIN_ROOT}/scripts/decisions.sh`, so that the loop
does not ask again:

- In `grey`: for each one, `ask <kind> ticket=<n> ...`, and immediately `answer <id> '<the answer>'` with the id that
  `ask` prints.
- In `dark`: `add <kind> ticket=<n> ...`, with the user's reason and "the user agreed on <date>" in `why`.
- In `collaborative`: nothing.

**Next step:** `/dev-loop:dev-loop`. When the loop runs in another session, ask the user to give it the numbers of the
new and the held tickets now. That session does not see them immediately, and it can merge a held ticket.

At the end, say in a few lines what you wrote, what is still open, and the next step.
