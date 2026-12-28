"""TEST-012 credential persistence. Never emit file names or credential contents."""
import datetime
import hashlib
import json
import re
import sys
import time
from pathlib import Path


def credential_bytes(raw):
    # CPA v8 refreshes these two cache timestamps at startup. Its watcher
    # excludes the entire hint block. Here we check every other byte as well.
    data = json.loads(raw)
    hints = data.get("antigravity_capability_hints")
    if data.get("type") != "antigravity" or not hints:
        return raw, None
    text = raw.decode()
    match = re.search(r'"antigravity_capability_hints"\s*:\s*', text)
    start = match.end()
    block, length = json.JSONDecoder().raw_decode(text[start:])
    if block != hints:
        raise ValueError("invalid hint block")
    section = text[start:start + length]
    times = []
    for key in ("updated_at", "expires_at"):
        value = hints[key]
        timestamp = datetime.datetime.strptime(value, "%Y-%m-%dT%H:%M:%SZ")
        times.append(int(timestamp.replace(tzinfo=datetime.timezone.utc).timestamp()))
        section, count = re.subn(r'("' + key + r'"\s*:\s*")' + re.escape(value) + r'"', r'\1"', section)
        if count != 1:
            raise ValueError("ambiguous hint timestamps")
    updated, expires = times
    if expires <= updated or updated > time.time() + 5:
        raise ValueError("invalid hint lifetime")
    return (text[:start] + section + text[start + length:]).encode() + str(expires - updated).encode(), updated


def manifest(root):
    raw, stable, updates = hashlib.sha256(), hashlib.sha256(), []
    files = sorted(root.glob("*.json"))
    if not files:
        raise ValueError("no persisted auth files")
    for path in files:
        if path.is_symlink() or not path.is_file():
            raise ValueError("invalid persisted auth file")
        stat = path.stat()
        metadata = json.dumps([path.name, stat.st_mode, stat.st_uid, stat.st_gid]).encode()
        contents = path.read_bytes()
        fixed, updated = credential_bytes(contents)
        for digest, value in ((raw, contents), (stable, fixed)):
            digest.update(metadata + hashlib.sha256(value).digest())
        if updated is not None:
            updates.append(updated)
    return dict(raw=raw.hexdigest(), stable=stable.hexdigest(), updates=updates)


def persisted(before, after):
    return (before["stable"] == after["stable"] and
            len(before["updates"]) == len(after["updates"]) and
            all(a <= b for a, b in zip(before["updates"], after["updates"])))


if __name__ == "__main__":
    try:
        current = manifest(Path("state/cpa/auths"))
        if len(sys.argv) > 1 and not persisted(json.loads(sys.argv[1]), current):
            raise SystemExit("Credential persistence check failed")
        print(json.dumps(current))
    except Exception:
        raise SystemExit("Could not verify the auth manifest") from None
