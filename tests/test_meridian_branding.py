"""Protect the VTX window, shell and setup branding without starting the game."""
from pathlib import Path
from struct import unpack_from


ROOT = Path(__file__).resolve().parents[1]
NATIVE = ROOT / "native"


def test_meridian_windows_icons():
    project = (NATIVE / "project.godot").read_text("utf-8")
    preset = (NATIVE / "export_presets.cfg").read_text("utf-8")
    script = (ROOT / "packaging/windows/RoadNative.nsi").read_text("utf-8")
    assert 'config/icon="res://ui/vtx_loading_boot.png"' in project
    assert (NATIVE / "ui/vtx_loading_boot.png").is_file()
    assert "application/modify_resources=true" in preset
    assert 'application/icon="res://ui/vtx_meridian.ico"' in preset
    assert r'!define MUI_ICON "${__FILEDIR__}\..\..\native\ui\vtx_meridian.ico"' in script
    assert r'!define MUI_UNICON "${MUI_ICON}"' in script

    # The launcher owns the session flags. Its icon comes from the packaged EXE.
    links = [line.strip() for line in script.splitlines()
             if line.strip().startswith("CreateShortcut") and "${LAUNCHER}" in line]
    assert len(links) == 2
    for folder in (r"$SMPROGRAMS\VTX", "$DESKTOP"):
        assert fr'CreateShortcut "{folder}\${{SHORTCUT}}" "$INSTDIR\${{LAUNCHER}}" "" "$INSTDIR\${{APP}}" 0' in links

    data = (NATIVE / "ui/vtx_meridian.ico").read_bytes()
    assert unpack_from("<HHH", data) == (0, 1, 6)
    sizes = set()
    for i in range(6):
        w, h, depth, length, start = unpack_from("<BB4xHII", data, 6 + 16 * i)
        assert w == h and depth == 32 and 0 < length <= len(data) - start
        assert data[start:start + 8] == b"\x89PNG\r\n\x1a\n"
        assert unpack_from(">II", data, start + 16) == (w or 256, h or 256)
        sizes.add(w or 256)
    assert sizes == {16, 32, 48, 64, 128, 256}
