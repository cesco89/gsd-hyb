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
  deptools.py deps-check <root> <phase> <skip patterns|->
      Each row of the Dependencies table checked on its public registry (npm, PyPI, crates.io, Go
      proxy, Packagist, RubyGems, NuGet, Maven Central, pub.dev, Hex; GitHub for a git source) and
      on OSV.dev: errors for a package or version that does not exist, a deprecated, abandoned,
      yanked or retracted one, an archived repository, a known vulnerability; warnings for a last
      release older than 18 months, an old major version, a registry that cannot be reached. Writes
      .gsd/phases/<phase>/DEPS-CHECK.md. First line "#deps-check <errors>", then the report.
  deptools.py deps-package <root> <ecosystem:name@version,...> <skip patterns|->
      The same check for packages named on the command line (no file written).

The plan-check form "plan-check <root> <phase> on <skip patterns|->" adds the registry errors and
warnings of deps-check. Only the ecosystem, the name and the version are sent, with a generic
User-Agent; an ecosystem the project sends to its own registry (.npmrc, pip index, NuGet.config,
...), and the names of deps.registry.skip, are never sent. Answers are cached for 24 hours in
.gsd-hyb/deps-cache.json. GSD_HYB_REGISTRY_FILE replaces the network with a file (tests).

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
    rows = table_rows(root, phase)
    if rows is None:
        return None
    found = {}
    for r in rows:
        found[norm(r["name"])] = found.get(norm(r["name"]), False) or r["dev"]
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
                # an option label as the answer: approve-pyyaml also approves pyyaml
                o = OPTION_LABEL.match(tok)
                if o:
                    out.add(norm(o.group(1)))
    return out


# a checkpoint option label: a verb, a dash, then the package (approve-pyyaml, use-chalk)
OPTION_LABEL = re.compile(r"(?:approved?|add|use|install|keep|allow|accept|choose)-(.+)$", re.I)


def plan_check(root, phase, reg="off", skip="-"):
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
    if reg == "on":
        out += registry_lines(root, phase, skip)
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


# ---- registries (deps-check): the Dependencies table checked on the public registries and OSV.dev.
# Only the ecosystem, the package name and the version are sent; ecosystems the project sends to
# its own registry, and the names of deps.registry.skip, are never sent.

REG_TIMEOUT = 10
REG_UA = "gsd-hyb deps-check"
CACHE_TTL = 24 * 3600
STALE_DAYS = 548                    # about 18 months
ECO_ALIASES = {
    "npm": "npm", "node": "npm", "nodejs": "npm", "node.js": "npm", "javascript": "npm", "typescript": "npm",
    "js": "npm", "ts": "npm", "yarn": "npm", "pnpm": "npm", "bun": "npm",
    "pypi": "pypi", "pip": "pypi", "python": "pypi", "poetry": "pypi", "uv": "pypi", "pdm": "pypi",
    "cargo": "crates", "crates": "crates", "crates.io": "crates", "crate": "crates", "rust": "crates",
    "go": "go", "golang": "go", "gomod": "go", "go.mod": "go",
    "packagist": "packagist", "composer": "packagist", "php": "packagist",
    "rubygems": "rubygems", "gem": "rubygems", "gems": "rubygems", "ruby": "rubygems", "bundler": "rubygems",
    "nuget": "nuget", ".net": "nuget", "dotnet": "nuget", "c#": "nuget", "csharp": "nuget", "f#": "nuget",
    "maven": "maven", "gradle": "maven", "java": "maven", "kotlin": "maven", "scala": "maven", "sbt": "maven",
    "android": "maven", "jvm": "maven", "maven central": "maven",
    "pub": "pub", "pub.dev": "pub", "dart": "pub", "flutter": "pub",
    "hex": "hex", "hex.pm": "hex", "elixir": "hex", "erlang": "hex", "mix": "hex", "gleam": "hex",
    "github": "github",
}
ECO_LABEL = {"npm": "npm", "pypi": "PyPI", "crates": "crates.io", "go": "Go", "packagist": "Packagist",
             "rubygems": "RubyGems", "nuget": "NuGet", "maven": "Maven", "pub": "pub.dev", "hex": "Hex",
             "github": "GitHub"}
OSV_ECO = {"npm": "npm", "pypi": "PyPI", "crates": "crates.io", "go": "Go", "packagist": "Packagist",
           "rubygems": "RubyGems", "nuget": "NuGet", "maven": "Maven", "pub": "Pub", "hex": "Hex"}
KIND_ECO = {"npm": "npm", "requirements": "pypi", "pyproject": "pypi", "pipfile": "pypi", "gomod": "go",
            "cargo": "crates", "composer": "packagist", "gemfile": "rubygems", "pubspec": "pub", "mix": "hex",
            "dotnet": "nuget", "pom": "maven", "gradle": "maven", "gradlecat": "maven"}
GH_RX = re.compile(r"(?:github:|(?:git\+)?(?:https?://|ssh://git@|git@)?(?:www\.)?github\.com[/:])"
                   r"([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+?)(?:\.git)?"
                   r"(?:/(?:tree|releases/tag|commit)/([^\s#@`|)]+))?(?:[#@]([^\s`|)]+))?(?=$|[\s`|)/])")
OTHER_GIT_RX = re.compile(r"git\+|git@|^git:|gitlab\.com|bitbucket\.org|codeberg\.org|\.git(?:$|[#@])")
PRERELEASE_RX = re.compile(r"(?i)(alpha|beta|preview|snapshot|canary|nightly|insiders|\brc|-rc|[0-9]rc|\.dev|-dev|"
                           r"-pre|[0-9](a|b|c)[0-9]|-m[0-9]|\.m[0-9]|-cr[0-9]|-ea\b|-next)")
