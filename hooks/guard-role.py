"""PreToolUse guard: git commands that a stop condition forbids are refused, the holdout scenario store
stays hidden from the coding agents, and in identity mode GitHub writes go only through as-role.sh, with
the agent's own role.

Best effort, local only: the deterministic guarantees come from GitHub (token permissions and rulesets).
A no-op without .dev-loop.json. The git check runs in every loop project unless "guard": false; the
scenario check only when scenarios are on ("scenarios", or "factory": "grey" or "dark"); the GitHub checks only when
"identities" is configured. Exit 2 refuses the tool call. `--git-only` runs only the git check (guard-role.sh
passes it when the project has neither scenarios nor identities). `guard-role.py --scenarios-dir [DIR]` prints the
store path as resolved from DIR (for tests). Needs Python 3.9 or later.
"""

from __future__ import annotations

import bisect
import fnmatch
import functools
import glob
import json
import os
import re
import signal
import subprocess
import sys

ROLES = {"implementer", "tester", "reviewer", "gate", "orchestrator"}
DEFAULT_AGENT_ROLES = {
    "": ["orchestrator"],
    "implementer": ["implementer"],
    "code-reviewer": ["reviewer"],
    "test-engineer": ["tester"],
    "verifier": ["tester"],
    "doc-auditor": ["tester"],
    "architect": ["tester"],
}
ROLE_OPERATIONS = {
    "implementer": {"push", "pr-write", "pr-comment", "api-write"},
    "tester": {"issue-write", "api-write"},
    "reviewer": {"review", "pr-comment", "api-write"},
    "orchestrator": {"issue-write", "pr-comment", "api-write"},
    "gate": set(),
}
# Wrapper commands that run the command after them, each with its options that take a separate value.
WRAPPERS = {
    "env": {"-u", "--unset", "-C", "--chdir", "-S", "--split-string"},
    "command": set(),
    "exec": {"-a"},
    "time": {"-f", "--format", "-o", "--output"},
    "nohup": set(),
    "nice": {"-n", "--adjustment"},
    "timeout": {"-s", "--signal", "-k", "--kill-after"},
    "stdbuf": {"-i", "--input", "-o", "--output", "-e", "--error"},
    "sudo": {"-u", "--user", "-g", "--group", "-C", "--close-from", "-D", "--chdir", "-h", "--host", "-p",
             "--prompt", "-U", "--other-user", "-r", "--role", "-t", "--type", "-T", "--command-timeout"},
    "xargs": {"-a", "--arg-file", "-d", "--delimiter", "-E", "-e", "-I", "-i", "-L", "-l", "-n", "--max-args",
              "-P", "--max-procs", "-s", "--max-chars"},
}
RESERVED = {"{", "}", "!", "if", "then", "else", "elif", "do", "while", "until"}
SHELLS = {"bash", "sh", "zsh", "dash", "ksh"}
SEPARATOR_CHARS = set(";&|()\n")
SCENARIO_BLIND = {"implementer", "test-engineer", "code-reviewer"}
GLOB_CHARS = set("*?[")
# Seconds after which the guard stops and refuses the call: less than its timeout in hooks.json.
GUARD_SECONDS = 10
# A redirection word at the head of a simple command (its target attached, or the next word when the word
# ends with an operator).
REDIRECTION = re.compile(r"^[0-9]*(?:<<<|<<-?|<>|>>|>\||[<>]&|[<>])", re.S)


class Unparsable(Exception):
    """A command that names git but that the guard cannot split as bash would (an unbalanced quote)."""


@functools.lru_cache(maxsize=None)
def text_names_git(text: str) -> bool:
    """True when text may name git: it spells git (spells_git) or can hide it (may_end_early)."""
    return may_end_early(text) or spells_git(text)


def join_lines(text: str) -> str:
    """text without its line continuations (a backslash-newline after an even number of backslashes)."""
    return re.sub(r"(?<!\\)((?:\\\\)*)\\\n", r"\1", text)


def spells_git(text: str) -> bool:
    """True when text has "git" in any case (GIT_ variables included) once line continuations, quotes,
    backslashes, braces and commas are removed (with the $ of $'...' and $"...") and $'...' escapes decoded,
    or a glob that may match git (such as gi? or g[i]t)."""
    joined = decoded_text(text)
    return literal_git(joined) or bool(git_glob(joined))


def decoded_text(text: str) -> str:
    """text without its line continuations; with a $'...' string, also the text with its escapes decoded."""
    joined = join_lines(text)
    return joined + "\n" + ANSI_C_ESCAPE.sub(ansi_c_char, joined) if "$'" in joined else joined


def literal_git(joined: str) -> bool:
    """True when decoded text has the letters git once quotes, backslashes, braces and commas are removed."""
    return "git" in re.sub(r"\$(?=['\"])|[\\'\"{},]", "", joined).lower()


def git_glob(joined: str) -> str:
    """The first glob in decoded text that may match git, else empty. A glob without a letter of git (*, ???) does
    not count. Outside its negated sets, such as [^\\t]*, it needs one too, for the sets that only bash reads."""
    letters = set("git")
    for word in re.split(r"[\s;&|<>()'\"]+", joined):
        if GLOB_CHARS & set(word) and letters & set(word.lower()):
            outside = NEGATED_SET.sub("", GLOB_CLASS.sub("", word))
            if glob_names_git(word, bool(letters & set(outside.lower()))):
                return word
    return ""


def refuse(reason: str) -> None:
    """Block the tool call and tell the agent why."""
    print(f"dev-loop guard: {reason}", file=sys.stderr)
    sys.exit(2)


def main_root(cwd: str) -> str:
    """The main worktree root of the repository that contains cwd, or empty."""
    try:
        common = subprocess.run(
            ["git", "-C", cwd, "rev-parse", "--path-format=absolute", "--git-common-dir"],
            capture_output=True,
            text=True,
            check=True,
        ).stdout.strip()
    except (OSError, subprocess.CalledProcessError):
        return ""
    if os.path.basename(common) == ".git":
        return os.path.dirname(common)
    try:
        return subprocess.run(
            ["git", "-C", cwd, "rev-parse", "--show-toplevel"],
            capture_output=True,
            text=True,
            check=True,
        ).stdout.strip()
    except (OSError, subprocess.CalledProcessError):
        return ""


def config_path(cwd: str) -> str:
    """The project config file for cwd: DEV_LOOP_CONFIG, else .dev-loop.json in the main worktree."""
    return os.environ.get("DEV_LOOP_CONFIG") or os.path.join(main_root(cwd) or cwd, ".dev-loop.json")


def load_config(cwd: str) -> dict:
    """The project config, or an empty dict."""
    try:
        with open(config_path(cwd), encoding="utf-8") as handle:
            return json.load(handle)
    except (OSError, ValueError):
        return {}


def scenarios_on(config: dict) -> bool:
    """True when scenarios are on, as dl_scenarios_setting in scripts/lib/scenarios.sh: an explicit
    "scenarios" key decides (null, false, "" and the string "false", which cfg prints alike, are off),
    else "factory": "grey" or "dark" turns them on."""
    if not isinstance(config, dict):
        return False
    if "scenarios" in config:
        value = config["scenarios"]
        return not (value is None or value is False or value in ("", "false"))
    return config.get("factory") in ("grey", "dark")


def scenarios_dir(config: dict, cwd: str) -> str:
    """The absolute store path, resolved exactly like dl_scenarios_dir in scripts/lib/scenarios.sh."""
    root = main_root(cwd)
    repo = os.path.basename(root or cwd)
    home = os.environ.get("HOME", "")
    state = f"{os.environ.get('DEV_LOOP_HOME') or home + '/.dev-loop'}/{repo}"
    block = config.get("scenarios")
    configured = block.get("dir") if isinstance(block, dict) else None
    if configured is not None and not isinstance(configured, str):
        configured = json.dumps(configured, separators=(",", ":"))
    if not configured:
        return f"{state}/scenarios"
    configured = configured.replace("<repo>", repo)
    if configured.startswith("/"):
        return configured
    if configured.startswith("~/"):
        return f"{home}/{configured[2:]}"
    return f"{root or cwd}/{configured}"


def store_forms(store: str) -> set[str]:
    """The store as written and with symlinks resolved, without a trailing slash."""
    return {os.path.normpath(store), os.path.realpath(store)}


def inside(path: str, forms: set[str]) -> bool:
    """True when path, as written or with symlinks resolved, is the store or below it."""
    for candidate in {os.path.normpath(path), os.path.realpath(path)}:
        if any(candidate == form or candidate.startswith(form.rstrip("/") + "/") for form in forms):
            return True
    return False


def expand(word: str, cwd: str) -> str:
    """A shell word as an absolute path: ~ and $VARS expanded, relative to cwd."""
    home = os.environ.get("HOME", "")
    if word == "~" or word.startswith("~/"):
        word = home + word[1:]
    return os.path.join(cwd, os.path.expandvars(word))


def touches_store(path: str, forms: set[str]) -> bool:
    """True when an absolute path, or a file its glob pattern matches, is inside the store."""
    if inside(path, forms):
        return True
    if GLOB_CHARS & set(path):
        return any(inside(match, forms) for match in glob.glob(path))
    return False


def word_candidates(word: str) -> list[str]:
    """The path-like parts of a shell word: itself, without a redirection, and after each =."""
    bare = re.sub(r"^[0-9]*[<>]+&?", "", word)
    return [bare] + [part for part in bare.split("=")[1:] if part]


def named_forms(forms: set[str]) -> list[str]:
    """The ways a command may spell the store: absolute, with ~ and with $HOME."""
    home = os.environ.get("HOME", "").rstrip("/")
    spelled = set(forms)
    for form in forms:
        if home and form.startswith(home + "/"):
            rest = form[len(home) :]
            spelled |= {"~" + rest, "$HOME" + rest, "${HOME}" + rest}
    return sorted(spelled)


def bash_touches_store(command: str, cwd: str, forms: set[str]) -> bool:
    """True when a shell command names the store (best effort: literal spellings, words, cd, globs)."""
    for spelled in named_forms(forms):
        if re.search(re.escape(spelled) + r"(?=$|[/\s'\"`;|&)])", command):
            return True
    for tokens in segments(command):
        if os.path.basename(tokens[0]) == "cd":
            cwd = expand(tokens[1], cwd) if len(tokens) > 1 else os.environ.get("HOME", cwd)
            continue
        for word in tokens:
            if any(touches_store(expand(part, cwd), forms) for part in word_candidates(word)):
                return True
    return False


def tool_touches_store(tool: str, tool_input: dict, cwd: str, forms: set[str]) -> bool:
    """True when a file tool (Read, Grep, Glob, Edit, Write, ...) would read or write the store."""
    base = expand(str(tool_input.get("path") or "."), cwd)
    paths = [base] if tool_input.get("path") else []
    if tool == "Glob" and tool_input.get("pattern"):
        paths.append(os.path.join(base, str(tool_input["pattern"])))
    paths += [expand(str(tool_input[key]), cwd) for key in ("file_path", "notebook_path") if tool_input.get(key)]
    return any(touches_store(path, forms) for path in paths)


def project_dir(cwd: str) -> str:
    """cwd when it is inside a git repository, else the session's project directory (CLAUDE_PROJECT_DIR)."""
    if main_root(cwd):
        return cwd
    return os.environ.get("CLAUDE_PROJECT_DIR") or cwd


def scenario_hit(event: dict, config: dict, cwd: str) -> bool:
    """True when the tool call names the scenario store of the project that cwd belongs to."""
    base = project_dir(cwd)
    if base != cwd:
        config = load_config(base)
    if not scenarios_on(config):
        return False
    forms = store_forms(scenarios_dir(config, base))
    tool, tool_input = event.get("tool_name", ""), event.get("tool_input", {}) or {}
    if tool == "Bash":
        return bash_touches_store(str(tool_input.get("command", "")), cwd, forms)
    return tool_touches_store(tool, tool_input, cwd, forms)


def check_scenarios(event: dict, config: dict, cwd: str) -> None:
    """Refuse a tool call by the implementer, test-engineer or code-reviewer that names the scenario store.

    Any error while checking (a NUL byte in a path, an odd event) refuses the call for these agents, so
    a crash can never let it through or skip the identity checks that follow.
    """
    agent = str(event.get("agent_type") or "").rsplit(":", 1)[-1]
    if agent not in SCENARIO_BLIND:
        return
    try:
        hit = scenario_hit(event, config, cwd)
    except Exception as error:  # fail closed for the blind agent types
        refuse(f"cannot check the tool call against the scenario store ({type(error).__name__}); refused")
    if hit:
        refuse(
            f"the holdout scenario store is off limits to the {agent} agent"
            " (scenarios are judged by the scenario-judge, never shown to the coding agents)"
        )


def secret_patterns(config: dict) -> list[str]:
    """Paths whose mention means an attempt to read role credentials."""
    patterns = [".config/dev-loop", "dev-loop-tokens", "DEV_LOOP_ROLE_TOKEN", ".pem"]
    for identity in config.get("identities", {}).values():
        if isinstance(identity, dict):
            for key in ("key_file", "token_file"):
                if identity.get(key):
                    patterns.append(os.path.basename(str(identity[key])))
    return patterns


