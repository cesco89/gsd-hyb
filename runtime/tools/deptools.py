"""gsd-hyb dependency tools, called by gsd-hyb.ps1 and gsd-hyb.sh (same program, so both give the same bytes).

New packages are decided in research and planning: RESEARCH.md has a Dependencies table, and one
wave-1 plan of the phase lists them in its frontmatter (deps: [a, b]). These commands check that
contract without a model. Standard library only; git is run read-only.

  deptools.py plan-check <root> <phase>
      Rules for the plans not yet executed: deps: only in one wave-1 plan, every package of deps:
      in the Dependencies table of RESEARCH.md, a plan that changes a manifest or lockfile without
      deps:. One line per problem: "E<TAB><message>" (error) or "W<TAB><message>" (warning).
  deptools.py guard <root> <phase> <base commit|-> <off|dev>
      Packages added to the project's manifests since the base commit (- = HEAD) that are not
      approved. A new package is approved when a plan of the phase declares it in deps: and it is
      in the Dependencies table of RESEARCH.md or named in a checkpoint the user answered; with
      dev (deps.auto=dev), also when the table lists it with Dev = yes. First line
      "#guard <not approved>", then the report lines.
  deptools.py section <root> <phase> <base commit|-> <off|dev>
      The "Dependencies" section of PRECHECK.md. First line "#deps pass", "#deps fail <undeclared>"
      or "#deps skip", then Markdown.
  deptools.py packages <root> [<commit>]
      Every package of every manifest (working tree, or at the commit): "<name><TAB><manifest>".

Manifests read: package.json, requirements*.txt, pyproject.toml, Pipfile, go.mod, Cargo.toml,
composer.json, Gemfile, pubspec.yaml, mix.exs, *.csproj/*.fsproj/*.vbproj,
Directory.Packages.props, pom.xml, build.gradle(.kts), libs.versions.toml, Package.swift,
vcpkg.json, conanfile.txt.
"""
import json
import os
import re
import subprocess
import sys

SKIP_DIRS = (".gsd/", ".agents/", ".agent/", ".gemini/", ".gsd-hyb/", ".git/")
SKIP_PARTS = ("node_modules/", "vendor/", "site-packages/", ".venv/", "venv/", "target/", "build/", "dist/")
MANIFESTS = {
    "package.json": "npm", "pyproject.toml": "pyproject", "Pipfile": "pipfile", "go.mod": "gomod",
    "Cargo.toml": "cargo", "composer.json": "composer", "Gemfile": "gemfile", "pubspec.yaml": "pubspec",
    "mix.exs": "mix", "pom.xml": "pom", "build.gradle": "gradle", "build.gradle.kts": "gradle",
    "libs.versions.toml": "gradlecat", "Package.swift": "swift", "vcpkg.json": "vcpkg",
    "conanfile.txt": "conan", "Directory.Packages.props": "dotnet",
}
LOCKFILES = {
    "package-lock.json", "npm-shrinkwrap.json", "yarn.lock", "pnpm-lock.yaml", "bun.lock", "bun.lockb",
    "poetry.lock", "uv.lock", "Pipfile.lock", "pdm.lock", "Cargo.lock", "go.sum", "composer.lock",
    "Gemfile.lock", "pubspec.lock", "mix.lock", "packages.lock.json", "gradle.lockfile",
    "Package.resolved", "conan.lock",
}
PEP508 = re.compile(r"^\s*([A-Za-z0-9][A-Za-z0-9._-]*)")


# ---- names

def norm(name):
    """Comparison key: case and the separators - _ . do not matter (PEP 503 style)."""
    return re.sub(r"[-_.]+", "-", name.strip().lower())


def strip_version(s):
    """A package as a plan or a table writes it, without version or extras: zod@3.23 -> zod."""
    s = s.strip().strip("\"'`").strip()
    if s.startswith("@"):
        i = s.find("@", 1)
        if i > 0:
            s = s[:i]
    else:
        m = re.match(r"[^@=<>~!^ ;\[(]+", s)
        s = m.group(0) if m else ""
    if s.count(":") >= 2:              # Maven group:artifact:version
        s = ":".join(s.split(":")[:2])
    return s.strip()


def matches(declared, key):
    """True when a declared key names the manifest key (a Maven artifact may omit its group)."""
    return key in declared or (":" in key and key.split(":")[-1] in declared)


# ---- manifests

