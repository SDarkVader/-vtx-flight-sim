"""Phantom parameter loader: base + variant overlay, provenance labels, manifest coverage."""
from __future__ import annotations
import copy, hashlib, json
from pathlib import Path
from .flight_revisions import flight_revision, registry

ROOT = Path(__file__).resolve().parents[3]
PARAMETER_FILE = ROOT / 'inputs/phantom_parameters_v1.json'
TEST_VARIANT_FILE = ROOT / 'inputs/phantom_test_variants_v1.json'
MANIFEST_FILE = ROOT / 'inputs/phantom_simulation_manifest_v0.json'
A10B_CHARACTERISTICS_FILE = ROOT / 'evidence/phantom/a10b_characteristics.json'
LABELS = {'MEASURED-K', 'DERIVED', 'SYNTHETIC_UNVALIDATED', 'MANUFACTURER', 'REGULATORY_REFERENCE'}
PARAMETER_FILE_VARIANTS = ('phantom-a10b', 'phantom-a10c', 'phantom', 'phantom-fx', 'phantom-a9', 'phantom-fx-a9')
DEFAULT_VARIANT = 'phantom-a10b'
CASSETTE_REVISIONS = ('A9', 'A10')


OVERLAY_DIR = ROOT / 'inputs/phantom_overlays'
_A10B_CHARACTERISTICS_CACHE = None


def load_a10b_characteristics():
    global _A10B_CHARACTERISTICS_CACHE
    if _A10B_CHARACTERISTICS_CACHE is None and A10B_CHARACTERISTICS_FILE.exists():
        _A10B_CHARACTERISTICS_CACHE = json.loads(A10B_CHARACTERISTICS_FILE.read_text(encoding='utf-8'))
    return copy.deepcopy(_A10B_CHARACTERISTICS_CACHE) if _A10B_CHARACTERISTICS_CACHE else {}


class PhantomConfigError(ValueError):
    pass


def load_test_variants(path=None):
    """Test aircraft of inputs/phantom_test_variants_v1.json and the file's hash (LF), or ({}, None) without the file.

    The file is kept apart from the pinned parameter file. A test aircraft inherits a parameter-file variant and adds
    only named overlays, so it is 'parent + overlays' and listing it changes no existing variant."""
    path = Path(path) if path is not None else TEST_VARIANT_FILE
    if not path.is_file():
        return {}, None
    data = path.read_bytes()
    value = json.loads(data.decode('utf-8'))
    if value.get('schema') != 1:
        raise PhantomConfigError(f'{path.name}: unsupported schema {value.get("schema")!r}')
    out = {}
    for name, entry in value.get('variants', {}).items():
        if name in PARAMETER_FILE_VARIANTS or name in registry()['revisions']:
            raise PhantomConfigError(f'test aircraft {name!r} reuses the name of an existing variant')
        if entry.get('inherits') not in PARAMETER_FILE_VARIANTS:
            raise PhantomConfigError(f'test aircraft {name!r} must inherit a parameter-file variant')
        if 'overlay' in entry:
            raise PhantomConfigError(f'test aircraft {name!r}: only named overlay_files are allowed')
        for overlay in entry.get('overlay_files', []):
            if not (OVERLAY_DIR / f'{overlay}.json').is_file():
                raise PhantomConfigError(f'test aircraft {name!r}: unknown overlay {overlay!r}')
        out[name] = entry
    return out, hashlib.sha256(data.replace(b'\r\n', b'\n')).hexdigest()


TEST_VARIANTS, TEST_VARIANT_FILE_SHA256 = load_test_variants()
VARIANTS = PARAMETER_FILE_VARIANTS + tuple(registry()['revisions']) + tuple(TEST_VARIANTS)


def _strip(d):
    return {k: (_strip(v) if isinstance(v, dict) else v) for k, v in d.items() if not k.startswith('_')}


def _merge(a, b):
    for k, v in b.items():
        if isinstance(v, dict) and isinstance(a.get(k), dict) and 'v' not in v:
            _merge(a[k], v)
        else:
            a[k] = copy.deepcopy(v)
    return a


def _check_labels(node, path=''):
    if isinstance(node, dict):
        if 'v' in node and 'l' in node:
            if node['l'] not in LABELS:
                raise PhantomConfigError(f'{path}: label {node["l"]!r} not allowed')
            if 'u' not in node or 's' not in node:
                raise PhantomConfigError(f'{path}: number needs unit and source')
            return 1
        return sum(_check_labels(v, f'{path}.{k}' if path else k) for k, v in node.items())
    return 0


