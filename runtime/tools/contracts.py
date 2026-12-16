"""gsd-hyb contracts tool, called by gsd-hyb.ps1 and gsd-hyb.sh (same program, so both give the same bytes).

A contract is a file or set of files that one profile writes and another reads: scene files the
engine loads, ASSETS.md and the images the scenes name, DESIGN_TOKENS.json and the stylesheets.
CONTRACTS.md at the project root lists them in a Markdown table:

  | Contract | Files | Owner | Readers | Check |
  |---|---|---|---|---|
  | Scenes | story/scenes/*.md | writing | code | `python -m advengine check story/scenes` |
  | Scene images | story/scenes/*.md, ASSETS.md | writing, design | code | assetrefs |
  | Colours | DESIGN_TOKENS.json, web/*.css | design | code | tokens |

Files: comma-separated paths, folders (ending in /) or globs. Check: a command (run by the script,
like a <verify>), a built-in (assetrefs, tokens), or empty / "-" / "manual: ..." (the verifier
judges it). A "|" inside a cell is written "\\|".

  contracts.py section <project root> <entries file> <profiles>
      The "Integration checks" section of PRECHECK.md. <entries file>: the plans' <files>, one per
      line. <profiles>: how many profiles the phase's plans use. The section is written when the
      phase has 2 or more profiles or a plan's <files> touch a contract's Files. First line:
      "#contracts off" (no section) or "#contracts <pass> <fail> <manual> <skipped>" for the rows
      this tool judged. Then the section; "@run<TAB><title><TAB><command>" asks the script to run a
      command row in place, "@fail<TAB><text>" adds a line to the failure list. The built-in
      assetrefs skips test files (tests/, test_*.py, *.test.js, ...) that only the plans' <files>
      name: their asset paths are fixtures. A test file in the contract's Files is scanned.
  contracts.py plan <project root> <plans file> <roadmap profiles>
      The contract rules of plan-check, for a phase with 2 or more profiles or one whose plans
      touch a contract. <plans file>: "<plan><TAB><profile><TAB><file>" lines (an empty file
      names the plan only). <roadmap profiles>: the phase's Profile line, comma-separated, or "-".
      Prints "E<TAB><error>", "W<TAB><warning>" and "C<TAB><contract><TAB><command>" for each
      command check (the script checks it is valid bash).
"""
import fnmatch
import json
import os
import re
import sys

BUILTINS = ("assetrefs", "tokens")
SKIP_DIRS = {".git", ".gsd", ".gsd-hyb", ".agent", ".agents", ".gemini", "node_modules", ".venv", "venv", "__pycache__"}
SOURCES = {"CONTRACTS.md"}
ASSET_EXT = "png|jpe?g|webp|gif|svg|bmp|ogg|wav|mp3|mp4|ttf|otf|woff2?"
ASSET_REF = re.compile(r"(?<![\w/.-])((?:\.{1,2}/)*[\w][\w./-]*\.(?:" + ASSET_EXT + r"))(?![\w])", re.I)
HEX = re.compile(r"(?<![\w&#/-])#([0-9a-fA-F]{8}|[0-9a-fA-F]{6}|[0-9a-fA-F]{4}|[0-9a-fA-F]{3})(?![\w-])")
STYLE_EXT = (".css", ".scss", ".less", ".svg", ".html", ".htm")
# test files (same pattern as refactortools): their asset paths are fixtures, so assetrefs skips them
# when only a plan's <files> name them
TEST_RX = re.compile(r"(^|/)(tests?|__tests__|spec|specs|testdata|fixtures|e2e)/|(^|/)test_[^/]*\.py$|_test\.(py|go|exs)$"
                     r"|\.(test|spec)\.[a-z]+$|Tests?\.(java|kt|cs|swift)$|_spec\.rb$|_test\.dart$|(^|/)conftest\.py$")
MAX_LIST = 20


def norm(p):
    p = p.strip().strip("`").strip().replace("\\", "/")
    while p.startswith("./"):
        p = p[2:]
    return p


def cells(line):
    s = line.strip()
    if not s.startswith("|"):
        return None
    s = s[1:-1] if s.endswith("|") and not s.endswith("\\|") else s[1:]
    parts = re.split(r"(?<!\\)\|", s)
    return [c.replace("\\|", "|").strip() for c in parts]


def read_text(path):
    try:
        with open(path, "rb") as f:
            b = f.read(2_000_001)
    except OSError:
        return None
    if len(b) > 2_000_000 or b"\0" in b:
        return None
    try:
        return b.decode("utf-8-sig")
    except UnicodeDecodeError:
        return None


