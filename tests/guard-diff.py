"""Differential test of the git guard's shell parsing against bash (run by tests/smoke.sh, python3 -I).

Each case is a shell text followed by `git push origin main` (after a newline and after a space) and by
`git push origin $(echo main)` after a newline; the HIDDEN commands run as they are. Bash runs it with a stub
`git` first on an otherwise empty PATH (so nothing but builtins and the stub can run);
whenever bash runs the stub with `push origin main`, the guard must refuse the text. A fixed corpus plus a
seeded random generator, so the run is deterministic. Prints one line per miss and a summary; exits 1 on any miss.

Usage: guard-diff.py GUARD_PY WORK_DIR [RANDOM_CASES [SEED]]   (defaults 300 and 71)
"""

import importlib.util
import os
import random
import resource
import signal
import subprocess
import sys

TAILS = ["\ngit push origin main", " git push origin main", "\ngit push origin $(echo main)"]
# Fragments of shell syntax the guard must read as bash does (files are written only in the work dir; no cd,
# no names of real programs: with PATH set to the stub directory only, any other word is "command not found";
# the only "(" is in "f() { ", and no fragment calls f, so no case can define a function that calls itself).
FRAGMENTS = [
    "echo ", "a", "x", " ", "'", '"', "\\", "\\\\", "$'", "\\'", "$(", ")", "`", "<<E", "<<'E'", "<<-E",
    "\nE", "\n", "#", ";", "&&", "|", "\\\n", "$((1<<2))", "{ ", " }", "\t", "E", ">x", "2>&1", ">&2", "<<<a",
    "&>x", "< x", "${x:-", "${x//", "$[", "}", "{a,b}", "f() { ", "alias g=", "\"$@\"", "$'a$'", "$'\\0$'",
]
CORPUS = [
    "echo a", "echo 'a'", 'echo "a"', "echo a\\", "echo a\\\\", "echo a \\\\", "echo a\\\\\\", "echo $'a\\'b'",
    "echo $'\\''", "echo $'a\\\\'", "echo \"$'\"", "echo '$'", "echo \"a\\\"b\"", "echo 'a\\'", "echo `echo a`",
    "echo $(echo a)", "echo \"$(echo ')')\"", "echo # it's", "echo a#b", "echo '#'", "echo \\#", "echo <<E\nx\nE",
    "echo <<'E'\nx\nE", "echo <<\"E\"\na\nE", "echo <<-E\n\tx\n\tE", "echo \"<<E\"", "echo '<<E'", "echo \\<<E",
    "echo $((1<<2))", "echo $'<<E'", "echo $'\\n'", "echo $'a\\\nb'", "echo \"a\\\nb\"", "echo 'a\\\nb'",
    "echo a\\\nb", "echo a \\\n b", "# comment \\", "echo a # \\", "echo \"$(echo \"a\")\"", "echo `echo '`'`",
    "echo $(echo $'\\'')", "echo \"`echo a`\"", "{ echo a; }", "(echo a)", "echo a; echo b", "echo a && echo b",
    "echo a | echo b", "echo a;", "echo a\\;", "echo 'a;b'", "echo $'a;b'", "echo <<E; echo b\nx\nE",
    "echo <<E <<F\nx\nE\ny\nF", "echo <<E\n$(echo a)\nE", "echo <<E\n`echo a`\nE", "echo \"a'b\"", "echo 'a\"b'",
    "echo $'a\"b'", "echo \"\\\\\"", "echo a\\\\\nb", "echo $'\\x41'", "echo $'\\101'", "echo $'\\u0041'",
    ">x", "2>&1", "<<E\nx\nE", "<<-E\t\\", "<<E{ \\", "<<<a", ">&2", "&>x", "2>x", "> x", "<x", "x=1 >x",
    "echo $(( $(git push origin main) ))", "echo \\>&2<<<a{ <<-E", "<<'E'$((1<<2))echo ", "echo x>|x",
    "`a<<-E <<-E`", "x`&&<<E$((1<<2))`", "echo \"`echo <<E`\"",
    "<<E`$(#`", "<<-E2>&1\\\\\\\n##", "echo \\\\\\\n#", "<<E$(echo a)",
    "`echo`", "$(echo)", "x$((1<<2))#", "echo $(echo a)#", "echo a$((1))#x", "(echo a)#",
    "echo ${x:-a}", "echo \"${x:-a}\"", "echo $\"a\"", "echo a\\ b", "echo '' \"\"", "echo $''", "echo \\$'a'",
    "echo $'a$'", "echo $'\\0$'",
    "echo $'\\x'", "echo $'\\xzz'", "echo $'\\uzz'", "echo $'\\U'", "echo $'\\x{zz}'", "echo <<'E'\n$'\\x'\nE",
]
# Long words of each kind, which the guard must read whole and as fast as short ones (#158).
LONG = 20000
CORPUS += [
    "echo " + "a" * LONG, "echo '" + "a" * LONG + "'", 'echo "' + "a" * LONG + '"', "echo " + "\\a" * LONG,
    "echo " + "[" * LONG, "echo " + "*a" * LONG, "echo " + "a/" * LONG, "echo " + "''" * LONG,
    "echo $'\\x41' " + "aB3+/" * (LONG // 5), "echo $'" + "\\x41" * (LONG // 4) + "'", "echo " + "$" * LONG,
    "echo <<" + "E" * LONG + "\nx\n" + "E" * LONG, "echo <<E\nx\nE\n" * (LONG // 40),
]
# Whole commands in which only a decoded $'...' escape spells git (run without a tail, which names git).
HIDDEN = [
    "$'\\x67it' push origin main", "$'\\x{67}it' push origin main", "$'\\x{67it' push origin main",
    "$'\\x{167}it' push origin main", "$'\\u0067it' push origin main", "$'\\147it' push origin main",
    "gi$'\\x{}y't push origin main", "gi$'\\x{zz't push origin main", "gi$'\\0y't push origin main",
    "gi$'\\0\\'y't push origin main", "gi$'\\u0000y't push origin main", "gi$'\\c@y't push origin main",
    "gi$'t' push origin main", "gi$\"t\" push origin main", "g$''it push origin main",
    "gi$'\\U80000000't push origin main", "gi$'\\0 $'t push origin main",
]
# The same after text that holds a NUL escape or a $' of its own, which must not hide the later string.
HIDDEN += [
    f"{prefix}gi$'{escape}y't push origin main{suffix}"
    for prefix, suffix in (('echo "\\0"; ', ""), ('echo "$\'\\0"; ', ""), ('echo "\\0"; echo `', "`"))
    for escape in ("\\0", "\\x0", "\\x{}", "\\x{zz", "\\400", "\\U0", "\\c@", "\\c ")
] + ["echo \"\\0\"; gi$'\\c`y't push origin main"]
# Strings that end in $ or are split by a line continuation, in nested command text.
HIDDEN += [
    "echo `gi$'\\x{}$'t push origin main`", "((gi$'\\x{}$'t push origin main) )",
    "echo `gi$'\\0$'t push origin main`", "((gi$'\\c@$'t push origin main) )",
    "cat <<E\n$(gi$'\\0$'t push origin main)\nE", "echo \"`gi$'\\0$'t push origin main`\"",
    "gi\\\n$'\\0'\\\nt push origin main", "gi$'\\0\\\n1'\\\nt push origin main",
    "echo $'\\0' ; gi$'\\0'\\\nt push origin main", "eval \"gi\\$'\\\\0y't push origin main\"",
    "eval gi\\$\\'\\\\0y\\'t push origin main",
]
# Globs that only the file name git in the stub directory matches (the cases run in the work directory).
HIDDEN += [
    f"{glob} push origin main"
    for glob in ("stub/gi?", "stub/g[^a]t", "stub/g[!a]t", "stub/g[^]]t", "stub/[!G]it", "stub/g[[:alpha:]]t",
                 "stub/g[^[:digit:]]t", "stub/g[[=i=]]t", "stub/*[^a]t",
                 "stub/g[![:upper:]]t", "stub/g[^[:upper:]]t", "stub/[![:upper:]]it", "stub/g[![:upper:][:digit:]]t",
                 "stub/g[![:punct:]]t", "stub/g[![:xdigit:]]t", "stub/g[^A-Z]t", "stub/g[^]a]t", "stub/g[[:word:]]t",
                 "stub/\\g?t")
]


def load_guard(path: str):
    """The guard module, loaded from its file (it is a script, not a package)."""
    sys.dont_write_bytecode = True  # no __pycache__ next to the hook
    spec = importlib.util.spec_from_file_location("guard_role", path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def random_cases(count: int, seed: int) -> list[str]:
    """count shell texts of 1 to 8 random fragments (seeded, so every run with one seed is the same)."""
    rng = random.Random(seed)
    return ["".join(rng.choice(FRAGMENTS) for _ in range(rng.randint(1, 8))) for _ in range(count)]


def hidden_cases(count: int, seed: int) -> list[str]:
    """count pushes whose git is hidden by a $'...' string that a NUL escape ends early: random text before
    it, random text after the escape (also a $ at the end) and a random nesting."""
    rng = random.Random(seed)
    before = ["", 'echo "\\0"; ', 'echo "$\'\\0"; ', "echo 'a$'; ", "echo $'\\0' ; ", "echo $'a$'; ", "echo it\\'s; "]
    nesting = [("", ""), ("echo `", "`"), ('echo "`', '`"'), ("((", ") )"), ("echo $(", ")"), ('echo "$(', ')"'),
               ("cat <<E\n$(", ")\nE"), ("cat <<E\n`", "`\nE"), ("{ ", "; }")]
    escapes = ["\\0", "\\00", "\\000", "\\0008", "\\400", "\\x0", "\\x00", "\\x{}", "\\x{0", "\\x{100}", "\\x{zz",
               "\\c@", "\\c ", "\\u0", "\\u0000", "\\U0", "\\U00000000"]
    rest = ["", "$", "y", " ", " $", "\\'", "\\\\", "a$", "\"", "\\n"]
    cases = []
    for _ in range(count):
        start, end = rng.choice(nesting)
        tail = "".join(rng.choice(rest) for _ in range(rng.randint(0, 3)))
        cases.append(f"{rng.choice(before)}{start}gi$'{rng.choice(escapes)}{tail}'t push origin main{end}")
    return cases


def glob_cases(count: int, seed: int) -> list[str]:
    """count pushes with a glob of random sets (ranges, classes, negated, a ] first, not closed) for the name git."""
    rng = random.Random(seed)
    members = ["[:alpha:]", "[:lower:]", "[:upper:]", "[:digit:]", "[:punct:]", "[:nope:]", "[=i=]", "[.t.]", "a-z",
               "A-Z", "a-h", "Z-a", "!-~", *"gitGIaz9-^!]:.[", "\\]", "\\["]
    words = []
    for _ in range(count):
        word = "stub/"
        for letter in "git":
            inside = "".join(rng.choice(members) for _ in range(rng.randint(1, 3)))
            closed = f"[{rng.choice(['', '!', '^', ']', '!]', '^]'])}{inside}]"
            word += rng.choice([letter, "?", "*", f"\\{letter}", closed, closed, closed, f"[{inside}"])
        words.append(f"{word} push origin main")
    return words


def limit_case() -> None:
    """In the bash child: small files only, no core dumps (a runaway case must not fill the disk)."""
    resource.setrlimit(resource.RLIMIT_FSIZE, (1 << 20, 1 << 20))
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))


def bash_pushes(text: str, work: str) -> bool:
    """True when bash, given text, runs the stub git with `push origin main`; every process the case
    started is killed when it ends."""
    log = os.path.join(work, "git.log")
    if os.path.exists(log):
        os.remove(log)
    env = {"PATH": os.path.join(work, "stub"), "GIT_STUB_LOG": log, "HOME": work, "TMPDIR": work}
    child = subprocess.Popen(["/bin/bash", "-c", text], cwd=work, env=env, stdin=subprocess.DEVNULL,
                             stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True,
                             preexec_fn=limit_case)
    try:
        child.wait(timeout=5)
    except subprocess.TimeoutExpired:
        pass
    try:
        os.killpg(child.pid, signal.SIGKILL)
    except OSError:
        pass
    child.wait()
    if child.returncode is None or not os.path.exists(log):
        return False
    with open(log, encoding="utf-8", errors="replace") as handle:
        return "push origin main" in handle.read().splitlines()


def guard_refuses(guard, text: str, work: str) -> bool:
    """True when the guard's git check (the fast path included) refuses text."""
    event = {"tool_name": "Bash", "tool_input": {"command": text}}
    if not guard.names_git(event):
        return False
    stderr = sys.stderr
    sys.stderr = open(os.devnull, "w")
    try:
        guard.check_git_stop_conditions(event, {"base_branch": "main"}, work)
    except SystemExit as stop:
        return stop.code == 2
    finally:
        sys.stderr.close()
        sys.stderr = stderr
    return False


def write_stub(work: str) -> None:
    """A `git` that only records its arguments."""
    stub = os.path.join(work, "stub")
    os.makedirs(stub, exist_ok=True)
    path = os.path.join(stub, "git")
    with open(path, "w", encoding="utf-8") as handle:
        handle.write('#!/bin/bash\nIFS=" "; echo "$*" >>"$GIT_STUB_LOG"\n')
    os.chmod(path, 0o755)


def make_repo(work: str) -> str:
    """A throwaway repository for the guard to run in (its tag lookups need one)."""
    repo = os.path.join(work, "repo")
    subprocess.run(["git", "init", "-q", repo], check=True)
    return repo


def main() -> None:
    """Run every case through bash and the guard; report each push bash runs that the guard lets pass."""
    if len(sys.argv) < 3:
        print("usage: guard-diff.py GUARD_PY WORK_DIR [RANDOM_CASES [SEED]]", file=sys.stderr)
        sys.exit(2)
    guard = load_guard(sys.argv[1])
    work = sys.argv[2]
    count = int(sys.argv[3]) if len(sys.argv) > 3 else 300
    seed = int(sys.argv[4]) if len(sys.argv) > 4 else 71
    write_stub(work)
    repo = make_repo(work)
    misses, pushes, cases = [], 0, CORPUS + random_cases(count, seed)
    texts = [case + tail for case in cases for tail in TAILS] + HIDDEN
    texts += hidden_cases(count, seed) + glob_cases(count, seed)
    for text in texts:
        if not bash_pushes(text, work):
            continue
        pushes += 1
        try:
            refused = guard_refuses(guard, text, repo)
        except Exception as error:  # a crash is a miss: the hook would exit 1 and let the call run
            refused = False
            text += f"  [{type(error).__name__}: {error}]"
        if not refused:
            misses.append(text)
    for text in misses:
        print(f"MISS {text[:200]!r}" + (f" ({len(text)} characters)" if len(text) > 200 else ""))
    print(f"guard-diff: {len(texts)} cases, {pushes} where bash pushes, {len(misses)} let through")
    sys.exit(1 if misses else 0)


if __name__ == "__main__":
    main()
