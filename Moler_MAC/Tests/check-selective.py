#!/usr/bin/env python3
"""Integration checks against a signed local app build and isolated files."""
import fcntl
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import time
import unittest
import uuid


APP = Path(sys.argv.pop(1)).resolve()
ENGINE = APP / "Contents/Resources/Engine"
AGE = 10 * 86400


class SelectiveTests(unittest.TestCase):
    def setUp(self):
        self.resources = tempfile.TemporaryDirectory(prefix="moler-selective-")
        self.addCleanup(self.resources.cleanup)
        self.home = Path(self.resources.name).resolve()
        self.reports = self.home / "Library/Logs/DiagnosticReports"
        self.reports.mkdir(parents=True)
        self.fixture_prefix = "MolerFixture-" + uuid.uuid4().hex
        self.selected = self.sample(" selected 中文.ips")
        self.unselected = self.sample(" unselected.ips")
        self.trash = Path.home() / ".Trash"

    def sample(self, suffix):
        return self.sample_in(self.reports, suffix)

    def sample_in(self, folder, suffix):
        folder.mkdir(parents=True, exist_ok=True)
        file = folder / (self.fixture_prefix + suffix)
        file.write_bytes(suffix.encode())
        past = time.time() - AGE
        os.utime(file, (past, past))
        return file

    def start(self):
        process = subprocess.Popen(
            [str(ENGINE / "bin/selective.sh")], stdin=subprocess.PIPE,
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
            encoding="utf-8", env={**os.environ, "HOME": str(self.home)},
        )
        self.addCleanup(self.close, process)
        line = process.stdout.readline()
        self.assertTrue(line, process.stderr.read() if not line else "")
        preview = json.loads(line)
        self.assertEqual(preview["kind"], "preview")
        return process, {item["path"]: item["id"] for item in preview["items"]}

    @staticmethod
    def close(process):
        if process.poll() is None:
            process.send_signal(signal.SIGTERM)
        process.communicate(timeout=12)

    def apply(self, process, selection):
        stdout, stderr = process.communicate("apply " + selection + "\n", timeout=30)
        return process.returncode, [json.loads(line) for line in stdout.splitlines()], stderr

    def restore(self, file):
        trash_item = self.trash / file.name
        self.assertTrue(trash_item.is_file(), "fixture did not arrive in macOS Trash")
        trash_item.rename(file)

    def test_only_checked_moves_and_is_restorable(self):
        first, second = self.selected.read_bytes(), self.unselected.read_bytes()
        p, ids = self.start()
        self.assertEqual(set(ids), {str(self.selected), str(self.unselected)})
        new = self.sample(" new after preview.ips")
        self.addCleanup(self.recover_fixture, self.selected)
        code, events, stderr = self.apply(p, str(ids[str(self.selected)]))
        self.assertEqual(code, 0, stderr)
        self.assertEqual(events, [
            {"kind": "result", "status": "trashed", "id": ids[str(self.selected)]},
            {"kind": "finished"},
        ], stderr)
        self.assertFalse(self.selected.exists())
        self.assertEqual(self.unselected.read_bytes(), second)
        self.assertTrue(new.is_file())
        self.restore(self.selected)
        self.assertEqual(self.selected.read_bytes(), first)

    def recover_fixture(self, file):
        trash_item = self.trash / file.name
        if not file.exists() and trash_item.is_file():
            trash_item.rename(file)

    def test_invalid_or_duplicate_selection_moves_nothing(self):
        for suffix in (" 999", None):
            p, ids = self.start()
            item_id = str(ids[str(self.selected)])
            code, events, _ = self.apply(p, item_id + (suffix or " " + item_id))
            self.assertEqual(code, 2)
            self.assertEqual(events, [])
            self.assertTrue(self.selected.is_file())
            self.assertTrue(self.unselected.is_file())

    def test_replaced_file_kept(self):
        p, ids = self.start()
        self.selected.unlink()
        self.selected.write_bytes(b"replacement")
        code, events, stderr = self.apply(p, str(ids[str(self.selected)]))
        self.assertEqual(code, 0, stderr)
        self.assertEqual(events[0]["status"], "kept")
        self.assertEqual(self.selected.read_bytes(), b"replacement")

    def test_changed_whitelist_and_symlink_kept(self):
        p, ids = self.start()
        whitelist = self.home / ".config/mole/whitelist"
        whitelist.parent.mkdir(parents=True)
        whitelist.write_text(str(self.selected) + "\n", encoding="utf-8")
        self.unselected.unlink()
        self.unselected.symlink_to(self.selected)
        code, events, stderr = self.apply(
            p, f"{ids[str(self.selected)]} {ids[str(self.unselected)]}"
        )
        self.assertEqual(code, 0, stderr)
        self.assertEqual([e["status"] for e in events[:-1]], ["kept", "kept"])
        self.assertTrue(self.unselected.is_symlink())
        self.assertTrue(self.selected.is_file())

    def test_parent_replacement_keeps_even_the_same_file(self):
        p, ids = self.start()
        old_parent = self.reports.with_name("previous")
        self.reports.rename(old_parent)
        self.reports.mkdir()
        (old_parent / self.selected.name).rename(self.selected)
        code, events, stderr = self.apply(p, str(ids[str(self.selected)]))
        self.assertEqual(code, 0, stderr)
        self.assertEqual(events[0]["status"], "kept")
        self.assertTrue(self.selected.is_file())
        self.assertTrue((old_parent / self.unselected.name).is_file())

    def test_busy_batch_keeps_all_files(self):
        p, ids = self.start()
        user_temp = subprocess.check_output(
            ["/usr/bin/getconf", "DARWIN_USER_TEMP_DIR"], text=True,
        ).strip()
        lock = Path(user_temp) / "com.thunstorm.moler.apply.lock"
        with lock.open("ab") as handle:
            fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
            code, events, stderr = self.apply(p, str(ids[str(self.selected)]))
        self.assertEqual(code, 0, stderr)
        self.assertEqual(events[0]["status"], "busy")
        self.assertTrue(self.selected.is_file())
        self.assertTrue(self.unselected.is_file())

    def test_old_app_logs_keep_codex_and_open_files(self):
        logs = self.reports.parent
        log = self.sample_in(logs / "com.example.TestApp", " historical.log")
        codex = self.sample_in(logs / "com.openai.codex", " protected.log")
        self.addCleanup(self.recover_fixture, log)
        p, ids = self.start()
        self.assertIn(str(log), ids)
        self.assertNotIn(str(codex), ids)
        with log.open("rb"):
            code, events, stderr = self.apply(p, str(ids[str(log)]))
        self.assertEqual(code, 0, stderr)
        self.assertEqual(events[0]["status"], "kept")

        p, ids = self.start()
        code, events, stderr = self.apply(p, str(ids[str(log)]))
        self.assertEqual(code, 0, stderr)
        self.assertEqual(events[0]["status"], "trashed", stderr)
        self.restore(log)
        self.assertTrue(codex.is_file())

    def test_dismissing_preview_moves_nothing(self):
        p, _ = self.start()
        stdout, stderr = p.communicate(timeout=12)
        self.assertEqual(p.returncode, 0, stderr)
        self.assertEqual(stdout, "")
        self.assertTrue(self.selected.is_file())
        self.assertTrue(self.unselected.is_file())


if __name__ == "__main__":
    unittest.main(verbosity=2)
