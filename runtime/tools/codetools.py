"""gsd-hyb code tools, called by gsd-hyb.ps1 and gsd-hyb.sh (same program, so both give the same bytes).

Text processing only: the scripts run the project's commands, this file reads files and outputs.
Standard library only.

  codetools.py detect <root> <python>
      The project's own linter, type checker, test runner and formatter, read from its config
      files (nothing is run or installed). One line per kind: "<kind><TAB><command><TAB><source>";
      command and source are empty when nothing is found. Kinds: lint, typecheck, test, format.
      Ecosystems, first match wins per kind: npm/pnpm/yarn/bun, Python, Go, Rust, Maven/Gradle,
      .NET, PHP (composer), Ruby, CMake, Dart/Flutter, SwiftPM, Elixir. A formatter is used only
      with the project's own config, or when the language has one official formatter (gofmt,
      dart format). Anything else: the project sets code.<kind>=<command> itself.
  codetools.py problems <root> <output file>
      The key of every problem in a linter's output that names a project file: "<file><TAB><message
      without positions and numbers>", so a problem keeps its key when the code around it moves.
  codetools.py gsd-count <root> <output file>
      How many problems of a linter's output name only files of GSD or gsd-hyb (.agent/,
      .agents/, .gemini/, .gsd/): plan-check records it in BASELINE.md as <kind>_gsd.
  codetools.py gsd-scope <root> <phase>
      plan-check: when BASELINE.md has <kind>_gsd (the project's own linter or type checker reaches
      GSD's files, so a project-wide run fails on them), one "E<TAB><message>" line per kind until a
      plan of the phase names all four folders (the task that excludes them in the tool's config).
  codetools.py compare <root> <output file> <files file|-> <baseline file|-> <section>
      The problems of the output in the listed files (- = every file) that are not in the section
      of the baseline (counted per key). First line "#compare <total> <in files> <new> <old> <gsd>"
      then one line per new problem.
  codetools.py suppressions <root> <diff file> <untracked list file> [<files file>]
      Lines added in the diff (git diff -U0), or present in the untracked files, that silence a
      linter or type checker rule: "<file>:<line>: <text>". With a files file (- = every file),
      only the listed files.
  codetools.py format-files <command> <files file>
      The listed files the formatter accepts (by extension, for the formatters it knows).
  codetools.py envlink <root> <worktrees root>
      Only when root is a git worktree under <worktrees root> (an Antigravity subagent's): links
      the environment folders git ignores (.venv, venv, node_modules) from the project's main
      worktree, which Antigravity does not copy, so the project's tools run there too. A junction
      on Windows (no admin rights needed), a symlink elsewhere (then also excluded in
      .git/info/exclude). One line per link: "env: <name> linked from <main worktree>".
  codetools.py envunlink <worktree>
      Removes those links (never what they point to), before the worktree is removed.

The env subcommands are the only ones that change files (links only) or run git (read-only).
"""
import json
import os
import re
import stat
import subprocess
import sys
from collections import Counter

KINDS = ("lint", "typecheck", "test", "format")
SKIP_DIRS = (".gsd/", ".agents/", ".agent/", ".gemini/", ".gsd-hyb/", ".git/")


def read(root, name):
    try:
        with open(os.path.join(root, name), encoding="utf-8", errors="replace") as f:
            return f.read()
    except OSError:
        return None


def exists(root, *names):
    for n in names:
        if os.path.exists(os.path.join(root, n)):
            return n
    return ""


def has_section(text, rx):
    return bool(text) and re.search(rx, text, re.M) is not None


# ---- detect