PUBLIC_MAVEN = ("repo1.maven.org", "repo.maven.apache.org", "maven.google.com", "dl.google.com",
                "plugins.gradle.org", "jitpack.io", "oss.sonatype.org", "s01.oss.sonatype.org",
                "repo.spring.io", "maven.pkg.jetbrains.space", "jcenter.bintray.com")


class Offline(Exception):
    pass


_FIXTURES = None


def fixtures():
    """GSD_HYB_REGISTRY_FILE (tests): {url: {"status": N, "body": text or JSON} | "offline"}; for the
    OSV batch URL, {"osv": {"<Ecosystem>:<name>@<version>": [ids]}}. A URL not in the file is a 404."""
    global _FIXTURES
    path = os.environ.get("GSD_HYB_REGISTRY_FILE", "")
    if not path:
        return None
    if _FIXTURES is None:
        with open(path, encoding="utf-8") as f:
            _FIXTURES = json.load(f)
    return _FIXTURES


def fetch(url, data=None, accept="application/json"):
    """(status, body bytes). Raises Offline when the registry cannot be reached or answers with an
    error of its own (5xx, rate limit)."""
    fx = fixtures()
    if fx is not None:
        e = fx.get(url)
        if e is None:
            return 404, b""
        if e == "offline":
            raise Offline("offline")
        if data is not None and isinstance(e, dict) and "osv" in e:
            res = []
            for q in json.loads(data.decode("utf-8"))["queries"]:
                key = "%s:%s@%s" % (q["package"]["ecosystem"], q["package"]["name"], q["version"])
                res.append({"vulns": [{"id": i} for i in e["osv"].get(key, [])]})
            return 200, json.dumps({"results": res}).encode("utf-8")
        body = e.get("body", "")
        if not isinstance(body, str):
            body = json.dumps(body)
        st = e.get("status", 200)
        if st >= 500 or st == 429:
            raise Offline("HTTP %d" % st)
        return st, body.encode("utf-8")
    import gzip
    import urllib.error
    import urllib.request
    headers = {"User-Agent": REG_UA, "Accept": accept}
    if data is not None:
        headers["Content-Type"] = "application/json"
    req = urllib.request.Request(url, data=data, headers=headers)
    try:
        r = urllib.request.urlopen(req, timeout=REG_TIMEOUT)
        st, body, enc = r.status, r.read(), r.headers.get("Content-Encoding", "")
    except urllib.error.HTTPError as e:
        st, enc = e.code, e.headers.get("Content-Encoding", "") if e.headers else ""
        try:
            body = e.read()
        except Exception:
            body = b""
    except Exception as e:              # DNS, TLS, timeout, refused: the registry is not reachable
        raise Offline(type(e).__name__)
    if enc == "gzip" or body[:2] == b"\x1f\x8b":
        try:
            body = gzip.decompress(body)
        except OSError:
            pass
    if st >= 500 or st == 429:
        raise Offline("HTTP %d" % st)
    return st, body


def get_json(url, accept="application/json"):
    """Parsed JSON, or None for 404/410; Offline for any other failure."""
    st, body = fetch(url, accept=accept)
    if st in (404, 410):
        return None
    if st != 200:
        raise Offline("HTTP %d" % st)
    try:
        return json.loads(body.decode("utf-8", "replace"))
    except ValueError:
        raise Offline("not JSON")


def q(s):
    import urllib.parse
    return urllib.parse.quote(s, safe="@")


def day(s):
    """YYYY-MM-DD of an ISO time (or of Maven's yyyyMMddHHmmss), "" when unknown."""
    s = str(s or "")
    m = re.match(r"(\d{4})-?(\d{2})-?(\d{2})", s)
    return "%s-%s-%s" % m.groups() if m else ""


def today():
    now = os.environ.get("GSD_HYB_NOW", "")
    if not re.match(r"\d{4}-\d{2}-\d{2}", now):
        import datetime
        now = datetime.date.today().isoformat()
    return now[:10]


def days_between(a, b):
    import datetime
    try:
        return (datetime.date.fromisoformat(b) - datetime.date.fromisoformat(a)).days
    except ValueError:
        return 0


def vkey(v):
    return tuple(int(x) for x in re.findall(r"\d+", v.split("+")[0])[:4])


def major(v):
    m = re.match(r"v?(\d+)", v)
    return int(m.group(1)) if m else None


def stable(v):
    return not PRERELEASE_RX.search(v)


def clip(s, n=160):
    s = re.sub(r"\s+", " ", str(s)).strip()
    return s if len(s) <= n else s[:n - 3].rstrip() + "..."


def facts(found, versions, latest, last, dead="", bad=None):
    return {"found": found, "versions": versions, "latest": latest or "", "last": day(last), "dead": dead,
            "bad": bad or {}}


def look_npm(name):
    j = get_json("https://registry.npmjs.org/" + q(name).replace("/", "%2F"),
                 accept="application/vnd.npm.install-v1+json")
    if j is None:
        return facts(False, [], "", "")
    vers = j.get("versions") or {}
    latest = (j.get("dist-tags") or {}).get("latest", "")
    bad = {v: "deprecated: " + clip(d["deprecated"]) for v, d in vers.items()
           if isinstance(d, dict) and isinstance(d.get("deprecated"), str) and d.get("deprecated")}
    dead = ("deprecated on npm: " + bad[latest][len("deprecated: "):]) if latest in bad else ""
    return facts(True, list(vers), latest, j.get("modified"), dead, bad)


