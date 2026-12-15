"""gsd-hyb refactor tools, called by gsd-hyb.ps1 and gsd-hyb.sh (same program, so both give the same bytes).

/refactor N cleans up a verified phase without changing what the code does. The scripts gather the
findings (no model), a refactorer makes one commit per change, and the scripts check those commits
with the same tests and checks, undoing every commit that breaks one. Standard library only; git is
run read-only here (the scripts reset and commit).

  refactortools.py input <root> <phase> <attempt> <files file> <test command>
      Findings of PRECHECK.md (new lint and type problems, copied code, repeats in new code; long
      functions and new rule suppressions as optional) and the should-fix entries of REVIEW.md ->
      .gsd/phases/N/REFACTOR-INPUT.md, with the files the refactorer may change (<files file>: the
      files the phase's commits and plans name; test files and GSD's own files excluded) and, for attempt 2, the first attempt of REFACTOR.md. Written only when
      there is at least one finding. First line "#findings <n> <optional>".
  refactortools.py count <root> <phase>
      Findings in the current PRECHECK.md and REVIEW.md: "<n>".
  refactortools.py tests <root> <phase>
      The test suite in PRECHECK.md: "pass", "fail <status>" or "missing".
  refactortools.py failcmp <before file> <after file>
      precheck failure lines ("  - FAIL lint (3 new problem(s))"): one line per failure that is new
      after, or whose count grew. Nothing printed = no new failure.
  refactortools.py scope <root> <phase> <pre commit>
      The refactor commits since <pre>, oldest first: "#scope ok <n>", "#scope bad <k> <sha> <reason>"
      (the first commit that leaves the allowed files; k commits before it are fine),
      "#scope foreign <sha> <subject>" (not a refactor commit) or "#scope nonlinear".
  refactortools.py report <root> <phase> <attempt> <label> <agent status> <escalation> <escalation label> <log file>
      .gsd/phases/N/REFACTOR.md from the gate's log; first line "#report <result> <kept> <reverted> <next>".
"""
import os
import re
import subprocess
import sys

TEST_RX = re.compile(r"(^|/)(tests?|__tests__|spec|specs|testdata|fixtures|e2e)/|(^|/)test_[^/]*\.py$|_test\.(py|go|exs)$"
                     r"|\.(test|spec)\.[a-z]+$|Tests?\.(java|kt|cs|swift)$|_spec\.rb$|_test\.dart$|(^|/)conftest\.py$")
SKIP_RX = re.compile(r"^\.(gsd|agents|agent|gemini|gsd-hyb)/")
# files GSD and gsd-hyb manage at the project root: never the refactor's
GSD_FILES = {"PROJECT_RULES.md", "GSD-STYLE.md", ".gitignore", "model_capabilities.yaml", "VERSION"}
COMMIT_RX = re.compile(r"^refactor(\([^)]*\))?!?:")
# precheck sections that are findings: (heading, status, title, optional)
SECTIONS = [
    ("lint", "FAIL", "lint: new problems", False),
    ("typecheck", "FAIL", "typecheck: new problems", False),
    ("copied", "FAIL", "copied: new copies of code that existed before the phase (reuse it)", False),
    ("repeated in new code", "INFO", "repeated in new code (a shared function may be simpler)", False),
    ("long functions", "INFO", "long functions (split only along a clear seam)", True),
    ("suppressions", "INFO", "new rule suppressions (remove one only by fixing its cause)", True),
]


def git(root, args):
    try:
        r = subprocess.run(["git", "-c", "core.quotepath=off", "-C", root] + args,
                           stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    except OSError:
        return None
    if r.returncode != 0:
        return None
    return r.stdout.decode("utf-8", "replace").replace("\r", "")


def read(path):
    try:
        with open(path, encoding="utf-8-sig") as f:
            return f.read().replace("\r", "")
    except OSError:
        return None


def write(path, text):
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)


def front(text):
    """Frontmatter keys of a Markdown file (empty dict without one)."""
    out = {}
    lines = (text or "").split("\n")
    if not lines or lines[0] != "---":
        return out
    for line in lines[1:]:
        if line == "---":
            break
        if ":" in line:
            k, v = line.split(":", 1)
            out[k.strip()] = v.strip()
    return out


def is_test(path):
    return bool(TEST_RX.search(path))