def detect_js(root):
    raw = read(root, "package.json")
    if raw is None:
        return {}
    try:
        pj = json.loads(raw)
    except ValueError:
        return {}
    if not isinstance(pj, dict):
        return {}
    scripts = pj.get("scripts") if isinstance(pj.get("scripts"), dict) else {}
    if exists(root, "pnpm-lock.yaml"):
        pm = "pnpm"
    elif exists(root, "yarn.lock"):
        pm = "yarn"
    elif exists(root, "bun.lockb", "bun.lock"):
        pm = "bun"
    else:
        pm = "npm"
    run = pm + " run"
    exe = "pnpm exec" if pm == "pnpm" else "npx --no-install"
    out = {}
    t = scripts.get("test")
    if isinstance(t, str) and "no test specified" not in t:
        out["test"] = ("npm test" if pm == "npm" else run + " test", "package.json scripts.test")
    if "lint" in scripts:
        out["lint"] = (run + " lint", "package.json scripts.lint")
    else:
        f = exists(root, "eslint.config.js", "eslint.config.mjs", "eslint.config.cjs", "eslint.config.ts",
                   ".eslintrc", ".eslintrc.js", ".eslintrc.cjs", ".eslintrc.json", ".eslintrc.yml", ".eslintrc.yaml")
        if f or "eslintConfig" in pj:
            out["lint"] = (exe + " eslint .", f or "package.json eslintConfig")
        elif exists(root, "biome.json", "biome.jsonc"):
            out["lint"] = (exe + " biome lint .", exists(root, "biome.json", "biome.jsonc"))
    for k in ("typecheck", "type-check", "check-types", "tsc"):
        if k in scripts:
            out["typecheck"] = (run + " " + k, "package.json scripts." + k)
            break
    else:
        if exists(root, "tsconfig.json") and "tsc" not in str(scripts.get("lint", "")):
            out["typecheck"] = (exe + " tsc --noEmit", "tsconfig.json")
    f = exists(root, ".prettierrc", ".prettierrc.json", ".prettierrc.yml", ".prettierrc.yaml", ".prettierrc.json5",
               ".prettierrc.js", ".prettierrc.cjs", ".prettierrc.mjs", ".prettierrc.toml",
               "prettier.config.js", "prettier.config.cjs", "prettier.config.mjs", "prettier.config.ts")
    if f or "prettier" in pj:
        out["format"] = (exe + " prettier --write --ignore-unknown", f or "package.json prettier")
    elif exists(root, "biome.json", "biome.jsonc"):
        out["format"] = (exe + " biome format --write --files-ignore-unknown=true", exists(root, "biome.json", "biome.jsonc"))
    return out


def detect_python(root, python):
    marker = exists(root, "pyproject.toml", "setup.cfg", "setup.py", "requirements.txt", "pytest.ini", "tox.ini",
                    "ruff.toml", ".ruff.toml", "mypy.ini", ".flake8")
    if not marker:
        return {}
    pp = read(root, "pyproject.toml") or ""
    cfg = read(root, "setup.cfg") or ""
    tox = read(root, "tox.ini") or ""
    if exists(root, "uv.lock"):
        tool = lambda name: "uv run " + name
    elif exists(root, "poetry.lock"):
        tool = lambda name: "poetry run " + name
    elif exists(root, ".venv/bin/python"):
        tool = lambda name: ".venv/bin/python -m " + name
    elif exists(root, ".venv/Scripts/python.exe"):
        tool = lambda name: ".venv/Scripts/python -m " + name
    else:
        tool = lambda name: python + " -m " + name
    out = {}
    if has_section(pp, r"^\[tool\.pytest"):
        out["test"] = (tool("pytest") + " -q", "pyproject.toml [tool.pytest]")
    elif exists(root, "pytest.ini"):
        out["test"] = (tool("pytest") + " -q", "pytest.ini")
    elif has_section(cfg, r"^\[tool:pytest\]"):
        out["test"] = (tool("pytest") + " -q", "setup.cfg [tool:pytest]")
    elif has_section(tox, r"^\[pytest\]"):
        out["test"] = (tool("pytest") + " -q", "tox.ini [pytest]")
    elif exists(root, "conftest.py", "tests/conftest.py"):
        out["test"] = (tool("pytest") + " -q", exists(root, "conftest.py", "tests/conftest.py"))
    ruff = exists(root, "ruff.toml", ".ruff.toml")
    if has_section(pp, r"^\[tool\.ruff[.\]]") or ruff:
        out["lint"] = (tool("ruff") + " check --output-format=concise .", ruff or "pyproject.toml [tool.ruff]")
    elif has_section(pp, r"^\[tool\.flake8") or has_section(cfg, r"^\[flake8\]") or has_section(tox, r"^\[flake8\]") or exists(root, ".flake8"):
        out["lint"] = (tool("flake8"), "flake8 config")
    if has_section(pp, r"^\[tool\.mypy") or exists(root, "mypy.ini") or has_section(cfg, r"^\[mypy\]"):
        out["typecheck"] = (tool("mypy") + " .", "mypy config")
    elif has_section(pp, r"^\[tool\.pyright") or exists(root, "pyrightconfig.json"):
        out["typecheck"] = (tool("pyright"), "pyright config")
    rt = read(root, ruff) if ruff else ""
    if has_section(pp, r"^\[tool\.ruff\.format\]") or has_section(rt, r"^\[format\]"):
        out["format"] = (tool("ruff") + " format", ruff + " [format]" if ruff else "pyproject.toml [tool.ruff.format]")
    elif has_section(pp, r"^\[tool\.black\]"):
        out["format"] = (tool("black") + " -q", "pyproject.toml [tool.black]")
    return out


