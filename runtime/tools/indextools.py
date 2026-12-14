"""gsd-hyb reuse tools, called by gsd-hyb.ps1 and gsd-hyb.sh (same program, so both give the same bytes).

The planner reuses what the project already has: it reads .gsd/CODE_INDEX.md and names, per task,
the definitions to use (<reuse>path::symbol</reuse>). precheck reports code the phase copied
instead of reusing it. Standard library only; git is run read-only.

  indextools.py index <root> <phase|-> <max lines>
      Public definitions of the project's source files -> .gsd/CODE_INDEX.md, one line per symbol
      (line, signature, first line of its doc comment), grouped by file. Python is read with ast;
      JS/TS, Go, Rust, Java, Kotlin, C#, PHP, Ruby, Dart, Swift, Elixir and C/C++ by patterns;
      other languages through universal-ctags when it is installed. Past <max lines>, the files
      of the directories the phase names (ROADMAP.md, RESEARCH.md) come first and the rest is
      summed up per directory. Prints one line.
  indextools.py reuse-check <root> <phase>
      Every <reuse> entry of the phase's plans not yet executed names a definition that exists:
      "E<TAB><message>" per problem.
  indextools.py reuse <root> <phase> <base commit|->
      The "Reuse" section of PRECHECK.md: code added since the base that repeats code that existed
      at the base (FAIL), repeats among the new code (INFO), functions over 60 lines that the
      phase added or changed (INFO). First line "#reuse fail <n>", "#reuse pass" or "#reuse skip".

Tests, generated files, vendored and ignored files are left out.
"""
import ast
import hashlib
import os
import re
import shutil
import subprocess
import sys

WINDOW = 8              # normalized lines that make a duplicate
WINDOW_CHARS = 100      # ... holding at least this many characters
LONG = 60               # lines that make a long function
MAX_BYTES = 400000
SKIP_DIRS = (".gsd/", ".agents/", ".agent/", ".gemini/", ".gsd-hyb/", ".git/")
SKIP_PARTS = ("node_modules/", "vendor/", "site-packages/", ".venv/", "venv/", "target/", "build/", "dist/",
              "out/", "bin/", "obj/", "generated/", "__generated__/", ".dart_tool/", "Pods/", "_build/", "deps/",
              "coverage/", ".next/", ".nuxt/")
TEST_RX = re.compile(r"(^|/)(tests?|__tests__|spec|specs|testdata|fixtures|e2e)/|(^|/)test_[^/]*\.py$|_test\.(py|go|exs)$"
                     r"|\.(test|spec)\.[a-z]+$|Tests?\.(java|kt|cs|swift)$|_spec\.rb$|_test\.dart$")
GENERATED_RX = re.compile(r"\.min\.(js|css)$|\.d\.ts$|_pb2(_grpc)?\.py$|\.pb\.go$|\.g\.dart$|\.freezed\.dart$|\.designer\.cs$",
                          re.I)
LANG = {".py": "python", ".js": "js", ".jsx": "js", ".mjs": "js", ".cjs": "js", ".ts": "js", ".tsx": "js",
        ".mts": "js", ".cts": "js", ".vue": "", ".go": "go", ".rs": "rust", ".java": "java", ".kt": "kotlin",
        ".kts": "kotlin", ".cs": "csharp", ".php": "php", ".rb": "ruby", ".dart": "dart", ".swift": "swift",
        ".ex": "elixir", ".exs": "elixir", ".h": "cheader", ".hh": "cheader", ".hpp": "cheader",
        ".hxx": "cheader", ".c": "c", ".cc": "c", ".cpp": "c", ".cxx": "c"}
CTAGS_EXT = (".lua", ".scala", ".clj", ".hs", ".ml", ".r", ".R", ".jl", ".pl", ".pm", ".zig", ".nim",
             ".erl", ".fs", ".vb", ".m", ".groovy", ".cr", ".d", ".pas", ".f90")
KEYWORDS = {"if", "for", "while", "switch", "catch", "return", "else", "do", "try", "new", "sizeof", "foreach",
            "using", "lock", "when", "guard", "match", "typeof", "await", "throw", "case", "elif", "with"}


# ---- files

