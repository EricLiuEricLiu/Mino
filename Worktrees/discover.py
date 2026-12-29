"""Discover Git's worktree registries as well as checkout-side pointers."""

import os
import re
import stat
import subprocess
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor

HOME = Path.home()
GIT = "/usr/bin/git"
# No user-supplied Git environment, hook, credential prompt or lazy network access.
ENV = {k: v for k, v in os.environ.items() if not k.startswith(("GIT_", "DYLD_"))}
ENV.update(
    PATH="/usr/bin:/bin:/usr/sbin:/sbin",
    LC_ALL="C",
    GIT_TERMINAL_PROMPT="0",
    GIT_OPTIONAL_LOCKS="0",
    GIT_NO_LAZY_FETCH="1",
    GIT_ALLOW_PROTOCOL="",
    GIT_CONFIG_NOSYSTEM="1",
    GIT_CONFIG_GLOBAL="/dev/null",
    GIT_NO_REPLACE_OBJECTS="1",
)


class Issue(Exception):
    pass


def git(root, *args, check=True, overrides=(), timeout=35):
    cmd = [
        GIT,
        "-C",
        str(root),
        "-c",
        "core.hooksPath=/dev/null",
        "-c",
        "core.fsmonitor=false",
        "-c",
        "core.untrackedCache=false",
        "-c",
        "submodule.recurse=false",
        "-c",
        "core.quotePath=false",
        *overrides,
        *map(str, args),
    ]
    try:
        result = subprocess.run(
            cmd,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            env=ENV,
            timeout=timeout,
        )
    except (OSError, subprocess.TimeoutExpired) as e:
        raise Issue("Git did not finish. Check the folder and rescan.") from e
    if check and result.returncode:
        raise Issue(result.stderr.decode(errors="replace").strip()[:300] or "Git check failed.")
    return result


def output(root, *args):
    return git(root, *args).stdout.decode().removesuffix("\n")


def listing(common):
    # Git opens administrative files even when listing an offline checkout.
    # Avoid an implicit download on iCloud-backed repositories.
    admin = common / "worktrees"
    for entry in admin.iterdir() if admin.is_dir() else ():
        if not entry.is_dir() or entry.is_symlink():
            continue
        for file in (entry, entry / "HEAD", entry / "gitdir"):
            try:
                if file.lstat().st_flags & 0x40000000:
                    raise Issue("Cloud-only Git registration. Download this repository to include it.")
            except FileNotFoundError:
                continue
    records = []
    data = git(common, "--git-dir=.", "worktree", "list", "--porcelain", "-z").stdout.decode()
    for entry in data.split("\0\0"):
        if not entry:
            continue
        fields = {}
        for item in entry.split("\0"):
            k, _, v = item.partition(" ")
            fields[k] = v
        if not fields.get("worktree"):
            raise Issue("Invalid Git worktree list")
        records.append(fields)
    if not records:
        raise Issue("No primary checkout found")
    return records


def pointer(path, prefix=""):
    if getattr(path.lstat(), "st_flags", 0) & 0x40000000:
        raise Issue("Offline Git pointer")
    if not stat.S_ISREG(path.lstat().st_mode) or path.stat().st_size > 8192:
        raise Issue("Unexpected Git pointer")
    value = path.read_text().rstrip("\r\n")
    if not value.startswith(prefix):
        raise Issue("Invalid Git pointer")
    target = value[len(prefix) :]
    if not target:
        raise Issue("Empty Git pointer")
    return (path.parent / target).resolve()


def source(path):
    s = str(path).lower()
    tools = {
        ".claude": "Claude",
        ".codex": "Codex",
        ".cursor": "Cursor",
        ".capy": "Capy",
        ".t3": "T3",
        ".t3code": "T3",
        ".superset": "Superset",
        ".windsurf": "Windsurf",
        ".devin": "Devin",
        ".kiro": "Kiro",
        "opencode": "OpenCode",
        "conductor": "Conductor",
        ".gemini": "Gemini",
        ".amp": "Amp",
        ".factory": "Droid",
        "claude": "Claude",
        "codex": "Codex",
        "cursor": "Cursor",
    }
    for part in reversed(s.split("/")[:-1]):
        if part in tools:
            return tools[part]
    if "/claude-" in s:
        return "Claude"
    if s.startswith(("/private/tmp/", "/private/var/folders/", "/private/var/tmp/", "/tmp/")):
        return "Temp"
    if "/code/" in s:
        return "Code"
    return "Other"


SKIP = {
    ".Trash",
    ".Trashes",
    "AppTranslocation",
    ".cache",
    ".npm",
    ".pnpm-store",
    ".yarn",
    "node_modules",
    ".venv",
    "__pycache__",
    ".gradle",
    ".next",
    ".turbo",
    ".parcel-cache",
    "DerivedData",
    ".swiftpm",
    ".build",
    "Pods",
    ".terraform",
    ".nuxt",
    ".dart_tool",
    ".mypy_cache",
    ".pytest_cache",
    ".tox",
    ".rustup",
    "Cache",
    "CacheStorage",
    "GPUCache",
    "Code Cache",
    "CachedData",
    ".Spotlight-V100",
    ".fseventsd",
}
PACKAGES = (
    ".app",
    ".framework",
    ".bundle",
    ".photoslibrary",
    ".photolibrary",
    ".xcodearchive",
    ".simruntime",
    ".xcarchive",
    ".xctoolchain",
    ".vmwarevm",
    ".sparsebundle",
)
EXCLUDE_HOME = {"Library", "Music", "Movies", "Pictures", ".Trash"}
SUPPORT = re.compile(
    r"claude|anthropic|code|cursor|devin|github|gitkraken|conductor|superset|warp|windsurf|zed|kiro|openai|sazabi|worktree|orbstack|fork|sourcetree|jetbrains",
    re.I,
)


