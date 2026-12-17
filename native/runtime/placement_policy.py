from dataclasses import dataclass
from math import isfinite, remainder


def _number(value):
    if type(value) not in (int, float):
        raise ValueError("expected a real JSON number")
    try:
        value = float(value)
    except OverflowError as exc:
        raise ValueError("number out of range") from exc
    if not isfinite(value):
        raise ValueError("number must be finite")
    return value


@dataclass(frozen=True)
class Start:
    start: tuple[float, float]
    heading_deg: float
    surface_z_m: float | None = None
    height_offset_m: float = 0.0

    def __post_init__(self):
        if type(self.start) not in (list, tuple) or len(self.start) != 2:
            raise ValueError("start must contain east and north")
        object.__setattr__(self, "start", tuple(map(_number, self.start)))
        object.__setattr__(self, "heading_deg", _number(self.heading_deg) % 360.0)
        if self.surface_z_m is not None:
            object.__setattr__(self, "surface_z_m", _number(self.surface_z_m))
        object.__setattr__(self, "height_offset_m", _number(self.height_offset_m))


def _parse(row):
    if type(row) is not dict or type(row.get("start")) is not list:
        raise ValueError("expected a start dictionary with a coordinate list")
    return Start(
        row["start"],
        row.get("heading_deg"),
        row.get("surface_z_m"),
        row.get("height_offset_m", 0.0),
    )


def parse_starts(rows):
    if type(rows) is not list:
        raise ValueError("expected a list of starts")
    return tuple(_parse(row) for row in rows)


def _matches(candidate, approved, allow_offset):
    tol = 0.001
    if (candidate.surface_z_m is None) != (approved.surface_z_m is None):
        return False
    if candidate.surface_z_m is not None:
        if abs(candidate.surface_z_m - approved.surface_z_m) > tol:
            return False
    return (
        all(abs(a - b) <= tol for a, b in zip(candidate.start, approved.start))
        and abs(remainder(candidate.heading_deg - approved.heading_deg, 360.0)) <= tol
        and (allow_offset or candidate.height_offset_m == approved.height_offset_m)
    )


def allows(starts, locked, mode, request, *, altitude, pointer) -> bool:
    if type(altitude) is not bool or type(pointer) is not bool:
        return False
    if type(starts) is not tuple or any(type(s) is not Start for s in starts):
        return False
    if locked is not None and type(locked) is not Start:
        return False
    if type(mode) is not str or mode not in ("free", "presets", "locked"):
        return False
    try:
        candidate = _parse(request)
    except ValueError:
        return False
    if "placement_source" in request:
        source = request["placement_source"]
        if type(source) is not str or (source == "pointer" and not pointer):
            return False
    if mode == "free":
        return altitude or candidate.height_offset_m == 0.0
    if mode == "locked":
        return locked is not None and _matches(candidate, locked, False)
    return any(_matches(candidate, preset, altitude) for preset in starts)