def detect_go(root):
    if not exists(root, "go.mod"):
        return {}
    out = {"test": ("go test ./...", "go.mod"), "format": ("gofmt -w", "go.mod (gofmt is Go's standard formatter)")}
    g = exists(root, ".golangci.yml", ".golangci.yaml", ".golangci.toml", ".golangci.json")
    out["lint"] = ("golangci-lint run", g) if g else ("go vet ./...", "go.mod")
    return out


def detect_rust(root):
    if not exists(root, "Cargo.toml"):
        return {}
    out = {"test": ("cargo test", "Cargo.toml"), "lint": ("cargo clippy --quiet", "Cargo.toml")}
    f = exists(root, "rustfmt.toml", ".rustfmt.toml")
    if f:
        out["format"] = ("rustfmt", f)
    return out


def contains(root, name, *words):
    t = read(root, name) or ""
    return any(w in t for w in words)


def detect_jvm(root):
    if exists(root, "pom.xml"):
        mvn = "./mvnw" if exists(root, "mvnw") else "mvn"
        out = {"test": (mvn + " -q test", "pom.xml")}
        if contains(root, "pom.xml", "maven-checkstyle-plugin"):
            out["lint"] = (mvn + " -q checkstyle:check", "pom.xml checkstyle plugin")
        return out
    b = exists(root, "build.gradle.kts", "build.gradle")
    if not b:
        return {}
    g = "./gradlew" if exists(root, "gradlew") else "gradle"
    out = {"test": (g + " test -q", b)}
    if contains(root, b, "detekt"):
        out["lint"] = (g + " detekt -q", b + " detekt")
    elif contains(root, b, "ktlint"):
        out["lint"] = (g + " ktlintCheck -q", b + " ktlint")
    elif contains(root, b, "checkstyle"):
        out["lint"] = (g + " checkstyleMain -q", b + " checkstyle")
    return out


def detect_dotnet(root):
    names = sorted(n for n in os.listdir(root) if n.endswith((".sln", ".csproj", ".fsproj", ".vbproj")))
    if not names:
        return {}
    out = {"test": ("dotnet test", names[0]), "typecheck": ("dotnet build --nologo -v q", names[0] + " (the compiler)")}
    if exists(root, ".editorconfig"):
        out["format"] = ("dotnet format --include", ".editorconfig")
    return out