def manifest_kind(path):
    base = path.rsplit("/", 1)[-1]
    if base in MANIFESTS:
        return MANIFESTS[base]
    if re.match(r"requirements.*\.txt$", base) or ("requirements/" in path and base.endswith(".txt")):
        return "requirements"
    if re.search(r"\.(cs|fs|vb)proj$", base):
        return "dotnet"
    return ""


def skipped(path):
    p = "/" + path
    return path.startswith(SKIP_DIRS) or any("/" + s in p for s in SKIP_PARTS)


def toml_entries(text):
    """(table, key, value) of a TOML file, enough for dependency tables; arrays may span lines."""
    out = []
    table = ""
    lines = text.splitlines()
    i = 0
    while i < len(lines):
        line = lines[i]
        i += 1
        s = line.strip()
        if not s or s.startswith("#"):
            continue
        m = re.match(r"^\[\[?\s*([^\]]+?)\s*\]\]?\s*(#.*)?$", s)
        if m:
            table = re.sub(r"\s*\.\s*", ".", m.group(1).replace('"', "").replace("'", ""))
            continue
        m = re.match(r"""^((?:"[^"]*"|'[^']*'|[A-Za-z0-9_.\-]+)(?:\s*\.\s*(?:"[^"]*"|'[^']*'|[A-Za-z0-9_\-]+))*)\s*=\s*(.*)$""", s)
        if not m:
            continue
        key = m.group(1).replace('"', "").replace("'", "")
        val = m.group(2)
        depth = val.count("[") - val.count("]") + val.count("{") - val.count("}")
        while depth > 0 and i < len(lines):
            nxt = lines[i]
            i += 1
            if nxt.strip().startswith("#"):
                continue
            val += "\n" + nxt
            depth += nxt.count("[") - nxt.count("]") + nxt.count("{") - nxt.count("}")
        out.append((table, key, val))
    return out


def toml_strings(val, drop_tables=False):
    if drop_tables:
        val = re.sub(r"\{[^}]*\}", "", val)
    return [a or b for a, b in re.findall(r'"([^"]*)"|\'([^\']*)\'', val)]


def pep508_names(strings):
    out = []
    for s in strings:
        m = PEP508.match(s)
        if m:
            out.append(m.group(1))
    return out


def parse_npm(text):
    data = json.loads(text)
    out = []
    for sec in ("dependencies", "devDependencies", "optionalDependencies", "peerDependencies"):
        for name, ver in (data.get(sec) or {}).items():
            if isinstance(ver, str) and ver.startswith(("workspace:", "file:", "link:")):
                continue
            out.append(name)
    return out


def parse_requirements(text):
    out = []
    for line in text.splitlines():
        line = re.sub(r"\s+#.*$", "", line).strip()
        if not line or line.startswith(("#", "-")):
            continue
        if "://" in line and " @ " not in line:
            continue
        out += pep508_names([line])
    return out


def parse_pyproject(text):
    out = []
    for table, key, val in toml_entries(text):
        if (table == "project" and key == "dependencies") or table == "project.optional-dependencies" \
                or (table == "tool.uv" and key == "dev-dependencies") or table == "tool.pdm.dev-dependencies":
            out += pep508_names(toml_strings(val))
        elif table == "dependency-groups":
            out += pep508_names(toml_strings(val, drop_tables=True))
        elif re.match(r"^tool\.poetry\.((group\.[^.]+\.)?dependencies|dev-dependencies)$", table):
            name = key.split(".")[0]
            if name.lower() != "python":
                out.append(name)
    return out


def parse_pipfile(text):
    return [k.split(".")[0] for t, k, v in toml_entries(text) if t in ("packages", "dev-packages")]


def parse_cargo(text):
    out = []
    for table, key, val in toml_entries(text):
        if re.match(r"^(.*\.)?(dev-|build-)?dependencies$", table):
            out.append(key.split(".")[0])
    for line in text.splitlines():
        m = re.match(r"^\s*\[\s*(?:.*\.)?(?:dev-|build-)?dependencies\.([^\]\s]+)\s*\]", line.replace('"', "").replace("'", ""))
        if m:
            out.append(m.group(1))
    return out