def look_pypi(name):
    j = get_json("https://pypi.org/pypi/%s/json" % q(name))
    if j is None:
        return facts(False, [], "", "")
    info = j.get("info") or {}
    rel = j.get("releases") or {}
    bad = {}
    for v, files in rel.items():
        if files and all(f.get("yanked") for f in files):
            reason = files[0].get("yanked_reason") or ""
            bad[v] = "yanked" + (": " + clip(reason) if reason else "")
    latest = info.get("version", "")
    files = j.get("urls") or rel.get(latest) or []
    last = max((f.get("upload_time_iso_8601") or f.get("upload_time") or "" for f in files), default="")
    dead = ""
    if any("7 - Inactive" in c for c in info.get("classifiers") or []):
        dead = "marked Inactive on PyPI (Development Status :: 7 - Inactive)"
    return facts(True, list(rel) or None, latest, last, dead, bad)


def look_crates(name):
    j = get_json("https://crates.io/api/v1/crates/" + q(name))
    if j is None:
        return facts(False, [], "", "")
    c = j.get("crate") or {}
    vs = j.get("versions") or []
    latest = c.get("max_stable_version") or c.get("newest_version") or ""
    last = next((v.get("created_at") for v in vs if v.get("num") == latest), c.get("updated_at"))
    bad = {v["num"]: "yanked" + (": " + clip(v["yank_message"]) if v.get("yank_message") else "")
           for v in vs if v.get("yanked")}
    return facts(True, [v.get("num", "") for v in vs] or None, latest, last, "", bad)


def go_escape(path):
    return re.sub(r"[A-Z]", lambda m: "!" + m.group(0).lower(), path)


def look_go(name):
    base = "https://proxy.golang.org/" + go_escape(name)
    lat = get_json(base + "/@latest")
    if lat is None:
        return facts(False, [], "", "")
    latest = lat.get("Version", "")
    st, body = fetch(base + "/@v/list", accept="text/plain")
    versions = [v for v in body.decode("utf-8", "replace").split() if v] if st == 200 else []
    if latest and latest not in versions:
        versions.append(latest)
    dead, bad = "", {}
    st, body = fetch(base + "/@v/%s.mod" % latest, accept="text/plain") if latest else (404, b"")
    if st == 200:
        mod = body.decode("utf-8", "replace")
        m = re.search(r"^\s*//\s*Deprecated:\s*(.*)$", mod, re.M)
        if m:
            dead = "deprecated Go module: " + clip(m.group(1))
        blocks = re.findall(r"^\s*retract\s*\((.*?)^\s*\)", mod, re.M | re.S)
        blocks += re.findall(r"^\s*retract\s+([^(\n].*)$", mod, re.M)
        for blk in blocks:
            for line in blk.splitlines():
                line = re.sub(r"//.*$", "", line).strip()
                r = re.match(r"^\[\s*(\S+?)\s*,\s*(\S+?)\s*\]$", line)
                if r:
                    lo, hi = vkey(r.group(1)), vkey(r.group(2))
                    for v in versions:
                        if lo <= vkey(v) <= hi:
                            bad[v] = "retracted"
                elif re.match(r"^v\d", line):
                    bad[line] = "retracted"
    return facts(True, versions, latest, lat.get("Time"), dead, bad)


def look_packagist(name):
    n = name.lower()
    j = get_json("https://repo.packagist.org/p2/%s.json" % n)
    if j is None:
        return facts(False, [], "", "")
    out, cur = [], {}
    for e in (j.get("packages") or {}).get(n) or []:
        cur = dict(cur)
        for k, v in e.items():
            if v == "__unset":
                cur.pop(k, None)
            else:
                cur[k] = v
        out.append(cur)
    versions = [str(e.get("version", "")) for e in out]
    top = next((e for e in out if stable(str(e.get("version", "")))), out[0] if out else {})
    ab = out[0].get("abandoned") if out else None
    dead = ""
    if ab:
        dead = "abandoned on Packagist" + ("; replacement: " + ab if isinstance(ab, str) else "")
    return facts(True, versions, str(top.get("version", "")), top.get("time"), dead)


def look_rubygems(name):
    j = get_json("https://rubygems.org/api/v1/versions/%s.json" % q(name))
    if j is None:
        return facts(False, [], "", "")
    versions = []
    for e in j:
        if e.get("number") and e["number"] not in versions:
            versions.append(e["number"])
    top = next((e for e in j if not e.get("prerelease")), j[0] if j else {})
    return facts(True, versions, top.get("number", ""), top.get("created_at"))


def look_nuget(name):
    j = get_json("https://api.nuget.org/v3/registration5-gz-semver2/%s/index.json" % q(name.lower()))
    if j is None:
        return facts(False, [], "", "")
    leaves = []
    for page in j.get("items") or []:
        items = page.get("items")
        if items is None and page.get("@id"):
            items = (get_json(page["@id"]) or {}).get("items")
        leaves += [it.get("catalogEntry") or {} for it in items or []]
    versions, bad, top = [], {}, {}
    for ce in leaves:
        v = str(ce.get("version", "")).split("+")[0]
        versions.append(v)
        dep = ce.get("deprecation")
        if ce.get("listed") is False:
            bad[v] = "unlisted"
        elif isinstance(dep, dict):
            alt = (dep.get("alternatePackage") or {}).get("id")
            bad[v] = "deprecated (%s)" % ", ".join(dep.get("reasons") or ["deprecated"]) + ("; use " + alt if alt else "")
        if stable(v) and ce.get("listed") is not False:
            top = ce
    latest = str(top.get("version", "")).split("+")[0]
    dead = ("deprecated on NuGet " + bad[latest][len("deprecated "):]) if latest in bad else ""
    return facts(True, versions, latest, top.get("published"), dead, bad)