def detect_php(root):
    raw = read(root, "composer.json")
    if raw is None:
        return {}
    try:
        cj = json.loads(raw)
    except ValueError:
        cj = {}
    scripts = cj.get("scripts") if isinstance(cj, dict) and isinstance(cj.get("scripts"), dict) else {}
    out = {}
    if "test" in scripts:
        out["test"] = ("composer test", "composer.json scripts.test")
    elif exists(root, "phpunit.xml", "phpunit.xml.dist"):
        out["test"] = ("vendor/bin/phpunit", exists(root, "phpunit.xml", "phpunit.xml.dist"))
    if "lint" in scripts:
        out["lint"] = ("composer lint", "composer.json scripts.lint")
    f = exists(root, "phpstan.neon", "phpstan.neon.dist", "phpstan.dist.neon")
    if f:
        out["typecheck"] = ("vendor/bin/phpstan analyse --no-progress --error-format=raw", f)
    elif exists(root, "psalm.xml", "psalm.xml.dist"):
        out["typecheck"] = ("vendor/bin/psalm --no-progress", exists(root, "psalm.xml", "psalm.xml.dist"))
    f = exists(root, ".php-cs-fixer.php", ".php-cs-fixer.dist.php")
    if f:
        out["format"] = ("vendor/bin/php-cs-fixer fix -q", f)
    return out


def detect_ruby(root):
    if not exists(root, "Gemfile"):
        return {}
    out = {}
    if exists(root, ".rspec", "spec"):
        out["test"] = ("bundle exec rspec", exists(root, ".rspec", "spec"))
    elif exists(root, "Rakefile") and exists(root, "test"):
        out["test"] = ("bundle exec rake test", "Rakefile")
    if exists(root, ".rubocop.yml"):
        out["lint"] = ("bundle exec rubocop --format emacs", ".rubocop.yml")
    return out


def detect_cmake(root):
    if not exists(root, "CMakeLists.txt"):
        return {}
    out = {"test": ("cmake -S . -B build && cmake --build build && ctest --test-dir build --output-on-failure", "CMakeLists.txt")}
    if exists(root, ".clang-tidy"):
        out["lint"] = ("run-clang-tidy -p build -quiet", ".clang-tidy")
    if exists(root, ".clang-format"):
        out["format"] = ("clang-format -i", ".clang-format")
    return out


def detect_dart(root):
    if not exists(root, "pubspec.yaml"):
        return {}
    t = "flutter" if has_section(read(root, "pubspec.yaml"), r"^\s+sdk:\s*flutter") else "dart"
    return {"test": (t + " test", "pubspec.yaml"), "lint": (t + " analyze", "pubspec.yaml"),
            "format": ("dart format", "pubspec.yaml (dart format is Dart's standard formatter)")}


def detect_swift(root):
    if not exists(root, "Package.swift"):
        return {}
    out = {"test": ("swift test", "Package.swift")}
    if exists(root, ".swiftlint.yml"):
        out["lint"] = ("swiftlint lint --quiet", ".swiftlint.yml")
    if exists(root, ".swiftformat"):
        out["format"] = ("swiftformat --quiet", ".swiftformat")
    return out


def detect_elixir(root):
    if not exists(root, "mix.exs"):
        return {}
    out = {"test": ("mix test", "mix.exs")}
    if exists(root, ".credo.exs"):
        out["lint"] = ("mix credo --format oneline", ".credo.exs")
    if exists(root, ".formatter.exs"):
        out["format"] = ("mix format", ".formatter.exs")
    return out


def detect(root, python):
    found = [detect_js(root), detect_python(root, python), detect_go(root), detect_rust(root), detect_jvm(root),
             detect_dotnet(root), detect_php(root), detect_ruby(root), detect_cmake(root), detect_dart(root),
             detect_swift(root), detect_elixir(root)]
    for kind in KINDS:
        cmd, src = "", ""
        for d in found:
            if kind in d:
                cmd, src = d[kind]
                break
        print(kind + "\t" + cmd + "\t" + src)


# ---- linter output

ANSI = re.compile(r"\x1b\[[0-9;]*[A-Za-z]")
LOC = re.compile(r"((?:[A-Za-z]:)?[^\s:()\[\]\"'<>|,]*[^\s:()\[\]\"'<>|,.]\.[A-Za-z0-9_]+)(?::(\d+)(?::(\d+))?|\((\d+),(\d+)\))")
STYLISH = re.compile(r"^\s+(\d+):(\d+)\s+(.*)$")


