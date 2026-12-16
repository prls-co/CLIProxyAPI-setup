# TEST-007 / EVAL-004
import importlib.util
from pathlib import Path
import sqlite3
import tempfile
import unittest


spec = importlib.util.spec_from_file_location(
    "event", Path(__file__).resolve().parents[1] / "integration/usage_event.py"
)
event = importlib.util.module_from_spec(spec)
spec.loader.exec_module(event)


class UsageEventTest(unittest.TestCase):
    def test_trace(self):
        identifier = "01234567-1234-4567-89ab-0123456789ab"
        headers = f"HTTP/1.1 200 OK\r\nX-CPA-TRACE-ID: 123-private-{identifier}\r\n\r\n"
        self.assertEqual(event.request_id(headers), identifier)
        for bad in ("", "X-CPA-TRACE-ID: not-an-id", headers * 2):
            with self.assertRaises(ValueError):
                event.request_id(bad)

    def test_exact_match_only(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "events.sqlite"
            db = sqlite3.connect(path)
            self.addCleanup(db.close)
            db.execute("""CREATE TABLE usage_events
                           (request_id, model, timestamp_ms, created_at_ms, failed, latency_ms, total_tokens, raw_json)""")
            db.executemany("INSERT INTO usage_events VALUES (?,?,?,200,?,10,2,'private')",
                           [("wrong", "test", 101, 0), ("id", "other", 101, 0),
                            ("id", "test", 99, 0), ("id", "test", 101, 1)])
            db.commit()
            self.assertIsNone(event.usage_event(path, "id", "test", 100))
            insert = "INSERT INTO usage_events VALUES ('id','test',100,200,0,10,2,'private')"
            db.execute(insert)
            db.commit()
            row = event.usage_event(path, "id", "test", 100)
            self.assertIs(row["failed"], False)
            self.assertEqual(row["model"], "test")
            self.assertNotIn("raw_json", row)
            db.execute(insert)
            db.commit()
            with self.assertRaises(ValueError):
                event.usage_event(path, "id", "test", 100)


if __name__ == "__main__":
    unittest.main()
