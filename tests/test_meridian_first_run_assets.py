"""Exercise both halves of a fresh Meridian world without exporting a game."""
from pathlib import Path
import runpy
import shutil

import pytest


ROOT = Path(__file__).resolve().parents[1]
BUILD = runpy.run_path(str(ROOT / "native/build_windows.py"))
verify = BUILD["require_meridian_world"]


def test_current_meridian_world():
    verify(ROOT, ROOT / "native")


@pytest.mark.parametrize("missing", [
    "assets/vtx_cargo_finish/C05.glb",
    "assets/vtx_ovb/manifest.json",
    "native/world/freight01/surfaces.bin",
    "native/runtime/ovb_sites.json",
    "native/export_presets.cfg",
])
def test_missing_first_run_asset_blocks_staging(tmp_path, missing):
    for directory in ("assets/vtx_cargo_finish", "assets/vtx_ovb"):
        shutil.copytree(ROOT / directory, tmp_path / directory)
    for name in (*BUILD["MERIDIAN_WORLD_DATA"], "export_presets.cfg", "world/ovb_finish.gd"):
        dest = tmp_path / "native" / name
        dest.parent.mkdir(parents=True, exist_ok=True)
        if dest != tmp_path / missing:
            shutil.copyfile(ROOT / "native" / name, dest)
    path = tmp_path / missing
    if missing.endswith(".cfg"):
        path.write_text('include_filter="runtime/scenarios.json"', encoding="utf-8")
    elif missing.startswith("assets/"):
        path.write_bytes(b"truncated")
    with pytest.raises(ValueError, match="Meridian"):
        verify(tmp_path, tmp_path / "native")