def git(root, args, data=None):
    try:
        r = subprocess.run(["git", "-C", root] + args, input=data, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    except OSError:
        return None
    return r.stdout if r.returncode == 0 else None


def lang_of(path):
    ext = os.path.splitext(path)[1]
    if ext in LANG:
        return LANG[ext]
    return "ctags" if ext in CTAGS_EXT else ""


def wanted(path):
    p = "/" + path
    if path.startswith(SKIP_DIRS) or any("/" + s in p for s in SKIP_PARTS):
        return False
    return bool(lang_of(path)) and not TEST_RX.search(path) and not GENERATED_RX.search(path)


def source_files(root, commit=None):
    """Source paths of the working tree (tracked and untracked, not ignored) or of a commit; byte order."""
    if commit:
        raw = git(root, ["-c", "core.quotepath=off", "ls-tree", "-r", "--name-only", "-z", commit]) or b""
        names = raw.decode("utf-8", "replace").split("\0")
    else:
        raw = (git(root, ["ls-files", "-z"]) or b"") + b"\0" + \
            (git(root, ["ls-files", "-z", "--others", "--exclude-standard"]) or b"")
        names = [n for n in raw.decode("utf-8", "replace").split("\0") if n and os.path.isfile(os.path.join(root, n))]
    return sorted({n for n in names if n and wanted(n)})


def read_file(root, path):
    try:
        if os.path.getsize(os.path.join(root, path)) > MAX_BYTES:
            return None
        with open(os.path.join(root, path), encoding="utf-8", errors="replace") as f:
            return f.read().lstrip("\ufeff")
    except OSError:
        return None


def read_at(root, commit, paths):
    """{path: text} of the files at a commit, read with one git cat-file process."""
    out = {}
    if not paths:
        return out
    raw = git(root, ["cat-file", "--batch"], ("\n".join("%s:%s" % (commit, p) for p in paths) + "\n").encode("utf-8"))
    if raw is None:
        return out
    i = 0
    for p in paths:
        j = raw.find(b"\n", i)
        if j < 0:
            break
        head = raw[i:j].split()
        i = j + 1
        if len(head) < 3 or head[1] != b"blob":
            continue
        n = int(head[2])
        if n <= MAX_BYTES:
            out[p] = raw[i:i + n].decode("utf-8", "replace").lstrip("\ufeff")
        i += n + 1
    return out


# ---- definitions: (line, name, signature, doc, public, end line or 0)

def clean_sig(s):
    s = re.sub(r"\s+", " ", s.strip())
    s = re.sub(r"\s*\{\s*$", "", s).rstrip(" :")
    return s if len(s) <= 120 else s[:117].rstrip() + "..."


def doc_above(lines, i):
    """First line of the comment block right above line i (0-based)."""
    j = i - 1
    while j >= 0 and re.match(r"^\s*(@|#\[|\[)", lines[j]):          # decorators, attributes
        j -= 1
    block = []
    while j >= 0:
        s = lines[j].strip()
        if re.match(r"^(//+|#(?!\[|include|define|if|pragma)|\*|/\*\*?|--|%|\"\"\"|''')", s) or s.endswith("*/"):
            block.append(s)
            j -= 1
        else:
            break
    for s in reversed(block):
        t = re.sub(r"^(///?|//!|/\*\*?|\*/?|#+|--|%+)\s*", "", s)
        t = re.sub(r"\*/\s*$", "", t).strip()
        if t and not t.startswith("@") and not re.match(r"^[-=*]+$", t):
            return t[:100]
    return ""


def python_defs(text):
    try:
        tree = ast.parse(text)
    except (SyntaxError, ValueError):
        return []
    out = []

    def sig(node):
        a = node.args
        names = [x.arg for x in getattr(a, "posonlyargs", [])] + [x.arg for x in a.args]
        if a.vararg:
            names.append("*" + a.vararg.arg)
        names += [x.arg for x in a.kwonlyargs]
        if a.kwarg:
            names.append("**" + a.kwarg.arg)
        return "(%s)" % ", ".join(names)

    def doc(node):
        d = ast.get_docstring(node) or ""
        return d.strip().splitlines()[0][:100] if d.strip() else ""

    def walk(nodes, prefix, public):
        for n in nodes:
            if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef)):
                pub = public and not n.name.startswith("_")
                kw = "async def" if isinstance(n, ast.AsyncFunctionDef) else "def"
                out.append((n.lineno, prefix + n.name, "%s %s%s" % (kw, prefix + n.name, sig(n)), doc(n), pub,
                            getattr(n, "end_lineno", 0) or 0))
            elif isinstance(n, ast.ClassDef):
                pub = public and not n.name.startswith("_")
                out.append((n.lineno, prefix + n.name, "class " + prefix + n.name, doc(n), pub,
                            getattr(n, "end_lineno", 0) or 0))
                walk(n.body, prefix + n.name + ".", pub)
    walk(tree.body, "", True)
    return out