def rel_path(root, p):
    """The project-relative path of p ("/" separators), or "" when p is not a file of the project."""
    p = norm_path(root, p)
    if not p or p.startswith(SKIP_DIRS):
        return ""
    return p if os.path.isfile(os.path.join(root, p)) else ""


def gsd_path(root, p):
    """True when p is a file under GSD's or gsd-hyb's own folders (.agents/, .gsd/, ...)."""
    p = norm_path(root, p)
    return bool(p) and p.startswith(SKIP_DIRS) and os.path.isfile(os.path.join(root, p))


def norm_path(root, p):
    """p relative to root with "/" separators, or "" when it is outside root."""
    p = p.replace("\\", "/")
    m = re.match(r"^/([a-zA-Z])/(.*)$", p)  # Git Bash style /c/Users/...
    if m and os.name == "nt":
        p = m.group(1) + ":/" + m.group(2)
    if os.path.isabs(p):
        try:
            r = os.path.relpath(p, root)
        except ValueError:
            return ""
        p = r.replace("\\", "/")
        if p.startswith("../"):
            return ""
    while p.startswith("./"):
        p = p[2:]
    return p


def norm_msg(m):
    m = re.sub(r"\d+", "N", m)
    m = re.sub(r"\s+", " ", m).strip(" :-")
    return m


GSD_FILE = "\0gsd"  # problems() state: the stylish lines that follow belong to a GSD file


def problems(root, path, gsd=None):
    """[(file, key, line)] for every problem tied to a project file. gsd, a list, gets one item per
    problem tied to a file of GSD or gsd-hyb (they are not the project's)."""
    with open(path, encoding="utf-8", errors="replace") as f:
        text = f.read()
    out = []
    current = ""
    for raw in text.splitlines():
        line = ANSI.sub("", raw).rstrip()
        if not line.strip():
            current = ""
            continue
        hit = None
        for m in LOC.finditer(line):
            r = rel_path(root, m.group(1))
            if r:
                hit = (m, r)
                break
        if not hit and any(gsd_path(root, m.group(1)) for m in LOC.finditer(line)):
            if gsd is not None:
                gsd.append(line)
            current = ""
            continue
        if hit:
            m, r = hit
            msg = line[:m.start()] + " " + line[m.end():]
            out.append((r, r + "\t" + norm_msg(msg), line.strip()))
            current = ""
            continue
        r = rel_path(root, line.strip())
        if r:  # eslint "stylish": the file on its own line, then "  line:col  message" lines
            current = r
            continue
        if gsd_path(root, line.strip()):
            current = GSD_FILE
            continue
        m = STYLISH.match(line)
        if current == GSD_FILE:
            if m and gsd is not None:
                gsd.append(line)
        elif current and m:
            out.append((current, current + "\t" + norm_msg(m.group(3)), "%s:%s:%s: %s" % (current, m.group(1), m.group(2), re.sub(r"\s+", " ", m.group(3)).strip())))
    return out


def gsd_count(root, path):
    gsd = []
    problems(root, path, gsd)
    return len(gsd)


GSD_NAMES = (r"\.agent(?![\w-])", r"\.agents(?![\w-])", r"\.gemini(?![\w-])", r"\.gsd(?![\w-])")


def front(text):
    """The key: value pairs of a file's --- frontmatter."""
    out = {}
    lines = (text or "").splitlines()
    if not lines or lines[0].strip() != "---":
        return out
    for l in lines[1:]:
        if l.strip() == "---":
            break
        k, sep, v = l.partition(":")
        if sep:
            out[k.strip()] = v.strip()
    return out


