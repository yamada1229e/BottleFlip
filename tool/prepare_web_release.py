"""Replace Flutter's truncated precache hashes with full SHA-256 digests."""

from hashlib import file_digest
import json
from pathlib import Path
import re


def prepare(root: Path) -> int:
    manifest_path = root / "precache_manifest.json"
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

    if not {"index.html", "flutter_bootstrap.js"} <= seen:
        raise ValueError("Precache manifest is missing required assets")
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
    build = (Path(__file__).resolve().parents[1] / "build" / "web").resolve()
    print(f"Verified {prepare(build)} offline assets with full SHA-256 digests")