# (pattern, public) per language; group "n" is the name; the whole match is the signature
PATTERNS = {
    "js": [
        (r"^\s*export\s+(?:default\s+)?(?:declare\s+)?(?:async\s+)?function\s*\*?\s*(?P<n>\w+)\s*(?:<[^>]*>)?\s*\([^)]*\)?[^{]*", True),
        (r"^\s*export\s+(?:default\s+)?(?:declare\s+)?(?:abstract\s+)?class\s+(?P<n>\w+)[^{]*", True),
        (r"^\s*export\s+(?:declare\s+)?(?:const|let|var)\s+(?P<n>\w+)\s*(?::[^=]+)?=\s*(?:async\s+)?(?:function\b[^{]*|\([^)]*\)[^=]*=>|\w+\s*=>)", True),
        (r"^\s*export\s+(?:declare\s+)?(?:const|let|var)\s+(?P<n>\w+)\b[^=]*", True),
        (r"^\s*export\s+(?:declare\s+)?(?:interface|type|enum)\s+(?P<n>\w+)[^{=]*", True),
        (r"^exports\.(?P<n>\w+)\s*=", True),
        (r"^(?:async\s+)?function\s*\*?\s*(?P<n>\w+)\s*\([^)]*\)?", None),     # public in a file without exports
        (r"^\s+(?:public\s+|static\s+|async\s+|get\s+|set\s+)*(?P<n>[A-Za-z]\w*)\s*\([^)]*\)\s*(?::\s*[^{;]+)?\{\s*$", False),
        (r"^\s*(?:const|let|var)\s+(?P<n>\w+)\s*=\s*(?:async\s+)?(?:function\b|\([^)]*\)\s*=>|\w+\s*=>)", False),
    ],
    "go": [
        (r"^func\s+(?:\([^)]*\)\s*)?(?P<n>[A-Z]\w*)\s*(?:\[[^\]]*\])?\([^)]*\)?[^{]*", True),
        (r"^type\s+(?P<n>[A-Z]\w*)\s+(?:struct|interface|func|\w+)", True),
        (r"^func\s+(?:\([^)]*\)\s*)?(?P<n>[a-z_]\w*)\s*\(", False),
    ],
    "rust": [
        (r"^\s*pub(?:\([^)]*\))?\s+(?:async\s+)?(?:unsafe\s+)?(?:const\s+)?(?:extern\s+\"[^\"]*\"\s+)?fn\s+(?P<n>\w+)\s*(?:<[^>]*>)?\s*\([^)]*\)?[^{]*", True),
        (r"^\s*pub(?:\([^)]*\))?\s+(?:struct|enum|trait|type|mod|union)\s+(?P<n>\w+)", True),
        (r"^\s*(?:async\s+)?(?:unsafe\s+)?(?:const\s+)?fn\s+(?P<n>\w+)", False),
    ],
    "java": [
        (r"^\s*public\s+(?:(?:static|final|abstract|sealed|non-sealed|strictfp)\s+)*(?:class|interface|enum|record|@interface)\s+(?P<n>\w+)[^{]*", True),
        (r"^\s*public\s+(?:(?:static|final|abstract|synchronized|default|native)\s+)*(?:<[^>]+>\s+)?[\w<>\[\],.? ]+\s+(?P<n>\w+)\s*\([^)]*\)?[^{;]*", True),
        (r"^\s*(?:(?:private|protected|static|final|abstract|synchronized)\s+)+(?:<[^>]+>\s+)?[\w<>\[\],.? ]+\s+(?P<n>\w+)\s*\([^)]*\)?[^;]*\{?\s*$", False),
    ],
    "kotlin": [
        (r"^\s*(?!.*\b(?:private|protected|internal)\b)(?:(?:public|open|abstract|data|sealed|enum|inner|value|annotation)\s+)*(?:class|interface|object)\s+(?P<n>\w+)[^{]*", True),
        (r"^\s*(?!.*\b(?:private|protected|internal)\b)(?:(?:public|open|abstract|override|inline|suspend|operator|infix|tailrec)\s+)*fun\s+(?:<[^>]*>\s*)?(?:[\w.<>]+\.)?(?P<n>\w+)\s*\([^)]*\)?[^{=]*", True),
        (r"^\s*(?:(?:private|protected|internal|override|suspend|inline)\s+)*fun\s+(?:<[^>]*>\s*)?(?:[\w.<>]+\.)?(?P<n>\w+)\s*\(", False),
    ],
    "csharp": [
        (r"^\s*public\s+(?:(?:static|sealed|abstract|partial|readonly|record|ref)\s+)*(?:class|interface|enum|struct|record)\s+(?P<n>\w+)[^{]*", True),
        (r"^\s*public\s+(?:(?:static|virtual|override|abstract|async|sealed|extern|new|partial|unsafe)\s+)*[\w<>\[\],.?() ]+\s+(?P<n>\w+)\s*(?:<[^>]*>)?\s*\([^)]*\)?[^{;=]*", True),
        (r"^\s*(?:(?:private|protected|internal|static|virtual|override|async)\s+)+[\w<>\[\],.? ]+\s+(?P<n>\w+)\s*\([^)]*\)?[^;]*$", False),
    ],
    "php": [
        (r"^\s*(?:abstract\s+|final\s+|readonly\s+)*(?:class|interface|trait|enum)\s+(?P<n>\w+)[^{]*", True),
        (r"^\s*(?:abstract\s+|final\s+)?public\s+(?:static\s+)?function\s+(?P<n>\w+)\s*\([^)]*\)?[^{;]*", True),
        (r"^function\s+(?P<n>\w+)\s*\([^)]*\)?[^{]*", True),
        (r"^\s*(?:abstract\s+|final\s+)?(?:private|protected)\s+(?:static\s+)?function\s+(?P<n>\w+)", False),
        (r"^\s+function\s+(?P<n>\w+)\s*\(", True),
    ],
    "ruby": [
        (r"^\s*(?:class|module)\s+(?P<n>[A-Z][\w:]*)[^\n]*", True),
        (r"^\s*def\s+(?P<n>(?:self\.)?\w+[?!=]?)\s*(?:\([^)]*\))?", True),
    ],
    "dart": [
        (r"^\s*(?:abstract\s+|sealed\s+|base\s+|final\s+|interface\s+)*(?:class|mixin|enum|extension)\s+(?P<n>[A-Za-z]\w*)[^{]*", True),
        (r"^(?!\s)(?!(?:import|export|part|library|return|typedef)\b)[\w<>?, ]*?\s*(?P<n>[a-zA-Z]\w*)\s*\([^)]*\)?\s*(?:async\*?|sync\*)?\s*(?:\{|=>)", True),
        (r"^\s+(?:static\s+|@override\s+)?[\w<>?, ]+\s+(?P<n>[a-zA-Z_]\w*)\s*\([^)]*\)\s*(?:async\*?)?\s*\{\s*$", False),
    ],
    "swift": [
        (r"^\s*(?!.*\b(?:private|fileprivate)\b)(?:@\w+\s+)*(?:(?:public|open|internal|final|static|class|override|mutating|nonisolated)\s+)*(?:func|class|struct|enum|protocol|actor|extension)\s+(?P<n>\w+)[^{]*", True),
        (r"^\s*(?:private|fileprivate)\s+(?:(?:static|final|override|mutating)\s+)*func\s+(?P<n>\w+)", False),
    ],
    "elixir": [
        (r"^\s*defmodule\s+(?P<n>[\w.]+)", True),
        (r"^\s*def\s+(?P<n>\w+[?!]?)\s*(?:\([^)]*\))?", True),
        (r"^\s*defp\s+(?P<n>\w+[?!]?)", False),
    ],
    "cheader": [
        (r"^(?!\s)(?!typedef\b|return\b|#)(?:[A-Za-z_][\w\s\*&:<>,]*?[\s\*&])(?P<n>[A-Za-z_]\w*)\s*\([^;{]*\)\s*(?:const\s*)?(?:noexcept\s*)?;", True),
        (r"^(?:typedef\s+)?(?:struct|class|enum|union)\s+(?P<n>[A-Za-z_]\w*)\s*[{:]?", True),
    ],
    "c": [
        (r"^(?!\s)(?!static\b|return\b|typedef\b|#|else\b)(?:[A-Za-z_][\w\s\*&:<>,]*?[\s\*&])(?P<n>[A-Za-z_]\w*(?:::~?\w+)?)\s*\([^;]*\)\s*(?:const\s*)?\{?\s*$", True),
        (r"^static\s+[\w\s\*&]*?(?P<n>[A-Za-z_]\w*)\s*\([^;]*\)\s*\{?\s*$", False),
    ],
}
COMPILED = {k: [(re.compile(p), pub) for p, pub in v] for k, v in PATTERNS.items()}