def table_rows(path, want):
    """Rows of the first table whose header has every column in want: (line number, {column: cell})."""
    text = read_text(path) or ""
    rows, cols, found = [], None, False
    for n, line in enumerate(text.splitlines(), 1):
        c = cells(line)
        if c is None:
            if found:
                break
            cols = None
            continue
        if cols is None:
            low = [x.strip("`").lower() for x in c]
            if all(w in low for w in want):
                cols, found = low, True
            continue
        if all(re.fullmatch(r":?-+:?", x) for x in c if x):
            continue
        rows.append((n, {k: (c[i] if i < len(c) else "") for i, k in enumerate(cols)}))
    return rows if found else None


def patterns(cell):
    return [p for p in (norm(x) for x in cell.split(",")) if p and not p.startswith("/") and not re.match(r"^[A-Za-z]:", p)]


def walk(root, rel):
    out = []
    base = os.path.join(root, rel)
    for d, dirs, files in os.walk(base):
        dirs[:] = sorted(x for x in dirs if x not in SKIP_DIRS)
        for f in files:
            out.append(os.path.relpath(os.path.join(d, f), root).replace("\\", "/"))
    return out


def expand(root, pats):
    """The files a list of paths, folders and globs names (relative to the root, sorted)."""
    out = set()
    for p in pats:
        full = os.path.join(root, p)
        if any(ch in p for ch in "*?["):
            for rel in walk(root, glob_base(p)):
                if fnmatch.fnmatchcase(rel, p):
                    out.add(rel)
        elif os.path.isdir(full):
            out.update(walk(root, p.rstrip("/")))
        elif os.path.isfile(full):
            out.add(p)
    return sorted(x for x in out if not (set(x.split("/")[:-1]) & SKIP_DIRS))


def glob_base(p):
    head = re.split(r"[*?\[]", p, 1)[0]
    return head.rsplit("/", 1)[0] if "/" in head else ""


def touches(root, entry, pat):
    e, p = entry.rstrip("/"), pat.rstrip("/")
    if not e or not p:
        return False
    if e == p or fnmatch.fnmatchcase(e, pat):
        return True
    if pat.endswith("/") or os.path.isdir(os.path.join(root, p)):
        if e.startswith(p + "/"):
            return True
    if entry.endswith("/") or os.path.isdir(os.path.join(root, e)):
        base = glob_base(pat) if any(ch in pat for ch in "*?[") else p
        if base == e or base.startswith(e + "/") or p.startswith(e + "/"):
            return True
    return False


def scan_files(root, entries, pats, source, skip_tests=False):
    planned = expand(root, entries)
    if skip_tests:
        planned = [f for f in planned if not TEST_RX.search(f)]
    files = set(planned) | set(expand(root, pats))
    return sorted(f for f in files if f not in SOURCES and f != source)


def check_assetrefs(root, files):
    """(problems, info, scanned) for asset paths named in files against the rows of ASSETS.md."""
    if not os.path.isfile(os.path.join(root, "ASSETS.md")):
        return None, "no ASSETS.md at the project root", 0
    rows = table_rows(os.path.join(root, "ASSETS.md"), ["path"])
    listed = {}
    for _n, r in rows or []:
        p = norm(r.get("path", ""))
        if p:
            listed[p] = r.get("status", "").strip("`").lower()
    if not listed:
        return None, "no rows with a Path column in ASSETS.md", 0
    roots = {p.split("/")[0] for p in listed if "/" in p}
    probs, used, scanned = [], set(), 0
    for rel in files:
        text = read_text(os.path.join(root, rel))
        if text is None:
            continue
        scanned += 1
        for n, line in enumerate(text.splitlines(), 1):
            for m in ASSET_REF.finditer(line):
                ref = m.group(1).replace("\\", "/")
                cands = [os.path.normpath(os.path.join(os.path.dirname(rel), ref)).replace("\\", "/"), norm(ref)]
                hit = next((c for c in cands if c in listed), None)
                if hit is None:
                    hit = next((c for c in cands if c.split("/")[0] in roots and "/" in c), None)
                    if hit is not None:
                        probs.append("%s:%d: %s is not in ASSETS.md" % (rel, n, ref))
                    continue
                used.add(hit)
                if not os.path.isfile(os.path.join(root, hit)):
                    probs.append("%s:%d: %s is in ASSETS.md but the file is missing" % (rel, n, ref))
    if scanned == 0:
        return None, "no text file to scan in the contract's Files or the plans' <files>", 0
    info = ["%s: in ASSETS.md, named by no scanned file" % p for p in sorted(listed) if p not in used and listed[p] != "planned"]
    return probs, info, scanned


