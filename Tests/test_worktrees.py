"""All writes use disposable repositories and a test-only Trash destination."""

import os
from pathlib import Path
import tempfile
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Worktrees"))
import inventory
import worker

inventory.MEASURE = worker.MEASURE = Path(sys.argv.pop(1)).resolve()

import unittest
from unittest.mock import patch

from discover import git, listing, Issue, output
from inventory import scan
from removal import remove_one


class GuardTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name).resolve()
        self.repo = self.root / "main repo"
        self.repo.mkdir()
        self.wt = self.root / "checkout #1 ✓"
        self.trash = self.root / "trash"

        def run(*args):
            return git(self.repo, *args)

        run("init", "-q", "-b", "main")
        (self.repo / "file").write_text("test")
        (self.repo / ".gitignore").write_text(".env\nnode_modules/\n")
        run("add", ".")
        self.commit(self.repo)
        run("worktree", "add", "-b", "keep-this-branch", self.wt)
        self.roots = [self.root]

    def commit(self, path):
        git(path, "-c", "user.name=Test", "-c", "user.email=test@example.invalid", "commit", "-qm", "test")

    def row(self):
        return next(r for r in scan(self.roots)["rows"] if r["path"] == str(self.wt))

    def remove(self, row, move=None):
        remove_one(row, self.roots, move or (lambda d: os.rename(d, self.trash)))

    def test_worker_requires_ignored_confirmation(self):
        (self.wt / ".env").write_text("local")
        report = dict(scan(self.roots), extra=[])
        request = {"action": "remove", "scanned": report["scanned"], "ids": [report["rows"][0]["id"]]}
        with patch.object(worker, "CACHE", self.root / "worktrees.json"), patch.object(
            worker, "defaults", return_value=self.roots
        ), patch.object(worker, "send") as send, patch.object(
            worker, "trash", side_effect=lambda package, tool: os.rename(package, self.trash)
        ) as trash:
            worker.save(report)
            with self.assertRaisesRegex(Issue, "ignored"):
                worker.run(request)
            trash.assert_not_called()
            self.assertTrue(self.wt.exists())
            request["includeIgnored"] = True
            worker.run(request)
            self.assertEqual((self.trash / "Files/.env").read_text(), "local")
            send.assert_called_with("result", {"moved": 1, "notes": []})
            with self.assertRaisesRegex(Issue, "inventory changed"):
                worker.run(request)
            trash.assert_called_once()

    def test_worker_rejects_paths_and_stale_scan(self):
        report = dict(scan(self.roots), extra=[])
        with patch.object(worker, "CACHE", self.root / "worktrees.json"), patch.object(
            worker, "defaults", return_value=self.roots
        ), patch.object(worker, "trash") as trash:
            worker.save(report)
            for identifier, scan_time in ((str(self.repo), report["scanned"]), (report["rows"][0]["id"], 0)):
                with self.assertRaises(Issue):
                    worker.run({"action": "remove", "ids": [identifier], "scanned": scan_time})
            trash.assert_not_called()
            self.assertTrue((self.wt / "file").is_file())

    def test_recovery(self):
        (self.wt / ".env").write_text("local")
        (self.wt / "node_modules").mkdir()
        (self.wt / "node_modules/dependency").write_text("kept")
        os.symlink(self.repo / "file", self.wt / "node_modules/link")
        row = self.row()
        self.assertEqual(row["state"], "ready", row)
        self.assertEqual(row["ignoredCount"], 2)
        self.assertGreater(row["bytes"], 0)
        self.remove(row)
        self.assertFalse(self.wt.exists())
        self.assertEqual("local", (self.trash / "Files/.env").read_text())
        self.assertTrue((self.trash / "Files/node_modules/link").is_symlink())
        self.assertTrue((self.trash / "Git metadata/index").is_file())
        self.assertEqual("test", (self.repo / "file").read_text())
        self.assertEqual(len(listing(self.repo / ".git")), 1)
        self.assertEqual(output(self.repo, "rev-parse", "keep-this-branch"), row["head"])

    def test_false_primary(self):
        a = scan(self.roots)["rows"]
        self.assertEqual(len(a), 1)
        with self.assertRaises(Issue):
            self.remove(dict(a[0], path=str(self.repo)))
        self.assertTrue((self.repo / ".git").is_dir())

    def test_new_file(self):
        row = self.row()
        (self.wt / "untracked").write_text("new")
        self.assertEqual("dirty", self.row()["state"])
        with self.assertRaises(Issue):
            self.remove(row)
        self.assertTrue((self.wt / "untracked").exists())

    def test_dirty(self):
        (self.wt / "file").write_text("new")
        git(self.wt, "add", "file")
        self.assertEqual("dirty", self.row()["state"])

    def test_lock(self):
        row = self.row()
        git(self.repo, "worktree", "lock", self.wt)
        self.assertEqual("blocked", self.row()["state"])
        with self.assertRaises(Issue):
            self.remove(row)

    def test_detached(self):
        git(self.wt, "switch", "--detach")
        self.assertEqual("ready", self.row()["state"])
        (self.wt / "file").write_text("local")
        git(self.wt, "add", "file")
        self.commit(self.wt)
        self.assertEqual("blocked", self.row()["state"])

    def test_nested(self):
        row = self.row()
        git(self.wt, "init", "node_modules/hidden")
        self.assertEqual(self.row()["state"], "blocked")
        with self.assertRaises(Issue):
            self.remove(row)

    def test_missing(self):
        self.wt.rename(self.root / "moved")
        self.assertEqual(self.row()["state"], "missing")
        self.assertEqual(len(scan(self.roots)["rows"]), 2)

    def test_ignored_addition_after_scan(self):
        row = self.row()
        (self.wt / ".env").write_text("new")
        with self.assertRaises(Issue):
            self.remove(row)
        self.assertEqual((self.wt / ".env").read_text(), "new")

    def test_other_registration_kept(self):
        other = self.root / "other"
        git(self.repo, "worktree", "add", "-b", "other", other)
        other.rename(self.root / "moved")
        self.remove(self.row())
        self.assertTrue(any(r["worktree"] == str(other) for r in listing(self.repo / ".git")))

    def test_ancestor_path_protected(self):
        origin = self.root / "another"
        os.rename(self.wt, origin)
        os.symlink(self.repo, self.wt)
        self.assertEqual(self.row()["state"], "blocked")

    def test_detached_recovery(self):
        git(self.wt, "switch", "--detach")
        row = self.row()
        self.assertEqual(row["state"], "ready")
        self.remove(row)
        self.assertEqual(output(self.repo, "rev-parse", "main"), row["head"])

    def test_in_progress(self):
        marker = Path(output(self.wt, "rev-parse", "--absolute-git-dir")) / "MERGE_HEAD"
        marker.write_text(output(self.repo, "rev-parse", "HEAD") + "\n")
        self.assertEqual(self.row()["state"], "blocked")

    def test_changed_branch(self):
        row = self.row()
        git(self.wt, "switch", "-c", "different")
        with self.assertRaises(Issue):
            self.remove(row)

    def test_skip_files(self):
        git(self.wt, "update-index", "--skip-worktree", "file")
        self.assertEqual("blocked", self.row()["state"])

    def test_staged_rollback(self):
        row = self.row()

        def fail(*args, **kwargs):
            if "remove" in args:
                raise Issue("simulated")
            return git(*args, **kwargs)

        with patch("removal.git", fail), self.assertRaisesRegex(Issue, "simulated"):
            self.remove(row)
        self.assertTrue((self.wt / "file").exists())
        self.assertEqual(self.row()["state"], "ready")

    def test_trash_failure(self):
        def fail(d):
            raise Issue("unavailable")

        outcome = remove_one(self.row(), self.roots, fail)
        self.assertIn("Trash failed", outcome)
        self.assertEqual("test", next(self.root.glob("Worktree - */Files/file")).read_text())

    def test_separate_same_named_repos(self):
        other = self.root / "elsewhere" / "main repo"
        other.mkdir(parents=True)
        git(other, "init", "-q", "-b", "main")
        (other / "file").write_text("testing")
        git(other, "add", ".")
        self.commit(other)
        git(other, "worktree", "add", "-b", "test", self.root / "second")
        rows = scan(self.roots)["rows"]
        self.assertEqual(len({r["common"] for r in rows}), 2)
        self.remove(self.row())
        self.assertTrue((self.root / "second/file").exists())


if __name__ == "__main__":
    unittest.main(verbosity=2)
