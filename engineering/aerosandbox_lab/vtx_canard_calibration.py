"""Isolated 2D section-polar calibration trial; does not import or modify VTX.
Fixture mode is invented data for testing interpolation, NOT engineering evidence.
AeroSandbox mode is an unexecuted adapter for a numerical reference, not physical validation.
"""
import argparse
import hashlib
import importlib.metadata as md
import json
from pathlib import Path
import sys
import numpy as np

SPAN, AREA = 0.58, 0.278
CHORD = AREA / SPAN
RHO, MU, SOUND = 1.225, 1.7894e-5, 340.294
V = np.array([30., 60., 90., 120.])
A = np.arange(-8., 8.01, 2.)
FIELDS = ('CL', 'CD', 'CM')
# Proposed numerical approximation gates, not physical accuracy criteria.
LIMITS = {'CL': .03, 'CD': .003, 'CM': .01}


def reference(mode, v, alpha):
    v, alpha = np.broadcast_arrays(v, alpha)
    re, mach = RHO * v * CHORD / MU, v / SOUND
    if mode == 'fixture':
        # Deliberately nonlinear, invented data; useful only for testing the workflow.
        a = np.radians(alpha)
        cl = (5.8 + .22 * np.log(re / 1e6)) * a - 4.0 * a**3
        cd = .008 * (re / 1e6)**-.16 + .015 * cl**2 + .001 * mach**2
        cm = -.015 * a + .02 * a**3
        return {'CL': cl, 'CD': cd, 'CM': cm}, None
    import aerosandbox as asb
    airfoil = asb.Airfoil('naca0009')
    result = airfoil.get_aero_from_neuralfoil(
        alpha=alpha.ravel(), Re=re.ravel(), mach=mach.ravel(),
        include_360_deg_effects=False, model_size='large')
    data = {k: np.asarray(result[k], dtype=float).reshape(v.shape) for k in FIELDS}
    conf = result.get('analysis_confidence')
    return data, None if conf is None else np.asarray(conf, dtype=float).reshape(v.shape)


def predict(v, alpha, table):
    # Reject extrapolation rather than silently clamping to an unsupported condition.
    if not (np.isfinite(v) and np.isfinite(alpha) and V[0] <= v <= V[-1] and A[0] <= alpha <= A[-1]):
        raise ValueError('Outside calibrated speed/angle domain')
    return {k: float(np.interp(v, V, [np.interp(alpha, A, row) for row in table[k]]))
            for k in FIELDS}


def package_version(name):
    try:
        return md.version(name)
    except md.PackageNotFoundError:
        return None


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--reference', choices=['fixture', 'aerosandbox'], required=True)
    p.add_argument('--out', required=True, type=Path)
    args = p.parse_args()
    if args.out.exists():
        p.error('Output exists: select a new output path (no overwrite).')
    v, a = np.meshgrid(V, A, indexing='ij')
    grid, gc = reference(args.reference, v, a)
    # Independent reference calls at speeds and angles not used to build the table.
    hv, ha = np.meshgrid([45., 75., 105.], np.arange(-7., 8., 2.), indexing='ij')
    expected, hc = reference(args.reference, hv, ha)
    predictions = [predict(x, y, grid) for x, y in zip(hv.ravel(), ha.ravel())]
    if not all(np.all(np.isfinite(x)) for x in [*grid.values(), *expected.values()]):
        raise ValueError('Nonfinite reference coefficients')
    if np.any(grid['CD'] < 0) or np.any(expected['CD'] < 0):
        raise ValueError('Negative drag coefficient in reference')
    metrics = {}
    for k in FIELDS:
        actual = np.array([x[k] for x in predictions])
        errors = actual - expected[k].ravel()
        metrics[k] = {'rmse': float(np.sqrt(np.mean(errors**2))),
                      'max_abs_error': float(np.max(np.abs(errors))),
                      'proposed_max_abs_error': LIMITS[k],
                      'within_gate': bool(np.max(np.abs(errors)) <= LIMITS[k])}
    reference_ok = all(x['within_gate'] for x in metrics.values())
    result = {
        'schema': 'vtx.component.section_polar.candidate.v1',
        'component_id': 'synthetic_canard_naca0009_rect_v1',
        'status': 'FIXTURE_ONLY' if args.reference == 'fixture' else 'SOLVER_COMPARISON_ONLY',
        'reference': args.reference,
        'source_geometry': 'https://github.com/SDarkVader/-vtx-flight-sim/blob/main/evidence/phantom/a10_handover.json',
        'source_geometry_blob_sha': 'b797feb549ef1a909afe4088e01328bb83302ccd',
        'versions': {k: package_version(k) for k in ('numpy','aerosandbox','neuralfoil')},
        'python_version': sys.version.split()[0],
        'script_sha256': hashlib.sha256(Path(__file__).read_bytes()).hexdigest(),
        'geometry': {'planform_assumption':'rectangular', 'airfoil':'NACA 0009',
                     'span_m':SPAN,'area_m2':AREA,'chord_m':CHORD},
        'scope': '2D section coefficients only; no finite-wing forces, body interference, stall, hinge loads, or dynamic validation',
        'atmosphere': {'density_kg_m3': RHO, 'dynamic_viscosity_pa_s': MU, 'speed_of_sound_mps': SOUND},
        'grid': {'airspeed_mps':V.tolist(),'alpha_deg':A.tolist(),'interpolation':'bilinear; reject extrapolation',
                 'coefficients':{k:x.tolist() for k,x in grid.items()},
                 'analysis_confidence': None if gc is None else gc.tolist()},
        'holdout': {'count':int(hv.size), 'airspeed_mps':hv.ravel().tolist(), 'alpha_deg':ha.ravel().tolist(),
                    'reference_coefficients':{k:x.ravel().tolist() for k,x in expected.items()},
                    'predicted_coefficients':{k:[r[k] for r in predictions] for k in FIELDS},
                    'analysis_confidence':None if hc is None else hc.ravel().tolist(),
                    'metrics':metrics,'numerical_gate_pass':reference_ok},
        'promotion_allowed':False,
    }
    # Preserve evidence even on numerical-gate failure; never promote automatically.
    args.out.parent.mkdir(parents=True, exist_ok=True)
    with args.out.open('x',encoding='utf-8') as f:
        json.dump(result,f,indent=2,allow_nan=False)
    print(json.dumps({'status':result['status'],'grid_points':int(v.size),'holdout_points':int(hv.size),
                      'metrics':metrics,'numerical_gate_pass':reference_ok},indent=2))
    return 0 if reference_ok else 2


if __name__ == '__main__':
    raise SystemExit(main())
