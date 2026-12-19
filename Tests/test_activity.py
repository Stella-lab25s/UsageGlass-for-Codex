import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch
from test_bridge import bridge


class ActivityTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name)
        self.log = self.home / ".codex/sessions/rollout-test.jsonl"
        self.log.parent.mkdir(parents=True)
        self.log.write_bytes(self.line(10))

    def line(self, total):
        data = {"timestamp": "2026-12-18T08:00:00Z", "type": "event_msg",
                "payload": {"type": "token_count", "info": {
                    "total_token_usage": {"total_tokens": total}}}}
        return json.dumps(data).encode() + b"\n"

    def total(self):
        return sum(bridge.activity(self.home).values())

    def test_append_partial_and_warm_cache(self):
        self.assertEqual(self.total(), 10)
        with patch.object(bridge.json, "loads", wraps=json.loads) as loads:
            self.assertEqual(self.total(), 10)
            self.assertEqual(loads.call_count, 1)
        with self.log.open("ab") as out:
            out.write(self.line(25)[:-1])
        self.assertEqual(self.total(), 10)
        with self.log.open("ab") as out:
            out.write(b"\n")
        self.assertEqual(self.total(), 25)

    def test_replace_and_delete(self):
        self.assertEqual(self.total(), 10)
        self.log.write_bytes(self.line(4))
        self.assertEqual(self.total(), 4)
        self.log.unlink()
        self.assertEqual(self.total(), 0)

    def test_duplicate_archive(self):
        copy = self.home / ".codex/archived_sessions/rollout-copy.jsonl"
        copy.parent.mkdir()
        copy.write_bytes(self.log.read_bytes())
        self.assertEqual(self.total(), 10)
        self.log.unlink()
        self.assertEqual(self.total(), 10)
