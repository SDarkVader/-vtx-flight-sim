import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "native" / "runtime"))
from placement_policy import parse_starts, allows

A = {"start": [10, 20], "heading_deg": 0, "surface_z_m": 5, "height_offset_m": 2}
B = {"start": [30, 40], "heading_deg": 90}
STARTS = parse_starts([A, B])


def ok(mode, req, altitude=False, pointer=False, locked=STARTS[0]):
    return allows(STARTS, locked, mode, req, altitude=altitude, pointer=pointer)


def test_parse_immutable_no_aliasing():
    row = dict(B, start=[30, 40], extra="ignored")
    starts = parse_starts([row])
    assert isinstance(starts, tuple) and starts == (STARTS[1],)
    assert row == dict(B, extra="ignored")
    row["start"][0] = 99
    assert starts == (STARTS[1],)
    with pytest.raises((AttributeError, TypeError)):
        starts[0].heading_deg = 42


@pytest.mark.parametrize("bad", [True, "1", float("nan"), float("inf"), -float("inf"), 10**400])
@pytest.mark.parametrize("key", ["start", "heading_deg", "surface_z_m", "height_offset_m"])
def test_strict_finite(key, bad):
    req = {**A, key: [bad, 20] if key == "start" else bad}
    with pytest.raises(ValueError):
        parse_starts([req])
    assert not ok("free", req, altitude=True)


@pytest.mark.parametrize("mode", ["presets", "locked"])
def test_matching(mode):
    assert ok(mode, A)
    assert ok(mode, dict(A, heading_deg=359.9995))
    for change in ({"start": [10.01, 20]}, {"start": [10, 20.01]},
                   {"heading_deg": .01}, {"surface_z_m": 5.01}, {"surface_z_m": None}):
        assert not ok(mode, dict(A, **change, token=0, id=0), altitude=True)
    assert ok(mode, B) == (mode == "presets")
    assert not ok("presets", dict(B, surface_z_m=0))
    assert not ok("locked", A, locked=None)


@pytest.mark.parametrize("mode", ["free", "presets", "locked"])
def test_pointer_and_offsets(mode):
    req = dict(A, placement_source="pointer")
    assert not ok(mode, req, altitude=True)
    assert ok(mode, req, altitude=True, pointer=True)
    changed = dict(A, height_offset_m=3)
    assert not ok(mode, changed)
    assert ok(mode, changed, altitude=True) == (mode != "locked")


def test_free():
    req = {"start": [-7, 8], "heading_deg": 123}
    assert ok("free", req)
    assert not ok("presets", req)
    assert not ok("free", A)
    assert ok("free", A, altitude=True)