def parse_gradle_catalog(text):
    out = []
    for table, key, val in toml_entries(text):
        if table != "libraries":
            continue
        v = val.strip()
        if v.startswith(("'", '"')):
            s = toml_strings(v)
            if s and s[0].count(":") >= 1:
                out.append(":".join(s[0].split(":")[:2]))
            continue
        m = re.search(r"module\s*=\s*[\"']([^\"']+)[\"']", v)
        if m:
            out.append(m.group(1))
            continue
        g = re.search(r"group\s*=\s*[\"']([^\"']+)[\"']", v)
        n = re.search(r"\bname\s*=\s*[\"']([^\"']+)[\"']", v)
        if g and n:
            out.append(g.group(1) + ":" + n.group(1))
    return out


def parse_gomod(text):
    out = []
    block = False
    for line in text.splitlines():
        s = line.strip()
        if block:
            if s.startswith(")"):
                block = False
                continue
            if s and not s.startswith("//") and "// indirect" not in s:
                out.append(s.split()[0])
            continue
        if re.match(r"^require\s*\(", s):
            block = True
        elif s.startswith("require ") and "// indirect" not in s:
            parts = s.split()
            if len(parts) >= 2:
                out.append(parts[1])
    return out


def parse_composer(text):
    data = json.loads(text)
    out = []
    for sec in ("require", "require-dev"):
        for name in (data.get(sec) or {}):
            if name == "php" or name.startswith(("ext-", "lib-", "composer-")):
                continue
            out.append(name)
    return out


def parse_gemfile(text):
    return re.findall(r"""^\s*gem\s+["']([^"']+)["']""", text, re.M)


def parse_pubspec(text):
    out = []
    lines = text.splitlines()
    i = 0
    while i < len(lines):
        if not re.match(r"^(dependencies|dev_dependencies)\s*:\s*(#.*)?$", lines[i]):
            i += 1
            continue
        i += 1
        child = None
        name = None
        while i < len(lines):
            line = lines[i]
            if not line.strip() or line.lstrip().startswith("#"):
                i += 1
                continue
            ind = len(line) - len(line.lstrip())
            if ind == 0:
                break
            if child is None:
                child = ind
            if ind == child:
                if name:
                    out.append(name)
                m = re.match(r"^\s*([A-Za-z0-9_]+)\s*:", line)
                name = m.group(1) if m else None
            elif name and re.match(r"^\s*sdk\s*:", line):
                name = None                       # flutter: {sdk: flutter} is not a package
            i += 1
        if name:
            out.append(name)
    return out


def parse_mix(text):
    i = text.find("defp deps")
    return re.findall(r"\{\s*:([a-z0-9_]+)\s*,", text[i:] if i >= 0 else text)


def parse_dotnet(text):
    return re.findall(r"<Package(?:Reference|Version)\s+Include\s*=\s*\"([^\"]+)\"", text, re.I)


def parse_pom(text):
    out = []
    for block in re.findall(r"<dependency>(.*?)</dependency>", text, re.S):
        a = re.search(r"<artifactId>\s*([^<\s]+)\s*</artifactId>", block)
        g = re.search(r"<groupId>\s*([^<\s]+)\s*</groupId>", block)
        if a:
            out.append((g.group(1) + ":" if g else "") + a.group(1))
    return out


GRADLE_RX = re.compile(
    r"\b(?:implementation|api|compileOnly|runtimeOnly|testImplementation|testRuntimeOnly|testCompileOnly|"
    r"annotationProcessor|kapt|ksp|developmentOnly|debugImplementation|releaseImplementation|"
    r"androidTestImplementation|compile|testCompile)\s*\(?\s*(?:(?:platform|enforcedPlatform)\s*\(\s*)?"
    r"[\"']([^\"':\s]+):([^\"':\s]+)(?::[^\"']*)?[\"']")


def parse_gradle(text):
    return [g + ":" + a for g, a in GRADLE_RX.findall(text)]


def parse_swift(text):
    out = []
    for url in re.findall(r"\.package\s*\([^)]*?url\s*:\s*\"([^\"]+)\"", text, re.S):
        name = url.rstrip("/").rsplit("/", 1)[-1]
        out.append(name[:-4] if name.endswith(".git") else name)
    return out


def parse_vcpkg(text):
    out = []
    for d in json.loads(text).get("dependencies") or []:
        if isinstance(d, str):
            out.append(d)
        elif isinstance(d, dict) and d.get("name"):
            out.append(d["name"])
    return out


def parse_conan(text):
    out = []
    sec = ""
    for line in text.splitlines():
        s = line.strip()
        if s.startswith("["):
            sec = s
        elif sec in ("[requires]", "[tool_requires]", "[build_requires]") and s and not s.startswith("#"):
            out.append(s.split("/")[0])
    return out