def heredoc_word(command: str, index: int) -> tuple[bool, bool, str, int] | None:
    """The here-document after a `<<` that ends before index: (strip tabs, delimiter quoted, delimiter, the
    index after it), or None when no delimiter word follows."""
    dash = command.startswith("-", index)
    index += 1 if dash else 0
    while index < len(command) and command[index] in " \t":
        index += 1
    start = index
    while index < len(command) and command[index] not in " \t\n;&|()<>":
        if command[index] in "'\"`":
            close = command.find(command[index], index + 1)
            index = len(command) if close < 0 else close + 1
        elif command.startswith("$(", index):
            index = arithmetic_end(command, index + 1)  # the word goes on to the matching )
        else:
            index += 2 if command[index] == "\\" else 1
    word = command[start:index]
    if not word:
        return None
    try:
        delimiter = "".join(shell_words(word, " \t\r\n"))
    except ValueError:
        return None
    return dash, any(char in word for char in "'\"\\"), delimiter, index


def take_bodies(command: str, index: int, pending: list[tuple[bool, bool, str]]) -> tuple[int, list[str]] | None:
    """Skip the bodies of the pending here-documents from index: (the index after the last end word, the
    command substitutions of the unquoted bodies), or None when an end word never comes. It looks up the
    end words before it reads a body, so many here-documents without an end cost one pass."""
    bodies: list[str] = []
    for dash, quoted, word in pending:
        starts = line_starts(command, dash).get(word, [])
        nearest = bisect.bisect_left(starts, index)
        if nearest == len(starts):
            return None
        if not quoted:
            bodies.append(command[index : starts[nearest]])
        end = command.find("\n", starts[nearest])
        index = (len(command) if end < 0 else end) + 1
    found = [inner for body in bodies for line in body.split("\n") for inner in substitutions(line, heredoc=True)]
    return index - 1, found


@functools.lru_cache(maxsize=2)
def line_starts(command: str, dash: bool) -> dict[str, list[int]]:
    """Where each line of command starts, by its text (dash: without its leading tabs, as <<- reads it)."""
    starts: dict[str, list[int]] = {}
    index = 0
    for line in command.split("\n"):
        starts.setdefault(line.lstrip("\t") if dash else line, []).append(index)
        index += len(line) + 1
    return starts


def arithmetic_end(command: str, index: int) -> int:
    """The index after the (( )) that starts at index (the end of the command when it never closes)."""
    depth = 0
    while index < len(command):
        depth += {"(": 1, ")": -1}.get(command[index], 0)
        index += 1
        if depth == 0:
            return index
    return index


def ansi_c_end(command: str, index: int) -> int:
    """The index after the $'...' string that starts at index, or -1 when it never closes (a backslash
    escapes the next character inside it)."""
    index += 2
    while index < len(command):
        if command[index] == "\\":
            index += 2
        elif command[index] == "'":
            return index + 1
        else:
            index += 1
    return -1


ANSI_C_SIMPLE = {"a": "\a", "b": "\b", "e": "\x1b", "E": "\x1b", "f": "\f", "n": "\n", "r": "\r",
                 "t": "\t", "v": "\v", "\\": "\\", "'": "'", '"': '"', "?": "?"}
ANSI_C_ESCAPE = re.compile(r"\\(x\{[0-9A-Fa-f]*\}?|x[0-9A-Fa-f]{1,2}|u[0-9A-Fa-f]{1,4}|U[0-9A-Fa-f]{1,8}|[0-7]{1,3}"
                           r"|c.|.)", re.S)


def ansi_c_char(match: re.Match) -> str:
    """The text one $'...' escape stands for, as bash decodes it (an unknown escape, or \\x, \\u or \\U without
    a digit, stays as written; \\x{...} takes any number of digits and keeps the low byte; \\U from 80000000
    gives nothing)."""
    escape = match.group(1)
    if escape.startswith("x{"):
        return chr(int(escape[2:].rstrip("}") or "0", 16) & 0xFF)
    if escape[0] in "xuU" and len(escape) > 1:
        code = int(escape[1:], 16)
        if code > 0x7FFFFFFF:
            return ""
        return chr(code) if code <= 0x10FFFF else match.group(0)
    if escape[0] in "01234567":
        return chr(int(escape, 8) & 0xFF)
    if escape[0] == "c" and len(escape) == 2:
        return "\x7f" if escape[1] == "?" else chr(ord(escape[1]) & 0x1F)
    return ANSI_C_SIMPLE.get(escape, match.group(0))


# An escape for a zero byte, which ends a $'...' string in bash: octal, \x, \u, \U, and \c with a character whose
# low five bits are zero (any character that is not ASCII counts). Nested text can double the backslashes, so
# they are not paired.
NUL_ESCAPE = re.compile(r"\\(?:0(?![0-7])|00(?![0-7])|000|400|x0(?![0-9A-Fa-f])|x00|c[^!-?A-_a-~]"
                        r"|u0{1,4}(?![0-9A-Fa-f])|u0000|U0{1,8}(?![0-9A-Fa-f])|U00000000)")
# \x, \u or \U without a digit after it; \x{...} counts whatever its digits are.
NO_DIGIT_ESCAPE = re.compile(r"\\[xuU](?![0-9A-Fa-f])")
# The start of a $'...' string, also as nested text writes it (\$\').
ANSI_C_START = re.compile(r"\$[\\\n\"]*'")
# The full word $'\0', as in read -d $'\0': a separator, the start or the end on each side. A backslash before the
# first separator cancels it: a line continuation would join the word to the letters before it.
NUL_WORD = re.compile(r"(?<![^ \t\n;|&)])(?<!\\[ \t\n;|&)])\$'\\(?:0{1,3}|x0{1,2})'(?![^ \t\n;|&)])")


def may_end_early(text: str) -> bool:
    """True when text may hold a $'...' string that bash ends before its closing quote (gi$'\\0x't is git): it
    has a $' and, after it, a NUL escape, or anywhere an escape without a digit, as written or with its line
    continuations removed. Quotes and nesting do not count, on purpose: such text is refused, not read. The
    full word $'\\0' joins nothing, so it is ignored."""
    for form in (text, join_lines(text)):
        if ANSI_C_START.search(form) and NO_DIGIT_ESCAPE.search(form):
            return True
        form = NUL_WORD.sub("", form)
        start = ANSI_C_START.search(form)
        if start and NUL_ESCAPE.search(form, start.end()):
            return True
    return False


def ansi_c_quoted(body: str) -> str:
    """A $'...' body decoded as bash decodes it (up to a NUL, where bash ends the string), as a plain
    single-quoted word, so an escaped name such as $'\\x67it' is still git."""
    text = ANSI_C_ESCAPE.sub(ansi_c_char, body).split("\0", 1)[0]
    return "'" + text.replace("'", "'\"'\"'") + "'"


def backtick_end(command: str, index: int) -> int:
    """The index after the backtick substitution that starts at index (the end when it never closes)."""
    index += 1
    while index < len(command) and command[index] != "`":
        index += 2 if command[index] == "\\" else 1
    return min(index + 1, len(command))


def plain_arithmetic(command: str, index: int) -> bool:
    """True when the $(( )) at index holds no command substitution (so it is one word with no command)."""
    body = command[index : arithmetic_end(command, index + 1)]
    return "$(" not in body[1:] and "`" not in body


def strip_heredocs(command: str) -> str:
    """The command without its comments and the bodies of its here-documents (text, not run).

    A here-document starts only at an unquoted `<<` outside comments and arithmetic, so a quoted or
    commented `<<WORD` hides nothing; an ANSI-C string ($'...') becomes a plain single-quoted word and
    $"..." a plain double-quoted one; the command substitutions of an unquoted body (which the
    shell runs) are kept as lines of their own; a body whose end word never comes is kept as commands.
    """
    out: list[str] = []
    extra: list[str] = []
    pending: list[tuple[bool, bool, str]] = []
    stack: list[list] = []  # one [quote outside, open parentheses] per $( ) entered
    quote, index, glued = "", 0, False  # glued: the last step ended a $(( )) or $( ) inside a word
    while index < len(command):
        char = command[index]
        step, after = 1, glued
        glued = False
        if quote == "'":
            quote = "" if char == "'" else quote
        elif char == "\\" and command.startswith("\n", index + 1):
            index += 2  # a line continuation (outside single quotes): bash removes it
            continue
        elif char == "\\":
            step = 2
        elif char == "`":
            step = backtick_end(command, index) - index  # its own command: no here-document of ours inside
        elif quote == '"' and char == '"':
            quote = ""
        elif command.startswith("$((", index) and not quote and plain_arithmetic(command, index):
            end = arithmetic_end(command, index + 1)
            out.append(command[index:end].replace("(", "\\(").replace(")", "\\)"))  # one word for the lexer
            index, glued = end, True
            continue
        elif command.startswith("$((", index) or (not quote and command.startswith("((", index)):
            step = arithmetic_end(command, index + (1 if char == "$" else 0)) - index
        elif command.startswith("$(", index):
            stack.append([quote, 0])
            quote, step = "", 2
        elif quote:
            pass
        elif command.startswith((">&", "<&", ">|"), index):
            out.append(char + "\\" + command[index + 1])  # a redirection, not a separator, for the lexer
            index += 2
            continue
        elif command.startswith("$'", index) and ansi_c_end(command, index) > 0:
            end = ansi_c_end(command, index)
            out.append(ansi_c_quoted(command[index + 2 : end - 1]))
            index = end
            continue
        elif command.startswith('$"', index):
            index += 1  # a translated string: bash reads $"..." as "..."
            continue
        elif char in "'\"":
            quote = char
        elif char == "(" and stack:
            stack[-1][1] += 1
        elif char == ")" and stack:
            if stack[-1][1]:
                stack[-1][1] -= 1
            else:
                quote, glued = stack.pop()[0], True
        elif char == "#" and not after and (not out or out[-1][-1:] in " \t\n;&|()"):
            end = command.find("\n", index)
            index = len(command) if end < 0 else end
            continue
        elif command.startswith("<<<", index):
            step = 3
        elif command.startswith("<<", index):
            parsed = heredoc_word(command, index + 2)
            if parsed:
                pending.append(parsed[:3])
                out.append("<<WORD")  # the delimiter is text: one plain word for the lexer
                index = parsed[3]
                continue
            else:
                step = 2
        elif char == "\n" and pending:
            bodies = take_bodies(command, index + 1, pending)
            pending = []
            if bodies:
                out.append("\n")
                index, found = bodies
                extra += found
                continue
        out.append(command[index : index + step])
        index += step
    return "\n".join(["".join(out)] + extra)


def substitutions(command: str, heredoc: bool = False) -> list[str]:
    """The commands inside backticks, and inside $( ) within double quotes or a here-document body (the
    lexer splits the others)."""
    found, index, quote = [], 0, '"' if heredoc else ""
    while index < len(command):
        char = command[index]
        if heredoc and char in "'\"":
            pass
        elif quote == "'":
            quote = "" if char == "'" else quote
        elif char == "\\":
            index += 1
        elif char == "'" and not quote:
            quote = "'"
        elif char == '"':
            quote = "" if quote else '"'
        elif char == "`":
            end = command.find("`", index + 1)
            end = len(command) if end < 0 else end
            found.append(command[index + 1 : end])
            index = end
        elif char == "$" and command[index + 1 : index + 2] == "(" and quote:
            depth, end = 0, index + 1
            while end < len(command):
                depth += {"(": 1, ")": -1}.get(command[end], 0)
                if depth == 0:
                    break
                end += 1
            found.append(command[index + 2 : end])
            index = end
        index += 1
    return found


WORD_RUN = re.compile(r"[^ \t\r\n;&|()'\"\\]+")
DOUBLE_QUOTED = re.compile(r'"([^"\\]*(?:\\.[^"\\]*)*)"', re.S)


def shell_words(text: str, whitespace: str, operators: str = "") -> list[str]:
    """The words of text, quotes and backslashes resolved, and each run of operators as a word of its own.
    The result, and the ValueError for an open quote or a last backslash, are those of shlex.shlex (posix,
    whitespace_split, no comments, operators as punctuation_chars), which copies a word for each character."""
    words: list[str] = []
    parts: list[str] | None = None  # the pieces of the word being read
    index = 0
    while index < len(text):
        char, start = text[index], index
        if char in whitespace or char in operators:
            if parts is not None:
                words.append("".join(parts))
                parts = None
            index += 1
            if char in operators:
                while index < len(text) and text[index] in operators:
                    index += 1
                words.append(text[start:index])
            continue
        parts = [] if parts is None else parts
        if char == "\\":
            if index + 1 == len(text):
                raise ValueError("No escaped character")
            parts.append(text[index + 1])
            index += 2
        elif char == "'":
            index = text.find("'", start + 1) + 1
            if not index:
                raise ValueError("No closing quotation")
            parts.append(text[start + 1 : index - 1])
        elif char == '"':
            match = DOUBLE_QUOTED.match(text, index)
            if not match:
                raise ValueError("No closing quotation")
            parts.append(re.sub(r'\\(["\\])', r"\1", match.group(1)))
            index = match.end()
        else:
            match = WORD_RUN.match(text, index)
            index = match.end() if match else index + 1
            parts.append(text[start:index])
    return words if parts is None else words + ["".join(parts)]


def inner_command(segment: list[str]) -> str | None:
    """The command string a shell (bash -c, -lc, ...) or eval runs, or None."""
    program = os.path.basename(segment[0])
    if program == "eval":
        return " ".join(segment[1:])
    if program not in SHELLS:
        return None
    for index, token in enumerate(segment[1:], start=1):
        if not token.startswith("-") or token.startswith("--"):
            return None
        if "c" in token[1:]:
            return segment[index + 1] if index + 1 < len(segment) else ""
    return None