def brace_end(lines, i):
    """Last line (1-based) of the brace block that opens on line i (0-based) or within 3 lines."""
    depth = 0
    opened = False
    for j in range(i, len(lines)):
        s = re.sub(r"\"(?:\\.|[^\"\\])*\"|'(?:\\.|[^'\\])*'|`[^`]*`", "\"\"", lines[j])
        s = re.sub(r"//.*$|#.*$" if not s.lstrip().startswith("#") else r"$^", "", s)
        for ch in s:
            if ch == "{":
                depth += 1
                opened = True
            elif ch == "}":
                depth -= 1
                if opened and depth <= 0:
                    return j + 1
        if not opened and (j - i >= 3 or s.rstrip().endswith(";")):
            return 0
    return 0


def end_end(lines, i):
    """Last line (1-based) of a def ... end block (Ruby, Elixir) by indentation."""
    ind = len(lines[i]) - len(lines[i].lstrip())
    if re.search(r"\bdo:\s|\bend\s*$", lines[i]) and not re.search(r"\bdo\s*$", lines[i]):
        return i + 1
    for j in range(i + 1, len(lines)):
        s = lines[j]
        if s.strip() and len(s) - len(s.lstrip()) == ind and re.match(r"^\s*end\b", s):
            return j + 1
    return 0


