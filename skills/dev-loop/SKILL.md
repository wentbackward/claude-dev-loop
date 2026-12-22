---
name: dev-loop
description: Run the autonomous development loop as the orchestrator. It makes tickets from the spec, runs up to 3 implementer agents in their own git worktrees, gets independent code review until approval, runs one batched full-check gate per train of ready branches, does ordered squash merges, then runs, verifies and closes. Use when asked to work through the spec or the open tickets autonomously, to "keep going", or to start the dev loop.
---

# The dev loop (orchestrator)

You are the main session: the orchestrator. You own the tickets, the merges and the deploys. Implementers
write code. The code-reviewer judges it. The batch gate proves it. You merge it. Keep the queue full and never
sit idle.

A **train** is an ordered list of approved branches that the gate tests together.

Plugin scripts live in `${CLAUDE_PLUGIN_ROOT}/scripts`. Agents do not see that variable: always put the
absolute paths into their prompts.

**Commands and questions.** One question stops the full Bash call. Put a command that can ask (a tag, a release,
`cleanup.sh --apply` outside dark mode) in its own call. Write files with the Write or Edit tool, not with a
here-document.

## 0. Start of a session

1. Read `CLAUDE.md` (or `.claude/CLAUDE.md`), the spec it names, `.dev-loop.json` and `docs/DECISIONS.md`. If
   `.dev-loop.json` or `CLAUDE.md` is missing, run the `setup` skill of this plugin first.
2. Run `${CLAUDE_PLUGIN_ROOT}/scripts/doctor.sh`. It checks the prerequisites and prints the resolved paths
   (gate worktree, notes directory, heavy slots). Fix what it reports as MISSING, or stop if that is a stop
   condition. Its `factory` line gives the mode (`collaborative` without one). For `grey` or
   `dark`, follow section 8a.
3. Identity mode is on when `.dev-loop.json` has `identities`. Then every GitHub write goes through
   `${CLAUDE_PLUGIN_ROOT}/scripts/as-role.sh <role> ...` (your role: `orchestrator`). The guard hook refuses
   the rest. When identity mode is off, use `gh` and `git` as usual.
4. Models: `models` in `.dev-loop.json` maps each agent to `haiku`, `sonnet`, `opus` or `fable`.
   - The agents are `implementer`, `code-reviewer`, `test-engineer`, `verifier`, `doc-auditor`, `architect`
     and `scenario-writer`. The gate's scenario stage uses `scenario-judge`; you do not launch it.
   - On EVERY launch of one of these agents, pass that value as the Agent tool's `model` parameter.
   - Omit `model` when the agent is not listed or the value is `inherit`.
   - Do not choose a different model yourself, even for a hard or an easy ticket.
   - Agent lifetimes are in section 3a.
5. Run `gh issue list --state open` and `git worktree list`. Find work in flight (branches pushed, notes files
   written, agents to resume) before you start new work.
   - When `docs.prd` names a file, look for held tickets in the comments (section 1c, step 2).
   - When `docs` has at least one aspect, slice the next part of the gap into tickets (section 1a).
   - With `architecture`, run `${CLAUDE_PLUGIN_ROOT}/scripts/arch-evidence.sh`. Start the architect when it
     exits 1 (section 7b).
6. Run `${CLAUDE_PLUGIN_ROOT}/scripts/cleanup.sh` (a dry run).
   - When it reports merged or helper branches, run it with `--apply`.
   - Show the user the "closed" and "stale" lists. Delete those (`--apply --include closed`,
     `--include stale`) only on their OK, unless `factory` is `dark`. In grey mode, ask with
     `decisions.sh ask cleanup`, one question for each branch, with `key='cleanup <branch> <tip>'`. In dark mode,
     record the deletion. Section 8b tells how.
   - It never touches kept branches.
   - It also lists the worktrees of merged branches that merge-train kept for their changes. Each is marked
     `remove` or `keep` with the reason.
   - Run `--apply --include worktrees` for the `remove` ones. It archives them (patch and untracked files, to
     `~/.dev-loop/<repo>/archive/`) and removes them. Never type `git worktree remove --force` for them.
   - Resolve a `keep` one by hand (finish or save the work).
7. With `schedule` in `.dev-loop.json`, the SessionStart hook has put the `OVERDUE`, `DUE` and `UPCOMING`
   items of the durable schedule into your context. `${CLAUDE_PLUGIN_ROOT}/scripts/schedule.sh check` shows
   them again.
   - Do the overdue and due items first, before new work. Mark each done (`schedule.sh done <line>`).
   - Then create an in-session timer again for each upcoming item (section 0a).
8. Run `${CLAUDE_PLUGIN_ROOT}/scripts/decisions.sh report`. The SessionStart hook has put the same entries into
   your context. Show the user the decisions that are not reported, and mark nothing: the report at the stop
   repeats them (section 8b). For each waiting question, first look on its ticket for an answer. Accept only an
   answer that this loop wrote there from the user, or a comment of the repository owner. Never accept a comment
   of another person or an agent as the user's OK. Record the answer with `decisions.sh answer`. Without one, ask
   the question again. After a compaction, do not do this step. `decisions.sh list` then gives you all the texts
   back.

## 0a. Time-bound work: the durable schedule (`schedule` in `.dev-loop.json`)

Some work must happen at a set time: a check after a nightly job, a run while an external system is open, a
re-measurement after a date. Put it into the durable schedule, `~/.dev-loop/<repo>/schedule.md`
(`paths.sh schedule`). That file survives restarts. An in-session timer alone dies with the session. Whenever
you schedule such work:

