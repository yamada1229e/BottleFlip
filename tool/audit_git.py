"""Scan Git objects or the staged bytes. Keep matched values out of output."""

import argparse
from pathlib import Path
import re
import subprocess

ROOT = Path(__file__).resolve().parents[1]
PATTERNS = {
    "private-key": rb"-----BEGIN (?:[A-Z0-9 ]+ )?PRIVATE KEY(?: BLOCK)?-----",
    "provider-token": rb"(?:gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}|AIza[\w-]{35}|(?:AKIA|ASIA)[A-Z0-9]{16}|xox[baprs]-[A-Za-z0-9-]{10,}|sk-(?:proj-)?[A-Za-z0-9_-]{32,}|glpat-[A-Za-z0-9_-]{20,})",
    "credential-literal": rb"""(?i)(?:api[_-]?key|passwd|password|access[_-]?token|client[_-]?secret|secret[_-]?key)\s*[:=]\s*['"][A-Za-z0-9+/=_-]{16,}['"]""",
    "url-credential": rb"https?://[^/\s:@]{1,80}:[^/\s@]{4,100}@",
}
PATTERNS = {key: re.compile(pattern) for key, pattern in PATTERNS.items()}
PRIVATE_PATH = re.compile(
    r"(?:^|/)(?:\.env(?:\..*)?|\.secrets/.*|local-(?:evaluation|profiles)/.*|"
    r"id_(?:rsa|ed25519)|\.netrc|credentials\.json|service-account[^/]*\.json|"
    r"key\.properties|data\.json|bottleflip\.json(?:\..*)?|"
    r"bottleflip-(?:backup|feedback).*\.json|bottleflip-recovery\.[^/]+|"
    r"[^/]+\.(?:key|pem|p8|p12|pfx|jks|keystore|mobileprovision|provisionprofile|"
    r"hprof|mp4|mov|webm))$",
    re.IGNORECASE,
)


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT)


def path_flags(path):
    return ["sensitive-filename"] if PRIVATE_PATH.search(path) else []


def content_flags(content):
    return [key for key, pattern in PATTERNS.items() if pattern.search(content)]


def staged(hits):
    names = git("diff", "--cached", "--name-only", "--diff-filter=ACMR", "-z").split(b"\0")
    paths = [name.decode("utf-8", "replace") for name in names if name]
    for path in paths:
        for flag in path_flags(path) + content_flags(git("show", ":" + path)):
            hits.add((path, flag))
    return len(paths)


def history(hits):
    # rev-list associates one path with a reused blob. Check every tree's paths
    # so a sensitive name at another historical location is still detected.
    for commit in git("rev-list", "--all").splitlines():
        for raw in filter(None, git("ls-tree", "-r", "--name-only", "-z", commit.decode()).split(b"\0")):
            path = raw.decode("utf-8", "replace")
            for flag in path_flags(path):
                hits.add((path, flag))
    rows = git("rev-list", "--objects", "--all").splitlines()
    with subprocess.Popen(["git", "cat-file", "--batch"], cwd=ROOT,
                          stdin=subprocess.PIPE, stdout=subprocess.PIPE) as process:
        for row in rows:
            oid, _, name = row.partition(b" ")
            label = name.decode("utf-8", "replace") or oid[:10].decode("ascii")
            process.stdin.write(oid + b"\n")
            process.stdin.flush()
            metadata = process.stdout.readline().split()
            content = process.stdout.read(int(metadata[2]))
            if process.stdout.read(1) != b"\n":
                raise RuntimeError("Incomplete git object")
            if metadata[1] in (b"blob", b"commit", b"tag"):
                for flag in content_flags(content):
                    hits.add((label, flag))
        process.stdin.close()
    return len(rows)


def worktree(hits):
    names = git("ls-files", "--cached", "--others", "--exclude-standard", "-z")
    count = 0
    for raw in filter(None, names.split(b"\0")):
        name = raw.decode("utf-8", "replace")
        for flag in path_flags(name):
            hits.add((name, flag))
        file = (ROOT / name).resolve()
        if not file.is_relative_to(ROOT) or not file.is_file():
            continue
        count += 1
        for flag in content_flags(file.read_bytes()):
            hits.add((name, flag))
    return count


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--index", action="store_true", help="Inspect staged bytes and names")
    args = parser.parse_args()
    hits = set()
    if args.index:
        scanned = f"Staged files {staged(hits)}"
    else:
        scanned = f"Git objects {history(hits)}, working files {worktree(hits)}"
    print(f"{scanned}, flags {len(hits)}")
    for name, kind in sorted(hits):
        print(f"{kind}: {name!r}")
    return bool(hits)


if __name__ == "__main__":
    raise SystemExit(main())