def segments(command: str) -> list[list[str]]:
    """Split a shell command into simple commands (best effort): here-document bodies dropped, nested
    bash -c and eval strings and command substitutions expanded. Raises Unparsable when a command that
    names git cannot be split (a quote read differently from bash would hide every later command)."""
    command = strip_heredocs(command)
    try:
        tokens = shell_words(command, " \t\r", ";&|()\n")
    except ValueError:
        if text_names_git(command):
            raise Unparsable(command) from None
        tokens = command.split()
    result: list[list[str]] = [[]]
    for token in tokens:
        if token and set(token) <= SEPARATOR_CHARS:
            result.append([])
        else:
            result[-1].append(token)
    expanded: list[list[str]] = []
    for segment in result:
        segment = strip_prefix(segment)
        inner = inner_command(segment) if segment else None
        if inner is not None:
            expanded.extend(segments(inner))
        elif segment:
            expanded.append(segment)
    for inner in substitutions(command):
        expanded.extend(segments(inner))
    return expanded


def strip_prefix(segment: list[str]) -> list[str]:
    """Drop leading variable assignments, redirections (>x, 2>&1, <<E, > x), reserved words (if, then, !,
    {, ...) and wrapper commands such as env, nice, timeout or nohup with their own options and values."""
    index = 0
    while index < len(segment):
        token = segment[index]
        wrapper = os.path.basename(token)
        redirect = REDIRECTION.match(token)
        if redirect:
            index += 2 if token.endswith(("<", ">", ">|")) else 1  # the target is the next word
        elif re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", token) or token in RESERVED:
            index += 1
        elif wrapper in WRAPPERS:
            split = env_split_string(segment, index + 1) if wrapper == "env" else None
            if split is not None:
                segment, index = split, 0
            else:
                index = skip_wrapper_options(segment, index + 1, wrapper)
        else:
            break
    return segment[index:]


def env_split_string(segment: list[str], index: int) -> list[str] | None:
    """For env -S/--split-string STRING ARGS: the words of STRING followed by ARGS (what env runs), or None
    when the env options at index have no split string."""
    while index < len(segment) and segment[index].startswith("-") and segment[index] not in {"-", "--"}:
        token = segment[index]
        value, rest = None, index + 1
        if token in {"-S", "--split-string"}:
            value, rest = (segment[index + 1] if index + 1 < len(segment) else ""), index + 2
        elif token.startswith("--split-string="):
            value = token.split("=", 1)[1]
        elif token.startswith("-S"):
            value = token[2:]
        if value is not None:
            try:
                words = shell_words(value, " \t\r\n")
            except ValueError:
                if text_names_git(" ".join([value] + segment[rest:])):
                    raise Unparsable(value) from None
                words = value.split()
            return words + segment[rest:]
        index += 2 if token in WRAPPERS["env"] else 1
    return None


def skip_wrapper_options(segment: list[str], index: int, wrapper: str) -> int:
    """The index after a wrapper's options (and timeout's duration)."""
    while index < len(segment) and segment[index].startswith("-") and segment[index] != "-":
        token = segment[index]
        index += 1
        if token == "--":
            break
        if token in WRAPPERS[wrapper]:
            index += 1
    if wrapper == "timeout" and index < len(segment) and re.match(r"^[0-9.]+[smhd]?$", segment[index]):
        index += 1
    return index


def git_subcommand(tokens: list[str]) -> str:
    """The git subcommand after global options such as -C dir or -c key=value."""
    index = 1
    while index < len(tokens):
        token = tokens[index]
        if token in {"-C", "-c", "--git-dir", "--work-tree", "--namespace"}:
            index += 2
        elif token.startswith("-"):
            index += 1
        else:
            return token
    return ""


def classify(tokens: list[str]) -> str:
    """The kind of GitHub-side effect a simple command has ("read" when none)."""
    program = os.path.basename(tokens[0]) if tokens else ""
    if program == "git":
        return "push" if git_subcommand(tokens) == "push" else "read"
    if program in {"setup-identities.sh", "github-app-create.sh"}:
        return "admin"
    if program == "github-protect.sh":
        return "admin" if "--apply" in tokens else "read"
    if program != "gh" or len(tokens) < 2:
        return "read"
    group, action = tokens[1], tokens[2] if len(tokens) > 2 else ""
    if group == "pr":
        return {
            "create": "pr-write",
            "edit": "pr-write",
            "close": "pr-write",
            "reopen": "pr-write",
            "ready": "pr-write",
            "merge": "merge",
            "review": "review",
            "comment": "pr-comment",
        }.get(action, "read")
    if group == "issue":
        writes = {
            "create",
            "comment",
            "edit",
            "close",
            "reopen",
            "delete",
            "transfer",
            "lock",
            "unlock",
            "pin",
        }
        return "issue-write" if action in writes else "read"
    if group == "api":
        return "api-write" if api_writes(tokens) else "read"
    if group == "auth":
        return "read" if action == "status" else "secret"
    if group in {
        "release",
        "repo",
        "secret",
        "variable",
        "ruleset",
        "workflow",
        "label",
        "gpg-key",
        "ssh-key",
    }:
        return "read" if action in {"list", "view", "status", ""} else "admin"
    return "read"


def api_writes(tokens: list[str]) -> bool:
    """True when a gh api call sends a write method or a request body."""
    for index, token in enumerate(tokens):
        if token in {"-X", "--method"} and index + 1 < len(tokens):
            if tokens[index + 1].upper() != "GET":
                return True
        if re.match(r"^(-X|--method=)(POST|PUT|PATCH|DELETE)$", token, re.IGNORECASE):
            return True
        if token in {"-f", "-F", "--field", "--raw-field", "--input"} or token.startswith(
            ("--field=", "--raw-field=")
        ):
            return True
    return False


def agent_roles(config: dict, agent_type: str) -> list[str]:
    """The roles an agent may act as (plugin prefixes such as dev-loop: are ignored)."""
    name = agent_type.rsplit(":", 1)[-1]
    block = config.get("guard")
    overrides = block.get("agents", {}) if isinstance(block, dict) else {}
    if name in overrides:
        return list(overrides[name])
    return DEFAULT_AGENT_ROLES.get(name, [])


def check_segment(tokens: list[str], roles: list[str], who: str) -> None:
    """Refuse a simple command that writes to GitHub without the agent's role."""
    if os.path.basename(tokens[0]) == "as-role.sh":
        role = tokens[1] if len(tokens) > 1 else ""
        rest = strip_prefix(tokens[2:])
        if role not in ROLES:
            refuse(f"unknown role '{role}'")
        if role == "gate":
            refuse(
                "the gate identity is used only by gate-train.sh and merge-train.sh, never directly"
            )
        if role not in roles:
            refuse(f"{who} may act only as {', '.join(roles) or 'no role'}, not as {role}")
        operation = classify(rest) if rest else "read"
        if operation in {"merge", "admin", "secret"}:
            refuse(
                f"'{' '.join(rest[:3])}' is not allowed for agents (merges go through merge-train.sh)"
            )
        if operation != "read" and operation not in ROLE_OPERATIONS[role]:
            refuse(f"the {role} role may not '{' '.join(rest[:3])}'")
        return
    operation = classify(tokens)
    if operation == "read":
        return
    if operation in {"merge", "admin", "secret"}:
        refuse(
            f"'{' '.join(tokens[:3])}' is not allowed for agents (merges go through merge-train.sh;"
            " repository settings and credentials are for the owner)"
        )
    allowed = [role for role in roles if operation in ROLE_OPERATIONS[role]]
    command = " ".join(tokens[:3])
    if not allowed:
        owners = sorted(role for role, operations in ROLE_OPERATIONS.items() if operation in operations)
        refuse(f"{who} may not '{command}' (it is the job of: {', '.join(owners)})")
    refuse(f"'{command}' writes to GitHub: run it as `as-role.sh {allowed[0]} {command} ...`")


def tool_paths(tool_input: dict) -> list[str]:
    """Paths a file tool would touch."""
    return [
        str(tool_input[key])
        for key in ("file_path", "path", "pattern", "notebook_path")
        if key in tool_input
    ]


# Git stop conditions: the options the guarded subcommands accept that matter for parsing, as
# {long name: "none" | "value" | "optional"}, and their short forms as {letter: long name}. Every dangerous
# option is listed, so any abbreviation of one resolves to it; an option not listed is taken as written.
GIT_LONG = {
    "fetch": {
        "upload-pack": "value", "all": "none", "append": "none", "atomic": "none", "depth": "value",
        "deepen": "value", "shallow-since": "value", "shallow-exclude": "value", "unshallow": "none",
        "update-shallow": "none", "update-head-ok": "none", "force": "none", "keep": "none",
        "multiple": "none", "prune": "none", "prune-tags": "none", "tags": "none", "no-tags": "none",
        "jobs": "value", "quiet": "none", "verbose": "none", "progress": "none", "server-option": "value",
        "refmap": "value", "recurse-submodules": "optional", "dry-run": "none", "write-fetch-head": "none",
        "ipv4": "none", "ipv6": "none", "set-upstream": "none", "filter": "value", "negotiation-tip": "value",
    },
    "pull": {
        "upload-pack": "value", "rebase": "optional", "ff-only": "none", "ff": "none", "squash": "none",
        "commit": "none", "edit": "none", "autostash": "none", "strategy": "value",
        "strategy-option": "value", "quiet": "none", "verbose": "none", "all": "none", "tags": "none",
        "depth": "value", "unshallow": "none", "prune": "none", "jobs": "value", "force": "none",
        "signoff": "none", "stat": "none", "verify": "none", "set-upstream": "none",
    },
    "rebase": {
        "exec": "value", "onto": "value", "keep-base": "none", "root": "none", "continue": "none",
        "abort": "none", "skip": "none", "quit": "none", "edit-todo": "none", "show-current-patch": "none",
        "apply": "none", "merge": "none", "interactive": "none", "rebase-merges": "optional",
        "strategy": "value", "strategy-option": "value", "gpg-sign": "optional", "empty": "value",
        "keep-empty": "none", "autosquash": "none", "autostash": "none", "update-refs": "none",
        "fork-point": "none", "force-rebase": "none", "ff": "none", "quiet": "none", "verbose": "none",
        "stat": "none", "signoff": "none", "verify": "none", "whitespace": "value", "trailer": "value",
        "committer-date-is-author-date": "none", "ignore-date": "none", "reset-author-date": "none",
        "ignore-whitespace": "none", "reschedule-failed-exec": "none", "rerere-autoupdate": "none",
        "allow-empty-message": "none", "context": "value",
    },
    "diff": {"output": "value", "output-indicator-new": "value", "output-indicator-old": "value",
             "output-indicator-context": "value"},
    "worktree remove": {"force": "none"},
    "tag": {
        "annotate": "none", "sign": "none", "local-user": "value", "force": "none", "message": "value",
        "file": "value", "trailer": "value", "edit": "none", "cleanup": "value", "create-reflog": "none",
        "list": "none", "lines": "optional", "delete": "none", "verify": "none", "contains": "value",
        "no-contains": "value", "merged": "value", "no-merged": "value", "points-at": "value", "sort": "value",
        "format": "value", "column": "optional", "color": "optional", "ignore-case": "none", "omit-empty": "none",
    },
    "push": {
        "receive-pack": "value", "exec": "value", "repo": "value", "all": "none", "branches": "none",
        "mirror": "none", "delete": "none", "tags": "none", "follow-tags": "none", "force": "none",
        "force-with-lease": "optional", "force-if-includes": "none", "prune": "none", "set-upstream": "none",
        "push-option": "value", "dry-run": "none", "porcelain": "none", "atomic": "none", "signed": "optional",
        "thin": "none", "quiet": "none", "verbose": "none", "progress": "none", "verify": "none",
        "recurse-submodules": "value", "ipv4": "none", "ipv6": "none",
    },
}
GIT_LONG["log"] = GIT_LONG["show"] = GIT_LONG["blame"] = GIT_LONG["range-diff"] = GIT_LONG["diff"]
GIT_SHORT = {
    "fetch": {"a": "append", "f": "force", "j": "jobs", "k": "keep", "m": "multiple", "o": "server-option",
              "p": "prune", "P": "prune-tags", "q": "quiet", "t": "tags", "u": "update-head-ok", "v": "verbose"},
    "pull": {"q": "quiet", "v": "verbose", "f": "force", "j": "jobs", "r": "rebase", "s": "strategy",
             "X": "strategy-option", "n": "stat"},
    "rebase": {"x": "exec", "i": "interactive", "m": "merge", "r": "rebase-merges", "s": "strategy",
               "X": "strategy-option", "S": "gpg-sign", "k": "keep-empty", "f": "force-rebase", "q": "quiet",
               "v": "verbose", "n": "stat", "C": "context"},
    "diff": {}, "log": {}, "show": {}, "blame": {}, "range-diff": {},
    "worktree remove": {"f": "force"},
    "tag": {"a": "annotate", "s": "sign", "u": "local-user", "f": "force", "m": "message", "F": "file", "e": "edit",
            "l": "list", "n": "lines", "d": "delete", "v": "verify", "i": "ignore-case"},
    "push": {"d": "delete", "f": "force", "n": "dry-run", "o": "push-option", "q": "quiet", "u": "set-upstream",
             "v": "verbose"},
}
GIT_DANGER = {
    "fetch": {"upload-pack": "runs a command of its own (--upload-pack)"},
    "pull": {"upload-pack": "runs a command of its own (--upload-pack)"},
    "rebase": {"exec": "runs a command after each commit (--exec/-x)"},
    "diff": {"output": "writes a file anywhere (--output)"},
    "log": {"output": "writes a file anywhere (--output)"},
    "show": {"output": "writes a file anywhere (--output)"},
    "blame": {"output": "writes a file anywhere (--output)"},
    "range-diff": {"output": "writes a file anywhere (--output)"},
    "worktree remove": {"force": "drops uncommitted work (worktree remove --force)"},
    "push": {
        "receive-pack": "runs a command of its own (--receive-pack)",
        "exec": "runs a command of its own (--exec)",
        "all": "pushes every branch, the base included (--all)",
        "branches": "pushes every branch, the base included (--branches)",
        "mirror": "mirrors every ref, the base and tags included (--mirror)",
        "delete": "deletes a remote branch (--delete/-d)",
        "prune": "deletes remote branches (--prune)",
        "tags": "pushes tags (--tags)",
        "follow-tags": "pushes tags (--follow-tags)",
        "force": "force-pushes (--force/-f)",
        "force-with-lease": "force-pushes (--force-with-lease)",
        "force-if-includes": "force-pushes (--force-if-includes)",
    },
}
GIT_GLOBAL_VALUE = {"-C", "-c", "--git-dir", "--work-tree", "--namespace", "--config-env", "--super-prefix",
                    "--list-cmds", "--attr-source"}