def hexnorm(h):
    h = h.lower()
    if len(h) in (3, 4):
        h = "".join(ch * 2 for ch in h)
    if len(h) == 8 and h.endswith("ff"):
        h = h[:6]
    return "#" + h


def token_strings(v):
    if isinstance(v, dict):
        for x in v.values():
            yield from token_strings(x)
    elif isinstance(v, list):
        for x in v:
            yield from token_strings(x)
    elif isinstance(v, str):
        yield v


def check_tokens(root, files):
    path = os.path.join(root, "DESIGN_TOKENS.json")
    if not os.path.isfile(path):
        return None, "no DESIGN_TOKENS.json at the project root", 0
    try:
        data = json.loads(read_text(path) or "")
    except ValueError as e:
        return ["DESIGN_TOKENS.json: not valid JSON (%s)" % str(e).split(":")[0]], [], 1
    allowed = {hexnorm(m.group(1)) for s in token_strings(data) for m in HEX.finditer(s)}
    if not allowed:
        return None, "no hex colour in DESIGN_TOKENS.json", 0
    probs, scanned = [], 0
    for rel in files:
        if not rel.lower().endswith(STYLE_EXT):
            continue
        text = read_text(os.path.join(root, rel))
        if text is None:
            continue
        scanned += 1
        for n, line in enumerate(text.splitlines(), 1):
            for m in HEX.finditer(line):
                after = line[m.end():].lstrip()
                if after[:1] in ("{", ".", ":", ">", "+", "~", "[") or line[:m.start()].rstrip().endswith(("href=\"", "href='")):
                    continue
                if hexnorm(m.group(1)) not in allowed:
                    probs.append("%s:%d: colour #%s is not in DESIGN_TOKENS.json" % (rel, n, m.group(1)))
    if scanned == 0:
        return None, "no .css, .scss, .less, .svg or .html file in the contract's Files or the plans' <files>", 0
    return probs, [], scanned


def section(root, entries_file, nprofs):
    try:
        with open(entries_file, encoding="utf-8-sig") as f:
            entries = [e for e in (norm(x) for x in f.read().replace(",", "\n").splitlines()) if e and not e.startswith("/") and not re.match(r"^[A-Za-z]:", e)]
    except OSError:
        entries = []
    nprofs = int(nprofs) if str(nprofs).isdigit() else 0
    cpath = os.path.join(root, "CONTRACTS.md")
    out, st = [], {"p": 0, "f": 0, "m": 0, "s": 0}
    head = ["## Integration checks (CONTRACTS.md)", "",
            "Files that one profile writes and another reads. Every contract is checked, also when this",
            "phase changed only one side of it.", ""]
    if not os.path.isfile(cpath):
        if nprofs < 2:
            print("#contracts off")
            return
        st["s"] += 1
        out += head[:2] + ["### contracts: SKIP (no CONTRACTS.md at the project root; this phase has %d profiles: list the" % nprofs,
                           "files they share there, one row per contract)", ""]
        emit(st, out)
        return
    rows = table_rows(cpath, ["contract", "files", "check"])
    touched = bool(rows) and any(touches(root, e, p) for _n, r in rows for p in patterns(r.get("files", "")) for e in entries)
    if nprofs < 2 and not touched:
        print("#contracts off")
        return
    out += head
    if rows == []:
        st["s"] += 1
        out += ["### contracts: SKIP (the table in CONTRACTS.md has no rows)", ""]
        emit(st, out)
        return
    if not rows:
        st["f"] += 1
        out += ["### contracts: FAIL (CONTRACTS.md has no table with the columns Contract, Files, Owner, Readers, Check)", "",
                "@fail\tFAIL contracts (no contract table in CONTRACTS.md)"]
        emit(st, out)
        return
    for n, r in rows:
        name = r.get("contract", "").strip("`") or "CONTRACTS.md:%d" % n
        title = "contract " + name
        chk = r.get("check", "").strip()
        bare = chk.strip("`").strip()
        low = bare.lower()
        if low in ("", "-", "none", "manual") or low.startswith(("manual:", "rubric:")):
            st["m"] += 1
            out += ["### %s: MANUAL (no check command: the verifier compares the two sides)" % title, ""]
            continue
        if low not in BUILTINS:
            out.append("@run\t%s\t%s" % (title, bare))
            continue
        pats = patterns(r.get("files", ""))
        source = "ASSETS.md" if low == "assetrefs" else "DESIGN_TOKENS.json"
        files = scan_files(root, entries, pats, source, skip_tests=low == "assetrefs")
        probs, info, scanned = (check_assetrefs if low == "assetrefs" else check_tokens)(root, files)
        if probs is None:
            st["s"] += 1
            out += ["### %s: SKIP (%s: %s)" % (title, low, info), ""]
            continue
        if probs:
            st["f"] += 1
            out += ["### %s: FAIL (%s: %d problem(s) in %d file(s))" % (title, low, len(probs), scanned), ""]
            out += ["- " + x for x in probs[:MAX_LIST]]
            if len(probs) > MAX_LIST:
                out.append("- (+%d more)" % (len(probs) - MAX_LIST))
            out += ["", "@fail\tFAIL %s (%s, %d problem(s))" % (title, low, len(probs))]
        else:
            st["p"] += 1
            out += ["### %s: PASS (%s, %d file(s))" % (title, low, scanned), ""]
        if info:
            out += ["Info:", ""] + ["- " + x for x in info[:MAX_LIST]]
            if len(info) > MAX_LIST:
                out.append("- (+%d more)" % (len(info) - MAX_LIST))
            out.append("")
    emit(st, out)