def look_maven(name):
    parts = name.split(":")
    path = parts[0].replace(".", "/") + "/" + parts[1]
    for base in ("https://repo1.maven.org/maven2/", "https://dl.google.com/android/maven2/",
                 "https://plugins.gradle.org/m2/"):
        st, body = fetch(base + path + "/maven-metadata.xml", accept="application/xml")
        if st in (404, 410):
            continue
        if st != 200:
            raise Offline("HTTP %d" % st)
        x = body.decode("utf-8", "replace")
        versions = re.findall(r"<version>\s*([^<\s]+)\s*</version>", x)
        latest = next((v for v in reversed(versions) if stable(v)), versions[-1] if versions else "")
        m = re.search(r"<lastUpdated>\s*(\d+)\s*</lastUpdated>", x)
        return facts(True, versions, latest, m.group(1) if m else "")
    return facts(False, [], "", "")


def look_pub(name):
    j = get_json("https://pub.dev/api/packages/" + q(name))
    if j is None:
        return facts(False, [], "", "")
    lat = j.get("latest") or {}
    vs = j.get("versions") or []
    bad = {v.get("version", ""): "retracted" for v in vs if v.get("retracted")}
    dead = ""
    if j.get("isDiscontinued"):
        dead = "discontinued on pub.dev" + ("; replaced by " + j["replacedBy"] if j.get("replacedBy") else "")
    return facts(True, [v.get("version", "") for v in vs], lat.get("version", ""), lat.get("published"), dead, bad)


def look_hex(name):
    j = get_json("https://hex.pm/api/packages/" + q(name))
    if j is None:
        return facts(False, [], "", "")
    rel = j.get("releases") or []
    versions = [r.get("version", "") for r in rel]
    latest = j.get("latest_stable_version") or j.get("latest_version") or (versions[0] if versions else "")
    last = next((r.get("inserted_at") for r in rel if r.get("version") == latest), j.get("updated_at"))
    bad = {}
    for v, r in (j.get("retirements") or {}).items():
        r = r or {}
        bad[v] = "retired (%s)" % (r.get("reason") or "other") + (": " + clip(r["message"]) if r.get("message") else "")
    dead = ("retired on Hex " + bad[latest][len("retired "):]) if latest in bad else ""
    return facts(True, versions, latest, last, dead, bad)


LOOKUP = {"npm": look_npm, "pypi": look_pypi, "crates": look_crates, "go": look_go, "packagist": look_packagist,
          "rubygems": look_rubygems, "nuget": look_nuget, "maven": look_maven, "pub": look_pub, "hex": look_hex}


def look_github(owner, repo, ref):
    """{found, archived, last, ref: none|tag|commit|branch|missing}."""
    base = "https://api.github.com/repos/%s/%s" % (owner, repo)
    st, body = fetch(base, accept="application/vnd.github+json")
    if st in (403, 429):
        raise Offline("rate limit")
    if st in (404, 410, 451):
        return {"found": False}
    if st != 200:
        raise Offline("HTTP %d" % st)
    try:
        j = json.loads(body.decode("utf-8", "replace"))
    except ValueError:
        raise Offline("not JSON")
    kind = "none"
    if ref:
        if re.match(r"^[0-9a-f]{7,40}$", ref):
            st, _ = fetch(base + "/commits/" + q(ref), accept="application/vnd.github+json")
            kind = "commit" if st == 200 else "missing"
        else:
            st, _ = fetch(base + "/git/ref/tags/" + q(ref), accept="application/vnd.github+json")
            if st == 200:
                kind = "tag"
            else:
                st, _ = fetch(base + "/commits/" + q(ref), accept="application/vnd.github+json")
                kind = "branch" if st == 200 else "missing"
            if st in (403, 429):
                raise Offline("rate limit")
    return {"found": True, "archived": bool(j.get("archived")), "last": day(j.get("pushed_at")), "ref": kind}


# ---- cache: .gsd-hyb/deps-cache.json, 24 hours; never used with GSD_HYB_REGISTRY_FILE

class Cache:
    def __init__(self, root):
        self.path = os.path.join(root, ".gsd-hyb", "deps-cache.json")
        self.on = fixtures() is None
        self.data = {}
        self.dirty = False
        if self.on:
            try:
                with open(self.path, encoding="utf-8") as f:
                    self.data = json.load(f)
            except (OSError, ValueError):
                self.data = {}

    def get(self, key):
        import time
        e = self.data.get(key) if self.on else None
        if isinstance(e, dict) and time.time() - e.get("t", 0) < CACHE_TTL:
            return e.get("v")
        return None

    def put(self, key, value):
        import time
        if self.on:
            self.data[key] = {"t": int(time.time()), "v": value}
            self.dirty = True

    def save(self):
        import time
        if not self.dirty:
            return
        now = time.time()
        keep = {k: e for k, e in self.data.items() if isinstance(e, dict) and now - e.get("t", 0) < CACHE_TTL}
        try:
            os.makedirs(os.path.dirname(self.path), exist_ok=True)
            with open(self.path, "w", encoding="utf-8", newline="\n") as f:
                json.dump(keep, f, sort_keys=True)
        except OSError:
            pass


# ---- rows

def eco_key(raw):
    s = re.sub(r"[`*]", "", raw or "").strip().lower()
    if not s:
        return ""
    if s in ECO_ALIASES:
        return ECO_ALIASES[s]
    first = re.split(r"\s*[(/,;]\s*|\s+", s)[0]
    return ECO_ALIASES.get(first, "?")


def unlink(cell):
    """Markdown cell text: links become their text, emphasis and code marks go."""
    cell = re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", cell)
    return cell.replace("**", "").replace("`", "").strip()