# The git tag options (as in GIT_LONG; "lines" is -n) with which it makes no tag.
TAG_READS = {"list", "lines", "delete", "verify", "contains", "no-contains", "merged", "no-merged", "points-at"}
REBASE_ACTIONS = {"continue", "abort", "skip", "quit", "edit-todo", "show-current-patch"}
CONFIG_READS = {"--get", "--get-all", "--get-regexp", "--get-urlmatch", "--get-color", "--get-colorbool", "--list",
                "-l"}
CONFIG_VALUE = {"-f", "--file", "--blob", "--type", "--default", "--comment"}
MAX_REFSPECS = 50
MAX_DIRS = 20

# The plain command line: what the git check reads. Programs that run a command string or a file of
# commands, compound commands, wrappers it follows, and programs whose arguments are only text.
RUNNERS = {"alias", "eval", "builtin", "command", "exec", "source", ".", "trap", "watch", "script", "flock", "su",
           "sudo", "doas", "busybox", "xargs", "parallel", "enable", "fc"}
COMPOUND = {"if", "then", "else", "elif", "fi", "for", "while", "until", "do", "done", "case", "esac", "select",
            "function", "coproc", "!", "[[", "]]"}
ALL_SHELLS = SHELLS | {"ash", "mksh", "yash", "fish", "csh", "tcsh"}
PLAIN_WRAPPERS = {name: WRAPPERS[name] for name in ("time", "nohup", "nice", "timeout", "stdbuf")}
# Programs whose arguments are only text: none runs a program its options name (sort, tar, less and the
# like are left out for that). The file writers (tee, cp, mv, ln, chmod, touch) can still build a script
# that a later command runs, a documented limit of the guard.
TEXT_PROGRAMS = {"echo", "printf", "grep", "egrep", "fgrep", "rg", "cat", "ls", "head", "tail", "wc", "test", "[",
                 "which", "type", "man", "true", "false", ":", "gh", "uniq", "cut", "tr", "diff", "cmp",
                 "basename", "dirname", "realpath", "readlink", "stat", "file", "du", "df", "mkdir", "touch", "rm",
                 "rmdir", "cp", "mv", "ln", "chmod", "tee", "jq", "pwd", "sleep", "date"}
DIR_PROGRAMS = {"cd", "pushd", "popd"}
DECLARERS = {"export", "declare", "typeset", "local", "readonly"}
# Variables that change which git runs, where, or with what config.
PROTECTED_ENV = re.compile(r"^(GIT_\w*|PATH|HOME|CDPATH|XDG_CONFIG_HOME|BASH_ENV|ENV|LD_PRELOAD)$")
ASSIGNMENT = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*(?:\[[^\]]*\])?\+?=")
# Text that reads as a git command line ("git push", "/usr/lib/git-core/git-push origin"): a program
# given it may run it.
GIT_TEXT = re.compile(r"(?<![\w.-])git(?:-[\w-]+)?\s", re.IGNORECASE)
REDIRECT_OPS = ("<<<", "<<-", "&>>", "<<", ">>", ">|", "<>", ">&", "<&", "&>", "<", ">")
HEREDOC_WORD = re.compile(r"""(?:'([\w.-]+)'|"([\w.-]+)"|\\([\w.-]+)|([\w.-]+))(?=[\s;&|<>]|$)""")


class NotPlain(Exception):
    """A command naming git that is not a plain command line; the message says what is not plain."""


class Word:
    """One shell word: its literal text, whether any of it was quoted, whether it has an unquoted glob
    character, the offset of its first quoted character (-1 when none) and, for a redirection target, its
    operator."""

    def __init__(self, text: str = "") -> None:
        self.text, self.quoted, self.glob, self.first_quote = text, False, False, -1
        self.op = ""  # for a redirection target: its operator (">", ">>", "<<", ...)


class Simple:
    """A simple command: its words, its redirection targets (here-document bodies included) and the
    operator after it ("" at the end)."""

    def __init__(self) -> None:
        self.words: list[Word] = []
        self.targets: list[Word] = []
        self.op = ""


class PlainLexer:
    """Splits a plain command line into simple commands, as bash reads it; raises NotPlain on anything that
    is not literal (an expansion, a brace, a subshell, a background &, an unbalanced quote, ...)."""

    def __init__(self, text: str) -> None:
        self.text, self.index = text, 0
        self.commands = [Simple()]
        self.pending: list[tuple[bool, bool, str, Word]] = []  # here-documents waiting for their bodies
        self.word: Word | None = None
        self.parts: list[str] = []  # the text of the current word, joined when it ends
        self.size = 0  # its length
        self.redirect = ""  # a redirection waiting for its target word
        self.outside, self.outside_from = "", 0  # the text before outside_from, without here-document bodies

    def run(self) -> list[Simple]:
        """The simple commands of the text."""
        text = self.text
        if "\0" in text:
            raise NotPlain("a NUL character")
        while self.index < len(text):
            char = text[self.index]
            if char in " \t":
                self.end_word()
                self.index += 1
            elif char == "\\":
                self.backslash()
            elif char == "'":
                self.single_quote()
            elif char == '"':
                self.double_quote()
            elif char in "$`":
                raise NotPlain(f"a {char} expansion")
            elif char in "{}()":
                raise NotPlain(f"a {char} (braces, subshells and functions are not plain)")
            elif char == "#" and self.word is None:
                end = text.find("\n", self.index)
                self.index = len(text) if end < 0 else end
            elif char in "<>" or text.startswith("&>", self.index):
                self.redirection()
            elif char in ";|&\n":
                self.operator()
            else:
                self.add(char, glob=char in GLOB_CHARS)
                self.index += 1
        self.end_word()
        if self.pending:
            raise NotPlain("a here-document without its end line")
        if self.redirect:
            raise NotPlain("a redirection without a target")
        return [command for command in self.commands if command.words or command.targets]

    def add(self, chars: str, quoted: bool = False, glob: bool = False) -> None:
        """Append chars to the current word (starting one)."""
        if self.word is None:
            self.word, self.parts, self.size = Word(), [], 0
        word = self.word
        if quoted and word.first_quote < 0:
            word.first_quote = self.size
        self.parts.append(chars)
        self.size += len(chars)
        word.quoted, word.glob = word.quoted or quoted, word.glob or glob

    def end_word(self) -> None:
        """Finish the current word: a leading unquoted ~ is the home directory; the word is the pending
        redirection's target or the next word of the command."""
        word, self.word = self.word, None
        if word is None:
            return
        word.text = "".join(self.parts)
        if word.first_quote != 0 and (word.text == "~" or word.text.startswith("~/")):
            word.text = os.environ.get("HOME", "") + word.text[1:]
        if self.redirect:
            word.op = self.redirect
            self.commands[-1].targets.append(word)
            self.redirect = ""
        else:
            self.commands[-1].words.append(word)

    def backslash(self) -> None:
        """A backslash quotes the next character; before a newline it continues the line."""
        following = self.text[self.index + 1 : self.index + 2]
        if following != "\n":
            self.add(following or "\\", quoted=True)
        self.index += 2

    def single_quote(self) -> None:
        """A single-quoted string: literal up to the next single quote."""
        end = self.text.find("'", self.index + 1)
        if end < 0:
            raise NotPlain("an unbalanced quote")
        self.add(self.text[self.index + 1 : end], quoted=True)
        self.index = end + 1

    def double_quote(self) -> None:
        """A double-quoted string without $ or backticks; a backslash quotes $ ` " \\ and newline only."""
        text, index, out = self.text, self.index + 1, []
        while index < len(text) and text[index] != '"':
            char = text[index]
            if char in "$`":
                raise NotPlain(f"a {char} expansion")
            if char == "\\" and text[index + 1 : index + 2] in {"$", "`", '"', "\\", "\n"}:
                out.append("" if text[index + 1] == "\n" else text[index + 1])
                index += 2
            else:
                out.append(char)
                index += 1
        if index >= len(text):
            raise NotPlain("an unbalanced quote")
        self.add("".join(out), quoted=True)
        self.index = index + 1

    def redirection(self) -> None:
        """A redirection operator (a file descriptor number before it is part of it); a here-document
        reads its end word now and its body after the next newline."""
        word = self.word
        if word and not word.quoted and self.text[self.index] in "<>" and "".join(self.parts).isdigit():
            self.word = None
        else:
            self.end_word()
        if self.redirect:
            raise NotPlain("a redirection without a target")
        operator = next(op for op in REDIRECT_OPS if self.text.startswith(op, self.index))
        self.index += len(operator)
        if operator in {"<<", "<<-"}:
            self.heredoc(operator == "<<-")
        else:
            self.redirect = operator

    def heredoc(self, strip_tabs: bool) -> None:
        """The end word of a here-document: one plain word, maybe quoted as a whole."""
        while self.index < len(self.text) and self.text[self.index] in " \t":
            self.index += 1
        match = HEREDOC_WORD.match(self.text, self.index)
        if not match:
            raise NotPlain("a here-document end word that is not one plain word")
        body = Word()
        body.op = "<<"
        self.commands[-1].targets.append(body)
        delimiter = next(group for group in match.groups() if group)
        self.pending.append((strip_tabs, match.group(4) is None, delimiter, body))
        self.index = match.end()

    def operator(self) -> None:
        """&&, ||, ;, |, |& or a newline (which starts the pending here-document bodies); a lone & is not
        plain."""
        self.end_word()
        if self.redirect:
            raise NotPlain("a redirection without a target")
        pair = self.text[self.index : self.index + 2]
        if pair in {"&&", "||", "|&"}:
            operator, size = ("|" if pair == "|&" else pair), 2
        elif pair[0] == "&":
            raise NotPlain("a background &")
        else:
            operator, size = pair[0], 1
        self.commands[-1].op = operator
        self.commands.append(Simple())
        self.index += size
        if operator == "\n" and self.pending:
            self.bodies()

    def bodies(self) -> None:
        """Read the pending here-document bodies; an unquoted end word's body must expand nothing."""
        text = self.text
        self.outside += text[self.outside_from : self.index]
        for strip_tabs, quoted, delimiter, body in self.pending:
            lines = []
            while True:
                if self.index >= len(text):
                    raise NotPlain("a here-document without its end line")
                end = text.find("\n", self.index)
                end = len(text) if end < 0 else end
                line, self.index = text[self.index : end], end + 1
                if (line.lstrip("\t") if strip_tabs else line) == delimiter:
                    break
                if not quoted and any(char in line for char in "$`\\"):
                    raise NotPlain("a here-document body with $, backticks or backslashes and an unquoted end word")
                lines.append(line)
            body.text, body.quoted = "\n".join(lines), True
        self.pending = []
        self.outside_from = self.index


class Directories:
    """The directories the next command may run in, following cd, pushd and popd across &&, ||, ; and
    newlines: a cd that may fail or be skipped keeps the directory before it possible."""

    def __init__(self, cwd: str) -> None:
        self.dirs = {cwd}
        self.fallback: set[str] = set()  # directories before a cd of this and-or list
        self.stack: list[set[str]] = []

    def change(self, program: str, args: list[Word], previous: str) -> None:
        """Apply cd, pushd or popd (previous: the operator before it)."""
        old = set(self.dirs)
        if program == "popd":
            if args or not self.stack:
                raise NotPlain("a popd the guard cannot follow")
            new = self.stack.pop()
        else:
            target = dir_target(program, args)
            new = {os.path.normpath(os.path.join(directory, target)) for directory in old}
            if program == "pushd":
                self.stack.append(old)
        self.dirs = new | old if previous == "||" else new
        self.fallback |= old
        if len(self.dirs | self.fallback) > MAX_DIRS:
            raise NotPlain("more directory changes than the guard follows")

    def after(self, operator: str) -> None:
        """After || ; or a newline the directories before a failed cd are possible again."""
        if operator in {"||", ";", "\n", ""}:
            self.dirs = self.dirs | self.fallback  # a new set: the old one may be in use by a git command
        if operator in {";", "\n", ""}:
            self.fallback = set()


def dir_target(program: str, args: list[Word]) -> str:
    """The directory a plain cd or pushd changes to (HOME for a bare cd)."""
    words = [word for word in args if word.text not in {"-L", "-P", "--"}]
    if not words:
        if program == "pushd":
            raise NotPlain("a pushd without a directory")
        return os.environ.get("HOME", "/")
    target = words[0]
    if target.text.startswith(("-", "+")) or target.glob:
        raise NotPlain(f"a {program} the guard cannot follow ({target.text})")
    return target.text


def is_assignment(word: Word) -> bool:
    """True when a word is a variable assignment (its = unquoted)."""
    match = ASSIGNMENT.match(word.text)
    return bool(match) and (word.first_quote < 0 or match.end() <= word.first_quote)


