# Status

This page tells you how to see what the loop does now. `<plugin>` is the folder of the installed plugin: see
[The plugin path](../README.md#the-plugin-path).

A session that waits for a 20-minute gate looks the same as a stalled session. If you ask the session, you
wake it. Use the status command instead:

- In Claude Code, run `/dev-loop:status`.
- In a terminal, run `<plugin>/scripts/status.sh` from a folder inside the project.

The command is read-only. It never writes, sends signals or locks anything.

## What it shows

- **The gate:** whether it runs (from `train-running.txt` and its process id), and the train. For each stage
  that runs, it shows the elapsed time, the log, and the seconds since the log last grew.
- **The heavy slots:** how many are in use, and what holds each slot (process id, repository, command). The
  slots are for the full machine, so it reads the event logs of all repositories in `~/.dev-loop`.
- **The worktrees of the loop:** the branch, the ticket, and the age of the last commit and of the notes file.
  It also shows whether the branch is pushed, and the commits ahead of and behind the base. It reads the local
  remote-tracking refs and does not fetch.
- **The last merge**, from the ledger (the record of merges).
- **The number of open tickets** (`gh issue list`). `--no-gh` skips it.
- **The last event of the orchestrator**, with its age.
- **The agents in flight:** the agents that started (`agent-started` or `watchdog-resumed`) and did not end.
  An agent ends with `agent-reported`, with a merge of its ticket (a `merged` event or the ledger), or with an
  `idle` event.
- **The schedule**, with `schedule` in the configuration: the overdue, due and upcoming items of the
  [durable schedule](schedule.md).
- **The critical decisions**, in grey and dark mode, or when there are any: how many are not reported, and how
  many questions wait for the user. See [Critical decisions](scenarios.md#critical-decisions).
- **The verdict**, on the last line.

`--json` prints one object for programs. The start of `scripts/status.sh` lists its fields. New versions only
add fields.

## The verdict

| Verdict | Meaning |
|---------|---------|
| `idle` | Nothing runs and nothing is in flight. A recent event is not work. |
| `idle (the last gate died: train-running.txt is stale)` | The last gate stopped without cleanup. |
| `working` | A loop worktree has work that is not merged, or an agent is in flight. Worktrees without a change since the last `idle` event of the orchestrator do not count. |
| `waiting on <what> (output <n>s ago)` | A gate stage runs, a heavy job of this repository runs, or the last `waiting` event of the orchestrator is still true. |
| `waiting on heavy slot (queued)` | The job of the gate that runs waits in `heavy.sh` for a free slot. A long job of another repository can cause this. |
| `possibly stalled: no event or output for <n> min` | The newest evidence is older than `watchdog.stall_minutes` (default 30). |

**When a wait ends.** A `waiting` event can name branches, for example `waiting detail="gate feat/12-x"`. The
wait ends when a gate result or a merge of one of these branches comes after it. The event log or the ledger
shows this. File names and URLs in the detail are not branches.

**The evidence for `possibly stalled`** is an event, a stage log, a worktree commit or a notes file.

- While the gate runs, only its own evidence counts: the stage logs, `train-running.txt`, the gate events of
  this repository, and a live queued heavy job of this gate. Thus the commits or heavy jobs of an implementer
  never hide a stage that hangs.
- The events of other repositories never count.
- A stage that prints nothing for longer than `stall_minutes` shows as possibly stalled. If the project has
  slow, silent suites, increase `stall_minutes`. The heartbeat makes sure before it acts on the verdict.

## The event log

The event log is `~/.dev-loop/<repo>/events.jsonl` (`<plugin>/scripts/paths.sh events`). It has one JSON line
for each step:

```text
{"t": "<UTC>", "who": "gate|merge|heavy|orchestrator", "event": "...", ...}
```

All other values are strings.

| Writer | Events (and their values) |
|--------|---------------------------|
| `gate-train.sh` | `train-started` (`pid`, `branches`), `stage-started` (`stage`, `log`), `stage-ended` (`stage`, `rc`, or `result: stopped`), `train-ended` (`rc`, `result`: green, red, conflict, error) |
| `merge-train.sh` | `merge-started`, `merged` (`branch`, `ticket`), `merge-ended` (`rc`) |
| `heavy.sh` | `queued`, `slot-acquired`, `slot-released` (`slot`, `pid`, `rc`, the command as `detail`, and `gate_pid`) |
| `event.sh` | The steps of the orchestrator |

`gate_pid` is there when the gate runs the job. `gate-train.sh` exports its process id as `DL_GATE_PID`.

The orchestrator records its steps with `scripts/event.sh <event> [key=value ...]`. Examples:

```text
event.sh agent-started ticket=12
event.sh agent-reported ticket=12
event.sh waiting detail="gate train feat/12-x"
event.sh idle detail="nothing in flight"
```

It records `idle` at the end of a session or after a release.

- Each line is one append.
- At 1 MiB, the log moves to `events.jsonl.1`. The scripts keep one old file.
- The scripts ignore a failed write, so the log never causes a gate to fail.
- Only `status.sh` reads the log.

## The heartbeat

The heartbeat is a stall watchdog: it finds work that hangs. Background notifications wake the orchestrator
when a job ends. They do not wake it when a command hangs or an agent never reports.

When the orchestrator only waits, the `dev-loop` skill (section 2a) tells it to do these steps:

1. Record `waiting` with `event.sh`.
2. Schedule a fallback wake-up in `watchdog.wake_minutes` (default 25), with the scheduling tool of the
   session. If there is no such tool, start a background command that waits that long and then exits.
3. After the wake-up, run `status.sh --json`.
4. If something moved, wait again.
5. If the state is `stalled`, make sure first. Does the process tree of the stage still use CPU? Did the
   worktree of the agent change?
6. Only then act:
   - Read the end of the log, then stop the loop command that hangs. The orchestrator can stop only the stage
     processes of the gate and the heavy jobs that its gate started.
   - Resume or replace an agent that did not report.
7. Record the action with `event.sh`.

The orchestrator never stops a process that is not part of the loop. `"watchdog": false` turns the heartbeat
off.