def table_rows(root, phase):
    """Rows of the Dependencies table(s) of RESEARCH.md: [{name, eco, ver, dev, cells}]; None when
    there is no table."""
    try:
        with open(os.path.join(phase_dir(root, phase), "RESEARCH.md"), encoding="utf-8", errors="replace") as f:
            lines = f.read().splitlines()
    except OSError:
        return None
    found = None
    inside = False
    cols = None
    for line in lines:
        if re.match(r"^#{1,6}\s", line):
            inside = re.search(r"dependenc", line, re.I) is not None
            cols = None
            continue
        s = line.strip()
        if not inside or not s.startswith("|"):
            continue
        cells = [c.strip() for c in s.strip("|").split("|")]
        if cols is None:
            low = [c.lower().strip("`* ") for c in cells]
            cols = {"name": 0, "dev": None, "eco": None, "ver": None, "src": None}
            for want in ("package", "library", "module", "name"):
                hit = [i for i, c in enumerate(low) if c == want] or [i for i, c in enumerate(low) if want in c]
                if hit:
                    cols["name"] = hit[0]
                    break
            cols["dev"] = next((i for i, c in enumerate(low) if c in ("dev", "dev?", "dev only", "dev-only")), None)
            cols["eco"] = next((i for i, c in enumerate(low) if re.search(r"ecosystem|registry|language|manager", c)
                                and i != cols["name"]), None)
            cols["ver"] = next((i for i, c in enumerate(low) if "version" in c and i != cols["name"]), None)
            cols["src"] = next((i for i, c in enumerate(low) if c in ("source", "git", "repository source")), None)
            if found is None:
                found = []
            continue
        if all(re.match(r"^:?-{2,}:?$", c) for c in cells if c):
            continue

        def cell(k):
            i = cols[k]
            return unlink(cells[i]) if i is not None and i < len(cells) else ""
        raw = cell("name")
        name = strip_version(raw)
        if not name or name.startswith("{") or name.lower() in ("none", "-", "n/a"):
            continue
        ver = cell("ver")
        if not ver and raw != name:
            rest = raw[len(name):].lstrip("@=").strip()
            ver = rest.split()[0] if rest else ""
        dev = cell("dev").strip("`* ").lower() in YES
        found.append({"name": name, "raw": raw, "eco": cell("eco"), "ver": ver, "dev": dev, "src": cell("src")})
    return found


def exact(ver, eco):
    """The exact version written in a Version cell, or "" when it is a range, a tag or missing."""
    s = ver.strip()
    s = s.split()[0] if s else ""
    s = re.sub(r"^(==|=|@)", "", s)
    if eco != "go":
        s = re.sub(r"^v(?=\d)", "", s)
    elif re.match(r"^\d", s):
        s = "v" + s
    if not s or not re.match(r"^v?\d[0-9A-Za-z.+_-]*$", s) or re.search(r"(^|\.)(x|X|\*)(\.|$)", s):
        return ""
    return s


def git_source(r, eco):
    """(owner, repo, ref) when the row's package comes from GitHub; "other" for another git host."""
    if eco == "go":
        return None
    for text in (r["ver"], r["src"], r["raw"]):
        m = GH_RX.search(text or "")
        if m:
            return (m.group(1), m.group(2), m.group(3) or m.group(4) or "")
    for text in (r["ver"], r["src"]):
        if OTHER_GIT_RX.search(text or ""):
            return "other"
    return None


def read_text(path):
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            return f.read()
    except OSError:
        return ""


