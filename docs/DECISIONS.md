# Decisions log

One entry per decision where the spec is silent. Newest last. Format: date, decision, reason, alternatives.

## 2026-11-05 — The plugin is built with its own dev loop

- **Decision:** this repository runs the dev-loop plugin on itself.
  - The setup is:
    - `.dev-loop.json` (fast check `make lint`, one gate check `make check`);
    - the plugin enabled at project scope from the latest GitHub release;
    - implementer agents in worktrees, and the plugin's `code-reviewer`;
    - PRs from notes files;
    - `gate-train.sh` and `merge-train.sh` for every merge.
  - Releases (version, tag, GitHub release) stay a separate step on the user's go.
- **Reason:** to use the plugin on itself is its cheapest real test. The gate and merge scripts come from the
  released plugin, while the gate checks the branch's own code. Thus the stable version builds the next one.
- **Alternatives:**
  - The method by hand, with direct merges to `main` (what was done up to 0.5.0). It never exercised the
    scripts that were being changed.
  - The plugin from the working tree (a local marketplace). The tool would change under its own run.

## 2026-11-05 — The setup branch's config is copied into the state directory

- **Decision:** `gate-train.sh` and `merge-train.sh` copy the config of the branch to
  `~/.dev-loop/<repo>/branch-config.json` and export `DEV_LOOP_CONFIG`.
  - They do this when the main checkout has no `.dev-loop.json` and `DEV_LOOP_CONFIG` is unset.
  - The config comes from `origin/<branch>`, else from the local branch. When the config names another remote,
    it then comes from `<remote>/<branch>`.
  - Thus the scripts that they run (`heavy.sh`, `open-pr.sh`, `as-role.sh`) read the same config.
  - Without branches, or when the branch has no config, the error stays as before.
- **Reason:** a file in the state directory needs no cleanup trap (both scripts already own their EXIT traps),
  and the next use overwrites it. To export the variable is the existing override that every script already
  honours.
