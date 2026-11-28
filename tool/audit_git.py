"""Scan reachable Git objects and the worktree. Never print matched values."""
from pathlib import Path
import re
import subprocess
import sys

root = Path(__file__).resolve().parents[1]
patterns = {
    "private-key": rb"-----BEGIN (?:[A-Z0-9 ]+ )?PRIVATE KEY-----",
    "provider-token": rb"(?:gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}|AIza[\w-]{35}|AKIA[A-Z0-9]{16}|xox[baprs]-[A-Za-z0-9-]{20,})",
    "credential-literal": rb"""(?i)(?:api[_-]?key|passwd|password|access[_-]?token|client[_-]?secret|secret[_-]?key)\s*[:=]\s*['"][A-Za-z0-9+/=_-]{16,}['"]""",
    "url-credential": rb"https?://[^/\s:@]{1,80}:[^/\s@]{4,100}@",
}
patterns = {key: re.compile(pattern) for key, pattern in patterns.items()}
private_path = re.compile(r"(?:^|/)(?:\.env(?:\..*)?|id_(?:rsa|ed25519)|credentials\.json|local-evaluation/.*|bottleflip-(?:backup|feedback|video)-.+|[^/]+\.(?:p12|pfx|jks|keystore|mp4|mov|webm))$", re.I)
hits = set()


def inspect(label, content):
    for key, pattern in patterns.items():
        if pattern.search(content):
            hits.add((label, key))


def git(*args):
    return subprocess.check_output(["git", *args], cwd=root)


# Dedup identical objects across branches and tags. Inspect commit messages too.
objects = git("rev-list", "--objects", "--all").splitlines()
with subprocess.Popen(["git", "cat-file", "--batch"], cwd=root,
                      stdin=subprocess.PIPE, stdout=subprocess.PIPE) as process:
    for row in objects:
        oid, _, name = row.partition(b" ")
        label = name.decode("utf-8", "replace") or oid[:10].decode("ascii")
        process.stdin.write(oid + b"\n")
        process.stdin.flush()
        metadata = process.stdout.readline().split()
        content = process.stdout.read(int(metadata[2]))
        if process.stdout.read(1) != b"\n":
            raise RuntimeError("Incomplete git object")
        if metadata[1] in (b"blob", b"commit", b"tag"):
            inspect(label, content)
        if name and private_path.search(label):
            hits.add((label, "sensitive-filename"))
    process.stdin.close()

files = git("ls-files", "--cached", "--others", "--exclude-standard", "-z").split(b"\0")
count = 0
for item in filter(None, files):
    name = item.decode("utf-8")
    file = (root / name).resolve()
    if not file.is_relative_to(root) or not file.is_file():
        continue
    count += 1
    if private_path.search(name):
        hits.add((name, "sensitive-filename"))
    inspect(name, file.read_bytes())

print(f"Git objects {len(objects)}, working files {count}, flags {len(hits)}")
for name, kind in sorted(hits):
    print(f"{kind}: {name}")
sys.exit(bool(hits))