def gsd_scope(root, phase):
    d = os.path.join(root, ".gsd", "phases", phase)
    fm = front(read(d, "BASELINE.md"))
    kinds = [k for k in ("lint", "typecheck") if fm.get(k + "_gsd", "0") not in ("", "0")]
    if not kinds:
        return
    try:
        names = sorted(os.listdir(d))
    except OSError:
        names = []
    for f in names:
        if f.endswith("-PLAN.md"):
            t = read(d, f) or ""
            if all(re.search(rx, t) for rx in GSD_NAMES):
                return
    for k in kinds:
        print("E\t%s: `%s` reports %s problem(s) only in GSD and gsd-hyb files, so a project-wide %s run "
              "fails on them: a wave-1 task must exclude .agent/, .agents/, .gemini/ and .gsd/ in the %s's "
              "own config (or set code.%s to a command that skips them)"
              % (k, fm.get(k, ""), fm[k + "_gsd"], k, "linter" if k == "lint" else "type checker", k))


def baseline_keys(path, section):
    """Problem keys of a "## <section>" block of BASELINE.md (inside its ~~~~ fence)."""
    if path == "-" or not os.path.isfile(path):
        return Counter()
    keys = Counter()
    insec = infence = False
    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f.read().splitlines():
            if line.startswith("## "):
                insec = line[3:].split(" ")[0] == section
                infence = False
                continue
            if insec and line.startswith("~~~~"):
                infence = not infence
                continue
            if insec and infence and "\t" in line:
                keys[line] += 1
    return keys


def read_list(path):
    if path == "-":
        return None
    with open(path, encoding="utf-8", errors="replace") as f:
        return set(l.strip().replace("\\", "/") for l in f.read().splitlines() if l.strip())


def compare(root, path, files_path, base_path, section):
    gsd = []
    probs = problems(root, path, gsd)
    files = read_list(files_path)
    base = baseline_keys(base_path, section)
    new, inside, old = [], 0, 0
    for r, key, line in probs:
        if files is not None and r not in files:
            continue
        inside += 1
        if base[key] > 0:
            base[key] -= 1
            old += 1
        else:
            new.append(line)
    print("#compare %d %d %d %d %d" % (len(probs), inside, len(new), old, len(gsd)))
    for l in new:
        print(l)


# ---- suppressions

SUPP = re.compile(r"noqa|type:\s*ignore|eslint-disable|@ts-ignore|@ts-expect-error|@ts-nocheck|biome-ignore|"
                  r"pylint:\s*disable|nolint|#\[allow\(|NOSONAR|istanbul ignore|pragma: no cover", re.I)


def suppressions(root, diff_path, untracked_path, files_path="-"):
    only = read_list(files_path)
    out = []
    cur, n = "", 0
    with open(diff_path, encoding="utf-8", errors="replace") as f:
        for line in f.read().splitlines():
            if line.startswith("+++ "):
                p = line[4:].strip()
                cur = p[2:] if p.startswith("b/") else ""
                if cur.startswith(SKIP_DIRS) or (only is not None and cur not in only):
                    cur = ""
            elif line.startswith("@@"):
                m = re.search(r"\+(\d+)", line)
                n = int(m.group(1)) if m else 0
            elif line.startswith("+") and cur:
                if SUPP.search(line[1:]):
                    out.append("%s:%d: %s" % (cur, n, line[1:].strip()))
                n += 1
    for r in sorted(read_list(untracked_path) or ()):
        if r.startswith(SKIP_DIRS) or (only is not None and r not in only):
            continue
        t = read(root, r)
        if t is None or "\0" in t:
            continue
        for i, line in enumerate(t.splitlines(), 1):
            if SUPP.search(line):
                out.append("%s:%d: %s" % (r, i, line.strip()))
    for l in out:
        print(l)


# ---- formatter

FORMAT_EXT = {"ruff": (".py", ".pyi"), "black": (".py", ".pyi"), "gofmt": (".go",), "rustfmt": (".rs",),
              "dotnet": (".cs", ".vb", ".fs"), "php-cs-fixer": (".php",), "dart": (".dart",),
              "swiftformat": (".swift",), "mix": (".ex", ".exs", ".heex"),
              "clang-format": (".c", ".h", ".cc", ".cpp", ".cxx", ".hh", ".hpp", ".hxx", ".m", ".mm")}


