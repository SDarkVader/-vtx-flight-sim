"""Read-only R10 checks. Run from repository root. Never refresh pins in a test."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess

REV = "cfe0e638ea1061179af47428c00b310a1662404a"
MANIFEST = "5da97342a4d058cee2788432137c6480d190bb0469c42b28c4f1922b9781577e"


def digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def installed(root):
    raw = (root / "BUILD_MANIFEST.json").read_bytes()
    if hashlib.sha256(raw).hexdigest() != MANIFEST:
        raise SystemExit("Unexpected R10 manifest")
    data = json.loads(raw)
    if data["physics_source"] != REV or len(data["files"]) != 7165:
        raise SystemExit("Wrong build or incomplete file list")
    for name, expected in data["files"].items():
        if digest(root / name) != expected:
            raise SystemExit(f"Changed installed file {name}")
    print("Verified 7165 R10 files")


def checkout(commit):
    subprocess.run(["git", "diff", "--exit-code", "--name-status", commit, "--"], check=True)
    extra = subprocess.check_output(["git", "ls-files", "--others", "--exclude-standard",
                                     "--", "native", "src", "inputs", "packaging", "tools"])
    if extra:
        raise SystemExit("Unexpected runtime files\n" + extra.decode(errors="replace"))
    print("Checkout matches", commit)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--installed", type=Path)
    parser.add_argument("--checkout")
    args = parser.parse_args()
    if args.installed:
        installed(args.installed)
    if args.checkout or not args.installed:
        checkout(args.checkout or "HEAD")

