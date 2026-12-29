"""One local operation per invocation. The menu bar sampler never runs this worker."""

import json
from pathlib import Path
import os
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from discover import HOME, Issue, defaults
from inventory import MEASURE, scan
from removal import remove_one, trash

CACHE = HOME / "Library/Caches/local.statsmenu.app/worktrees.json"


def send(event, value):
    print(json.dumps({event: value}, ensure_ascii=True, separators=(",", ":")), flush=True)


def save(report):
    CACHE.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    with tempfile.NamedTemporaryFile("w", dir=CACHE.parent, delete=False) as f:
        json.dump(report, f)
    os.replace(f.name, CACHE)


def run(request):
    extra = request.get("extra", [])
    roots = list(dict.fromkeys(defaults() + [Path(p).resolve() for p in extra]))
    if request["action"] == "scan":
        total = completed = 0

        def progress(event, data):
            nonlocal total, completed
            if event == "walk":
                send("progress", f"Checking {data['count']:,} folders…")
            elif event == "found":
                total = data["total"]
                send("progress", f"Measuring {total} worktrees…")
            elif event == "row":
                completed += 1
                send("progress", f"Measured {completed} of {total}")

        report = scan(roots, progress)
        report["extra"] = extra
        save(report)
        send("done", report)
        return
    if request["action"] != "remove":
        raise Issue("Unknown operation.")
    report = json.loads(CACHE.read_text())
    # Only accept IDs from the exact scan that was reviewed. Paths never come from UI text.
    rows = {row["id"]: row for row in report["rows"]}
    ids = list(dict.fromkeys(request["ids"]))
    if (
        report.get("extra") != extra
        or request["scanned"] != report["scanned"]
        or not ids
        or any(i not in rows or rows[i]["state"] != "ready" for i in ids)
    ):
        raise Issue("The inventory changed. Rescan and review your selection.")
    if any(rows[i]["ignoredCount"] for i in ids) and request.get("includeIgnored") is not True:
        raise Issue("Review the ignored files first.")
    moved = 0
    notes = []
    for index, key in enumerate(ids, 1):
        row = rows[key]
        send("progress", f"Rechecking {index} of {len(ids)} · {row['name']}")
        try:
            warning = remove_one(row, roots, lambda p: trash(p, MEASURE))
            if warning:
                notes.append(warning)
            else:
                moved += 1
            report["rows"].remove(row)
        except Exception as error:
            row.update(state="blocked", reason=str(error), token="")
            notes.append(f"{row['path']}\n{error}")
        try:
            save(report)
        except OSError:
            notes.append("Could not save the updated inventory. Rescan before continuing.")
            break
    send("done", report)
    send("result", dict(moved=moved, notes=notes))


if __name__ == "__main__":
    try:
        run(json.load(sys.stdin))
    except Exception as error:
        send("error", str(error)[:1000] or "Could not complete the operation.")
        sys.exit(1)