def check_assignment(text: str) -> None:
    """Refuse an assignment to a variable that changes what git runs, or of text naming a git command."""
    name = re.split(r"[\[+=]", text, maxsplit=1)[0]
    if PROTECTED_ENV.match(name):
        raise NotPlain(f"it sets {name}, which changes which git runs, where, or with what config")
    if GIT_TEXT.search(text.partition("=")[2] + " "):
        raise NotPlain(f"it stores text naming git in {name}")


def skip_env(words: list[Word], index: int, dirs: set[str]) -> tuple[int, set[str]]:
    """The index after env's options and assignments, and the directories its -C/--chdir gives."""
    while index < len(words):
        text = words[index].text
        value = None
        if ASSIGNMENT.match(text):
            check_assignment(text)
        elif text == "--":
            return index + 1, dirs
        elif not text.startswith("-") or text == "-":
            return index, dirs
        elif text.startswith("--"):
            name, equals, value = text[2:].partition("=")
            if "split-string".startswith(name):
                raise NotPlain("env -S splits a string into a command")
            if not equals and any(option.startswith(name) for option in ("chdir", "unset", "argv0")):
                value, index = (words[index + 1].text if index + 1 < len(words) else ""), index + 1
            value = value if "chdir".startswith(name) else None
        else:
            for position, letter in enumerate(text[1:]):
                if letter == "S":
                    raise NotPlain("env -S splits a string into a command")
                if letter in "Cua":
                    rest = text[position + 2 :]
                    if not rest:
                        rest, index = (words[index + 1].text if index + 1 < len(words) else ""), index + 1
                    value = rest if letter == "C" else None
                    break
        if value is not None:
            if GLOB_CHARS & set(value):
                raise NotPlain(f"an env -C the guard cannot follow ({value})")
            dirs = {os.path.normpath(os.path.join(directory, value)) for directory in dirs}
        index += 1
    return index, dirs


def unwrap(words: list[Word], dirs: set[str]) -> tuple[int, set[str]]:
    """The index of the program word after assignments and wrappers (env, time, nohup, nice, timeout,
    stdbuf, as-role.sh ROLE, heavy.sh), and the directories it runs in."""
    index = 0
    while index < len(words) and is_assignment(words[index]):
        check_assignment(words[index].text)
        index += 1
    texts = [word.text for word in words]
    while index < len(words):
        name = os.path.basename(texts[index])
        if name == "env":
            index, dirs = skip_env(words, index + 1, dirs)
        elif name in PLAIN_WRAPPERS:
            index = skip_wrapper_options(texts, index + 1, name)
        elif name in {"as-role.sh", "heavy.sh"}:
            index += 2 if name == "as-role.sh" else 1
        else:
            break
    return index, dirs


def man_runs(text: str) -> bool:
    """True when a man option names a program to run (-H, -P, --html, --pager, or a prefix of them)."""
    if text.startswith("--"):
        name = text[2:].split("=", 1)[0]
        return bool(name) and ("html".startswith(name) or "pager".startswith(name))
    return text.startswith("-") and bool(set(text[1:]) & {"H", "P"})


def check_program(program: str, texts: list[str]) -> None:
    """Refuse a program that runs a command string the guard cannot read, or changes git's environment."""
    if program in COMPOUND:
        raise NotPlain(f"a compound command ({program} ...)")
    if program in RUNNERS:
        raise NotPlain(f"{program} runs a command the guard cannot read")
    if program in ALL_SHELLS and (len(texts) < 2 or texts[1].startswith(("-", "+"))):
        raise NotPlain(f"{program} reads its commands from a string or stdin")
    if program == "find" and {"-exec", "-execdir", "-ok", "-okdir"} & set(texts):
        raise NotPlain("find -exec runs a command")
    if program == "rg" and any(text == "--pre" or text.startswith("--pre=") for text in texts):
        raise NotPlain("rg --pre runs a command")
    if program == "man" and any(man_runs(text) for text in texts[1:]):
        raise NotPlain("man -H/-P/--html/--pager runs a command")
    if program == "gh" and texts[1:2] == ["alias"]:
        raise NotPlain("gh alias defines a command")
    if program in DECLARERS:
        for text in texts[1:]:
            if not text.startswith("-"):
                check_assignment(text if "=" in text else text + "=")


# What the reason of a refusal calls text that may_end_early finds (refuse_not_plain then explains the escape).
HIDDEN_TEXT = "text that can hide git"


def git_risk(text: str) -> str:
    """What text is when a program that runs it may run git ("text naming git" or HIDDEN_TEXT), else empty."""
    if GIT_TEXT.search(text + " "):
        return "text naming git"
    return HIDDEN_TEXT if may_end_early(text) else ""


def other_program(words: list[Word], targets: list[Word], dirs: set[str]) -> list[tuple[list[str], set[str]]]:
    """For a program the guard does not know: every word git (or git-<name>) starts a git command, since
    the program may run it; text naming git before it, or in its input, is refused."""
    program = words[0].text if words else ""
    for risk in [git_risk(target.text) for target in targets if target.quoted]:
        if risk:
            raise NotPlain(f"{program or 'a command'} reads {risk}, which it may run")
    for position, word in enumerate(words):
        name = os.path.basename(word.text).lower()
        if name == "git" or name.startswith("git-"):
            return [(git_argv([word.text for word in words[position:]]), dirs)]
        if word.glob and glob_names_git(word.text):
            raise NotPlain(f"a glob that may match git ({word.text})")
        if GIT_TEXT.search(word.text):
            raise NotPlain(f"{program} is given text naming git, which it may run")
    return []


# A character class in a glob set, such as [:alpha:], [=g=] or [.g.], and a negated set without classes.
GLOB_CLASS = re.compile(r"\[([:=.])[^\[\]]*\1\]")
NEGATED_SET = re.compile(r"\[[!^]\]?[^\[\]]*\]")
GIT_LETTERS = set("gitGIT")
# The classes of bash, and which letters of git each one holds (none for those that are not in CLASS_LETTERS).
KNOWN_CLASS = re.compile(r"\[:(alnum|alpha|ascii|blank|cntrl|digit|graph|lower|print|punct|space|upper|word|xdigit):\]")
CLASS_LETTERS = {"lower": set("git"), "upper": set("GIT")}
CLASS_LETTERS.update(dict.fromkeys(("alpha", "alnum", "ascii", "graph", "print", "word"), GIT_LETTERS))


def glob_names_git(word: str, bash_sets: bool = True) -> bool:
    """True when a glob may match git in any case: the last path part of word, read as fnmatch does, or
    (bash_sets) as bash does."""
    pattern = os.path.basename(word)
    return glob_reads_git(pattern, fnmatch_part) or (bash_sets and glob_reads_git(pattern, bash_part))


def glob_reads_git(pattern: str, read_part) -> bool:
    """True when pattern may match git in any case, in one pass; read_part gives the end of the part at an index
    and the letters it matches. spots holds how many letters of git the pattern read so far can have matched;
    each part other than * adds one to all of them, so at most four such parts are read. A part with no letters
    given (None) cannot be read for sure, so it counts as a match."""
    index, spots = 0, {0}
    while index < len(pattern) and spots:
        if pattern[index] == "*":
            spots = set(range(min(spots), 4))
            index += 1
        else:
            index, letters = read_part(pattern, index)
            if letters is None:
                return True
            spots = {spot + 1 for spot in spots if spot < 3 and "git"[spot] in letters}
    return 3 in spots


def fnmatch_part(pattern: str, index: int) -> tuple[int, set[str]]:
    """The part of a glob at index as fnmatch reads it in lower case: (the index after it, the letters of git)."""
    end = index + 1
    if pattern[index] == "[":  # a set ends at the first ] after its first character
        close = pattern.find("]", index + (3 if pattern.startswith("!", end) else 2))
        end = close + 1 if close > 0 else end
    part = pattern[index:end].lower()
    return end, {letter for letter in "git" if fnmatch.fnmatchcase(letter, part)}


def bash_part(pattern: str, index: int) -> tuple[int, set[str] | None]:
    """The part of a glob at index as bash reads it: (the index after it, the letters of git, in any case), or None
    for the letters of a set that bash_set cannot read for sure."""
    char, end = pattern[index], index + 1
    if char == "?":
        return end, set("git")
    if char == "[":
        end, letters = bash_set(pattern, end)
        return end, None if letters is None else {letter.lower() for letter in letters}
    if char == "\\" and end < len(pattern):
        char, end = pattern[end], end + 1
    return end, {char.lower()}


def bash_set(pattern: str, index: int) -> tuple[int, set[str] | None]:
    """The set after the [ before index: (the index after its ], which of gitGIT it matches). ! and ^ negate it; a ]
    at its start, and a character after a backslash, are members. A [ that never closes is a plain character.
    Letters None: the set has a [: [= or [. that does not start a known class. How bash reads it depends on its
    version and the locale."""
    opened = index
    negated = pattern[index : index + 1] in ("!", "^")
    index += negated
    start, found = index, set()
    while index < len(pattern):
        if pattern[index] == "]" and index > start:
            return index + 1, GIT_LETTERS - found if negated else found
        known = KNOWN_CLASS.match(pattern, index)
        if known:
            found |= CLASS_LETTERS.get(known.group(1), set())
            index = known.end()
            continue
        low, index = set_member(pattern, index)
        high = low
        if low and pattern.startswith("-", index) and index + 1 < len(pattern) and pattern[index + 1] != "]":
            high, index = set_member(pattern, index + 1)
        if not low or not high:
            return index, None
        found |= {letter for letter in GIT_LETTERS if low <= letter <= high}
    return opened, set()


def set_member(pattern: str, index: int) -> tuple[str, int]:
    """One character of a set (plain, or after a backslash) and the index after it; empty for a [ before : = or ."""
    if pattern[index] == "\\" and index + 1 < len(pattern):
        index += 1
    unsure = pattern[index] == "[" and pattern[index + 1 : index + 2] in (":", "=", ".")
    return "" if unsure else pattern[index], index + 1


def git_argv(texts: list[str]) -> list[str]:
    """A git command's argv, with git-<name> read as git <name>."""
    name = os.path.basename(texts[0]).lower()
    return ["git", name[4:]] + texts[1:] if name.startswith("git-") else ["git"] + texts[1:]


def git_invocations(commands: list[Simple], cwd: str) -> list[tuple[list[str], set[str]]]:
    """The git commands of a plain command line, each with the directories it may run in; refuses
    (NotPlain) what may run text the guard cannot read."""
    found: list[tuple[list[str], set[str]]] = []
    where, previous, tainted = Directories(cwd), "", ""  # tainted: the git_risk of the text in this pipeline
    for command in commands:
        index, dirs = unwrap(command.words, where.dirs)
        words = command.words[index:]
        texts = [word.text for word in words]
        program = os.path.basename(texts[0]).lower() if texts else ""
        tainted = tainted if previous == "|" else ""
        if words and words[0].glob:
            raise NotPlain(f"a glob as the command name ({texts[0]})")
        check_program(program, texts)
        if program in DIR_PROGRAMS:
            if "|" in {previous, command.op}:
                raise NotPlain(f"a {program} in a pipeline")
            where.change(program, words[1:], previous)
        elif program == "git" or program.startswith("git-"):
            found.append((git_argv(texts), dirs))
        elif program and program not in TEXT_PROGRAMS:
            if tainted:
                raise NotPlain(f"{tainted} is piped into {program}, which may run it")
            found += other_program(words, command.targets, dirs)
        is_git = program == "git" or program.startswith("git-")  # its own words are no text for the next program
        passed_on = command.targets if is_git else command.words + command.targets
        tainted = tainted or git_risk(" ".join(word.text for word in passed_on))
        previous = command.op
        where.after(command.op)
    return found


def guard_on(config: dict) -> bool:
    """The git check is on unless the project's config says "guard": false."""
    return config.get("guard") is not False


def git_refuse(command: str, why: str) -> None:
    """Refuse a git command that a stop condition forbids."""
    shown = command if len(command) <= 200 else command[:200] + " ..."
    refuse(f"'{shown}' is refused: it {why}, which is a stop condition; ask the owner to run it")


def refuse_not_plain(command: str, reason: str) -> None:
    """Refuse a command that names git, or can hide it, but is not a plain command line."""
    first = command.strip().splitlines()[0][:120] if command.strip() else command
    if HIDDEN_TEXT in reason or not spells_git(command):
        refuse(
            f"'{first}' is refused: it has a $' and an escape such as \\0, \\x or \\c@ ({reason}). Bash can end a"
            " $'...' string at such an escape, so the text can hide a git or gh command. Write the text without"
            " the escape, or write the script to a file with the Write tool and run the file. Or ask the owner to"
            " run it"
        )
    joined = decoded_text(command)
    named = "it names git but" if literal_git(joined) else f"its pattern {git_glob(joined)[:80]} can match git, and it"
    refuse(
        f"'{first}' is refused: {named} is not a plain command line ({reason}), so the guard"
        " cannot tell what it runs. Write it plainly: literal words joined by &&, ||, ;, | or newlines, no $"
        " or backtick expansions, braces, subshells, functions, aliases, eval or sh -c; a commit message as"
        " git commit -F - <<'EOF' (a quoted end word). Or ask the owner to run it"
    )


