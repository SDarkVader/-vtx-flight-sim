"""Immutable model copies for compact retries and a non-destructive recording budget."""
from __future__ import annotations

import asyncio
import gzip
import hashlib
import os
from pathlib import Path
import re
import shutil
import zlib

MIB = 1024 * 1024
# The full R07 collision survey compiles to a 17,072,665 byte A10-D XML.
# Bound both archive formats at the same uncompressed length.
MAX_MODEL = 24 * MIB
SESSION = re.compile(r"[0-9a-f]{32}")


def _inflate(path: Path) -> bytes:
    if path.is_symlink() or path.resolve(strict=True) != path.absolute():
        raise ValueError("Redirected model file")
    try:
        with gzip.open(path, "rb") as stream:
            raw = stream.read(MAX_MODEL + 1)
    except (EOFError, zlib.error, gzip.BadGzipFile) as exc:
        raise ValueError("Damaged model archive") from exc
    if len(raw) > MAX_MODEL:
        raise ValueError("Invalid recorded model size")
    return raw


def read_model(run: Path) -> bytes:
    plain, packed = run / "model.xml", run / "model.xml.gz"
    if os.path.lexists(packed):
        if os.path.lexists(plain):
            raise ValueError("Ambiguous model archive")
        return _inflate(packed)
    with plain.open("rb") as stream:
        raw = stream.read(MAX_MODEL + 1)
    if len(raw) > MAX_MODEL:
        raise ValueError("Invalid recorded model size")
    return raw


def save_model(run: Path, xml: bytes, sha: str) -> None:
    """Link only new immutable, identical XML in the same private session.

    Each retry has a self-contained file for portable recovery. An unsupported
    filesystem gets a compressed copy. A prior flight is never opened for write.
    """
    if len(xml) > MAX_MODEL:
        raise ValueError(f"Compiled model exceeds the {MAX_MODEL} byte recording limit")
    if hashlib.sha256(xml).hexdigest() != sha:
        raise ValueError("Compiled model differs from the selected physics identity")
    cache = run.parents[1] / "models"
    cache.mkdir(exist_ok=True)
    if cache.resolve(strict=True) != cache.absolute():
        raise ValueError("Redirected model store")
    source = cache / (sha + ".xml.gz")
    if not os.path.lexists(source):
        with source.open("xb") as file:
            file.write(gzip.compress(xml, compresslevel=2, mtime=0))
            file.flush()
            os.fsync(file.fileno())
    target = run / "model.xml.gz"
    # A partial cache file after a power loss must never invalidate another
    # run. Keep it untouched and write an independent copy on mismatch.
    try:
        identical = _inflate(source) == xml
    except (OSError, ValueError):
        identical = False
    if identical:
        try:
            os.link(source, target)
            return
        except OSError:
            pass
    with target.open("xb") as file:
        file.write(gzip.compress(xml, compresslevel=2, mtime=0))


def _bytes(root: Path) -> int:
    total = 0
    seen = set()
    for path, dirs, files in os.walk(root, followlinks=False):
        dirs[:] = [name for name in dirs if not getattr(os.path, 'isjunction', os.path.islink)(os.path.join(path, name))]
        for name in files:
            try:
                item = os.stat(os.path.join(path, name), follow_symlinks=False)
            except FileNotFoundError:
                continue  # atomic checkpoint was replaced while enumerating
            key = (item.st_dev, item.st_ino)
            if item.st_nlink == 1 or key not in seen:
                total += item.st_size
                if item.st_nlink > 1:
                    seen.add(key)
    return total


def measure(session: Path, prior=None):
    """Metadata only. Closed profiles are counted once per launch."""
    if prior is None:
        prior = sum(_bytes(other) for other in session.parent.iterdir()
                    if SESSION.fullmatch(other.name) and other != session and other.is_dir()
                    and other.resolve() == other.absolute())
    budget = int(os.environ.get("VTX_PLAYER_BUDGET_MIB", "4096")) * MIB
    if budget < 128:
        raise ValueError("VTX_PLAYER_BUDGET_MIB must be at least 128")
    free = shutil.disk_usage(session).free
    used = prior + _bytes(session)
    headroom = min(budget - used, free - 2 * 1024 * MIB)
    blocked = headroom < 64 * MIB
    warning = ""
    if blocked:
        warning = "Recording reserve reached. Free space or raise the recording budget."
    elif headroom < min(512 * MIB, budget // 4):
        warning = f"Recording space low · {headroom//MIB} MiB remaining"
    return prior, dict(used=used, budget=budget, free=free, blocked=blocked, warning=warning)


async def watch(lab, session, ready):
    """No history scans on the 400 Hz thread. Leave room for a final save."""
    prior = None
    while True:
        try:
            prior, status = await asyncio.to_thread(measure, session, prior)
        except (OSError, ValueError) as exc:
            status = dict(blocked=True, warning="Cannot verify recording space. " + str(exc))
        lab.recording_space = status
        ready.set()
        if status["blocked"] and lab.active and not lab.paused and getattr(lab, "position_run", None) is None:
            lab.paused = True
            lab.clock_epoch += 1
            try:
                lab.checkpoint(force=True)
            except (OSError, ValueError) as exc:
                lab.error = "Recording stopped. Last committed save retained. " + str(exc)
        await asyncio.sleep(15 if status["warning"] else 30)


def packed_values(values):
    """Lossless, bounded encoding for the large surveyed geom transforms."""
    import base64
    import numpy as np
    if not np.isfinite(values).all():
        raise ValueError("Nonfinite derived solver state")
    raw = values.astype("<f8", copy=False).tobytes()
    return {"zlib_float64le": base64.b64encode(zlib.compress(raw, 1)).decode("ascii")}


def unpack_values(stored, target):
    import base64
    import numpy as np
    encoded = stored.get("zlib_float64le")
    if not isinstance(encoded, str) or len(encoded) > 2 * target.nbytes + 128:
        raise ValueError("Invalid compressed checkpoint size")
    decoder = zlib.decompressobj()
    try:
        data = decoder.decompress(base64.b64decode(encoded, validate=True), target.nbytes + 1)
    except zlib.error as exc:
        raise ValueError("Corrupt compressed checkpoint") from exc
    if len(data) != target.nbytes or not decoder.eof or decoder.unused_data:
        raise ValueError("Invalid compressed checkpoint geometry")
    return np.frombuffer(data, dtype="<f8").reshape(target.shape)


def _fixed_hash(values):
    return hashlib.sha256(values.astype("<f8", copy=False).tobytes()).hexdigest()


def pack_geometry(values, model):
    """Keep all moving rows, including mocap. Verify world-body rows bit for bit."""
    dynamic = model.geom_bodyid != 0
    return dict(packed_values(values[dynamic]), fixed_sha256=_fixed_hash(values[~dynamic]))


def unpack_geometry(stored, target, model):
    """Called after mj_forward has recreated fixed poses from the verified model."""
    if "fixed_sha256" not in stored:
        return unpack_values(stored, target)
    dynamic = model.geom_bodyid != 0
    if _fixed_hash(target[~dynamic]) != stored["fixed_sha256"]:
        raise ValueError("Fixed checkpoint geometry changed")
    result = target.copy()
    result[dynamic] = unpack_values(stored, target[dynamic])
    return result
