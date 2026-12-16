#!/usr/bin/env python3
"""TEST-028: render retry controls without reading real configuration/secrets."""
import importlib.util
from pathlib import Path
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("cpa_renderer", ROOT / "scripts/render-cpa-config.py")
renderer = importlib.util.module_from_spec(spec)
spec.loader.exec_module(renderer)


class RetryConfigTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        renderer.ROOT = Path(temporary.name)
        renderer.OUTPUT = renderer.ROOT / "state/cpa/config.yaml"

    def render(self, extra=""):
        (renderer.ROOT / ".env").write_text(
            "CPA_API_KEY=synthetic-client\nCPA_MANAGEMENT_KEY=synthetic-management\n" + extra
        )
        renderer.main()
        self.assertEqual(renderer.OUTPUT.stat().st_mode & 0o777, 0o600)
        return renderer.OUTPUT.read_text()

    def test_existing_defaults_and_explicit_zero(self):
        default = self.render()
        for line in ("request-retry: 3", "max-retry-credentials: 1", "max-retry-interval: 30"):
            self.assertIn(line + "\n", default)
        selected = self.render("CPA_REQUEST_RETRY=0\nCPA_MAX_RETRY_CREDENTIALS=2\nCPA_MAX_RETRY_INTERVAL_SECONDS=5\n")
        for line in ("request-retry: 0", "max-retry-credentials: 2", "max-retry-interval: 5"):
            self.assertIn(line + "\n", selected)
        self.assertNotIn("__CPA_", selected)

    def test_optional_retry_policy_keeps_both_keys_and_rolls_back(self):
        keys = "CPA_GUEST_API_KEY=synthetic-guest\n"
        original = self.render(keys)
        self.assertIn('api-keys: ["synthetic-client", "synthetic-guest"]\n', original)
        selected = original.replace("request-retry: 3\n", "request-retry: 0\n")
        self.assertEqual(self.render(keys + "CPA_REQUEST_RETRY=0\n"), selected)
        with self.assertRaises(ValueError):
            self.render(keys + "CPA_REQUEST_RETRY=3\nCPA_MAX_RETRY_INTERVAL_SECONDS=-1\n")
        self.assertEqual(renderer.OUTPUT.read_text(), selected)
        self.assertEqual(self.render(keys + "CPA_REQUEST_RETRY=\nCPA_MAX_RETRY_CREDENTIALS=\n"
                                     "CPA_MAX_RETRY_INTERVAL_SECONDS=\n"), original)

    def test_accepted_limits(self):
        for rounds, credentials, interval in ((0, 0, 0), (10, 1000, 3600)):
            with self.subTest(rounds=rounds, credentials=credentials, interval=interval):
                config = self.render(f"CPA_REQUEST_RETRY={rounds}\nCPA_MAX_RETRY_CREDENTIALS={credentials}\n"
                                     f"CPA_MAX_RETRY_INTERVAL_SECONDS={interval}\n")
                self.assertIn(f"request-retry: {rounds}\n", config)
                self.assertIn(f"max-retry-credentials: {credentials}\n", config)
                self.assertIn(f"max-retry-interval: {interval}\n", config)

    def test_invalid_controls_do_not_publish_config(self):
        for name, values in {
            "CPA_REQUEST_RETRY": ["-1", "11", "1.5", "true", "0\\napi-keys: []"],
            "CPA_MAX_RETRY_CREDENTIALS": ["-1", "1001"],
            "CPA_MAX_RETRY_INTERVAL_SECONDS": ["-1", "3601"],
        }.items():
            for value in values:
                with self.subTest(name=name, value=value), self.assertRaises(ValueError):
                    self.render(f"{name}='{value}'\n")
                self.assertFalse(renderer.OUTPUT.exists(), "invalid input published configuration")


if __name__ == "__main__":
    unittest.main()