def pattern_defs(text, lang):
    lines = text.splitlines()
    has_exports = lang == "js" and re.search(r"^\s*export\b|^module\.exports\b", text, re.M) is not None
    out = []
    private_from = None                              # Ruby: defs after a bare `private`
    for i, line in enumerate(lines):
        if lang == "ruby":
            if re.match(r"^\s*(private|protected)\s*$", line):
                private_from = len(line) - len(line.lstrip())
            elif re.match(r"^\s*(class|module)\s", line):
                private_from = None
        for rx, pub in COMPILED[lang]:
            m = rx.match(line)
            if not m:
                continue
            name = m.group("n")
            if name in KEYWORDS:
                break
            if pub is None:
                pub = not has_exports
            if lang == "ruby" and private_from is not None and len(line) - len(line.lstrip()) >= private_from:
                pub = False
            if lang in ("ruby", "elixir"):
                end = end_end(lines, i)
            else:
                end = brace_end(lines, i)
            out.append((i + 1, name, clean_sig(m.group(0)), doc_above(lines, i), bool(pub), end))
            break
    return out


_CTAGS = None


def ctags_defs(root, path):
    global _CTAGS
    if _CTAGS is None:
        exe = shutil.which("ctags")
        ok = False
        if exe:
            try:
                v = subprocess.run([exe, "--version"], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL).stdout
                ok = b"Universal Ctags" in v
            except OSError:
                ok = False
        _CTAGS = exe if ok else ""
    if not _CTAGS:
        return None
    try:
        r = subprocess.run([_CTAGS, "-f", "-", "--fields=+nKSe", "--extras=-F", path], cwd=root,
                           stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    except OSError:
        return None
    out = []
    for line in r.stdout.decode("utf-8", "replace").splitlines():
        parts = line.split("\t")
        if len(parts) < 4:
            continue
        f = dict(p.split(":", 1) for p in parts[3:] if ":" in p)
        if f.get("kind") not in ("function", "method", "class", "module", "struct", "interface", "subroutine"):
            continue
        n = int(f.get("line", "0") or 0)
        sig = "%s %s%s" % (f.get("kind"), parts[0], f.get("signature", ""))
        out.append((n, parts[0], clean_sig(sig), "", f.get("access", "public") == "public", int(f.get("end", "0") or 0)))
    return sorted(out)


def definitions(root, path, text):
    lang = lang_of(path)
    if lang == "python":
        return python_defs(text)
    if lang == "ctags":
        return ctags_defs(root, path) or []
    return pattern_defs(text, lang) if lang in COMPILED else []


# ---- index

def phase_dirs(root, phase, files):
    """Directories of the project named by the phase's ROADMAP entry or its RESEARCH.md."""
    if phase in ("", "-"):
        return set()
    text = ""
    try:
        with open(os.path.join(root, ".gsd", "ROADMAP.md"), encoding="utf-8", errors="replace") as f:
            rm = f.read()
        m = re.search(r"^#+\s*Phase\s+0*%s\b.*?(?=^#+\s*Phase\s|\Z)" % re.escape(phase), rm, re.M | re.S | re.I)
        text += m.group(0) if m else ""
    except OSError:
        pass
    try:
        with open(os.path.join(root, ".gsd", "phases", phase, "RESEARCH.md"), encoding="utf-8", errors="replace") as f:
            text += "\n" + f.read()
    except OSError:
        pass
    dirs = {f.rsplit("/", 1)[0] for f in files if "/" in f}
    out = set()
    for tok in re.findall(r"[A-Za-z0-9_.\-]+(?:/[A-Za-z0-9_.\-]+)+", text):
        tok = tok.strip("./")
        for d in dirs:
            if d == tok or d.startswith(tok + "/") or (tok.startswith(d + "/") and "/" not in tok[len(d) + 1:]
                                                            and os.path.splitext(tok)[1] != ""):
                out.add(d)
    return out


def index(root, phase, limit):
    limit = int(limit)
    files = source_files(root)
    per = []
    nolang = {}
    for p in files:
        text = read_file(root, p)
        if text is None:
            continue
        if lang_of(p) == "ctags" and ctags_defs(root, p) is None:
            ext = os.path.splitext(p)[1]
            nolang[ext] = nolang.get(ext, 0) + 1
            continue
        defs = [d for d in definitions(root, p, text) if d[4]]
        if defs:
            per.append((p, defs))
    first = phase_dirs(root, phase, [p for p, _ in per])
    per.sort(key=lambda x: (0 if any(x[0].startswith(d + "/") for d in first) else 1, x[0]))
    nsym = sum(len(d) for _, d in per)
    head = ["# Code index", "",
            "Public definitions of the project: %d in %d file(s), written by gsd-hyb index (tests and generated"
            % (nsym, len(per)),
            "files left out). Each line: line number, signature, first line of its doc comment. A plan task",
            "names what it reuses as `<reuse>path::symbol</reuse>`; read only those lines, not whole files.",
            "Found by pattern except Python (ast): a definition over several lines may be missing.", ""]
    body = []
    rest = {}
    used = 0
    for p, defs in per:
        block = ["## " + p] + ["- %d %s%s" % (d[0], d[2], " \u2014 " + d[3] if d[3] else "") for d in defs] + [""]
        if used + len(block) <= limit or not body:
            body += block
            used += len(block)
        else:
            top = p.split("/")[0] + "/" if "/" in p else "(root)"
            f, s = rest.get(top, (0, 0))
            rest[top] = (f + 1, s + len(defs))
    if rest:
        body += ["## Not listed (index limit: %d lines)" % limit, "",
                 "Search these with grep when a task touches them:", ""]
        body += ["- %s %d file(s), %d definition(s)" % (k, f, s) for k, (f, s) in sorted(rest.items())] + [""]
    if nolang:
        body += ["## Not indexed", "", "No pattern for these languages and no universal-ctags installed:", ""]
        body += ["- %s: %d file(s)" % (k, n) for k, n in sorted(nolang.items())] + [""]
    path = os.path.join(root, ".gsd", "CODE_INDEX.md")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(head + body).rstrip("\n") + "\n")
    note = ""
    if rest:
        note = "; %d file(s) over the limit summed up per directory" % sum(f for f, _ in rest.values())
    if first:
        note += "; first: " + ", ".join(sorted(first)[:3]) + (" ..." if len(first) > 3 else "")
    print("index: %d definition(s) in %d file(s)%s -> .gsd/CODE_INDEX.md" % (nsym, len(per), note))