def git_split(tokens: list[str], dirs: set[str]) -> tuple[str, list[str], set[str], set[str]]:
    """(subcommand, its arguments, the directories git runs in, the global options that matter: "config"
    for -c/--config-env, "elsewhere" for --git-dir/--work-tree, "exec-path" for --exec-path=<dir>)."""
    index, flags, changes = 1, set(), []
    while index < len(tokens):
        token = tokens[index]
        name = token.split("=", 1)[0]
        if name in {"-c", "--config-env"}:
            flags.add("config")
        if name in {"--git-dir", "--work-tree"}:
            flags.add("elsewhere")
        if name == "--exec-path" and "=" in token:
            flags.add("exec-path")
        if token in GIT_GLOBAL_VALUE:
            value = tokens[index + 1] if index + 1 < len(tokens) else ""
            if token == "-C":
                changes.append(value)
                flags |= {"glob"} if GLOB_CHARS & set(value) else set()
            index += 2
        elif token.startswith("-"):
            index += 1
        else:
            break
    if changes:
        dirs = {os.path.normpath(os.path.join(directory, *changes)) for directory in dirs}
    if index >= len(tokens):
        return "", [], dirs, flags
    sub, rest = tokens[index].lower(), tokens[index + 1 :]
    if sub == "worktree" and rest[:1] == ["remove"]:
        sub, rest = "worktree remove", rest[1:]
    return sub, rest, dirs, flags


def resolve_long(sub: str, name: str) -> set[str]:
    """The options a long option name (maybe an abbreviation) may mean: itself when listed, else every
    listed option it is a prefix of; a --no- negation means none (they only turn things off)."""
    options = GIT_LONG[sub]
    if name in options:
        return {name}
    if name.startswith("no-"):
        return set()
    return {option for option in options if option.startswith(name)} or {name}


def git_parse(sub: str, args: list[str]) -> tuple[list[tuple[str, str]], list[str]]:
    """The options as (long name, value) pairs, every meaning of an abbreviation and every letter of a
    bundle expanded, and the positional arguments."""
    options: list[tuple[str, str]] = []
    positional: list[str] = []
    index = 0
    while index < len(args):
        token = args[index]
        index += 1
        if token in {"--", "--end-of-options"}:
            positional += args[index:]
            break
        if token.startswith("--"):
            name, eq, value = token[2:].partition("=")
            meanings = resolve_long(sub, name)
            if not eq and index < len(args) and any(GIT_LONG[sub].get(o) == "value" for o in meanings):
                value = args[index]
                index += 1
            options += [(option, value) for option in meanings]
        elif token.startswith("-") and len(token) > 1:
            for after, letter in enumerate(token[1:], start=2):
                option = GIT_SHORT[sub].get(letter, letter)
                kind = GIT_LONG[sub].get(option, "none")
                if kind in {"value", "optional"} and after < len(token):
                    options.append((option, token[after:]))
                    break
                if kind == "value":
                    options.append((option, args[index] if index < len(args) else ""))
                    index += 1
                else:
                    options.append((option, ""))
        else:
            positional.append(token)
    return options, positional


@functools.lru_cache(maxsize=None)
def current_branch(cwd: str) -> str:
    """The branch checked out in cwd ("HEAD" when detached), or empty outside a repository."""
    try:
        return subprocess.run(
            ["git", "-C", cwd, "rev-parse", "--abbrev-ref", "HEAD"],
            capture_output=True,
            text=True,
            check=True,
        ).stdout.strip()
    except (OSError, subprocess.CalledProcessError):
        return ""


@functools.lru_cache(maxsize=None)
def local_refs(cwd: str) -> tuple[frozenset[str], frozenset[str]]:
    """(the branch names, the tag names) of the repository in cwd, from one git show-ref."""
    try:
        lines = subprocess.run(["git", "-C", cwd, "show-ref"], capture_output=True, text=True).stdout.splitlines()
    except OSError:
        lines = []
    refs = [line.partition(" ")[2] for line in lines]
    heads = frozenset(ref[len("refs/heads/") :] for ref in refs if ref.startswith("refs/heads/"))
    tags = frozenset(ref[len("refs/tags/") :] for ref in refs if ref.startswith("refs/tags/"))
    return heads, tags


def names_base(ref: str, base: str) -> bool:
    """True when a ref as written in a refspec names the base branch (in any case)."""
    return ref.lower() in {base.lower(), f"heads/{base}".lower(), f"refs/heads/{base}".lower()}


def config_reads(args: list[str]) -> bool:
    """True when a git config command only reads (--get*, --list/-l, get, list)."""
    index = 0
    while index < len(args):
        arg = args[index]
        if arg in CONFIG_READS:
            return True
        if arg in CONFIG_VALUE:
            index += 2
        elif arg.startswith("-"):
            index += 1
        else:
            return arg in {"get", "list"}
    return False


def push_texts(options: list[tuple[str, str]], positional: list[str], base: str, command: str) -> list[tuple[str, str]]:
    """Refuse a push whose refspecs, as written, force, delete, tag or name the base branch; the
    (source, destination) pairs left for the checks that need git (destination empty when not given)."""
    repo_given = any(option == "repo" for option, _ in options)
    refspecs = positional if repo_given else positional[1:]
    pairs = []
    for spec in refspecs or ["HEAD"]:
        if spec == "tag":
            git_refuse(command, "pushes a tag (tag <name>)")
        if spec.startswith("+"):
            git_refuse(command, f"force-pushes ({spec})")
        if GLOB_CHARS & set(spec):
            git_refuse(command, f"pushes every ref a pattern matches, the base branch maybe included ({spec})")
        source, colon, destination = spec.partition(":")
        if colon and not source:
            git_refuse(command, f"deletes a remote branch ({spec})")
        for ref in (source, destination):
            if ref.lower().startswith(("refs/tags/", "tags/")):
                git_refuse(command, f"pushes a tag ({spec})")
            if names_base(ref, base):
                git_refuse(command, f"pushes the base branch {base} ({spec})")
        written = (destination or source).lower()
        if written.startswith("refs/") and not written.startswith("refs/heads/"):
            git_refuse(command, f"writes a remote ref that is not a branch ({spec})")
        pairs.append((source, destination))
    if len(refspecs) > MAX_REFSPECS:
        git_refuse(command, f"pushes {len(refspecs)} refspecs, more than the guard checks ({MAX_REFSPECS})")
    return pairs


def push_refs(pairs: list[tuple[str, str]], dirs: set[str], base: str, command: str, made: frozenset[str]) -> None:
    """Refuse a push of HEAD (or @) from a directory where the base branch is checked out or where the
    branch cannot be read, and a push of a name that is a tag (or one of made, the tags that the same line
    makes before the push) and not a branch."""
    for directory in sorted(dirs):
        heads, tags = local_refs(directory)
        for source, destination in pairs:
            ref = source
            if source in {"HEAD", "@"}:
                ref = current_branch(directory)
                if not ref:
                    git_refuse(command, f"pushes HEAD from {directory}, a directory the guard cannot read, so maybe"
                               " the base branch")
            if names_base(ref, base):
                git_refuse(command, f"pushes the base branch {base} ({source} in {directory})")
            for name in (ref, destination):
                if (name in tags or name in made) and name not in heads:
                    git_refuse(command, f"pushes a tag ({name})")


def rebase_branch(dirs: set[str], base: str, command: str) -> None:
    """Refuse a rebase of HEAD where the base branch is checked out."""
    for directory in sorted(dirs):
        if names_base(current_branch(directory), base):
            git_refuse(command, f"rewrites the base branch {base} (checked out in {directory})")


def check_rebase(options: list[tuple[str, str]], positional: list[str], dirs: set[str], base: str,
                 command: str) -> list:
    """Refuse a rebase whose rewritten branch, as written, is the base branch; the check of HEAD is left
    for later (it needs git)."""
    names = {option for option, _ in options}
    if names & REBASE_ACTIONS:
        return []
    wanted = 0 if "root" in names else 1
    branch = positional[wanted] if len(positional) > wanted else "HEAD"
    if branch not in {"HEAD", "@"}:
        if names_base(branch, base):
            git_refuse(command, f"rewrites the base branch {base}")
        return []
    return [functools.partial(rebase_branch, dirs, base, command)]


def check_git(tokens: list[str], dirs: set[str], base: str, made: set[str]) -> list:
    """Refuse a git command whose text hits a stop condition; returns the checks that need git itself (the
    branch checked out, the tags), which run after every text check. Adds the tag that it makes to made."""
    sub, args, dirs, flags = git_split(tokens, dirs)
    command = " ".join(tokens)
    if "config" in flags:
        git_refuse(command, "injects git config (-c/--config-env), which can run a command (aliases, pagers, ssh)")
    if "exec-path" in flags:
        git_refuse(command, "runs git commands from another directory (--exec-path)")
    if "glob" in flags:
        git_refuse(command, "runs in a directory a glob names (-C)")
    if "elsewhere" in flags and sub in {"push", "rebase"}:
        git_refuse(command, f"{sub}es another repository's branch (--git-dir/--work-tree), maybe the base")
    if sub == "config" and not config_reads(args):
        git_refuse(command, "writes git config (an alias or a hook can run any command)")
    if (sub == "submodule" and "foreach" in args) or (sub == "bisect" and "run" in args):
        git_refuse(command, f"runs a command string ({sub} {'foreach' if sub == 'submodule' else 'run'})")
    if sub == "filter-branch":
        git_refuse(command, "runs command strings (filter-branch)")
    if sub not in GIT_LONG:
        return []
    options, positional = git_parse(sub, args)
    for option, _ in options:
        if option in GIT_DANGER.get(sub, {}):
            git_refuse(command, GIT_DANGER[sub][option])
    if sub == "push":
        pairs = push_texts(options, positional, base, command)
        return [functools.partial(push_refs, pairs, dirs, base, command, frozenset(made))]
    if sub == "tag" and not TAG_READS & {option for option, _ in options}:
        made.update(positional[:1])
    if sub == "rebase":
        return check_rebase(options, positional, dirs, base, command)
    return []


def names_git(event: dict) -> bool:
    """True when a Bash call may run git (text_names_git on its command)."""
    if event.get("tool_name") != "Bash":
        return False
    return text_names_git(str((event.get("tool_input") or {}).get("command", "")))


def refuse_unparsable(command: str, why: str) -> None:
    """Refuse a command that the identity and scenario checks cannot parse."""
    first = command.strip().splitlines()[0][:120] if command.strip() else command
    refuse(f"'{first}' (and what follows) cannot be parsed by the guard ({why}); ask the owner to run it")


def refuse_hidden(command: str) -> None:
    """Refuse a command with a $'...' string that may end early: with "guard": false no other check does it, and
    the identity and scenario checks cannot read such a string in nested text."""
    if may_end_early(command):
        refuse_not_plain(command, HIDDEN_TEXT)


def parsed_segments(command: str) -> list[list[str]]:
    """segments(command), refusing the call when a command that names git cannot be parsed, or any command that is
    nested deeper than the guard reads."""
    try:
        return segments(command)
    except Unparsable:
        refuse_unparsable(command, "a quote it reads differently from bash could hide a git command")
    except RecursionError:
        refuse_unparsable(command, "it has more nested commands than the guard reads")
    return []


def check_git_stop_conditions(event: dict, config: dict, cwd: str) -> None:
    """Refuse a Bash call that names git unless it is a plain command line whose git commands hit no stop
    condition (unless "guard": false). Text checks run first; the checks that need git run once each."""
    if event.get("tool_name") != "Bash" or not guard_on(config):
        return
    base = str(config.get("base_branch") or "main")
    command = str((event.get("tool_input") or {}).get("command", ""))
    if not text_names_git(command):
        return
    try:
        lexer = PlainLexer(command)
        commands = lexer.run()
        if may_end_early(lexer.outside + command[lexer.outside_from :]):  # a body is judged by who reads it
            raise NotPlain(HIDDEN_TEXT)
        invocations = git_invocations(commands, cwd)
    except NotPlain as error:
        refuse_not_plain(command, str(error))
        return
    deferred = []
    made: set[str] = set()
    for tokens, dirs in invocations:
        deferred += check_git(tokens, dirs, base, made)
    for check in deferred:
        check()


# Targeted commands (#72): the runner forms a "targeted" entry may start with, and the flags that are safe
# after each, as {flag: "none" | "value" | "optional" | "count"} (a value that is the next word or follows
# "=", in its own word never starting with - or +; an optional one only attached, or a next word of digits;
# a count is a value from 1 to 256). Style "go": one or two dashes, -flag=value, no
# bundles; style "gnu": bundled short letters (-xvs, -kEXPR), --long and --long=value. A form ending in
# "<word>" needs one more plain word in the entry (a make target, an npm script). Every other flag, "--",
# and anything the runner would read as a setting is refused, so the lists stay small.
NO, VAL, OPT, COUNT = "none", "value", "optional", "count"
GO_TEST_FLAGS = {"-run": VAL, "-skip": VAL, "-count": VAL, "-v": NO, "-race": NO, "-short": NO, "-timeout": VAL,
                 "-failfast": NO, "-cover": NO, "-covermode": VAL, "-parallel": VAL, "-cpu": VAL, "-bench": VAL,
                 "-benchtime": VAL, "-benchmem": NO, "-json": NO, "-shuffle": VAL, "-tags": VAL}
GO_VET_FLAGS = {"-json": NO, "-tags": VAL}
GOFMT_FLAGS = {"-l": NO, "-d": NO, "-s": NO, "-e": NO, "-w": NO}
PYTEST_FLAGS = {"-k": VAL, "-m": VAL, "-x": NO, "-q": NO, "-v": NO, "-s": NO, "-l": NO, "-r": VAL, "-n": VAL,
                "--lf": NO, "--ff": NO, "--last-failed": NO, "--failed-first": NO, "--exitfirst": NO, "--quiet": NO,
                "--verbose": NO, "--maxfail": VAL, "--tb": VAL, "--durations": VAL, "--no-header": NO,
                "--showlocals": NO}
