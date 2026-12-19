import sys
import unittest
from pathlib import Path

SCRIPTS_DIR = Path(__file__).resolve().parents[1]
if str(SCRIPTS_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPTS_DIR))

import validate_dart_modules


class DartModuleLayoutTests(unittest.TestCase):
    def test_mobile_libraries_have_valid_part_paths(self):
        root = SCRIPTS_DIR.parent / "mobile" / "lib"
        libraries = (root / "main.dart", root / "online" / "online_hub_page.dart")
        for library in libraries:
            with self.subTest(library=library):
                self.assertEqual(validate_dart_modules.validate_library(library, root), [])

    def test_split_reduced_monolith_entrypoints(self):
        root = SCRIPTS_DIR.parent / "mobile" / "lib"
        main_lines = len((root / "main.dart").read_text(encoding="utf-8").splitlines())
        online_lines = len((root / "online" / "online_hub_page.dart").read_text(encoding="utf-8").splitlines())
        self.assertLess(main_lines, 100)
        self.assertLess(online_lines, 100)


if __name__ == "__main__":
    unittest.main()
