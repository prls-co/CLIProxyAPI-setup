"""TEST-012: only Antigravity's timestamped capability refresh may advance."""
import json
import sys
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "integration"))
from restart_manifest import manifest, persisted


class TestPersistence(unittest.TestCase):
    def test_restart(self):
        with TemporaryDirectory() as root:
            path = Path(root) / "test.json"
            def sample(hour=1, ttl=3, provider="antigravity", capability=True, token="one", mode=0o600):
                data = dict(type=provider, token=token, antigravity_capability_hints={
                    "updated_at": f"2026-01-01T{hour:02}:00:00Z",
                    "expires_at": f"2026-01-01T{hour + ttl:02}:00:00Z",
                    "capable": capability,
                })
                path.write_text(json.dumps(data))
                path.chmod(mode)
                return manifest(Path(root))

            initial = sample()
            self.assertTrue(persisted(initial, sample()))
            refreshed = sample(2)
            self.assertNotEqual(initial["raw"], refreshed["raw"])
            self.assertTrue(persisted(initial, refreshed))
            self.assertFalse(persisted(refreshed, initial))
            for change in [dict(ttl=2), dict(token="two"), dict(capability=False),
                           dict(provider="codex"), dict(mode=0o640)]:
                self.assertFalse(persisted(initial, sample(2, **change)))
            self.assertFalse(persisted(sample(provider="codex"), sample(2, provider="codex")))
            sample(2)
            path.write_text(path.read_text() + " ")
            self.assertFalse(persisted(initial, manifest(Path(root))))
            path.rename(path.with_name("other.json"))
            self.assertFalse(persisted(initial, manifest(Path(root))))


if __name__ == "__main__":
    unittest.main()
