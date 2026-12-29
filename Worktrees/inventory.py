"""Read-only inventory. Rows are independent of folder naming conventions."""

import hashlib
import json
import os
from pathlib import Path
import stat
import subprocess
import time
from concurrent.futures import ThreadPoolExecutor, as_completed
from discover import HOME, ENV, Issue, collect, defaults, git, output, pointer, source

MEASURE = Path(__file__).resolve().parents[2] / "MacOS/WorktreeTool"
BUSY = (
    "MERGE_HEAD",
    "rebase-apply",
    "rebase-merge",
    "CHERRY_PICK_HEAD",
    "REVERT_HEAD",
    "sequencer",
    "BISECT_START",
    "REBASE_HEAD",
    "index.lock",
    "HEAD.lock",
    "locked",
    "MERGE_AUTOSTASH",
)


def key(*values):
    return hashlib.sha256(json.dumps(values, ensure_ascii=True, sort_keys=True).encode()).hexdigest()


def inside(target, folder):
    return target == folder or folder in target.parents


def identity(path):
    s = path.lstat()
    return (s.st_dev, s.st_ino)


def validate(common, primary, row):
    path = Path(row["worktree"])
    if "orphan" in row:
        raise Issue(row["orphan"])
    if "locked" in row:
        raise Issue("Locked by Git" + (": " + row["locked"] if row["locked"] else "."))
    if "prunable" in row:
        raise Issue(row["prunable"])
    if not path.is_absolute() or path.resolve() != path or path == Path("/") or path.is_mount():
        raise Issue("Non-canonical path, symlink or volume root.")
    if (
        common.resolve() != common
        or primary == str(path)
        or inside(common, path)
        or inside(path, common)
        or inside(Path(primary).resolve(), path)
    ):
        raise Issue("Primary checkout or repository storage would be affected.")
    if any(c in str(path) + str(common) for c in "\n\r\x00") or ".Trash" in path.parts:
        raise Issue("Unsupported checkout location.")
    if path.stat().st_uid != os.getuid() or common.stat().st_uid != os.getuid():
        raise Issue("The checkout or Git directory belongs to another user.")
    marker = path / ".git"
    admin = pointer(marker, "gitdir: ")
    if admin.parent != common / "worktrees" or admin.resolve() != admin or admin.stat().st_uid != os.getuid():
        raise Issue("Not a verified linked checkout.")
    if pointer(admin / "commondir") != common or pointer(admin / "gitdir") != marker:
        raise Issue("Git pointers do not match in both directions.")
    if any(os.path.lexists(admin / n) for n in BUSY) or (common / "index.lock").exists():
        raise Issue("Locked or a Git operation is in progress.")
    if not stat.S_ISREG((admin / "index").lstat().st_mode) or (admin / "modules").exists():
        raise Issue("Unusual index or submodules present.")
    actual = output(
        path,
        "rev-parse",
        "--show-toplevel",
        "--absolute-git-dir",
        "--path-format=absolute",
        "--git-common-dir",
    )
    if actual.split("\n") != list(map(str, [path, admin, common])):
        raise Issue("Git reports a different checkout or shared directory.")
    head = output(path, "rev-parse", "--verify", "HEAD^{commit}")
    if head != row.get("HEAD"):
        raise Issue("HEAD changed since discovery.")
    branch = row.get("branch")
    sym = git(path, "symbolic-ref", "--quiet", "HEAD", check=False)
    if branch:
        if not branch.startswith("refs/heads/") or sym.returncode or sym.stdout.decode() != branch + "\n":
            raise Issue("Could not verify the checked-out branch.")
        if output(common, "--git-dir=.", "rev-parse", "--verify", branch) != head:
            raise Issue("The branch changed. Scan again.")
    else:
        if "detached" not in row or sym.returncode != 1:
            raise Issue("Unknown HEAD state.")
        reachable = output(
            common,
            "--git-dir=.",
            "for-each-ref",
            "--count=1",
            "--format=%(refname)",
            "--contains=" + head,
            "refs/heads/",
            "refs/tags/",
        )
        if not reachable:
            raise Issue("Detached commit has no local branch or tag. Create one first.")
    return admin


