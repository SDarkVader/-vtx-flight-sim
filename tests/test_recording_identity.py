"""Metadata provenance must not launch Git in an installed bundle or a loose source copy."""
import hashlib
import json
import subprocess

import pytest

from vtx.phantom import identity

COMMIT = "12ab" * 10


def bundle(tmp_path, monkeypatch, newline=b"\r\n"):
    def unexpected(*args, **kwargs):
        pytest.fail("Git must not run outside a development checkout")

    monkeypatch.setattr(subprocess, "run", unexpected)
    (tmp_path / ".git").mkdir()
    game = tmp_path / "game"
    game.mkdir()
    (game / "launch_backend.py").touch()
    raw = COMMIT.encode("ascii") + newline
    (game / "BUILD_COMMIT").write_bytes(raw)
    contents = dict(physics_source=COMMIT, source_git_commit=COMMIT,
                    files={"game/BUILD_COMMIT": hashlib.sha256(raw).hexdigest()})
    (tmp_path / "BUILD_MANIFEST.json").write_text(json.dumps(contents))
    return game


@pytest.mark.parametrize("newline", [b"\r\n", b"\n"])
def test_own_manifest_and_stamp_without_git(tmp_path, monkeypatch, newline):
    root = bundle(tmp_path, monkeypatch, newline)
    assert identity.source_commit(root) == COMMIT
    # A valid-looking replacement still has to match the manifest's raw byte hash.
    (root / "BUILD_COMMIT").write_bytes(COMMIT.encode() + (b"\n" if newline == b"\r\n" else b"\r\n"))
    assert identity.source_commit(root) is None


@pytest.mark.parametrize("case", ["missing", "malformed", "shape", "files", "revision", "physics", "stamp"])
def test_invalid_packaged_metadata_cannot_fall_back_to_git(tmp_path, monkeypatch, case):
    root = bundle(tmp_path, monkeypatch)
    (root / ".git").mkdir()
    manifest = tmp_path / "BUILD_MANIFEST.json"
    obj = json.loads(manifest.read_bytes())
    if case == "missing":
        manifest.unlink()
    elif case == "malformed":
        manifest.write_bytes(b"{")
    elif case == "shape":
        manifest.write_bytes(b"[]")
    elif case == "stamp":
        (root / "BUILD_COMMIT").write_bytes(b"z" * 40 + b"\n")
    else:
        key = {"files": "files", "revision": "source_git_commit", "physics": "physics_source"}[case]
        obj[key] = "f" * 40
        manifest.write_text(json.dumps(obj))
    assert identity.source_commit(root) is None


def test_development_checkout_only(tmp_path, monkeypatch):
    git_calls = []

    def checkout(args, **kwargs):
        assert "GIT_DIR" not in kwargs["env"]
        git_calls.append(args)
        return subprocess.CompletedProcess(args, 0, COMMIT + "\n")

    monkeypatch.setattr(subprocess, "run", checkout)
    monkeypatch.setenv("GIT_DIR", str(tmp_path / ".git"))
    (tmp_path / ".git").mkdir()
    root = tmp_path / "worktree"
    root.mkdir()
    assert identity.source_commit(root) is None
    assert not git_calls
    (root / ".git").write_text("gitdir: ../.git/worktrees/test")
    assert identity.source_commit(root) == COMMIT
    assert git_calls == [["git", "-C", str(root), "rev-parse", "HEAD"]]