def phase_dir(root, phase):
    return os.path.join(root, ".gsd", "phases", phase)


# ---- findings

def precheck_sections(text):
    """{heading: (status, [bullets])} for the ### sections of PRECHECK.md."""
    out = {}
    cur = None
    for line in (text or "").split("\n"):
        m = re.match(r"^### (.+?): ([A-Z]+)", line)
        if m:
            cur = m.group(1)
            out[cur] = (m.group(2), [])
            continue
        if line.startswith("## "):
            cur = None
            continue
        if cur and line.startswith("- "):
            out[cur][1].append(line[2:])
    return out


def bullet_count(bullets):
    n = 0
    for b in bullets:
        m = re.match(r"^\(\+(\d+) more\)$", b)
        n += int(m.group(1)) if m else 1
    return n


def review_items(text):
    """The should-fix count of REVIEW.md and up to 10 lines that name a should-fix finding."""
    if not text:
        return 0, []
    fm = front(text)
    body = text.split("\n")
    if body and body[0] == "---":
        try:
            body = body[body.index("---", 1) + 1:]
        except ValueError:
            body = []
    lines = [l.strip() for l in body if re.search(r"should[- _]fix", l, re.I) and not l.lstrip().startswith("#")]
    lines = [re.sub(r"^[-*]\s+", "", l) for l in lines if l]
    try:
        n = int(fm.get("should_fix", ""))
    except ValueError:
        n = len(lines)
    return n, lines[:10]


def findings(root, phase):
    """[(title, bullets, count, optional, source)] in report order, and the should-fix lines."""
    d = phase_dir(root, phase)
    secs = precheck_sections(read(os.path.join(d, "PRECHECK.md")))
    out = []
    for head, status, title, optional in SECTIONS:
        if head in secs and secs[head][0] == status and secs[head][1]:
            out.append((title, secs[head][1], bullet_count(secs[head][1]), optional, "PRECHECK.md"))
    n, lines = review_items(read(os.path.join(d, "REVIEW.md")))
    if n > 0:
        out.insert(4, ("should-fix (REVIEW.md: read each entry there)", lines, n, False, "REVIEW.md"))
    return out


def counts(items):
    return sum(i[2] for i in items if not i[3]), sum(i[2] for i in items if i[3])


def attempt_sections(text):
    """The '## Attempt ...' sections of REFACTOR.md, as text."""
    lines = (text or "").split("\n")
    for i, l in enumerate(lines):
        if l.startswith("## Attempt "):
            return "\n".join(lines[i:]).rstrip("\n") + "\n"
    return ""


def cmd_input(root, phase, attempt, files_file, test_cmd):
    items = findings(root, phase)
    n, opt = counts(items)
    print("#findings %d %d" % (n, opt))
    if n == 0:
        return
    files = sorted({f for f in (read(files_file) or "").split("\n") if f.strip() and not SKIP_RX.match(f)
                    and f not in GSD_FILES and os.path.isfile(os.path.join(root, f))})
    allowed = [f for f in files if not is_test(f)]
    tests = [f for f in files if is_test(f)]
    t = ["---", "phase: %s" % phase, "generated_by: gsd-hyb refactor", "attempt: %s" % attempt,
         "findings: %d" % n, "---", "", "# Phase %s refactor input" % phase, "",
         "Written by gsd-hyb from PRECHECK.md and REVIEW.md (no model). The phase is verified: change how",
         "the code is written, never what it does. After you, the scripts run the tests and the checks",
         "again and undo every commit that breaks one or changes a file outside the list below.", "",
         "## Test command", "", "~~~~", test_cmd, "~~~~", "", "## Files you may change", ""]
    t += ["- %s" % f for f in allowed] or ["- (none: only new files)"]
    t += ["", "New files are allowed (for example a shared helper). Never change, add or delete a test file,",
          "and never touch `.gsd/`, `.agents/`, manifests or lockfiles.", ""]
    if tests:
        t += ["## Test files (read-only)", ""] + ["- %s" % f for f in tests] + [""]
    t += ["## Findings", ""]
    for title, bullets, c, optional, src in items:
        if optional:
            continue
        t += ["### %s" % title, ""] + ["- %s" % b for b in bullets]
        if src == "REVIEW.md":
            if not bullets:
                t += ["- %d should-fix entr%s" % (c, "y" if c == 1 else "ies")]
            t += ["", "Full entries: `.gsd/phases/%s/REVIEW.md`." % phase]
        t += [""]
    if opt:
        t += ["## Optional", "", "Only when a clear seam exists; otherwise leave them and say why in one line.", ""]
        for title, bullets, c, optional, src in items:
            if optional:
                t += ["### %s" % title, ""] + ["- %s" % b for b in bullets] + [""]
    if attempt == "2":
        prev = attempt_sections(read(os.path.join(phase_dir(root, phase), "REFACTOR.md")))
        t += ["## Previous attempt", "",
              "The first attempt below was checked by the scripts. Do not repeat a change they reverted;",
              "find another way or leave the finding.", ""]
        t += ["> " + l if l else ">" for l in prev.rstrip("\n").split("\n")] if prev else ["(no report)"]
        t += [""]
    while t and t[-1] == "":
        t.pop()
    write(os.path.join(phase_dir(root, phase), "REFACTOR-INPUT.md"), "\n".join(t) + "\n")
    for title, bullets, c, optional, src in items:
        print("  %s%s: %d" % ("optional, " if optional else "", title.split(" (")[0], c))