PARSERS = {
    "npm": parse_npm, "requirements": parse_requirements, "pyproject": parse_pyproject,
    "pipfile": parse_pipfile, "gomod": parse_gomod, "cargo": parse_cargo, "composer": parse_composer,
    "gemfile": parse_gemfile, "pubspec": parse_pubspec, "mix": parse_mix, "dotnet": parse_dotnet,
    "pom": parse_pom, "gradle": parse_gradle, "gradlecat": parse_gradle_catalog, "swift": parse_swift,
    "vcpkg": parse_vcpkg, "conan": parse_conan,
}


def git(root, args):
    try:
        r = subprocess.run(["git", "-C", root] + args, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    except OSError:
        return None
    return r.stdout if r.returncode == 0 else None


def manifest_files(root, commit):
    """Manifest paths of the working tree (commit None) or of a commit; byte order."""
    if commit:
        raw = git(root, ["ls-tree", "-r", "--name-only", "-z", commit]) or b""
        names = raw.decode("utf-8", "replace").split("\0")
    else:
        raw = (git(root, ["ls-files", "-z"]) or b"") + b"\0" + \
            (git(root, ["ls-files", "-z", "--others", "--exclude-standard"]) or b"")
        names = [n for n in raw.decode("utf-8", "replace").split("\0") if n and os.path.isfile(os.path.join(root, n))]
    return sorted({n for n in names if n and manifest_kind(n) and not skipped(n)})


def read_manifest(root, path, commit):
    if commit:
        raw = git(root, ["show", commit + ":" + path])
        if raw is None:
            return None
        text = raw.decode("utf-8", "replace")
    else:
        try:
            with open(os.path.join(root, path), encoding="utf-8", errors="replace") as f:
                text = f.read()
        except OSError:
            return None
    return text.lstrip("﻿")


def packages(root, commit=None):
    """{key: (name, manifest)} of every package in the manifests; first manifest wins."""
    out = {}
    for path in manifest_files(root, commit):
        text = read_manifest(root, path, commit)
        if text is None:
            continue
        try:
            names = PARSERS[manifest_kind(path)](text)
        except (ValueError, AttributeError, TypeError):
            continue                       # a manifest that does not parse adds nothing
        for n in names:
            n = n.strip()
            if n and norm(n) not in out:
                out[norm(n)] = (n, path)
    return out


# ---- plans and research

def frontmatter(path):
    """{key: value} of a file's YAML frontmatter; a block list becomes a list."""
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            lines = f.read().lstrip("﻿").splitlines()
    except OSError:
        return {}
    if not lines or lines[0].strip() != "---":
        return {}
    out = {}
    key = None
    for line in lines[1:]:
        if line.strip() == "---":
            break
        m = re.match(r"^([A-Za-z0-9_-]+)\s*:\s*(.*)$", line)
        if m:
            key = m.group(1)
            out[key] = m.group(2).strip()
        elif key and re.match(r"^\s+-\s*", line):
            v = out[key]
            out[key] = (v if isinstance(v, list) else []) + [re.sub(r"^\s+-\s*", "", line).strip()]
    return out


def as_list(v):
    if isinstance(v, list):
        items = v
    else:
        v = re.sub(r"\s+#.*$", "", v or "").strip()
        if v.startswith("[") and v.endswith("]"):
            v = v[1:-1]
        items = v.split(",")
    out = []
    for x in items:
        x = strip_version(x)
        if x:
            out.append(x)
    return out


def phase_dir(root, phase):
    return os.path.join(root, ".gsd", "phases", phase)


def plans(root, phase):
    """(file name, executed) of the phase's plans, byte order."""
    d = phase_dir(root, phase)
    try:
        names = sorted(n for n in os.listdir(d) if n.endswith("-PLAN.md"))
    except OSError:
        return []
    return [(n, os.path.isfile(os.path.join(d, n[:-len("-PLAN.md")] + "-SUMMARY.md"))) for n in names]


def plan_files(path):
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            text = f.read()
    except OSError:
        return []
    out = []
    for block in re.findall(r"<files>(.*?)</files>", text, re.S):
        for line in block.splitlines():
            t = line.strip().replace("`", "")
            if t.startswith("./"):
                t = t[2:]
            if t:
                out.append(t)
    return out


def declared(root, phase):
    """{key: name} of the packages in the deps: of every plan of the phase."""
    out = {}
    for name, _ in plans(root, phase):
        for p in as_list(frontmatter(os.path.join(phase_dir(root, phase), name)).get("deps", "")):
            out.setdefault(norm(p), p)
    return out


def research_table(root, phase):
    """Package keys of the Dependencies table(s) of RESEARCH.md; None when there is no table."""
    rows = research_rows(root, phase)
    return None if rows is None else set(rows)


YES = ("yes", "y", "true", "x", "dev", "si", "s\u00ec", "\u2713")


def research_rows(root, phase):
    """{key: dev} of the Dependencies table(s) of RESEARCH.md; None when there is no table."""
    try:
        with open(os.path.join(phase_dir(root, phase), "RESEARCH.md"), encoding="utf-8", errors="replace") as f:
            lines = f.read().splitlines()
    except OSError:
        return None
    found = None
    inside = False
    col = None
    dcol = None
    for line in lines:
        if re.match(r"^#{1,6}\s", line):
            inside = re.search(r"dependenc", line, re.I) is not None
            col = None
            continue
        s = line.strip()
        if not inside or not s.startswith("|"):
            continue
        cells = [c.strip() for c in s.strip("|").split("|")]
        if col is None:
            low = [c.lower() for c in cells]
            col = 0
            for want in ("package", "library", "module", "name"):
                hit = [i for i, c in enumerate(low) if want in c]
                if hit:
                    col = hit[0]
                    break
            dcol = next((i for i, c in enumerate(low) if c.strip("`* ") in ("dev", "dev?", "dev only", "dev-only")), None)
            if found is None:
                found = {}
            continue
        if all(re.match(r"^:?-{2,}:?$", c) for c in cells if c):
            continue
        if col < len(cells):
            name = strip_version(cells[col].replace("**", ""))
            if name and not name.startswith("{") and name.lower() not in ("none", "-", "n/a"):
                dev = dcol is not None and dcol < len(cells) and cells[dcol].strip("`* ").lower() in YES
                found[norm(name)] = found.get(norm(name), False) or dev
    return found


def approved(root, phase):
    """Keys of the names in the answers (## Answer, ## Earlier answers) of the phase's checkpoints."""
    out = set()
    d = phase_dir(root, phase)
    try:
        names = sorted(n for n in os.listdir(d) if n.endswith("-CHECKPOINT.md"))
    except OSError:
        return out
    for n in names:
        try:
            with open(os.path.join(d, n), encoding="utf-8", errors="replace") as f:
                text = f.read()
        except OSError:
            continue
        m = re.search(r"^## (Answer|Earlier answers)\s*$", text, re.M)
        if not m:
            continue
        for tok in re.findall(r"[A-Za-z0-9@][A-Za-z0-9@/._:+-]*", text[m.start():]):
            tok = strip_version(tok.rstrip(".:-"))
            if tok:
                out.add(norm(tok))
    return out


def plan_check(root, phase):
    out = []
    d = phase_dir(root, phase)
    have = packages(root)
    table = None
    table_read = False
    with_deps = []
    for name, executed in plans(root, phase):
        if executed:
            continue
        fm = frontmatter(os.path.join(d, name))
        deps = as_list(fm.get("deps", ""))
        if deps:
            with_deps.append(name)
            wave = fm.get("wave", "")
            wave = wave if isinstance(wave, str) else ""
            if wave.strip("\"' ") != "1":
                out.append(("E", "%s: deps: in a wave %s plan: declare the phase's new packages in one wave-1 plan, whose first task installs them" % (name, wave or "(none)")))
            if not table_read:
                table, table_read = research_table(root, phase), True
            fresh = [p for p in deps if norm(p) not in have]
            for p in deps:
                if norm(p) in have:
                    out.append(("W", "%s: deps: %s is already in %s: list only new packages" % (name, p, have[norm(p)][1])))
            if fresh and table is None:
                out.append(("E", "%s: deps: lists %d new package(s), but .gsd/phases/%s/RESEARCH.md has no Dependencies table (package, version, purpose, rejected alternative)" % (name, len(fresh), phase)))
            elif fresh:
                for p in fresh:
                    if norm(p) not in table:
                        out.append(("E", "%s: deps: %s is not in the Dependencies table of RESEARCH.md: add its version, purpose and the alternative rejected" % (name, p)))
        else:
            for f in plan_files(os.path.join(d, name)):
                base = f.rsplit("/", 1)[-1]
                if manifest_kind(f) or base in LOCKFILES:
                    out.append(("W", "%s: changes %s without a deps: line: a package added there must be declared in deps:" % (name, f)))
                    break
    for name in with_deps[1:]:
        out.append(("E", "deps: in %s and %s: declare all of the phase's new packages in one wave-1 plan" % (with_deps[0], name)))
    for kind, msg in out:
        print(kind + "\t" + msg)


def new_packages(root, phase, base, auto):
    """(not approved [(name, manifest, reason)], new count, auto-approved count, declared {key: name},
    now {key: (name, manifest)})."""
    commit = base if base != "-" else "HEAD"
    before = packages(root, commit)
    now = packages(root)
    dec = declared(root, phase)
    rows = research_rows(root, phase) or {}
    ok_user = approved(root, phase)
    bad = []
    nauto = 0
    n = 0
    for k, (name, path) in sorted(now.items()):
        if k in before:
            continue
        n += 1
        in_table = matches(rows, k)
        if matches(dec, k) and (in_table or matches(ok_user, k)):
            continue
        dev = in_table and (rows.get(k) or rows.get(k.split(":")[-1], False))
        if auto == "dev" and dev:
            nauto += 1
            continue
        if not matches(dec, k):
            why = "not in deps:"
        else:
            why = "in deps:, but neither in the Dependencies table of RESEARCH.md nor approved at a checkpoint"
        bad.append((name, path, why))
    return bad, n, nauto, dec, now


def ok_note(n, nauto):
    if n == 0:
        return "no new package"
    s = "%d new package(s), all approved" % n
    if nauto:
        s += "; %d dev tool(s) from RESEARCH.md taken without a checkpoint (deps.auto=dev)" % nauto
    return s


def guard(root, phase, base, auto):
    bad, n, nauto, dec, now = new_packages(root, phase, base, auto)
    print("#guard %d" % len(bad))
    if not bad:
        print("deps: ok (%s)" % ok_note(n, nauto))
        return
    print("deps: %d new package(s) not approved:" % len(bad))
    for name, path, why in bad:
        print("  - %s (%s): %s" % (name, path, why))
    print("  a new package needs the user's approval: remove it and do without, or stop at a checkpoint with the options (see the profile)")


def section(root, phase, base, auto):
    if base == "-":
        print("#deps skip")
        print("## Dependencies\n")
        print("### undeclared: SKIP (no BASELINE.md from plan-check: no base commit to compare the manifests with)\n")
        return
    bad, n, nauto, dec, now = new_packages(root, phase, base, auto)
    keys = set(now)
    missing = [p for k, p in sorted(dec.items()) if not any(k == x or x.split(":")[-1] == k for x in keys)]
    print("#deps fail %d" % len(bad) if bad else "#deps pass")
    print("## Dependencies\n")
    print("Base: commit %s (BASELINE.md). %d package(s) added to the manifests since then; %d declared in the\nplans' deps:. Approved: in deps: and in RESEARCH.md's Dependencies table or a checkpoint answer%s.\n"
          % (base, n, len(dec), "; with deps.auto=dev also a Dev = yes package of the table" if auto == "dev" else ""))
    if bad:
        print("### undeclared: FAIL (%d new package(s) not approved)\n" % len(bad))
        for name, path, why in bad[:20]:
            print("- %s (%s): %s" % (name, path, why))
        if len(bad) > 20:
            print("- (+%d more)" % (len(bad) - 20))
        print("")
    else:
        print("### undeclared: PASS (%s)\n" % ok_note(n, nauto))
    if missing:
        print("### not installed: INFO (%d package(s) in deps: but in no manifest)\n" % len(missing))
        for p in missing:
            print("- " + p)
        print("")


def main(a):
    try:
        sys.stdout.reconfigure(encoding="utf-8", newline="\n")
    except AttributeError:
        pass
    if len(a) == 3 and a[0] == "plan-check":
        plan_check(a[1], a[2])
    elif len(a) == 5 and a[0] == "guard":
        guard(a[1], a[2], a[3], a[4])
    elif len(a) == 5 and a[0] == "section":
        section(a[1], a[2], a[3], a[4])
    elif len(a) in (2, 3) and a[0] == "packages":
        for k, (name, path) in sorted(packages(a[1], a[2] if len(a) == 3 else None).items()):
            print(name + "\t" + path)
    else:
        print("usage: deptools.py plan-check|guard|section|packages ... (see the file's docstring)")
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
