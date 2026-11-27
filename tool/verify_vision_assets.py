"""Verify the pinned and unmodified browser inference files."""
from hashlib import file_digest
from pathlib import Path
import sys

EXPECTED = {
    "LICENSE-mediapipe.txt": "8707eef0533987efc5b155d64761eeb6e20793f50b9bd1a68dad1cf4719d0ed8",
    "efficientdet_lite0.tflite": "0720bf247bd76e6594ea28fa9c6f7c5242be774818997dbbeffc4da460c723bb",
    "vision_bundle.mjs": "de83c48ff329717a27aeb528d5ef5f47f077c628a5302dc483aca5b513e7464b",
    "wasm/vision_wasm_internal.js": "6f6b86509cf9e163ea1cfec7edc8cf53732699c04781e4c21c557c1ba402310e",
    "wasm/vision_wasm_internal.wasm": "cb3ec20026a9aecc2a81a93c25630ceb5389297ddb7a5f0bd61dd09cde606b9b",
}


def verify(directory: Path) -> None:
    for name, expected in EXPECTED.items():
        with (directory / "vision" / name).open("rb") as source:
            digest = file_digest(source, "sha256").hexdigest()
        if digest != expected:
            raise ValueError(f"Incorrect SHA-256 for vision/{name}")


if __name__ == "__main__":
    default = Path(__file__).resolve().parents[1] / "web"
    verify(Path(sys.argv[1]) if len(sys.argv) > 1 else default)
    print(f"Verified {len(EXPECTED)} pinned inference files")