def cmd_count(root, phase):
    print(counts(findings(root, phase))[0])


def cmd_tests(root, phase):
    secs = precheck_sections(read(os.path.join(phase_dir(root, phase), "PRECHECK.md")))
    if "test" not in secs:
        print("missing")
    elif secs["test"][0] == "PASS":
        print("pass")
    else:
        print("fail %s" % secs["test"][0])


# ---- gate

def fail_keys(path):
    out = {}
    for line in (read(path) or "").split("\n"):
        line = line.strip()
        if not line.startswith("- "):
            continue
        line = line[2:]
        key, count = line, None
        m = re.match(r"^(.*) \((\d+)[^()]*\)$", line)
        if m:
            key, count = m.group(1), int(m.group(2))
        else:
            m = re.match(r"^(.*) \([^()]*\)$", line)
            if m:
                key = m.group(1)
        if key in out and (count is not None or out[key] is not None):
            count = max(out[key] or 0, count or 0)
        out[key] = count
    return out


def cmd_failcmp(before, after):
    b, a = fail_keys(before), fail_keys(after)
    for k in sorted(a):
        if k not in b:
            print("new: %s" % k)
        elif a[k] is not None and (b[k] or 0) < a[k]:
            print("more: %s (%d, was %d)" % (k, a[k], b[k] or 0))


def allowed_files(root, phase):
    text = read(os.path.join(phase_dir(root, phase), "REFACTOR-INPUT.md")) or ""
    out, on = set(), False
    for line in text.split("\n"):
        if line.startswith("## "):
            on = line == "## Files you may change"
            continue
        if on and line.startswith("- ") and not line.startswith("- ("):
            out.add(line[2:])
    return out


def cmd_scope(root, phase, pre):
    if git(root, ["rev-list", "--min-parents=2", pre + "..HEAD"]):
        print("#scope nonlinear")
        return
    log = git(root, ["log", "--reverse", "--format=%h %s", pre + "..HEAD"]) or ""
    allowed = allowed_files(root, phase)
    k = 0
    for line in [l for l in log.split("\n") if l]:
        sha, subject = (line.split(" ", 1) + [""])[:2]
        if not COMMIT_RX.match(subject):
            print("#scope foreign %s %s" % (sha, subject))
            return
        reason = ""
        st = git(root, ["diff-tree", "--no-commit-id", "-r", "--name-status", "-M", sha]) or ""
        for row in [r for r in st.split("\n") if r]:
            f = row.split("\t")
            kind, paths = f[0][:1], f[1:]
            for p in paths:
                is_new = kind == "A" or (kind in ("R", "C") and p == paths[-1])
                if kind == "C" and not is_new:
                    continue
                if SKIP_RX.match(p):
                    reason = "changes %s (GSD files are not the refactor's)" % p
                elif is_test(p):
                    reason = "changes the test file %s" % p
                elif not is_new and p not in allowed:
                    reason = "changes %s, not one of the phase's files" % p
                if reason:
                    break
            if reason:
                break
        if reason:
            print("#scope bad %d %s %s" % (k, sha, reason))
            return
        k += 1
    print("#scope ok %d" % k)


