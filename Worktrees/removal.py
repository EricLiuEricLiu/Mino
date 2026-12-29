"""Recoverable removal. Git only ever removes a missing, private staging path."""

import os
import shutil
import subprocess
import tempfile
from pathlib import Path

from discover import ENV, Issue, git, listing
from inventory import inspect, validate, identity


def fresh(previous, roots, sizing=True):
    common = Path(previous["common"])
    if previous["state"] != "ready" or not previous["token"]:
        raise Issue("Protected checkout.")
    records = listing(common)
    matches = [r for r in records[1:] if r["worktree"] == previous["path"]]
    if len(matches) != 1:
        raise Issue("This Git registration has changed. Rescan.")
    entry = common, records[0]["worktree"], matches[0]
    now = inspect(entry, roots, sizing=sizing)
    if now["state"] != "ready":
        raise Issue(now["reason"] or "No longer clean.")
    if now["token"] != previous["token"] or (
        sizing and (previous["modified"], previous["bytes"]) != (now["modified"], now["bytes"])
    ):
        raise Issue("The checkout, commit or file inventory changed. Rescan before removing.")
    return entry


def trash(folder, executable):
    result = subprocess.run(
        [str(executable), "--trash-package", str(folder)],
        env=ENV,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    )
    if result.returncode:
        raise Issue(result.stderr.decode(errors="replace")[:150] or "Trash unavailable.")


def instructions(entry):
    common, primary, row = entry
    return f"""Git worktree recovery

Original folder   {row["worktree"]}
Repository        {primary}
Shared Git dir    {common}
Branch            {row.get("branch", "detached HEAD")}
Commit            {row.get("HEAD")}

Files contains the entire checkout including ignored files. Put this package
somewhere outside Trash before recovering files. You can copy individual
files directly. To reconnect a checkout, use git worktree add from the
repository at a free path using the branch above (or --detach with the
commit). Copy any needed local files from Files into that new checkout.
Do not overwrite its .git file. The old pointer and administrative data
are included for reference only. Branches have not been deleted.
"""


def relocate(common, old, new):
    if os.path.lexists(new):
        raise Issue("Destination is occupied.")
    git(common, "--git-dir=.", "worktree", "move", "--", old, new, timeout=60)


def remove_one(previous, roots, send_to_trash):
    entry = fresh(previous, roots)
    common, primary, row = entry
    path = Path(row["worktree"])
    original = identity(path)
    admin = validate(*entry)
    # Same volume, unpredictable private directory. The original and every
    # ignored file are moved by rename, never copied and then deleted.
    label = "".join(c if c.isalnum() or c in "-_." else "_" for c in path.name[:36])
    stage = Path(tempfile.mkdtemp(prefix="Worktree - " + label + " - ", dir=path.parent))
    live = stage / "Linked"
    saved = stage / "Files"
    marker = stage / "Checkout pointer.txt"
    backup = stage / "Git metadata"
    note = stage / "Recovery.txt"
    try:
        note.write_text(instructions(entry))
        shutil.copytree(admin, backup, symlinks=True)
        # Catch edits or switches during size measurement and metadata backup.
        fresh(previous, roots, sizing=False)
        relocate(common, path, live)
        moved = dict(row, worktree=str(live))
        if identity(live) != original or validate(common, primary, moved) != admin:
            raise Issue("Checkout changed during move.")
        last = inspect((common, primary, moved), [stage], sizing=False)
        if (
            last["state"] != "ready"
            or last["ignored"] != previous["ignored"]
            or last["ignoredCount"] != previous["ignoredCount"]
        ):
            raise Issue("Git state changed while preparing the recovery copy.")
        os.rename(live, saved)
        os.rename(saved / ".git", marker)
        records = listing(common)
        matches = [r for r in records[1:] if r["worktree"] == str(live)]
        if len(matches) != 1 or matches[0].get("HEAD") != row["HEAD"] or "locked" in matches[0]:
            raise Issue("Registration changed during move.")
        if os.path.lexists(live) or not (admin / "gitdir").is_file():
            raise Issue("The staging location unexpectedly changed.")
        # Only unregister the now-absent token path. No force and no broad prune.
        git(common, "--git-dir=.", "worktree", "remove", "--", live)
    except Exception as e:
        # Roll back ordinary failures. Never overwrite a freshly created path
        # and never automatically delete a folder containing the user's files.
        try:
            if saved.exists():
                if marker.exists() and not os.path.lexists(saved / ".git"):
                    os.rename(marker, saved / ".git")
                if not os.path.lexists(live):
                    os.rename(saved, live)
            if live.exists() and identity(live) == original and not os.path.lexists(path):
                relocate(common, live, path)
            if not path.exists() or identity(path) != original or live.exists() or saved.exists():
                raise Issue("Automatic rollback not possible.")
            if backup.is_dir():
                shutil.rmtree(backup)
            note.unlink(missing_ok=True)
            stage.rmdir()
        except Exception as problem:
            raise Issue(f"{e} Recovery folder retained at {stage}. {problem}") from e
        raise
    try:
        send_to_trash(stage)
    except Exception as e:
        return f"Git unregistered the checkout. Trash failed ({e}). The complete recovery copy is at {stage}."
    return ""