def private_sources(root):
    """({eco: reason} of the ecosystems the project sends to its own registry, set of npm scopes
    with their own registry, GOPRIVATE patterns)."""
    eco = {}
    scopes = set()
    npmrc = read_text(os.path.join(root, ".npmrc"))
    for line in npmrc.splitlines():
        m = re.match(r"^\s*(@[^:\s]+):registry\s*=", line)
        if m:
            scopes.add(m.group(1).lower())
        elif re.match(r"^\s*registry\s*=\s*(?!https?://registry\.npmjs\.org)", line):
            eco["npm"] = ".npmrc sets its own registry"
    yarnrc = read_text(os.path.join(root, ".yarnrc.yml"))
    if re.search(r"^\s*npmRegistryServer\s*:\s*['\"]?(?!https?://registry\.(npmjs\.org|yarnpkg\.com))", yarnrc, re.M):
        eco["npm"] = ".yarnrc.yml sets its own registry"
    m = re.search(r"^npmScopes\s*:\s*\n((?:[ \t]+.*\n?)*)", yarnrc, re.M)
    if m:
        for s in re.findall(r"^[ \t]{1,4}([A-Za-z0-9_.-]+)\s*:", m.group(1), re.M):
            scopes.add("@" + s.lower())
    py = []
    for n in ("pip.conf", "pip.ini"):
        if os.path.isfile(os.path.join(root, n)):
            py.append(n)
    for path in manifest_files(root, None):
        kind = manifest_kind(path)
        text = read_text(os.path.join(root, path))
        if kind == "pyproject" and (re.search(r"^\[\[tool\.(poetry\.source|uv\.index|pdm\.source)\]\]", text, re.M)
                                    or re.search(r"^\s*(extra-)?index-url\s*=", text, re.M)):
            py.append(path)
        elif kind == "requirements" and re.search(r"^\s*(-i|--index-url|--extra-index-url)\b(?!.*pypi\.org)", text, re.M):
            py.append(path)
        elif kind == "pipfile" and re.search(r"^\s*url\s*=\s*['\"](?!https?://pypi\.org)", text, re.M):
            py.append(path)
        elif kind == "composer" and re.search(r"\"repositories\"\s*:\s*[\[{]\s*[^\]}\s]", text):
            eco["packagist"] = path + " lists its own repositories"
        elif kind == "gemfile" and re.search(r"^\s*source\s+['\"](?!https?://rubygems\.org)", text, re.M):
            eco["rubygems"] = path + " has another gem source"
        elif kind in ("pom", "gradle"):
            for url in re.findall(r"<url>\s*(https?://[^<\s]+)\s*</url>", text) if kind == "pom" else \
                    re.findall(r"maven\s*(?:\(|\{)[^)}]*?url\s*[=(]?\s*(?:uri\s*\()?\s*['\"](https?://[^'\"]+)", text, re.S):
                host = re.sub(r"^https?://([^/:]+).*$", r"\1", url).lower()
                if kind == "pom" and not re.search(r"<repositor(y|ies)>", text):
                    break
                if host not in PUBLIC_MAVEN:
                    eco["maven"] = path + " uses its own Maven repository"
                    break
        elif kind == "pubspec" and re.search(r"hosted:\s*(?:\n\s+(?:name:.*\n\s+)?)?(?:url:\s*)?['\"]?https?://(?!pub\.dev|pub\.dartlang\.org)", text):
            eco["pub"] = path + " uses its own package host"
        elif kind == "mix" and re.search(r"\b(organization|repo)\s*:", text):
            eco["hex"] = path + " uses a Hex organization or repository"
    if py:
        eco["pypi"] = py[0] + " sets its own package index"
    for n in ("nuget.config", "NuGet.config", "NuGet.Config"):
        text = read_text(os.path.join(root, n))
        if re.search(r"<add\s+key=\"[^\"]*\"\s+value=\"https?://(?!api\.nuget\.org)", text):
            eco["nuget"] = n + " lists its own package source"
            break
    for n in (".cargo/config.toml", ".cargo/config"):
        if re.search(r"^\[(registries|source)\b", read_text(os.path.join(root, n)), re.M):
            eco["crates"] = n + " sets its own registry"
            break
    goprivate = [p for p in re.split(r"[,\s]+", os.environ.get("GOPRIVATE", "") + "," +
                                     os.environ.get("GONOPROXY", "")) if p]
    return eco, scopes, goprivate


def skipped_by(name, eco, patterns):
    import fnmatch
    n = name.lower()
    for p in patterns:
        p = p.strip().lower()
        if not p:
            continue
        if ":" in p and eco_key(p.split(":", 1)[0]) not in ("", "?"):
            pe, pp = p.split(":", 1)
            if eco_key(pe) != eco:
                continue
            p = pp
        if fnmatch.fnmatchcase(n, p):
            return True
    return False


def label(r):
    gh = r.get("gh")
    if gh:
        return "%s (github.com/%s/%s%s)" % (r["name"], gh[0], gh[1], "#" + gh[2] if gh[2] else "")
    e = ECO_LABEL.get(r.get("k", ""), r["eco"] or "?")
    return ("%s %s %s" % (e, r["name"], r["ver"])).strip()