def changes(path):
    # Refuse external clean filters rather than run commands from a project's config.
    config = git(path, "config", "--name-only", "--null", "--list").stdout.split(b"\0")
    if any(n.startswith(b"filter.") and n.endswith((b".clean", b".process")) for n in config):
        raise Issue("External Git clean filter configured. Inspect this checkout manually.")
    files = git(path, "ls-files", "--stage", "-v", "-z").stdout.split(b"\0")
    if any(f[2:8] == b"160000" for f in files):
        raise Issue("Submodules require manual review.")
    if any(f and (f[:1].islower() or f[:1] == b"S") for f in files):
        raise Issue("Skip-worktree or assume-unchanged flags can hide local edits.")
    proc = git(
        path,
        "-c",
        "core.ignoreStat=false",
        "-c",
        "core.trustctime=true",
        "-c",
        "core.checkStat=default",
        "status",
        "--porcelain=v1",
        "--no-renames",
        "-z",
        "--untracked-files=normal",
        "--ignored=matching",
        "--ignore-submodules=all",
        timeout=90,
    )
    if proc.stderr:
        raise Issue(proc.stderr.decode(errors="replace")[:250])
    dirty = []
    ignored = []
    for raw in proc.stdout.split(b"\0"):
        if not raw:
            continue
        if raw.startswith(b"!! "):
            ignored.append(raw[3:].decode(errors="replace"))
        else:
            dirty.append(raw.decode(errors="replace"))
    return dirty, ignored


def measure(path):
    proc = subprocess.run(
        [str(MEASURE), str(path)], env=ENV, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, timeout=180
    )
    if proc.returncode:
        raise Issue("Could not measure this folder.")
    return tuple(map(int, proc.stdout.split()))


def inspect(entry, roots, nested=False, sizing=True):
    common, primary, row = entry
    path = Path(row["worktree"])
    branch = row.get("branch", "").removeprefix("refs/heads/")
    result = dict(
        id=key(str(common), str(path)),
        path=str(path),
        common=str(common),
        repo=primary,
        name=path.name,
        source=source(path),
        head=row.get("HEAD", ""),
        branch=branch,
        detached="detached" in row,
        state="blocked",
        reason="",
        bytes=None,
        modified=None,
        skipped=False,
        ignored=[],
        ignoredCount=0,
        changes=[],
        changeCount=0,
        token="",
    )
    reasons = []
    try:
        info = path.lstat()
        if info.st_flags & 0x40000000:
            raise Issue("Cloud-only checkout. Download the folder in Finder to inspect it.")
        if not stat.S_ISDIR(info.st_mode):
            raise Issue("Path is not a regular directory.")
        if path.resolve() != path:
            raise Issue("Path contains a symlink or alias.")
        if not any(inside(path, r) for r in roots):
            raise Issue("Outside scan locations. Add its parent folder to include it.")
        if nested:
            raise Issue("Another linked worktree is nested inside this one.")
    except FileNotFoundError:
        result.update(
            state="missing", reason="Git still lists this path, but the checkout folder is missing."
        )
        return result
    except (OSError, RuntimeError, Issue, ValueError) as e:
        result["reason"] = str(e)
        return result
    if sizing:
        try:
            size, modified, errors, children, offline = measure(path)
            result.update(bytes=size, modified=modified or int(info.st_mtime), skipped=bool(errors))
            if offline:
                reasons.append(
                    "Contains cloud-only files. Download the folder in Finder before verifying changes."
                )
            if errors:
                reasons.append("Some files were inaccessible or on a different volume. Size is partial.")
            if children:
                reasons.append("Contains another Git checkout. Inspect it manually.")
        except (Issue, OSError, ValueError, subprocess.TimeoutExpired) as e:
            reasons.append(str(e))
    if reasons:
        result.update(reason=" ".join(reasons))
        return result
    try:
        admin = validate(common, primary, row)
        dirty, ignored = changes(path)
        result.update(
            changes=dirty[:100], changeCount=len(dirty), ignored=ignored[:100], ignoredCount=len(ignored)
        )
        if dirty:
            result.update(
                state="dirty", reason="Commit or stash tracked and untracked changes before removal."
            )
        # Include the complete ignored list and both ends of the Git registration.
        result["token"] = key(
            result["id"],
            primary,
            row,
            identity(path),
            identity(admin),
            identity(common),
            identity(path / ".git"),
            ignored,
        )
    except (Issue, OSError, RuntimeError, ValueError, UnicodeError, subprocess.TimeoutExpired) as e:
        reasons.append(str(e))
    if reasons:
        result.update(state="blocked", reason=" ".join(reasons))
    elif not result["changeCount"]:
        result["state"] = "ready"
    return result


def scan(roots=None, emit=lambda *a: None):
    roots = defaults() if roots is None else [Path(p).resolve() for p in roots]
    start = time.time()
    entries, stats = collect(roots, lambda n, r: emit("walk", dict(count=n, registries=r)))
    paths = [Path(e[2]["worktree"]) for e in entries]
    emit("found", dict(total=len(entries), stats=stats))
    results = []
    with ThreadPoolExecutor(max_workers=4) as pool:
        pending = [
            pool.submit(inspect, e, roots, any(p in q.parents for q in paths) or paths.count(p) > 1)
            for e, p in zip(entries, paths)
        ]
        for task in as_completed(pending):
            row = task.result()
            results.append(row)
            emit("row", row)
    return dict(
        version=1,
        home=str(HOME),
        rows=results,
        stats=stats,
        scanned=int(time.time()),
        duration=round(time.time() - start, 1),
    )
