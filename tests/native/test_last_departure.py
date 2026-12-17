import sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[2]/"native"/"runtime"))
import pytest
import last_departure as store


def test_roundtrip(tmp_path):
    args = (tmp_path, "harpie", "../v", "abc")
    assert store.read(*args) is None
    p = store.save(*args, [1, 2], -10, 3)
    assert store.read(*args) == p == {"start": [1., 2.], "heading_deg": 350., "surface_z_m": 3.}
    assert store.read(*args[:-1], "other") is None
    store.save(*args, [4, 5], 720, 6)
    path, = tmp_path.iterdir()
    path.write_bytes(path.read_bytes().replace(b"4.0", b"9.0"))
    assert store.read(*args) is None


@pytest.mark.parametrize("bad", [True, "1", None, float("nan"), float("inf"), 10**400])
def test_invalid(tmp_path, bad):
    with pytest.raises(ValueError):
        store.save(tmp_path, "harpie", "v", "abc", [bad, 0], 0, 0)
    assert not list(tmp_path.iterdir())

@pytest.mark.parametrize("changes", [
    {"supported": 1}, {"damaged": 0}, {"velocity": [0, 0, 0.51]},
    {"velocity": [0, 0]}, {"velocity": (0, 0, 0)},
    {"velocity": [True, 0, 0]}, {"attitude": [13, 0]},
    {"attitude": [0, -13]}, {"attitude": [0, float("nan")]},
    {"heading": float("inf")}, {"surface_z": False}, {"xy": [0, True]},
])
def test_rejection_preserves_old_pose(tmp_path, monkeypatch, changes):
    pose = tmp_path / "pose"
    pose.write_text("old")
    monkeypatch.setattr(store, "save", lambda *args: pose.write_text("new"))
    state = dict(xy=[1, 2], heading=90, surface_z=3, velocity=[0, 0, 0],
                 attitude=[0, 0], supported=True, damaged=False)
    state.update(changes)
    assert store.remember(tmp_path, "VTX", "R10", "a" * 64, **state) is None
    assert pose.read_text() == "old"
