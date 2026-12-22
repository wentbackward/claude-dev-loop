# Permissions, the git guard and targeted commands

This page describes three layers:

1. [Permission modes](#permission-modes): the allow, ask and deny rules in the Claude Code settings.
2. [The git guard](#the-git-guard): a hook that reads each git command.
3. [Targeted commands](#targeted-commands): a hook that checks the arguments of test and format commands.

The guard and the rules are **tripwires** on the command line of an agent. They stop mistakes, not an agent
that wants to go around them. The real barrier is
[the protection of the remote](#the-protection-of-the-remote).

`<plugin>` is the folder of the installed plugin: see [The plugin path](../README.md#the-plugin-path).

## Permission modes

The loop operates in the same way in the default, auto and bypass permission modes of Claude Code. For this,
the project needs some permission rules.

### Apply the rules

This is the step of the owner. An agent must not change its own permissions, and auto mode refuses it.

1. List the missing rules (a dry run): `<plugin>/scripts/permissions.sh`.
2. Read the list. The last line is the command that applies the rules, with the absolute path of the plugin.
3. Type that line at the Claude Code prompt. The `!` runs it in the session as the owner:

   ```text
   ! <plugin>/scripts/permissions.sh --apply
   ```

In a terminal, run the same command without the `!`.

The setup and doctor skills show you this line and wait. They do not change the settings files.

**Run the script again:**

- after an update of the plugin;
- after a change of the mode (`factory`), `release.unattended` or `guard`;
- after a change of `fast_check`, `checks` or `targeted`.

**What the script removes.** It removes only rules that it wrote itself, in this or an earlier version, and that the
present version and mode do not need: ask rules, and the allow rules of `release.unattended`. The dry run shows each
one as `- ask <rule>` or `- allow <rule>`. All other rules and keys
stay. `Bash(git tag *)` can also be your own rule. The script removes it only when the old rule
`Bash(*gh release *)` is in the same file. A rule of your own that has exactly the text of another old rule goes too: read
the dry run before you apply it.

**If you removed the ask rules.** When the rules were applied before, and no ask rule of the plugin is left in
`.claude/settings.json`, the script does not add them again. It says so in one line. To get them back, add one of them
to the `ask` list, for example `Bash(git fetch *:**)`, and run the script again. If you removed only some of them, the
dry run shows them as `+ ask <rule>`, and `--apply` adds them. Before you set `release.unattended`, read
[what the key then does](#the-rules-and-the-factory-mode).

**After a change of `base_branch` or `github.feature_patterns`,** the script does not know the old ask rules that name
the old branch or pattern, such as `Bash(*git*push* master)`. Delete them yourself. Only versions up to 0.11.0, and
projects without the guard, have such rules.

### The shared rules: `.claude/settings.json`

You commit this file. It gets the rules of `templates/settings.json` and the rules of the project.

**Allow:**

- the read-only git commands, `git fetch`, `git worktree`, `git add` and `git commit`;
- `git tag -l`, `git tag --list`, `gh release list` and `gh release view`;
- exactly `git merge --ff-only <remote>/<base>`, which updates the local base branch;
- exactly `git rebase <remote>/<base>`, `git rebase --continue`, `--abort` and `--skip`. No rule
  allows any other rebase, such as `--onto`, so it asks in the default mode;
- `gh issue` and `gh pr` with `view`, `list`, `create`, `comment` and `edit`; also `gh issue close`,
  `gh pr diff` and `gh pr checks`;
- exactly `git push -u <remote> HEAD`. This is the only push command that an implementer types: it
  pushes its checked-out branch;
- one exact rule for each command of `fast_check` and `checks`. A command `a && b` gets one rule for each
  part;
- with `targeted`, one `Bash(<prefix> *)` for each accepted entry (`Bash(<prefix>*)` when it ends in `/`). The
  guard checks the arguments.

**Ask** (each rule starts with the exact command, so text that quotes a command does not ask):

- the forms of `git tag` that make, change or delete a tag: `git tag v...`, and the options `-a`, `-s`, `-u`, `-m`,
  `-F`, `-f` and `-d` with their long forms;
- `gh release create` (also as `new`), `edit`, `upload`, `delete` and `delete-asset`;
- `gh release` with an option before the subcommand, such as `gh release -R <owner>/<repo> create v1.0`;
- `git fetch` with a colon in its arguments, such as `git fetch . feat/x:main`. A refspec (a source and
  destination pair) can write or move a local branch. The command that
  [restores a branch](branch-lifecycle.md) also asks. A repository URL with a colon asks too: use the name of
  the remote. This rule matches only a command that starts with `git fetch`, so it does not ask for a commit
  message that contains "fetch" and a colon. Claude Code can show a warning for this rule, because its `:*` is
  not at the end. This is not checked in a live session.

There is no ask rule for what [the git guard](#the-git-guard) refuses: pushes of tags, of the base branch and of
deletions, `git -c`, `--upload-pack`, `rebase --exec` and a forced worktree removal. `permissions.sh` asks the guard
one harmless and one forbidden command. When an answer is wrong, it writes ask rules for these commands. This occurs
with `"guard": false`, without `python3`, or with a Python older than 3.9. Those rules match text at any position. Thus
they also ask for a command that only quotes such a push.

**The short set needs an active guard.** Run `permissions.sh --apply` again after you set `"guard": false`, or when
`python3` is no longer there. You commit the list, so it also assumes a `python3` that works on each machine of the
project. When you disable the plugin, its hooks stop too, and no script can see this. Then the deny
rules stay, but nothing asks before a push of the base branch or of a tag in bypass mode.

**Deny** (matched at any position in a command):

- force pushes (`--force`, `--force-with-lease`, `-f`, `+<ref>`, `:+<ref>`);
- `gh repo delete` and `gh pr merge --admin`;
- `sudo`;
- `.env` files and role credentials.

The template also denies `gh auth token`, `git reset --hard origin`, `rm -rf /` and `rm -rf ~`.

### The local rules: `.claude/settings.local.json`

This file is only for this machine. `permissions.sh --apply` adds it to `.gitignore`. It gets:

- **The scripts of the plugin**, at the plugin path of this machine. The version is a wildcard, so the rules
  stay valid after a plugin update:
  `~/.claude/plugins/cache/<marketplace>/dev-loop/*/scripts/gate-train.sh *`, written as an absolute path.
- **An ask rule** for `cleanup.sh --apply`, but not in `dark` mode. In that mode, the loop deletes branches without a
  question.
- **Ask rules** for `heavy.sh gh release ...` and `as-role.sh <role> gh release ...`, because the shared rules do not see
  a command behind a wrapper. They also ask for `list` and `view`: run these without the wrapper.
- **Narrow rules for `heavy.sh` and `as-role.sh`**, because these scripts run the command that they get. The
  allowed uses are `heavy.sh <command>` for each project command, and
  `as-role.sh implementer git push -u <remote> HEAD`.
- **`permissions.additionalDirectories`**, with the absolute directories outside the project that the loop
  writes to with the Write and Edit tools:
  - the notes directory, where the implementers write their notes files;
  - with `worktrees_dir`, that directory and a gate worktree outside it.

Auto mode and acceptEdits approve edits only in the working directory and in these directories. The script
never adds the parent directory of the project, or any directory that contains the project. That would open
all projects next to it.

### What each mode does

| Mode | Effect of the rules |
|------|---------------------|
| default | The allow list prevents prompts that stop background agents. Other commands ask. |
| auto | The rules decide first, then the classifier (the automatic check of Claude Code). |
| bypass | Allow rules have no effect. Deny rules still block, and ask rules still ask. |

In every permission mode, releases and tags ask, and force pushes and tag pushes are refused. The one exception is
[`release.unattended`](#the-rules-and-the-factory-mode) in a `dark` project: to make a release or a tag then does
not ask. The limits are [below](#the-limits-of-the-rules). No allow rule applies to other
actions outside the repository. In the default mode, they ask. In auto mode, the classifier judges them. In
bypass mode, only the stop conditions in `CLAUDE.md` prevent them.

Claude Code merges the rules of all settings files. A deny rule in any file wins.

### The rules and the factory mode

| `factory` | Make a tag or a release | Change or delete a tag or a release | `cleanup.sh --apply` |
|-----------|-------------------------|-------------------------------------|----------------------|
| `collaborative`, `grey` | Asks. | Asks. | Asks. |
| `dark` | Asks. | Asks. | Does not ask. |
| `dark` with `"release": {"unattended": true}` | Allowed. | Asks. | Does not ask. |

- The rules change only when the owner runs `permissions.sh --apply`. A change of the mode in `.dev-loop.json` alone
  does not change them. `doctor.sh` says when the rules and the mode do not fit.
- With `release.unattended`, the ask rules for `gh release create` and `new`, and for a new tag, become allow
  rules. When the key has no effect, the next `permissions.sh --apply` makes them ask rules again.
- These commands still ask with the key: `gh release edit`, `upload`, `delete` and `delete-asset`,
  `git tag` with `-f`, `--force`, `-d` or `--delete` at any position, and a release through `heavy.sh` or `as-role.sh`.
  `gh release create` can attach the files, so the loop does not need `upload`.
- If you removed the ask rules, the key adds only allow rules. Then nothing asks before a command that starts like a
  new tag and also forces or deletes, such as `git tag v1.0 -f`.
- With `release.unattended`, the guard still refuses a push of a tag. The loop publishes with
  `gh release create <tag> --target <commit>`, which makes the tag on GitHub. In identity mode, the role guard
  refuses `gh release create` to all agents.

### One question stops the full call

Claude Code reads each part of a compound command. If one part asks, the full call waits, and the question can look
like a question about another part. Thus:

- put a command that can ask in its own call;
- write files with the Write or Edit tool, not with a here-document.

### What doctor checks

`doctor.sh` reads the `permissions` of the project files `.claude/settings.json` and
`.claude/settings.local.json`. From the user settings (`DEV_LOOP_CLAUDE_DIR`, default `CLAUDE_CONFIG_DIR`,
else `~/.claude`), it reads only the `permissions.ask` list for this check.

**It reports as `MISSING`:**

- a deny rule that blocks a command of the loop, in one of the two project files, also without
  `.claude/settings.json`;
- a deny rule that blocks a tag, a release or a tag push. No release is then possible, also with the approval
  of the owner. Move the rule to `ask`, as in the template;
- a notes directory, a `worktrees_dir` or loop worktrees outside the project that are not in
  `additionalDirectories`. In auto mode, each edit there asks.

A deny rule that blocks a loop command and also a tag push (such as `Bash(git push:*)`) gives one report, as a
rule that blocks the loop.

**It prints a note for:**

- a missing `.claude/settings.json` (one note);
- an allow list that is missing, or that does not contain the current `fast_check` and `checks` commands or
  other loop rules. The note gives the apply line for the owner;
- sibling worktrees of the old layout, when `worktrees_dir` is set;
- ask rules that do not fit the present version and mode: the number to add and to remove, and the apply line for
  the owner;
- `release.unattended` in a mode other than `dark`, where it has no effect;
- a guard that does not work, when the owner removed the ask rules: nothing then stops a push of the base branch or of a
  tag in bypass mode;
- an ask rule that matches a command of the loop or a command in `.dev-loop.json` (`fast_check`, `checks`,
  `affected`, `gate_setup`, `format`). The commands of the loop include the read-only forms for tags and releases, and
  `cleanup.sh --apply` in dark mode. The note names the file, the rule and the command. If `permissions.sh` wrote the
  rule, the note gives the apply line, which removes it.

Such an ask rule stops auto mode each time, because ask wins over allow. Make the rule narrower, for example
only for the paths that it protects. The gate and the format hook run `gate_setup`, `affected` and `format`
outside the Bash tool. A rule that matches only these commands stops only an agent that runs the command
itself, and the note says so. The ask rules of the template match none of these commands.

Complete rules print nothing.

For tags and releases, doctor tests these forms. `<remote>` is the configured remote, and also `origin` when
that is different:

- `git tag v1.2.3`, `git tag -a`, `git tag -s` and `git tag -m` (each with `-m`);
- `gh release create v1.2.3`;
- `git push <remote> v1.2.3`, `git push <remote> refs/tags/v1.2.3`, `git push <remote> tag v1.2.3`;
- `git push <remote> --tags`, `git push --tags`, `git push --tags <remote>`;
- `git push --follow-tags`, `git push <remote> --follow-tags`.

### The limits of the rules

- **A wildcard cannot exclude arguments.** `git push -u origin feat/*` would also match
  `git push -u origin feat/x:main` or `... --tags`. Thus only the exact push is allowed. The deny rules and the
  git guard stop dangerous arguments.
- **An ask rule for `git tag` cannot find each name.** `git tag nightly` matches no rule, because no rule can match
  each name and leave out `git tag -l`. The same applies to a name in quotes (`git tag "v1.2.0"`) and to
  `git -C <dir> tag ...`. In the default mode these ask, because no rule allows them. In auto mode the classifier
  judges them. In bypass mode they make a tag on this machine. The guard refuses the push of that tag, also in the
  same line (`git tag 1.2.0 && git push origin 1.2.0`).
- **Other wildcard allow rules have the same limit.** `git diff`, `git log`, `git show`, `git blame` and
  `git range-diff` accept `--output=<file>`, which writes a file. The git guard refuses that option. With
  `"guard": false`, nothing stops it.
- **Text rules miss other spellings** of an option. The git guard also checks the parsed command.
- **The `Read` and `Edit` deny rules for `.env` apply only to those tools.** They do not stop a Bash command
  such as `cat .env`. In the default mode, that command asks. The rule in `CLAUDE.md` not to read `.env` files
  is the protection.
- **The deny rules match text, not meaning.** `*git*push*--force*` and `*gh pr merge*--admin*` also refuse a
  commit message or a PR text that quotes such a command. Write the message without the literal flag, or put
  the text in a file (`git commit -F <file>`, `gh pr create --body-file <file>`).
- **The commands of the project are trusted.** `fast_check` and each `checks` command become allow rules as
  you wrote them. A command with `*` or `?`, or with `:*` at the end, becomes a wildcard. `*` matches any
  text, and `:*` at the end matches any arguments. Do not use these characters, or accept the wider rule.

[DECISIONS.md](DECISIONS.md) records the rule syntax that the plugin uses.

## The git guard

The git guard stops an agent that by mistake types a git command that a stop condition forbids. It also tells
the agent the reason. It cannot stop an agent that wants to go around it, for example with a script that it
writes and then runs.

**Why a hook is necessary.** git accepts many spellings of one option, and a text rule cannot find them all:

- a unique prefix: `--upl=<cmd>` is `--upload-pack`;
- short flags together: `-fx <cmd>` is `-f -x <cmd>`;
- quotes and backslashes: `'-f'`, `\-f`, `--fo\rce`.

Also, `git push -u <remote> HEAD` pushes the base branch when that branch is checked out.

**When it operates.** The role guard hook (PreToolUse) reads each Bash command that names git, in each project
with `.dev-loop.json`. Scenarios and identities are not necessary. `"guard": false` turns the check off. The
base branch is `base_branch` (default `main`). The hook needs `python3` 3.9 or later. Without `python3`, the guard does
nothing. When `python3` is there but cannot run the guard, the hook refuses each Bash command that may run git.

**A command names git** when it contains the text `git`, in upper or lower case, so `GIT_*` variables count
too. The guard first removes quotes, a `$` before a quote, backslashes, braces, commas and line continuations,
and decodes `$'...'` escapes. A glob that can match `git` (`gi?`, `g[i]t`, `g[^a]t`) also counts. The
plain-line rule does not apply to commands that do not name git.

**A `$'...'` string that may end early** also counts, because it can hide the name: bash reads `gi$'\0x't` as
`git`. The guard does not try to read such a string. It refuses a command that has a `$'` and, after it, an escape
for a zero byte (`\0`, `\x0`, `\c@`, `\u0`, `\U0`, `\400`, ...). It also refuses a `$'` together with a `\x`, `\u`
or `\U` that has no digit after it, such as `\x{67}`. In the text that the first shell reads, quotes and nesting
do not change this rule: a pattern such as `'foo$'` also contains `$'`. Text that a second shell reads can still
hide a name in other ways, for example `g""it` in a here-document for `bash`.

Two cases pass:

- the full word `$'\0'` (also `$'\00'`, `$'\000'`, `$'\x0'` and `$'\x00'`) between separators, as in
  `read -r -d $'\0' f`;
- the text of a here-document with a quoted end word, when no shell or unknown program reads it.

With `"guard": false`, this rule applies only when identities or scenarios are on, because their checks also read the
command. The here-document exception then does not apply.

Harmless commands that the guard refuses, with a plain form to use:

| Refused | Use |
|---------|-----|
| `echo $'\xzz'` | `printf '%s\n' '\xzz'` |
| `grep 'foo$' "$f" \| tr '\0' '\n'` | `tr '\0' '\n' < "$f" \| grep 'foo$'` when the order permits it, or two separate Bash calls |
| `python3 - <<'EOF'` with a script that contains `'foo$'` and `'\x00'` | Write the script to a file with the Write tool, then run `python3 <file>` |

### Only plain command lines pass

The guard fails closed: it refuses what it cannot read. A command that names git must be a plain command line,
which contains only:

- literal words. Quotes and backslashes are permitted. A `~` at the start is the home directory;
- the connectors `&&`, `||`, `;`, `|` and newlines;
- plain redirections (`>x`, `2>&1`, `<x`, `<<<word`);
- here-documents (text blocks inside a command) that expand nothing. The end word has quotes (`<<'EOF'`), or
  the text has no `$`, backtick or backslash.

The guard refuses all other commands that name git with "write it plainly", also when they are not dangerous.
It refuses:

- **Expansions and groups:** a `$` outside single quotes, or a backtick (variables, `$( )`, `${ }`, `$[ ]`,
  `$'...'`). Also a `{`, `}`, `(` or `)` outside quotes (brace expansion, groups, subshells, functions).
- **Other syntax:** a single `&`, a quote without its pair, a compound command (`if`, `for`, `while`, `case`,
  `!`, `[[`, ...), a here-document without its end line, and a NUL character.
- **A program that runs a command string:**
  - `alias`, `eval`, `builtin`, `command`, `exec`, `source`, `.`, `trap`, `watch`, `script`, `flock`, `su`,
    `sudo`, `busybox`, `xargs`, `parallel`;
  - a shell (`sh`, `bash`, `zsh`, ...) with an option or without a script file (`bash -c '...'`,
    `echo ... | bash`);
  - `env -S`, `find -exec`/`-ok`, `rg --pre`, `man -H`/`-P`/`--html`/`--pager` and `gh alias`.
- **Text that reads as a git command**, given to a program that the guard does not know. Examples are
  `python3 -c "... git push ..."` and `ssh host 'git push ...'`. The text can be an argument, a here-document
  or the input of a pipe. Only git, gh and programs that never run their arguments (`echo`, `printf`, `grep`,
  `cat`, `ls`, `head`, ...) can get such text. Thus commit messages and PR texts pass.
- **A `cd`, `pushd` or `popd` that it cannot follow:** `cd -`, a glob, or one in a pipeline such as
  `cd x | git push`. It refuses `cd x & git push` because of the single `&`.

Thus write a commit message as `git commit -F - <<'EOF'` (an end word with quotes), not as
`git commit -m "$(cat <<'EOF' ...)"`. Write a PR text as `gh pr create --body-file - <<'EOF'`. The commands of
the loop are already plain.

### How it reads a plain command line

- It splits the line into simple commands. It skips variable assignments and the wrappers `env`, `time`,
  `nohup`, `nice`, `timeout`, `stdbuf`, `as-role.sh <role>` and `heavy.sh`. For `env`, it follows
  `-C`/`--chdir`.
- It follows `cd`, `pushd`, `popd` and `git -C <dir>`. A `cd` that can fail or be skipped (`cd x; git push`,
  `cd x || git push`) can leave the directory unchanged. The guard then checks the push in both directories.
- For a program that it does not know, each word `git` (or `git-<name>`) starts a git command, at any
  position.
- It separates grouped short flags. It completes long option prefixes for `fetch`, `pull`, `rebase`, `diff`,
  `log`, `show`, `blame`, `range-diff`, `worktree remove` and `push`. A prefix that can mean a dangerous option counts as that
  option.

### What it refuses

The guard refuses these commands with exit 2. It prints the command, the stop condition and "ask the owner":

- **Configuration on the command line:** `git -c <key>=<value>` or `--config-env` before a subcommand, and
  `git --exec-path=<dir>`. Configuration can run a command (aliases, pagers, `core.sshCommand`).
- **Protected variables:** an assignment or `export` of `GIT_*` (`GIT_DIR`, `GIT_CONFIG_*`, ...), `PATH`,
  `HOME`, `CDPATH`, `XDG_CONFIG_HOME`, `BASH_ENV`, `ENV` or `LD_PRELOAD`. This applies to a prefix, a separate
  command and `env`.
- **`git config` that is not a read** (`--get*`, `--list`/`-l`, `get`, `list` are reads). An alias or other
  configuration can run any command.
- **Commands that run command strings:** `git submodule foreach`, `git bisect run` and `git filter-branch`.
- **Options that name a program:** `fetch` or `pull` with `--upload-pack`, and `push` with `--receive-pack` or
  `--exec`.
- **Rebase:** `rebase --exec`/`-x`, and a rebase that rewrites the base branch. The rewritten branch is the
  branch argument, else the branch that is checked out. `--continue`, `--abort`, `--skip` and `--quit` pass.
- **Output files:** `diff`, `log`, `show`, `blame` or `range-diff` with `--output`.
- **Forced worktree removal:** `worktree remove --force`/`-f`. The owner runs it with the `!` prefix of Claude
  Code, as the migration step of the setup skill says: `! git worktree remove --force --force <path>`.
- **Another repository:** a push or rebase with `--git-dir` or `--work-tree`.
- **A push that:**
  - forces: `--force`, `--force-with-lease`, `--force-if-includes`, `-f`, `+<ref>`;
  - deletes: `--delete`, `-d`, `:<ref>`, `--prune`;
  - pushes tags: `--tags`, `--follow-tags`, `tag <name>`, `refs/tags/...` or a tag name. A tag that `git tag` makes
    earlier in the same line counts too;
  - writes a remote ref under `refs/` that is not a branch, such as `refs/notes/...`, `refs/meta/config` or
    `refs/for/...`;
  - pushes everything: `--all`, `--branches`, `--mirror`, or a refspec (a source and destination pair) with a
    glob;
  - has more than 50 refspecs;
  - has the base branch as its source or destination: `<base>`, `heads/<base>` or `refs/heads/<base>`, in
    upper or lower case. `HEAD`, `@` or no refspec count when the base is checked out in a directory where the
    push can run (from `git rev-parse --abbrev-ref HEAD`).

The text checks run on every refspec before a git process starts. The guard reads the checked-out branch and
the local branches and tags (one `git show-ref`) one time for each directory. Thus it checks a 100 KB command
in less than one second. A Bash call that does not name git starts no git process.

**When the guard itself fails:**

- A crash or an interrupt on a command that names git or a targeted runner refuses the command. An interrupt
  before the guard read the event also refuses it. The message gives the type of the error, not the command. It
  also says how to write the command: put long text in a file with the Write tool.
- A check that takes more than 10 seconds refuses the call, with or without the name git in it. A normal
  command does not get there: a word of 100,000 characters takes less than one second. The timeout of the hook
  in `hooks/hooks.json` is 20 seconds. What Claude Code does with the call when that timeout ends is not
  tested, because the test needs a live session. The guard stops itself before that, so that the timeout does
  not matter.
- The guard refuses a Bash event that it cannot read (cut off, or not UTF-8) when its text names git.
- It reads a `tool_input` that is not an object as the command.

**The identity and scenario checks** use a different, simpler method to split commands. When that method
cannot split a command that names git (a quote without its pair), the guard refuses it with "cannot be parsed;
ask the owner". This also occurs with `"guard": false`. It does not refuse a command without git for this
reason.

**`gh` commands** are outside the git guard. The permission rules, and the role checks in identity mode, apply
to gh writes such as `gh pr merge`, `gh api` and `gh release`.

**Test:** `tests/guard-diff.py` runs a fixed set of commands and seeded random shell texts (the same texts in
each run) through bash with a fake `git`. It fails when bash would push to the base branch and the guard
permits the command.

### What it does not find

The guard reads only the text of the command. By design, it does not find:

- a command that makes the name git without its spelling: `a=g; b=it; $a$b push`, `$(printf ...)`;
- a script or other file that the agent writes (with the Write tool, or `echo ... > x.sh`) and then runs
  (`bash x.sh`, `make`, a test runner);
- commands that a program reads from a file;
- aliases and functions in the shell profile of the user;
- git aliases, hooks, `push.default` or `remote.<name>.push` that are already in the configuration of the
  repository;
- the `CDPATH` of the session shell;
- local changes of the base branch: `git branch -f <base>`, `git update-ref refs/heads/<base>`,
  `git reset --hard` and `git fetch . <branch>:<base>`. They pass on purpose, because nothing leaves the
  machine. The guard refuses a later push of the base. For the fetch, a permission rule asks.

## The protection of the remote

No text check is complete against the full shell syntax. The real barrier for the base branch and the tags is
the branch and tag protection of the remote. Set it up with `github-protect.sh`
([identity mode](identities.md#the-rulesets)), or with the rules of the host.

`doctor.sh` reads this protection. It only reads, with `gh api` GET requests on a github.com remote. Each
request stops after `DEV_LOOP_GH_TIMEOUT` seconds (default 10).

It prints one `ok` line when all of these are true:

- The base branch requires a pull request, or it is locked.
- The base branch blocks force pushes and deletion. The source is a ruleset, or branch protection that
  includes administrators.
- Active tag rulesets on `refs/tags/v*` restrict the creation, update and deletion of release tags.
- The current gh login cannot bypass them. Without identity mode, the agent runs as the owner, who is usually
  an admin.

If not, it prints a note that names what is missing. The owner adds the rules in Settings > Rules > Rulesets
of the repository:

1. Add a branch ruleset for the base, with "Require a pull request", "Block force pushes" and "Restrict
   deletions".
2. Add a tag ruleset for `refs/tags/v*`, with "Restrict creations", "Restrict updates" and "Restrict
   deletions".
3. Leave the bypass list empty.

Alternatively, run `gh api -X POST repos/<owner>/<repo>/rulesets --input <ruleset.json>`.

Sometimes doctor cannot check the protection. The note then says so, and it is never `MISSING`. The causes
are:

- `gh` is not installed or not logged in;
- the login does not have the right to read the rules;
- there is no answer, or the answer is not JSON;
- the remote is on another host, or `github.api_url` names a GitHub Enterprise server.

## Targeted commands

While they work, implementers run targeted tests and formatters: `go test ./pkg -run TestX`,
`pytest tests/test_x.py -k y`, `gofmt -l f.go`, `make test`. Without a rule, each one asks in auto mode.

A wildcard for a runner (`Bash(make *)`, `Bash(go *)`, `Bash(python3 *)`) stops the prompts, but it permits
any program:

- `make --eval=...`, `make -C ../other`, `make test CC=<cmd>`;
- `go test -toolexec`/`-exec`/`-o`, `go env -w` (for the full machine);
- `pytest -p <plugin>`, `npm test --script-shell=<cmd>`, `npx <package>`, `python3 -c`.

Ask rules cannot correct this. The patterns of Claude Code cannot say "any option except these". Runners also
accept short forms (`make --ev`), grouped flags (`-kC..`), quotes (`'-o'`), tabs, and options that no list
names.

Thus the plugin uses a narrow allow rule together with the role guard, which reads the parsed arguments. The
guard supports the permission check of Claude Code for each subcommand (each part of `a && b` must match a
rule). It does not replace it.

> **The limit: a targeted test still runs the test code of the project.** The guard keeps the runner from
> other programs, and from paths outside the project. It does not judge what the code of the project does. See
> [What the check does not cover](#what-the-check-does-not-cover).

### List the commands

Write the exact prefixes in `"targeted"` in `.dev-loop.json`, for example `["go test ./", "make test"]`. Then
the owner runs `permissions.sh --apply`. It writes `Bash(<prefix> *)` to `.claude/settings.json`. For a prefix
that ends in `/`, it writes `Bash(<prefix>*)`, so that `"go test ./"` allows `go test ./pkg`.

Each entry must start with an accepted runner form (see [the table](#the-safe-flags)). `permissions.sh`
refuses all other entries and gives the reason. It refuses:

- a path as the program (`./make test`, `/usr/bin/go test`);
- an interpreter (`python`, `node`, ...), a shell (`bash -c`), and `npx` and similar programs;
- git. The exact git rules of the template and the git guard apply to it;
- `make` or `npm run` without a name. Name the target or the script. The word after them must be a plain name
  (it refuses `"make -s"`);
- an argument that is not on the safe list (`"go test -toolexec=x"`, `"make test CC=x"`);
- shell metacharacters, quotes or a wildcard.

Without python3, it writes no entry, because the guard needs python3. `doctor.sh` notes each refused entry.

### The safe flags

The role guard reads each Bash call of the project. It checks a simple command that starts with the runner
form of an accepted entry. It uses the name of the program, so `/usr/bin/go test` counts. It skips the
wrappers `time`, `nohup`, `nice`, `timeout` and `stdbuf`.

Each argument after the form must be one of these:

- a plain path, package or test pattern;
- a flag on the safe list of that runner, with its value if it needs one.

The safe lists are in one table in `hooks/guard-role.py`:

| Runner form | Safe flags |
|-------------|------------|
| `go test` | `-run`, `-skip`, `-count`, `-v`, `-race`, `-short`, `-timeout`, `-failfast`, `-cover`, `-covermode`, `-parallel`, `-cpu`, `-bench`, `-benchtime`, `-benchmem`, `-json`, `-shuffle`, `-tags` |
| `go vet` | `-json`, `-tags` |
| `gofmt` | `-l`, `-d`, `-s`, `-e`, `-w` |
| `pytest`, `python -m pytest`, `python3 -m pytest`, `uv run pytest` | `-k`, `-m`, `-x`, `-q`, `-v`, `-s`, `-l`, `-r`, `-n`, `--lf`, `--ff`, `--last-failed`, `--failed-first`, `--exitfirst`, `--quiet`, `--verbose`, `--maxfail`, `--tb`, `--durations`, `--no-header`, `--showlocals` |
| `npm test`, `pnpm test`, `yarn test`, `npm run <script>`, `pnpm run <script>`, `yarn run <script>` | `--silent` |
| `cargo test` | `-q`, `--quiet`, `-v`, `--verbose`, `--release`, `--lib`, `--bins`, `--tests`, `--doc`, `--no-fail-fast`, `-p`, `--package`, `--test`, `--features`, `-F`, `--all-features`, `--no-default-features`, `--workspace`, `-j`, `--jobs`, `--locked`, `--offline` |
| `cargo fmt` | `--check`, `--all`, `-p`, `--package`, `-q`, `--quiet`, `-v`, `--verbose` |
| `make <target>` | `-j` (with an attached or a separate number), `--jobs`, `-k`, `--keep-going`, `-s`, `--silent` |
| `ruff check`, `uv run ruff check` | `--fix`, `--diff`, `-q`, `--quiet`, `--statistics`, `--no-cache` |
| `ruff format`, `uv run ruff format` | `--check`, `--diff`, `-q`, `--quiet`, `--no-cache` |

### The rules for arguments

**Flags:**

- Go flags take one or two dashes and `-flag=value`. The other runners take grouped short letters (`-xvs`,
  `-kEXPR`), `--long` and `--long=value`.
- A flag matches only as the table writes it. The guard refuses a short form (`--ev`, `--basete`) and a flag
  that is not in the table (`-test.testlogfile=`, `-compiler`, `--basetemp`, `-p`, `--prefix`, `--target-dir`,
  `-Z`).
- A flag that takes a value needs one.
- A value in its own word must not start with `-` or `+`. pytest reads `-p <plugin>` at any position before
  its own parser, and cargo can read the word as an option. Thus the guard refuses `pytest -k -p evil` and
  `cargo test -p --config x`.
- An attached value can start with these characters (`-k=-slow`, `-run=-x`, `-kEXPR`).
- A flag value must not start with `@`.

**`--` is refused**, because it gives the rest to the runner or the test binary. There are two exceptions for
the test harness (the program that runs the tests):

- After `cargo test --`, these pass: `--nocapture`, `--show-output`, `--test-threads=N` (N from 1 to 256),
  `--exact`, `--ignored`, `--include-ignored`, `-q`/`--quiet` and plain filter words.
- After `go test -args`, only `-test.v`, `-test.run=X` and `-test.count=N` pass.

**Plain arguments:**

- They must not start with `-`, `+` or `@`. pytest expands `@file` into arguments, so a file that the agent
  writes could contain any option.
- They must not contain `=` (`make` and `npm` read `VAR=value` as a setting), a blank or a control character.
- They must not be a glob without quotes. The shell expands it, possibly to a file with a name like an option.
- A `go test` or `go vet` package must be a relative path (`.`, `./pkg`, `./...`). The guard refuses an import
  path (`std`, `all`, `fmt`, `golang.org/x/tools/...`), because it runs test code outside the worktree.
- `make` takes one target. The guard refuses a second one (`make test deploy`), because `Bash(make test *)`
  would run a target that no one listed.
- A path must stay inside the worktree where the command runs. The guard resolves `..` and symlinks. `~` is
  the home directory, so `~/x` is outside.

**The rest of the command line.** The guard refuses:

- a targeted command that can run outside the worktree (`cd ../other && make test`). It follows `cd`, `pushd`
  and `popd`, as the git guard does;
- a redirection of the output to a file outside the worktree (`> /tmp/out`). `/dev/null` and `2>&1` pass;
- a variable set before the runner (`GOFLAGS=...`, `MAKEFLAGS=...`), also through `env`;
- a variable or option set at another position in the line: `export`, `declare`, `typeset`, `readonly`,
  `local`, `read`, `mapfile`/`readarray`, `getopts`, `let`, `hash`, `printf -v`, `set -a`, `set -o allexport`,
  or only `MAKEFLAGS=...;`;
- a program in the line that runs a command or changes the shell in a way that the guard cannot follow, with
  any arguments: `builtin`, `command`, `eval`, `exec` (also with only redirections), `source`, `.`, `xargs`,
  `sudo`, and so on. Examples are `builtin cd /tmp; make test` and `source ./env.sh; make test`;
- a runner that a shell starts (`bash -c`);
- a command line that names a targeted runner and is not plain (a `$` or backtick expansion, braces, a
  subshell).

A refusal names the argument and the runner forms, and says to ask the owner.

### When the check operates

- It is on when `targeted` has an accepted entry, also with `"guard": false`.
- The exact `fast_check` and `checks` commands pass with their own arguments, because they have their own
  exact rules. The checks for the directory and for redirections still apply to them: the guard refuses
  `cd /tmp && make lint`.
- If `.dev-loop.json` contains `"targeted"` but does not parse, the guard checks every runner form (it fails
  closed).
- The guard does not check a runner form that no accepted entry names. It has no allow rule, so it asks as
  before.
- Without the key, this check starts no git process.

### What the check does not cover

- **The code of the project.** `go test` runs the tests of the package, `make test` runs the recipe in the
  Makefile, `npm test` runs the script of the package, and pytest loads `conftest.py`. An agent can change
  that code before it runs it.
- **The configuration files of the runners.** The agent can write them, and the runner reads them:
  - pytest: `addopts` (`pytest.ini`, `pyproject.toml`, `setup.cfg`, `tox.ini`);
  - npm: `.npmrc` (`script-shell`, `node-options`);
  - yarn: `.yarnrc.yml` (`yarnPath`);
  - cargo: `.cargo/config.toml` (`target.<triple>.runner`, `build.rustc-wrapper`);
  - go: an earlier `go env -w GOFLAGS=...` for the full machine.
- **Variables from the user profile.** Claude Code starts each Bash call in a new shell, from a snapshot of
  the profile. Thus `GOFLAGS`, `MAKEFLAGS`, `PYTEST_ADDOPTS` and similar variables in the profile reach the
  runners. Variables and functions from an earlier Bash call do not stay, so the guard checks only the same
  line. The working directory does stay, and the guard reads it from the `cwd` of the event.
- **A symlink made earlier in the same line** (`ln -s /etc tests/l2 && pytest tests/l2`). The guard reads the
  file system at the time of the check.

### Wide rules that doctor notes

`doctor.sh` notes each wide allow rule in the two settings files of the project. A wide rule is a wildcard for
a runner, an interpreter or a git subcommand with destructive options. The note gives the reason. It never
reads the settings of the user for this check. The rules are:

- `make *`, `go *`, `go test *`, `go env *`, `npm *`, `npm run *`, `npm test *`, `npx *`, `pnpm *`, `yarn *`,
  `cargo *`;
- `python *`, `python3 *`, `node *`, `uv run *`, `pytest *`, `bash *`, `sh *`;
- `git branch|checkout|restore|switch|stash|reset|clean *`;
- a wider rule such as `Bash`;
- any other wildcard after the name of a runner (`Bash(make test *)` without `targeted`).

It does not note a rule that `permissions.sh` wrote for an accepted entry. Doctor only reads: the owner
removes the rule.