def check_rows(root, rows, skip):
    """Checks each row in place: r["k"] ecosystem key, r["out"] [(E|W, message)], r["note"] (not
    checked: why), r["info"] (latest, last release). Returns the rows."""
    cache = Cache(root)
    priv, scopes, goprivate = private_sources(root)
    patterns = [p for p in (skip or "").split(",") if p.strip() and skip != "-"]
    kinds = {KIND_ECO.get(manifest_kind(p)) for p in manifest_files(root, None)} - {None}
    offline = {}
    now = today()
    osv = []
    for r in rows:
        r["out"], r["note"], r["info"] = [], "", ""
        k = eco_key(r["eco"]) if r["eco"] else (next(iter(kinds)) if len(kinds) == 1 else "")
        gs = git_source(r, k)
        if gs == "other":
            r["k"] = k
            r["note"] = "git source outside GitHub: not checked"
            continue
        if gs:
            k = "github"
            r["gh"] = gs
        r["k"] = k
        if k == "github" and not gs:
            r["note"] = "GitHub source without owner/repo: write github:<owner>/<repo>#<tag> in Version"
            continue
        if k == "":
            r["note"] = "no Ecosystem column, and the project's manifests do not say which registry"
            continue
        if k == "?":
            r["note"] = "no public registry check for '%s'" % r["eco"]
            continue
        if skipped_by(r["name"], k, patterns) or (gs and skipped_by("%s/%s" % gs[:2], k, patterns)):
            r["note"] = "in deps.registry.skip: never sent"
            continue
        if k in priv:
            r["note"] = "private registry (%s): never sent" % priv[k]
            continue
        if k == "npm" and r["name"].startswith("@") and r["name"].split("/")[0].lower() in scopes:
            r["note"] = "scope %s has its own registry (.npmrc): never sent" % r["name"].split("/")[0]
            continue
        if k == "go" and any(skipped_by(r["name"], "go", [p, p + "/*"]) for p in goprivate):
            r["note"] = "matches GOPRIVATE: never sent"
            continue
        if k == "maven" and ":" not in r["name"]:
            r["note"] = "Maven package without its group (write group:artifact)"
            continue
        if k in offline:
            r["out"].append(("W", "%s not reachable (%s): not checked" % (ECO_LABEL[k], offline[k])))
            continue
        if k == "github":
            owner, repo, ref = gs
            key = "github|%s/%s|%s" % (owner.lower(), repo.lower(), ref)
            f = cache.get(key)
            if f is None:
                try:
                    f = look_github(owner, repo, ref)
                except Offline as e:
                    offline[k] = str(e)
                    r["out"].append(("W", "GitHub not reachable (%s): not checked" % e))
                    continue
                cache.put(key, f)
            where = "github.com/%s/%s" % (owner, repo)
            if not f["found"]:
                r["out"].append(("E", "%s not found on GitHub (misspelt, or private: a private one goes in deps.registry.skip)" % where))
                continue
            if f["archived"]:
                r["out"].append(("E", "%s is archived (read-only, no more fixes): choose a maintained package" % where))
            if f["ref"] == "none":
                r["out"].append(("W", "no tag or commit: pin one (github:%s/%s#<tag>), the default branch moves" % (owner, repo)))
            elif f["ref"] == "branch":
                r["out"].append(("W", "%s is a branch, which moves: pin a tag or a commit" % ref))
            elif f["ref"] == "missing":
                r["out"].append(("E", "tag or commit %s not found in %s" % (ref, where)))
            if f["last"] and days_between(f["last"], now) > STALE_DAYS:
                r["out"].append(("W", "last push %s, more than 18 months ago: check that it is maintained" % f["last"]))
            r["info"] = "GitHub, last push %s" % (f["last"] or "?")
            continue
        key = "%s|%s" % (k, r["name"] if k in ("npm", "go") else r["name"].lower())
        f = cache.get(key)
        if f is None:
            try:
                f = LOOKUP[k](r["name"])
            except Offline as e:
                offline[k] = str(e)
                r["out"].append(("W", "%s not reachable (%s): not checked" % (ECO_LABEL[k], e)))
                continue
            cache.put(key, f)
        if not f["found"]:
            r["out"].append(("E", "%s not found on %s: check the name (a package that does not exist?)" % (r["name"], ECO_LABEL[k])))
            continue
        if f["dead"]:
            r["out"].append(("E", f["dead"]))
        v = exact(r["ver"], k)
        vs = f["versions"]
        if not v:
            r["out"].append(("W", "version '%s' is not an exact version: write the one to install (latest: %s)" % (r["ver"], f["latest"] or "?")))
        elif vs is not None:
            low = {x.lower().lstrip("v") if k != "go" else x: x for x in vs}
            want = v.lower().lstrip("v") if k != "go" else v
            if k == "nuget" and want not in low:
                want = want + ".0" if (want + ".0") in low else want
            if want not in low:
                r["out"].append(("E", "version %s not found on %s (latest: %s)" % (v, ECO_LABEL[k], f["latest"] or "?")))
                v = ""
            else:
                v = low[want]
                if v in f["bad"] and not f["dead"]:
                    r["out"].append(("E", "version %s is %s" % (v, f["bad"][v])))
        if v and f["latest"] and stable(f["latest"]) and major(v) is not None and major(f["latest"]) is not None \
                and major(v) < major(f["latest"]):
            r["out"].append(("W", "%s is an old major version (latest: %s): say why in the table, or use the latest" % (v, f["latest"])))
        if f["last"] and days_between(f["last"], now) > STALE_DAYS:
            r["out"].append(("W", "last release %s, more than 18 months ago: check that it is maintained" % f["last"]))
        r["info"] = "latest %s, last release %s" % (f["latest"] or "?", f["last"] or "?")
        if v and k in OSV_ECO:
            osv.append((r, OSV_ECO[k], r["name"], v))
    if osv and "osv" not in offline:
        todo = []
        for item in osv:
            ids = cache.get("osv|%s|%s|%s" % item[1:])
            if ids is None:
                todo.append(item)
            else:
                item[0]["vulns"] = ids
        if todo:
            body = json.dumps({"queries": [{"package": {"name": n, "ecosystem": e}, "version": v}
                                           for _, e, n, v in todo]}).encode("utf-8")
            try:
                st, raw = fetch("https://api.osv.dev/v1/querybatch", data=body)
                if st != 200:
                    raise Offline("HTTP %d" % st)
                res = json.loads(raw.decode("utf-8", "replace")).get("results") or []
                for item, rs in zip(todo, res):
                    ids = sorted(x.get("id", "") for x in (rs or {}).get("vulns") or [])
                    item[0]["vulns"] = ids
                    cache.put("osv|%s|%s|%s" % item[1:], ids)
            except (Offline, ValueError) as e:
                for item in todo:
                    item[0]["out"].append(("W", "OSV.dev not reachable (%s): vulnerabilities not checked" % e))
        for r, _, _, v in osv:
            ids = r.pop("vulns", [])
            if ids:
                more = " (+%d more)" % (len(ids) - 3) if len(ids) > 3 else ""
                r["out"].append(("E", "%s has %d known vulnerabilit%s: %s%s (https://osv.dev/vulnerability/%s): choose a version without them"
                                 % (v, len(ids), "y" if len(ids) == 1 else "ies", ", ".join(ids[:3]), more, ids[0])))
    cache.save()
    return rows


