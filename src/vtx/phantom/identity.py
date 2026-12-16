"""Aircraft identity: pins a canonical variant's physics configuration to its visual asset.

inputs/aircraft_identity.json lists, per pinned variant, the configuration hash, the parameter-file hash
(line endings normalised) and the visual asset with its hash. verify() compares a built aircraft against the pin."""
from __future__ import annotations
import hashlib, json, os, re, subprocess
from functools import lru_cache
from pathlib import Path
from .params import ROOT
from .flight_revisions import flight_revision, registry
from ..public_assets import public_directory

IDENTITY_FILE = ROOT / 'inputs/aircraft_identity.json'


def text_sha256(path):
    """SHA-256 of a text file with CRLF folded to LF (the same value on Windows and Linux checkouts)."""
    return hashlib.sha256(Path(path).read_bytes().replace(b'\r\n', b'\n')).hexdigest()


@lru_cache(maxsize=16)
def _asset_sha256(path, mtime, size):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def asset_sha256(uri):
    path = public_directory(ROOT) / str(uri).lstrip('/')
    if not path.is_file():
        return None
    st = path.stat()
    return _asset_sha256(str(path), st.st_mtime_ns, st.st_size)


def _packaged_commit(root):
    """Read provenance only from this bundle. The unsigned manifest checks consistency only."""
    marker = root / 'BUILD_COMMIT'
    manifest = root.parent / 'BUILD_MANIFEST.json'
    if any(p.is_symlink() or not p.is_file() for p in (marker, manifest)):
        return None
    with marker.open('rb') as stream:
        raw = stream.read(43)
    if not re.fullmatch(rb'[0-9a-f]{40}\r?\n', raw):
        return None
    size = manifest.stat().st_size
    if size > 8 * 1024 * 1024:
        return None
    with manifest.open('rb') as stream:
        data = stream.read(size + 1)
    if len(data) != size:
        return None
    build = json.loads(data)
    commit = raw[:40].decode('ascii')
    if (isinstance(build, dict) and build.get('physics_source') == commit
            and build.get('source_git_commit', commit) == commit
            and isinstance(build.get('files'), dict)
            and build['files'].get('game/BUILD_COMMIT') == hashlib.sha256(raw).hexdigest()):
        return commit
    return None


def source_commit(root):
    """Never launch Git in a bundle or attribute a loose copy to a parent repository."""
    try:
        if root.name.lower() == 'game' and ((root / 'launch_backend.py').exists()
                or (root / 'BUILD_COMMIT').exists() or (root.parent / 'BUILD_MANIFEST.json').exists()):
            return _packaged_commit(root)
        if not (root / '.git').exists():  # A linked worktree uses a file here.
            return None
        env = {k: v for k, v in os.environ.items() if not k.upper().startswith('GIT_')}
        out = subprocess.run(['git', '-C', str(root), 'rev-parse', 'HEAD'],
                             capture_output=True, text=True, timeout=5, env=env)
        commit = out.stdout.strip()
        if out.returncode == 0 and re.fullmatch(r'[0-9a-f]{40}', commit):
            return commit
    except (OSError, ValueError, RecursionError, subprocess.SubprocessError):
        pass
    return None


@lru_cache(maxsize=1)
def git_commit():
    return source_commit(ROOT)


def pins():
    return {k: v for k, v in json.loads(IDENTITY_FILE.read_text(encoding='utf-8')).items() if not k.startswith('_')}


def verify(aircraft, experimental=False, runtime_source_sha256=None):
    """Compare a built Phantom against its pin. Returns the effective identity and every mismatch found."""
    P = aircraft.P; prov = aircraft.provenance
    asset = prov.get('render_asset')
    effective = dict(variant=aircraft.variant, revision=prov.get('revision'), config_sha256=P.config_sha256,
                     parameter_file_sha256=P.file_sha256, model_xml_sha256=prov.get('model_xml_sha256'),
                     render_asset=asset, render_asset_sha256=asset_sha256(asset), git_commit=git_commit())
    revision = flight_revision(aircraft.variant)
    pin = revision or pins().get(aircraft.variant)
    if pin is None:
        return dict(effective, pinned=False, verified=None, experimental=bool(experimental), mismatches=[],
                    status='not pinned (historical or reference variant)')
    mismatches = [dict(field=k, expected=pin[k], loaded=effective.get(k))
                  for k in ('config_sha256', 'parameter_file_sha256', 'render_asset', 'render_asset_sha256')
                  if effective.get(k) != pin[k]]
    if revision:
        schematic = revision.get('suspension_schematic')
        if schematic:
            declared = prov.get('flight_revision', {}).get('suspension_schematic') or {}
            loaded_schematic = dict(declared, sha256=asset_sha256(declared.get('asset')))
            effective['suspension_schematic'] = loaded_schematic
            if (declared != schematic or schematic.get('schema') != 1 or not schematic.get('sha256') or
                    loaded_schematic['sha256'] != schematic['sha256']):
                mismatches.append(dict(field='suspension_schematic', expected=schematic,
                                       loaded=loaded_schematic))
        expected_runtime = registry()['integrated_runtime_sha256']
        effective['runtime_source_sha256'] = runtime_source_sha256
        if runtime_source_sha256 != expected_runtime:
            mismatches.append(dict(field='runtime_source_sha256', expected=expected_runtime,
                                   loaded=runtime_source_sha256))
        for relative, expected in registry()['text_dependencies_sha256_lf'].items():
            path = ROOT / relative
            loaded = text_sha256(path) if path.is_file() else None
            if loaded != expected:
                mismatches.append(dict(field=relative, expected=expected, loaded=loaded))
    if experimental:   # a declared experiment changes the configuration on purpose; it is labelled, never passed off as canonical
        mismatches = [m for m in mismatches if m['field'] != 'config_sha256']
    ok = not mismatches
    status = ('verified integrated test candidate; promotion pending' if ok and not experimental and revision else
              'verified' if ok and not experimental else 'experimental configuration (declared overrides)' if ok
              else 'MISMATCH: ' + '; '.join(f"{m['field']} expected {m['expected']} loaded {m['loaded']}" for m in mismatches))
    return dict(effective, name=pin.get('name'), pinned=True, verified=ok and not experimental, experimental=bool(experimental),
                mismatches=mismatches, status=status)
