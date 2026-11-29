"""Regression for dangling, content-hashed Flutter bootstrap references."""
import json
from hashlib import sha256
from pathlib import Path
import tempfile
import unittest

from tool.prepare_web_release import promote, prepare, verify_bootstrap, LEGACY_SW, BRIDGE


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

    def test_promotion_drops_toolchain_metadata_and_rejects_unexpected_files(self):
        # Keep transient files within the repo's ignored test directory.
        workspace = Path(".dart_tool")
        workspace.mkdir(exist_ok=True)
        with tempfile.TemporaryDirectory(dir=workspace) as directory:
            base = Path(directory)
            raw = base / "build"
            raw.mkdir()
            assets = self.assets | {
                "index.html", "flutter_bootstrap.js", "startup.js", "pwa-controls.js",
                "bottleflip-worker.js", "bottle-detector.js", "bottle-inference-worker.js",
                "bottle-inference-frame.html", "vision/vision_bundle.mjs",
                "vision/efficientdet_lite0.tflite", "vision/wasm/vision_wasm_internal.js",
                "vision/wasm/vision_wasm_internal.wasm", "canvaskit/canvaskit.wasm",
                "canvaskit/canvaskit.js", "canvaskit/chromium/canvaskit.wasm",
                "canvaskit/chromium/canvaskit.js",
            }
            entries = []
            for asset in assets:
                path = raw / asset
                path.parent.mkdir(parents=True, exist_ok=True)
                content = (
                    ("_flutter.buildConfig = " + json.dumps(self.config)).encode()
                    if asset == "flutter_bootstrap.js" else b"fixture"
                )
                path.write_bytes(content)
                entries.append({"url": asset, "size": len(content), "hash": sha256(content).hexdigest()[:8]})
            (raw / "precache_manifest.json").write_text(json.dumps({"version": 1, "entries": entries}))
            (raw / "flutter.js.map").write_bytes(b"toolchain-only")
            (raw / LEGACY_SW).write_bytes(b"fixture")
            unrelated = raw / "external-note.txt"
            unrelated.write_text("dummy")
            with self.assertRaisesRegex(ValueError, "Unexpected build files"):
                promote(raw, base / "rejected")
            unrelated.unlink()
            dest = base / "publish"
            self.assertEqual(promote(raw, dest), len(assets) + 1)
            self.assertFalse((dest / "flutter.js.map").exists())
            self.assertEqual((dest / LEGACY_SW).read_bytes(), BRIDGE.read_bytes())
            (dest / "stray.txt").write_text("dummy")
            with self.assertRaisesRegex(ValueError, "Unexpected publish files"):
                prepare(dest, check_only=True)

    def test_missing_font_manifest(self):
        self.assets.remove("assets/FontManifest.abc12345.json")
        with self.assertRaisesRegex(ValueError, "FontManifest"):
            self.verify()
