"""TEST-030: check the optional inference key using synthetic credentials."""
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest


class GuestKeyTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        source = Path(__file__).resolve().parents[2] / "scripts/render-cpa-config.py"
        spec = importlib.util.spec_from_file_location("renderer", source)
        self.renderer = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(self.renderer)
        self.renderer.ROOT = self.root
        self.renderer.OUTPUT = self.root / "state/cpa/config.yaml"

    def render(self, guest=None):
        settings = "CPA_API_KEY=owner\nCPA_MANAGEMENT_KEY=manager\nCPAMP_ADMIN_KEY=dashboard\n"
        if guest is not None:
            settings += f"CPA_GUEST_API_KEY={guest}\n"
        (self.root / ".env").write_text(settings)
        self.renderer.main()
        output = self.renderer.OUTPUT
        self.assertEqual(output.stat().st_mode & 0o777, 0o600)
        return output.read_text()

    def test_enable_rotate_and_revoke(self):
        original = self.render()
        self.assertIn('api-keys: ["owner"]\n', original)
        for guest in ("guest-first", "guest-next"):
            keys = json.dumps(["owner", guest])
            self.assertEqual(self.render(guest), original.replace('["owner"]', keys))
        # A leftover client export cannot reactivate a revoked key.
        (self.root / ".env.guest").write_text("CPA_API_KEY=guest-next\n")
        self.assertEqual(self.render(""), original)
        self.assertEqual(self.render(), original)

    def test_guest_cannot_reuse_other_keys(self):
        original = self.render("guest")
        for key in ("owner", "manager", "dashboard"):
            with self.subTest(key=key), self.assertRaises(ValueError):
                self.render(key)
            self.assertEqual(self.renderer.OUTPUT.read_text(), original)


if __name__ == "__main__":
    unittest.main()
