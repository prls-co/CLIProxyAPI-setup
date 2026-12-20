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

    def test_optional_provider_and_model_identity_columns(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "events-v114.sqlite"
            db = sqlite3.connect(path)
            self.addCleanup(db.close)
            db.execute(
                """CREATE TABLE usage_events (
                       request_id, model, requested_model, resolved_model, response_model,
                       provider, timestamp_ms, created_at_ms, failed, latency_ms,
                       total_tokens, raw_json, source
                   )"""
            )
            db.execute(
                """INSERT INTO usage_events VALUES (
                       'req-agy-1', 'agy/gemini-4-carbon', 'agy/gemini-4-carbon',
                       'gemini-4-carbon-low', 'gemini-4-carbon', 'antigravity',
                       1000, 1015, 0, 12, 54, 'private-raw', 'private@example.com'
                   )"""
            )
            db.commit()
            row = event.usage_event(path, "req-agy-1", "agy/gemini-4-carbon", 1000)
            self.assertIsNotNone(row)
            self.assertIs(row["failed"], False)
            self.assertEqual(row["provider"], "antigravity")
            self.assertEqual(row["requested_model"], "agy/gemini-4-carbon")
            self.assertEqual(row["resolved_model"], "gemini-4-carbon-low")
            self.assertEqual(row["response_model"], "gemini-4-carbon")
            self.assertNotIn("raw_json", row)
            self.assertNotIn("source", row)


if __name__ == "__main__":
    unittest.main()