def format_files(cmd, files_path):
    words = re.split(r"[\s/\\]+", cmd)
    ext = None
    for w, e in FORMAT_EXT.items():
        if w in words:
            ext = e
            break
    for r in sorted(read_list(files_path) or ()):
        if ext is None or r.lower().endswith(ext):
            print(r)


# ---- environment folders in subagent worktrees

ENV_DIRS = (".venv", "venv", "node_modules")


def norm_abs(p):
    return os.path.normcase(os.path.abspath(p)).rstrip("\\/")


def is_link(p):
    """True for a symlink or a Windows junction (any reparse point)."""
    try:
        st = os.lstat(p)
    except OSError:
        return False
    return stat.S_ISLNK(st.st_mode) or bool(getattr(st, "st_file_attributes", 0) & 0x400)


def envlink(root, ag):
    r = norm_abs(root)
    if not r.startswith(norm_abs(ag) + os.sep):
        return
    try:
        out = subprocess.run(["git", "-C", root, "rev-parse", "--path-format=absolute", "--git-common-dir"],
                             capture_output=True, text=True, timeout=30).stdout.strip()
    except (OSError, subprocess.SubprocessError):
        return
    if not out or os.path.basename(out.rstrip("\\/")) != ".git":
        return
    main = os.path.dirname(out.rstrip("\\/"))
    if norm_abs(main) == r:
        return
    for name in ENV_DIRS:
        src, dst = os.path.join(main, name), os.path.join(root, name)
        if not os.path.isdir(src) or os.path.lexists(dst):
            continue
        try:
            if os.name == "nt":
                import _winapi
                _winapi.CreateJunction(os.path.abspath(src), os.path.abspath(dst))
            else:
                os.symlink(os.path.abspath(src), dst, target_is_directory=True)
                # git matches "name/" patterns only on real folders: keep the link out of commits
                ex = os.path.join(out, "info", "exclude")
                os.makedirs(os.path.dirname(ex), exist_ok=True)
                old = read(os.path.dirname(ex), "exclude") or ""
                if "/" + name not in old.splitlines():
                    with open(ex, "a", encoding="utf-8") as f:
                        f.write(("" if old.endswith("\n") or not old else "\n") + "/" + name + "\n")
            print("env: %s linked from %s" % (name, main.replace("\\", "/")))
        except OSError as e:
            print("env: could not link %s (%s)" % (name, e))


def envunlink(wt):
    for name in ENV_DIRS:
        p = os.path.join(wt, name)
        if is_link(p):
            try:
                os.rmdir(p) if os.name == "nt" else os.unlink(p)
            except OSError:
                try:
                    os.unlink(p)
                except OSError:
                    pass


def main(a):
    try:
        sys.stdout.reconfigure(encoding="utf-8", newline="\n")
    except AttributeError:
        pass
    if len(a) == 3 and a[0] == "detect":
        detect(a[1], a[2])
    elif len(a) == 3 and a[0] == "problems":
        for r, key, line in problems(a[1], a[2]):
            print(key)
    elif len(a) == 3 and a[0] == "gsd-count":
        print(gsd_count(a[1], a[2]))
    elif len(a) == 3 and a[0] == "gsd-scope":
        gsd_scope(a[1], a[2])
    elif len(a) == 6 and a[0] == "compare":
        compare(a[1], a[2], a[3], a[4], a[5])
    elif len(a) in (4, 5) and a[0] == "suppressions":
        suppressions(*a[1:])
    elif len(a) == 3 and a[0] == "format-files":
        format_files(a[1], a[2])
    elif len(a) == 3 and a[0] == "envlink":
        envlink(a[1], a[2])
    elif len(a) == 2 and a[0] == "envunlink":
        envunlink(a[1])
    else:
        print("usage: codetools.py detect|problems|gsd-count|gsd-scope|compare|suppressions|format-files|envlink|envunlink ... (see the file's docstring)")
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
