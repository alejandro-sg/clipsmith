import json
import os
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

FAKE = Path(__file__).with_name("fake_server.py")


class FakeServerCase(unittest.TestCase):
    """Puts a stand-in llama-server first on PATH."""

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.tmp = Path(tmp.name)
        self.record = self.tmp / "record.jsonl"
        self.model = self.tmp / "model.gguf"
        self.model.write_bytes(b"x")
        bin_dir = self.tmp / "bin"
        bin_dir.mkdir()
        script = bin_dir / "llama-server"
        script.write_text(f'#!/bin/sh\nexec "{sys.executable}" "{FAKE}" "$@"\n')
        script.chmod(0o755)
        self.set_env(PATH=f"{bin_dir}:{os.environ['PATH']}", FAKE_RECORD=str(self.record), FAKE_MODE="ok")

    def set_env(self, **values):
        patch = mock.patch.dict(os.environ, values)
        patch.start()
        self.addCleanup(patch.stop)

    def records(self):
        if not self.record.exists():
            return []
        return [json.loads(line) for line in self.record.read_text().splitlines()]

    def assert_server_stopped(self):
        pids = [r["pid"] for r in self.records() if "pid" in r]
        self.assertTrue(pids, "server never started")
        for pid in pids:
            with self.assertRaises(ProcessLookupError):
                os.kill(pid, 0)
