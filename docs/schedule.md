# Durable schedule (optional)

Some work must happen at a set time. Examples are a check after a nightly job, a run while an external system
is open, or a new measurement after a date. A timer inside a session stops when the session ends. The durable
schedule stays.

`<plugin>` is the folder of the installed plugin: see [The plugin path](../README.md#the-plugin-path).

## The schedule file

The schedule is one file for each project, outside git: `~/.dev-loop/<repo>/schedule.md`
(`<plugin>/scripts/paths.sh schedule`). Each item is one line:

```markdown
- 2026-11-23 18:30 | #42 | business | re-run the latency check after the nightly import
```

The fields are:

1. the time (`YYYY-MM-DD HH:MM`), in the time zone `schedule.timezone` (default: the zone of the machine);
2. the ticket (`#<n>` or `-`);
3. a window tag (a word such as `business`, or `-`);
4. what to do.

`<plugin>/scripts/schedule.sh` keeps the file:

| Command | What it does |
|---------|--------------|
| `schedule.sh add <YYYY-MM-DD> <HH:MM> <#ticket\|-> <window\|-> <what to do...>` | Adds an item. It refuses an incorrect date or time (exit 2). The same item a second time changes nothing. |
| `schedule.sh done <line\|#ticket>` | Marks the item on that line as done, or all pending items of the ticket. The line becomes `- [x] ...` and stays as a record. If nothing matches, the exit status is 1. |
| `schedule.sh list` | Prints each pending item in time order, with its class and line. |
| `schedule.sh check [--days <n>]` | Prints the `OVERDUE`, `DUE` and `UPCOMING` items. It prints nothing when there are none. |
| `schedule.sh check --overdue [--issue]` | Prints only the `OVERDUE` items. The exit status is 1 when there are any, else 0 without output. `--issue` also files them on GitHub (exit 2 when that fails). See [the daily timer](#daily-overdue-safety-net). |

The classes are:

- `OVERDUE`: on a day before today.
- `DUE`: today, at or before the current time.
- `UPCOMING`: in the next `schedule.days` days (default 7).

Other facts:

- The scripts compare times as text in the zone of the schedule (`TZ=<zone> date`). They do no date arithmetic
  on clock times, so Linux and macOS give the same result.
- A line that starts with `- ` and has an incorrect format is ignored. The scripts name it on stderr and in
  `doctor.sh`.
- The scripts assume that there is only one writer (the orchestrator). `add` and `done` do not lock the file.

## Turn the schedule on

Add `"schedule": {}` to `.dev-loop.json`, or for example
`"schedule": {"timezone": "Europe/Berlin", "days": 7}`. Then:

- **The SessionStart hook** runs `schedule.sh check` at each session start, and after a clear or a compaction
  (when Claude Code shortens the conversation).
  - It puts the output into the context of the session.
  - It tells the session to do the due items first, and to make a new timer for each upcoming item.
  - It prints nothing when there is nothing to do.
- **`status.sh`** shows the overdue, due and upcoming items (`schedule` in `--json`).
- **`doctor.sh`** notes each overdue item and each malformed line. It reports a time zone that is not in
  `/usr/share/zoneinfo`. `check`, the hook and `status.sh` also warn about such a zone, because `date` then
  uses UTC.

Without the key, the hook does nothing, `status.sh --json` has no `schedule` field, and nothing else changes.

When the orchestrator schedules work for a set time, it adds a line, a timer in the session and a comment on
the ticket. Future work without a time stays in the spec as pending. It does not become a parked ticket.

## Named windows

A window is a time range with a name. A window tag can name a window in `schedule.windows`, in the time zone
of the schedule:

```json
"schedule": {"timezone": "America/New_York", "windows": {"business": "Mon-Fri 09:30-16:00", "night": "Fri 22:00-02:00"}}
```

The format is `<days> <HH:MM>-<HH:MM>`:

- The days are `daily`, or a list with commas of `Mon` to `Sun` and ranges (`Mon-Fri`, `Sat,Sun`, `Fri-Mon`).
- The start is inside the window. The end is outside. `24:00` is permitted as an end.
- An end before the start continues after midnight: `Fri 22:00-02:00` is Friday 22:00 to Saturday 02:00.

With a named window:

- `schedule.sh add` warns on stderr when the time of the item is outside its window. It still adds the item.
- `schedule.sh check` gives the same warning below the item.
- Both also warn when the window has an incorrect format.
- `doctor.sh` reports a malformed window (`MISSING`). It notes an item whose tag names no window.

Without `schedule.windows`, a tag is only a label, and the scripts do not check it.

## Daily overdue safety net

The SessionStart hook helps only when a session starts. For a day without a session, your own timer can run
this command one time each day, from the repository:

```bash
<plugin>/scripts/schedule.sh check --overdue --issue
```

- When items are overdue, it opens one issue with the label `scheduled-due` and the list of items. It creates
  the label when it is missing.
- When such an issue is already open, it replaces the text with the current list.
- When nothing is overdue, it prints nothing, exits with 0 and does not use GitHub.
- It runs `gh` through `as-role.sh orchestrator`. Outside identity mode, this is your own `gh` login.
- The issue names the schedule file with `~`, never with the full path of your home directory.

| Exit | Meaning |
|------|---------|
| 0 | Nothing is overdue. |
| 1 | Items are overdue, and the issue is filed. |
| 2 | Items are overdue, but the issue is not filed. `gh` failed, for example because of an expired token or no network. The reason is on stderr. |

**Look for exit 2.** It means that the safety net does not reach you.

When you get the issue, do the items, mark them as done, and close the issue.

### Install the timer

Nothing installs the timer. It is off until you add it. In the files below, replace:

- `<repo>` with the absolute path of the repository;
- `<home>` with the absolute path of your home directory (`launchd` does not expand `~`);
- `<name>` with a short name for the repository;
- `<plugin>` with [the plugin path](../README.md#the-plugin-path) as an absolute path. After a plugin update,
  change it to the new version.

### Linux: systemd user units

systemd is the service manager of most Linux systems. Create
`~/.config/systemd/user/dev-loop-overdue-<name>.service`:

```ini
[Unit]
Description=dev-loop overdue schedule check for <name>

[Service]
Type=oneshot
WorkingDirectory=<repo>
ExecStart=<plugin>/scripts/schedule.sh check --overdue --issue
# Exit 1 means "items overdue, issue filed", not a failed run; exit 2 (not filed) stays a failure.
SuccessExitStatus=1
```

Create `~/.config/systemd/user/dev-loop-overdue-<name>.timer`:

```ini
[Unit]
Description=Daily dev-loop overdue schedule check for <name>

[Timer]
OnCalendar=*-*-* 08:00
Persistent=true

[Install]
WantedBy=timers.target
```

Then run:

```bash
systemctl --user daemon-reload && systemctl --user enable --now dev-loop-overdue-<name>.timer
```

- `Persistent=true` runs a missed day at the next boot.
- User timers run only while you are logged in. To change this, turn on `loginctl enable-linger` for your
  user.
- `journalctl --user -u dev-loop-overdue-<name>` shows the runs.
- A run that could not file the issue leaves the unit `failed`. `systemctl --user --failed` lists it.

### macOS: launchd agent

`launchd` is the service manager of macOS. Create `~/Library/LaunchAgents/dev-loop.overdue.<name>.plist`:

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>dev-loop.overdue.<name></string>
  <key>ProgramArguments</key>
  <array>
    <string><plugin>/scripts/schedule.sh</string>
    <string>check</string><string>--overdue</string><string>--issue</string>
  </array>
  <key>WorkingDirectory</key><string><repo></string>
  <key>EnvironmentVariables</key>
  <dict><key>PATH</key><string>/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin</string></dict>
  <key>StartCalendarInterval</key>
  <dict><key>Hour</key><integer>8</integer><key>Minute</key><integer>0</integer></dict>
  <key>StandardOutPath</key><string><home>/Library/Logs/dev-loop-overdue.<name>.log</string>
  <key>StandardErrorPath</key><string><home>/Library/Logs/dev-loop-overdue.<name>.log</string>
</dict>
</plist>
```

Then run:

```bash
launchctl load ~/Library/LaunchAgents/dev-loop.overdue.<name>.plist
```

- The `PATH` must include `gh`, and `jq` or `python3`.
- `launchd` starts a run that it missed during sleep at the next wake. It does not start a run that it missed
  while the Mac was off.
- The log in `<home>/Library/Logs/` contains the output of each run. Only you can read it, unlike a file in
  `/tmp`.
- `launchctl list dev-loop.overdue.<name>` shows `"LastExitStatus"`. A value that is not zero means that the
  last run found overdue items or failed. The log tells you which one. `launchd` usually reports a wait
  status, which is the exit code multiplied by 256.

### Remove the timer

1. Disable the timer: `systemctl --user disable --now dev-loop-overdue-<name>.timer` on Linux, or
   `launchctl unload ~/Library/LaunchAgents/dev-loop.overdue.<name>.plist` on macOS.
2. Delete its files.