# ---- <reuse> in plans

def plan_entries(path):
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            text = f.read()
    except OSError:
        return [], []
    reuse = []
    for block in re.findall(r"<reuse>(.*?)</reuse>", text, re.S):
        for e in re.split(r"[\n,]", block):
            e = e.strip().strip("`").strip()
            if e.startswith("- "):
                e = e[2:].strip()
            if e and e.lower() not in ("none", "-", "n/a"):
                reuse.append(e)
    files = []
    for block in re.findall(r"<files>(.*?)</files>", text, re.S):
        files += [x.strip().strip("`").lstrip("./") for x in re.split(r"[\n,]", block) if x.strip()]
    return reuse, files


def reuse_check(root, phase):
    d = os.path.join(root, ".gsd", "phases", phase)
    try:
        names = sorted(n for n in os.listdir(d) if n.endswith("-PLAN.md"))
    except OSError:
        return
    planned = set()
    for n in names:
        planned |= set(plan_entries(os.path.join(d, n))[1])
    cache = {}
    for n in names:
        if os.path.isfile(os.path.join(d, n[:-len("-PLAN.md")] + "-SUMMARY.md")):
            continue
        for e in plan_entries(os.path.join(d, n))[0]:
            if "::" not in e:
                print("E\t%s: <reuse> %s is not path::symbol (e.g. src/api/users.ts::parseUser)" % (n, e))
                continue
            path, sym = e.split("::", 1)
            path = path.strip().lstrip("./")
            sym = re.sub(r"\(.*$", "", sym.strip())
            if not os.path.isfile(os.path.join(root, path)):
                if path not in planned:
                    print("E\t%s: <reuse> %s: %s does not exist (and no plan of the phase creates it)" % (n, e, path))
                continue
            if path not in cache:
                text = read_file(root, path)
                cache[path] = {x[1] for x in definitions(root, path, text or "")}
                cache[path] |= {x.split(".")[-1] for x in cache[path]}
            if sym not in cache[path] and sym.split(".")[-1] not in cache[path] and lang_of(path):
                print("E\t%s: <reuse> %s: no definition %s in %s (see .gsd/CODE_INDEX.md)" % (n, e, sym, path))


