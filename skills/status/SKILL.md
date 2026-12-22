---
name: status
description: Show what the dev loop is doing right now without waking the session that runs it. It shows the batch gate and its current stage (with how long ago its log last grew), the heavy-job slots and what holds them, each loop worktree, the last merge, open tickets, the orchestrator's last step, the overdue and upcoming scheduled items, and a verdict (idle, working, waiting on something, or possibly stalled). Use when asked for the loop's status, whether the loop or the gate is stuck or still running, or what the loop is waiting on.
---

# Status

Run it from the project. Any worktree of the project, and any terminal or session, works:

```bash
${CLAUDE_PLUGIN_ROOT}/scripts/status.sh            # add --no-gh to skip the open-ticket count
```

It only reads these sources:

- Files under `~/.dev-loop/<repo>/`: the event log `events.jsonl`, `train-running.txt`, the stage logs, the
  notes, and the ledger (the log of merges).
- git.
- `gh issue list`, for the ticket count.

It never writes, signals or locks anything, so it is safe to run while the loop works. `--json` prints the
same information as one object.

With `schedule` in `.dev-loop.json`, it also shows the overdue, due and upcoming items of the durable schedule
(`schedule: <n> overdue, <n> due, <n> upcoming ...`). Name the overdue items to the user.

In grey and dark mode, it also shows
`critical decisions: <n> not reported, <n> questions waiting`. It shows this line in each mode when one of the
numbers is not 0. When a question waits, tell the user: some work waits for the answer.
`${CLAUDE_PLUGIN_ROOT}/scripts/decisions.sh report` prints the entries. Do not mark them as reported here: only
the report at the stop of the loop does that.

## Report

Start with the last line, the verdict, in plain words. Then give the evidence for it:

| verdict | what to tell the user |
|---------|-----------------------|
| `idle` | Nothing is running and nothing is in flight. There is no gate, no heavy job of this project, no wait that still holds, and no agent that started and did not report. No agent worktree has unmerged work that changed since the orchestrator's last `idle` event. A recent orchestrator step on its own is not work. |
| `idle (the last gate died: train-running.txt is stale)` | The last gate was killed before it could clean up. Its train did not finish, so run the gate again. |
| `working` | An agent is in flight (the `agents in flight` line) or a loop worktree has unmerged work, and something moved within the threshold. Name the newest: a commit, a notes file, or an event. |
| `waiting on gate stage <name> (output <n>s ago)` | The batch gate is running that stage, and its log grew <n> seconds ago. It is alive, just slow. Give the stage's elapsed time. |
| `waiting on heavy job in slot <n> ...` | A heavy command of this project holds that slot. |
| `waiting on heavy slot (queued)` | The gate's own heavy check waits in `heavy.sh` for a free slot. All slots are busy, maybe with another project's long job. The gate is alive, not stalled. |
| `waiting on <what> ...` | The orchestrator's last step said that it waits on that (agents, a review, ...). A wait on a gate or branches ends by itself when a gate result or a merge of those branches comes after it. The orchestrator line then says `the wait is over: ...`. |
| `possibly stalled: no event or output for <n> min` | Nothing moved for longer than `watchdog.stall_minutes` (default 30): no event, no stage log growth, no commit or notes change. While the gate runs, only the gate's own output counts. |

For `possibly stalled`, point at this evidence:

- The gate line: is its pid alive? Which stage runs, and for how long?
- The stage log: `tail` it to see where it stopped.
- The heavy slots: does a job hold a slot for a long time?
- The worktrees whose commit and notes are oldest.

Do not kill processes or remove files on your own. Suggest the step and wait for the user's OK. If a gate's
pid has ended but the gate still shows in `train-running.txt`, the gate was killed. The fix is to run the gate
again.

The loop has its own heartbeat (the `dev-loop` skill, section 2a). When its fallback wake-up fires, it reads
the same verdict with `--json`. It confirms a stall before it stops anything of the loop's own. The gate
itself stops a check with `stall_minutes`, which shows as `<name> stalled: no output for <n> min`.