class Params:
    def __init__(self, variant='phantom', overrides=None, path=PARAMETER_FILE):
        if variant not in VARIANTS:
            raise PhantomConfigError(f'unknown Phantom variant {variant!r}')
        raw = json.loads(Path(path).read_text(encoding='utf-8'))
        # line endings folded to LF so a Windows (CRLF) checkout reports the same parameter-file identity as Linux
        self.file_sha256 = hashlib.sha256(Path(path).read_bytes().replace(b'\r\n', b'\n')).hexdigest()
        self.requested_variant = variant
        revision = flight_revision(variant)
        self.variant = revision['base_variant'] if revision else variant
        variants = raw['variants']
        self.test_variant_file_sha256 = None
        if self.variant in TEST_VARIANTS:   # a test aircraft: its parameter-file parent plus named overlays
            if self.variant in variants:
                raise PhantomConfigError(f'test aircraft {self.variant!r} reuses the name of a parameter-file variant')
            variants = {**variants, self.variant: TEST_VARIANTS[self.variant]}
            self.test_variant_file_sha256 = TEST_VARIANT_FILE_SHA256
        chain, v = [], self.variant
        while v:   # a variant may inherit another (e.g. phantom-fx-a9 = phantom-fx + A9 cassette)
            chain.insert(0, variants[v]); v = variants[v].get('inherits')
        self.tree = copy.deepcopy(raw['base'])
        for entry in chain:
            for name in entry.get('overlay_files', []):      # opt-in overlays named by a variant (inputs/phantom_overlays)
                _merge(self.tree, _strip(json.loads((OVERLAY_DIR / f'{name}.json').read_text(encoding='utf-8'))))
            _merge(self.tree, entry.get('overlay', {}))
        if overrides:
            _merge(self.tree, overrides)
        self.n_numbers = _check_labels(self.tree)
        self.variant_info = {k: v for k, v in variants[self.variant].items() if k != 'overlay'}
        self.manifest_map = raw['manifest_map']
        self.revision_log = raw['revision_log']
        self.config_sha256 = hashlib.sha256(json.dumps(self.tree, sort_keys=True).encode()).hexdigest()
        rev = self.cassette_revision = self.tree['geometry_sources']['wing_cassette_revision']
        if rev not in CASSETTE_REVISIONS:
            raise PhantomConfigError(f'unknown wing cassette revision {rev!r}')
        files = self.tree['geometry_sources']['revisions'][rev]
        h = ROOT / files['handover']
        if not h.exists():
            raise PhantomConfigError(f'wing cassette revision {rev}: missing {h.relative_to(ROOT)}')
        self.handover = json.loads(h.read_text())
        slide = next(j for j in self.handover['joints'] if j['name'] == f'{rev}_JOINT_WING_R_SLIDE')
        self.wing_stroke_m = -float(slide['range_m'][0])   # stowed slide position is -stroke
        self.geometry = json.loads((ROOT / self.tree['geometry_sources']['measured']).read_text())
        self.manifest_coverage()

    def node(self, key):
        n = self.tree
        for part in key.split('.'):
            n = n[part]
        return n

    def __getitem__(self, key):
        n = self.node(key)
        return n['v'] if isinstance(n, dict) and 'v' in n else n

    def get(self, key, default=None):
        """Value of an optional parameter (e.g. one supplied only by an overlay); default when absent."""
        try:
            return self[key]
        except (KeyError, TypeError):
            return default

    def label(self, key):
        return self.node(key)['l']

    def manifest_coverage(self):
        manifest = json.loads(MANIFEST_FILE.read_text())
        missing = []
        def walk(d, p=''):
            if isinstance(d, dict):
                for k, v in d.items():
                    walk(v, f'{p}.{k}' if p else k)
            elif isinstance(d, list):
                if d and isinstance(d[0], dict):
                    for it in d:
                        walk(it, p + '[]')
                elif any(x is None for x in d):
                    check(p)
            elif d is None:
                check(p)
        def check(p):
            m = self.manifest_map.get(p)
            if not m:
                missing.append(p); return
            if 'param' in m:
                try:
                    self.node(m['param'])
                except KeyError:
                    missing.append(p)
        # A recursive closure keeps its own cell alive and retains the full
        # geometry through check -> self until the next cyclic collection.
        try:
            walk(manifest)
        finally:
            del walk
        if missing:
            raise PhantomConfigError('manifest fields without a selected value: ' + ', '.join(sorted(set(missing))))
        return True

    def snapshot(self):
        return dict(variant=self.requested_variant, parameter_file_sha256=self.file_sha256, config_sha256=self.config_sha256,
                    variant_info=self.variant_info, revision_log=self.revision_log, parameters=self.tree,
                    **({'parameter_variant':self.variant} if self.requested_variant != self.variant else {}),
                    **({'test_variant_file_sha256':self.test_variant_file_sha256} if self.test_variant_file_sha256 else {}),
                    **({'characteristics': load_a10b_characteristics()} if self.variant == 'phantom-a10b' else {}))