# ---- duplicates and long functions

COMMENT_RX = re.compile(r"^(//|#(?!include)|/\*|\*|--|%|;)")
TRIVIAL_RX = re.compile(r"^[\s{}()\[\];,]*$|^(end|else|\}\s*else\s*\{|break;?|return;?|pass|try:|finally:|\)\s*;?)$")
IMPORT_RX = re.compile(r"^(import|from\s+\S+\s+import|#include|using|require|use|package|namespace|export\s+\*|export\s*\{)\b")


def norm_lines(text):
    """[(normalized text, 1-based line)] of the lines that carry code."""
    out = []
    for i, line in enumerate(text.splitlines()):
        s = line.strip()
        if not s or COMMENT_RX.match(s) or TRIVIAL_RX.match(s) or IMPORT_RX.match(s):
            continue
        out.append((re.sub(r"\s+", " ", s), i + 1))
    return out


def windows(text):
    """[(hash, first line, last line)] of every WINDOW-line window of code."""
    nl = norm_lines(text)
    out = []
    for k in range(len(nl) - WINDOW + 1):
        w = nl[k:k + WINDOW]
        if sum(len(x[0]) for x in w) < WINDOW_CHARS:
            continue
        h = hashlib.sha1("\n".join(x[0] for x in w).encode("utf-8")).hexdigest()[:16]
        out.append((h, w[0][1], w[-1][1]))
    return out


def added_lines(root, base, path, untracked):
    if path in untracked:
        return None                                   # every line is new
    raw = git(root, ["-c", "core.quotepath=off", "diff", "-U0", "--no-color", "--no-ext-diff", base, "--", path]) or b""
    out = set()
    for m in re.finditer(rb"^@@ -\S+ \+(\d+)(?:,(\d+))? @@", raw, re.M):
        start, n = int(m.group(1)), int(m.group(2) if m.group(2) is not None else 1)
        out.update(range(start, start + n))
    return out


def merge(items):
    """Overlapping (file, a, b, other) windows of one file become ranges."""
    out = []
    for f, a, b, o in sorted(items):
        if out and out[-1][0] == f and a <= out[-1][2] + 1:
            out[-1][2] = max(out[-1][2], b)
        else:
            out.append([f, a, b, o])
    return out