def plan(root, plans_file, rprofs):
    plans, order = {}, []
    try:
        with open(plans_file, encoding="utf-8-sig") as f:
            lines = f.read().splitlines()
    except OSError:
        lines = []
    for line in lines:
        parts = (line.split("\t") + ["", ""])[:3]
        f, prof = parts[0], parts[1].strip()
        if not f:
            continue
        if f not in plans:
            plans[f] = (prof, [])
            order.append(f)
        for e in (norm(x) for x in parts[2].split(",")):
            if e and not e.startswith("/") and not re.match(r"^[A-Za-z]:", e):
                plans[f][1].append(e)
    profs = []
    for x in [plans[f][0] for f in order] + ([] if rprofs == "-" else rprofs.split(",")):
        x = x.strip()
        if x and x != "auto" and x not in profs:
            profs.append(x)
    entries = [e for f in order for e in plans[f][1]]
    cpath = os.path.join(root, "CONTRACTS.md")
    rows = table_rows(cpath, ["contract", "files", "check"]) if os.path.isfile(cpath) else None
    touched = bool(rows) and any(touches(root, e, p) for _n, r in rows for p in patterns(r.get("files", "")) for e in entries)
    if len(profs) < 2 and not touched:
        return
    if "CONTRACTS.md" in entries:
        return  # a plan of this phase writes it: its rows are judged by precheck
    if not os.path.isfile(cpath):
        print("W\tthe phase uses %d profiles (%s) and there is no CONTRACTS.md: a plan should list there the files"
              " they share and how precheck checks them, or the objective should say they share none" % (len(profs), ", ".join(profs)))
        return
    if rows is None:
        print("E\tCONTRACTS.md has no table with the columns Contract, Files, Owner, Readers, Check")
        return
    for n, r in rows:
        name = r.get("contract", "").strip("`") or "CONTRACTS.md:%d" % n
        bare = r.get("check", "").strip().strip("`").strip()
        low = bare.lower()
        if low in ("", "-", "none"):
            print("W\tCONTRACTS.md, contract '%s': no Check, so precheck leaves it to the verifier; a command or a built-in"
                  " (%s) makes it a script, manual: <what to compare> says it is meant" % (name, ", ".join(BUILTINS)))
        elif not (low in BUILTINS or low == "manual" or low.startswith(("manual:", "rubric:"))):
            print("C\t%s\t%s" % (name, bare))
        if "owner" not in r:
            continue
        owners = [x.strip().strip("`").lower() for x in r["owner"].split(",") if x.strip().strip("`")]
        if not owners:
            print("W\tCONTRACTS.md, contract '%s': no Owner (the profile that writes its files)" % name)
            continue
        pats = patterns(r.get("files", ""))
        for f in order:
            prof, ents = plans[f]
            if not prof or prof.lower() in owners:
                continue
            hit = next((e for e in ents if any(touches(root, e, p) for p in pats)), None)
            if hit:
                print("W\t%s: changes %s, part of contract '%s' owned by %s, but the plan's profile is %s: the owner"
                      " should change it, or the objective should say why" % (f, hit, name, ", ".join(owners), prof))


def emit(st, out):
    sys.stdout.write("#contracts %d %d %d %d\n" % (st["p"], st["f"], st["m"], st["s"]))
    for line in out:
        sys.stdout.write(line + "\n")


if __name__ == "__main__":
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", newline="\n")
    a = sys.argv[1:]
    if a[:1] == ["section"] and len(a) == 4:
        section(a[1], a[2], a[3])
    elif a[:1] == ["plan"] and len(a) == 4:
        plan(a[1], a[2], a[3])
    else:
        print(__doc__)
        sys.exit(2)
