"""Replace Flutter's truncated precache hashes with full SHA-256 digests."""

import argparse
from hashlib import file_digest, sha256
import json
from pathlib import Path
import re
from shutil import copyfile

TOOLS = Path(__file__).resolve().parent
POLICY = TOOLS / "web_response_headers.json"
LEGACY_SW = "flutter_service_worker.js"
BRIDGE = TOOLS / "retire_flutter_service_worker.js"
SDK_FILES = {
    ".last_build_id",
    "flutter.js.map",
    "canvaskit/canvaskit.js.symbols",
    "canvaskit/chromium/canvaskit.js.symbols",
    "canvaskit/skwasm.js.symbols",
    "canvaskit/skwasm_heavy.js.symbols",
    "canvaskit/webparagraph/canvaskit.js.symbols",
    "canvaskit/wimp.js.symbols",
    LEGACY_SW,
}


def unlisted_files(root: Path, names: set[str]) -> set[str]:
    files = set()
    for entry in root.rglob("*"):
        if entry.is_symlink() or entry.is_junction():
            raise ValueError("Link not permitted in Web artifact")
        if entry.is_file():
            files.add(entry.relative_to(root).as_posix())
    return files - names - {"precache_manifest.json"}


def policy_digest() -> str:
    policy = json.loads(POLICY.read_bytes())
    canonical = json.dumps(policy, sort_keys=True, separators=(",", ":")).encode()
    return sha256(canonical).hexdigest()


def promote(root: Path, dest: Path) -> int:
    """Copy only verified entries to a new distribution directory."""
    root = root.resolve(strict=True)
    dest = dest.resolve()
    if dest == root or dest.is_relative_to(root):
        raise ValueError("Use a separate output directory")
    count = prepare(root, output=dest)
    prepare(dest, check_only=True)
    return count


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


def prepare(root: Path, *, check_only: bool = False, output: Path | None = None) -> int:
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
    lower_names = set()
    total = 0
    for entry in entries:
        url = entry["url"]
        if (
            not re.fullmatch(r"[a-zA-Z0-9_./-]+", url)
            or any(part in ("", ".", "..") for part in url.split("/"))
            or url.lower() in lower_names
            or url == manifest_path.name
        ):
            raise ValueError("Unexpected precache URL")
        seen.add(url)
        lower_names.add(url.lower())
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
        "index.html", "flutter_bootstrap.js", "startup.js", "pwa-controls.js", "bottleflip-worker.js",
        "bottle-detector.js", "bottle-inference-worker.js", "bottle-inference-frame.html",
        "vision/vision_bundle.mjs", "vision/efficientdet_lite0.tflite",
        "vision/wasm/vision_wasm_internal.js", "vision/wasm/vision_wasm_internal.wasm",
        "canvaskit/canvaskit.wasm", "canvaskit/canvaskit.js",
        "canvaskit/chromium/canvaskit.wasm", "canvaskit/chromium/canvaskit.js",
    }
    if not required <= seen:
        raise ValueError("Precache manifest is missing required assets")
    verify_bootstrap((root / "flutter_bootstrap.js").read_text(encoding="utf-8"), seen)
    policy_hash = policy_digest()
    extras = unlisted_files(root, seen)
    if check_only:
        if extras:
            raise ValueError("Unexpected publish files: " + ", ".join(sorted(extras)))
        if version != 2 or manifest.get("policy") != policy_hash or LEGACY_SW not in seen:
            raise ValueError("Missing release hashes or header policy")
        if (root / LEGACY_SW).read_bytes() != BRIDGE.read_bytes():
            raise ValueError("Invalid legacy Service Worker bridge")
        return len(entries)

    if output is None:
        raise ValueError("Use --publish-dir to create an allowlisted release directory")
    if extras - SDK_FILES:
        raise ValueError("Unexpected build files: " + ", ".join(sorted(extras - SDK_FILES)))
    if LEGACY_SW in seen:
        raise ValueError("Use a fresh Flutter build as input")
    bridge = BRIDGE.read_bytes()
    entries.append({"url": LEGACY_SW, "size": len(bridge), "hash": sha256(bridge).hexdigest()})
    if len(entries) > 512 or total + len(bridge) > 128 * 1024**2:
        raise ValueError("Offline assets exceed the cache budget")
    manifest["policy"] = policy_hash
    manifest["version"] = 2
    encoded = (json.dumps(manifest, indent=2, ensure_ascii=True) + "\n").encode("utf-8")
    if len(encoded) > 256 * 1024:
        raise ValueError("Precache manifest exceeds its byte budget")
    output.mkdir(parents=True, exist_ok=False)
    for name in sorted(seen):
        destination = output / name
        destination.parent.mkdir(parents=True, exist_ok=True)
        copyfile(root / name, destination)
    (output / LEGACY_SW).write_bytes(bridge)
    (output / manifest_path.name).write_bytes(encoded)
    return len(entries)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("build", type=Path, nargs="?", default=Path(__file__).resolve().parents[1] / "build" / "web")
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--check", action="store_true", help="Verify a prepared release without writing files")
    mode.add_argument("--publish-dir", type=Path, help="Create a new directory containing only publishable files")
    options = parser.parse_args()
    count = prepare(options.build, check_only=True) if options.check else promote(options.build, options.publish_dir)
    print(f"Verified {count} offline assets with full SHA-256 digests")
