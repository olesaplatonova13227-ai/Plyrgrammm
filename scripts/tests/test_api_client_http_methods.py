"""Static regression checks for the Flutter API client's HTTP method dispatch."""
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[2]
API_DART = ROOT / "mobile/lib/online/modules/api.dart"


class ApiClientHttpMethodTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.source = API_DART.read_text(encoding="utf-8")

    def test_dispatch_supports_every_method_used_by_client(self):
        used_methods = set(re.findall(r"method:\s*['\"]([A-Z]+)['\"]", "\n".join(
            path.read_text(encoding="utf-8")
            for path in (ROOT / "mobile/lib").rglob("*.dart")
        )))
        dispatched_methods = set(re.findall(r"case\s+['\"]([A-Z]+)['\"]\s*:", self.source))
        self.assertTrue(used_methods, "No explicit HTTP methods found in Flutter sources")
        self.assertTrue(
            used_methods <= dispatched_methods,
            f"API client does not dispatch methods: {sorted(used_methods - dispatched_methods)}",
        )

    def test_put_sticker_preferences_is_sent_as_put(self):
        self.assertRegex(self.source, r"request\('/stickers/preferences',\s*method:\s*'PUT'")
        self.assertRegex(self.source, r"case\s+'PUT'\s*:\s*response\s*=\s*await\s+http\.put\(")

    def test_unknown_method_does_not_silently_fall_back_to_get(self):
        self.assertIn("throw ArgumentError.value(method, 'method', 'Unsupported HTTP method');", self.source)


if __name__ == "__main__":
    unittest.main()
