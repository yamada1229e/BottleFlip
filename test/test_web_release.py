"""Regression for dangling, content-hashed Flutter bootstrap references."""
import json
import unittest

from tool.prepare_web_release import verify_bootstrap


class BootstrapTests(unittest.TestCase):
    def setUp(self):
        self.config = {
            "builds": [{"compileTarget": "dart2js", "mainJsPath": "main.dart.12345678.js"}, {}],
            "assetManifest": "AssetManifest.bin.abcd1234.json",
            "fontManifest": "FontManifest.abc12345.json",
            "extraAssets": {"NOTICES": "NOTICES.12abcd34"},
        }
        self.assets = {
            "main.dart.12345678.js",
            "assets/AssetManifest.bin.abcd1234.json",
            "assets/FontManifest.abc12345.json",
            "assets/NOTICES.12abcd34",
        }

    def verify(self):
        verify_bootstrap("_flutter.buildConfig = " + json.dumps(self.config) + ";\n", self.assets)

    def test_consistent_build(self):
        self.verify()

    def test_stale_entrypoint(self):
        self.config["builds"][0]["mainJsPath"] = "main.dart.87654321.js"
        with self.assertRaisesRegex(ValueError, "Build to a fresh output directory"):
            self.verify()

    def test_missing_font_manifest(self):
        self.assets.remove("assets/FontManifest.abc12345.json")
        with self.assertRaisesRegex(ValueError, "FontManifest"):
            self.verify()