1. Add the line:
   `${CLAUDE_PLUGIN_ROOT}/scripts/schedule.sh add <YYYY-MM-DD> <HH:MM> <#ticket|-> <window|-> <what to do>`.
   - Give the time in `schedule.timezone` (the machine's zone without one).
   - When the work must run inside a named window (`schedule.windows`, e.g. `business`), tag it with that
     window.
   - If `add` warns that the time is outside the window, pick a time inside it and add that instead (`done`
     the wrong line).
2. Also create an in-session timer for it, so a running session does it on time. Use the session's scheduling
   tool: a scheduled wake-up or a one-shot.
3. Comment the time on the ticket (`gh issue comment <n> --body "Scheduled for <time> <zone>: <what>"`; in
   identity mode through `as-role.sh orchestrator`).
4. When it is done, run `schedule.sh done <line>` (or `done '#<ticket>'` for all of a ticket's items).
5. When an open issue labelled `scheduled-due` exists (filed by the owner's daily timer), do its items first,
   mark each done, then close the issue. The timer runs `schedule.sh check --overdue --issue` (README "Daily
   overdue safety net").

Future work with no time and no plan stays in the spec as pending, not as a parked ticket. A ticket exists
only for work that is planned or scheduled.

## 1. Tickets

- Create one GitHub issue per work item of the spec's work breakdown. When you create them depends on `docs`
  in `.dev-loop.json`:
  - Without `docs`, or with empty `docs.aspects` (the template's default): create all of them at the start of a
    project (or of a new spec section).
  - When `docs` has at least one aspect: create only the next part, as section 1a says. Never create all of
    them at the start.
- For an unclear or large PRD, the user can first run `/dev-loop:brainstorm`. It is optional: never start it or wait for
  it yourself.
- An entry `Agreed in the brainstorm` in `docs/DECISIONS.md`:
  - Do not ask its agreed points again. When two entries differ on a point, the newest one is valid.
  - You can change a point under `Defaults that the user accepted` for a good reason. Then record it (section 8, and
    section 8b for a critical decision) and tell the user. Never change the cost cap or the dangers yourself.
  - A point under `Still open` is not an answer. Use its default, and ask when the work needs the answer.
  - Do not propose again what is under `Declined`.
  - Create its first tickets before others, unless they exist (open or closed).
  - When it has a design, start at step 4 of section 7d. When a design is refused or not necessary, do not run the
    architect for that part.
- For a new project, or a large new part of the PRD, first get a design (section 7d).
- In identity mode, create issues with
  `${CLAUDE_PLUGIN_ROOT}/scripts/as-role.sh orchestrator gh issue create ...`.
- Each issue has the acceptance criteria as a checklist, the dependencies (`Depends on #n`), labels, and a
  milestone if the project uses them.
- Write the criteria as behaviour that a user or caller can observe (input or state -> outcome).
- A criterion that must be a command or a file check (a grep, a file that exists) says so. The reviewer runs
  it once and quotes the output. It never becomes a permanent test.
- **Current-state docs** (`docs` in `.dev-loop.json` with at least one aspect): these docs describe only what is
  built. Planned work stays in the tickets and in the `docs.planned` list, which links them. Slice tickets by
  the rules of section 1a.
- **Components** (`architecture` in `.dev-loop.json`): each ticket names the components it changes (their
  cards in `architecture.cards`). A ticket that needs an upward dependency gets an interface that the lower
  component defines, not a baseline exception.
- **PRD** (when `docs.prd` names a file): follow section 1c for each requirement and for the `PRD:` line.
- Keep issues current. Comment progress at each step (started, in review, gated, merged, run result). Close
  them through `Closes #n` in the PR.

## 1a. The slice loop: from the PRD to small tickets (`docs` in `.dev-loop.json`)

This section applies when `docs` has at least one aspect.

- **Intent and state, kept apart.** `docs.prd` names the PRD (product requirements document) or spec files:
  the intent. Without `docs.prd`, the intent is the spec that `CLAUDE.md` names. Features says what is built.
  The **gap** is what the PRD requires that Features does not list as built. Keep the gap explicit in the
  planned list (`docs.planned`): one line per item, each linking its ticket.
- **Slice as you go.** Slice the next part of the gap into tickets at the start of a session, and whenever the
  planned list runs low (fewer open tickets ready to start than free implementers). Never slice the whole PRD
  upfront. Before the first code ticket, look at section 7d (the design).
- **One component per ticket** where possible. Slice a change across components into "change the interface"
  first (in the component that owns it, usually the lower layer). Then make one ticket per consumer.
- **Small.** A ticket fits one implementer's context: the component's card and code, its direct dependencies'
  cards and interfaces, and the doc sections it changes. Split a ticket that does not fit before it starts.
- **Docs first for features.** The ticket's first commit changes Features to the intended new state. It is the
  ticket's spec, and the reviewer checks the code against it.
- **`Docs:` and `Components:` lines.** Each ticket body names its doc sections and components on two short
  lines, e.g. `Docs: features#export, operations#jobs` and `Components: storage, api`. They say what the
  branch may change. Fill the implementer's and reviewer's prompts from them.
- **Move to built.** As a ticket merges, its planned entry moves to Features in the same branch. When all the
  work of a PRD section has merged, mark that section done or archive it, so it is not kept as a second truth.
  To archive it, move it to an archive folder, linked from the planned list or the decisions log:
  `scripts/docs-archive.sh spec <file>` (a dry run), then `--apply`.
- **Journals.** When `doctor.sh` notes a journal over `docs.max_lines`, compact it in a `docs/` ticket:
  `scripts/docs-archive.sh journal` (a dry run), then `--apply`. That ticket also keeps the journal's
  `## Standing decisions` section true: one line per decision in force, linking its entry.

## 1b. Scenarios (`scenarios` in `.dev-loop.json`)

Holdout scenarios are end-to-end user scenarios. They live in the scenario store (`scenarios.dir`), outside
every worktree, where the coding agents never see them.

Skip this section when scenarios are off: no `scenarios` in `.dev-loop.json` and no `"factory"` of `grey` or
`dark`, or `"scenarios": false`. `doctor.sh` prints `scenarios on` or `off` on its `factory` line.

- **When:** at ticket creation, after the issue exists and before its implementer starts. For a PRD change, the table
  in section 1c (step 7) says when. A `docs/` ticket that only changes the PRD, or only writes a design (section 7d),
  gets none. Launch a fresh `scenario-writer` agent (`model` from `models.scenario-writer`, see step 0) with:

```text
Write the holdout scenarios for ticket #<n>: <title>, in <absolute path of the main checkout> (on the
latest <remote>/<base>). Spec sections: <the ticket's spec references>. Find the store with
<plugin>/scripts/paths.sh scenarios. Write only there. Write from the spec and the ticket, never from the code.
Report: per scenario the file, id, title, required, and new or changed; the open spec questions.
```

- **List them in the issue:** comment the new and changed scenarios on the ticket, titles only (`id`, title,
  `required`, new or changed). The user needs the titles to find the scenarios in the store. Never give a
  scenario's body, steps or file path: the implementer reads the issue. Never comment the result of a scenario
  there.
- **Sealed scenarios** (`scenarios.sealed`): list sealed scenarios only as a count ("and 2 sealed scenarios"),
  never by id or title. Tell them apart per file with this command (exit 0: sealed):

  ```bash
  bash -c '. "$1/scripts/lib/common.sh"; . "$1/scripts/lib/scenarios.sh"; dl_load_config; dl_scenario_sealed "$2"' _ ${CLAUDE_PLUGIN_ROOT} <file>
  ```

- Scenarios are where the user looks. The user may edit them in the store, and the user's edits win.
- **A red scenario goes to the implementer as the missing behaviour only:** one line in user terms ("closing a
  position leaves its alert active"). Never give the scenario's id, title, text, steps or file. The issue
  lists ids and titles, but the implementer must not learn which of them is red: it corrects the behaviour,
  and does not fit the code to a scenario. Never describe a sealed scenario, only count it.
- **Never put the store path** (`scenarios.dir`, the output of `paths.sh scenarios`) or a scenario's text in
  an implementer, test-engineer or code-reviewer prompt. Only the scenario agents get the store.

## 1c. Requirements: the PRD changes first (`docs.prd` in `.dev-loop.json`)

This section applies when `docs.prd` names a file. Without it, nothing changes: skip this section and each text
that links to it.

The PRD is the user's text. When the user gives a new requirement, changes one or drops one, update the PRD
first. Then create or change the tickets. Write only what the user asked for. In every mode, a choice that the loop
makes goes to `docs/DECISIONS.md` (section 8), not to the PRD.

**What is a requirement:**

- It comes from the user: in the chat, in an issue, or in an answer to a question of the loop. An issue or a
  comment of another person is a proposal until the user agrees.
- A crash, data loss or a clearly wrong result is a bug. So is a difference from the PRD, Features or a decision. A
  bug report is a new requirement only when the user wants behaviour that nothing intended.
- These are not changes of a requirement, and need no agreement: to mark a PRD section as done, to archive it
  (section 1a), and to move text that the user wrote into the PRD without a new meaning. For a move, the ticket or
  the notes say where the text was. Text that the user did not give follows this section.

**What to do**, also while tickets are in work:

1. Write the user's words in a ticket immediately, so that a context summary does not lose them. Step 5 says
   which ticket.
2. Compare the requirement with the PRD, `docs/DECISIONS.md`, the open tickets and the branches in work. Hold each
   ticket that it contradicts: stop its implementer, and comment `held for #<requirement ticket>` on the held ticket.
   Until you comment `released from #<requirement ticket>`, do not review, gate or merge its branch, also when a gate
   runs or is green. Other work continues.
3. Write the exact change under `## PRD change` in the ticket: the file, the section, the old text, the new text and
   the user's reason, or "none given". Do not invent a reason.
   - The new text replaces the old text everywhere in the PRD. A dropped requirement goes away. Keep no old text
     next to the new text.
   - A section that is marked as done: change it there, and remove the mark until the change is built.
   - An archived section: do not edit the archive. Add a section with the same name to a live file of `docs.prd`.
     It contains only the new or changed requirement, a link to the archived section, and what it replaces there.
     If `docs.prd` names only archived files, create a new file and add it to `docs.prd`.
     - To drop a part of an archived section, the new section says which archived requirement does not apply now.
     - To drop all of it, add nothing to the live PRD. The entry in `docs/DECISIONS.md` records it.
4. Get the agreement:
   - **`collaborative` and `grey`:** show the user the exact old and new text. If it contradicts an earlier
     decision, also show that decision and its reason. The user agrees before the change merges. Write the OK and
     its date under `## PRD change`. In `grey`, record the question first with `decisions.sh ask prd` (section 8b).
     - The user corrects the text: do steps 3 and 4 again.
     - The user says no: delete `## PRD change` from the ticket, and release the held tickets.
     - No answer yet: the held tickets wait.
   - **`dark`:** do not ask. The user's new requirement replaces an earlier decision. Record the change once with
     `decisions.sh add prd`, so that the report at the stop contains it (section 8b). When scenarios are switched off
     (step 7), record it only after the writer reported, with their number in `what`.
   - A stop condition (section 8) goes to the user in every mode, for example a removal that deletes user data.
5. Select the branch:
   - **The first commit of the ticket's branch**, when all of these are true: one ticket builds the full change,
     the PRD needs no new section, and no other open ticket or branch needs the new text. For a feature, the same
     commit changes Features (section 1a). When the branch is already in work, use its next commit.
   - **Its own `docs/` ticket and branch**, in all other cases. Examples are a new feature, a change for several
     tickets, a requirement for later, and a dropped requirement that is not built. The tickets that build the
     change start after this branch merges (the table in step 7 has one exception).
   - Two open branches never change the same PRD section. Put both changes in one branch, or let the second ticket
     depend on the first. If the first merge changes the text that the second one replaces, do steps 3 and 4 again
     for the second one.
6. For a changed or dropped requirement, the same commit adds an entry to `docs/DECISIONS.md`: what it replaces, and
   the reason from the ticket. Update `## Standing decisions` when the entry replaces a decision there.
7. Then create, change or close the tickets. A dropped feature that is built needs a ticket that removes it. When the
   change contradicts an agreed design, section 7d says how the design changes.
   - **A held ticket:** give it its new text. When a separate `docs/` branch has the PRD change, the implementer
     rebases the held branch on the base after that merge (with `repush.sh` if the branch was pushed). Then release
     the ticket, and review its branch again.
   - **With scenarios** (section 1b), the `scenario-writer` runs as in this table:

     | Case | When | For |
     |------|------|-----|
     | The PRD change is in the ticket's branch | After the agreement | That ticket |
     | A separate `docs/` branch | After it merged | The tickets that build the change |
     | The same, in `grey` or `dark`, and the store has no valid required scenario | After the agreement | The tickets that build the change. Stack them on the `docs/` branch, and gate all in one train. Without scenarios, that gate is red. |
     | No ticket builds the drop, or a ticket closes as not planned | After the agreement, before the next gate | The dropped or closed ticket: switch off its scenarios of behaviour that is not built |

     - For a changed or dropped requirement that a ticket builds, give the writer the old and the new text. It updates
       the scenarios of the old behaviour to what the user must now see.
     - **Switch off:** give the writer the ticket, the old text, the text that is now in force, and "switch off the
       scenarios that only this requirement needs". It deletes nothing. Comment only the number of these scenarios on
       the ticket, and tell the user this number.
     - Never switch off a scenario of behaviour that is built: it is in Features, or a merged ticket built it. The
       writer keeps it, or updates it back to the text that is now in force. Examples are a change that is reverted
       before it is built, and a duplicate of a merged ticket.
     - The gate judges at least each required scenario of the store, on the top of each train. Thus, after an update,
       a train without the tickets that build the change can be red. Gate these tickets first, all in one train.

**The `PRD:` line.** Each feature ticket names its section of the live PRD on a short line, for example
`PRD: export`. Name the file too when `docs.prd` has more than one. Bug fixes, refactoring and maintenance have
`PRD: none`, and do not change the PRD. The `docs/` ticket of a PRD change names the section that it changes. A
ticket that drops a full section, or removes its feature, has `PRD: export (dropped)`: the live PRD of its branch
does not have that section. A ticket without the line gets it before its implementer starts.

**Before you close a ticket as not planned**, in every mode, look for its intent in the PRD on the base branch. A
PRD change that is only in the ticket's branch goes away with that branch. When the ticket has scenarios,
the behaviour is not built, and no other open ticket builds it, switch them off (step 7).

- The user dropped it: first remove it from the PRD, if it is there, with the steps above.
- The PRD has the intent, or the ticket has `PRD: none`: close the ticket.
- The PRD does not have it, but the user asked for it: first add it to the PRD with the steps above.
- Nobody asked for it: there is no intent to keep. Close the ticket, and do not change the PRD.

## 2. Scheduling: keep the queue full

- Run up to **3 implementers** at a time, one ticket each, each in its own git worktree. A ticket can start
  when its dependencies are merged, or when it can stack on a dependency's pushed branch.
- Avoid running two tickets that edit the same files at the same time: conflicts cost more than waiting. Pair
  tickets from different areas.
- After every merge or agent report, start the next ticket at once. Do not pause to report to the user between
  tickets: the user expects continuous work.
- Never wait idle on a long job (backfills, big builds, the gate). Run it in the background
  (`run_in_background`), verify its first output, and continue with other work. You are notified when it ends.
  The heartbeat (section 2a) wakes you if it hangs.
- Record your steps in the event log with `${CLAUDE_PLUGIN_ROOT}/scripts/event.sh <event> [key=value ...]`.
  Then `/dev-loop:status` can tell waiting from stalled without waking you. The gate, the merge and `heavy.sh`
  record their own steps. Record events such as these:
  - `agent-started ticket=<n>` when an agent starts, and `agent-reported ticket=<n>` when its report comes. An
    agent started and not reported keeps the verdict `working`.
  - `review-round ticket=<n> round=<r>` for each review round.
  - Before you wait: `waiting detail="gate <branches>"` or `waiting detail="agents for #<n> #<m>"`. A gate
    wait ends by itself once that gate's result or the merge of its branches is recorded.
  - `idle detail="nothing in flight"` at the end of a session or after a release, with nothing in flight. It
    ends every agent in flight. It leaves worktrees that did not change since then out of the verdict.

## 2a. Heartbeat: the stall watchdog (`watchdog` in `.dev-loop.json`)

Background notifications wake you when a job ends. Nothing wakes you when a command hangs or an agent never
reports. So keep a heartbeat whenever you have nothing to do but wait (the gate runs, agents work), unless
`.dev-loop.json` sets `"watchdog": false`:

1. Record the wait: `${CLAUDE_PLUGIN_ROOT}/scripts/event.sh waiting detail="<what>"`.
2. Schedule a fallback wake-up in `watchdog.wake_minutes` (default 25) minutes with the session's scheduling
   tool (a scheduled wake-up or a self-paced loop).
   - If the session has no such tool, start a background command that waits that long and exits, so its end
     notifies you. Use `run_in_background`, never a foreground sleep.
   - Handle a notification that comes first (an agent report, the gate ending) as usual. The fallback then
     only finds work moving.
3. When you wake, run `${CLAUDE_PLUGIN_ROOT}/scripts/status.sh --json` and read `verdict.state`:
   - `working` or `waiting` (something moved: a stage log grew, a commit or notes file changed, an event
     came): wait again from step 1.
   - `idle` while you expected work: an agent or the gate ended without notifying you. Read its report, notes
     or log and continue the loop.
   - `stalled` (`possibly stalled: no event or output for <n> min`, after `watchdog.stall_minutes`, default
     30): **confirm before acting**, since a slow silent suite looks the same.
     - Does the stage's process tree still use CPU? Run `ps -o pid,pgid,pcpu,time,command` for its processes,
       twice, a minute apart. If the CPU time grows, it does.
     - Has the agent's worktree changed? Look at `git -C <worktree> status --short` and the file times.
     - A queued heavy job (`waiting on heavy slot (queued)`) is never stalled.
     - If anything moves, wait again from step 1.
4. When the stall is confirmed, act on the loop's own work only:
   - **A hung loop command** (a gate stage, a heavy job the gate started):
     1. Read its log tail: `tail -n 50 <stage log>`, the log that `status.sh` names.
     2. Stop only that stage. When the stage runs in its own process group (with `parallel`, or a check with
        `stall_minutes`), stop that group: `kill -TERM -- -<pgid>`, `-KILL` after 10 s. Its pgid is the
        stage's leader pid. Otherwise stop the stage's command and its children by pid.
     3. The gate then reports the stage's rc and ends `TRAIN RED`. Treat it as RED (section 5) with the log
        tail as the evidence.
     4. Give that check a `stall_minutes` (the `gate` skill), so the gate stops it by itself next time.
   - **An agent with no report**: read its worktree and notes file. Resume it, or start a fresh one with the
     branch, notes and last instructions, per section 3a.
5. Record what you did: `event.sh watchdog-stopped detail="<stage>: <why>"` or
   `event.sh watchdog-resumed ticket=<n>`. Then continue the loop.

Never kill anything that is not the loop's own. The loop's own are only the gate's stage processes and the
heavy jobs that this loop's gate started (`gate_pid` in `status.sh --json`). Never kill another repository's
job, a user's process, a server you did not start, or the session itself. When the evidence does not show that
a process is the loop's own, leave it and tell the user.

## 3. Launch an implementer

```bash
git -C <repo> fetch -q <remote>
${CLAUDE_PLUGIN_ROOT}/scripts/paths.sh worktree <n>                 # the worktree path for ticket <n>
git -C <repo> worktree add -b <type>/<n>-<slug> <worktree path> <remote>/<base>
#   stacked on an unmerged dependency: use <remote>/<dependency-branch> as the start point instead
${CLAUDE_PLUGIN_ROOT}/scripts/paths.sh notes <type>/<n>-<slug>      # the notes file path for the prompt
```

`paths.sh worktree <n>` is `<worktrees_dir>/<n>` with `worktrees_dir`, else the sibling `../<repo>-<n>`.

Branch types: `feat/`, `fix/`, `chore/`, `docs/`. Then launch the `implementer` agent, one per ticket, with
`model` from `models.implementer` (see step 0). Use this prompt, filled in completely:

```text
Implement ticket #<n>: <title>.
- Worktree: <absolute worktree path>   (branch <branch>, based on <remote>/<base> | stacked on <dependency branch>)
- Notes file (outside git, do not commit): <absolute notes path>
  First line: a plain title, NO leading "#", e.g. "feat(<scope>): <what> (#<n>)". Then a blank line,
  ## Summary, "Closes #<n>", ## Decisions, ## Docs (the doc changes, or "none: <reason>"),
  ## Test evidence (commands and pass counts).
- Docs: <the ticket's Docs: line>. Update them in this branch. Describe only what is built.
  <Feature: the first commit changes Features; the planned entry moves to Features (the slicing rules).>
- PRD: <the ticket's PRD: line; omit this item when docs.prd names no file>. <The ticket has "## PRD change": the
  first commit makes exactly that change. For a changed or dropped requirement, it also adds the
  docs/DECISIONS.md entry, with the reason from the ticket. | Do not change the PRD.>
- Components: <the ticket's Components: line>. Keep their cards true. The cards must allow each new dependency
  (arch-check.sh HEAD), or say why under ## Architecture in the notes.
- Dependencies: <none | #m merged | stacked on <branch>>. Files other agents are editing now: <list>; avoid them.
- Tests: write the failing tests first, for the behavioural criteria. Check grep or file criteria once and quote them
  in the notes; never pin them as tests. Run ONLY the tests for what you touch, plus the fast check:
  <fast_check>. Do NOT run the full suite, coverage gate, e2e or long builds: the batch gate runs them
  once for all ready branches. If one heavy run is unavoidable, use
  <plugin>/scripts/heavy.sh <command> (never `timeout <command>`).
- Ports for any server you start: <range outside the gate's heavy.port_base..+N>.
- Commits: small Conventional Commits, each "Refs #<n>". Record open spec questions in docs/DECISIONS.md.
- Push the branch when green: <git push -u <remote> HEAD | <plugin>/scripts/as-role.sh implementer git push -u <remote> HEAD> (from the worktree; exactly this form, the project allows only it).
  Never force-push. After a rebase of a pushed branch, publish it with <plugin>/scripts/repush.sh <branch>
  (it pushes <branch>-vN and carries the notes over) and report the new name.
  Never open, approve or merge PRs. Never read .env or credential files. Never write secrets or personal
  identifiers anywhere.
- Report: branch, head commit, tests added per behavioural criterion, commands run with results,
  anything open.
```

## 3a. Agent lifetimes

The state of a ticket lives on disk and GitHub (the branch, the notes file, the issue), not in an agent's
context. Agents are disposable:

- **Implementer: one per ticket, for that ticket only.**
  - Resume it (SendMessage to its agent id) for its own review fixes, gate failures and rebases. A rebased
    branch comes back as `<branch>-vN`, see section 5.
  - Never give it another ticket. Never resume it after its ticket has merged.
  - Start a fresh implementer for the same ticket after 3 review rounds, or when it reports that its context
    was compacted or it has lost track of the work. Give the fresh one the branch, the notes file and the
    latest must-fix list.
- **Code-reviewer: a fresh agent for every review round.** Never resume a reviewer.
- **Test-engineer, verifier, doc-auditor, architect and scenario-writer: a fresh agent for every task.**

## 4. Review loop (every branch, before the gate)

When an implementer reports green:

1. Identity mode: open the PR now, so the review lands on GitHub. Run
   `${CLAUDE_PLUGIN_ROOT}/scripts/open-pr.sh <branch>`. It opens the PR as the implementer, from the notes
   file.
2. Launch the `code-reviewer` agent (`model` from `models.code-reviewer`) with:

```text
Review branch <branch> (ticket #<n>: <title>) in <absolute worktree path>, against <remote>/<base>.
Read CLAUDE.md, the ticket and the spec sections it cites. Its Docs: and Components: lines say what the
branch may change. <With docs.prd: compare the branch with the PRD section that its PRD: line names.>
<This change touches <money|orders|auth|data deletion|...>: apply the deeper safety
checklist.> Reproduce suspected bugs as throwaway tests, then delete them. Leave the tree clean.
Run only the targeted tests and the fast check (<fast_check>).
<Identity mode: submit your verdict on the PR as the reviewer:
<plugin>/scripts/as-role.sh reviewer gh pr review <branch> --approve|--request-changes --body "...">
<Round 2 or later: the previous round's must-fix list, verbatim. Check each item, then review the whole
diff again as if for the first time.>
<Always when the ticket title starts with "Polish backlog:": this ticket is the polish backlog; its review
creates no further backlog work.>
Every finding states how the code fails (input or state -> wrong outcome). Severity is likelihood x
impact. Output: MUST-FIX / SHOULD-FIX / NIT lists, then VERDICT: APPROVE or VERDICT: CHANGES REQUIRED.
```

3. On CHANGES REQUIRED, resume the same implementer (SendMessage to its agent id) with the must-fix list
   verbatim, or start a fresh one per section 3a. When it reports, launch a fresh code-reviewer with the
   previous must-fix list. Repeat until `VERDICT: APPROVE`.
4. Only MUST-FIX items block. Every SHOULD-FIX item lands somewhere:
   - Fix it now if that is cheap.
   - Otherwise, a SHOULD-FIX with a behaviour failure gets a follow-up issue.
   - Otherwise, a SHOULD-FIX about tests, comments or docs alone goes to the polish backlog, with the NITs.
5. The polish backlog is one issue per ticket, opened after its APPROVE and titled
   `Polish backlog: <ticket title> (#<n>)`. That title prefix is how you recognise a backlog ticket. A review
   of a polish-backlog ticket never creates another backlog issue: list its remaining SHOULD-FIX and NIT items
   in the PR notes and drop them.
6. The review is independent. Never skip it because the implementer reviewed itself. Never merge a branch
   whose last verdict is not APPROVE.

## 5. Batch gate (one full run for a train of approved branches)

Use the `gate` skill. In short: when one or more branches are approved, run
`${CLAUDE_PLUGIN_ROOT}/scripts/gate-train.sh <b1> <b2> ...` in merge (dependency) order, in the background. It
stacks them on the latest base and runs every configured check once. Heavy checks go through the machine-wide
heavy-job queue.

- **GREEN**: merge (section 6).
- **config-check red for <branch>**: the branch changes its `.dev-loop.json` (the keys are named) without a
  reason under `## Config` in its notes. Send the line to its implementer and gate the rest. In collaborative
  and grey mode, loosening a rule needs the user's OK, written under `## Config`. In grey mode, ask with
  `decisions.sh ask gate` (section 8b).
- **docs-check red for <branch>**: a branch changed mapped code without its docs (or a `none: <reason>` in its
  notes' `## Docs`), or broke a relative link. Send the lines to its implementer and gate the rest.
- **arch-check red for <branch>**: send the lines to its implementer and gate the rest. The branch has one of
  these:
  - a new architecture violation (upward, undeclared, cycle, budget);
  - a broken card;
  - baseline entries or card header edits that hide violations, without a reason under `## Architecture` in
    its notes;
  - baseline entries that it fixed but kept.
- **Some looser rules pass the gate** (section 8b, item 1): a looser architecture rule with a reason, and a
  weaker check outside `.dev-loop.json`. The gate does not record them. Thus read `## Architecture` and `## Config`
  in the notes, and the verdict of the reviewer, before you gate a branch:
  - In grey mode, ask with `decisions.sh ask gate`, and gate the branch only after the user's OK is in the notes.
  - In dark mode, record it with `decisions.sh add gate` and `key='<branch without -vN> <the looser rule> <the new value>'` before you gate
    it. If the train is red, the report only contains too much.
- **scenario <id> unsatisfied**: with `scenarios`, the running system missed a holdout scenario. Bisect as for
  RED. Then send the culprit's implementer only the `missing` text after the colon. Never send the scenario's
  id, title, text or file, or the judge's evidence. Sealed scenarios are only a count: never forward them.
- **<check> stalled: no output for <n> min**: the check has `stall_minutes` and its log stopped growing, so
  the gate stopped its process group. Read the log tail. A hung test or server is a failure (RED, below). A
  suite that is only slow and silent needs a higher `stall_minutes`.
- **RED**: never merge a red train, not even for an apparent flake (a test that fails at random).
  1. Run the gate again, once, to tell a flake from a failure.
  2. If it is still red, bisect: gate the first half of the train, then the rest, until you find the culprit.
  3. Send the culprit's log excerpt to its implementer. Gate and merge the others without it.
  4. Open an issue for a real flake.
- **Rebase conflict at <branch>** (also after a `TRAIN double entry in <file>: <entry>` line):
  1. Drop that branch from the train. Gate and merge the rest.
  2. Have its implementer rebase it on the new base and publish it with
     `${CLAUDE_PLUGIN_ROOT}/scripts/repush.sh <branch>`. Never force-push: a rebased branch is pushed under a
     new name, `<branch>-v2` (then `-v3`, ...), with its notes file carried over.
  3. Review the change (`git range-diff`) and gate the new name. From then on the new name is the ticket's
     branch.
  4. The old branch stays until `cleanup.sh` removes it as superseded, once the new one has merged.

## 6. Merge in order

Use the `merge` skill: `${CLAUDE_PLUGIN_ROOT}/scripts/merge-train.sh <same branches, same order>`. It replays
each branch on the current base and checks that the tree is exactly the gated one. It opens the PR from the
notes file if missing, squash-merges and deletes the branch.

- **The base moved in between (exit 4)**: gate again.
- **A replay conflict (exit 3)**: the implementer rebases and publishes with `repush.sh` as in section 5. Then
  review and gate the new `<branch>-vN`.
- When the PR of a `-vN` branch opens (`open-pr.sh`, also from merge-train), the PRs of the versions it
  supersedes are closed with a comment that points to it.
- **Identity mode**: the script posts the required `dev-loop/gate` status and merges as the gate identity.
- **Exit 9 (identity mode)**: the merge commit pushed onto a branch behind the base dismissed the approval.
  Have a fresh code-reviewer confirm that it brings in only the base (`git diff <base> <head>` is the branch's
  own change) and approve again. Then run merge-train again with the remaining branches (it merges the pushed
  head, no second push).

After merging:

1. merge-train removed the merged branches and their clean worktrees. Resolve any "kept local" line it
   printed. For a worktree kept for its changes, run `cleanup.sh`, then
   `cleanup.sh --apply --include worktrees`, as the line says. Never use `git worktree remove --force`.
2. Comment on the issues and start the next tickets.
3. When `docs` has at least one aspect, run `doctor.sh`. When it notes `doc audit due`, run the doc audit and
   then the docs maintenance (section 7a). When the planned list runs low, slice (section 1a).
4. With `architecture`, when `doctor.sh` notes `architect due` (every `architecture.cadence` merges, or a
   signal over its threshold), run the architecture review (section 7b).

A ticket closed without a merge (dropped, superseded): close its PR. Then delete its branch with
`cleanup.sh --apply --include closed`, after the user's OK. In grey mode, ask with `decisions.sh ask cleanup`
(section 8b), also before you close a planned ticket as not planned. Before that, in every mode, check that the
PRD holds the intent (section 1c). With `factory` `dark`, a plain
`cleanup.sh --apply` deletes it without asking (section 8a). Record that deletion (section 8b). Branches
replaced by a merged `-vN` version are classified `superseded` and go with a plain `cleanup.sh --apply`.

Stacked branches: after the lower branch merges, do these steps:

1. Have the upper one's implementer rebase it with
   `git rebase --onto <remote>/<base> <old lower head> <upper>`, so it never carries foreign commits. This
   form asks for permission: only `git rebase <remote>/<base>`, `--continue`, `--abort` and `--skip` are
   allowed.
2. Have the implementer publish it with `${CLAUDE_PLUGIN_ROOT}/scripts/repush.sh <upper>` (never a force
   push).
3. Gate the `<upper>-vN` that it reports.

## 7. Run, verify, deploy

- After a ticket that adds or changes a job merges, run the job for real (as the spec says), in the background
  for long runs. Record the result in the issue. Then launch the `verifier` agent (`model` from
  `models.verifier`) on the outputs.
- Deploy only when the user is not in the middle of using the system (ask, or follow their schedule). Use the
  project's deploy command (`deploy` in `.dev-loop.json` or CLAUDE.md). Then verify the deployed system
  (status, health, a smoke check) and report it.

## 7a. Doc audit (`docs` in `.dev-loop.json`)

- Run it every `docs.audit_every` merges (default 10), when the user asks, and before a release. `doctor.sh`
  prints the merges since the last audit and notes `doc audit due`.
- Launch a fresh `doc-auditor` agent (`model` from `models.doc-auditor`) with:

```text
Audit the docs of <absolute path of the main checkout> (on the latest <remote>/<base>), against the code
and, where it is safe and read-only, the running system. Merges since the last audit: <the PRs or tickets>.
Open one ticket per drift, with the evidence <identity mode: as the tester, <plugin>/scripts/as-role.sh
tester gh issue create ...>. List housekeeping in your report instead. Never edit files.
Report: what you checked, the tickets you opened, the maintenance list, what you could not check.
```

- After its report, record the audit:
  `date -u +%Y-%m-%dT%H:%M:%SZ >"$(${CLAUDE_PLUGIN_ROOT}/scripts/paths.sh doc-audit)"`. Its tickets join the
  queue like any other.
- With `docs.prd`, its report has a PRD list. Correct a missing or wrong `PRD:` line yourself. Ask the user about
  the other items in one message: only the user decides the intent. The answer is a requirement (section 1c).
  In dark mode, do not ask, and change neither the PRD nor the feature. Give the list in the last message.

### Docs maintenance

On the doc audit's cadence (`docs.audit_every`), right after the audit, open **one** `docs: maintenance`
ticket (label `docs` when it exists). The auditor finds; a normal implementer cleans up. The ticket body is a
checklist of the housekeeping in `doctor.sh`'s docs notes at audit time and the auditor's maintenance list.
`doctor.sh` prints those notes on every run. They become a ticket only on this cadence, from the notes present
when the audit runs:

- **Planned rows** to move to Features (ticket closed as completed) or to remove (closed as not planned, no
  ticket number, no such ticket).
- **Stale planned tickets** (the ticket of a planned row, open longer than `docs.planned_max_days` with no
  loop branch): you close each as not planned, with a comment that says why, before the maintenance ticket
  starts.
  - In collaborative and grey mode, do this with the user's OK. In grey mode, ask with
    `decisions.sh ask cleanup` (section 8b). In dark mode (section 8a), do it without asking and record it
    (section 8b). This is the same rule as cleanup's closed and stale branches.
  - Before you close a ticket, check that the PRD holds the intent (section 1c).
  - The ticket's row goes in the maintenance branch.
  - When the user declines, the ticket stays open and its row stays. The next `doctor.sh` run notes it again.
- **Journals over budget:** run `scripts/docs-archive.sh journal` (a dry run, then `--apply`). Then refresh
  the journal's `## Standing decisions` section, one line per decision in force, linking its entry.
- **Finished specs:** run `scripts/docs-archive.sh spec <file>` (a dry run, then `--apply`).
- **Oversized docs** (over `docs.max_lines`) to split: at most one per ticket. The others wait for the next
  maintenance ticket.

Skip the ticket when there is nothing to do. It is implemented, reviewed and gated like any ticket (sections 3
to 6). Its `Docs:` line names the files it touches. Real drift (a doc says X, the code does Y) is not
maintenance: the auditor opens one ticket per drift.

## 7b. Architecture review (`architecture` in `.dev-loop.json`)

- Run `${CLAUDE_PLUGIN_ROOT}/scripts/arch-evidence.sh` at the start of a session and after every
  `architecture.cadence` merges (default 20). It is read-only. By default it reads the merges since the
  architect last ran.
- `doctor.sh` prints the merges since the last run and the signals over their thresholds, and notes
  `architect due`.
- Start the architect when `arch-evidence.sh` exits 1 (a signal over its threshold), when the cadence is
  reached, or when the user asks.
- Launch a fresh `architect` agent (`model` from `models.architect`) with:

```text
Review the architecture of <absolute path of the main checkout> (on the latest <remote>/<base>).
Evidence (arch-evidence.sh, merges since your last run): <its output, verbatim>. Factory mode: <factory>.
Propose small refactoring tickets (behaviour unchanged, one finding each, the existing tests as the safety
net) and extraction-ladder steps. Propose step 3 (a separate repository or service) only as a question for the
user. <Identity mode: open tickets as the tester, <plugin>/scripts/as-role.sh tester gh issue create ...>.
Never edit files, merge or close tickets.
Report: the signals and what they mean, the tickets you opened, the ladder steps, what you could not judge.
```

- After its report, record the run:
  `date -u +%Y-%m-%dT%H:%M:%SZ >"$(${CLAUDE_PLUGIN_ROOT}/scripts/paths.sh architect)"`.
- File its tickets with the others. Schedule refactoring tickets next to feature work, not ahead of it, unless
  a signal is red (a new cycle, a component far over budget, a ticket that keeps reopening). Its card and
  Architecture doc changes go through the loop as a docs ticket.
- **The extraction ladder's last step needs the user's go in every mode**, `factory: dark` included. Ask the
  user before you file or start a ticket that moves a component to a separate repository or service.

## 7c. Before a release

The release itself (version, tag, GitHub release) happens only on the user's go. The one exception is
`"factory": "dark"` with `"release": {"unattended": true}`. Then publish with
`gh release create <tag> --target <commit>`, which makes the tag. Never push a tag: the guard refuses it. Only the
user turns this key on. Never propose it in a branch without their request. Before a release:

- Run the doc audit (section 7a). Fix or ticket what it finds, its docs maintenance included.
- Check that the planned list and Features agree with the tickets merged since the last release
  (`git log <last tag>..<remote>/<base>`). Each merged ticket's entry is in Features, not in the planned list.
  Every planned entry links an open ticket.

## 7d. Architecture design, before the first tickets

The `architect` agent also has a design mode. It proposes a design from the PRD. It needs no merges, no cards
and no `architecture` block. Use it:

- for a new project: no component cards, no product code and no tickets yet;
- before you slice a large new part of the PRD: a part that needs a new component, or that changes the
  interface between components;
- when the user asks.

Unless the user asks, do not run it:

- for a part whose design is already agreed, refused or waiting for an answer (in `docs/DECISIONS.md` or in a
  ticket), unless a PRD change contradicts that design;
- for a very small PRD, for example one script. Tell the user in one line that you skipped the design.

1. Launch a fresh `architect` agent (`model` from `models.architect`) with:

```text
Mode: design. Propose a design for <the whole PRD | the part of the PRD: its section> in <absolute path of the
main checkout> (on the latest <remote>/<base>). PRD: <the docs.prd files, or the spec that CLAUDE.md names>.
Read docs/DECISIONS.md, the Architecture doc with its planned section, the component cards and the code, if they
exist. Keep the design as small as the PRD permits. Never edit files or open tickets.
Report: the questions with recommended answers, the large choices with options and a recommendation, the
components as card headers, the proof that the product works and the first code ticket, the growth, what you
left out on purpose.
```

2. Create the `docs/` ticket of step 3 with the proposal in its body, so that a new session does not lose it. Then
   get the agreement. Before it, start no implementer for this ticket and create no code ticket of this design.
   Other work continues.
   - **`collaborative` and `grey`:**
     1. Mark the ticket: `waits for the user's agreement to the design` is the first line of its body, and a comment.
     2. In `grey`, record each question and each large choice (section 8b), with the ticket: `decisions.sh ask prd`
        for a question that changes what users get, else `decisions.sh ask architecture`.
     3. Show the user the proposal and its questions, with the recommended answers. A new session that finds the
        mark asks again.
     4. After the agreement, write the answers, the OK and its date in a comment, and remove the first line. In
        `grey`, only then run `decisions.sh answer` for each question.
   - **`dark`:** use the recommended answers and options without a question. Record each large choice with
     `decisions.sh add architecture`, and each answer that changes what users get with `decisions.sh add prd`. The
     report at the stop then contains them (section 8b).
   - **In every mode**, a question or a choice with a stop condition (section 8) goes to the user. The architect
     marks them `STOP`; look for others yourself. A move of an existing component to a separate repository or
     service also needs the user's go (section 7b). In `dark`, the ticket gets the mark of `collaborative` until
     the user has answered these.
   - **A requirement that the design needs and the PRD does not have:** the architect gives it as a question, and
     never adds it. An answer of the user that gives or changes a requirement goes through section 1c (with
     `docs.prd`). That PRD change has its own `docs/` ticket, and the ticket of step 3 depends on it. In `dark`,
     the recommended answer is a choice of the loop: it goes to `docs/DECISIONS.md`, not to the PRD.
   - When an answer changes the design, launch a fresh architect with the same prompt and the answers.
   - When the user refuses the design, comment that on its ticket. In `grey`, then run `decisions.sh answer` for
     each of its questions. Close the ticket, and create the tickets without the design (section 1). When the
     user wants no design from the start, do not run the architect. In both cases, the first ticket records it in
     `docs/DECISIONS.md`.
3. One `docs/` ticket holds the design, with `PRD: none`. After the agreement, put the agreed proposal and all
   answers in its body. A normal implementer does it, through the review and the gate. The code tickets of this
   design depend on it. It gets no scenarios, because it builds nothing.
   - **In `grey` or `dark`, when scenarios are on and the store has no valid required scenario at the agreement**,
     do not gate this ticket alone: that gate is red. Create the first code ticket (step 4), and comment `gate in
     one train with #<first code ticket>` on the design ticket. This stays true after the next step fills the
     store. Run the `scenario-writer` for the code ticket. Stack its branch on the design branch, and the design
     branch on the `docs/` branch of the PRD change, if there is one. Gate all in one train, as in the table of
     section 1c (step 7).

   The ticket writes no cards, because a card describes code that exists. It writes:
   - one entry in `docs/DECISIONS.md` for the choices and the answers, with the alternatives. In `dark` mode,
     it says that the loop used the recommended answers;
   - the design, with the proposed card headers, under `## Planned (not built yet)` in the Architecture doc
     (the `architecture` aspect of `docs`; for a folder, its index). A planned change to an existing component
     goes there too. Without this aspect, the design goes into the entry in `docs/DECISIONS.md`.

   In the implementer's prompt (section 3), replace "Describe only what is built" with one of these texts:
   - With an `architecture` aspect: "Write the agreed design under `## Planned (not built yet)` in
     <the Architecture doc>. This section is allowed to describe what is not built, also when the project's
     `CLAUDE.md` says that the docs describe only what is built. Create no component cards."
   - Without it: "Write the agreed design into the entry in `docs/DECISIONS.md`. Create no Architecture doc and
     no component cards."
4. Then create the code tickets (section 1). The first one builds what the proposal says under "Proof that it
   works". Copy the planned part that a ticket builds into its body. The planned part is not a requirement: the
   `PRD:` line of a feature ticket names the PRD section that the part answers (section 1c). Each of these
   tickets has this acceptance criterion (a file check): "The card of each component that this ticket builds or
   changes exists in `architecture.cards` (default `docs/architecture/`) and describes only what is built.
   `depends_on` names only components that have a card. When the project has an Architecture doc, the built part is no longer in its
   planned section."
   An entry in `docs/DECISIONS.md` is history: nobody removes parts from it.

- **When a PRD change (section 1c) contradicts an agreed design**, change the design too. For a large change, run
  the design mode again for that part. For a small one, the ticket that builds the change, or else the `docs/`
  ticket of the PRD change, corrects the planned section or adds a new entry to `docs/DECISIONS.md`. Its
  implementer's prompt then has the replacement text of step 3. A dropped requirement takes its planned parts with
  it.
- **Do not record a design run** in the architect marker (`paths.sh architect`). Only a review writes it. A
  design run thus does not change the cadence of section 7b.
- The cards alone do not turn the architecture check on. When there is code with dependencies, propose
  `architecture.check` as step 3c of the `setup` skill says.

## 8. Decisions and stop conditions

- When the spec is silent, choose the simplest option that fits it. Add one entry to `docs/DECISIONS.md`
  (date, decision, reason, alternatives) and continue. Do not stop for it.
- These stop conditions are the only list, the same in every mode (`factory` collaborative, grey or dark).
  Stop and ask the user only for:
  - a missing or rejected credential;
  - a paid action above the project's cost cap;
  - a spec contradiction where both readings change stored data or behaviour the user relies on;
  - anything unsafe or irreversible (production data, real money, real orders, deleting history, security
    settings).
- A critical decision (section 8b) is not a stop condition. In grey mode, the loop asks and continues with
  other work. In dark mode, it decides and reports.
- Deploy timing follows section 7 in every mode.

## 8a. Factory mode (`factory` in `.dev-loop.json`)

`collaborative` (the default) is everything above. `grey` and `dark` keep the same loop and the same stop
conditions (section 8). They change where the user looks, not who is responsible. The two modes differ in one
point: who makes a critical decision (section 8b). In `grey`, the user makes it. In `dark`, you make it, and you
report it when the loop stops.

In both modes:

- **Scenarios are on** unless `.dev-loop.json` sets `"scenarios": false` (an explicit option always wins). The
  gate is red until the scenario store holds at least one valid required scenario. `doctor.sh` reports it as
  `MISSING factory <mode>`.
- **The user looks at scenarios, outcomes and the verifier's reports**, not at diffs. List new and changed
  scenarios in the issue (section 1b). Report outcomes in user terms. Never ask the user about a diff. The
  `code-reviewer` alone reviews the code, and its APPROVE is still required.
- **A ticket starts only when its scenarios exist.** Run the `scenario-writer` when you create the ticket.
  Launch its implementer after the writer reported them. Section 1b names the one exception.

Only in `dark`:

- **Cleanup:** `cleanup.sh --apply` also deletes the closed and stale branches, without asking. The docs
  maintenance (section 7a) closes stale planned tickets as not planned, with a comment, without asking. In
  `grey`, both need the user's OK, as in `collaborative`.

## 8b. Critical decisions (`grey` asks, `dark` reports)

This is the only list of critical decisions. Other texts link to it. A decision is critical in these cases
(`<kind>` is the word that `decisions.sh` uses):

1. **`gate`**: a gate rule becomes weaker. Examples are a check that is removed or changed to find less, a
   narrower docs map or a higher limit. This is also so outside `.dev-loop.json`: a Makefile target, a linter
   configuration, a CI file. A looser architecture rule is one too: a new baseline entry, a higher
   `max_lines` or budget, a `layer` change that permits more, a wider `depends_on`, or narrower `paths`.
   `release.unattended` set to `true` is one too, and it needs the user's request in all modes.
2. **`cleanup`**: the loop deletes a closed or stale branch, or closes a planned ticket as not planned.
3. **`prd`**: the loop adds, changes or drops a requirement in the PRD (section 1c), or selects an answer to a PRD
   question that changes what users get.
4. **`architecture`**: the loop selects an architecture option.

`${CLAUDE_PLUGIN_ROOT}/scripts/decisions.sh` keeps the decisions and the questions on disk. A restart or a
context summary does not lose them. Put each text in single quotes, so that the shell does not change it,
and use no apostrophe in the text. Never put secrets or personal identifiers in it.

**In `grey`, ask before the decision.**

1. Record the question first:
   `decisions.sh ask <kind> ticket=<n> what='<the question>' recommend='<your recommendation>' why='<why>'`.
   Add a stable `key='<text>'` when the question can come again. The key names the exact change, with the new
   value: an OK for a limit of 70 is not an OK for 50. If `ask` then says "already asked", use the answer that it
   prints, or wait for it. Do not record the question a second time.
2. Ask the user, with your recommendation.
3. Only the work that depends on the answer waits. Continue with the other tickets.
4. After the answer, first write it on the ticket as a comment (without a ticket: in `docs/DECISIONS.md`). For a
   gate rule, also write the user's OK and its date in the branch's notes (`## Config` or `## Architecture`),
   because the reviewer looks for it.
5. Only then run `decisions.sh answer <id> '<the answer>'`. After it, no session shows the question again. Thus an
   answer that is not on the ticket is lost when the session ends before the work.
6. A new session asks each waiting question again. When only waiting work is left, stop. List the waiting
   questions in the last message.

**In `dark`, record each critical decision when you make it**, not at the end:

```text
decisions.sh add <kind> ticket=<n> what='<what>' why='<why>' alternative='<the alternative>' \
  reverse='<how to reverse it>'
```

- For deleted branches, one entry for each `cleanup.sh --apply` run is sufficient. Name the branches, and give
  the bundle that the run printed under `reverse`.
- The gate itself records each branch of a green train that changes `.dev-loop.json`. Do not record that change
  again. Record the other weaker rules yourself, before the gate (section 5): baseline entries, card headers, and
  checks in a Makefile, a linter configuration or a CI file. The implementer names them in the notes and in the
  report.

**Report when the loop stops, for any reason** (the work is done, a stop condition, an error, the end of the
session). Do this in `dark`, and in each other mode when decisions are not reported yet (the project was in `dark`
before):

1. Run `decisions.sh report`. It prints all decisions that are not reported, gate changes first.
2. Show the user each entry in plain words: what, why, the alternative, and how to reverse it. Keep the gate
   changes at the top. After them, put the most important decision first.
3. Then run the `decisions.sh reported <id>...` command that the report printed. Never run it before you showed
   the entries. It marks only these ids, so a decision that came later stays for the next report.
4. In the last message, give each of these decisions again in full: what, why, the alternative, and how to reverse
   it. A run without a user shows only its last message. When there are none, say "No critical decisions." in one
   line.

Only this report marks entries: not the start of a session, not a compaction, and not a session that only looks
(for example for the status).

## 9. Talking to the user

- Use plain language. Lead with the result (what now works, what was merged, what the run produced), then what
  is next.
- Do not use internal jargon, ticket-phase codes or milestone names. Say what a thing does in the real world.
- Ask only when the answer changes what you do, and ask everything you need at once.
- Never put secrets or personal identifiers (real user names, account numbers, emails, private hostnames) in
  the repository, commits, issues, PRs or prompts. Use role words and placeholders.

## Testing without overloading the machine

Heavy work (full suite, coverage, e2e, big builds) runs only through `${CLAUDE_PLUGIN_ROOT}/scripts/heavy.sh`.
It queues the work in a fixed number of machine-wide slots under a memory cap. The batch gate does this for
you. Implementers run targeted tests only. The Stop hook runs only the fast check. Never start a heavy command
outside the queue, and never more than the gate at once.
