"""One restart point per Meridian aircraft. No trajectory, pilot state or solver data."""
from __future__ import annotations

import hashlib
import json
import math
import os
import stat
from contextlib import contextmanager
from pathlib import Path
import tempfile
import time

VARIANTS = {"phantom-a10d", "r6"}
WORLD = "vaderland-33-meridian"
LIMIT = 1024


def encode(value):
    return json.dumps(value, allow_nan=False, separators=(",", ":"), sort_keys=True).encode()


def digest(point):
    return hashlib.sha256(encode(point)).hexdigest() if point else None


def redirected(info):
    return stat.S_ISLNK(info.st_mode) or bool(getattr(info, 'st_file_attributes', 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT)


@contextmanager
def _writer(directory):
    """Serialise the compare-and-replace only. A dead writer releases the OS lock."""
    if os.name == 'nt':
        fd = os.open(directory / '.writing', os.O_CREAT | os.O_EXCL | os.O_RDWR | os.O_TEMPORARY)
    else:
        import fcntl
        fd = os.open(directory, os.O_RDONLY | os.O_DIRECTORY)
    try:
        if os.name != 'nt':
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        yield
    finally:
        os.close(fd)


class Positions:
    """Only attached by the native Meridian launcher. Never scan previous flights."""
    def __init__(self, directory):
        self.directory = Path(directory)
        self._cached = None
        self.warning = None

    def key(self, lab):
        p = lab.aircraft
        variant = getattr(p, 'variant', None) if getattr(p, 'is_phantom', False) else getattr(p, 'airframe_variant', None)
        if variant in VARIANTS and lab.world.environment_key == WORLD:
            return (variant, lab._displayed_world_sha256, int(lab.world.seed))

    def get(self, lab, *, refresh=False):
        key = self.key(lab)
        if not key:
            self.warning = None
            return None
        now = time.monotonic()
        if not refresh and self._cached and self._cached[0] == key and now < self._cached[1]:
            return self._cached[2]
        self.warning = None
        try:
            point = self._read(key, lab.world.half)
        except (OSError, ValueError, OverflowError, RecursionError):
            self.warning = 'Saved position unavailable. Check the file and survey before saving.'
            point = None
        self._cached = key, now + 1., point
        return point

    def _read(self, key, half):
        path = self.directory / (key[0] + '.json')
        try:
            if redirected(self.directory.lstat()):
                raise ValueError('Redirected positions directory')
            info = path.lstat()
        except FileNotFoundError:
            return None
        if redirected(info) or not stat.S_ISREG(info.st_mode) or info.st_nlink != 1:
            raise ValueError('Unexpected position file')
        with path.open('rb') as f:
            data = f.read(LIMIT + 1)
        if len(data) > LIMIT:
            raise ValueError('Position record exceeds limit')
        record = json.loads(data)
        if type(record) is not dict or set(record) != {'position', 'sha256'}:
            raise ValueError('Invalid position record')
        point = record['position']
        if type(point) is not dict or record['sha256'] != digest(point):
            raise ValueError('Position checksum mismatch')
        self._validate(point, key, half)
        return point

    @staticmethod
    def _validate(point, key, half):
        if set(point) != {'schema','variant','world','world_sha256','seed','xy_m','heading_deg','configuration'}:
            raise ValueError('Invalid position fields')
        if (point['schema'] != 'meridian-position-v1' or point['world'] != WORLD or type(point['seed']) is not int
                or (point['variant'], point['world_sha256'], point['seed']) != key):
            raise ValueError('Different aircraft or survey')
        xy, h = point['xy_m'], point['heading_deg']
        if (type(xy) is not list or len(xy) != 2
                or not all(type(v) in (int,float) and math.isfinite(v) for v in (*xy,h))
                or max(map(abs,xy)) > half - 8 or not 0 <= h < 360):
            raise ValueError('Invalid position or bearing')
        if point['configuration'] not in (('road','vtol') if key[0] != 'r6' else ('',)):
            raise ValueError('Invalid launch configuration')

    def selection_lock(self):
        """Serialize the final bookmark check and inspection commit with put()."""
        if redirected(self.directory.lstat()):
            raise OSError('Redirected positions directory')
        return _writer(self.directory)

    def put(self, lab, xy, heading, configuration, *, expected):
        key = self.key(lab)
        if not key:
            raise ValueError('Wrong aircraft or world for a position save')
        point = dict(schema='meridian-position-v1', variant=key[0], world=WORLD, world_sha256=key[1],
                     seed=key[2], xy_m=list(xy), heading_deg=heading % 360., configuration=configuration)
        self._validate(point, key, lab.world.half)
        checksum = digest(point)
        data = encode(dict(position=point, sha256=checksum))
        if len(data) > LIMIT:
            raise ValueError('Position record exceeds limit')
        self.directory.mkdir(parents=True, exist_ok=True)
        if redirected(self.directory.lstat()):
            raise ValueError('Redirected positions directory')
        path = self.directory / (key[0] + '.json')
        if checksum == expected:
            # Repeated departures often yield the same point. Verify the on-disk
            # record under the writer lock before skipping the durable replacement.
            with _writer(self.directory):
                if digest(self._read(key, lab.world.half)) != expected:
                    raise ValueError('Another session changed the saved position')
            self._cached = None
            self.warning = None
            return point
        stream = tempfile.NamedTemporaryFile(dir=self.directory, delete=False, suffix='.tmp')
        temporary = Path(stream.name)
        try:
            with stream:
                stream.write(data)
                stream.flush()
                os.fsync(stream.fileno())
            with _writer(self.directory):
                if digest(self._read(key, lab.world.half)) != expected:
                    raise ValueError('Another session changed the saved position')
                os.replace(temporary, path)
        finally:
            temporary.unlink(missing_ok=True)
        self._cached = None
        self.warning = None
        return point


class PositionRun:
    """At most one settled sample in RAM. Airborne and crashed poses are never spawn points."""
    def __init__(self, request, lab, selected=None):
        self.request = request
        self.expected = selected or digest(lab.positions.get(lab, refresh=True))
        # Only the initial joint positions are needed to repeat the native
        # footprint check with the launch stance on a disposable data object.
        self.joints = lab.aircraft.data.qpos[7:].copy()
        self.settled = None

    def remember(self, p):
        x, y = map(float, p.data.qpos[:2])
        if getattr(p, 'is_phantom', False):
            heading = 90. - math.degrees(p.attitude()['yaw_left'])
        else:
            # R6 nose points along local -Y. Use the same compass convention as r6_placement.
            R = p.data.xmat[p.bids['airframe']].reshape(3,3)
            heading = math.degrees(math.atan2(-R[0,1], -R[1,1]))
        if all(map(math.isfinite, (x,y,heading))):
            self.settled = ([x,y], heading % 360.)

    def save(self, lab, valid):
        p = lab.aircraft
        previous = self.settled
        # Capture at the end event itself, including the ticks after the last sensor update.
        if not p.crashed and math.hypot(*p.data.qvel[:3]) < .15:
            if getattr(p, 'is_phantom', False):
                from .phantom.live import gear_weight_fraction, LANDED_GEAR_LOAD_FRACTION
                if (p.support_count() >= 3 and p.R()[2,2] > .98
                        and gear_weight_fraction(p) >= LANDED_GEAR_LOAD_FRACTION):
                    self.remember(p)
            elif (p.data.xmat[p.bids['airframe']][8] > .98 and
                  sum(p.joint(f'gear{i}_stroke')[0] > .002 for i in range(1,7)) >= 3):
                self.remember(p)
        request = self.request
        xy = request['departure']
        heading = getattr(lab.aircraft, 'departure_heading_deg', None)
        if heading is None:
            heading = request.get('departure_heading_deg', 180. if request['airframe_variant']=='r6' else 90.)
        checked = set()
        # A free placement can be suspended over a roof, or underwater.
        # Never convert an unlanded departure into a ground bookmark.
        free = bool(request.get("placement_id"))
        for candidate in (self.settled, previous, None if free else (xy, heading)):
            if candidate is None:
                continue
            key = (tuple(candidate[0]), candidate[1])
            if key in checked:
                continue
            checked.add(key)
            if valid(*candidate):
                xy, heading = candidate
                self.settled = candidate
                break
        else:
            if free:
                return None
            raise ValueError('No supported restart point, including departure')
        config = getattr(lab.aircraft, 'start_configuration', '') if request['airframe_variant'] != 'r6' else ''
        return lab.positions.put(lab, xy, heading, config, expected=self.expected)
