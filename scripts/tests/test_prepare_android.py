import json
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

# Make direct pytest/unittest discovery work from repository root as well as CI.
SCRIPTS_DIR = Path(__file__).resolve().parents[1]
if str(SCRIPTS_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPTS_DIR))

import prepare_android


class PrepareAndroidTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.mobile = self.root / "mobile"
        self.android = self.mobile / "android"
        (self.android / "app/src/main").mkdir(parents=True)
        (self.android / "app").mkdir(exist_ok=True)
        (self.mobile / "android_launcher/mipmap-mdpi").mkdir(parents=True)
        (self.mobile / "android_launcher/mipmap-hdpi").mkdir(parents=True)
        (self.android / "app/src/main/AndroidManifest.xml").write_text(
            '<manifest xmlns:android="http://schemas.android.com/apk/res/android">\n'
            '    <application android:label="flutter_name">\n'
            '    </application>\n</manifest>\n', encoding="utf-8"
        )
        (self.android / "app/build.gradle.kts").write_text(
            'plugins { id("com.android.application") }\n'
            'android { defaultConfig { applicationId = "com.plyrgram.plyrgram"; minSdk = flutter.minSdkVersion } }\n',
            encoding="utf-8",
        )
        (self.android / "settings.gradle.kts").write_text('plugins { }\n', encoding="utf-8")
        for density in ("mipmap-mdpi", "mipmap-hdpi"):
            (self.mobile / "android_launcher" / density / "ic_launcher.png").write_bytes(b"png-test")
        self.patchers = (
            patch.object(prepare_android, "MOBILE", self.mobile),
            patch.object(prepare_android, "ANDROID", self.android),
        )
        for item in self.patchers:
            item.start()

    def tearDown(self):
        for item in reversed(self.patchers):
            item.stop()
        self.temp.cleanup()

    def test_prepares_manifest_gradle_and_icons_without_firebase(self):
        prepare_android.main()
        manifest = (self.android / "app/src/main/AndroidManifest.xml").read_text()
        self.assertIn("android.permission.INTERNET", manifest)
        self.assertIn("android.permission.RECORD_AUDIO", manifest)
        self.assertNotIn("android.permission.CAMERA", manifest)
        self.assertNotIn("android.permission.MODIFY_AUDIO_SETTINGS", manifest)
        self.assertIn("android.permission.POST_NOTIFICATIONS", manifest)
        self.assertIn('android:label="PlyrGram"', manifest)
        gradle = (self.android / "app/build.gradle.kts").read_text()
        self.assertIn("minSdk = 23", gradle)
        self.assertTrue((self.android / "app/src/main/res/mipmap-mdpi/ic_launcher.png").is_file())

    def test_firebase_plugin_is_added_when_package_matches(self):
        config = {
            "client": [{"client_info": {"android_client_info": {
                "package_name": "com.plyrgram.plyrgram"
            }}}]
        }
        (self.android / "app/google-services.json").write_text(json.dumps(config))
        prepare_android.configure_firebase_if_present()
        settings = (self.android / "settings.gradle.kts").read_text()
        app = (self.android / "app/build.gradle.kts").read_text()
        self.assertIn('id("com.google.gms.google-services") version "4.4.2" apply false', settings)
        self.assertIn('id("com.google.gms.google-services")', app)

    def test_firebase_package_mismatch_fails_clearly(self):
        config = {
            "client": [{"client_info": {"android_client_info": {
                "package_name": "com.wrong.app"
            }}}]
        }
        (self.android / "app/google-services.json").write_text(json.dumps(config))
        with self.assertRaisesRegex(SystemExit, "Firebase package mismatch"):
            prepare_android.configure_firebase_if_present()


if __name__ == "__main__":
    unittest.main()
