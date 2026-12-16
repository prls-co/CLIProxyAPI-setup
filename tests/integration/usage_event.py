# TEST-007 / EVAL-004
"""Correlate one completed response with local, persisted Manager Plus usage."""
import json
from pathlib import Path
import re
import sqlite3
import sys


def request_id(headers):
    # Only return the UUID. The preceding trace fields include an auth index.
    ids = re.findall(
        r"(?im)^x-cpa-trace-id:[^\r\n]+-([0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})[ \t]*\r?$",
        headers,
    )
    if len(ids) != 1:
        raise ValueError("expected a single CPA trace with a request UUID")
    return ids[0]


def usage_event(database, identifier, model, started_ms):
    db = sqlite3.connect(database.resolve().as_uri() + "?mode=ro", uri=True)
    try:
        db.row_factory = sqlite3.Row
        rows = db.execute(
            """SELECT request_id, model, timestamp_ms, created_at_ms, failed,
                      latency_ms, total_tokens
               FROM usage_events WHERE request_id=? AND model=? AND timestamp_ms>=?
                 AND failed=0 LIMIT 2""",
            (identifier, model, started_ms),
        ).fetchall()
        if len(rows) > 1:
            raise ValueError("multiple successful usage events for the request")
        if not rows:
            return None
        event = dict(rows[0])
        event["failed"] = bool(event["failed"])
        return event
    finally:
        db.close()


if __name__ == "__main__":
    if sys.argv[1:] == ["--request-id"]:
        print(request_id(sys.stdin.read()))
    else:
        db_path = Path(__file__).resolve().parents[2] / "state/cpamp/data/usage.sqlite"
        print(json.dumps(usage_event(db_path, sys.argv[1], sys.argv[2], int(sys.argv[3]))))
