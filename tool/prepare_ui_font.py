"""Build the small UI font with the font-subset executable shipped in Flutter.

The original, OFL-licensed full font stays available for user-provided text.
Run from the repository root after adding localized interface strings.
"""
from pathlib import Path
import subprocess
import sys

root = Path(__file__).resolve().parents[1]
source = root / "assets/fonts/NotoSansCJKjp-Regular.otf"
target = root / "assets/fonts/BottleFlipUI.otf"
characters = set(range(32, 127))
for start, end in [(0xA0, 0x180), (0x2000, 0x2070), (0x3000, 0x3100), (0xFF01, 0xFFA0)]:
    characters.update(range(start, end))
for file in (root / "lib").rglob("*.dart"):
    characters.update(ord(c) for c in file.read_text(encoding="utf-8") if ord(c) > 126)
characters.update(map(ord, "月火水木金土日年月週時分秒午前後令和平成昭和"))
points = " ".join(f"optional:0x{n:x}" for n in sorted(characters))
subprocess.run([sys.argv[1], target, source], input=points, text=True, check=True,
               stdout=subprocess.DEVNULL)
print(f"{target.name}: {target.stat().st_size:,} bytes, {len(characters)} requested code points")