NODE_FLAGS = {"--silent": NO}
CARGO_TEST_FLAGS = {"-q": NO, "--quiet": NO, "-v": NO, "--verbose": NO, "--release": NO, "--lib": NO, "--bins": NO,
                    "--tests": NO, "--doc": NO, "--no-fail-fast": NO, "-p": VAL, "--package": VAL, "--test": VAL,
                    "--features": VAL, "-F": VAL, "--all-features": NO, "--no-default-features": NO,
                    "--workspace": NO, "-j": VAL, "--jobs": VAL, "--locked": NO, "--offline": NO}
CARGO_FMT_FLAGS = {"--check": NO, "--all": NO, "-p": VAL, "--package": VAL, "-q": NO, "--quiet": NO, "-v": NO,
                   "--verbose": NO}
MAKE_FLAGS = {"-j": OPT, "--jobs": OPT, "-k": NO, "--keep-going": NO, "-s": NO, "--silent": NO}
RUFF_CHECK_FLAGS = {"--fix": NO, "--diff": NO, "-q": NO, "--quiet": NO, "--statistics": NO, "--no-cache": NO}
RUFF_FORMAT_FLAGS = {"--check": NO, "--diff": NO, "-q": NO, "--quiet": NO, "--no-cache": NO}
# What a runner hands to the test binary after a separator: (separator, style, safe flags, plain words
# allowed). Anything else after the separator is refused, as is "--" for the other runners.
CARGO_HARNESS_FLAGS = {"--nocapture": NO, "--show-output": NO, "--test-threads": COUNT, "--exact": NO,
                       "--ignored": NO, "--include-ignored": NO, "-q": NO, "--quiet": NO}
GO_ARGS_FLAGS = {"-test.v": NO, "-test.run": VAL, "-test.count": VAL}
TEST_BINARY_ARGS = {("cargo", "test"): ("--", "gnu", CARGO_HARNESS_FLAGS, True),
                    ("go", "test"): ("-args", "go", GO_ARGS_FLAGS, False)}
GO_PACKAGE_FORMS = {("go", "test"), ("go", "vet")}
TARGETED_FORMS = [
    (("go", "test"), "go", GO_TEST_FLAGS), (("go", "vet"), "go", GO_VET_FLAGS), (("gofmt",), "go", GOFMT_FLAGS),
    (("pytest",), "gnu", PYTEST_FLAGS), (("python", "-m", "pytest"), "gnu", PYTEST_FLAGS),
    (("python3", "-m", "pytest"), "gnu", PYTEST_FLAGS), (("uv", "run", "pytest"), "gnu", PYTEST_FLAGS),
    (("npm", "test"), "gnu", NODE_FLAGS), (("pnpm", "test"), "gnu", NODE_FLAGS), (("yarn", "test"), "gnu", NODE_FLAGS),
    (("npm", "run", "<word>"), "gnu", NODE_FLAGS), (("pnpm", "run", "<word>"), "gnu", NODE_FLAGS),
    (("yarn", "run", "<word>"), "gnu", NODE_FLAGS),
    (("cargo", "test"), "gnu", CARGO_TEST_FLAGS), (("cargo", "fmt"), "gnu", CARGO_FMT_FLAGS),
    (("make", "<word>"), "gnu", MAKE_FLAGS),
    (("ruff", "check"), "gnu", RUFF_CHECK_FLAGS), (("ruff", "format"), "gnu", RUFF_FORMAT_FLAGS),
    (("uv", "run", "ruff", "check"), "gnu", RUFF_CHECK_FLAGS),
    (("uv", "run", "ruff", "format"), "gnu", RUFF_FORMAT_FLAGS),
]
INTERPRETERS = {"python", "python3", "node", "bun", "deno", "ruby", "perl", "php", "uv", "uvx", "pipx", "npx", "pnpx",
                "bunx", "java", "go"}
TARGETED_ENTRY = re.compile(r"^[A-Za-z0-9_./:@%+,= -]+$")
SAFE_DEVICES = {"/dev/null", "/dev/stdout", "/dev/stderr"}


def form_words(form: tuple) -> tuple:
    """The fixed words of a runner form (without a trailing <word>)."""
    return form[:-1] if form[-1] == "<word>" else form


def match_form(texts: list[str]) -> tuple | None:
    """The longest runner form (words, style, flags) whose fixed words start texts (the program by its
    basename), or None."""
    best = None
    for form, style, flags in TARGETED_FORMS:
        fixed = form_words(form)
        if len(texts) < len(fixed) or os.path.basename(texts[0]) != fixed[0]:
            continue
        if tuple(texts[1 : len(fixed)]) != fixed[1:]:
            continue
        if best is None or len(fixed) > len(form_words(best[0])):
            best = (form, style, flags)
    return best


def within(path: str, root: str) -> bool:
    """True when path, as written and with symlinks resolved, is root or below it."""
    pairs = ((os.path.normpath(path), os.path.normpath(root)), (os.path.realpath(path), os.path.realpath(root)))
    return all(candidate == top or candidate.startswith(top.rstrip("/") + "/") for candidate, top in pairs)


def positional_problem(word: Word, dirs: set[str], root: str, package: bool = False) -> str | None:
    """Why a word that is not a flag is not a plain path, package or pattern inside the project, or None.
    package: the word is a go package, which must be a relative path (., ./x, ./..., ..), not an import path."""
    text = word.text
    if not text:
        return "an empty argument"
    if text.startswith(("-", "+")):
        return f"{text} is not on the safe list"
    if package and text not in {".", ".."} and not text.startswith(("./", "../")):
        return f"{text} is an import path, which may name the standard library or a dependency (write ./{text})"
    if text.startswith("@"):
        return f"{text} is a response file (@file), which a runner may expand into options"
    if "=" in text:
        return f"{text} is a setting (VAR=value), which the runner reads as configuration"
    if re.search(r"[\s\x00-\x1f]", text):
        return f"'{text}' holds blanks or control characters"
    for directory in sorted(dirs):
        if not within(os.path.join(directory, text), root):
            return f"{text} is a path outside the project"
    return None


def value_problem(flag: str, kind: str, value: str, separate: bool, written: str = "") -> str | None:
    """Why the value of a flag is refused, or None: a separate word starting with - or + (pytest reads -p
    anywhere, cargo may read the word as its own option), or a count outside 1 to 256. written: the word
    as typed (a bundle such as -vk), when it differs from the flag."""
    if separate and value.startswith(("-", "+")):
        return f"{written or flag} {value}: a value in its own word may not start with - or + (attach it, {flag}=...)"
    if kind == COUNT and not (value.isdigit() and 1 <= int(value) <= 256):
        return f"{flag} takes a count from 1 to 256, not {value}"
    return None


def takes_next(kind: str, args: list[Word], index: int) -> bool:
    """True when a flag of this kind takes the word at index as its value: always for a value, for an
    optional value only when the word is digits."""
    return kind in {VAL, COUNT} or (kind == OPT and index < len(args) and args[index].text.isdigit())


def flag_problem(style: str, flags: dict, args: list[Word], index: int) -> tuple[str | None, int, list[str]]:
    """(why the flag at index is refused or None, the index after it and its value, the values it takes)."""
    text = args[index].text
    index += 1
    if text in {"--", "--end-of-options"}:
        return f"{text} passes what follows to the runner unchecked", index, []
    if style == "go" or text.startswith("--"):
        key, eq, value = text.partition("=")
        if style == "go" and key.startswith("--"):
            key = key[1:]
        kind = flags.get(key)
        if kind is None or (kind == NO and eq):
            return f"{text} is not on the safe list", index, []
        if eq:
            return value_problem(key, kind, value, False), index, [value]
        return next_value(text, kind, args, index)
    for after, letter in enumerate(text[1:], start=2):
        flag = "-" + letter
        kind = flags.get(flag)
        if kind is None:
            return f"{text} is not on the safe list ({flag})", index, []
        if kind != NO and after < len(text):
            return value_problem(flag, kind, text[after:], False), index, [text[after:]]
        if kind != NO:
            return next_value(flag, kind, args, index, "" if text == flag else text)
    return None, index, []


def next_value(flag: str, kind: str, args: list[Word], index: int,
               written: str = "") -> tuple[str | None, int, list[str]]:
    """flag_problem's result for a flag whose value, if any, is the next word (index); written: the word
    as typed when it is a bundle (-vk for -k), so the hint names the flag letter."""
    if kind in {VAL, COUNT} and index >= len(args):
        return (f"{written} needs a value for {flag}" if written else f"{flag} needs a value"), index, []
    if not takes_next(kind, args, index):
        return None, index, []
    value = args[index].text
    return value_problem(flag, kind, value, True, written), index + 1, [value]


def arguments_problem(style: str, flags: dict, args: list[Word], dirs: set[str], root: str,
                      max_positional: int = -1, tail: tuple | None = None, packages: bool = False) -> str | None:
    """Why the arguments after a runner form are refused (the first bad one), or None. max_positional caps
    the plain words (-1: no cap); tail is the form's TEST_BINARY_ARGS entry: after its separator the test
    binary's own safe list applies; packages: the plain words are go packages (positional_problem)."""
    index, positional, plain_ok = 0, 0, True
    while index < len(args):
        word = args[index]
        if word.glob:
            return f"{word.text} is a glob the shell expands"
        if tail and word.text == tail[0]:
            _, style, flags, plain_ok = tail
            tail, index, packages = None, index + 1, False
            continue
        if not plain_ok and not word.text.startswith("-"):
            return f"{word.text} after the test binary's separator is not on the safe list"
        if word.text.startswith("-") and word.text != "-":
            problem, after, values = flag_problem(style, flags, args, index)
            if problem:
                return problem
            if any(arg.glob for arg in args[index + 1 : after]):
                return f"{args[after - 1].text} is a glob the shell expands"
            for value in values:
                if value.startswith("@"):
                    return f"{value} is a response file (@file), which a runner may expand into options"
            index = after
            continue
        problem = positional_problem(word, dirs, root, packages)
        if problem:
            return problem
        positional += 1
        if 0 <= max_positional < positional:
            return f"{word.text} is a second target, which no \"targeted\" entry lists"
        index += 1
    return None


def redirect_problem(targets: list[Word], dirs: set[str], root: str) -> str | None:
    """Why an output redirection of a targeted command is refused (a file outside the project), or None."""
    for target in targets:
        if ">" not in target.op or target.text in SAFE_DEVICES:
            continue
        if target.op in {">&", "<&"} and (target.text.isdigit() or target.text == "-"):
            continue
        if any(not within(os.path.join(directory, target.text), root) for directory in dirs):
            return f"it writes {target.text}, outside the project"
    return None


def max_positional(form: tuple) -> int:
    """How many plain words a runner form takes: one target for make (a second one runs a target no entry
    lists), any number for the others (-1)."""
    return 1 if form == ("make", "<word>") else -1


def targeted_refusal(entry: str) -> str:
    """Why a "targeted" entry cannot become an allow rule; empty when it can."""
    if not entry.strip():
        return "it is empty"
    if not TARGETED_ENTRY.match(entry):
        return "it holds shell metacharacters, quotes or a wildcard (list the plain command prefix)"
    words = entry.split()
    if "/" in words[0]:
        return f"the program {words[0]} is a path (name the runner, such as \"make test\")"
    if words[0] == "git":
        return "git commands stay with the template's exact git rules and the git guard"
    found = match_form(words)
    if found is None:
        if words[0] in ALL_SHELLS:
            return f"{words[0]} is a shell, which runs any command string"
        if words[0] in {"npx", "pnpx", "bunx", "uvx", "pipx"}:
            return f"{words[0]} downloads and runs any package"
        if words[0] in INTERPRETERS and words[0] != "go":
            return f"{words[0]} is an interpreter, which runs any code (list a runner form, e.g. \"python -m pytest\")"
        return "not an accepted runner form (" + ", ".join(" ".join(form) for form, _, _ in TARGETED_FORMS) + ")"
    form, style, flags = found
    rest = [Word(text) for text in words[len(form_words(form)) :]]
    if form[-1] == "<word>":
        what = "target" if form[0] == "make" else "script"
        if not rest:
            return f"a bare runner: name the {what} (\"{entry} <{what}>\")"
        if rest[0].text.startswith(("-", "+", "@")):
            return f"the {what} after \"{' '.join(form_words(form))}\" must be a plain name, not {rest[0].text}"
    problem = arguments_problem(style, flags, rest, {"/project"}, "/project", max_positional(form),
                                packages=form in GO_PACKAGE_FORMS)
    return problem or ""


def targeted_forms(config: dict) -> list[tuple]:
    """The runner forms of the project's accepted "targeted" entries."""
    entries = config.get("targeted")
    if not isinstance(entries, list):
        return []
    forms = []
    for entry in entries:
        if isinstance(entry, str) and not targeted_refusal(" ".join(entry.split())):
            found = match_form(entry.split())
            if found and found not in forms:
                forms.append(found)
    return forms


def runner_named(text: str, forms: list[tuple]) -> bool:
    """True when text, quotes and backslashes removed, names the program of one of the runner forms as a
    word."""
    plain = re.sub(r"[\\'\"]", "", text)
    names = sorted({re.escape(form[0][0]) for form in forms})
    return bool(re.search(r"(?<![\w.-])(?:" + "|".join(names) + r")(?![\w.-])", plain))