def cmd_report(root, phase, attempt, label, status, esc, esc_label, log_file):
    kept, reverted, removed, refused, pre = [], [], [], "", ""
    for line in (read(log_file) or "").split("\n"):
        f = line.split("\t")
        if f[0] == "keep" and len(f) >= 3:
            kept.append("%s %s" % (f[1], f[2]))
        elif f[0] == "revert" and len(f) >= 4:
            reverted.append("%s %s: %s" % (f[1], f[2], f[3]))
        elif f[0] == "removed" and len(f) >= 2:
            removed.append(f[1])
        elif f[0] == "refused" and len(f) >= 2:
            refused = f[1]
        elif f[0] == "pre" and len(f) >= 2:
            pre = f[1]
    if refused:
        result = "refused"
    elif kept and reverted:
        result = "partial"
    elif reverted:
        result = "red"
    elif kept:
        result = "green"
    elif status in ("blocked", "error"):
        result = "blocked"
    else:
        result = "nochange"
    if result in ("partial", "red", "blocked"):
        nxt = "stop" if attempt != "1" else {"auto": "escalate", "ask": "ask"}.get(esc, "stop")
    else:
        nxt = "none"
    path = os.path.join(phase_dir(root, phase), "REFACTOR.md")
    prev = attempt_sections(read(path)) if attempt != "1" else ""
    t = ["---", "phase: %s" % phase, "generated_by: gsd-hyb refactor", "attempt: %s" % attempt,
         "result: %s" % result, "kept: %d" % len(kept), "reverted: %d" % len(reverted), "next: %s" % nxt, "---", "",
         "# Phase %s refactor" % phase, "",
         "Written by gsd-hyb. The refactorer worked from REFACTOR-INPUT.md; then the scripts ran precheck",
         "again (tests, linter, type checker, reuse, acceptance checks) and undid, newest first, every",
         "commit that added a failure or changed a file outside the phase. The phase is not verified",
         "again: what is kept passed the same checks as the verified code.", ""]
    if prev:
        t += prev.rstrip("\n").split("\n") + [""]
    t += ["## Attempt %s: %s" % (attempt, label), "", "- Base: commit %s" % (pre or "unknown"),
          "- Refactorer status: %s" % (status or "unknown"), "- Result: %s" % result]
    if refused:
        t += ["- Nothing was undone: %s" % refused]
    t += ["", "### Kept (%d)" % len(kept), ""] + (["- %s" % k for k in kept] or ["- none"])
    t += ["", "### Reverted (%d)" % len(reverted), ""] + (["- %s" % r for r in reverted] or ["- none"])
    if removed:
        t += ["", "### Uncommitted files removed", ""] + ["- %s" % r for r in removed]
    if nxt == "escalate":
        t += ["", "Next: one more attempt on %s (refactor.escalation=auto)." % esc_label]
    elif nxt == "ask":
        t += ["", "Next: the user decides whether to make one more attempt on %s." % esc_label]
    elif nxt == "stop" and attempt != "1":
        t += ["", "Next: no more attempts; the user decides what to do with the findings left."]
    elif nxt == "stop":
        t += ["", "Next: no further attempt (refactor.escalation=off); the user decides."]
    write(path, "\n".join(t) + "\n")
    print("#report %s %d %d %s" % (result, len(kept), len(reverted), nxt))


def main(a):
    try:
        sys.stdout.reconfigure(encoding="utf-8", newline="\n")
    except AttributeError:
        pass
    if len(a) == 6 and a[0] == "input":
        cmd_input(a[1], a[2], a[3], a[4], a[5])
    elif len(a) == 3 and a[0] == "count":
        cmd_count(a[1], a[2])
    elif len(a) == 3 and a[0] == "tests":
        cmd_tests(a[1], a[2])
    elif len(a) == 3 and a[0] == "failcmp":
        cmd_failcmp(a[1], a[2])
    elif len(a) == 4 and a[0] == "scope":
        cmd_scope(a[1], a[2], a[3])
    elif len(a) == 9 and a[0] == "report":
        cmd_report(*a[1:])
    else:
        print("usage: refactortools.py input|count|tests|failcmp|scope|report ... (see the file's docstring)")
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
