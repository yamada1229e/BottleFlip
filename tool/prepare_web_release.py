"""Replace Flutter's truncated precache hashes with full SHA-256 digests."""

import argparse
from hashlib import file_digest
import json
from pathlib import Path
import re


def verify_bootstrap(script: str, assets: set[str]) -> None:
    """Detect stale entrypoint and asset references after incremental builds."""
    match = re.search(r"(?m)^\s*_flutter\.buildConfig\s*=\s*", script)
    if match is None:
        raise ValueError("Flutter bootstrap build config is missing")
    config, _ = json.JSONDecoder().raw_decode(script, match.end())

    def require(path: object, prefix: str = "") -> None:
        if not isinstance(path, str) or prefix + path not in assets:
            raise ValueError(
                f"Flutter bootstrap references a missing asset: {path!r}. "
                "Build to a fresh output directory."
            )

    # Flutter appends an empty fallback descriptor; it has no file paths.
    builds = [build for build in config.get("builds", []) if build != {}]
    if not builds:
        raise ValueError("Flutter bootstrap has no build entrypoint")
    entrypoints = {
        "dart2js": ("mainJsPath",),
        "dart2wasm": ("mainWasmPath", "jsSupportRuntimePath"),
    }
    for build in builds:
        keys = entrypoints.get(build.get("compileTarget"))
        if keys is None:
            raise ValueError("Unsupported Flutter compiler target")
        for key in keys:
            require(build.get(key))
    for key in ("assetManifest", "fontManifest"):
        require(config.get(key), "assets/")
    for name in config.get("extraAssets", {}).values():
        require(name, "assets/")


def prepare(root: Path, *, check_only: bool = False) -> int:
    root = root.resolve(strict=True)
    manifest_path = root / "precache_manifest.json"
    if manifest_path.stat().st_size > 256 * 1024:
        raise ValueError("Precache manifest exceeds its byte budget")
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    version = manifest["version"]
    entries = manifest["entries"]
    if version not in (1, 2) or not 0 < len(entries) <= 512:
        raise ValueError("Unsupported precache manifest")

    seen = set()
    total = 0
    for entry in entries:
        url = entry["url"]
        if (
            not re.fullmatch(r"[a-zA-Z0-9_./-]+", url)
            or any(part in ("", ".", "..") for part in url.split("/"))
            or url in seen
            or url == manifest_path.name
        ):
            raise ValueError("Unexpected precache URL")
        seen.add(url)
        asset = (root / url).resolve(strict=True)
        if not asset.is_relative_to(root) or not asset.is_file():
            raise ValueError(f"Precache file outside build: {url}")
        size = entry["size"]
        if type(size) is not int or size != asset.stat().st_size or size > 32 * 1024**2:
            raise ValueError(f"Precache size mismatch: {url}")
        total += size
        if total > 128 * 1024**2:
            raise ValueError("Offline assets exceed the cache budget")
        with asset.open("rb") as source:
            digest = file_digest(source, "sha256").hexdigest()
        expected = digest if version == 2 else digest[:8]
        if entry["hash"] != expected:
            raise ValueError(f"Precache digest mismatch: {url}")
        entry["hash"] = digest

    required = {
        "index.html", "flutter_bootstrap.js", "pwa-controls.js", "bottleflip-worker.js",
        "bottle-detector.js", "bottle-inference-worker.js", "bottle-inference-frame.html",
        "vision/vision_bundle.mjs", "vision/efficientdet_lite0.tflite",
        "vision/wasm/vision_wasm_internal.js", "vision/wasm/vision_wasm_internal.wasm",
        "canvaskit/canvaskit.wasm", "canvaskit/canvaskit.js",
        "canvaskit/chromium/canvaskit.wasm", "canvaskit/chromium/canvaskit.js",
    }
    if not required <= seen:
        raise ValueError("Precache manifest is missing required assets")
    verify_bootstrap((root / "flutter_bootstrap.js").read_text(encoding="utf-8"), seen)
    if check_only:
        if version != 2:
            raise ValueError("Prepare full SHA-256 before checking the release")
        return len(entries)

    manifest["version"] = 2
    encoded = (json.dumps(manifest, indent=2, ensure_ascii=True) + "\n").encode("utf-8")
    if len(encoded) > 256 * 1024:
        raise ValueError("Precache manifest exceeds its byte budget")
    temporary = manifest_path.with_suffix(".json.tmp")
    with temporary.open("xb") as output:
        output.write(encoded)
    temporary.replace(manifest_path)
    return len(entries)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("build", type=Path, nargs="?", default=Path(__file__).resolve().parents[1] / "build" / "web")
    parser.add_argument("--check", action="store_true", help="Verify a prepared release without writing files")
    options = parser.parse_args()
    print(f"Verified {prepare(options.build, check_only=options.check)} offline assets with full SHA-256 digests")