def defaults():
    roots = [
        HOME,
        Path("/code"),
        Path("/private/tmp"),
        Path("/private/var/tmp"),
        Path("/Users/Shared"),
        Path("/usr/local"),
        Path("/opt"),
    ]
    if os.environ.get("TMPDIR"):
        roots.append(Path(os.environ["TMPDIR"]))
    lib = HOME / "Library"
    roots += [lib / "Developer/Xcode/UserData"]
    try:
        roots += [p for p in (lib / "Application Support").iterdir() if SUPPORT.search(p.name)]
    except OSError:
        pass
    return list(dict.fromkeys(p.resolve() for p in roots if p.is_dir()))


def discover(roots, progress=lambda *_: None):
    # Walk names only. Enter Git admin storage just far enough to recognize a
    # linked registry. A registry can point to a folder outside of every root.
    seen, registries, links, errors = set(), set(), {}, []
    stats = dict(count=0, excluded=0, unreadable=0)

    def problem(p):
        stats["unreadable"] += 1
        if len(errors) < 30:
            errors.append(str(p))

    def registry(p):
        if (p / "worktrees").is_dir() and (p / "HEAD").is_file():
            registries.add(p.resolve())

    def marker(p):
        try:
            admin = pointer(p, "gitdir: ")
            if admin.parent.name == "worktrees":
                links[p.parent] = admin.parent.parent
                registry(admin.parent.parent)
            else:
                registry(admin)
        except (OSError, ValueError, UnicodeError, Issue, RuntimeError):
            problem(p)

    def walk(start):
        stack = [start]
        while stack:
            path = stack.pop()
            if path in seen:
                continue
            seen.add(path)
            stats["count"] += 1
            if stats["count"] % 5000 == 0:
                progress(stats["count"], len(registries))
            try:
                # Opening an evicted folder in iCloud may stall on a download.
                if path.lstat().st_flags & 0x40000000:
                    stats["excluded"] += 1
                    continue
                if path.name == ".git":
                    registry(path)
                    continue
                with os.scandir(path) as iterator:
                    for ent in iterator:
                        n = ent.name
                        if n == ".git":
                            p = path / n
                            if ent.is_dir(follow_symlinks=False):
                                if not ent.stat(follow_symlinks=False).st_flags & 0x40000000:
                                    registry(p)
                            elif ent.is_file(follow_symlinks=False):
                                marker(p)
                        elif ent.is_dir(follow_symlinks=False):
                            if n == "worktrees":
                                registry(path)
                            if (
                                n in SKIP
                                or n.endswith(PACKAGES)
                                or (path == HOME and n in EXCLUDE_HOME)
                                or (n.startswith("Worktree - ") and (path / n / "Recovery.txt").is_file())
                            ):
                                stats["excluded"] += 1
                                continue
                            if (
                                path == HOME / ".cargo"
                                and n == "registry"
                                or path == HOME / "go"
                                and n == "pkg"
                            ):
                                continue
                            if path == Path("/opt/homebrew") and n in {"Cellar", "Caskroom"}:
                                continue
                            if path == HOME / ".bun/install" and n == "cache":
                                continue
                            if path == HOME / ".local/share" and n in {"pnpm", "uv", "Trash"}:
                                continue
                            if n == "worktrees" and (path / "HEAD").is_file() and (path / "objects").is_dir():
                                continue
                            stack.append(path / n)
            except FileNotFoundError:
                continue
            except OSError:
                problem(path)

    for root in roots:
        walk(Path(root).resolve())
    stats.update(roots=list(map(str, roots)), errors=errors, registries=len(registries))
    return sorted(registries), links, stats


def collect(roots, progress=lambda *_: None):
    registries, links, stats = discover(roots, progress)
    entries, warnings = [], []

    def read(common):
        try:
            return common, listing(common)
        except (OSError, Issue, UnicodeError) as e:
            warnings.append(f"{common} · {e}")
            return common, []

    listed = set()
    with ThreadPoolExecutor(max_workers=4) as pool:
        for common, rows in pool.map(read, registries):
            if not rows:
                continue
            primary = rows[0]["worktree"]
            if not os.path.isabs(primary):
                continue
            for row in rows[1:]:
                if not os.path.isabs(row["worktree"]):
                    continue
                path = Path(row["worktree"])
                listed.add((common, path))
                entries.append((common, primary, row))
    for path, common in links.items():
        if (common, path) not in listed:
            # A checkout-side pointer without a matching Git registration.
            entries.append(
                (
                    common,
                    str(common.parent if common.name == ".git" else common),
                    {"worktree": str(path), "orphan": "Unregistered or moved .git pointer"},
                )
            )
    stats["warnings"] = warnings
    return entries, stats