- **Alternatives:**
  - A temporary file removed on exit (it would compete with the scripts' own traps).
  - To document `DEV_LOOP_CONFIG=<(git show ...)` in the setup skill (a manual step, and a process
    substitution does not reach child scripts reliably).

## 2026-11-05 — Current-state docs (#6): config shape and checks

- **Decision:** the docs are on when `docs.aspects` has at least one entry.
  - `templates/dev-loop.json` carries a valid `docs` block with empty `aspects` and `map`. Thus a project
    copied from the template behaves as before.
  - `docs.planned` is a path. `doctor.sh` checks it like an aspect, but does not check its size.
  - `docs-check.sh` skips these links:
    - links with any URL scheme (not only http(s) and mailto), and absolute paths;
    - links inside fenced or inline code;
    - reference-style links (`[x]: path`);
    - targets with nested parentheses (`a_(b).md`).
  - It does not check links in Markdown files that are deleted in the range.
  - It understands `<path with spaces>`. It decodes `%20` only (other percent-escapes are not decoded).
  - A `<from>` that is not an ancestor of `<to>` is replaced by their merge base.
  - The gate reads `docs` from the main checkout's config. Thus a branch cannot change the rules of its own
    check.
  - A `none: <reason>` line may be a list item. It exempts the whole branch, every rule.
  - The gate checks every branch of the train and reports all red ones before it ends `TRAIN RED`. A config
    error (exit 2) ends the gate with exit 2.
  - A map rule that names an unknown aspect is a config error in `docs-check.sh` and MISSING in `doctor.sh`.
  - The helpers live in `scripts/lib/docs.sh`, shared by the three scripts.
- **Reason:** these are the simplest rules that fit #6. They are deterministic and off by default. A template
  block that is valid JSON documents the keys where users copy them from.
- **Alternatives:**
  - No `docs` block in the template, documented only in the README (users find it less easily).
  - A block with example aspects. It would turn the check on for projects that copy it unchanged, with paths
    that do not exist.
  - A `none:` per rule (more ceremony than the notes need).
  - To stop at the first red branch (it hides the others until the next run).

## 2026-11-05 — The branch-config fallback fetches the branch first (#9)

- **Decision:** before `dl_load_train_config` reads a branch's `.dev-loop.json`, it fetches that one branch
  (`+refs/heads/<branch>:refs/remotes/<remote>/<branch>`).
  - A failed fetch only warns, and the scripts' own fetch then stops the run.
  - `dl_load_train_config` then prefers `<remote>/<branch>`, else the local branch.
  - When the config names another remote, only `<remote>/<branch>` counts (after its own fetch). When that is
    missing, the scripts stop with a message that names it, even if a local branch exists. This is because the
    gate stacks `<remote>/<branch>`.
- **Reason:** the gate and the merge check `<remote>/<branch>` right after their own fetch, so the config
  should come from the same commit. One targeted fetch is cheap and keeps a stale tracking ref out.
- **Alternatives:**
  - To prefer the local branch when it is ahead. This would read a config that the gate does not check, from
    unpushed commits.
  - To fall back to the local branch when the other remote lacks it. The gate then fails later with a less
    clear message.

## 2026-11-05 — Self-ignoring caches (#11): which folders may be judged file by file

- **Decision:** a new key `merge.rebuildable_caches` names the folders whose files count as build output one
  by one, when git lists them individually (a cache with its own `.gitignore`).
  - The default is
    `node_modules .venv venv __pycache__ .pytest_cache .mypy_cache .ruff_cache .tox .next .turbo .parcel-cache`.
  - A name counts that way only when it is also in `merge.rebuildable`. That key keeps its meaning (whole
    entries, default the output folders plus the caches).
  - Output folders (`dist build target out coverage htmlcov .coverage`) count only as a whole entry, as
    before.
  - Secret and data names are one list (`DL_SECRET_STRONG_PATTERNS` and `DL_SECRET_BROAD_PATTERNS` in
    `scripts/lib/common.sh`, split by #15). They match without regard to case, both on a listed entry and in
    the scan inside a rebuildable directory.
- **Reason:** results in an output folder that ignores itself (`out/results.csv`) are not rebuildable, while a
  tool cache's files always are.
  - A separate key leaves the meaning of existing `merge.rebuildable` settings as it was.
  - A name must be in both keys. Thus to remove a name from `merge.rebuildable` always keeps its files.
- **Alternatives:**
  - One list with the ancestor rule for every name (it deletes results under `build/`).
  - A fixed cache list without a key (no way to add a project's own cache).
  - A marker per entry in `merge.rebuildable` (it changes the shape of an existing key).

## 2026-11-05 — Component cards and the architecture ratchet (#13): edges, mapping and the gate stage

- **Decision:** the ratchet is on when `architecture.check` is set (`templates/dev-loop.json` carries an empty
  one).
  - Edges and paths:
    - The check prints `<from> <to>` edges. Their ends are repository paths or component names. An end that
      matches no card's glob but equals a component's name is that component.
    - A leading `./` is dropped.
    - A path belongs to the card whose matching glob is the longest. On a tie it belongs to the first card
      file in byte order.
    - Globs support `*` (also matching `/`) and `?` only.
  - Cards:
    - A card is a Markdown file of the cards folder with `---` as its first line. Other files, such as an
      index, are not cards.
    - Unknown header keys are ignored, and `# comments` after a value are stripped.
    - A `depends_on` line that is present but empty allows no dependency.
    - A composition root is never flagged as undeclared. An upward dependency or a cycle is still flagged for
      it.
  - Sizes and the baseline:
    - A component's size is the line count of its tracked text files (`git grep -I -c ''`).
    - The component identifies a budget entry. Thus the entry stays known while the component is no bigger
      than its baselined size.
    - An added baseline entry is one with a new key or a bigger budget size.
  - Exit codes:
    - A broken card, a malformed edge line and a failing check command are red (exit 1) and block
      `--baseline`.
    - A missing config, a bad `budget`, an unknown ref, a missing cards folder or a folder without cards are
      config errors (exit 2).
  - The checkout is the current worktree when its HEAD is the ref and no tracked file is modified. Untracked
    files do not count, so a gate worktree with build output is used in place. Otherwise the checkout is a
    temporary worktree.
  - In the gate, the stage runs after `gate_setup`. Thus a dependency tool that the project installs there is
    available.
  - The stage checks the train's top once. Only when that is red, it checks each train ref again in order
    (checked out in the gate worktree) to name the branches. Each branch is named for the new lines that it
    brings first.
  - The baseline rule compares each branch's baseline with the one below it in the train. It needs any
    non-blank line under `## Architecture` in the branch's notes.
  - The config is read from the main checkout. The cards and the baseline are read from the branch.
- **Reason:** these are the simplest deterministic rules that fit #13 and stay off by default.
  - Paths are what every dependency tool can print. Component names make a component-level tool usable without
    a mapping.
  - Budgets keyed by component keep the ratchet useful for sizes, which change on every commit.
- **Alternatives:**
  - Module names mapped through a separate table (a second source of truth beside the cards).
  - The first matching card instead of the longest glob (a broad card would swallow nested ones).
  - The stage right after the docs check, before `gate_setup` (the project's tool might not be installed yet).
  - To check every train ref on every run (one run of the tool per branch even when green).
  - To compare budget lines as plain text (every commit that touches a component over budget would be red).

## 2026-11-05 — Broad secret names are not searched for inside dependency folders (#15)

- **Decision:** the secret and data names are two readonly lists in `scripts/lib/common.sh`.
  - `DL_SECRET_STRONG_PATTERNS` is `.env`, `.env.*`, `*.env`, `*.pem`, `*.key`, `*.p12`, `*.pfx`, `*.sqlite`,
    `*.sqlite3`, `*.sqlite-*`, `*.db`.
  - `DL_SECRET_BROAD_PATTERNS` is `id_rsa*`, `id_ed25519*`, `id_ecdsa*`, `id_dsa*`, `credentials*`,
    `secrets*`.
  - An entry that git lists one by one is checked against both.
  - The scan inside a rebuildable folder uses both, with one exception. When the folder is, or lies inside, a
    dependency or cache folder, only the strong list is used. This means any path component in
    `merge.rebuildable_caches`, so `.venv/lib/` of a `.venv` with its own `.gitignore` counts.
  - The lists are set once. Thus to source `common.sh` twice does not fail on `readonly`.
- **Reason:** vendored packages ship files such as `credentials.js` or `secrets.py`. These kept every merged
  worktree with a populated `node_modules/` or `.venv/`.
  - Output folders (`build`, `dist`, `out`, `target`, ...) hold what a project's own tools write. There,
    `credentials.json` is likely real. A false match there only keeps a worktree, while a missed one deletes a
    secret for good.
- **Alternatives:**
  - The strong list in every rebuildable folder (it deletes `build/credentials.json`).
  - An allow-list of vendored file extensions (`*.js`, `*.py`), which grows with every ecosystem.
  - To judge only the last path component (`.venv/lib/` would be scanned with the broad names again).

## 2026-11-05 — The doc-audit marker and the slice loop's config (#21)

- **Decision:** a marker file in the repository's state directory records the last doc audit,
  `~/.dev-loop/<repo>/doc-audit.txt` (`paths.sh doc-audit`).
  - It holds one UTC time (`2026-01-31T12:00:00Z`). The orchestrator writes it after it reads the
    doc-auditor's report.
  - `doctor.sh` counts the merge ledger's entries with a later `merged_at` (all of them without a marker). It
    prints `docs audit <n> merges since the last audit`. It notes `doc audit due` at `docs.audit_every`
    (default 10, a positive number).
  - A marker that is not such a time is MISSING.
  - `docs.prd` is a path or a list of paths. Doctor prints each and reports a missing one.
  - The audit and PRD lines need `docs.aspects`, like the rest of the docs output.
  - The doc-auditor acts as the tester in identity mode (it opens issues).
- **Reason:** the ledger already lives in the state directory and records `merged_at`. Thus a time next to it
  is all that doctor needs.
  - ISO UTC times compare as text in jq and python3.
  - The auditor is read-only. Thus the orchestrator, which owns the loop's state, records the audit.
  - With a file outside git, the audit does not need a commit or a merge of its own.
- **Alternatives:**
  - A tracked file in the repository (each audit would need a branch and a merge).
  - A label or comment on the auditor's tickets (it needs GitHub and fails when an audit finds no drift).
  - The ledger's line count at the audit (it breaks when the ledger is pruned or rewritten).

## 2026-11-05 — Ratchet integrity (#17): loosening card edits, kept fixed entries, placeholder reasons

- **Decision:** a card header edit is a loosening edit when it makes violations disappear. This is measured,
  not classified.
  - `arch-check.sh --loosened <from> <ref>` runs `architecture.check` once in a checkout of `<ref>`. It judges
    the edges and line counts twice, by the cards of `<from>` and by those of `<ref>`.
  - A violation (by its baseline key) that only the cards of `<from>` report is hidden.
  - This covers every kind of edit that the issue lists (`depends_on`, `max_lines`, `layer`, `paths`, `kind`)
    and a removed card. It needs no list of field rules to keep in step with the checks.
  - The gate runs it per branch against the train ref below it. It runs it only for a branch without a reason
    whose card headers changed. Card headers are the parsed header lines, not the free text. Thus a train
    without header edits runs the tool no extra time.
- A fixed entry: the gate takes the entries that the train's top reports as `fixed`.
  - Only when there are some does it run `arch-check.sh` on the base. The ones that occur there (by key) are
    red.
  - The branches are then checked in order (as for a new violation). The first whose train ref reports the
    entry as fixed is named.
  - A train in which one branch fixes an entry and a later one brings it back is green. The merged result
    equals the base.
  - A reason does not excuse a kept fixed entry (to remove it is always possible).
- A reason is a line under `## Architecture` with a letter or digit that is not a placeholder.
  - List markers, emphasis and trailing punctuation are stripped first.
  - A line is then a placeholder when it starts with one of these words (any case): `none`, `nothing`, `n/a`,
    `na`, `todo`, `tbd`, `tba`, `fixme`, `xxx`, `nil`, `null`, `no`, `empty`, `later`, `not applicable`,
    `not needed`, `none needed`, `no change(s)` or `nothing to report/add/say`.
  - The word counts only when nothing follows it or, after spaces, a non-word character does (`:`, `(`, `,`,
    `;`, a dash).
  - So `none: no architecture change` and `No, core must ...` are not reasons. `none of the edges ...` and
    `no-op rename ...` (a hyphen right after the word joins it) are reasons.
  - HTML comment lines do not count.
  - A determined author can still write a sentence that says nothing. The reviewer judges that.
- A change to the `architecture` block of a branch's `.dev-loop.json` needs the same reason. The block is its
  JSON as `json_get` prints it, compared with the train ref below.
  - The gate reads the main checkout's config. Without this rule, a branch's `check: "true"` would apply
    unchecked after its merge.
  - `docs` and `checks` are a separate issue.
- When `arch-check.sh` cannot judge the base (exit 2) while the top reports fixed entries, the gate ends with
  exit 2. It does not pass them.
- Two cards that list the identical `paths` glob are an error on the later card (byte order), and the error
  names the other. The same glob twice in one card is not an error.
- **Reason:** these are the simplest deterministic rules that close the gaps of #13 without a tool run per
  branch on every train.
- **Alternatives:**
  - To classify header changes field by field. This is also red for a widened `depends_on` that hides nothing,
    and it is a second rule set to keep true.
  - To run the tool on every train ref and the base on every train (one run per branch even when nothing
    changed).
  - A reason that excuses a kept fixed entry.

## 2026-11-05 — The gate's own rules need a reason under `## Config` (#22)

- **Decision (the orchestrator's, after review):** deny by default. Any change to a branch's `.dev-loop.json`
  needs a reason under `## Config`. The red line names the top-level keys that changed.
  - There is no list of gate-relevant keys. Every key that the plugin reads runs, routes or deletes something:
    - `deploy` runs after merges, and `format` runs on every edit;
    - `heavy.clean_temp` globs are deleted, and `notes_dir` and `logs_dir` are cleaned;
    - `gate_worktree` is checked out and pruned;
    - `remote` and `base_branch` decide where pushes and merges go.
  - A key added later is covered without a change here.
  - A first draft flagged a list of 14 keys and called `heavy` "machine resources". The review showed that
    this was wrong.
- `architecture` is judged by #17's rule only. A branch that changes only `architecture` needs the
  `## Architecture` reason, not also a `## Config` one (one reason for one change).
- Each top-level key (taken literally, dots included) compares as compact JSON with sorted keys (`jq -cS`, or
  `json.dumps(sort_keys=True)` without jq).
  - The comparison is between the train ref below the branch (or the base) and the branch's train ref. Thus a
    reordered or reformatted file is no change.
  - #17's `architecture` comparison uses the same normalization.
  - Array order still counts (the checks run in that order).
  - A deleted file changes every key that it had. A file that is not a JSON object on one side is named as
    `.dev-loop.json`.
- A branch whose base has no `.dev-loop.json` is not judged. It adds the first rules (the setup branch), and
  the user reviews the setup.
- The check runs right after stacking, before the docs stage, and needs no config. It reads only git objects
  and the notes. The red line names the keys, not the before and after values (the diff shows them).
- The reason rules move to `scripts/lib/reasons.sh` (`dl_notes_reason FILE SECTION`), shared by
  `## Architecture` and `## Config`.
  - The placeholder filter also drops trailing filler (`yet`, `at all`, `needed`, `required`, `for now`),
    repeated placeholders (`none none`, `n/a n/a`) and repeated list markers (`-- none`). It also drops
    `nope`, `none yet`, `none required`, `nothing changed`, `not relevant` and `no reason`.
  - A placeholder word, a comma and at least three more words that are not a placeholder is a reason.
    `No, the check was redundant` is a reason. `none, n/a` and `No, none` are not. This changes #17's rule for
    `No, <sentence>`.
  - A placeholder word and a colon stays a placeholder (`none: ...`), because the notes template uses
    `none: <reason>` as its placeholder.
  - The filter only stops lazy placeholders (`ok` or `see above` pass it). The reviewer judges every reason.
- **Reason:** this is the simplest rule that closes the gap that #17 closed for `architecture`. It has no list
  to keep true, and one shared filter.
- **Alternatives:**
  - An allowlist of gate-relevant keys. It missed keys that run or delete things, and every new key needs a
    decision.
  - To judge the direction of each change (tighter or looser). This needs a rule per key and is the reviewer's
    job.
  - To require both reasons for an `architecture` change.
  - To read the config from the branch (then a branch would judge itself).

## 2026-11-05 — Merge evidence and the architect (#19): ledger fields, signals and thresholds

- **Decision:** `merge-train.sh` computes the evidence in the gate worktree right after the replay. The fields
  are always written, so every new line has the same shape.
  - `files` and `lines` come from `git diff <remote>/<base> <replayed head>` (exactly what the squash commit
    changes).
    - Names are read NUL-separated and stored as real paths, JSON-escaped. A byte that is not UTF-8 is
      replaced by U+FFFD, so every line stays valid UTF-8 JSON.
    - `arch-evidence.sh` reads a tab or a line break in a name as a space.
    - jq encodes the names only when a probe shows that it reads NUL-separated input whole (jq 1.6's raw slurp
      may stop at the first NUL). Otherwise python3 encodes them.
    - With neither, bash encodes them. Bash drops names that hold a tab, a line break or another control
      character, and keeps other bytes as they are. The bash line form that `arch-evidence.sh` and the
      `components` field read drops the same names (#27).
    - The line counts of `dl_arch_line_counts` and of the growth signal still split a path with a tab or a
      line break. Thus such a file may be miscounted there. This is a heuristic for the evidence only, never
      what the ledger stores.
  - `components` comes through the cards of the replayed head (empty without `architecture.check`).
  - `ticket` comes from the notes' first `Closes`, `Fixes` or `Resolves #n`, else the branch's `<type>/<n>-`
    number, else `null`.
  - `review_rounds` comes from a `Review rounds: <n>` line in the notes, else it is one plus each
    `Review fixes` heading. It is `0` without a notes file.
- `arch-evidence.sh` maps the ledger's `files` through today's cards, not the `components` recorded at merge
  time. Thus the signals follow renamed and split components. A line without `files` gets them from its merge
  commit.
  - Its default window is the merges since the architect's marker, else the last `architecture.cadence`
    merges. Doctor uses the same window.
  - The marker is `~/.dev-loop/<repo>/architect.txt`. It holds one UTC time, and the orchestrator writes it
    after a run, as for the doc audit.
- The signals are:
  - Growth is today's lines of a component minus its lines at the parent of the window's first merge commit
    (`git grep -c` on that commit, mapped by today's cards).
  - Hotspots count the merges that touched a file.
  - Co-change compares the merges in which both components changed with those in which either changed.
  - A reopened ticket is a ticket with more than one merge in the ledger, one of them in the window.
  - Misplaced shared code is an edge into a component of the highest layer from a lower layer.
  - Run time vs code is two cards of kind `service`, `job` or `store` where one reaches the other through the
    code edges.
- Every threshold is "more than", except co-change ("at least" a share, over a minimum count). Misplaced,
  runtime, reopened tickets and budgets have none: each finding counts.
- The architect has no Write or Edit tool and writes nothing itself. Card and Architecture doc updates are a
  docs ticket that goes through the loop like any other. The architect opens issues, so the role guard maps it
  to the tester, like the doc-auditor.
- **Reason:** these are the simplest deterministic signals that need only the ledger, the cards, the edge
  command and git. They need no GitHub call and no extra state besides one marker.
- **Alternatives:**
  - Per-file line counts in the ledger (a bigger ledger for one signal).
  - The recorded `components` (stale after a card change).
  - A window of calendar time (merges per day vary).
  - To let the architect edit cards on its own branch (an agent that writes, against the read-only brief).

## 2026-11-05 — The NUL tool pick runs once per process tree; one rule for both bash fallbacks (#27)

- **Decision:** `scripts/lib/common.sh` picks the tool for NUL-separated names (jq, python3 or bash) when it
  loads, not on first use. Thus pipelines and command substitutions inherit the pick and do not probe jq again
  each time.
  - It exports the pick (`DL_JSON_Z_TOOL`) with the inputs that it depends on (`DL_JSON_Z_FOR`:
    `DEV_LOOP_NO_JQ`, `DEV_LOOP_JSON_Z` and `PATH`). A child script that sources the library reuses the pick.
    It picks again only when one of those differs.
  - The bash fallbacks of `dl_json_list_z` and `dl_z_lines` both drop a name that holds a control character
    (one helper, `_dl_z_plain`). Thus the line form lists exactly the names that the JSON form stores.
- **Reason:** this is the simplest cache that survives subshells, with no state file. The overrides keep
  working. One rule makes the components of a merge match its recorded files on a machine without jq or
  python3.
- **Alternatives:**
  - To let callers pick before each pipeline (every new caller must remember).
  - A cache file in the state directory (state to clean up and to invalidate).
  - To change only the words of the comment (the probe still runs per call).
  - To keep such names in the bash line form (then it lists names that the ledger lacks).

Cost of the decision: one jq run each time a script that sources the library starts in a fresh environment,
also when it never reads NUL-separated names.

## 2026-11-05 — Config-check edges (#25): keys as JSON strings, strict single documents

- **Decision:** the config-change check lists top-level keys as JSON strings. It uses `keys[] | @json`, and
  `json.dumps(key, ensure_ascii=False)` with DEL escaped as jq does in the python3 fallback. Thus `""` and
  keys with a newline are one line each and compared like any key.
  - A message names a key bare when it is a plain name and as its JSON string otherwise (`""`, `"a\nb"`). Such
    keys are not documented as unsupported.
  - Both readers accept only exactly one JSON document. jq reads with `-s` and keeps a one-element input.
    python3 rejects extra data.
  - When neither side parses, the raw texts are compared.
  - python3 also treats `NaN` and `Infinity` as unparseable, while jq 1.7 and later reads them as null and a
    large number. The two paths differ there. But the raw comparison means that python3 flags every change
    that jq flags (stricter, never looser). A test pins that both flag such a change and neither flags no
    change.
  - `gate-train.sh` prints the first-config notice per branch that adds the file. The branch name is in
    parentheses after the text that the issue asked for.
- **Reason:** to name them correctly costs one encoding step in the existing pipeline. "Unsupported" would
  leave a silent hole in a check that guards the gate's own rules. Slurping is the one jq mode whose verdict
  python3's `json.loads` can match.
- **Alternatives:**
  - NUL-separated key lists (they need the shared NUL helpers that another ticket is changing in `common.sh`).
  - To document newline keys as unsupported.
  - `jq --seq` or `input` loops for strict parsing (more code, the same verdict).

## 2026-11-05 — Scenario store (#30): format, defaults and what doctor reports

- **Decision:** the store is on when `.dev-loop.json` has a `scenarios` key (`{}` uses the defaults). The key
  is not in `templates/dev-loop.json`, since its presence turns the store on.
  - `scenarios.dir` defaults to the state directory's `scenarios` folder (`~/.dev-loop/<repo>/scenarios`, so
    `DEV_LOOP_HOME` moves it too).
  - A configured `dir` expands `~` and `<repo>` (the repository's folder name). A relative path resolves
    against the main worktree.
  - The store holds every `*.md` file at any depth except under `.git` (it may be a git repository).
  - The front matter is a YAML subset that awk reads:
    - It has `key: value` lines at the start of a line. The first occurrence of a key wins.
    - Values in single or double quotes are taken up to the closing quote. ` # comments` after unquoted values
      are dropped.
    - Lists are `[a, b]`. CRLF line ends are accepted.
  - `required` must be exactly `true` or `false`. A missing `required` is invalid too.
  - A duplicate `id` is reported on each later file in path order.
  - The required count counts every file with `required: true`, valid or not.
  - `doctor.sh` reports invalid files and thresholds outside 0..1 as MISSING. A store that does not exist yet
    or lies inside the repository is a note, since nothing runs the scenarios yet.
- **Reason:** this is the smallest parser that reads the documented format without a YAML library (portable
  bash and awk). A missing `required` is more likely an oversight than a choice, and the judge needs to know
  which scenarios must pass.
- **Alternatives:**
  - A YAML library through python3 (a dependency for five keys).
  - `required` with the default `false` (a forgotten line would silently demote a scenario).
  - A missing store as MISSING. It would make doctor red for a project that has just turned the key on. The
    dark preset of #2 makes it MISSING there.

## 2026-11-05 — Scenario isolation (#31): what the role guard refuses, and to whom

- **Decision:** the scenario check runs before the identity-mode checks whenever `.dev-loop.json` has a
  `scenarios` key. The shell wrapper's quick exit now looks for `"scenarios"` as well as `"identities"`. The
  identity-mode checks are unchanged.
  - The refused agent types are a fixed set: `implementer`, `test-engineer` and `code-reviewer` (plugin
    prefixes ignored). Every other agent type and the main session are allowed. Thus `guard.agents` does not
    affect the check.
  - The check covers these tools:
    - Read, Grep and Glob (the `path`, and for Glob the pattern joined to it);
    - Edit, Write, MultiEdit and NotebookEdit (`file_path`, `notebook_path`);
    - Bash.
  - For Bash it looks for a literal spelling of the store (absolute, symlink-resolved, `~`, `$HOME`,
    `${HOME}`) anywhere in the command. Then it looks at each word of each simple command, without a
    redirection prefix and after each `=`. The word has `~` and `$VARS` expanded, is relative to the working
    directory as changed by `cd`, is resolved through symlinks, and is glob-expanded.
  - A path that names a directory above the store is allowed.
  - The Python resolution mirrors `dl_scenarios_dir`. This includes `<repo>` and a non-string `dir` as compact
    JSON. It also includes the main worktree root from `git rev-parse --show-toplevel` when the common dir is
    not `.git`. The last one also changes where the guard looks for the config in that rare layout.
  - A smoke test compares the resolution with `paths.sh scenarios` for five configs from the main and a linked
    worktree. `guard-role.py --scenarios-dir [DIR]` prints the resolved path for that test.
  - There is no deny rule in `templates/settings.json`.
  - Any error while the guard checks a call by one of the three agent types (a NUL byte in a path, an odd
    event) refuses the call (fail closed). Thus a crash never lets it through or skips the identity checks
    after it.
  - When the event's cwd is outside any git repository, the config and the store come from
    `CLAUDE_PROJECT_DIR`. This applies to the scenario check only. The identity checks read the config as
    before.
- **Reason:** this is the smallest change that meets #31. The agent type is the only thing that tells the
  judge from the implementer in one OS session, and deny rules cannot do that.
- **Alternatives:**
  - A configurable list of refused agents (no need yet).
  - To refuse searches of directories above the store (it would refuse ordinary `grep -r` of a home
    directory).
  - To call `paths.sh` from the hook (a bash start per tool call, and it reads the config again).

## 2026-11-05 — Scenario writer (#33): where its steps sit, what the issue shows, doctor's models line

- **Decision:** the orchestrator's scenario steps are a new section 1b of the `dev-loop` skill (next to ticket
  creation), not a step inside section 1.
  - The writer runs once per ticket, after the issue exists and before the implementer starts, as a fresh
    agent.
  - The issue comment lists each new or changed scenario as `id`, title, `required` and new or changed. It
    never shows the body or file path, since the implementer reads the issue.
  - The writer stops instead of writing when `paths.sh scenarios` points inside the repository.
  - `doctor.sh` adds `scenario-writer` to its models line only when `scenarios` is on or
    `models.scenario-writer` is set. An unknown value is reported then, also without `scenarios`. Thus the
    output of a project without scenarios is unchanged.
- **Reason:** the store's acceptance criterion says that a project without `scenarios` sees no change. Its
  smoke test checks that doctor prints no scenario lines then. Titles are what the user needs to find a
  scenario in the store to review it, and nothing more should reach the coding agents.
- **Alternatives:**
  - To always list `scenario-writer=inherit` (it changes every project's doctor output).
  - To list nothing in the issue (the user would not know what to review).
  - To show the scenario text in the issue (it leaks to the implementer).

## 2026-11-05 — Scenario stage (#32): contracts of run and judge, rejudge, sealed and affected rules

- **Decision:** the stage is its own script, `scripts/scenario-stage.sh`. `gate-train.sh` adds it as the last
  stage `scenarios` whenever `scenarios` is configured. Thus `parallel`, `fail_fast`, the log file and the
  result line come for free. In sequential mode it is skipped when a check failed.
  - The system:
    - `scenarios.run` is started in its own process group. Its first non-empty output line is the address
      (`DL_SCENARIO_TARGET`). It may keep running or exit.
    - When the stage ends, it stops `scenarios.run` together with a running judge. It sends TERM to both
      process groups, then KILL after 2 s. This fits in the gate's default 10 s grace period.
    - Under a 3 s grace, the gate may KILL the stage first and orphan the system's session. We accept this
      limit.
    - The stage is red when `scenarios.run` ends, or is silent for `scenarios.run_seconds` (120), before that
      address line.
  - The judge:
    - It is a shell command that runs once per scenario with `DL_SCENARIO_FILE`, `DL_SCENARIO_ID`,
      `DL_SCENARIO_TARGET` in the environment.
    - Its verdict is its last stdout line that starts with `{`. The line must be a JSON object with the
      scenario's own `id` and `satisfied` from 0 to 1.
    - Anything else scores 0. A non-zero exit scores 0. A run longer than `scenarios.judge_seconds` (600; its
      process group is stopped) scores 0.
    - The front matter's `required` counts, not the judge's.
    - A run below `pass` is rejudged once and the better run counts (for the decision and the mean). The mean
      is over every judged scenario.
  - A scenario is sealed when `cksum(id) mod 1000 < sealed * 1000`.
  - With `affected`, a scenario runs when it is required, or when a `spec` or `tags` item occurs (ignoring
    case) as a substring of a changed path.
  - An invalid store is red without naming files. An empty or missing store is green, and the system is not
    started.
  - The default judge is
    `claude -p "<prompt>" --agent dev-loop:scenario-judge [--model <models.scenario-judge>] --no-session-persistence --permission-mode dontAsk --allowedTools=Read,Grep,Glob,Bash --add-dir=<the scenario's folder>`.
    The prompt is right after `-p`, and the variadic options use `=`. Otherwise those options would take the
    prompt as one more value.
- **Reason:** the gate decides from plain numbers, so any command can replace the agent and a fake can test
  the stage.
  - A per-id hash keeps the sealed set stable as the store grows and across affected subsets.
  - Substring matching is the simplest rule that errs on judging more, not less.
  - The stage log and the gate summary are the only text meant for implementers. Thus they carry only ids,
    scores and `missing` lines.
- **Alternatives:**
  - The stage inline in `gate-train.sh` (a larger script that other tickets edit).
  - A readiness probe or a `scenarios.stop` command (more config for what process groups already do).
  - To take the mean of the last runs (a flaky judge would lower the mean of a passing scenario).
  - To seal the first share in hash order (the set would change with the store's size).
  - To match whole path segments (a `spec: alerts` would miss `alert_rules.py`).

## 2026-11-05 — The factory preset (#34): one rule for "scenarios on", read in one place

- **Decision:** `dl_factory` (in `scripts/lib/common.sh`, next to `cfg`) returns `dark` or `collaborative`.
  Any other value counts as collaborative, and `doctor.sh` reports it.
  - `dl_scenarios_setting` returns whether scenarios are on, and the source:
    - `explicit` when the config has a top-level `scenarios` key (`false`, `null`, `""` and the string
      `"false"` turn them off, anything else on);
    - else `preset` (on) with `dark`;
    - else `default` (off).
  - A new `cfg_has KEY` tells a key set to `null` from a missing one, which `cfg` cannot do.
  - The dark store requirement is "at least one scenario file with `required: true` and no problems of its
    own" (`dl_scenarios_ready`). It applies whenever the factory is dark and scenarios are on, explicit or
    preset.
  - The gate checks it in the scenario stage (one `scenarios red:` line, so it prints in the summary).
  - `doctor.sh` prints the `factory` line only when `factory` is set, so the output without it stays as
    before.
- **Reason:** the issue says that an explicit option always wins over the preset. The review of #30 asked for
  `"scenarios": false` to mean off. One rule in one function keeps the gate, doctor and paths in step. The
  role guard hook applies the same rule in Python.
- **Alternatives:**
  - A separate `scripts/lib/factory.sh` (one function did not need its own file).
  - To fail the gate before the checks in `gate-train.sh` (a second place that decides about scenarios).
  - To treat an unknown mode as an error everywhere (it would stop the gate over a typo that doctor already
    names).

## 2026-11-07 — Scenario stage (#40): the red count leaves out sealed scenarios; setsid daemons escape the stop

- **Decision:** the `<k> required unsatisfied` of the `scenarios red:` line counts only required scenarios
  that are not sealed.
  - A sealed required failure counts in `scenarios sealed: <n> judged, <k> unsatisfied` only, and still makes
    the stage red. Thus a train that is red only through a sealed scenario prints `0 required unsatisfied`.
  - `scenarios.run` can start a daemon in a session of its own (`setsid`, a double fork). Such a daemon leaves
    the process group that the stage stops, and keeps running. This is a documented limit (README, Stopping).
    The stage does not handle it.
- **Reason:** to count a sealed required failure in `<k>` told the reader that a sealed scenario was required.
  This is a small leak beyond the sealed count.
  - To find escaped daemons would need a process scan (`ps`, `/proc`). The scan differs between Linux and
    macOS and could kill processes that the stage did not start. `scenarios.run` knows its own daemons and can
    stop them.
- **Alternatives:**
  - A separate sealed-required count on the sealed line (more detail about the sealed share than the issue
    allows).
  - To drop `<k>` from the red line (it loses what the implementer needs).
  - A `scenarios.stop` command (more config for a case that a `trap` in `scenarios.run` covers).
  - A cgroup or systemd scope for the system (Linux only).

## 2026-11-07 — Planned-list hygiene in doctor (#45): what a row is, one gh call, 0 is off

- **Decision:** a planned row is a Markdown list item or a table body row. The header, a line inside a fenced
  code block, and a thematic break such as `* * *` are not rows.
  - The ticket of a row is the first `#n` that is not part of a word, a path, an HTML entity or an anchor such
    as `#2-scope`.
  - Some files have a heading whose text starts with the word "Planned" (not "Unplanned things", not
    "Planned-list hygiene"). In such a file, only that section's rows count. Thus a planned list kept at the
    end of the Features file (`templates/FEATURES.md`) does not judge the Features entries.
  - The tickets come from one `gh issue list --state all --json number,state,stateReason,createdAt` call. The
    call is made only when a row has a number.
  - Only `NOT_PLANNED` reads as "not planned". Every other closed reason reads as completed.
  - A number that GitHub does not list as an issue gets a `no such ticket` note.
  - `docs.planned_max_days` of `0` or empty is off (the template ships `0`). Any other non-number is MISSING.
  - Days are counted from the ticket's creation date to today in UTC, with an awk civil-day formula (no
    `date -d`).
- **Reason:** one call costs the same for any number of rows. The Features template keeps its planned list in
  the same file. `0` lets the template list the key without turning the check on.
- **Alternatives:**
  - One `gh issue view` per row (N calls).
  - To treat `DUPLICATE` as not planned (the issue names only "not planned").
  - To count from the ticket's last update (an edit would hide an idle ticket).

## 2026-11-07 — docs-archive.sh (#44): dates, archive names, links and the verification

- **Decision:** an entry is a line that starts with `## ` outside a CommonMark code fence.
  - A fence has at most 3 spaces of indent and 3 or more of one character. Only the same character, at least
    as long, closes it. The link rule of `docs-check.sh` uses the same fences, shared in
    `scripts/lib/docs.sh`.
  - A journal must be newest last. A journal whose first dated entry is newer than its last is refused. The
    newest entry never moves.
  - The date of an entry is the `YYYY-MM-DD` right after `## `. The archive is named from the first and last
    moved entries that have a date (`undated` when none has).
  - Only the contiguous run of entries before the `## Standing decisions` section (or after it, when it comes
    first) moves. The oldest entries move first, until the live file is within budget. A run that cannot reach
    the budget moves whole, and the script says so.
  - A taken archive name gets `-2`, `-3`, .... An archive file is created with noclobber and never edited.
  - The archive holds the moved bytes only (no header), so the check is exact. The live file, with the archive
    put back after the kept prefix, equals the original (`cmp`), with the expected line counts.
  - The archive is written first, then the live file. Thus a failure in between loses nothing.
  - Moved text with a relative link that would not resolve from the archive folder is refused with the link
    named, never rewritten.
  - Paths are from the top of the current worktree (the branch that commits the move). The archive folder is
    fixed at `docs/archive/`.
  - Without `docs`, the script is a config error (exit 2), like `docs-check.sh`.
  - The dangerous direction is tested through `DEV_LOOP_ARCHIVE_TEST_CORRUPT`. This is a test-only hook that
    changes the temporary archive copy before the check. It fails safe: when it is set by mistake, the run
    only refuses and writes nothing.
  - Config paths are normalized (`./docs/f.md` is `docs/f.md`) before `spec` compares them. A failed `spec`
    removes only the folders that the run created.
  - The link helpers of `docs-check.sh` moved to `scripts/lib/docs.sh`, so both scripts use one link rule.
  - `doctor.sh` counts a last line without a newline as a line for journals.
- **Reason:** byte-exact moves and a byte-exact check are the simplest way to prove that nothing is lost. A
  rewrite of links would change the moved bytes and make the check approximate. A contiguous run keeps the
  check a single insertion point.
- **Alternatives:**
  - To rewrite relative links (no longer verbatim, and the check would need a model of the rewrite).
  - A header in each archive file (the check would have to strip it).
  - A `docs.archive` key for the folder (no need yet).
  - To move entries from both sides of a standing section in the middle (two insertion points to verify).

## 2026-11-07 — Docs maintenance (#47): a subsection of the doc audit, closing stale tickets before it starts

- **Decision:** "Docs maintenance" is a `###` subsection at the end of the `dev-loop` skill's section 7a (the
  doc audit), not a new numbered section. Thus the references to sections 7b and 7c stay true (the doctor
  skill's note table among them).
  - The orchestrator itself closes stale planned tickets before the maintenance ticket starts. In
    collaborative mode it does so on the user's OK, in dark mode without asking.
  - The implementer only removes their rows. Thus to close issues stays an orchestrator action.
  - An oversized doc is one over `docs.max_lines`, the budget that `doctor.sh` already notes.
- **Reason:** there is one cadence and one place to read. Implementers never change other tickets' state.
- **Alternatives:**
  - To renumber 7b and 7c (it breaks cross-references in files that another ticket edits).
  - A new `docs.maintenance_every` key (no need: the audit's cadence is what the ticket asks for).
  - To let the implementer close stale tickets (an issue write outside its own ticket).

## 2026-11-07 — Docs adoption (#46): the docs-off note and the gradual path

- **Decision:** without `docs` (no aspects), `doctor.sh` prints one note in place of the docs lines:
  `current-state docs off: no docs check, no doc audit, no planned list; adopt them with the setup skill's step 3b`.
  It is a note, so `doctor: ready` and the problem count are unchanged.
  - The gradual adoption path is a new item 6 of setup step 3b, next to the one-time rebuild (item 5). It does
    not replace the rebuild: a small project can still rebuild at once.
  - The planned-row parser (`dl_docs_planned_rows`) uses the shared CommonMark fence helper
    `DL_DOCS_FENCE_AWK`. Thus the planned list, the link rule and the journal compaction read fences the same
    way.
  - Existing smoke tests that counted `docs ` or `doc audit` lines in a docs-off doctor run now drop the note
    line first. What they assert (no docs lines without docs) holds.
- **Reason:** a project without docs had no hint that the feature exists. A note costs nothing and never
  blocks the loop.
  - Large hand-written docs cannot be rebuilt in one session. Thus each adoption step must leave the gate
    green on its own.
  - With one fence rule, rows are not counted from inside a `~~~` block that holds a backtick fence line.
- **Alternatives:**
  - A MISSING line (it would block every project that chose to stay without docs).
  - To print the note only when a `docs` folder exists (a guess about the project).
  - To replace the one-time rebuild with the gradual path (more steps than a small project needs).

## 2026-11-07 — Permissions (#54): the permission rule syntax, and where the plugin-script rules live

- **Decision:** the loop's rules use the Claude Code permission rule syntax. It is documented at
  code.claude.com/docs/en/permissions, permission-modes and settings (read on 2026-11-07, Claude Code 2.1.x).
  - The form is `Bash(<command>)`:
    - `*` may stand anywhere and matches any text, spaces and slashes included.
    - A trailing `:*` equals a trailing ` *`.
    - A trailing ` *` that is the only wildcard also matches the bare command and keeps a word boundary.
      `Bash(ls *)` matches `ls` and `ls -la`, not `lsof`.
  - A compound command (`&&`, `||`, `;`, `|`, `&`) is checked per part. Every part needs an allow, and a deny
    or ask on any part applies. Thus `permissions.sh` writes one exact rule per part of `fast_check` and of
    each check.
  - Rules are checked deny, then ask, then allow, across all settings files merged. A deny anywhere wins.
  - Deny rules block and ask rules ask in every mode, `bypassPermissions` included. Allow rules have no effect
    in bypass mode.
  - `${CLAUDE_PLUGIN_ROOT}` is not expanded in permission rules. The docs list where it is substituted, and
    permission rules are not among them. It is not exported to Bash tool commands. `~` is documented only for
    Read and Edit rules.
  - So `permissions.sh` resolves the plugin's path when it runs. It writes the script rules with the version
    directory as a wildcard (`<cache>/<marketplace>/dev-loop/*/scripts/<script>.sh` and the same with ` *`).
    Outside the plugin cache, it writes the plain path.
  - Those rules hold a machine path. Thus they go to `.claude/settings.local.json`, which the script adds to
    `.gitignore`. Everything else goes to the shared `.claude/settings.json`.
  - `doctor.sh` matches rules with the same semantics (`scripts/lib/permissions.sh`).
- **Reason:** a literal `${CLAUDE_PLUGIN_ROOT}` rule would match nothing. A path with the version in it goes
  stale on every plugin update.
  - A rule with a leading `*` (`Bash(*/scripts/gate-train.sh *)`) would also allow any command that merely
    names the script (`rm ... /x/scripts/gate-train.sh`).
  - A machine path in a committed file would leak the user's home directory into a public repository.
- **Wildcards cannot exclude arguments:** `Bash(git push -u origin feat/*)` would also match
  `git push -u origin feat/x:refs/heads/main`, `... --force` or `... :feat/b` (a delete).
  - So the only push allowed is the exact `git push -u <remote> HEAD`. The implementer brief and the
    `dev-loop` skill push in that form. An exact rule carries no extra argument. `repush.sh` and
    `merge-train.sh` push inside scripts, where rules do not apply.
  - As a second line, the template denies force pushes. It asks for tag, `refs/`, mirror, all, delete and
    base-branch pushes. The patterns match anywhere and between `git` and `push`. `Bash(*git*push*--force*)`
    also catches `git -c a=b push --force` and `git -C . push -f`.
  - A colon refspec cannot be matched in general. A rule that ends in `:*` is read as a trailing ` *`, so
    `Bash(*git*push*:*)` would ask for every push. The script names the colon forms that it needs instead
    (`:<base>`, `:<base> *`, `:<branch pattern>`, and `refs/`).
  - `heavy.sh` and `as-role.sh` run any command that they are given. Thus they get exact rules for the loop's
    uses only (`heavy.sh <project command>`, `as-role.sh implementer git push -u <remote> HEAD`). Other uses
    ask in the default mode.
  - A deny on `*git*push*--force*` or `*gh pr merge*--admin*` also refuses a command that merely contains
    those strings (a commit message or PR body that quotes one). The agent writes the message without the
    literal flag or passes it in a file (`git commit -F`, `gh pr create --body-file`).
  - Options that make git run a command of its own ask, matched anywhere: `git rebase --exec`/`-x`,
    `git fetch`/`git pull` `--upload-pack`, and `git -c <key>=<value>` before `fetch` or `pull`.
  - The project's commands become exact allow rules as written. Thus a `*` in one is a wildcard in its rule,
    and a trailing `:*` is a prefix. The project's commands are trusted, and the README says so.
  - `git diff`, `git log` and `git show` with `--output=<file>`, and `git fetch +<ref>:<ref>`, stay allowed.
    They write only inside the repository.
  - The `Read`/`Edit` deny rules on `.env` do not stop `cat .env` through Bash. A Bash ask rule on `*.env*`
    would also ask for `.env.example` and every path with `.env` in it. Thus the README states the limit, and
    `CLAUDE.md`'s rule stays the guard.
  - Releases, tags and tag pushes ask in every mode.
  - Other commands outside the repository are in no allow rule. They ask in the default mode, and the
    classifier judges them in auto mode. In bypass mode, only the stop conditions hold them back. The issue's
    "still ask in every mode" holds for what the rules can name.
- **Other choices:** the merge is a script (`permissions.sh`, dry run by default) instead of a jq line in the
  setup skill. Thus it is tested, and doctor shares its rule list.
  - It appends missing rules after the existing ones in each list and never removes or reorders one. An
    invalid settings file is left untouched (exit 2).
  - The allow list adds `git add`, `git commit`, `gh issue close`, `gh pr diff` and `gh pr checks` to the
    issue's list (the loop runs them). It leaves out `git branch`, `git checkout` and `gh pr merge` (they
    delete or discard; merges happen inside `merge-train.sh`).
  - `cleanup.sh` is allowed, `cleanup.sh --apply` asks.
  - `scenario-stage.sh` is not listed: the gate runs it, not the Bash tool.
  - Doctor's checks are exact-string. A broader rule that the user wrote does not count as covering a loop
    rule (a note, never a problem).
  - Doctor tests each deny rule against a fixed set of sample loop commands plus the project's commands.
- **Alternatives:**
  - A PreToolUse hook that approves the plugin's scripts (hook commands do expand `${CLAUDE_PLUGIN_ROOT}`).
    This has more moving parts. Deny rules still override a hook's allow, so the doctor check would be the
    same.
  - Rules on `bash <script>` (it would change every command that the skills print).
  - `Bash(*/scripts/*.sh *)` (it allows any command that names such a path).

## 2026-11-07 — Never force-push: a rebased branch is re-pushed as `<branch>-vN` (#53)

- **Decision:** `scripts/repush.sh [<branch>]` (default: the checked-out branch) publishes a rebased branch as
  `<root>-vN`.
  - `<root>` is the name without a trailing `-v<digits>`. N is the first number above the branch's own version
    (1 for an unsuffixed name) that is free on the remote, locally and as a notes file. Thus nothing of an
    earlier attempt is overwritten.
  - It switches the worktree that has the branch checked out to the new name (the implementer keeps working
    there).
  - It refuses a worktree with any `git status --porcelain` output (untracked files too), and the base or a
    long-lived branch.
  - When the push fails (exit 3), it undoes only what it created.
  - The notes file is copied with a trailing line ``Supersedes `<old>` at <local tip> [<remote tip>] ...``
    (the old branch's tips at the re-push). A missing notes file is a warning, not a refusal, since the push
    is what must not be lost. A failed notes copy is a visible warning, not a failure: the push already
    happened.
  - `open-pr.sh` closes the open PRs of `<root>`, `<root>-v2`, ... below N, as the implementer (it opened
    them), with a comment that names the new PR.
    - It closes only those that the new branch supersedes. There are two cases:
      - Its notes name them on a `Supersedes` line (repush.sh writes one per re-push, and the copy keeps the
        earlier ones).
      - Their PR head is an ancestor of its head.
    - Without the new PR's number it closes nothing. A failure there is a warning.
  - `cleanup.sh` classifies a loop branch as `superseded` when both of these are true:
    - A later version of the same root is in the ledger or has a merged PR.
    - The notes of a merged later version (live, or archived in `notes/merged/`) record this branch at exactly
      its current tip. Each ref (local, remote) is checked on its own. Ancestry cannot be used after a rebase.
  - More rules for `superseded`:
    - Without a record (a same-name branch of other work) or at another tip (commits after the re-push), the
      branch is kept, and that is the reason given. The exception is a branch that the base contains: then the
      older rules decide as before.
    - The check runs after the open-PR and merged checks (an open PR keeps the branch) and before the
      closed-PR check. Thus a branch whose PR `open-pr.sh` closed is deleted without `--include closed`.
    - It is deleted with `--apply` like `merged`, with the same bundle archive first. Its notes file moves to
      `notes/merged/` once the branch is gone.
    - A slug that itself ends in `-v<n>` (`feat/12-api-v2`) is read as version n of `feat/12-api`. Both names
      carry the same ticket number, so the only effect on cleanup is on branches of that same ticket.
      `open-pr.sh` leaves the PR of an unrelated `feat/12-api` open.
- **Reason:** deny rules, Claude Code's auto mode and GitHub rulesets refuse force pushes, and the old branch
  is evidence until the new one merges. To derive the predecessors from the name needs no extra state. The
  `Supersedes` line documents it in the PR body.
- **Alternatives:**
  - To read the predecessor from the `Supersedes` line only (it breaks when the notes file is missing or
    edited).
  - To delete the old branch right after the re-push (it is lost if the new one never merges).
  - `-rN` or date suffixes (`-vN` is what was already used by hand).

`merge-train.sh`'s own replay push kept its `--force-with-lease` on the gated head at the time. #57 superseded
this: the merge now pushes a fast-forward merge commit, never forced.

## 2026-11-07 — Status and the event log (#55)

- **Decision:** every event value is a JSON string (`rc`, `pid` and `ticket` too). Thus the line format is one
  rule, and `event.sh` needs no types.
  - The log rotates at a fixed 1 MiB (`DEV_LOOP_EVENTS_MAX_BYTES` for tests, no config key) with one old file,
    by a `mv` before the append. Two writers that rotate at once can at worst drop the older `.1`.
  - Heavy slot holders come from the `slot-acquired` events without a `slot-released`, and a live pid
    (`ps -p`). The events are those of every repository's event log under `~/.dev-loop` (the slots are
    machine-wide). To probe the flock would take the lock. `heavy.sh` outside a repository writes no events,
    so such a job is not listed.
  - "Seconds since the log last grew" is the log's modification age (python3, else perl), not a sample over
    time. Thus `status.sh` returns at once.
  - The gate's running stages are those that its last `train-started` (same pid) started and did not end. A
    gate without events (an older version) shows its newest stage log.
  - The verdict counts these as evidence: this repository's events, the running stage logs,
    `train-running.txt`, and the commits and notes files of loop worktrees whose branch is not in the ledger.
  - The verdict is `idle` when all these are true: nothing runs or waits, no unmerged loop worktree exists,
    and the orchestrator's last event is older than the threshold.
  - While the gate runs, only gate-side evidence counts (stage logs, `train-running.txt`, this repository's
    gate events; the gate's own heavy jobs show in their stage logs). Thus an implementer's commits or heavy
    jobs never hide a frozen stage.
  - Other repositories' heavy events never count as this repository's activity.
  - A gate job queued in `heavy.sh` behind a busy machine writes nothing while it waits. Thus it is linked to
    the gate deterministically:
    - `gate-train.sh` exports its pid as `DL_GATE_PID` to its stages. `heavy.sh` records it as `gate_pid` in
      its `queued` and `slot-acquired` events.
    - A live queued job whose `gate_pid` equals the running gate's pid gives `waiting on heavy slot (queued)`,
      never a stall.
    - A queued job without it (an implementer's) or with another pid counts for nothing.
    - To walk `ps` parent chains from the heavy job to the gate was rejected. It differs between Linux and
      macOS and breaks when a process in between exits or re-parents.
  - A stage that is silent for longer than `watchdog.stall_minutes` still reads as possibly stalled. A slow
    silent suite needs a higher value, and a watchdog confirms before it acts.
  - A dead gate pid in `train-running.txt` (a killed gate) is said in the idle verdict and flagged in `--json`
    (`verdict.gate_died`, `gate.stale`).
  - The orchestrator's `waiting` events name what it waits on (`detail`, else the rest of the event name).
  - `status.sh` does not fetch (a fetch writes refs). Thus pushed and ahead/behind use the local
    remote-tracking refs.
- **Reason:** these are the smallest contracts that let a later watchdog (#56) read the verdict and the event
  log. The reader makes no write, signal or lock. The writers have no slowdown or failure.
- **Alternatives:**
  - Typed values (numbers for `rc`, `pid`; one more rule per key).
  - A holder file per slot that `heavy.sh` writes (more state in the lock directory, a larger change to
    `heavy.sh`).
  - To sample the log size over 20 s (slow, and the modification time says the same).
  - `stat` (its options differ between Linux and macOS).

## 2026-11-07 — Merge without a force push: a fast-forward merge commit with the gated tree (#57)

- **Decision:** `merge-train.sh` still replays each branch onto the current base and checks the replayed tree
  against the gated one (exits 3 and 4 unchanged).
  - When the branch already contains the base and has the gated tree, it merges as it is, with no push.
  - Otherwise the script creates a merge commit whose tree is the gated tree and whose parents are the gated
    head and the base (`git commit-tree`). It pushes the commit to the same branch with a plain push. This is
    a fast-forward, which the remote refuses when the branch moved (exit 6, as before).
  - The squash merge of a head that contains the base is that head's tree. Thus the merged tree is the gated
    tree.
  - The train file gets a fifth field, the gated head, once the branch moved. Thus a re-run (after exit 9 or 7)
    finds the pushed head up to date and merges it without another push. The ledger's `source_head` and the
    local-branch deletion keep using the gated head.
  - A sixth field records the merge commit before its push. A re-run adopts the remote branch's head as the
    pushed one only when it equals that recorded commit. Otherwise the branch changed since the gate (exit 6).
- **Reason:** this is the smallest change that never force-pushes. The PR, its number, its review thread and
  the notes stay. There are no new branch names, no superseded PR to close, and nothing extra for
  `cleanup.sh`.
  - The ledger accepts both the gated head and the pushed one. Thus the original branch is classified
    `merged`.
  - In identity mode, the status is posted on the pushed head and the approval is needed on it, as with the
    former force push (the ruleset dismisses stale approvals either way).
  - The squash itself is still a 3-way merge against the base at merge time. If the base moves between the
    push and the merge, the result can differ from the gated tree. This is the same exposure as before.
    `--match-head-commit` pins the head, and the ruleset's strict status check requires the head to be up to
    date with the base.
- **Alternatives:**
  - To push the replay as `<branch>-vN` and open a new PR from the carried notes. This means a new PR per
    merge of a branch behind the base, a closed PR per merge, and a Supersedes record and a cleanup pass for
    every one.
  - To push the squash commit to the base directly (it needs a ruleset bypass; not by default).
  - To merge the PR as is and accept a 3-way merge result. The merged tree would no longer be guaranteed to
    equal the gated one.

## 2026-11-07 — Stall watchdog: the gate's stall timeout and the heartbeat (#56)

- **Decision:** `stall_minutes` is per stage (a check entry, `affected`, `scenarios`), a positive whole number
  of minutes. Anything else is off with a warning, so a typo never stops a healthy check.
  - A stage with it always runs in its own process group, since only a group can be stopped with everything
    that it started. This is also true in sequential mode, through the parallel runner for that one stage.
    Stages without it run as before.
  - "Has not grown" is the log's byte count, sampled every half second by the gate's own poll loop (no
    background process).
  - A heavy stage counts as started only once its log has `heavy.sh`'s `slot ... acquired` line. Thus time
    queued for a slot never counts.
  - A stall counts as a failure for `fail_fast`.
  - `DEV_LOOP_STALL_UNIT_SECONDS` overrides the unit (environment only, for tests), like
    `DEV_LOOP_STOP_GRACE_SECONDS`.
  - The heartbeat is skill text, not a script:
    - The orchestrator schedules a fallback wake-up with whatever scheduling tool the session has (else a
      background command that waits and exits).
    - It reads `status.sh --json`. It confirms a stall before it acts (CPU time of the stage's processes
      growing, worktree changes).
    - It may stop only the gate's own stage processes and the heavy jobs that its gate started.
  - `"watchdog": false` turns the heartbeat off. `status.sh` keeps its default threshold.
- **Reason:** the stall timeout bounds silence, not run time. Thus long healthy suites that print are never
  killed. It reuses the `fail_fast` stop path.
  - A scheduling tool differs between sessions, so the skill names the behaviour, not one tool.
  - Because the orchestrator confirms before it acts, a slow silent suite is not killed on `status.sh`'s
    "possibly".
- **Alternatives:**
  - A total timeout per check (it kills slow but healthy suites).
  - A separate watchdog daemon (a process outside the session that would need its own lifecycle and
    permissions).
  - The log's modification time instead of its size (the same signal, but it needs python3 or perl per poll).
  - To act on `possibly stalled` without confirming.

## 2026-11-07 — doctor checks the marketplace pin without the network (#64)

- **Decision:** `doctor.sh` reads the `extraKnownMarketplaces.<marketplace>.source` entries and compares each
  with the marketplace in `plugins/known_marketplaces.json` (source kind, repo or url or path, and ref, all
  exact).
  - It reads the entries of these files:
    - the user settings (`$DEV_LOOP_CLAUDE_DIR/settings.json`, default `CLAUDE_CONFIG_DIR`, else `~/.claude`);
    - the managed settings (`/etc/claude-code/managed-settings.json` on Linux,
      `/Library/Application Support/ClaudeCode/managed-settings.json` on macOS, or
      `DEV_LOOP_MANAGED_SETTINGS`);
    - the project's `.claude/settings.json` and `settings.local.json`.
  - A mismatch is MISSING (the state in which `marketplace add` fails).
  - An entry with no configured marketplace is a note with the add command, since Claude Code may still add it
    itself when the folder is trusted.
  - The installed version is the highest in `plugins/installed_plugins.json` at user scope or for this
    project. A pin older than it is a note, once per ref.
  - The add argument is `owner/repo@ref` for GitHub (the form that worked in the reported case) and `url#ref`
    for a git URL.
  - The latest release is not looked up: doctor makes no network call.
- **Reason:** the error comes from a mismatch between the settings entry and the configured marketplace. Both
  files show this without the network. A `gh release view` can hang offline and has no portable timeout (no
  GNU `timeout` on macOS). The installed version already shows a pin that was not moved.
- **Alternatives:**
  - `gh release view` for the latest tag (slow or failing offline).
  - MISSING for an entry not added yet (a fresh machine with copied settings is not broken).
  - To compare the repo case-insensitively (Claude Code compares the entry as written).
- **Decision (release step):** the README's install tag names the current release. The smoke tests hold it
  equal to the version in `.claude-plugin/plugin.json`. Thus a release bumps the README's tag with the version
  in the release commit.
  - This is a step of this repository's release only. The `dev-loop` skill's "Before a release" is generic for
    every project, so it does not name this README.
  - Values that doctor prints from the settings are stripped of tabs and newlines. Unreadable files are
    skipped without an error.

## 2026-11-08 — The status verdict follows what is moving (#67)

- **Decision:** a `waiting` event (the orchestrator's last event) names its branches in its `branch` key and
  in the words of its `detail` that contain a `/`. Quotes, brackets and trailing punctuation are stripped.
  - A word with `://` (a URL) is not a branch. A word whose last segment ends in `.<letters>` (a file name
    such as `docs/DECISIONS.md`) is not a branch. Thus when unsure, the wait holds.
  - With the gate not running, the wait is over once one of these is recorded:
    - a later `train-ended` in the event log, of a train (its `train-started` branches) with one of the
      branches;
    - a later `merged` event of one of them in the event log;
    - a ledger entry of one of them with a `merged_at` at or after the wait's time.
  - A wait that names no branch (`agents for #11 #12`, `waiting-review`) holds until the orchestrator's next
    event. That event replaces it as the last event anyway.
  - An agent is in flight from `agent-started` (or `watchdog-resumed`) with a ticket (else a branch). It is in
    flight until one of these:
    - `agent-reported` of the same ticket or branch;
    - a `merged` event of it;
    - an `idle` event, which ends them all.
  - The ledger also ends an agent in flight when it records the agent's ticket or branch merged at or after
    its start. An `agent-reported` that was never recorded must not read as stalled once the work merged.
  - `idle` also leaves out of the verdict the loop worktrees whose last commit and notes are older than it.
  - The verdict is `idle` when nothing runs, no wait holds, no loop worktree counts and no agent is in flight,
    whatever the age of the last event.
  - Otherwise the stall threshold and the old order apply, so `stalled` is unchanged. An agent that never
    reports and a worktree that stopped moving become possibly stalled after `watchdog.stall_minutes`.
  - `--json` adds `verdict.wait_ended` and `verdict.agents`.
- **Reason:** `status.sh` already reads every piece of evidence (gate events, merge events, the ledger), so
  the verdict needs no new writer.
  - Position in the log orders events without clock comparisons. The ledger covers merges whose event was not
    written.
  - Branches are the names that a gate and a merge record, so they are the reliable link. Ticket numbers in a
    wait's text are left to the next event.
- **Alternatives:**
  - To end a wait after a fixed age (it hides a real long gate).
  - To match tickets named in a wait's detail against reports (a partial report would end a wait on several
    agents).
  - A separate "nothing in flight" flag file (a second writer and state to clean up).

## 2026-11-08 — The stop gate's session start (#74)

- **Decision:** the session's start is the first `"timestamp"` (UTC, ISO 8601) in the transcript that the Stop
  hook input's `transcript_path` names. When there is none, it is the hook's first run in the session.
  - The hook keeps the start as the mtime of a marker file per `session_id` in `<git dir>/dev-loop-sessions/`
    (set with `TZ=UTC touch -t`).
  - An untracked file (`git ls-files -z --others --exclude-standard`) blocks unless
    `find <marker> -newer ./<file>` lists the marker (the marker is strictly newer than the file). Thus a file
    whose mtime equals the start second blocks.
  - A session start known only from the first run protects files made after the first stop. A file made with
    an old mtime (`cp -p`, `mv`, an archive) counts as older.
  - Markers older than 30 days are removed when a new one is made.
  - The note on older files is a `systemMessage` (exit 0), once per session (a `<marker>.noted` file).
  - A hook input without a session id keeps the old rule: every untracked file blocks.
- **Reason:** the Stop hook first runs at the end of the session's first turn. A marker made then would let
  files of that turn pass. The transcript's first event is the real start.
  - `touch -t` and `find -newer` behave the same on Linux and macOS, unlike `stat` or `date -d`.
  - The git directory is per worktree and already holds the hook's block counter. Thus the hook needs no
    change in the shared library's state paths.
- **Alternatives:**
  - The transcript file's creation time (not portable; its mtime changes on every message).
  - A marker under the loop's state dir `~/.dev-loop/<repo>/`. The hook does not load the loop config, and the
    git directory scopes the marker to the worktree.
  - To block once to show the note to Claude (the issue says that older files must not block).

## 2026-11-08 — Script help: the first argument, and branch scripts refuse every leading dash (#75)

- **Decision:** `dl_help` in `scripts/lib/common.sh` handles `-h` / `--help` only as a script's first
  argument, for every script.
  - `dl_branch_args` checks every argument of the scripts whose arguments are all branches (`gate-train.sh`,
    `merge-train.sh`, `repush.sh`, `open-pr.sh`). There, help anywhere prints the usage and exits 0. Any other
    leading `-` is exit 2 with the usage.
  - The usage is the script's own `# Usage:` header block (up to the next blank comment line), so it has one
    source. `doctor.sh` got one.
  - Scripts with their own option parsers keep rejecting unknown options as before. Thus
    `cleanup.sh --apply --help` is a usage error (exit 2), not help.
- **Reason:** `heavy.sh` and `as-role.sh` pass the rest of their arguments to a command, and `event.sh` takes
  `key=value` pairs. Thus only the first argument can mean help everywhere.
  - A git branch name can never start with `-`, so a leading dash in a branch script is always a mistake.
  - One line per script keeps the change small next to other branches that edit the same scripts.
- **Alternatives:**
  - A `-h|--help)` case in each parser (many edits, and nothing for scripts without a parser).
  - A separate usage text per script (a second copy that drifts from the header).

## 2026-11-08 — One worktrees dir and the notes dir in additionalDirectories (#70)

- **Decision:** `worktrees_dir` resolves like `gate_worktree` (relative to the repository root, `~` expanded)
  and is normalized lexically (no `..`, no trailing slash). Thus the path written to
  `permissions.additionalDirectories` is the plain absolute directory.
  - Without the key, `paths.sh worktrees` prints the project's parent (where the sibling worktrees go).
    `permissions.sh` never adds that parent, nor any directory that holds the project, nor one inside it.
  - An `additionalDirectories` entry covers a directory when it is that directory or a parent of it, in either
    project settings file. Relative entries are taken from the project root.
  - The notes directory is added with or without `worktrees_dir`, since implementers write their notes file
    there with the Write tool. Doctor reports an uncovered one as MISSING. Thus an existing project needs one
    `permissions.sh --apply` (a notes dir inside the project needs nothing).
  - Without `worktrees_dir`, loop worktrees that are outside the project and not covered are MISSING (with the
    `worktrees_dir` fix). With it, the old sibling ones are a note and are never moved.
- **Reason:** Claude Code auto-approves edits only in the working directory and `additionalDirectories`, which
  takes directory paths (globs are not documented). Thus one dedicated directory listed once is the only
  reliable fix. The parent would open every sibling project. Absolute paths are per machine, so they go to
  `.claude/settings.local.json`.
- **Alternatives:**
  - A glob `../<repo>-*` (undocumented).
  - To add each worktree as it is created (a settings write per ticket, and stale entries).
  - Worktrees inside the project (they would sit in the repository's tree and its searches).

## 2026-11-08 — A section selector for tests/smoke.sh, and the #74/#75 review follow-ups (#76)

- **Decision:** `tests/smoke.sh --section <id or name>` keeps the suite one sequential file. It finds the
  sections in the file and does not wrap them in functions.
  - A section starts at a line `# <n>. ` or `# <n><letter>. ` whose number is not below the previous
    section's. It ends where the next starts. The numbered list `# 1.`..`# 3.` inside section 22 is not a
    section.
  - The lines before section 1 are the shared setup. The lines from `echo "smoke: ` on are the shared summary.
  - The selected sections run through `eval` in the same shell after the shared setup, in file order. Before a
    section whose predecessor was skipped, there is a `cd` into the shared project. The summary comes last.
  - Many sections build on the state of earlier ones (the shared project's config from section 2, the branches
    and merges of 4-12) or call their helpers (`common_fn` from 16). Thus a table in the header,
    `smoke_needs`, lists each section's direct needs. The runner adds them, transitively. A section that is
    not in the table runs alone.
  - Unnumbered blocks ("Scenario store (#30)") belong to the numbered section before them. "Script help (#75)"
    got its own number, 25b, so it runs alone.
  - A name selects the section that holds the first comment line that contains it.
  - Each run makes a new `mktemp -d` work dir under `TMPDIR`, as the full run does.
  - Every section was run alone once to check the table.
- **Reason:** the issue asks for a selector without a change to what the suite tests. To wrap each of the 4800
  lines' sections in a function would touch every section and conflict with every open branch that appends
  one.
  - The selector runs a section with what it needs, instead of failing or documenting that the section cannot
    run alone. Thus it stays usable for every section.
- **Alternatives:**
  - To split the suite into one file per section (a large move, the same state problem).
  - To always run every earlier section (correct, but as slow as the full run for late sections).
  - To record the needs in each section's header line (it edits every section).
- **Follow-ups:**
  - The stop gate compares the transcript's start with `date -u +%Y%m%d%H%M.%S` as fixed-width strings and
    takes the earlier.
  - `dl_branch_args` names a bare `--` (exit 2, as any other option).
  - `repush.sh` treats the last non-blank line as the footer when it starts with the robot emoji and
    "Generated with ". It drops the blank lines before it and writes body, blank, `Supersedes`, blank, footer.

## 2026-11-08 — Test work dirs (#80): what is removed, and by whom

- **Decision:** the suites end through `dl_suite_end` (`scripts/lib/workdirs.sh`). It removes the work dir
  only on a green run.
  - To remove it, it also requires both of these:
    - It is a real directory that the user owns, directly in `TMPDIR` (compared with symlinks resolved).
    - Its name is `dev-loop-smoke.` or `dev-loop-identity.` plus six letters or digits.
  - The gate learns red work dirs only from its own check logs (`(work dir PATH)`). It records them in
    `gate-work-dirs.txt` in the project's state directory (the logs are overwritten per run). It keeps the
    newest recorded one of each suite.
  - Each suite names its work dir on its first line too. Thus a run that crashes, is killed or is stopped as
    stalled is recorded. A green run's removed dir drops out of the record.
  - Only the logs of stages that ran in this gate run (result `rc=*`, `stopped` or `stalled`) are read. A
    skipped stage's log is left over from an earlier run and could name an older dir after this run's.
  - A recorded dir in which something changed in the last 10 minutes is kept for a later run. Thus a straggler
    of a stopped stage that still writes there loses nothing. The check is `find -mmin`, on GNU and BSD find.
    `DEV_LOOP_WORK_DIR_SETTLE_MINUTES` sets the minutes, and 0 turns the check off.
  - Two gates of the same project at once share `train-<name>.log`, so one could record the other's live work
    dir. The settle window covers that in practice, since a live run keeps writing in its dir.
  - A green run that cannot remove its dir says `not removed`.
  - A relative path (#86) or a path with a `.` or `..` component is refused. The suites make a relative
    `TMPDIR` absolute before `mktemp`, with `CDPATH` cleared and `--`. They stop when `dl_make_work_dir` gives
    no absolute dir other than `/`. Its tests call the function directly, so no test runs a suite past that
    guard.
  - With `TMPDIR=/`, nothing is removed (the resolved parent of a dir in `/` is empty).
  - The dir is checked and removed by its resolved path (`cd -P`, `pwd -P`). Thus a symlink in or under
    `TMPDIR` cannot lead the removal out of it.
  - `doctor.sh` counts leftovers and names the thresholds (10% note, 2% MISSING) for space and inodes,
    whichever is lower. `df -i` columns are found by name (GNU `IFree`/`IUsed`, macOS `ifree`/`iused`). The
    inode part is left out where they are missing or zero.
- **Reason:** a glob over `TMPDIR` would delete the live work dir of a suite that another worktree runs at
  that moment. Dirs that the gate's own logs name belong to runs that have ended. The doctor counts the
  leftovers of earlier versions and does not delete them.
- **Alternatives:**
  - An EXIT trap in the suites (it would also remove a red run's evidence on an early `exit`).
  - To prune every `dev-loop-smoke.*` older than a day (it still guesses about other runs).
  - A `find -mtime` sweep in `cleanup.sh` (a second deletion path to test).

## 2026-11-08 — Permission changes and tag denies are owner steps (#73)

- **Decision:** a deny rule in the project's settings that blocks a tag, a release or a tag push is `MISSING`
  in `doctor.sh`, not a note.
  - Doctor finds it by matching each project deny rule (`dl_perm_match`) against these sample commands:
    - `git tag` (plain, `-a`, `-s`, `-m`) and `gh release create v1.2.3`;
    - the tag pushes `git push <remote> v1.2.3|refs/tags/v1.2.3|tag v1.2.3|--tags|--follow-tags`,
      `git push --tags [<remote>]` and `git push --follow-tags` (the README lists them).
  - `<remote>` is the configured remote and also `origin` when that differs.
  - A rule that also matches a loop command is left to the loop-command check. That check reads both files
    even without `.claude/settings.json`. Thus a broad deny such as `Bash(git push:*)` is reported exactly
    once.
  - `permissions.sh`'s dry run puts the owner's apply command at the end of its last line, with the plugin's
    absolute scripts path:
    `... (dry run). The owner applies them in the session with: ! <plugin>/scripts/permissions.sh --apply`.
- **Reason:** the stop condition is "release on the owner's go", an ask. A deny beats every ask, and the agent
  may not change its permissions. Thus the loop cannot make a release while the deny stands, which is a
  problem to fix, not a remark.
  - Sample commands reuse the existing matcher, so there is no new matching code.
  - The apply command stays on the summary line, so the dry run's last line still says "dry run".
- **Alternatives:**
  - A note (the release would still stall).
  - To compare the text of the deny rules with the template's ask rules. This misses `git tag:*` against
    `git tag *` and `git push origin v*`, which no ask rule names.
  - The apply command on a line of its own after the summary (two last lines to keep in step).

## 2026-11-09 — Ask rules that match the loop's own commands (#84)

- **Decision:** `doctor.sh` tests every ask rule with the deny check's matcher against the loop's sample
  commands and every command that the project configures.
  - It reads the ask rules of the project's `.claude/settings.json` and `.claude/settings.local.json` and of
    the user settings. The user settings are `<DEV_LOOP_CLAUDE_DIR>/settings.json`, as the marketplace check
    finds them. Only `permissions.ask` is read there.
  - The configured commands are `fast_check`, `checks`, `affected`, `gate_setup` and `format`, with `{file}`
    as `src/example` (or appended, as the format hook does).
  - Each matching rule is one note. It names the file, the rule, the first command that it stops and the fix.
  - A rule that starts with `*` and a word of at most four characters (letters, digits, `_`, `-`), such as
    `Bash(*go * -o*)`, is also said to match inside other words.
  - A rule that matches only `gate_setup`, `affected` or `format` has its own wording (#91). The gate and the
    format hook run these outside the Bash tool. Thus the rule stops only an agent that runs the command
    itself through the Bash tool.
- **Reason:** an ask stalls auto mode but blocks nothing, so it is a note, not a problem. Ask beats allow, so
  the fix is to make the rule narrower, and only the owner edits the settings.
  - The user's ask rules apply to every project and stall the loop the same way, so they are read too. The
    user's allow and deny lists stay unread, as before.
  - Short words are the ones that occur inside other words (`go` in `cargo`, `algo`).
- **Alternatives:**
  - MISSING (the loop still works with someone at the keyboard).
  - Only the project files (it misses a user rule that stalls every project).
  - To test ask rules against arbitrary words to prove that they match inside other words (it needs a word
    list, and is no clearer).

## 2026-11-09 — Repush keeps the notes' line endings (#82)

- **Decision:** `repush.sh` writes the Supersedes line (and the blank lines around it) with CRLF when any line
  of the notes ends in CR, else LF.
  - It keeps a missing final newline missing (a last line that ends in a bare CR or a NUL byte included).
  - Every original line keeps its own ending, the footer too.
  - A CR-only line counts as blank when the blank lines before the footer are trimmed to one.
- **Reason:** the issue asks that the body is otherwise unchanged. To keep the bytes is a few characters of
  awk, and a byte-compare test then states exactly what changes.
- **Alternatives:**
  - To normalise the notes to LF (it rewrites every line of a CRLF file).
  - To add a final newline (it changes a byte that the author wrote, harmless but not "unchanged").

## 2026-11-09 — Removing merged worktrees kept for their changes (#83)

- **Decision:** `cleanup.sh --apply --include worktrees` removes a worktree only when its branch is "merged"
  by the merge ledger or a merged PR at its tip. A loop branch that the base merely contains is not listed (a
  fresh branch with no commits yet, where an agent may be starting).
  - Settle rule: a worktree with any file whose mtime or ctime is within `DEV_LOOP_WORKTREE_SETTLE_MINUTES` is
    kept. The default is 10. 0 turns the check off, for tests, which cannot backdate a ctime.
  - These are also always kept, and listed with the reason for a person:
    - the main checkout and the gate worktree (real paths);
    - a locked worktree;
    - one with submodules (a gitlink in the index or a modules dir: their git dirs live in the worktree's git
      dir and go with it);
    - one with per-worktree refs (`refs/worktree/*`, `refs/bisect/*`);
    - one with another registered worktree inside;
    - one with a merge, rebase, cherry-pick, revert or sequence in progress (its state files, or unmerged
      index entries: the removal would drop the operation);
    - one with assume-unchanged or skip-worktree entries (their changes are invisible to the diff);
    - one with unrebuildable ignored files, or a path that `find` cannot read.
  - An independent repository (not a submodule) inside an ignored folder that counts as build output is
    deleted with the worktree, its commits included. `merge-train.sh` already does this for a clean worktree.
  - The issue's "unless named explicitly" is not built. `"factory": "dark"` never implies
    `--include worktrees`.
- **Archive:** the archive is `~/.dev-loop/<repo>/archive/worktrees-<time>/<branch>/`, next to the branch
  bundles (the setup skill's archive dir). Each worktree gets a new folder (`-2`, `-3` when two branch names
  map to one).
  - The patches come from `git diff-index` with explicit prefixes and no external diff, textconv or color,
    after an index refresh.
  - Not archived: ignored build output (rebuildable by definition), the worktree's HEAD reflog and its
    `config.worktree`.
  - The restore line starts from the recorded tip. The base holds it after a merge-commit merge, the run's
    bundle otherwise.
  - The branch is then reclassified as merged and goes through the existing bundle and conditional
    `update-ref` deletion.
- **Removal:** the worktree is compared with the archive (both patches and the untracked list), and moved
  aside to `<path>.removing-<pid>` with `git worktree move`. It is compared again, and only then removed. On a
  difference it is moved back and kept.
  - The settle check after the move leaves the worktree's own folder out (`find -mindepth 1`): the rename sets
    its ctime to now.
  - A new tool call by an agent fails on the missing path. But a process whose cwd is inside the worktree
    keeps writing into the moved folder by relative path, silently. Writes after the second comparison are
    removed with it. That window is not closed.
  - A move that fails with the moved folder in place is reported with both paths, and nothing is removed. The
    next dry run notes a registered worktree whose path is missing while its `.removing-*` folder exists
    (`git worktree repair`).
  - Sometimes a worktree is kept whole at its path after its archive was written. It changed while archived,
    or it changed after the move and was moved back, or it could not be moved. The run then removes that
    incomplete archive, so no archive folder piles up per run.
  - When the worktree is left off its path (a half-done move, a failed move back or a failed removal), the
    archive stays.
- **Reason:** the deleting direction must be conditional on a classification that cannot match new work. The
  explicit override would reintroduce the forced removal that the ask rules guard against.
- **Alternatives:**
  - To accept containment as merged (it deletes a fresh worktree's uncommitted work after the settle window).
  - A `--worktree <path>` override (a forced removal by another name).
  - To archive the ignored files or the submodules too (large, and a submodule's git dir is a repository of
    its own).

## 2026-11-08 — The git guard checks the parsed command (#71)

- **Decision:** the role guard's git check runs on every Bash call in a project with `.dev-loop.json`. The
  project is resolved like the scenario check: the cwd's main worktree, else `CLAUDE_PROJECT_DIR`. The check
  is off only with `"guard": false`. An object under `guard` keeps it on.
  - Options:
    - Long options resolve against an explicit list per subcommand. An exact listed name is itself. A `--no-`
      name is a negation (never dangerous). Any other name means every listed option that it is a prefix of.
      Thus an ambiguous prefix that may mean a dangerous option is refused (git would reject it anyway).
    - `-c` or `--config-env` before any git subcommand is refused, not only before `fetch` and `pull`. Config
      such as `alias.<x>=!<cmd>`, `core.pager` or `core.sshCommand` runs a command.
  - The shell grammar is best effort:
    - Wrappers are skipped with their own options and values. Reserved words at the head of a simple command
      are dropped.
    - `bash -lc` and `eval` and `env -S` strings and command substitutions (backticks, `$( )`) are checked.
      Comments and here-document bodies are not (they are text), except the substitutions of an unquoted body.
    - A here-document starts only at an unquoted `<<` outside quotes, comments and arithmetic (one scan that
      follows quotes across lines and `$( )` nesting). When in doubt, the lines stay commands. A body whose
      end word never comes is checked as commands (a false refusal is acceptable, a hidden command is not).
    - An ANSI-C string (`$'...'`, a backslash escapes the next character) becomes a plain single-quoted word
      before splitting.
  - Some commands cannot be split, because of an unbalanced quote. Bash would reject such a command. But a
    splitter that reads one quote differently from bash would otherwise see the rest as one long word.
    - It is refused when it names git once quotes, backslashes and line continuations are removed. This
      applies in the git check and in the identity and scenario checks (also for an `env -S` string).
    - A command without git falls back to whitespace words as before, since there is no git command for the
      check to miss.
  - Round 4:
    - The quote-aware scan removes a backslash-newline, outside single quotes and only when the backslash is
      not itself escaped.
    - `$'...'` is decoded as bash decodes it (`\xHH`, octal, `\u`, `\U`, `\cX`, the simple escapes; a NUL ends
      it). The fast path parses any command with `$'`.
    - Redirections before the command word are skipped (`>&`, `<&` and `>|` stay one word, a here-document
      delimiter is text).
    - A `#` right after `$(( ))` or `$( )` is part of a word, not a comment.
    - A backtick substitution is scanned as its own command.
  - Every unquoted word `git` (or a path to it) starts a git command wherever it stands in its simple command.
    The guard cannot always tell which word bash runs (a substitution or arithmetic before it, an unknown
    wrapper such as `watch`).
    - After `echo`, `printf`, `grep`, `rg`, `cat`, `ls`, `head`, `tail`, `wc`, `test`, `which`, `type`, `man`,
      `true`, `false` or `:`, the words are text.
    - The price is a false refusal of an unquoted mention such as `foo git push origin main`. Quoted text
      (commit messages, PR bodies) is one word and never counts.
  - A crash of the guard on a Bash call that names git refuses it (a hook that exits 1 lets the call run).
  - The differential test `tests/guard-diff.py` uses bash as the oracle:
    - It has a fixed corpus and 300 seeded random texts. Each is followed by `git push origin main` after a
      newline and after a space, and runs with a stub `git` on an otherwise empty PATH.
    - Every case runs in its own session with a 1 MB file-size limit and `TMPDIR` in the test's work dir. Its
      whole process group is killed when it ends.
    - The fragments contain no bare `(`, so no case can define a function that calls itself.
  - A Bash call whose text has no `git` once quotes and backslashes are removed is not parsed. In a project
    without scenarios or identities, it does not start git at all.
  - A push of `HEAD` from a directory whose branch cannot be read is refused (it may be the base). A push of a
    name that is a tag and not a branch is a tag push.
  - The template allows only `git rebase --continue`, `--abort` and `--skip`. The exact
    `git rebase <remote>/<base>` is a project rule in `permissions.sh`, since the template does not know the
    remote and base. A stacked branch's `git rebase --onto <remote>/<base> <old> <branch>` asks (it is rare
    and names three refs).
- **Reason:** the stop conditions are about meaning, and git's grammar (prefixes, bundles, quoting) is only
  visible after parsing. To fail closed on what may be dangerous costs nothing for the loop's own commands,
  which use exact options.
- **Alternatives:**
  - More text rules (they cannot cover prefixes and bundles).
  - To call git's own parser (`git rev-parse --parseopt` needs each command's option spec and runs nothing
    safer).
  - An allow rule for `git rebase --onto <remote>/<base> *` (a wildcard tail would allow any extra option past
    the allow list).
  - To refuse every command that cannot be split. A non-git syntax error has nothing that the git check could
    miss, and bash rejects it anyway.
  - To check `git` only in command position. This misses `` `` git push``, `$((1))x git push` and unknown
    wrappers, which the differential test found.
  - To refuse every unquoted mention of git, also after `echo` or `grep` (it refuses `grep -n git README.md`).


## 2026-11-09 — The git guard fails closed on anything that is not a plain command line (#71)

- **Decision:** five review rounds each found new ways to hide a git command in full shell syntax. After them,
  the git check stops trying to read all of bash.
  - A Bash call names git in two cases:
    - Its text has `git` in any case (so `GIT_*` names too) once quotes, backslashes, braces, commas and line
      continuations are removed and `$'...'` escapes decoded.
    - It has a glob that may match `git`.
  - Such a call passes only as a plain command line. A plain command line has only these parts:
    - literal words (quotes, backslashes, a leading `~`) joined by `&&`, `||`, `;`, `|` or newlines;
    - plain redirections;
    - here-documents whose body expands nothing (a quoted end word, or an unquoted one whose body has no `$`,
      backtick or backslash; the end line must come).
  - These are not plain, and are refused with "write it plainly":
    - `$` outside single quotes, backticks, `{ } ( )` outside quotes, a lone `&`, compound commands, an
      unbalanced quote;
    - programs that run a command string: `alias`, `eval`, `builtin`, `command`, `exec`, `source`, `.`,
      `trap`, `watch`, `script`, `flock`, `su`, `sudo`, `busybox`, `xargs`, `parallel`, a shell with an option
      or no script file, `env -S`, `find -exec`, `rg --pre`, `man -H/-P`, `gh alias`;
    - text that reads as a git command (`git` then a space) handed to a program that the guard does not know,
      as an argument, a here-document or down a pipe. Only git, gh and programs that never run their arguments
      may take it.
  - On plain lines the earlier option checks stay. These checks are added:
    - `push <remote> tag <name>`;
    - assignments and `export` of `GIT_*`, `PATH`, `HOME`, `CDPATH`, `XDG_CONFIG_HOME`, `BASH_ENV`, `ENV` and
      `LD_PRELOAD`;
    - `git config` other than a read (`--get*`, `--list`/`-l`, `get`, `list`);
    - `--exec-path=`, `submodule foreach`, `bisect run`, `filter-branch`;
    - `--git-dir`/`--work-tree` on a push or rebase, and more than 50 refspecs.
  - `cd`, `pushd`, `popd`, `env -C/--chdir` and `git -C` are followed.
    - A `cd` that may fail or be skipped (after `||`, before `;`, a newline or `||`) keeps the directory
      before it possible. Thus the push is checked in both.
    - A `cd` in a pipeline, `cd -` and a glob are refused.
  - Text checks run on every refspec before any subprocess. The checked-out branch and the local refs (one
    `git show-ref`) are read once per directory.
  - The guard is a tripwire, not the boundary. The remote's branch and tag protection is the real control. The
    README says so with the remaining limits (names built from pieces, scripts that the agent writes and runs,
    the user's shell aliases, the repository's own config).
  - `git branch -f <base>`, `git update-ref refs/heads/<base>` and `git reset --hard` on the base pass on
    purpose. They stay local, and a push of the base is refused.
  - The identity and scenario checks keep their own splitter (unchanged by this entry).
  - Round 6:
    - A Bash hook event that is not a JSON object (truncated, not UTF-8) is refused when its text, decoded
      with replacement characters, names git and the project has `.dev-loop.json`.
    - `sort` is not a text program (`--compress-program` runs one). The text programs' comment says that the
      file writers among them can still build a script that runs later.
  - Round 7:
    - A `tool_input` that is not an object is read as the command.
    - Any exception while the guard handles an event ends in a refusal when the raw text may name git and the
      project has `.dev-loop.json`. The test of the raw text cannot fail: it is a decoded substring check.
  - Without identities, scenarios or `factory`, `guard-role.sh` passes non-Bash events before Python. Thus
    these refusals apply to Bash events there.
  - This replaces the shell-grammar parts of the entry above. Here-document scanning, `$'...'` decoding,
    substitution expansion and `bash -c` unpacking no longer decide the git check.
- **Reason:** a blocklist over shell syntax leaks wherever the guard and bash read a construct differently,
  and every round found another one. To refuse what the guard cannot read closes the whole class.
  - The loop's own git commands are already plain. An agent told "write it plainly" can always do so.
  - The price is a false refusal of some harmless commands that name git, such as
    `git commit -m "$(cat <<'EOF' ...)"` (use `git commit -F - <<'EOF'`) and `command -v git` (use
    `which git`).
- **Alternatives:**
  - Another round of blocklist fixes (the pattern of five rounds says that it will leak again).
  - To allow the common `"$(cat <<'EOF' ... EOF)"` commit form as a special case. Bash 3.2 reads parentheses
    in such a body differently, so it would need its own rules.
  - To refuse every unknown program that gets any word with `git` in it. This refuses paths such as
    `~/git/project` and branch names like `fix/1-git-x`.
  - To check HEAD only in the directory after the last `cd`. This misses `cd x || git push` and
    `cd x; git push` when the `cd` fails.

## 2026-11-09 — Reading the remote's branch and tag protection (#88)

- **Decision:** `doctor.sh` reads the protection with plain `gh api` GETs.
  - It makes these reads:
    - `branches/<base>/protection` is the classic protection. The 404 "Branch not protected" counts as none.
    - `rules/branches/<base>?per_page=100` gives the rulesets that apply. Each rule's ruleset is read once for
      `current_user_can_bypass`.
    - `rulesets?per_page=100` is read, plus each active tag ruleset.
  - The base is protected when the two sources together give a pull request (`pull_request`, `update`, or
    classic `lock_branch`), no force push and no deletion.
    - Classic protection counts only with `enforce_admins` on.
    - A ruleset that the current login can bypass (`always` or `exempt`) does not count. `never` and
      `pull_requests_only` count (the latter still needs a PR).
    - A ruleset whose `current_user_can_bypass` is missing or has another value is not credited. A base rule
      that names no `ruleset_id` is not credited. Both make a remaining gap "could not be checked".
  - Release tags are protected when active tag rulesets together restrict `creation`, `update` and `deletion`.
    Only rulesets that the login cannot bypass count, and only those whose `refs/tags/` patterns (or `~ALL`)
    include and do not exclude `v1.0.0`.
  - An answer that is not the expected JSON array or object, or a gap with a source that could not be read, is
    "could not be checked", never "unprotected".
  - Each call runs under a portable watchdog (gh in the background, `sleep; kill`) after `DEV_LOOP_GH_TIMEOUT`
    seconds (default 10). The watchdog's own sleep is stopped with it. After one timeout no further call is
    made.
  - Only `github.repo` or a `github.com` remote is checked. Nothing is checked when `github.api_url` (one
    trailing `/` ignored) names another host.
- **Reason:** both protection mechanisms are in use. The rules endpoint is readable with read access, while
  classic protection needs admin.
  - In solo mode the agent runs as the owner's login, usually an admin. Thus an exemption for admins or for
    that login is no boundary.
  - To push a release tag is to create a tag. Thus a tag ruleset without the creation rule does not stop it.
  - A fixed tag is the simplest test of a glob. `timeout` is missing on stock macOS.
- **Alternatives:**
  - Only rulesets (it misses classic protection).
  - MISSING for an unprotected remote (the loop works without it; it is the owner's choice).
  - `--paginate` (concatenated pages need merging; 100 rulesets are plenty).
  - To query a GitHub Enterprise host (links and API differ; left to a later ticket).

## 2026-11-09 — Union merge for the append-only logs, off by default (#95)

- **Decision:** `merge.union_files` (literal paths from the repository root) is off by default (`[]`). A
  project lists its logs to turn it on.
  - The gate's stacking and the merge replay run their rebase with
    `git -c core.attributesFile=<temporary file> -c merge.dl-union.driver=...`.
  - The file holds `/<path> merge=dl-union` for each listed path, followed by the user's own global attributes
    file (`core.attributesFile`, else the XDG default). Thus the user's attributes still apply, and a driver
    that they set for a listed file wins.
  - The repository's `.gitattributes` and `info/attributes` rank above any `core.attributesFile` in git. Thus
    a driver that they set wins too.
  - The file is removed when the script exits.
- **Driver:** git calls a custom driver for every file that both sides changed, conflicting or not. So
  `scripts/union-merge.sh` first runs plain `git merge-file --diff-algorithm=histogram`.
  - When that is clean, its result is used, exactly as without the option. Git's own merge in a rebase,
    merge-ort, diffs with histogram. merge-file's default myers decides some merges the other way in both
    directions.
  - A change that both sides made the same way is kept once, but only when git merges the file without a
    conflict. The same change next to each side's own entry is a conflict and stops.
  - Only a merge with conflicts takes `git merge-file --diff3`. The diff3 style keeps each conflict hunk
    whole: git does not refine it the way it refines `merge=union` hunks.
  - Such a merge is resolved only when every conflict hunk's base part is empty (both sides only added lines).
    Each conflict hunk then becomes ours (in a rebase: the base), then theirs (the branch).
  - A hunk with a base part is a conflict (exit 1). There, a side changed or deleted existing lines: an
    amended entry next to a prepended one, a delete against a modify, overlapping edits. To keep both parts
    would bring back lines that one side removed, or keep an old and an amended line side by side.
  - Any failure of the driver (awk, merge-file, mktemp) is a conflict too, and the file is left unchanged.
    merge-file takes `--diff-algorithm` from git 2.43 on. An older git that refuses it stops the merge and
    does not fall back to myers (a different diff would break the "as without the option" promise).
  - An add/add (an empty base, both sides create the file with different content) is a conflict, as no
    existing entry anchors the order.
  - The marker scan must print `clean` with status 0, so an awk failure with any status stops.
  - The guarantee: the output of each kept hunk is its ours part, then its theirs part. Outside the hunks, the
    result is git's diff3 merge.
  - The line-count check of the first version is dropped. It stopped merges that git does cleanly (the same
    change to a line on both sides) and could still miss a fold.
  - Files with a line that starts with 32 of one marker character are a conflict (the driver could not tell
    the markers apart).
  - A CR before the line end is ignored when markers are matched, so CRLF files work. In a merge with
    conflicts, the result ends with a newline.
  - Entries with spaces, wildcards, a backslash or a leading `!` or `#` are skipped with a warning.
- **Reason:** CLAUDE.md requires every option to be off or backwards compatible by default. A default list
  would turn conflicts that stop the train today into merges in every existing project.
  - git's own `merge=union` uses zealous refinement and silently folds lines that two entries share
    (`- **Alternatives:** none.`, blank separators), so it is not used.
  - The merge replay uses the same driver, so the replayed tree still equals the gated one.
- **Alternatives:**
  - The issue's default list when the files exist (it changes behaviour without a key).
  - git's `merge=union` plus a line-count check afterwards. This stops on most decisions entries, which share
    lines, and on same-change merges that git does cleanly.
  - To write `.git/info/attributes` or a driver into the git config (it changes the repository's state).

## 2026-11-09 — Targeted commands: allowlisted runner forms, argv checked by the guard (#72)

- **Decision:** `targeted` entries must start with an accepted runner form from one table in
  `hooks/guard-role.py`.
  - The forms are `go test`, `go vet`, `gofmt`, `pytest`, `python -m pytest`, `python3 -m pytest`,
    `uv run pytest`, `npm`/`pnpm`/`yarn` `test` and `run <script>`, `cargo test`, `cargo fmt`,
    `make <target>`, `ruff check`/`format`, `uv run ruff check`/`format`. Each has a small safe-flag list (the
    README lists them).
  - `permissions.sh` asks the guard (`guard-role.py --targeted-check`) which entries are accepted, so the
    table has one home. It writes `Bash(<prefix> *)` (`Bash(<prefix>*)` after a trailing `/`). It writes no
    ask rules for runner options.
  - Without python3 no entry is written, since the guard is what makes the wildcard safe.
  - The guard checks every simple command whose argv starts with the form of an accepted entry, not only those
    that start with the configured prefix. The allow rule matches text, and the guard sees argv. The superset
    covers whatever Claude Code's matcher does with quotes.
  - Flags match only exactly as listed (abbreviations and bundles of unlisted letters are refused). `--` is
    refused.
  - Plain arguments may not start with `-`/`+`, hold `=`, blanks or control characters, or be unquoted globs.
    Paths must stay inside the worktree that the command runs in.
  - These are refused:
    - a variable before the runner, or `env`;
    - a runner under `xargs`/`command`/a shell;
    - a `cd` outside the worktree, or an output redirection outside it;
    - a line that names a runner and is not plain.
  - The project's exact `fast_check` and `checks` commands pass as written (they have exact rules).
  - The check runs with `"guard": false` too. A crash while checking refuses the call in a loop project.
  - Doctor notes wildcard allow rules for runners, interpreters and destructive git subcommands from sample
    commands (so `Bash`, `go:*` and `go *` are all found). It also notes any other wildcard after a runner's
    name, except the rules written for accepted entries.
  - Review round 2:
    - `make` takes one target (a second would run one that nobody listed). The word after `make` or `npm run`
      in an entry must be a plain name.
    - A word or flag value that starts with `@` is refused for every runner (pytest expands response files;
      the others gain nothing from it).
    - A line that runs a targeted runner may not also `export`, `declare`, `typeset`, `readonly`, `local`,
      `set -a`/`-o allexport` or make a bare assignment.
    - The exact configured commands get the directory and redirection checks.
    - The config is read from `DEV_LOOP_CONFIG` or the project directory first. Thus a project without
      `targeted` starts no git process. A project whose config holds `"targeted"` but does not parse checks
      every form.
  - Review round 3:
    - In a line that runs a targeted runner, every program that runs a command or changes the shell indirectly
      is refused, whatever its arguments (the guard's RUNNERS: `builtin`, `command`, `eval`, `exec`, `source`,
      `.`, ...).
    - `read`, `mapfile`/`readarray`, `getopts`, `let`, `hash` and `printf -v` count as variable setters.
    - `--` stays refused except for a small test-harness list after `cargo test --` (plain filter words too)
      and `go test -args` (`-test.v`, `-test.run`, `-test.count`, no plain words).
    - A flag that takes a value must get one.
  - Review round 4:
    - A flag value given as its own word may not start with `-` or `+`, for every runner. Pytest scans every
      argument for `-p` before its parser, and cargo may read the word as its own option. An attached value
      (`-k=-slow`, `-kEXPR`) may.
    - `go test` and `go vet` packages must be relative paths (`.`, `..`, `./x`, `../x`), not import paths.
      Import paths may run the standard library's or a dependency's tests outside the worktree.
    - `--test-threads` after `cargo test --` takes a count from 1 to 256.
    - The README states that only the same line is checked because each Bash call starts in a fresh shell. It
      also states that variables from the user's profile reach the runners (a limit like the config files).
- **Reason:** review round 1 showed that ask rules over the command text cannot protect a runner wildcard.
  Abbreviations, quoting, tabs and options that no list names get through, as in #71.
  - An allowlist checked on the parsed argv closes the class. Small explicit lists keep it reviewable.
  - To check the whole runner form refuses some commands that the allow rule would not have matched (they
    would have asked). That is the safe direction, and the refusal says to ask the owner.
- **Alternatives:**
  - The round-1 design (allow rule plus ask rules for known dangerous options; it leaks).
  - To check only commands that start with the configured prefix (it depends on how Claude Code matches quoted
    text).
  - A separate data file for the table, read by bash and Python (two parsers of one format).
  - To honour `"guard": false` for this check (it would leave the written wildcards unguarded).

## 2026-11-09 — The guard fails closed on any exception, an interrupt before any input included (#96)

- **Decision:** `hooks/guard-role.py` reads stdin inside its `try`, chunk by chunk. Thus an error while
  reading keeps what was read. The handler passes `SystemExit` through and catches every other
  `BaseException`.
  - In a project with `.dev-loop.json`, it refuses in two cases:
    - The text read so far names git (the existing raw test) or the program of a targeted runner form. These
      are the default forms, whether or not the project configures `targeted`.
    - Nothing was read yet. There is nothing to inspect, so the guard cannot tell that the call is harmless.
  - Stdin that cannot be read at all (closed, `<&-`) is such an exception. Thus a loop project refuses it too
    (it used to exit 1).
  - A failure of that text test counts as naming them.
  - Without `.dev-loop.json`, or for text that names neither, the exception is re-raised as before (a
    `KeyboardInterrupt` ends the process by SIGINT, which does not block the call).
  - The smoke cases send SIGINT to the guard while it waits on a stdin pipe held open. Thus production code
    has no test switch.
- **Reason:** the guard promises to fail closed. An interrupt or another `BaseException` used to end with a
  code that let the call run. To refuse on empty input only after an exception changes nothing for normal
  calls.
- **Alternatives:**
  - To let an interrupt before any input pass (nothing to check, but the call that it belongs to is
    unchecked).
  - To refuse every exception in a loop project whatever the text (it blocks calls that the guard would never
    refuse).
  - An environment switch that raises inside the guard (a test hook in production code).

## 2026-11-09 — Targeted refusal hints name the flag letter of a bundle (#105)

- **Decision:** for a bundled short flag (`-vk`), the refusal keeps the word as typed and names the flag whose
  value is wrong: `-vk -p: ... (attach it, -k=...)` and `-vk needs a value for -k`. A single flag keeps the
  old texts.
  - A go package word that starts with `-` or `+` is checked as an option first
    (`+x is not on the safe list`), before the import-path hint.
- **Reason:** `-vk=...` is not a spelling that pytest reads as `-k=...`. `write ./+x` suggests a fix for a
  word that was never meant as a package. The checks and their results stay the same.
- **Alternatives:** to name only the flag letter (`-k -p: ...`), which hides the word that the agent wrote.

## 2026-11-09 — This repository merges its own logs with the union driver

- **Decision:** `.dev-loop.json` here sets `merge.union_files` to `CHANGELOG.md` and `docs/DECISIONS.md`
  (released in 0.9.0, #95), on the user's OK.
- **Reason:** almost every branch appends to both files at the same spot, and each such pair cost a
  rebase-only review round.
- **Alternatives:** to keep it off and rebase by hand (the cost that this removes).

## 2026-11-22 — The engineering standard: severity by likelihood x impact, one polish backlog (#112)

- **Decision:** the standard goes verbatim into `templates/CLAUDE.md` as its own `## Engineering standard`
  section, before the engineering rules. The agent briefs and the `dev-loop` skill carry the parts that each
  one acts on.
  - The reviewer keeps its blocking rules as MUST-FIX, each with a one-line failure scenario. The blocking
    rules are:
    - secrets and safety, and data;
    - the deeper safety checklist;
    - false docs and cards;
    - a reason for a gate rule change that says nothing;
    - loosened rules without the user's OK.
  - On the deeper checklist's paths, an unlikely failure is still MUST-FIX, because the impact is high.
  - The reviewer's output is three lists (MUST-FIX, SHOULD-FIX, NIT). It gives `VERDICT: CHANGES REQUIRED`
    only when MUST-FIX is not empty.
  - The polish backlog is one issue per ticket. The orchestrator opens it after the APPROVE, with the title
    `Polish backlog: <ticket title> (#<n>)`.
  - The reviewer prompt marks a polish-backlog ticket. Its review opens no further backlog issue (its
    remaining items are listed in the PR notes and dropped).
  - Setup adds the standard to an existing `CLAUDE.md` as a missing section. Projects set up earlier merge it
    by hand (the CHANGELOG says how).
  - No test greps the briefs for the new wording, as the ticket asks. This repository's own `CLAUDE.md` adopts
    the standard in a separate ticket.
- **Reason:** observed runs showed what the old wording caused ("strict", "is a must fix", "every acceptance
  criterion into at least one named test"). It caused source-shape tests, grep criteria pinned as tests,
  recursive polish tickets, and late blocking findings that the reviewer itself rated unlikely. A title prefix
  needs no label to exist in the project.
- **Alternatives:**
  - A `polish` label (it fails where the label does not exist).
  - To drop the blocking rules in favour of the generic severity rule. The gate's own rules and safety would
    then depend on a likelihood guess.
  - To rewrite an existing `CLAUDE.md` on plugin update (the plugin never edits a project's own rules).

## 2026-11-22 — Durable schedule: classes by date, no clock arithmetic (#111)

- **Decision:** `schedule.sh check` reads "now" as `TZ=<schedule.timezone> date '+%Y-%m-%d %H:%M'` and
  compares the zero-padded `YYYY-MM-DD HH:MM` fields as text.
  - An item has one of these classes, else it is not shown:
    - `OVERDUE` when its day is before today;
    - `DUE` when it is today at or before now;
    - `UPCOMING` when it is later within `schedule.days` (default 7; the horizon date comes from a day-number
      calculation in awk).
  - A done item stays in the file as `- [x] ...`.
  - A line that starts with `- ` and does not parse is ignored. It is named on stderr and by `doctor.sh`.
  - `DEV_LOOP_NOW` replaces the clock for tests.
- **Reason:** no `date -d` or epoch conversion of a zone's clock time is portable between GNU and BSD date.
  Text comparison in one zone is exact and works on both. The done items that stay are the record of what ran.
- **Alternatives:**
  - A grace period in minutes before "overdue" (it needs clock arithmetic).
  - To delete done lines (it loses the record).
  - A JSON file (not hand-editable at a glance).

## 2026-11-22 — Schedule on only with the "schedule" key; status.sh adds its field only then (#111)

- **Decision:** the SessionStart hook, `status.sh` and `doctor.sh` read the schedule only when
  `.dev-loop.json` has a `schedule` object (or `true`). `schedule.sh` and `paths.sh schedule` work either way.
  - Without the key, the hook prints nothing and `status.sh --json` has no `schedule` field (not `null`). Thus
    its object is exactly as before.
  - `schedule.sh` joins the plugin scripts that get an allow rule (`permissions.sh`). Thus an existing
    project's doctor notes one missing loop rule until the owner re-applies the rules.
- **Reason:** every option is off by default, and a project without it behaves as before.
- **Alternatives:** a `"schedule": null` field always (it changes the object for every project).

## 2026-11-22 — Named windows and the user-timer safety net left for later (#111)

- **Decision:** the optional proposal items are not built here. The window tag is stored and shown, not
  checked. The items are:
  - named windows in `.dev-loop.json` (`check` gives a warning when an item tagged with a window falls outside
    it);
  - a documented systemd/launchd user timer that runs a daily overdue check and opens a `scheduled-due` issue.
- **Reason:** the ticket marks both optional. The schedule, the hook, status and doctor cover the acceptance
  list. Each optional item is a separate change with its own tests.
- **Alternatives:** to build both now (a larger branch, a timer that writes to GitHub outside a session).

## 2026-11-22 — Schedule windows: day list and hours, end exclusive, warnings only (#114)

- **Decision:** a window in `schedule.windows` is `<days> <HH:MM>-<HH:MM>` in `schedule.timezone`.
  - The days are `daily` or a comma list of `Mon`..`Sun` and ranges (a range may wrap, `Fri-Mon`).
  - The start is inclusive. The end is exclusive (`24:00` allowed).
  - An end before the start runs past midnight into the next day (the part after midnight belongs to the
    listed day before it). A start equal to the end is malformed.
  - The weekday comes from the same awk day-number code as the horizon, not `date`.
  - A time outside its window, or a malformed window, is a warning (add still adds the item; check prints it
    under the item).
  - An unknown tag is only a `doctor.sh` note. Without `schedule.windows`, nothing is checked.
- **Reason:** one range per window covers business hours and night runs. An exclusive end makes "09:30-16:00"
  mean what a market or office means by it. Warnings, not refusals, keep `add` usable for a deliberate
  exception. Awk arithmetic is portable to BSD and GNU.
- **Alternatives:**
  - Several hour ranges per window (more grammar for no current need).
  - To refuse items outside the window (it blocks exceptions).
  - `date -d` for the weekday (GNU only).

## 2026-11-22 — Overdue safety net in schedule.sh: check --overdue --issue edits one issue (#114)

- **Decision:** the timer's step is `schedule.sh check --overdue --issue`, not a separate script.
  - With overdue items, it looks up the open issue labelled `scheduled-due` (`gh issue list --label`) and
    replaces its body with the current list (`gh issue edit --body-file`).
  - With overdue items and no such open issue, it runs `gh label create scheduled-due` (a failure, such as the
    label existing, is ignored) and then `gh issue create --label scheduled-due`.
  - With nothing overdue, it calls no `gh` at all. An open issue is left for the session that does the work to
    close.
  - `gh` runs through `as-role.sh orchestrator`.
  - The exit status is 1 while anything is overdue and filed. It is 2 when `gh` fails (the reason on stderr).
    Thus a timer that keeps `SuccessExitStatus=1` still fails visibly on an expired token.
  - The issue names the schedule file under `~`, not the home path.
  - The timer itself is README text for a systemd user unit and a launchd agent. No code installs it.
- **Reason:** one command shares the parser, the clock and the time zone with `check`. An edit of the body
  keeps one current list instead of a daily comment. The label is created on demand, so this works in a
  repository that never had it. No call to GitHub when nothing is overdue keeps the timer silent on good days.
- **Alternatives:**
  - A comment per run (a daily notification while items wait).
  - To close the issue automatically when nothing is overdue (it closes it before anyone confirmed the work).
  - A separate script (a second copy of the option handling).
  - To install the timer from setup (it changes the owner's machine).

## 2026-11-22 — Which smoke checks guard behaviour (#113)

- **Decision:** a check stays when it runs a script, hook or helper and checks its output, exit status or the
  files and repositories that it changes.
  - A check goes in these cases:
    - It greps a skill, an agent brief, `README.md`, `CHANGELOG.md`, `docs/DECISIONS.md` or a template's
      prose, or a script's source.
    - `claude plugin validate --strict` already covers it (an agent file exists with its name).
  - Text that a program reads is tested by running that program:
    - the `templates/settings.json` rules through `dl_perm_match`;
    - the `templates/dev-loop.json` blocks through doctor and the checks;
    - `templates/DECISIONS.md` through `docs-archive.sh journal`.
  - These are kept as text checks, because they guard a safety property that no run can show:
    - The coding-agent briefs and prompt templates never name the scenario store.
    - The dev-loop skill lists sealed scenarios on an issue only as a count.
    - No skill or brief tells anyone to force-push.
    - Each agent's `tools:` line grants exactly its expected tools (one table in section 15: the read-only
      agents never Write or Edit, the scenario writer keeps them).
    - Section 27b checks that both suites keep their work-dir guard before it runs them nested.
  - Checks of a deletion's dangerous direction are behaviour checks, not exceptions, and all stay.
  - Section 18 (docs maintenance) held only text checks and is gone. Its id is not reused.
  - `tests/identity.sh` had no source-shape checks and is unchanged. Section 34 and after (written to the
    standard) were left alone.
- **Reason:** such a check cannot fail for a real bug, and it breaks on wording changes and releases. The
  reviewer verifies documented text once, at review (#112).
- **Alternatives:**
  - To rewrite each text check as a behaviour check of the command that it documents. Most document agent
    steps that no script runs, so there is nothing to execute.
  - To keep them as a separate docs lint (still form, not behaviour).

## 2026-11-22 — Union merge keeps a heading both sides added once (#117)

- **Decision:** `scripts/union-merge.sh` gets a rule for one kind of conflict hunk. Its base part is empty,
  and its ours and theirs parts begin with the same line. That line starts with `#` (a Markdown heading; a CR
  before the line end is ignored in the comparison).
  - Such a hunk is written in this order:
    1. the heading once (ours' copy);
    2. ours' blank lines right after it;
    3. ours' entries (ours' part without those leading and its trailing blank lines);
    4. theirs' entries (theirs' part without the heading and its leading and trailing blank lines);
    5. the longer of the two trailing blank runs (ours' on a tie).
  - One blank line separates theirs' entries from ours' entries, unless theirs' first entry line is a list
    item (`-`, `*`, `+` or `1.`/`1)`).
  - Only the repeated heading and blank lines at the edges of the parts are dropped. No non-blank line of
    either side is dropped, other than that heading.
  - Parts that begin with different lines, or with the same line that is no heading, are kept whole as before
    (#95).
  - A hunk with no end marker is now a conflict (exit 1), since its buffered lines would otherwise be lost.
- **Reason:** after a release, both branches add `## Unreleased` and an entry at the same spot. To keep both
  hunks whole gave two headings on main (lines 5 and 41 before this branch merged them).
  - A list item continues the list of ours' entries, as changelog entries are written here. Other entries
    (paragraphs, sub-headings) need the blank line to stay separate blocks.
  - The trailing run keeps the separator to what follows in the base.
- **Alternatives:**
  - To fold any shared first line. This would merge two entries that happen to start alike, such as
    `- **Decision:**`, and drop a line.
  - A full LCS refinement inside the hunk (what `merge=union` does, and the reason it was rejected in #95).
  - Always one blank line between the entries (a loose list in every changelog).
  - To leave it to the release step to merge the headings. Main stays broken in between, and later branches
    pick one of the two.

## 2026-12-21 — One branch for the README tickets, reference pages under docs/ (#122 to #128, #130)

- **Decision:** the tickets #122 to #128 and #130 are done in one branch. The README keeps the overview. The
  reference moves to `docs/configuration.md`, `docs/gate-and-merge.md`, `docs/permissions.md`,
  `docs/identities.md`, `docs/scenarios.md`, `docs/architecture.md`, `docs/current-state-docs.md`,
  `docs/schedule.md`, `docs/branch-lifecycle.md` and `docs/status.md`. The README keeps a short section for
  each heading that a skill, script or hook names. `<plugin>` is the one placeholder for the installed
  plugin's folder in commands for a terminal. No check compares the Components table with the folders.
- **Reason:** all eight tickets rewrite the same text, so separate branches would conflict. The short sections
  keep the references valid without a change to the skills and scripts. A test that reads the README is
  against the engineering standard (#113).
- **Alternatives:** one branch for each ticket (each merge would cause a rebase of the others); change the
  references in the skills to the new pages (other tickets own those files); an optional `make check` test for
  the table (#126).

## 2026-12-21 — A stacked branch replays only its own commits; a double entry stops the train (#152)

- **Decision:** with `merge.union_files`, the gate leaves out a commit only when it is reachable from the head of
  an earlier branch of the same train (`scripts/lib/stack.sh`).
  - All other commits replay, as before.
  - A double entry stops the train. The merge driver stops when the base already has the full block that the
    branch adds. After each replay, the gate also counts the entries in each listed file, below the same headings.
    It does not find an entry that the base changed or moved below a different heading.
  - The gate prints the commits that it leaves out, and a note for a branch that replays no commits.
- **Reason:** the commits that the gate leaves out are in the stack, so no change can be lost. A stop costs one
  rebase, but a lost change can merge with a green gate. The gated commits already contain the result, so the
  replay of the merge needs no change.
- **Alternatives:**
  - To leave out also the commits of merged branches (from the merge ledger) and of the old versions of `-vN`
    branches (from their notes). The first version did this, and the review found lost changes:
    - The base can lose the changes of a merged branch in a revert. The check of the files gave a wrong answer
      for one equal line, for a reverted deletion and for `merge.method: rebase`.
    - A `-vN` branch can drop a commit that the upper branch still needs.
  - To remove equal entries in the merge driver. It can join two different entries.
  - To compare patch ids. They change when the lines around the change are different.
  - The same rule without `merge.union_files`. This changes behaviour that the ticket does not ask to change.

## 2026-12-21 — One rule for each contradiction in the skills and briefs (#139)

- **Decision:** each item now has one rule in the skills, the briefs and the docs.
  - **Hook entries:** in a migration, the owner deletes the duplicate `hooks` entries in
    `.claude/settings.json`. The agent shows the entries, waits, and then deletes the unused hook scripts.
  - **Tickets:** when `docs` has at least one aspect, the orchestrator creates only the next part of the
    tickets (section 1a). Otherwise, it creates all the tickets of the spec at the start. `docs.prd` only
    names the intent. Without it, the intent is the spec that `CLAUDE.md` names.
  - **Scenarios:** the issue lists the id and title of each new or changed scenario that is not sealed, as
    #33 decided. It never gets a result.
  - **Red scenarios:** the feedback is only the `missing` text. It never says which scenario is red. For text
    meant for implementers, this replaces "they carry only ids, scores and `missing` lines" of the #32 entry.
    The stage still prints those lines.
  - **Closed branches:** `cleanup.sh --include closed` needs the user's OK. With `factory: dark`, a plain
    `--apply` deletes them without a question.
  - **Before dark mode, and in a migration:** the agent shows the user the closed and stale lists. If the user
    wants to keep one of these branches, the project stays `collaborative` until the user has sorted them.
  - **Gate rules:** a change that loosens a gate rule needs the user's OK in collaborative mode.
  - **Scenario judge:** it never changes the project or real data. It can change data only in the system under
    test and its fakes, through their interfaces and controls, for the preconditions and the steps.
  - The user confirmed two of these on 2026-12-21: the scenario titles on the issue, and that `dark` continues
    without a question when a change loosens a gate rule. #154 will add a `grey` mode that asks, and a report of
    the critical decisions in `dark` mode.
- **Reason:** most of these rules are what the scripts or the reference docs already say.
  - An agent may not change its own permissions.
  - `dl_docs_on` counts empty `aspects` as docs off.
  - `cleanup.sh` includes closed and stale branches in a dark factory.
  - A judge cannot set up a precondition without a change to data.
- **Alternatives:**
  - Only a count of scenarios on the issue. The user then cannot find what to review.
  - The user's OK for a looser gate rule also in dark mode. This is stricter, but `docs/gate-and-merge.md`
    ("The `## Config` reason") and the reviewer criterion of #22 limit it to collaborative mode.
  - All tickets at the start also with an aspect (against the slice loop).

## 2026-12-21 — Grey mode, and one file for the critical decisions (#154)

- **Decision:**
  - **Modes:** `dl_factory` returns `dark`, `grey` or `collaborative`. Any other value counts as
    `collaborative`, the careful mode. Two helpers next to it give the two differences: `dl_factory_scenarios`
    (grey and dark) and `dl_factory_decides` (only dark). The scripts ask these helpers, and do not look for
    `dark` themselves. `hooks/guard-role.py` has its own copy of the scenario rule, as
    before.
  - **The list** of critical decisions is only in the `dev-loop` skill, section 8b. The orchestrator always has
    that text. Other texts link to it.
  - **The store** is one file, `decisions.jsonl`, that only grows. "Reported" and "answered" are new lines, not
    edits. Thus a reader never sees half a change, and `reported` marks only the ids that it gets. Writers take a
    short lock: a file that bash creates with `set -C` (noclobber), with the pid of the writer. A waiter removes
    it only when that process is gone. After a dead writer, two waiters can do this at the same moment, and the
    second can remove a new lock. We accept this risk: it needs a crash first.
  - **The gate in `dark`** records each branch that changes `.dev-loop.json`, `architecture` included, and only
    when the train is green. A red train cannot merge, so nothing was decided. The gate cannot judge if a rule
    becomes weaker, so it records each change. The key is the branch (without `-vN`) and the content of its
    `.dev-loop.json`, so another run records nothing new.
  - **The gate in `grey`** records nothing. The orchestrator asks the user before, and the `code-reviewer`
    blocks a looser rule until the notes have the user's OK, as in `collaborative`. A record would report the
    user's own decision back to the user.
  - **The first `.dev-loop.json`** on a base is not recorded: the user reviews the setup.
  - **The report** shows the entries first, then marks them, then gives them again in full in the last message. A
    message cannot run a command after it ends, and a run without a user shows only its last message.
  - **The SessionStart hook** reads `source`. Only `startup`, `resume` and `clear` ask the session to show the
    entries. After `compact`, or with an unknown source, they are only context.
  - **Only the report at the stop marks entries.** The start of a session marks nothing, because nobody may be at
    the screen. The user can see an entry two times, but never misses one.
  - **Keys:** a question that can come again has a stable key. `ask` refuses the same key, also after the answer.
    Decisions and questions have separate keys, so an old question never hides a decision.
  - **Looser architecture rules** need the user's OK in `grey`, a card header included. The same applies to a
    weaker check outside `.dev-loop.json`. The `code-reviewer` checks
    this, not the gate. In `collaborative`, a reason stays sufficient, as before. In `dark`, the orchestrator records
    them from the notes, because the gate records only `.dev-loop.json`. It does so before the gate: after a red
    train, the report only contains too much.
  - **An answer** goes on the ticket before `decisions.sh answer`. The store shows only open questions.
  - **`status.sh`** prints the numbers in grey and dark mode, or when one is not 0. Without `factory`, its output
    does not change.
- **Reason:** the user decided the three modes in the issue. The dangerous errors are a lost decision and a mode
  that decides without the user by mistake. Each choice above fails in the direction that shows more or asks more.
- **Alternatives:**
  - One write of `dd` for each entry, without a lock. The `dd` of some systems cuts a file that is open for
    append, and a test with eight writers lost entries.
  - A lock directory, as in the fallback of `heavy.sh`. The `mkdir` of some systems (uutils coreutils) can succeed
    for two processes at once, and the same test showed it.
  - One file for each entry. It needs no lock, but it is harder to read and to back up.
  - A Stop hook that refuses to stop while a decision is not reported. The hook runs at the end of each turn,
    also when the loop only waits for an agent.
  - `cleanup.sh` records its own deletions in `dark`. The issue asks this only of the gate. The orchestrator
    records them.

## 2026-12-21 — A merge commit with a change of its own stops the train (#159)

- **Decision:** before the replay of a branch, the gate makes each merge commit of the branch again from its
  parents (`scripts/lib/stack.sh`). The train stops with exit 3 when git finds a conflict or the tree is different.
  - The gate does not look at merge commits that are on the base: the base already has their changes.
  - It is a real merge without a commit, in a temporary worktree that the gate makes and removes. The gate makes it
    only when there is a merge commit to check, one time for each run. When git cannot do the merge for a reason
    other than a conflict, the gate ends with exit 2 and the error of git.
  - `merge-train.sh` records the full hash of each merge commit that it makes, before the push. The gate accepts
    exactly these commits: their tree is a gated tree, but a plain merge does not always give it (a stacked branch,
    or a log of `merge.union_files`). On a different machine, such a commit can stop the train.
  - The train also stops when a later commit removed the change again.
  - The merge step has no such check. It replays the gated commits, which contain no merge commit.
- **Reason:** a false stop costs one rebase, but a lost change can merge with a green gate. For a branch without a
  merge commit, the gate runs only one more `git rev-list`.
- **Alternatives:**
  - `git merge-tree --write-tree`, which does not touch the worktree. It needs git 2.38, and the plugin supports
    git 2.31.
  - The merge in the gate worktree. It needs `git reset --hard`, and that worktree can hold work of a person that is
    not committed: an edit by hand, or `gate_worktree` names a worktree of a person. Checks of the path do not find
    all of these cases.
  - To know the commits of `merge-train.sh` by their subject. A person can write the same subject.
  - The merge with the driver of `merge.union_files`, in both orders of the parents. It accepts most merge commits
    of `merge-train.sh`, but not those of a stacked branch, and no person merges with this driver.
  - `git diff-tree --cc`. It does not show a merge with `-s ours`, so it hides a loss.
  - To compare the replayed branch with a merge of the full branch into the stack. The two can be equal when the
    merge commit removed a change of a lower branch, so this also hides a loss.

## 2026-12-21 — Without `flock`, the slot lock is a file that bash creates (#163)

- **Decision:** the lock of a slot is the file `slot<n>.d/pid`. `heavy.sh` creates it with `set -C` (noclobber).
  - The file contains only the process number of the owner. The directory stays, but it is not the lock.
  - A process removes a dead lock only when it has the second lock `pid.stale`. It reads the owner again first.
    If it stops at that point, the next process releases `pid.stale` in the same way.
  - If it stops at that point and a new process gets its number, the slot stays busy until that process ends.
    `pid.stale` has no maximum age: a process that slept could then remove the new lock of another process.
  - An empty file is a dead lock after one minute. The owner stopped before it wrote its number.
  - When `heavy.sh` cannot create or write a lock file (for example on a full disk), it stops with an error.
  - Each try for a slot looks for a dead lock, not only the start of `heavy.sh`.
  - `heavy.sh` releases a lock only when the file contains its own process number.
- **Reason:** for a new file, bash uses `O_EXCL`, also in version 3.2. The system then lets one process create it.
  - On a machine with uutils coreutils 0.10.0, 8 processes tried to create one new name in 200 rounds. `mkdir`
    had more than one winner in 123 rounds, `set -C` and `ln` in none.
  - Earlier versions of the plugin can run at the same time. They respect the directory, and they remove a lock
    when `pid` contains more than a number.
  - A small risk stays with an earlier version, in the short time before an owner writes its number:
    - If the earlier version made the directory only, a new version can take the slot too.
    - If the new version made an empty file, an earlier version that starts removes the directory.
  - All users of a lock directory must share one process number space. Two containers without `flock` must not
    use the same lock directory, because each sees the owner in the other as dead. This was also true before.
- **Alternatives:**
  - `ln` of a unique file. It is also a program that each system supplies, and it needs one more file for each
    process.
  - To move the dead lock away with `mv`. It can move the new lock of another process.
  - `flock` through Python or Perl. A system can have neither.

## 2026-12-21 — Escapes in the guard's reader, and an ask rule for fetch refspecs (#153, #135)

- **Decision:**
  - The guard refuses a command with a `$'` and, after it, an escape for a zero byte. It also refuses a `$'`
    together with a `\x`, `\u` or `\U` without a digit. Bash can end such a string early, so it can hide the name
    git. Quotes and nesting do not count in the text that the first shell reads. The refusal names this reason.
  - A here-document of a git command also counts as text for the next program in a pipe.
  - Two cases pass: the full word `$'\0'` between separators, and the text of a quoted here-document that no shell
    or unknown program reads.
  - With `"guard": false`, the rule applies to the identity and scenario checks, without the here-document case.
  - To find the name git, the guard also removes the `$` before a quote.
  - A command that names git and contains a NUL character is refused as not plain.
  - A fetch with a colon in its arguments asks, with the template rule `Bash(git fetch *:**)`. The guard does
    not refuse it. The rule ends in `:**`, because Claude Code reads `:*` at the end as ` *`.
  - The guard refuses `--output` also for `git blame` and `git range-diff`, because the template allows both
    commands and both write the file.
- **Reason:** the `ValueError` came from an escape without a digit. To read `\x{67}` as plain text would
  remove the error and hide a git command. Two versions that decoded such strings missed nested ones. A refusal
  costs one rewritten command, and a miss costs a push. A fetch into a local branch changes only this machine, and the guard
  permits such changes. The owner also needs this command to restore a branch from a bundle, so a question is
  correct.
- **Alternatives:**
  - To cut each string at its zero byte, as bash does. This must follow all quotes and nesting.
  - A guard check that refuses such a fetch. The owner could then not approve the restore command.
  - The rule `Bash(*git*fetch*:**)`, at any position. It also asks for a commit message that contains "fetch"
    and a colon.
  - An ask rule for `--output`. The guard already refuses the option, also when it is abbreviated.

## 2026-12-21 — The PRD changes before the tickets (#140)

- **Decision:**
  - The full rule is only in the `dev-loop` skill, section 1c. Other texts link to it. It applies when `docs.prd`
    names a file, also without a docs aspect.
  - A PRD change goes in the first commit of a ticket's branch only when one ticket builds it, the PRD needs no
    new section, and no other open ticket or branch needs the text. Otherwise, it gets its own `docs/` branch.
  - The ticket holds the exact old and new text and the user's reason under `## PRD change`, with the user's OK in
    `collaborative` and `grey`. The implementer and the reviewer do not see the chat, so they work from the ticket.
  - A ticket that removes a feature has `PRD: <section> (dropped)`. `PRD: none` would hide the removal from the
    reviewer.
  - A new requirement for an archived section gets a new section in the live PRD. The archive does not change.
  - The `doc-auditor` puts PRD findings in its report and opens no tickets for them.
  - `doctor.sh` does not check for a missing `PRD:` line.
  - The scenarios of a drop that no ticket builds are switched off with the name `<name>.md.off`. The scripts read
    only `*.md`, so no script changes. `required: false` is not sufficient: the score of such a scenario stays in the
    mean, and a score of 0 can make each train red.
- **Reason:**
  - The user owns the intent. A ticket for a PRD finding could make an implementer write a requirement that nobody
    gave, most of all in `dark`.
  - A script cannot know which tickets are features, because projects have no common label or title for them. The
    orchestrator adds the line before the work starts, the reviewer blocks a feature without it, and the auditor
    finds the rest.
- **Alternatives:**
  - Always a separate `docs/` branch. This costs one more review and gate for each small change.
  - Always the ticket's branch. Other tickets then cannot see the text before that branch merges.
  - A `doctor.sh` note for each open ticket without a `PRD:` line. It gives a note for each ticket from before this
    rule, and it cannot find a wrong section name.

## 2026-12-21 — Quality tools (#160): a page, not scripts

- **Decision:**
  - The tools are in one page, `docs/quality-tools.md`. The scripts know no tool. The page ships with the plugin,
    so the skills read it from there.
  - `setup` asks about the linter and the tools in its one question round. It records the choice in
    `docs/DECISIONS.md` of the project, also the declined tools. Thus it does not ask again.
  - The note for a missing `fast_check` is a plain `note` line of `doctor.sh`. It does not check if the command
    is really a linter.
  - The page has only commands that the documentation or the source of the tool confirms. It says that the
    defaults of ruff became larger in 0.16.0, so `B` is a smaller step than before.
  - The gate command for `deadcode` tests the output, because the tool exits with 0 when it finds dead code.
  - The churn command removes empty lines. Without this, the first line of the result is the count of the empty
    lines between the commits.
  - The first baseline of a new tool is part of the user's choice. Only a later addition is a critical decision.
- **Reason:** the plugin works with any language. A list of commands is cheap to correct when a tool changes, and
  a parser for each tool is not.
- **Alternatives:**
  - A new key in `.dev-loop.json` for the tools. The existing `fast_check`, `checks` and `schedule` are sufficient.
  - `MISSING` for no `fast_check`. Projects that are ready now would become not ready.
  - One scanner for many languages. The user did not find it useful.

## 2026-12-21 — A design mode for the architect, before the first ticket (#136)

- **Decision:** the `architect` agent has two modes, and the prompt names the mode. Without a mode, it does a
  review, as before.
  - Design mode is only text: the agent brief and section 7d of the `dev-loop` skill. No script changes. Only
    the orchestrator writes the architect marker, and only after a review.
  - A project is new when it has no cards, no product code and no tickets. A part of the PRD is large when it
    needs a new component or changes the interface between components.
  - A component without code has no card. The agreed design, with the proposed card headers, goes to one place:
    `## Planned (not built yet)` in the Architecture doc. This includes a planned change to an existing
    component. The ticket that adds the code creates or changes the card and removes the part from this section.
  - Without an `architecture` aspect in `docs`, the design goes into the entry in `docs/DECISIONS.md`.
  - The user can refuse the design. The orchestrator can skip the run for a very small PRD, and tells the user.
  - The `docs/` ticket of the design exists before the agreement, but it waits. It holds the proposal on disk, and
    the questions in `grey` name it. A line on the ticket shows that it waits for the user (in `dark`, only
    for a stop condition).
  - The design ticket has no scenarios. In `grey` or `dark`, with a store that has no valid required scenario, the gate
    is red for it alone. It then goes in one train with the first code ticket, as the PRD tickets of #140 do.
  - The architect never adds a requirement. An answer of the user that gives or changes one is a PRD change with its
    own ticket (section 1c). In `dark`, a recommended answer is a choice of the loop, so it does not change the PRD.
  - The `PRD:` line names a section of the PRD, never a planned part. The ticket of the design has `PRD: none`.
  - Cards do not turn `architecture.check` on. The user decides that when there is code with dependencies
    (step 3c of the `setup` skill).
  - A question or a choice with a stop condition goes to the user in every mode, and so does a move of an existing
    component to a separate repository or service.
- **Reason:** the same agent then judges the later merges against the design that it proposed, with the same card
  format. Cards always describe code, so the auditor, the reviewer and `arch-check.sh` need no exception for them.
  The template of the Features file already uses the heading of the planned section. `docs/DECISIONS.md` exists in
  every project, and a design is a decision; a project without current-state docs has no other doc to keep true.
- **Alternatives:**
  - A new `designer` agent. It needs its own model key, role and doctor checks for the same knowledge.
  - Cards before the code, with a mark `Not built yet.`. Each reader of the cards then needs an exception, and
    partly built or changed components have no clear state.
  - A new `docs/architecture.md` in a project without `docs`. No audit and no gate check would keep it true.
  - The PRD change and the design in one ticket. The user agrees to them separately, and other tickets can need the
    new PRD text first.
  - A script that starts the design run. No step of it needs one.

## 2026-12-22 — How the gate knows its own worktree (#166)

- **Decision:** `gate-train.sh` and `merge-train.sh` call one check, `dl_check_gate_worktree` in
  `scripts/lib/common.sh`, before their first change. A worktree is the gate's own only when all of these are true:
  - It is not the main worktree of the repository, also when the HEAD of the main worktree is detached.
  - HEAD is detached, or on a `train-*` or `replay-*` branch.
  - A rebase in progress is of a `train-*` or `replay-*` branch. HEAD is detached during a rebase, so the check reads
    the branch from the state of the rebase. When the state has no branch, the check refuses: it can be a `git am` of
    a person. A killed gate of 0.11.0 or earlier can also leave this state, and the message then gives the solution.
  - There is no unfinished merge, cherry-pick, revert or bisect. The gate never does these in its worktree. The
    directory `sequencer` shows a cherry-pick or revert that is between two commits.
- Both scripts now rebase with `--merge`, also when the user set `rebase.backend=apply`. The apply backend records the
  branch only when the rebase stops at a conflict. After a kill in the middle, the check could not know the gate's own
  rebase.
- `merge-train.sh` aborts a replay that a killed run left, as the gate does. Before, the next run ended with a false
  replay conflict.
- **Reason:** a false refusal costs one message. A false acceptance costs the work of a person.
- **What stays:** a person can have a clean, detached worktree, or a branch with the name `train-...`. The check
  accepts these, as the issue says. The gate then changes HEAD there, but it does not overwrite files with changes.
  It aborts a rebase of such a branch.
- **Alternatives:**
  - A marker file that the gate writes when it makes its worktree. The worktrees of earlier versions have no marker,
    so the check of the state is necessary anyway.
  - To accept only the default path. `gate_worktree` is there to change the path.

## 2026-12-22 — No hooks in the temporary worktree for merge commits (#166)

- **Decision:** the git commands that make and use the temporary worktree run with `-c core.hooksPath=/dev/null`.
  The hooks run as before in the gate worktree.
- **Reason:** the gate uses this worktree only to make a merge again and compare the tree. A `post-checkout` hook is
  for a checkout where a person or the checks work. It can fail without a message in a checkout that is not set up,
  and it can be slow.
- **Alternatives:** to print that a hook can be the cause. The gate would still end with exit 2, and the user would
  need to change the hook for a worktree that only the gate uses.

## 2026-12-22 — The brainstorm skill (#138): a file before setup, tickets after it

- **Decision:** `/dev-loop:brainstorm` is only text, and optional. No script changes.
  - Before `setup`, it writes the PRD and one entry `Agreed in the brainstorm` in `docs/DECISIONS.md`. It does not commit
    them, and it makes no `.dev-loop.json`, cards or tickets. `setup` reads the entry, writes the options into
    `.dev-loop.json` and commits both files on its branch. The loop creates the first tickets from the entry.
  - After `setup`, it edits no files. It creates tickets with the exact texts and the user's OK, in the form of
    sections 1c and 7d of the `dev-loop` skill. The loop makes the branches.
  - Component cards still describe only code that exists. An agreed design is in the entry, or in the planned section
    of the Architecture doc.
  - A new PRD goes to `docs/SPEC.md`, a location that `setup` already looks at.
  - The entry keeps apart what the user decided and the defaults that the user accepted. The PRD has only what the user
    said or decided.
  - A small project gets at most two rounds of questions before the approval. The options and the tools are not a round.
  - When no user can answer, the skill gives its summary and its questions, and writes nothing.
  - The options of an existing project that need the user again (docs of existing code, the component map, the mode) stay
    in the `setup` skill. The entry names the setup step.
- **Reason:**
  - In a trial with a small PRD, the first version asked 13 questions in 7 rounds, and the user ended with "you decide".
    Its own choices, such as the algorithm, then looked like decisions of the user.
  - A partial `.dev-loop.json` before `setup` turns on the hooks, also the stop gate, before the tools exist. One file
    that each project has anyway also works without a git repository.
  - The loop can run in another session at the same time. Tickets are the place where both sessions look, and each
    change of the base goes through the gate.
- **Alternatives:**
  - A separate file for the results. `setup` and the loop must then know one more file, and nobody removes it.
  - A setup branch or GitHub issues before `setup`. Both need a repository, and issues also need a remote. The route for
    a folder without them must exist in any case.
  - Branches and PRs from the skill after `setup`. This is a second route next to the implementer.
  - A step in `setup` or in the loop that starts the skill. A run without a user would then wait for an answer.

## 2026-12-21 — The guard reads in linear time and has its own time limit (#158)

- **Decision:**
  - The guard has no limit on the length of a command. These parts took quadratic time and now read the text
    one time: the end words of here-documents, the split into words, the globs, grouped flags and `git -C`.
  - The guard splits words with its own function. The result is the same as the result of `shlex`.
  - The guard tests each glob in two ways: as `fnmatch` reads it, and with the sets of bash (`[^...]`,
    `[[:alpha:]]`). A match in one of them is sufficient. A set with `[=`, `[.` or an unknown `[:` counts as a
    match, because bash reads it differently in different versions and locales.
  - A glob needs a letter of git to count, so `*` alone does not. For the sets that only bash reads, the letters
    inside a negated set and in `[=x=]` or `[.x.]` do not count (#176). Thus the common expression `'[^\t]*'` is not
    refused.
  - The guard refuses a call when the check takes more than 10 seconds, also when the text does not name git.
    This does not apply in a project without `.dev-loop.json`.
- **Reason:** we do not know what Claude Code does with a call when the timeout of the hook (20 seconds) ends.
  The test needs a live session. A stop inside the guard makes the result certain. It also covers text that no
  normal command contains, such as hundreds of `$( )` inside each other, and a glob that reads a large part of
  the disk.
- **Alternatives:**
  - A limit on the length of a word or a command. It would refuse normal commands with long text.
  - A separate limit for each slow input. It needs more code, and it does not cover an input that we did not
    find.
  - `shlex` with its quadratic time. A word of 400,000 characters took 1.8 seconds for each pass.

## 2026-12-22 — Few ask rules that follow the mode (#170)

- **Decision:**
  - An ask rule stays only when neither a deny rule nor the git guard stops the command. Each ask rule starts with
    the exact command. No ask rule starts with a wildcard while the guard is on.
  - When the guard does not work, `permissions.sh` still writes the old ask rules for pushes and git options, because
    nothing else stops these commands. It asks the guard one harmless command and one that only the git check
    refuses (`git -c a=b status`) to know this. The role check of identity mode also refuses some pushes.
  - The hook refuses a command that may run git when `python3` ends with a status other than 0 or 2. Claude Code
    permits a call after such a status. It looks only at the command, because a path in the event can contain "git".
  - The guard refuses the push of a tag that the same line makes, and a push to `refs/` outside `refs/heads/`. The old
    rule `Bash(*git*push*refs/*)` asked for the second one. The loop never needs it.
  - `git tag` has rules for the options that change a tag, and for names that start with `v`. A light tag with
    another name matches no rule. Such a tag stays on this machine: the guard refuses its push, also in the same line.
  - The cleanup rule is not in the set in `dark`.
  - `permissions.sh` removes an ask rule only when its text is one that a version of the script writes for the present
    configuration. `Bash(git tag *)` can also be a rule of the owner, so it goes only together with
    `Bash(*gh release *)`. All versions wrote both.
  - **Owner removed the rules:** when the loop's push is in the allow list and no ask rule of the plugin is in the
    shared file, the script adds no ask rule, also not to the local file, and says so. When only some are gone, the
    dry run lists them and `--apply` adds them.
  - The key for releases is `release.unattended`. It is a separate object, so that later release options have a
    place. It has an effect only in `dark`, and only as the JSON value `true`. The gate records each change of it as a
    critical decision, as for all keys of `.dev-loop.json`.
  - The key makes allow rules from the ask rules for a new tag, `gh release create` and `new`. Without an allow
    rule, the default permission mode still asks. All other rules for tags and releases stay, and 6 more ask rules
    find a force or a deletion later in an allowed command. `gh release upload` still asks: `--clobber` replaces a
    file, and `gh release create` can attach files. The allow rules go when the key has no effect, but
    only when `Bash(git tag --local-user*)` is one of them: an owner has no reason to write that rule.
- **Reason:** a question stops the loop until a person answers. Rules with a wildcard at the start match text, so
  they stopped agents that wrote documents. The rules match the parts of a compound command (code.claude.com/docs/en/permissions,
  read on 2026-12-22). An allow rule cannot make an exception to an ask rule, so the read-only forms need ask rules that
  do not match them.
- **Alternatives:**
  - A guard that answers "ask" for `git tag`. It finds each spelling, but it asks also when the owner removed the
    rules.
  - One ask rule for each first letter of a tag name (62 rules).
  - A file that records which rules the script wrote. It is not in the clone of another person, and old versions did
    not write it.
  - To treat a missing part of the set as the owner's choice. A new rule of a later version looks the same.