def configured_argvs(config: dict) -> list[list[str]]:
    """The simple commands of fast_check and checks as argv lists: they have exact allow rules."""
    commands = [config.get("fast_check")]
    for check in config.get("checks") or []:
        commands.append(check.get("command") if isinstance(check, dict) else check)
    argvs = []
    for command in commands:
        if not isinstance(command, str):
            continue
        for part in re.split(r"\|\||&&|\|&|;|\||&", command):
            try:
                argv = shell_words(part, " \t\r\n")
            except ValueError:
                continue
            if argv:
                argvs.append(argv)
    return argvs


def toplevel(directory: str) -> str:
    """The root of the worktree that holds directory, or empty."""
    try:
        return subprocess.run(["git", "-C", directory, "rev-parse", "--show-toplevel"], capture_output=True,
                              text=True, check=True).stdout.strip()
    except (OSError, subprocess.CalledProcessError):
        return ""


def project_root(cwd: str, project: str) -> str:
    """The tree targeted commands must stay in: the worktree of cwd when it belongs to the project's
    repository, else the project directory."""
    main = main_root(project)
    if main and main_root(cwd) == main:
        return toplevel(cwd) or cwd
    return toplevel(project) or project


def command_problem(command: Simple, dirs: set[str], forms: list[tuple], configured: list[list[str]],
                    root: str) -> tuple[bool, str | None]:
    """(whether one simple command runs a targeted runner, why it is refused or None)."""
    texts = [word.text for word in command.words]
    index, dirs = unwrap(command.words, dirs)
    words = command.words[index:]
    rest = texts[index:]
    if not rest:
        return False, None
    program = os.path.basename(rest[0])
    if program in RUNNERS | ALL_SHELLS and runner_named(" ".join(rest[1:]), forms):
        return True, f"{program} runs a targeted runner the guard cannot check"
    found = match_form(rest)
    if found is None or found not in forms:
        return False, None
    for directory in sorted(dirs):
        if not within(directory, root):
            return True, f"it runs in {directory}, outside the project"
    problem = redirect_problem(command.targets, dirs, root)
    if problem or texts in configured:
        return True, problem
    if any(is_assignment(word) or os.path.basename(word.text) == "env" for word in command.words[:index]):
        return True, "variables set before it can change what the runner runs"
    if rest in configured:
        return True, None
    form, style, flags = found
    return True, arguments_problem(style, flags, words[len(form_words(form)) :], dirs, root, max_positional(form),
                                   TEST_BINARY_ARGS.get(form), form in GO_PACKAGE_FORMS)


# Builtins that set a variable (or where a program name resolves) for the commands after them in the line.
VARIABLE_SETTERS = {"read", "mapfile", "readarray", "getopts", "let", "hash"}


def sets_variables(command: Simple) -> str | None:
    """What in a simple command may set a variable a later runner reads (export, declare, typeset,
    readonly, local, read, mapfile, readarray, getopts, let, hash, printf -v, set -a or -o allexport, a
    bare assignment), or what may run or change something the guard cannot follow (builtin, command, eval,
    exec, source, ., and the other programs that run a command), or None."""
    texts = [word.text for word in command.words]
    if not texts:
        return None
    program = os.path.basename(texts[0])
    if program in DECLARERS | VARIABLE_SETTERS:
        return program
    if program == "printf" and any(text.startswith("-v") for text in texts[1:]):
        return "printf -v"
    if program == "set" and any(re.match(r"^[-+][A-Za-z]*a", text) or text == "allexport" for text in texts[1:]):
        return "set -a"
    if program in RUNNERS:
        return program
    if all(is_assignment(word) for word in command.words):
        return f"the assignment {texts[0]}"
    return None


def targeted_refuse(command: str, problem: str, forms: list[tuple]) -> None:
    """Refuse a targeted command, naming what is wrong and the runner forms."""
    shown = command if len(command) <= 200 else command[:200] + " ..."
    runners = ", ".join(sorted({" ".join(form_words(form[0])) for form in forms}))
    refuse(
        f"'{shown}' is refused: {problem}. A targeted command ({runners}) takes plain paths, packages and test"
        " patterns inside the project and the flags on its runner's safe list (README: Targeted commands);"
        " ask the owner to run it"
    )


def targeted_config(cwd: str, project: str) -> tuple[dict, list[tuple]] | None:
    """(the config, the runner forms to check) when the project's .dev-loop.json has "targeted", else None.
    The file named by DEV_LOOP_CONFIG or in the project directory is read first, so a project without the
    key starts no git process; a file that holds "targeted" but does not parse checks every form."""
    text = None
    for path in (os.environ.get("DEV_LOOP_CONFIG") or os.path.join(project, ".dev-loop.json"), None):
        try:
            with open(path or config_path(project), encoding="utf-8", errors="replace") as handle:
                text = handle.read()
            break
        except OSError:
            continue
    if text is None or '"targeted"' not in text:
        return None
    try:
        config = json.loads(text)
    except ValueError:
        return {}, list(TARGETED_FORMS)
    if not isinstance(config, dict):
        return {}, list(TARGETED_FORMS)
    return config, targeted_forms(config)


def check_targeted(event: dict, cwd: str) -> None:
    """Refuse a Bash call that runs a runner of the project's "targeted" forms with an argument that is not
    a plain path, package or pattern inside the project, or a flag on that runner's safe list, or in a line
    that may set a variable the runner reads. A command line naming such a runner that is not plain is
    refused too. Only with "targeted" in .dev-loop.json."""
    if event.get("tool_name") != "Bash":
        return
    command = str((event.get("tool_input") or {}).get("command", ""))
    if not runner_named(command, TARGETED_FORMS):
        return
    forms: list[tuple] = []
    try:
        project = os.environ.get("CLAUDE_PROJECT_DIR") or cwd
        found = targeted_config(cwd, project)
        if found is None:
            return
        config, forms = found
        if not forms or not runner_named(command, forms):
            return
        root = project_root(cwd, project)
        commands = PlainLexer(command).run()
        where, previous = Directories(cwd), ""
        configured = configured_argvs(config)
        runs, setter = False, None
        for simple in commands:
            index, _ = unwrap(simple.words, where.dirs)
            texts = [word.text for word in simple.words[index:]]
            program = os.path.basename(texts[0]) if texts else ""
            if program in DIR_PROGRAMS:
                if "|" in {previous, simple.op}:
                    raise NotPlain(f"a {program} in a pipeline")
                where.change(program, simple.words[index + 1 :], previous)
            else:
                setter = setter or sets_variables(simple)
                targeted, problem = command_problem(simple, where.dirs, forms, configured, root)
                runs = runs or targeted
                if problem:
                    targeted_refuse(command, problem, forms)
            previous = simple.op
            where.after(simple.op)
        if runs and setter:
            targeted_refuse(command, f"{setter} in the same line can set a variable the runner reads or change"
                            " where it runs", forms)
    except NotPlain as error:
        targeted_refuse(command, f"it is not a plain command line ({error})", forms or TARGETED_FORMS)
    except Exception as error:  # fail closed: a crash (exit 1) would let the command run unchecked
        if in_loop_project():
            refuse(f"cannot check this command against the targeted runners ({type(error).__name__}); ask the"
                   " owner to run it")


def read_event(raw: bytes) -> dict | None:
    """The PreToolUse event, or None when it is not a JSON object. An unreadable event (truncated, not
    UTF-8) is refused when its text names git and the project has .dev-loop.json: a hook that lets it pass
    would let an unchecked git command run."""
    try:
        event = json.loads(raw.decode("utf-8"))
    except ValueError:  # UnicodeDecodeError is one
        event = None
    if isinstance(event, dict):
        tool_input = event.get("tool_input")
        if tool_input is not None and not isinstance(tool_input, dict):
            event["tool_input"] = {"command": str(tool_input)}  # a string or list: read it as the command
        return event
    project = os.environ.get("CLAUDE_PROJECT_DIR") or os.getcwd()
    if text_names_git(raw.decode("utf-8", errors="replace")) and os.path.isfile(config_path(project)):
        refuse("cannot read this tool call (the hook event is not valid JSON) and it names git;"
               " ask the owner to run it")
    return None


def main() -> None:
    """Read the PreToolUse event and refuse what the scenario store and identity mode do not allow."""
    if sys.argv[1:2] == ["--scenarios-dir"]:
        cwd = sys.argv[2] if len(sys.argv) > 2 else os.getcwd()
        print(scenarios_dir(load_config(cwd), cwd))
        return
    if sys.argv[1:2] == ["--targeted-check"]:
        for entry in sys.argv[2:]:
            print(f"{entry}\t{targeted_refusal(entry)}")
        return
    chunks: list[bytes] = []
    signal.signal(signal.SIGALRM, overtime)
    signal.setitimer(signal.ITIMER_REAL, GUARD_SECONDS)
    try:
        read_stdin(chunks)
        event = read_event(b"".join(chunks))
        if event is not None:
            check_event(event, sys.argv[1:2] == ["--git-only"])
    except SystemExit:  # refuse() and the normal exits keep their code
        raise
    except BaseException as error:  # fail closed: a crash or an interrupt would let the command run unchecked
        fail_closed(chunks, type(error).__name__)
        raise


def overtime(_signal: int, _frame: object) -> None:
    """Refuse the call when the check takes more than GUARD_SECONDS, whatever its text: a hook that Claude
    Code stops at the timeout of hooks.json may not block the call. Nothing in a project without a config."""
    if in_loop_project() or os.path.isfile(config_path(os.getcwd())):
        refuse(f"the check of this tool call took more than {GUARD_SECONDS} seconds, so the guard cannot tell what"
               " runs. Write a shorter, plain command, and put long text in a file with the Write tool; or ask the"
               " owner to run it")


def read_stdin(chunks: list[bytes]) -> None:
    """Append the event on stdin to chunks as it arrives, so an error while reading leaves what was read."""
    while True:
        chunk = os.read(sys.stdin.fileno(), 65536)
        if not chunk:
            return
        chunks.append(chunk)


def fail_closed(chunks: list[bytes], error: str) -> None:
    """Refuse the call after an unexpected error when the project has .dev-loop.json and the event read so
    far may name git or a targeted runner, or nothing was read; return otherwise, for the caller to re-raise.
    A failure of the text test itself counts as naming them."""
    try:
        raw = b"".join(chunks)
        named = not raw or raw_may_name_git(raw) or runner_named(raw.decode("utf-8", "replace"), TARGETED_FORMS)
    except BaseException:  # fail closed
        named = True
    if named and in_loop_project():
        refuse(f"cannot check this tool call ({error}): the guard failed while it read the call, so it cannot tell"
               " what runs. Write a shorter, plain command, and put long text in a file with the Write tool; or"
               " ask the owner to run it")


def raw_may_name_git(raw: bytes) -> bool:
    """True when the raw event may name git: a plain text test that cannot fail on any input (a \\u escape
    or an ANSI-C string may spell it, so they count; quotes, backslashes, braces, commas and $ do not)."""
    text = raw.decode("utf-8", errors="replace").lower().replace("\\\\\\n", "")
    return "\\u" in text or "$'" in text or "git" in re.sub(r"[\\'\"{},$]", "", text)


def in_loop_project() -> bool:
    """True when the session's project has a .dev-loop.json (or DEV_LOOP_CONFIG names one); True when that
    cannot be told."""
    try:
        project = os.environ.get("CLAUDE_PROJECT_DIR") or os.getcwd()
        return os.path.isfile(os.environ.get("DEV_LOOP_CONFIG") or os.path.join(project, ".dev-loop.json"))
    except Exception:  # fail closed
        return True


def identities_on(config: dict) -> bool:
    """True when the config has at least one identity with a type."""
    identities = config.get("identities")
    return isinstance(identities, dict) and any(isinstance(v, dict) and v.get("type") for v in identities.values())


def hidden_text_matters(config: dict, cwd: str) -> bool:
    """True when the git check is off ("guard": false) but an identity or scenario check follows. The scenario
    check reads the config of the project directory (scenario_hit), so that one counts too."""
    if not guard_on(config) and (identities_on(config) or scenarios_on(config)):
        return True
    base = project_dir(cwd)
    project = config if base == cwd else load_config(base)
    return not guard_on(project) and scenarios_on(project)


def check_event(event: dict, git_only: bool) -> None:
    """Refuse what the scenario store, the git stop conditions and identity mode do not allow."""
    cwd = event.get("cwd") or os.environ.get("CLAUDE_PROJECT_DIR") or os.getcwd()
    check_targeted(event, cwd)
    if git_only and not names_git(event):
        return
    config = load_config(cwd)
    if not git_only:
        if event.get("tool_name") == "Bash" and hidden_text_matters(config, cwd):
            refuse_hidden(str((event.get("tool_input") or {}).get("command", "")))
        check_scenarios(event, config, cwd)
    loop_dir = project_dir(cwd) if names_git(event) else ""
    if loop_dir and os.path.isfile(config_path(loop_dir)):
        check_git_stop_conditions(event, config if loop_dir == cwd else load_config(loop_dir), cwd)
    if git_only:
        return
    if not identities_on(config):
        return
    tool, tool_input = event.get("tool_name", ""), event.get("tool_input", {}) or {}
    patterns = secret_patterns(config)
    if tool != "Bash":
        for path in tool_paths(tool_input):
            if any(pattern in path for pattern in patterns):
                refuse("role credentials are off limits to agents")
        return
    command = str(tool_input.get("command", ""))
    if any(pattern in command for pattern in patterns):
        refuse("role credentials are off limits to agents")
    agent_type = event.get("agent_type") or ""
    roles = agent_roles(config, agent_type)
    who = f"agent {agent_type}" if agent_type else "the main session"
    for tokens in parsed_segments(command):
        check_segment(tokens, roles, who)


if __name__ == "__main__":
    main()