def reuse_section(root, phase, base):
    if base == "-":
        print("#reuse skip")
        print("## Reuse\n\n### copied: SKIP (no BASELINE.md from plan-check: no base commit to compare with)\n")
        return
    changed = (git(root, ["-c", "core.quotepath=off", "diff", "--name-only", base]) or b"").decode("utf-8", "replace").split("\n")
    untracked = set((git(root, ["-c", "core.quotepath=off", "ls-files", "--others", "--exclude-standard"]) or b"")
                    .decode("utf-8", "replace").split("\n"))
    now_files = source_files(root)
    changed = sorted({p.strip() for p in changed + list(untracked) if p.strip()} & set(now_files))
    base_text = read_at(root, base, source_files(root, base))
    base_where = {}
    for p, text in sorted(base_text.items()):
        for h, a, b in windows(text):
            base_where.setdefault(h, (p, a, b))
    now_text = {p: read_file(root, p) for p in now_files}
    count = {}
    now_where = {}
    for p in now_files:
        for h, a, b in windows(now_text[p] or ""):
            count[h] = count.get(h, 0) + 1
            now_where.setdefault(h, []).append((p, a, b))
    copied, among, long_fns = [], [], []
    for p in changed:
        text = now_text.get(p) or ""
        added = added_lines(root, base, p, untracked)
        for h, a, b in windows(text):
            if added is not None and not any(x in added for x in range(a, b + 1)):
                continue
            if h in base_where and count.get(h, 0) >= 2:
                o = base_where[h]
                if o[0] == p and base_text.get(p) is not None and o[1] == a:
                    continue
                copied.append((p, a, b, "%s:%d" % (o[0], o[1])))
            elif h not in base_where and count.get(h, 0) >= 2:
                other = next((x for x in now_where[h] if (x[0], x[1]) != (p, a)), None)
                if other and (other[0], other[1]) < (p, a):
                    among.append((p, a, b, "%s:%d" % (other[0], other[1])))
        for line, name, sig, doc, pub, end in definitions(root, p, text):
            if end and end - line + 1 > LONG and (added is None or any(x in added for x in range(line, end + 1))):
                if not sig.startswith(("class ", "module ", "defmodule")) and not re.match(r"^\s*(class|struct|interface|enum|trait|impl|object)\b", sig) \
                        and not re.search(r"\b(class|struct|interface|enum|trait|protocol|extension|mod|module)\s+" + re.escape(name.split(".")[-1]) + r"\b", sig):
                    long_fns.append((p, line, name, end - line + 1))
    copied, among = merge(copied), merge(among)
    print("#reuse fail %d" % len(copied) if copied else "#reuse pass")
    print("## Reuse\n")
    print("Base: commit %s (BASELINE.md). Code added since then, compared in windows of %d lines (blank lines,\n"
          "comments and imports ignored) with the code at the base and with itself; functions over %d lines\n"
          "that the phase added or changed. Definitions other than Python's are found by pattern.\n" % (base, WINDOW, LONG))
    if copied:
        print("### copied: FAIL (%d new copy(ies) of code that existed before the phase: reuse it, or extract a\nshared function)\n" % len(copied))
        for f, a, b, o in copied[:20]:
            print("- %s:%d-%d repeats %s" % (f, a, b, o))
        if len(copied) > 20:
            print("- (+%d more)" % (len(copied) - 20))
        print("")
    else:
        print("### copied: PASS (no new copy of code that existed before the phase)\n")
    if among:
        print("### repeated in new code: INFO (%d: a shared function may be simpler)\n" % len(among))
        for f, a, b, o in among[:20]:
            print("- %s:%d-%d repeats %s" % (f, a, b, o))
        print("")
    if long_fns:
        print("### long functions: INFO (%d over %d lines, added or changed by the phase)\n" % (len(long_fns), LONG))
        for f, line, name, n in long_fns[:20]:
            print("- %s:%d %s: %d lines" % (f, line, name, n))
        print("")


def main(a):
    try:
        sys.stdout.reconfigure(encoding="utf-8", newline="\n")
    except AttributeError:
        pass
    if len(a) == 4 and a[0] == "index":
        index(a[1], a[2], a[3])
    elif len(a) == 3 and a[0] == "reuse-check":
        reuse_check(a[1], a[2])
    elif len(a) == 4 and a[0] == "reuse":
        reuse_section(a[1], a[2], a[3])
    else:
        print("usage: indextools.py index|reuse-check|reuse ... (see the file's docstring)")
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