def deps_check(root, phase, skip):
    rows = table_rows(root, phase)
    rel = ".gsd/phases/%s/DEPS-CHECK.md" % phase
    if not rows:
        print("#deps-check 0")
        print("deps-check: no Dependencies table rows in .gsd/phases/%s/RESEARCH.md: nothing to check" % phase)
        return
    check_rows(root, rows, skip)
    errs = [(label(r), m) for r in rows for lv, m in r["out"] if lv == "E"]
    warns = [(label(r), m) for r in rows for lv, m in r["out"] if lv == "W"]
    notes = [(label(r), r["note"]) for r in rows if r["note"]]
    path = os.path.join(phase_dir(root, phase), "DEPS-CHECK.md")
    attempt = 1
    prev = frontmatter(path)
    if prev.get("status") == "issues_found":
        a = prev.get("attempt", "")
        attempt = int(a) + 1 if isinstance(a, str) and a.isdigit() else 2
    status = "issues_found" if errs else "passed"
    now = os.environ.get("GSD_HYB_NOW", "")
    if not now:
        import datetime
        now = datetime.datetime.now().strftime("%Y-%m-%dT%H:%M:%S")
    out = ["---", "phase: " + phase, "checked: " + now, "status: " + status, "attempt: %d" % attempt,
           "errors: %d" % len(errs), "warnings: %d" % len(warns), "---", "",
           "# Dependency check: phase " + phase, "",
           "The packages of the Dependencies table of RESEARCH.md, checked on their public registries and on",
           "OSV.dev (only the ecosystem, the name and the version were sent; a GitHub source on GitHub, which",
           "has no vulnerability data). Errors block /execute through plan-check: fix the row (another version",
           "or another package, and its Minimal use note). A package the user asked for by name stays: ask",
           "the user. Warnings are for the researcher to judge.", "", "## Errors", ""]
    out += ["- %s: %s" % e for e in errs] or ["None."]
    out += ["", "## Warnings", ""] + (["- %s: %s" % w for w in warns] or ["None."])
    if notes:
        out += ["", "## Not checked", ""] + ["- %s: %s" % n for n in notes]
    checked = [r for r in rows if r["info"]]
    if checked:
        out += ["", "## Registry facts", "", "| Package | Facts |", "|---|---|"]
        out += ["| %s | %s |" % (label(r), r["info"]) for r in checked]
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(out) + "\n")
    print("#deps-check %d" % len(errs))
    print("deps-check: %d package(s), %d error(s), %d warning(s), %d not checked -> %s"
          % (len(rows), len(errs), len(warns), len(notes), rel))
    for e in errs:
        print("  - ERROR %s: %s" % e)
    for w in warns:
        print("  - warning: %s: %s" % w)
    for n in notes:
        print("  - not checked: %s: %s" % n)
    if errs:
        if attempt <= 1:
            print("next: fix the research once: run the researcher again for phase %s with the task \"fix the "
                  "Dependencies table; the problems are in %s\", then run deps-check again" % (phase, rel))
        else:
            print("next: stop and show these errors to the user: they block /execute (plan-check) until the "
                  "Dependencies table is fixed; a package the user wants anyway goes in deps.registry.skip")


def parse_spec(spec):
    """<ecosystem>:<name>[@<version>] -> row; github:<owner>/<repo>[#<ref>]."""
    spec = spec.strip()
    eco, _, rest = spec.partition(":")
    if eco_key(eco) == "github":
        repo = re.split(r"[#@]", rest)[0].rstrip("/").split("/")[-1]
        return {"name": repo, "raw": repo, "eco": "github", "ver": "", "dev": False, "src": spec}
    rest = rest.strip()
    i = rest.find("@", 1)
    name, ver = (rest[:i], rest[i + 1:]) if i > 0 else (rest, "")
    if not ver and "==" in name:
        name, ver = name.split("==", 1)
    return {"name": name.strip(), "raw": name.strip(), "eco": eco.strip(), "ver": ver.strip(), "dev": False, "src": ""}


def deps_package(root, specs, skip):
    rows = [parse_spec(s) for s in specs.split(",") if s.strip()]
    bad = [s for s, r in zip(specs.split(","), rows) if not r["name"] or not r["eco"]]
    if bad:
        print("#deps-check 1")
        print("deps-check: '%s' is not <ecosystem>:<name>[@<version>] (e.g. npm:chalk@5.3.0, pypi:requests@2.32.3, "
              "maven:org.slf4j:slf4j-api@2.0.13, github:owner/repo#v1.2.0)" % bad[0].strip())
        return
    check_rows(root, rows, skip)
    print("#deps-check %d" % sum(1 for r in rows for lv, _ in r["out"] if lv == "E"))
    for r in rows:
        if r["note"]:
            print("%s: not checked: %s" % (label(r), r["note"]))
            continue
        head = "%s: %s" % (label(r), "ok" if not r["out"] else "%d problem(s)" % len(r["out"]))
        print(head + (" (%s)" % r["info"] if r["info"] else ""))
        for lv, m in r["out"]:
            print("  - %s%s" % ("ERROR " if lv == "E" else "warning: ", m))


def registry_lines(root, phase, skip):
    """E/W lines of the registry check for plan-check."""
    rows = table_rows(root, phase)
    if not rows:
        return []
    check_rows(root, rows, skip)
    return [(lv, "RESEARCH.md Dependencies: %s: %s" % (label(r), m)) for r in rows for lv, m in r["out"]]


def main(a):
    try:
        sys.stdout.reconfigure(encoding="utf-8", newline="\n")
    except AttributeError:
        pass
    if len(a) in (3, 5) and a[0] == "plan-check":
        plan_check(*a[1:])
    elif len(a) == 4 and a[0] == "deps-check":
        deps_check(a[1], a[2], a[3])
    elif len(a) == 4 and a[0] == "deps-package":
        deps_package(a[1], a[2], a[3])
    elif len(a) == 5 and a[0] == "guard":
        guard(a[1], a[2], a[3], a[4])
    elif len(a) == 5 and a[0] == "section":
        section(a[1], a[2], a[3], a[4])
    elif len(a) in (2, 3) and a[0] == "packages":
        for k, (name, path) in sorted(packages(a[1], a[2] if len(a) == 3 else None).items()):
            print(name + "\t" + path)
    else:
        print("usage: deptools.py plan-check|guard|section|packages|deps-check|deps-package ... (see the file's docstring)")
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
