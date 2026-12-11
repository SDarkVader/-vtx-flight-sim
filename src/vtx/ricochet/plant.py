"""Authoritative MuJoCo rigid-body plant for Ricochet RC-01 coupled to HybridWaterField.

MuJoCo remains the sole 400 Hz rigid-body integrator (`DT = 0.0025 s`). The
hybrid open-water + shallow-water solver and 3D watertight mesh hydrodynamics
compute separated buoyancy, resistance, dynamic lift/planing, added mass,
damping, and wave excitation forces and apply them physically via
`d.xfrc_applied` on the main hull and instrumented sponson bodies.
"""

from __future__ import annotations

import copy
from dataclasses import replace as dc_replace
import hashlib
import math
import xml.etree.ElementTree as ET
from typing import Any

import mujoco as mj
import numpy as np
from scipy.spatial.transform import Rotation

from vtx.ricochet.concept_a_builder import (
    AILERON_AXIS_PORT,
    AILERON_AXIS_STBD,
    AILERON_HINGE_PORT_VTX,
    AILERON_HINGE_STBD_VTX,
    ELEVATOR_AXIS,
    ELEVATOR_HINGE_VTX,
    FAN_CENTER_PORT_VTX,
    REVERSE_BUCKET_AXIS,
    REVERSE_BUCKET_HINGE_PORT_VTX,
    REVERSE_BUCKET_HINGE_STBD_VTX,
    RUDDER_AXIS,
    RUDDER_HINGE_VTX,
)
from vtx.ricochet.hull_geometry import (
    SPONSON_PORT_MOUNT_VTX_M,
    SPONSON_RADII_M,
    SPONSON_STBD_MOUNT_VTX_M,
    HullVariantBundle,
    HullGeometryRegistry,
)
from vtx.ricochet.mass_register import (
    DEFAULT_REGISTER_VERSION,
    LEGACY_REGISTER_VERSION,
    MassPropertiesRegister,
    PropulsionInstallation,
    normalize_load_case,
    normalize_register_version,
)
from vtx.ricochet.spec_math import canopy_and_craft_cd0, compute_structural_loads_snapshot
from vtx.water.datum import (
    G_SI,
    RHO_AIR_ISA,
    HydroCalibrationProfile,
    WaterEnvironmentConfig,
)
from vtx.water.hydrodynamics import HydroBreakdown, _cross3, evaluate_components_hydrodynamics, evaluate_mesh_hydrodynamics
from vtx.water.shallow_water import HybridWaterField

DT = 0.0025
SOLVER_VERSION = 'ricochet-mujoco-hybrid-1.0'

# Authoritative mechanical control surface limits & servo slew rates for Ricochet RC-01
RICOCHET_SURFACE_LIMITS: dict[str, dict[str, Any]] = {
    'throttle': {'min': 0.0, 'max': 1.0, 'unit': 'fraction', 'rate_per_s': 2.5},
    'differential_thrust': {'min': -1.0, 'max': 1.0, 'unit': 'fraction', 'rate_per_s': 4.0},
    'rudder_deg': {'min': -30.0, 'max': 30.0, 'unit': 'deg', 'rate_deg_s': 120.0},
    'elevator_deg': {'min': -20.0, 'max': 20.0, 'unit': 'deg', 'rate_deg_s': 100.0},
    'aileron_deg': {'min': -25.0, 'max': 25.0, 'unit': 'deg', 'rate_deg_s': 120.0},
    'reverse_bucket': {'min': 0.0, 'max': 1.0, 'unit': 'fraction', 'rate_per_s': 2.2, 'max_deg': 85.0},
}

# Physical articulated child bodies mounted onto airframe via real MuJoCo hinge joints
ARTICULATED_CHILD_SPECS: tuple[dict[str, Any], ...] = (
    {
        'body': 'fan_rotor_port',
        'pos': FAN_CENTER_PORT_VTX,
        'joint': 'fan_rotor_port_hinge',
        'axis': (1.0, 0.0, 0.0),
        'limited': False,
        'range_deg': None,
        'damping': 0.02,
        'armature': 0.02,
        'mass': 4.2,
        'diaginertia': (0.11, 0.06, 0.06),
        'actuator_type': 'motor',
        'actuator_name': 'fan_motor_port',
        'ctrlrange': (-220.0, 220.0),
        'forcerange': (-200.0, 200.0),
        'dummy_size': 0.16,
    },
    {
        'body': 'fan_rotor_stbd',
        'pos': (FAN_CENTER_PORT_VTX[0], -FAN_CENTER_PORT_VTX[1], FAN_CENTER_PORT_VTX[2]),
        'joint': 'fan_rotor_stbd_hinge',
        'axis': (-1.0, 0.0, 0.0),  # counter-rotating
        'limited': False,
        'range_deg': None,
        'damping': 0.02,
        'armature': 0.02,
        'mass': 4.2,
        'diaginertia': (0.11, 0.06, 0.06),
        'actuator_type': 'motor',
        'actuator_name': 'fan_motor_stbd',
        'ctrlrange': (-220.0, 220.0),
        'forcerange': (-200.0, 200.0),
        'dummy_size': 0.16,
    },
    {
        'body': 'aileron_port',
        'pos': AILERON_HINGE_PORT_VTX,
        'joint': 'aileron_port_hinge',
        'axis': AILERON_AXIS_PORT,
        'limited': True,
        'range_deg': (-25.0, 25.0),
        'damping': 1.2,
        'armature': 0.05,
        'mass': 2.2,
        'diaginertia': (0.12, 0.03, 0.13),
        'actuator_type': 'servo',
        'actuator_name': 'aileron_port_servo',
        'kp': 360.0,
        'kv': 18.0,
        'forcerange': (-260.0, 260.0),
        'dummy_size': 0.05,
    },
    {
        'body': 'aileron_stbd',
        'pos': AILERON_HINGE_STBD_VTX,
        'joint': 'aileron_stbd_hinge',
        'axis': AILERON_AXIS_STBD,
        'limited': True,
        'range_deg': (-25.0, 25.0),
        'damping': 1.2,
        'armature': 0.05,
        'mass': 2.2,
        'diaginertia': (0.12, 0.03, 0.13),
        'actuator_type': 'servo',
        'actuator_name': 'aileron_stbd_servo',
        'kp': 360.0,
        'kv': 18.0,
        'forcerange': (-260.0, 260.0),
        'dummy_size': 0.05,
    },
    {
        'body': 'elevator',
        'pos': ELEVATOR_HINGE_VTX,
        'joint': 'elevator_hinge',
        'axis': ELEVATOR_AXIS,
        'limited': True,
        'range_deg': (-20.0, 20.0),
        'damping': 1.4,
        'armature': 0.06,
        'mass': 2.8,
        'diaginertia': (0.20, 0.04, 0.22),
        'actuator_type': 'servo',
        'actuator_name': 'elevator_servo',
        'kp': 400.0,
        'kv': 20.0,
        'forcerange': (-300.0, 300.0),
        'dummy_size': 0.05,
    },
    {
        'body': 'rudder',
        'pos': RUDDER_HINGE_VTX,
        'joint': 'rudder_hinge',
        'axis': RUDDER_AXIS,
        'limited': True,
        'range_deg': (-30.0, 30.0),
        'damping': 1.4,
        'armature': 0.06,
        'mass': 2.2,
        'diaginertia': (0.08, 0.09, 0.03),
        'actuator_type': 'servo',
        'actuator_name': 'rudder_servo',
        'kp': 400.0,
        'kv': 20.0,
        'forcerange': (-300.0, 300.0),
        'dummy_size': 0.05,
    },
    {
        'body': 'reverse_bucket_port',
        'pos': REVERSE_BUCKET_HINGE_PORT_VTX,
        'joint': 'reverse_bucket_port_hinge',
        'axis': REVERSE_BUCKET_AXIS,
        'limited': True,
        'range_deg': (0.0, 85.0),
        'damping': 1.8,
        'armature': 0.08,
        'mass': 1.8,
        'diaginertia': (0.04, 0.05, 0.05),
        'actuator_type': 'servo',
        'actuator_name': 'reverse_bucket_port_servo',
        'kp': 440.0,
        'kv': 22.0,
        'forcerange': (-360.0, 360.0),
        'dummy_size': 0.05,
    },
    {
        'body': 'reverse_bucket_stbd',
        'pos': REVERSE_BUCKET_HINGE_STBD_VTX,
        'joint': 'reverse_bucket_stbd_hinge',
        'axis': REVERSE_BUCKET_AXIS,
        'limited': True,
        'range_deg': (0.0, 85.0),
        'damping': 1.8,
        'armature': 0.08,
        'mass': 1.8,
        'diaginertia': (0.04, 0.05, 0.05),
        'actuator_type': 'servo',
        'actuator_name': 'reverse_bucket_stbd_servo',
        'kp': 440.0,
        'kv': 22.0,
        'forcerange': (-360.0, 360.0),
        'dummy_size': 0.05,
    },
)

CHILD_BODY_POS_BY_NAME: dict[str, tuple[float, float, float]] = {
    spec['body']: tuple(float(v) for v in spec['pos'])
    for spec in ARTICULATED_CHILD_SPECS
}


def _parallel_axis_tensor(mass_kg: float, pos: np.ndarray, local_diag: np.ndarray) -> np.ndarray:
    r2 = float(np.dot(pos, pos))
    return np.diag(local_diag) + mass_kg * (r2 * np.eye(3) - np.outer(pos, pos))


def _subtract_child_inertias(
    total_mass_kg: float,
    cg_vtx_m: np.ndarray,
    inertia_com_kg_m2: np.ndarray,
    extra_children: list[tuple[float, np.ndarray, np.ndarray]] | None = None,
) -> tuple[float, np.ndarray, np.ndarray]:
    """Subtract articulated child bodies + virtual cabin from airframe inertial so vehicle total matches register."""
    m_tot = float(total_mass_kg)
    cg = np.asarray(cg_vtx_m, dtype=np.float64)
    i_origin = np.asarray(inertia_com_kg_m2, dtype=np.float64) + m_tot * (
        float(np.dot(cg, cg)) * np.eye(3) - np.outer(cg, cg)
    )
    children = [(float(s['mass']), np.asarray(s['pos'], dtype=np.float64), np.asarray(s['diaginertia'], dtype=np.float64)) for s in ARTICULATED_CHILD_SPECS]
    children.append((0.01, np.array([1.20, 0.0, 0.90], dtype=np.float64), np.array([0.001, 0.001, 0.001], dtype=np.float64)))
    if extra_children:
        children.extend(extra_children)

    m_sub = 0.0
    mr_sub = np.zeros(3, dtype=np.float64)
    i_sub = np.zeros((3, 3), dtype=np.float64)
    for mc, pc, idc in children:
        m_sub += mc
        mr_sub += mc * pc
        i_sub += _parallel_axis_tensor(mc, pc, idc)

    m_af = max(m_tot - m_sub, 20.0)
    cg_af = (m_tot * cg - mr_sub) / m_af
    i_af_origin = i_origin - i_sub
    i_af = i_af_origin - m_af * (float(np.dot(cg_af, cg_af)) * np.eye(3) - np.outer(cg_af, cg_af))
    return m_af, cg_af, 0.5 * (i_af + i_af.T)


def _profile_extra_airframe_children(profile: dict[str, Any] | None) -> list[tuple[float, np.ndarray, np.ndarray]]:
    """Return additional child bodies attached to airframe by an opt-in profile (e.g. aft trim ski)."""
    if profile is None or not profile.get('aft_ski'):
        return []
    aski = profile['aft_ski']
    pv = np.asarray(aski['pivot_in_airframe_m'], dtype=np.float64)
    L, bm, th = float(aski['length_m']), float(aski['beam_m']), float(aski['thickness_m'])
    a, zb = float(aski['hinge_from_trailing_edge_m']), float(aski['bottom_below_pivot_m'])
    m_s = float(aski['mass_kg'])
    pos_com = pv + np.array([0.5 * L - a, 0.0, -zb + 0.5 * th], dtype=np.float64)
    diag = np.array([
        m_s * (bm * bm + th * th) / 12.0,
        m_s * (L * L + th * th) / 12.0,
        m_s * (L * L + bm * bm) / 12.0,
    ], dtype=np.float64)
    return [(m_s, pos_com, diag)]


def is_ricochet_variant(name: str | None) -> bool:
    if not name:
        return False
    return str(name).strip().lower() in (
        'ricochet',
        'ricochet-rc01',
        'ricochet-rc01-f03',
        'ricochet-rc01-dev',
        'ricochet-concept-a',
    )


def _body_state(d: mj.MjData, bid: int) -> tuple[np.ndarray, np.ndarray, np.ndarray, np.ndarray, np.ndarray, np.ndarray]:
    """Extract world (xipos_com, rot_3x3, vel_com, omega, acc_com, alpha) for a MuJoCo body."""
    pos_origin = d.xpos[bid].copy()
    xipos = d.xipos[bid].copy()
    rot = d.xmat[bid].reshape(3, 3).copy()
    # cvel is 6D spatial velocity [ang(3), lin_com(3)] around subtree_com in world-oriented frame at xipos
    cvel = d.cvel[bid]
    omega = cvel[:3].copy()
    # Exact point velocity of body origin / CoM in world frame:
    vel_com = cvel[3:].copy()
    cacc = d.cacc[bid]
    alpha = cacc[:3].copy()
    acc_com = cacc[3:].copy()
    return pos_origin, xipos, rot, vel_com, omega, acc_com, alpha


def _fan_thrust(omega_rad_s: float, bucket_rad: float) -> tuple[float, float, float]:
    """Return gross thrust, achieved reverse fraction and net axial thrust."""
    rps = omega_rad_s / (2.0 * math.pi)
    reverse_fraction = float(np.clip(bucket_rad / math.radians(85.0), 0.0, 1.0))
    gross_n = 0.24 * RHO_AIR_ISA * rps * abs(rps) * (0.90 ** 4)
    return gross_n, reverse_fraction, gross_n * (1.0 - 1.55 * reverse_fraction)


def build_ricochet_mujoco_model(
    world,
    mass_reg: MassPropertiesRegister,
    hull_bundle: HullVariantBundle,
    ignore_scenery_collisions: bool = False,
    profile: dict[str, Any] | None = None,
) -> tuple[mj.MjModel, str]:
    """Build MuJoCo XML + binary hfield data sharing exact world geometry and datum.

    ``profile`` (opt-in, from ``vtx.ricochet.real_components``) replaces surface servo
    gains/force limits with the selected actuators and adds hinged skis under the sponsons.
    With ``profile=None`` the XML is identical to the legacy plant.
    """
    xml = ET.Element('mujoco', model='vtx_ricochet_rc01')
    ET.SubElement(xml, 'compiler', angle='degree', coordinate='local', inertiafromgeom='false')
    ET.SubElement(xml, 'option', timestep=str(DT), gravity=f'0 0 -{G_SI}', integrator='implicitfast')

    default = ET.SubElement(xml, 'default')
    ET.SubElement(default, 'geom', friction='0.35 0.02 0.01', solref='0.02 1', solimp='0.9 0.95 0.002')

    asset = ET.SubElement(xml, 'asset')
    if hasattr(world, 'nx') and hasattr(world, 'ny'):
        nx, ny = int(world.nx), int(world.ny)
        hx, hy = float(world.half_x), float(world.half_y)
        z_min = float(world.z_min)
        z_max = float(world.z_max)
        z_span = max(z_max - z_min + 2.0, 20.0)
        hfield_base = 5.0
    else:
        nx = ny = int(world.n)
        hx = hy = float(world.half)
        z_min = 0.0
        z_span = 70.0
        hfield_base = 2.0

    ET.SubElement(
        asset,
        'hfield',
        name='terrain',
        nrow=str(ny),
        ncol=str(nx),
        size=f'{hx} {hy} {z_span} {hfield_base}',
    )

    def _add_mesh_asset(asset_name: str, wmesh) -> None:
        verts_str = ' '.join(f'{v[0]:.5f} {v[1]:.5f} {v[2]:.5f}' for v in wmesh.vertices)
        faces_str = ' '.join(f'{int(f[0])} {int(f[1])} {int(f[2])}' for f in wmesh.faces)
        ET.SubElement(asset, 'mesh', name=asset_name, vertex=verts_str, face=faces_str)

    # Pin MuJoCo rigid-body mesh assets directly to the authoritative hydrodynamic geometry
    _add_mesh_asset('main_hull_mesh', hull_bundle.main_hull.mesh)
    _add_mesh_asset('sponson_port_mesh', hull_bundle.port_sponson.mesh)
    _add_mesh_asset('sponson_stbd_mesh', hull_bundle.stbd_sponson.mesh)
    for part_key, spec in getattr(hull_bundle, 'airframe_meshes', {}).items():
        if spec.get('pin_to_mujoco'):
            _add_mesh_asset(f'{part_key}_mesh', spec['mesh'])

    wb = ET.SubElement(xml, 'worldbody')
    ET.SubElement(
        wb,
        'geom',
        name='terrain',
        type='hfield',
        hfield='terrain',
        pos=f'0 0 {z_min}',
        contype='1',
        conaffinity='2',
        friction='0.45 0.02 0.01',
    )

    if not ignore_scenery_collisions:
        # Static collidable marina piers, quay, breakwater, and mooring buoys matching world.public()
        for s in getattr(world, 'structures', []):
            if not s.get('collidable', True):
                continue
            cx, cy, cz = s['center']
            sx, sy, sz = s['half_extents']
            yaw = float(s.get('yaw_deg', 0.0))
            ET.SubElement(
                wb,
                'geom',
                name=f"struct_{s['id']}",
                type='box',
                pos=f'{cx} {cy} {cz}',
                size=f'{sx} {sy} {sz}',
                euler=f'0 0 {yaw}',
                contype='1',
                conaffinity='2',
                friction='0.5 0.02 0.01',
            )
        for b in getattr(world, 'buoys', []):
            if not b.get('collidable', True):
                continue
            r = float(b['radius_m'])
            h = float(b['height_m'])
            wl = float(getattr(world, 'water_level', 0.0))
            ET.SubElement(
                wb,
                'geom',
                name=f"buoy_{b['id']}",
                type='cylinder',
                pos=f"{b['x']} {b['y']} {wl + 0.15}",
                size=f'{r} {0.5 * h}',
                contype='1',
                conaffinity='2',
                friction='0.2 0.01 0.01',
            )

    # Core airframe rigid body (freejoint + aggregated core mass minus child articulated bodies)
    core_agg = mass_reg.aggregate(include_sponsons=False)
    core_m, core_cg, inert = _subtract_child_inertias(
        core_agg['total_mass_kg'],
        core_agg['cg_vtx_m'],
        core_agg['inertia_vtx_kg_m2'],
        extra_children=_profile_extra_airframe_children(profile),
    )
    # MuJoCo fullinertia order: Ixx, Iyy, Izz, Ixy, Ixz, Iyz
    fullinertia = (
        f'{inert[0,0]:.4f} {inert[1,1]:.4f} {inert[2,2]:.4f} '
        f'{inert[0,1]:.4f} {inert[0,2]:.4f} {inert[1,2]:.4f}'
    )

    af = ET.SubElement(wb, 'body', name='airframe', pos='0 0 0')
    ET.SubElement(af, 'freejoint', name='root')
    ET.SubElement(
        af,
        'inertial',
        pos=f'{core_cg[0]:.5f} {core_cg[1]:.5f} {core_cg[2]:.5f}',
        mass=f'{core_m:.4f}',
        fullinertia=fullinertia,
    )

    # Main hull physical collider pinned directly to main_hull_mesh (zero hardcoded proxy capsules)
    ET.SubElement(
        af,
        'geom',
        name='main_hull_geom',
        type='mesh',
        mesh='main_hull_mesh',
        contype='2',
        conaffinity='1',
        friction='0.28 0.01 0.01',
    )
    pinned_airframe_parts = [
        (part_key, spec)
        for part_key, spec in getattr(hull_bundle, 'airframe_meshes', {}).items()
        if spec.get('pin_to_mujoco')
    ]
    if pinned_airframe_parts:
        for part_key, spec in pinned_airframe_parts:
            if str(spec.get('body', 'airframe')) != 'airframe':
                continue
            off = spec.get('offset', [0.0, 0.0, 0.0])
            ET.SubElement(
                af,
                'geom',
                name=f'{part_key}_geom',
                type='mesh',
                mesh=f'{part_key}_mesh',
                pos=f'{float(off[0]):.4f} {float(off[1]):.4f} {float(off[2]):.4f}',
                contype='2',
                conaffinity='1',
                friction='0.25 0.01 0.01',
            )
    else:
        ET.SubElement(
            af,
            'geom',
            name='wing_port_geom',
            type='box',
            pos='0.02 2.80 1.15',
            size='0.75 2.00 0.06',
            euler='2.0 0 0',
            contype='2',
            conaffinity='1',
        )
        ET.SubElement(
            af,
            'geom',
            name='wing_stbd_geom',
            type='box',
            pos='0.02 -2.80 1.15',
            size='0.75 2.00 0.06',
            euler='-2.0 0 0',
            contype='2',
            conaffinity='1',
        )
        ET.SubElement(
            af,
            'geom',
            name='tail_pylon_geom',
            type='capsule',
            fromto='-1.75 0 1.02 -2.62 0 2.30',
            size='0.12',
            contype='2',
            conaffinity='1',
        )
    ET.SubElement(af, 'site', name='cg_site', pos=f'{core_cg[0]:.5f} {core_cg[1]:.5f} {core_cg[2]:.5f}')
    # Virtual cabin site for camera & compatibility with cabin telemetry queries
    cabin = ET.SubElement(af, 'body', name='cabin', pos='1.20 0 0.90')
    ET.SubElement(cabin, 'inertial', pos='0 0 0', mass='0.01', diaginertia='0.001 0.001 0.001')

    # Articulated twin ducted fan rotors + primary/reverse control surfaces via MuJoCo hinge joints
    child_mesh_parts: dict[str, list[tuple[str, dict[str, Any]]]] = {}
    for part_key, spec in pinned_airframe_parts:
        bname = str(spec.get('body', 'airframe'))
        if bname != 'airframe':
            child_mesh_parts.setdefault(bname, []).append((part_key, spec))

    actuator_el = ET.Element('actuator')
    for spec in ARTICULATED_CHILD_SPECS:
        bname = spec['body']
        px, py, pz = spec['pos']
        cb = ET.SubElement(af, 'body', name=bname, pos=f'{px:.5f} {py:.5f} {pz:.5f}')
        ixx, iyy, izz = spec['diaginertia']
        ET.SubElement(
            cb,
            'inertial',
            pos='0 0 0',
            mass=f"{spec['mass']:.4f}",
            diaginertia=f'{ixx:.5f} {iyy:.5f} {izz:.5f}',
        )
        ax, ay, az = spec['axis']
        jnt_attrs = {
            'name': spec['joint'],
            'type': 'hinge',
            'pos': '0 0 0',
            'axis': f'{ax:.6f} {ay:.6f} {az:.6f}',
            'limited': 'true' if spec['limited'] else 'false',
            'damping': f"{spec['damping']:.4f}",
            'armature': f"{spec['armature']:.4f}",
        }
        if spec['limited'] and spec['range_deg'] is not None:
            r0, r1 = spec['range_deg']
            jnt_attrs['range'] = f'{r0:.3f} {r1:.3f}'
        ET.SubElement(cb, 'joint', **jnt_attrs)

        attached = child_mesh_parts.get(bname, [])
        is_rotor = bname.startswith('fan_rotor_')
        if attached:
            for part_key, pspec in attached:
                poff = pspec.get('offset', [px, py, pz])
                dx = float(poff[0]) - float(px)
                dy = float(poff[1]) - float(py)
                dz = float(poff[2]) - float(pz)
                ET.SubElement(
                    cb,
                    'geom',
                    name=f'{part_key}_geom',
                    type='mesh',
                    mesh=f'{part_key}_mesh',
                    pos=f'{dx:.5f} {dy:.5f} {dz:.5f}',
                    contype='0' if is_rotor else '2',
                    conaffinity='0' if is_rotor else '1',
                    friction='0.22 0.01 0.01',
                )
        else:
            ET.SubElement(
                cb,
                'geom',
                name=f'{bname}_geom',
                type='sphere',
                size=f"{spec['dummy_size']:.3f}",
                contype='0',
                conaffinity='0',
            )

        fmin, fmax = spec['forcerange']
        if spec['actuator_type'] == 'motor':
            cmin, cmax = spec['ctrlrange']
            ET.SubElement(
                actuator_el,
                'motor',
                name=spec['actuator_name'],
                joint=spec['joint'],
                ctrllimited='true',
                ctrlrange=f'{cmin:.3f} {cmax:.3f}',
                forcelimited='true',
                forcerange=f'{fmin:.3f} {fmax:.3f}',
            )
        else:
            r0_deg, r1_deg = spec['range_deg']
            r0_rad, r1_rad = math.radians(r0_deg), math.radians(r1_deg)
            kp_s, kv_s = spec['kp'], spec['kv']
            if profile is not None and spec['actuator_name'] in profile.get('_servo', {}):
                kp_s, kv_s, peak_s = profile['_servo'][spec['actuator_name']]
                fmin, fmax = -peak_s, peak_s
            ET.SubElement(
                actuator_el,
                'position',
                name=spec['actuator_name'],
                joint=spec['joint'],
                kp=f"{kp_s:.2f}",
                kv=f"{kv_s:.2f}",
                ctrllimited='true',
                ctrlrange=f'{r0_rad:.6f} {r1_rad:.6f}',
                forcelimited='true',
                forcerange=f'{fmin:.3f} {fmax:.3f}',
            )

    # Instrumented port & starboard sponsons mounted via stiff flex joints to measure attachment loads
    if hull_bundle.variant_id == 'concept_a':
        from vtx.ricochet.hull_geometry import SPONSON_CONCEPT_A_MOUNT_VTX_M, SPONSON_CONCEPT_A_STBD_MOUNT_VTX_M
        from vtx.ricochet.spec_math import COMPONENT_RIGIDITY_SPECS
        _sp_spec = COMPONENT_RIGIDITY_SPECS['sponson_strut_assembly']
        _sp_k = f'{_sp_spec.stiffness_n_per_m:.1f}'
        _sp_c = f'{max(_sp_spec.damping_ns_per_m, 950.0):.1f}'
        sponson_specs = [
            ('sponson_port', SPONSON_CONCEPT_A_MOUNT_VTX_M),
            ('sponson_stbd', SPONSON_CONCEPT_A_STBD_MOUNT_VTX_M),
        ]
    else:
        _sp_k = '28000'
        _sp_c = '600'
        sponson_specs = [
            ('sponson_port', SPONSON_PORT_MOUNT_VTX_M),
            ('sponson_stbd', SPONSON_STBD_MOUNT_VTX_M),
        ]
    for sname, spos in sponson_specs:
        sb = ET.SubElement(af, 'body', name=sname, pos=f'{spos[0]:.4f} {spos[1]:.4f} {spos[2]:.4f}')
        sp_mass = '12.0' if profile is None or '_sponson_body_mass' not in profile else f"{profile['_sponson_body_mass']:.4f}"
        ET.SubElement(sb, 'inertial', pos='0 0 0', mass=sp_mass, diaginertia='0.8 1.6 1.6')
        ET.SubElement(
            sb,
            'joint',
            name=f'{sname}_flex_z',
            type='slide',
            axis='0 0 1',
            limited='true',
            range='-0.06 0.06',
            stiffness=_sp_k,
            damping=_sp_c,
        )
        ET.SubElement(sb, 'site', name=f'{sname}_mount', pos='0 0 0')
        ET.SubElement(
            sb,
            'geom',
            name=f'{sname}_geom',
            type='mesh',
            mesh=f'{sname}_mesh',
            contype='2',
            conaffinity='1',
        )
        if profile is not None and profile.get('skis'):
            ski = profile['skis']
            side = sname.split('_')[-1]
            pv = ski['pivot_in_sponson_m']
            L, bm, th = float(ski['length_m']), float(ski['beam_m']), float(ski['thickness_m'])
            a, zb = float(ski['hinge_from_trailing_edge_m']), float(ski['bottom_below_pivot_m'])
            m_ski = float(ski['mass_kg'])
            cx, cz = 0.5 * L - a, -zb + 0.5 * th
            kb = ET.SubElement(sb, 'body', name=f'ski_{side}', pos=f'{pv[0]:.4f} {pv[1]:.4f} {pv[2]:.4f}')
            ET.SubElement(
                kb, 'inertial', pos=f'{cx:.4f} 0 {cz:.4f}', mass=f'{m_ski:.4f}',
                diaginertia=f'{m_ski * (bm * bm + th * th) / 12.0:.5f} {m_ski * (L * L + th * th) / 12.0:.5f} {m_ski * (L * L + bm * bm) / 12.0:.5f}',
            )
            j0, j1 = ski['joint_range_deg']
            act = ski['actuator']
            base_damp = float(act.get('joint_damping', 5.0))
            solref_lim = str(act.get('solreflimit', '0.005 1'))
            solimp_lim = str(act.get('solimplimit', '0.98 0.995 0.0005'))
            ET.SubElement(
                kb, 'joint', name=f'ski_{side}_incidence', type='hinge', pos='0 0 0', axis='0 -1 0',
                limited='true', range=f'{float(j0):.3f} {float(j1):.3f}', damping=f'{base_damp:.4f}',
                armature=f"{float(act['reflected_armature_kg_m2']):.4f}",
                solreflimit=solref_lim, solimplimit=solimp_lim,
            )
            ET.SubElement(
                kb, 'geom', name=f'ski_{side}_geom', type='box',
                pos=f'{cx:.4f} 0 {cz:.4f}', size=f'{0.5 * L:.4f} {0.5 * bm:.4f} {0.5 * th:.4f}',
                contype='2', conaffinity='1', friction='0.25 0.01 0.01', mass='0',
            )
            kp_k, kv_k, peak_k = profile['_ski_servo']
            ET.SubElement(
                actuator_el, 'position', name=f'ski_{side}_actuator', joint=f'ski_{side}_incidence',
                kp=f'{kp_k:.2f}', kv=f'{kv_k:.2f}', ctrllimited='true',
                ctrlrange=f'{math.radians(float(j0)):.6f} {math.radians(float(j1)):.6f}',
                forcelimited='true', forcerange=f'{-peak_k:.3f} {peak_k:.3f}',
            )

    if profile is not None and profile.get('aft_ski'):
        aski = profile['aft_ski']
        pv = aski['pivot_in_airframe_m']
        L, bm, th = float(aski['length_m']), float(aski['beam_m']), float(aski['thickness_m'])
        a, zb = float(aski['hinge_from_trailing_edge_m']), float(aski['bottom_below_pivot_m'])
        m_ski = float(aski['mass_kg'])
        cx, cz = 0.5 * L - a, -zb + 0.5 * th
        kb = ET.SubElement(af, 'body', name='ski_aft', pos=f'{pv[0]:.4f} {pv[1]:.4f} {pv[2]:.4f}')
        ET.SubElement(
            kb, 'inertial', pos=f'{cx:.4f} 0 {cz:.4f}', mass=f'{m_ski:.4f}',
            diaginertia=f'{m_ski * (bm * bm + th * th) / 12.0:.5f} {m_ski * (L * L + th * th) / 12.0:.5f} {m_ski * (L * L + bm * bm) / 12.0:.5f}',
        )
        j0, j1 = aski['joint_range_deg']
        act = aski['actuator']
        base_damp = float(act.get('joint_damping', 4.0))
        solref_lim = str(act.get('solreflimit', '0.005 1'))
        solimp_lim = str(act.get('solimplimit', '0.98 0.995 0.0005'))
        ET.SubElement(
            kb, 'joint', name='ski_aft_incidence', type='hinge', pos='0 0 0', axis='0 -1 0',
            limited='true', range=f'{float(j0):.3f} {float(j1):.3f}', damping=f'{base_damp:.4f}',
            armature=f"{float(act['reflected_armature_kg_m2']):.4f}",
            solreflimit=solref_lim, solimplimit=solimp_lim,
        )
        ET.SubElement(
            kb, 'geom', name='ski_aft_geom', type='box',
            pos=f'{cx:.4f} 0 {cz:.4f}', size=f'{0.5 * L:.4f} {0.5 * bm:.4f} {0.5 * th:.4f}',
            contype='2', conaffinity='1', friction='0.25 0.01 0.01', mass='0',
        )
        kp_k, kv_k, peak_k = profile['_aft_ski_servo']
        ET.SubElement(
            actuator_el, 'position', name='ski_aft_actuator', joint='ski_aft_incidence',
            kp=f'{kp_k:.2f}', kv=f'{kv_k:.2f}', ctrllimited='true',
            ctrlrange=f'{math.radians(float(j0)):.6f} {math.radians(float(j1)):.6f}',
            forcelimited='true', forcerange=f'{-peak_k:.3f} {peak_k:.3f}',
        )

    xml.append(actuator_el)
    sensor = ET.SubElement(xml, 'sensor')
    ET.SubElement(sensor, 'force', name='sponson_port_force', site='sponson_port_mount')
    ET.SubElement(sensor, 'force', name='sponson_stbd_force', site='sponson_stbd_mount')
    ET.SubElement(sensor, 'torque', name='sponson_port_torque', site='sponson_port_mount')
    ET.SubElement(sensor, 'torque', name='sponson_stbd_torque', site='sponson_stbd_mount')

    text = ET.tostring(xml, encoding='unicode')
    model = mj.MjModel.from_xml_string(text)
    if hasattr(world, 'nx') and hasattr(world, 'ny'):
        model.hfield_data[:] = ((world.heights - world.z_min) / z_span).ravel()
    else:
        model.hfield_data[:] = (world.heights / 70.0).ravel()
    return model, text


class RicochetCraft:
    """Ricochet RC-01 MuJoCo vehicle plant coupled to VTX HybridWaterField."""

    is_ricochet = True
    is_phantom = False
    DT = DT
    SOLVER_VERSION = SOLVER_VERSION

    # Provisional actuator/aerodynamic caps until wind-tunnel / bollard-pull testing
    MAX_THRUST_PER_FAN_N = 1450.0  # 2,900 N total forward bollard thrust (~0.33 T/W ratio)

    def __init__(
        self,
        world,
        variant: str = 'ricochet-rc01-dev',
        hull_variant: str = 'f03_baseline',
        load_case: str | None = None,
        water_config: WaterEnvironmentConfig | None = None,
        calibration: HydroCalibrationProfile | None = None,
        subdivide_levels: int = 0,
        hydro_stride: int = 1,
        ignore_scenery_collisions: bool = False,
        concept_a_glb_path: str | None = None,
        register_version: str = DEFAULT_REGISTER_VERSION,
        fuel_state: str | None = None,
        fuel_mass_kg: float | None = None,
        propulsion_installation: PropulsionInstallation | None = None,
        propulsion_off: bool | None = None,
        profile: str | None = None,
        profile_overrides: dict[str, Any] | None = None,
    ):
        self.world = world
        self.variant = variant
        # Opt-in real-component profile (None = legacy plant, unchanged)
        from vtx.ricochet.real_components import load_profile, resolve_profile_id
        self.profile_id = resolve_profile_id(profile) if profile is not None else None
        self.profile: dict[str, Any] | None = None
        self.surface_limits: dict[str, dict[str, Any]] = RICOCHET_SURFACE_LIMITS
        if self.profile_id is not None:
            if hull_variant != 'concept_a':
                raise ValueError('Real-component profiles are defined for the Concept A hull only')
            self.profile = load_profile(self.profile_id, profile_overrides)
        self.model_revision = (
            str(self.profile.get('model_revision', self.profile_id))
            if self.profile is not None
            else ('RC01-CA-0' if hull_variant == 'concept_a' else 'RC01-F03-0')
        )
        self.model_name = (
            str(self.profile.get('model_name', self.model_revision))
            if self.profile is not None
            else ('Ricochet RC-01CA-0 (Legacy Concept A)' if hull_variant == 'concept_a' else 'Ricochet RC-01 F-03 Baseline')
        )
        self.airframe_variant = variant
        self.hull_variant = hull_variant
        self.hydro_stride = max(1, int(hydro_stride))
        self.ignore_scenery_collisions = bool(ignore_scenery_collisions)
        self.calibration = calibration or HydroCalibrationProfile()
        self.hull_bundle = HullGeometryRegistry.build_variant(
            variant_id=hull_variant,
            subdivide_levels=subdivide_levels,
            concept_a_glb_path=concept_a_glb_path,
        )
        self.mass_register = MassPropertiesRegister.for_load_case(
            load_case=load_case,
            sponson_z_m=0.48 if self.hull_bundle.variant_id == 'concept_a' else 0.42,
            register_version=register_version,
            fuel_state=fuel_state,
            fuel_mass_kg=fuel_mass_kg,
            propulsion_installation=propulsion_installation,
            propulsion_off=propulsion_off,
        )
        self.water_config = water_config or WaterEnvironmentConfig()
        self.water_field = HybridWaterField(world, self.water_config)
        if self.profile is not None:
            if self.profile.get('rudder_cove_clear', False) and 'rudder' in self.hull_bundle.airframe_meshes:
                from vtx.ricochet.concept_a_builder import _part_tuple_to_watertight_mesh, build_pass3_rudder
                rud_mesh = _part_tuple_to_watertight_mesh(
                    'rudder_mesh', build_pass3_rudder(rudder_cove_clear=True), source_id='profile_rudder_cove_clear',
                )
                self.hull_bundle.airframe_meshes = dict(self.hull_bundle.airframe_meshes)
                self.hull_bundle.airframe_meshes['rudder'] = dict(
                    self.hull_bundle.airframe_meshes['rudder'], mesh=rud_mesh,
                )
            self._prepare_profile()
            self._apply_profile_mass_items()

        self.model, self.xml = build_ricochet_mujoco_model(
            world,
            self.mass_register,
            self.hull_bundle,
            ignore_scenery_collisions=self.ignore_scenery_collisions,
            profile=self.profile,
        )
        self.data = mj.MjData(self.model)

        self.bids = {
            'airframe': mj.mj_name2id(self.model, mj.mjtObj.mjOBJ_BODY, 'airframe'),
            'cabin': mj.mj_name2id(self.model, mj.mjtObj.mjOBJ_BODY, 'cabin'),
            'sponson_port': mj.mj_name2id(self.model, mj.mjtObj.mjOBJ_BODY, 'sponson_port'),
            'sponson_stbd': mj.mj_name2id(self.model, mj.mjtObj.mjOBJ_BODY, 'sponson_stbd'),
        }
        for spec in ARTICULATED_CHILD_SPECS:
            self.bids[spec['body']] = mj.mj_name2id(self.model, mj.mjtObj.mjOBJ_BODY, spec['body'])

        self.jids: dict[str, int] = {}
        for i in range(self.model.njnt):
            jname = mj.mj_id2name(self.model, mj.mjtObj.mjOBJ_JOINT, i)
            if jname:
                self.jids[jname] = i

        self.aids: dict[str, int] = {}
        for i in range(self.model.nu):
            aname = mj.mj_id2name(self.model, mj.mjtObj.mjOBJ_ACTUATOR, i)
            if aname:
                self.aids[aname] = i

        self._sensor_slices = self._map_sensors()

        # Compatibility attributes expected by Laboratory / dashboard
        self.command = {
            'throttle': 0.0,
            'differential_thrust': 0.0,
            'rudder_deg': 0.0,
            'elevator_deg': 0.0,
            'aileron_deg': 0.0,
            'reverse_bucket': 0.0,
        }
        if self.profile is not None and self.profile.get('skis'):
            self.command['ski_incidence_deg'] = 0.0
            self.command['ski_differential_deg'] = 0.0
            self.bids['ski_port'] = mj.mj_name2id(self.model, mj.mjtObj.mjOBJ_BODY, 'ski_port')
            self.bids['ski_stbd'] = mj.mj_name2id(self.model, mj.mjtObj.mjOBJ_BODY, 'ski_stbd')
        if self.profile is not None and self.profile.get('aft_ski'):
            self.command['aft_ski_incidence_deg'] = 0.0
            self.bids['ski_aft'] = mj.mj_name2id(self.model, mj.mjtObj.mjOBJ_BODY, 'ski_aft')
        if self.profile is not None and self.profile.get('ecu', {}).get('enabled'):
            self.command['ecu_assist'] = float(self.profile['ecu'].get('default_assist', 1.0))
        self._targets = dict(self.command)
        # Profile actuator state: per-actuator slewed target (rad), loads and duty
        self._act_target_rad: dict[str, float] = {}
        self._act_load_nm: dict[str, float] = {}
        self._act_above_rated_s: dict[str, float] = {}
        self._prev_ski_added_inertia: dict[str, float] = {}
        self.last_ski_telemetry: dict[str, Any] = {}
        self._last_ski_wrench_w: dict[int, np.ndarray] = {}
        self._last_ecu_telemetry: dict[str, Any] = {}
        self.stability_assist = 0.0
        self.wind = self._wind_vector_from_config()
        self.fuel_initial = np.array([10.0], dtype=np.float64)
        self.fuel = np.array([10.0], dtype=np.float64)
        self.rotors = [
            {'side': 'port', 'torque_nm': 0.0, 'aero_torque_nm': 0.0, 'omega_rad_s': 0.0, 'rpm': 0.0, 'thrust_n': 0.0, 'shaft_power_w': 0.0, 'reverser_frac': 0.0, 'spool_fraction': 0.0},
            {'side': 'stbd', 'torque_nm': 0.0, 'aero_torque_nm': 0.0, 'omega_rad_s': 0.0, 'rpm': 0.0, 'thrust_n': 0.0, 'shaft_power_w': 0.0, 'reverser_frac': 0.0, 'spool_fraction': 0.0},
        ]
        self.power = {'engine_w': 0.0, 'propulsion_w': 0.0, 'servo_w': 0.0, 'total_w': 0.0}
        self.energy = {'remaining_kwh': 20.0, 'consumed_kwh': 0.0, 'fuel_burn_kg_s': 0.0}
        self.events: list[dict[str, Any]] = []
        self.flags: set[str] = set()
        self.crashed = False
        self.capsized = False
        self.max_alt = 0.0
        self.max_impact_n = 0.0
        self.max_gear_load_n = 0.0
        self.max_nongear_impact_n = 0.0
        self.step_count = 0
        self.last_collision: dict[str, Any] | None = None
        self.last_hydro: HydroBreakdown | None = None
        self._prev_hydro_f: dict[int, np.ndarray] = {}
        self._curr_hydro_f: dict[int, np.ndarray] = {}
        self.last_propulsion_n = np.zeros(3, dtype=np.float64)
        self.last_propulsion_torque_nm = np.zeros(3, dtype=np.float64)
        self.last_aero_force_n = np.zeros(3, dtype=np.float64)
        self.last_aero_torque_nm = np.zeros(3, dtype=np.float64)
        self.last_aero_detail: dict[str, Any] = {'surfaces': {}, 'hinge_moments': {}}
        self._last_aero_munk_nm = np.zeros(3, dtype=np.float64)
        self.last_munk_moment_nm = np.zeros(3, dtype=np.float64)
        self.last_cn_yaw = 0.0
        self.last_cn_beta = 0.095
        self.last_fan_rpm = [0.0, 0.0]
        self.last_thrust_per_fan_n = [0.0, 0.0]
        self._last_fan_motor_torque_nm = [0.0, 0.0]
        self._last_fan_aero_torque_nm = [0.0, 0.0]
        self._last_servo_saturated: dict[str, bool] = {}
        self._last_applied_flood_kg = 0.0
        self._mass_version = 0
        self._raw_hydro_cache: tuple[tuple[Any, ...], tuple[HydroBreakdown, HydroBreakdown, HydroBreakdown]] | None = None
        self._last_ext_force_m = np.zeros(3, dtype=np.float64)
        self._last_ext_torque_m = np.zeros(3, dtype=np.float64)
        self._hydro_snapshot_dirty = False
        self.legacy_checkpoint_limitations: list[str] = []
        self._model_xml_sha256 = hashlib.sha256(self.xml.encode('utf-8')).hexdigest()
        self._pinned_mujoco_meshes = self.verify_pinned_geometry()
        self._last_whirlpool_hazard = (
            self.world.whirlpool_hazard_at(0.0, 0.0, config=self.water_config)
            if hasattr(self.world, 'whirlpool_hazard_at')
            else {}
        )

        self._apply_mass_to_mujoco()

    # ------------------------------------------------------------------
    # Opt-in real-component profile helpers (unused when self.profile is None)
    # ------------------------------------------------------------------
    def _prepare_profile(self) -> None:
        from vtx.ricochet.real_components import (
            linear_actuator_mass_kg, linear_on_lever_envelope, rotary_envelope, servo_gains,
        )
        prof = self.profile
        comps = prof['_components']
        child_by_act = {s.get('actuator_name'): s for s in ARTICULATED_CHILD_SPECS}
        failed = set(prof.get('failed_channels', []))
        prof['_env'] = {}
        prof['_servo'] = {}
        zeta = float(prof.get('servo_loop', {}).get('damping_ratio', 1.0))
        for aname, a in prof['surface_actuators'].items():
            env = rotary_envelope(comps[a['component']], degraded=aname in failed)
            spec = child_by_act[aname]
            ax = np.abs(np.asarray(spec['axis'], dtype=np.float64))
            inertia = float(ax @ np.asarray(spec['diaginertia'], dtype=np.float64)) + float(spec['armature'])
            kp, kv = servo_gains(env, inertia, zeta)
            prof['_env'][aname] = env
            prof['_servo'][aname] = (kp, kv, env['peak_nm'])
        limits = copy.deepcopy(RICOCHET_SURFACE_LIMITS)
        # Channel slew bounded by the fastest (no-load) actuator speed; load-dependent slew is per actuator
        for aname, a in prof['surface_actuators'].items():
            ch = a['channel']
            env = prof['_env'][aname]
            if ch == 'reverse_bucket':
                limits[ch]['rate_per_s'] = env['no_load_deg_s'] / float(limits[ch]['max_deg'])
            else:
                limits[ch]['rate_deg_s'] = env['no_load_deg_s']
        ski = prof.get('skis')
        if ski:
            act = ski['actuator']
            env = linear_on_lever_envelope(comps[act['component']], float(act['lever_m']), act.get('stroke_mm'))
            prof['_ski_env'] = env
            prof['_ski_actuator_mass_kg'] = linear_actuator_mass_kg(comps[act['component']], env['stroke_mm'])
            L, a_te = float(ski['length_m']), float(ski['hinge_from_trailing_edge_m'])
            m = float(ski['mass_kg'])
            i_pivot = m * L * L / 12.0 + m * (0.5 * L - a_te) ** 2 + float(act['reflected_armature_kg_m2'])
            # Loop tuned for the ski running at the surface: add the surface-level added inertia
            b_s = float(ski.get('foil_span_m', ski['beam_m'])) if ski.get('hydro_mode') == 'hydrofoil_ski' else float(ski['beam_m'])
            x0, x1 = -a_te, L - a_te
            i_pivot += 0.5 * float(self.water_config.rho_water_kg_m3) * math.pi * 0.25 * b_s * b_s * (x1 ** 3 - x0 ** 3) / 3.0
            kp = float(act['servo_stiffness_nm_per_rad'])
            kv = 2.0 * float(act['servo_damping_ratio']) * math.sqrt(kp * max(i_pivot, 0.05))
            prof['_ski_servo'] = (kp, kv, env['peak_nm'])
            c0, c1 = ski['incidence_command_deg']
            d0, d1 = ski['differential_command_deg']
            limits['ski_incidence_deg'] = {'min': float(c0), 'max': float(c1), 'unit': 'deg', 'rate_deg_s': env['no_load_deg_s']}
            limits['ski_differential_deg'] = {'min': float(d0), 'max': float(d1), 'unit': 'deg', 'rate_deg_s': env['no_load_deg_s']}
            prof['_sponson_body_mass'] = 12.0 + prof['_ski_actuator_mass_kg'] + float(act['linkage_mass_kg'])
        aski = prof.get('aft_ski')
        if aski:
            act_a = aski['actuator']
            comp_a = comps[act_a['component']]
            if comp_a.get('kind') == 'linear_electromechanical_actuator':
                env_a = linear_on_lever_envelope(comp_a, float(act_a['lever_m']), act_a.get('stroke_mm'))
                m_act_a = linear_actuator_mass_kg(comp_a, env_a['stroke_mm'])
            else:
                env_a = rotary_envelope(comp_a)
                env_a['travel_deg'] = 90.0
                m_act_a = float(comp_a['mass_kg'])
            prof['_aft_ski_env'] = env_a
            prof['_aft_ski_actuator_mass_kg'] = m_act_a
            La, aa_te = float(aski['length_m']), float(aski['hinge_from_trailing_edge_m'])
            ma = float(aski['mass_kg'])
            ba_s = float(aski.get('foil_span_m', aski['beam_m'])) if aski.get('hydro_mode') == 'hydrofoil_ski' else float(aski['beam_m'])
            i_piv_a = ma * La * La / 12.0 + ma * (0.5 * La - aa_te) ** 2 + float(act_a['reflected_armature_kg_m2'])
            xa0, xa1 = -aa_te, La - aa_te
            i_piv_a += 0.5 * float(self.water_config.rho_water_kg_m3) * math.pi * 0.25 * ba_s * ba_s * (xa1 ** 3 - xa0 ** 3) / 3.0
            kp_a = float(act_a['servo_stiffness_nm_per_rad'])
            kv_a = 2.0 * float(act_a['servo_damping_ratio']) * math.sqrt(kp_a * max(i_piv_a, 0.05))
            prof['_aft_ski_servo'] = (kp_a, kv_a, env_a['peak_nm'])
            ac0, ac1 = aski['incidence_command_deg']
            limits['aft_ski_incidence_deg'] = {'min': float(ac0), 'max': float(ac1), 'unit': 'deg', 'rate_deg_s': env_a['no_load_deg_s']}
        if prof.get('ecu', {}).get('enabled'):
            limits['ecu_assist'] = {'min': 0.0, 'max': 1.0, 'unit': 'fraction', 'rate_per_s': 4.0}
        if prof.get('aero_buildup_drag', False):
            if prof.get('aero_parasite_cda_m2') is not None:
                prof['_aero_parasite_cda_m2'] = float(prof['aero_parasite_cda_m2'])
            else:
                from vtx.ricochet.aero_buildup import build_up
                from vtx.ricochet.hull_geometry import CONCEPT_A_GLB
                prof['_aero_parasite_cda_m2'] = float(build_up(CONCEPT_A_GLB, speed_mps=30.0)['CdA_parasite_m2'])
        self.surface_limits = limits

    def _apply_profile_mass_items(self) -> None:
        """Add the profile's hardware to the mass register (idempotent; re-run after any register rebuild)."""
        if self.profile is None:
            return
        reg = self.mass_register
        comps = self.profile['_components']
        have = {c.component_id for c in reg.components}
        mounts = self.profile.get('actuator_mounts_vtx_m', {})
        from vtx.ricochet.mass_register import MassComponent
        for aname, a in self.profile['surface_actuators'].items():
            cid = f'actuator_{aname}'
            if cid in have:
                continue
            p = mounts[aname]
            reg.components.append(MassComponent(
                cid, f"{comps[a['component']]['name']} on {a['joint']}", float(comps[a['component']]['mass_kg']),
                (float(p[0]), -float(p[1]), float(p[2])), (0.004, 0.004, 0.004),
                status='provisional_unverified', notes='rc01-real-components profile; case fixed to structure at hinge',
            ))
        ski = self.profile.get('skis')
        if ski and not any(c.component_id == 'sponson_port' and 'ski' in c.notes for c in reg.components):
            from vtx.ricochet.hull_geometry import SPONSON_CONCEPT_A_MOUNT_VTX_M
            act = ski['actuator']
            m_act = float(self.profile['_ski_actuator_mass_kg']) + float(act['linkage_mass_kg'])
            m_ski = float(ski['mass_kg'])
            pv = ski['pivot_in_sponson_m']
            L, a_te, zb, th = (float(ski[k]) for k in ('length_m', 'hinge_from_trailing_edge_m', 'bottom_below_pivot_m', 'thickness_m'))
            for i, c in enumerate(reg.components):
                if c.component_id not in ('sponson_port', 'sponson_stbd'):
                    continue
                mount = np.array([SPONSON_CONCEPT_A_MOUNT_VTX_M[0], 0.0, c.cg_f03_m[2]], dtype=np.float64)
                ski_cg = mount + np.array([pv[0] + 0.5 * L - a_te, 0.0, pv[2] - zb + 0.5 * th])
                m_pod = c.mass_kg + m_act
                m_tot = m_pod + m_ski
                cg_x = (m_pod * mount[0] + m_ski * ski_cg[0]) / m_tot
                cg_z = (m_pod * mount[2] + m_ski * ski_cg[2]) / m_tot
                reg.components[i] = MassComponent(
                    c.component_id, c.label + ' + incidence actuator + planing ski', m_tot,
                    (float(cg_x), float(c.cg_f03_m[1]), float(cg_z)),
                    (c.local_inertia_diag_kg_m2[0] + 0.3, c.local_inertia_diag_kg_m2[1] + 3.5, c.local_inertia_diag_kg_m2[2] + 3.7),
                    status='provisional_unverified', movable=c.movable,
                    notes=(c.notes + '; ' if c.notes else '') + 'rc01-real-components profile: pod + ski actuator + ski',
                )
        aski = self.profile.get('aft_ski')
        if aski and 'aft_ski_assembly' not in have:
            act_a = aski['actuator']
            pv = aski['pivot_in_airframe_m']
            La, aa_te, zba, tha = (float(aski[k]) for k in ('length_m', 'hinge_from_trailing_edge_m', 'bottom_below_pivot_m', 'thickness_m'))
            ba = float(aski['beam_m'])
            m_aski = float(aski['mass_kg'])
            m_act_a = float(self.profile['_aft_ski_actuator_mass_kg']) + float(act_a.get('linkage_mass_kg', 1.0))
            reg.components.append(MassComponent(
                'aft_ski_assembly', 'Aft trim ski / hydrofoil body', m_aski,
                (float(pv[0] + 0.5 * La - aa_te), -float(pv[1]), float(pv[2] - zba + 0.5 * tha)),
                (m_aski * (ba * ba + tha * tha) / 12.0, m_aski * (La * La + tha * tha) / 12.0, m_aski * (La * La + ba * ba) / 12.0),
                status='provisional_unverified', notes='profile aft trim ski body',
            ))
            reg.components.append(MassComponent(
                'actuator_ski_aft', f"{comps[act_a['component']]['name']} on ski_aft_incidence", m_act_a,
                (float(pv[0]), -float(pv[1]), float(pv[2] + 0.15)), (0.02, 0.02, 0.02),
                status='provisional_unverified', notes='profile aft trim ski actuator + linkage',
            ))
        pack = self.profile.get('pack_cg_f03_m')
        if pack is not None:
            for i, c in enumerate(reg.components):
                if c.component_id == 'energy_propulsion_pack' and tuple(c.cg_f03_m) != tuple(float(v) for v in pack):
                    reg.components[i] = MassComponent(
                        c.component_id, c.label, c.mass_kg, tuple(float(v) for v in pack), c.local_inertia_diag_kg_m2,
                        status=c.status, movable=True, notes=(c.notes + '; ' if c.notes else '') + 'profile pack position',
                    )

    def _profile_actuator_targets(self, servo_targets_rad: dict[str, float], has_power: bool) -> dict[str, float]:
        """Per-actuator position targets limited by each actuator's load-dependent speed (and ski stroke)."""
        from vtx.ricochet.real_components import max_rate_deg_s
        prof = self.profile
        dt = float(self.model.opt.timestep)
        desired = dict(servo_targets_rad)
        envs: dict[str, dict[str, float]] = dict(prof['_env'])
        joints = {s['actuator_name']: s['joint'] for s in ARTICULATED_CHILD_SPECS if s.get('actuator_name')}
        ski = prof.get('skis')
        if ski:
            env_s = prof['_ski_env']
            j0, j1 = (float(v) for v in ski['joint_range_deg'])
            hi = min(j1, j0 + float(env_s['travel_deg']))  # rod stroke bounds the reachable incidence
            coll = float(self._targets.get('ski_incidence_deg', 0.0))
            dif = float(self._targets.get('ski_differential_deg', 0.0))
            for side, sgn in (('port', 1.0), ('stbd', -1.0)):
                aname = f'ski_{side}_actuator'
                desired[aname] = math.radians(float(np.clip(coll + sgn * dif, j0, hi)))
                envs[aname] = env_s
                joints[aname] = f'ski_{side}_incidence'
        aski = prof.get('aft_ski')
        if aski:
            env_a = prof['_aft_ski_env']
            j0a, j1a = (float(v) for v in aski['joint_range_deg'])
            hia = min(j1a, j0a + float(env_a.get('travel_deg', j1a - j0a)))
            aft_inc = float(self._targets.get('aft_ski_incidence_deg', 0.0))
            desired['ski_aft_actuator'] = math.radians(float(np.clip(aft_inc, j0a, hia)))
            envs['ski_aft_actuator'] = env_a
            joints['ski_aft_actuator'] = 'ski_aft_incidence'
        out: dict[str, float] = {}
        for aname, des in desired.items():
            env = envs.get(aname)
            cur = self._act_target_rad.get(aname)
            if cur is None:
                cur = float(self.joint(joints[aname])[0]) if aname in joints else float(des)
            if env is None or not has_power:
                self._act_target_rad[aname] = float(des) if env is None else cur
                out[aname] = self._act_target_rad[aname]
                continue
            delta = float(des) - cur
            load = float(self._act_load_nm.get(aname, 0.0))
            opposing = max(0.0, -math.copysign(1.0, delta) * load) if abs(delta) > 1e-12 else 0.0
            rate = math.radians(max_rate_deg_s(env, opposing))
            nxt = cur + float(np.clip(delta, -rate * dt, rate * dt))
            self._act_target_rad[aname] = nxt
            out[aname] = nxt
            if abs(load) > float(env['rated_nm']):
                self._act_above_rated_s[aname] = self._act_above_rated_s.get(aname, 0.0) + dt
        return out

    def _ski_wrenches(self, t: float) -> list[tuple[int, np.ndarray, np.ndarray]]:
        """Hydrodynamic wrench on each ski body + LHS added inertia & Wagner water-entry damping."""
        from vtx.ricochet.real_components import ski_hydro
        if self.profile is None:
            return []
        ski = self.profile.get('skis')
        aski = self.profile.get('aft_ski')
        if not ski and not aski:
            return []
        d, m = self.data, self.model
        dt_step = float(m.opt.timestep)
        rho = float(self.water_config.rho_water_kg_m3)
        nu = 1.139e-6  # freshwater 15 C kinematic viscosity

        def sample(x: np.ndarray, y: np.ndarray, z: np.ndarray) -> tuple[np.ndarray, np.ndarray]:
            s = self.water_field.evaluate(np.asarray(x, dtype=np.float64), np.asarray(y, dtype=np.float64),
                                          z=np.asarray(z, dtype=np.float64), t=t)
            return np.asarray(s.eta, dtype=np.float64).reshape(-1), np.asarray(s.velocity, dtype=np.float64).reshape(-1, 3)

        items: list[tuple[str, dict[str, Any], str, str, str]] = []
        if ski:
            for side in ('port', 'stbd'):
                items.append((side, ski, f'ski_{side}', f'ski_{side}_incidence', f'ski_{side}_actuator'))
        if aski:
            items.append(('aft', aski, 'ski_aft', 'ski_aft_incidence', 'ski_aft_actuator'))

        out: list[tuple[int, np.ndarray, np.ndarray]] = []
        tel_all: dict[str, Any] = {}
        for key, spec, bname, jname, aname in items:
            bid = self.bids[bname]
            vel6 = np.zeros(6, dtype=np.float64)
            mj.mj_objectVelocity(m, d, mj.mjtObj.mjOBJ_XBODY, bid, vel6, 0)
            origin = d.xpos[bid].copy()
            rot = d.xmat[bid].reshape(3, 3).copy()
            fin_cfg = spec.get('fin') or {}
            rud = math.radians(float(self._targets.get('rudder_deg', 0.0))) * float(fin_cfg.get('steer_link_from_rudder', 0.0))
            forces, tel = ski_hydro(spec, origin, rot, vel6[3:].copy(), vel6[:3].copy(), sample, rho, nu, G_SI,
                                    fin_steer_rad=rud)
            xi = d.xipos[bid]
            xi0, xi1, xi2 = float(xi[0]), float(xi[1]), float(xi[2])
            fx_t = fy_t = fz_t = 0.0
            mx_t = my_t = mz_t = 0.0
            for p, f in forces:
                fx, fy, fz = float(f[0]), float(f[1]), float(f[2])
                rx, ry, rz = float(p[0]) - xi0, float(p[1]) - xi1, float(p[2]) - xi2
                fx_t += fx
                fy_t += fy
                fz_t += fz
                mx_t += ry * fz - rz * fy
                my_t += rz * fx - rx * fz
                mz_t += rx * fy - ry * fx
            f_tot = np.array([fx_t, fy_t, fz_t], dtype=np.float64)
            m_tot = np.array([mx_t, my_t, mz_t], dtype=np.float64)
            # Hinge load seen by the actuator (hydro hinge moment)
            q_j, qd_j = self.joint(jname)
            self._act_load_nm[aname] = float(tel['hinge_moment_nm'])
            # Entrained-water inertia + strictly dissipative Wagner water-entry slamming damping on LHS
            jid_s = self.jids.get(jname, mj.mj_name2id(m, mj.mjtObj.mjOBJ_JOINT, jname))
            dof_s = int(m.jnt_dofadr[jid_s])
            ia_now = float(tel.get('added_inertia_kg_m2', 0.0))
            ia_prev = float(self._prev_ski_added_inertia.get(key, ia_now))
            dia_dt = min(max(0.0, (ia_now - ia_prev) / max(dt_step, 1e-6)), 5000.0)
            self._prev_ski_added_inertia[key] = ia_now
            base_damp = float(spec['actuator'].get('joint_damping', 5.0 if key != 'aft' else 4.0))
            m.dof_armature[dof_s] = float(spec['actuator']['reflected_armature_kg_m2']) + ia_now
            m.dof_damping[dof_s] = base_damp + dia_dt
            tel['added_inertia_kg_m2'] = round(ia_now, 2)
            tel['wagner_damping_nms_rad'] = round(dia_dt, 2)
            tel['tau_wagner_nm'] = round(-dia_dt * qd_j, 2)
            tel['incidence_deg'] = round(math.degrees(q_j), 3)
            tel['force_w_n'] = [round(float(v), 1) for v in f_tot]
            tel_all[key] = tel
            out.append((bid, f_tot, m_tot))
        self.last_ski_telemetry = tel_all
        return out

    def _map_sensors(self) -> dict[str, tuple[int, int]]:
        slices = {}
        for i in range(self.model.nsensor):
            name = mj.mj_id2name(self.model, mj.mjtObj.mjOBJ_SENSOR, i)
            adr = int(self.model.sensor_adr[i])
            dim = int(self.model.sensor_dim[i])
            slices[name] = (adr, dim)
        return slices

    def _wind_vector_from_config(self) -> np.ndarray:
        spd = float(self.water_config.wind_speed_mps)
        ang = math.radians(float(self.water_config.wind_direction_deg))
        return np.array([spd * math.cos(ang), spd * math.sin(ang), 0.0], dtype=np.float64)

    def _apply_mass_to_mujoco(
        self,
        register_version: str | None = None,
        fuel_state: str | None = None,
        fuel_mass_kg: float | None = None,
        propulsion_installation: PropulsionInstallation | None = None,
    ) -> None:
        if any(v is not None for v in (register_version, fuel_state, fuel_mass_kg, propulsion_installation)):
            self.mass_register.set_runtime_override(
                register_version=register_version,
                fuel_state=fuel_state,
                fuel_mass_kg=fuel_mass_kg,
                propulsion_installation=propulsion_installation,
            )
        if self.profile is not None:
            self._apply_profile_mass_items()
        agg = self.mass_register.aggregate(include_sponsons=False)
        bid = self.bids['airframe']
        m_af, cg_af, iner = _subtract_child_inertias(
            agg['total_mass_kg'],
            agg['cg_vtx_m'],
            agg['inertia_vtx_kg_m2'],
            extra_children=_profile_extra_airframe_children(self.profile),
        )
        self.model.body_mass[bid] = m_af
        self.model.body_ipos[bid] = np.asarray(cg_af, dtype=np.float64)
        # Recompute principal inertia + orientation in MuJoCo (body_inertia + body_iquat)
        eigvals, eigvecs = np.linalg.eigh(0.5 * (iner + iner.T))
        if np.linalg.det(eigvecs) < 0.0:
            eigvecs[:, 0] = -eigvecs[:, 0]
        eigvals = np.maximum(eigvals, 1.0)
        self.model.body_inertia[bid] = eigvals
        q_xyzw = Rotation.from_matrix(eigvecs).as_quat()
        self.model.body_iquat[bid] = np.array([q_xyzw[3], q_xyzw[0], q_xyzw[1], q_xyzw[2]], dtype=np.float64)
        # Preserve live rigid-body state across mj_setConst (which resets qpos -> qpos0)
        qpos_saved = self.data.qpos.copy()
        qvel_saved = self.data.qvel.copy()
        act_saved = self.data.act.copy() if self.model.na > 0 else None
        ctrl_saved = self.data.ctrl.copy() if self.model.nu > 0 else None
        qacc_ws_saved = self.data.qacc_warmstart.copy()
        qfrc_saved = self.data.qfrc_applied.copy()
        xfrc_saved = self.data.xfrc_applied.copy()
        time_saved = float(self.data.time)
        mj.mj_setConst(self.model, self.data)
        self.data.qpos[:] = qpos_saved
        self.data.qvel[:] = qvel_saved
        if act_saved is not None:
            self.data.act[:] = act_saved
        if ctrl_saved is not None:
            self.data.ctrl[:] = ctrl_saved
        self.data.qacc_warmstart[:] = qacc_ws_saved
        self.data.qfrc_applied[:] = qfrc_saved
        self.data.xfrc_applied[:] = xfrc_saved
        self.data.time = time_saved
        mj.mj_forward(self.model, self.data)
        self._last_applied_flood_kg = float(self.mass_register.flood_water_kg)
        self._mass_version += 1
        self._raw_hydro_cache = None
        self._evaluate_and_cache_hydro(
            t=float(self.data.time),
            force_eval=True,
            ext_force_m=self._last_ext_force_m,
            ext_torque_m=self._last_ext_torque_m,
            update_stride_state=True,
        )
        self._hydro_snapshot_dirty = False

    def update_mass_properties(
        self,
        load_case: str | None = None,
        total_mass_kg: float | None = None,
        cg_shift_vtx_m: list[float] | tuple[float, float, float] | None = None,
        passenger_aboard: bool | None = None,
        passenger_mass_kg: float | None = None,
        payload_mass_kg: float | None = None,
        ballast_mass_kg: float | None = None,
        ballast_x_m: float | None = None,
        ballast_y_m: float | None = None,
        waterproof: bool | None = None,
        flood_water_kg: float | None = None,
        bilge_pump: bool = False,
        register_version: str | None = None,
        fuel_state: str | None = None,
        fuel_mass_kg: float | None = None,
        propulsion_installation: PropulsionInstallation | None = None,
        propulsion_off: bool | None = None,
        passenger_x_offset_m: float | None = None,
        extra_mass_kg: float | None = None,
    ) -> dict[str, Any]:
        if bilge_pump:
            flood_water_kg = 0.0
        target_ver = (
            normalize_register_version(register_version)
            if register_version is not None
            else self.mass_register.register_version
        )
        target_lc = (
            normalize_load_case(load_case, register_version=target_ver)
            if load_case is not None
            else self.mass_register.load_case
        )
        if target_lc != self.mass_register.load_case or target_ver != self.mass_register.register_version:
            prev_ballast = self.mass_register.ballast_mass_kg if ballast_mass_kg is None else ballast_mass_kg
            prev_bx = self.mass_register.ballast_x_m if ballast_x_m is None else ballast_x_m
            prev_by = self.mass_register.ballast_y_m if ballast_y_m is None else ballast_y_m
            prev_wp = self.mass_register.waterproof if waterproof is None else waterproof
            prev_fw = self.mass_register.flood_water_kg if flood_water_kg is None else flood_water_kg
            self.mass_register = MassPropertiesRegister.for_load_case(
                load_case=target_lc,
                passenger_aboard=passenger_aboard,
                passenger_mass_kg=passenger_mass_kg,
                payload_mass_kg=payload_mass_kg,
                sponson_z_m=0.48 if self.hull_bundle.variant_id == 'concept_a' else 0.42,
                ballast_mass_kg=prev_ballast,
                ballast_x_m=prev_bx,
                ballast_y_m=prev_by,
                waterproof=prev_wp,
                register_version=target_ver,
                fuel_state=fuel_state,
                fuel_mass_kg=fuel_mass_kg,
                propulsion_installation=propulsion_installation,
                propulsion_off=propulsion_off,
            )
            self.mass_register.flood_water_kg = max(0.0, float(prev_fw))
            if passenger_x_offset_m is not None:
                self.mass_register.passenger_x_offset_m = float(passenger_x_offset_m)
            if extra_mass_kg is not None:
                self.mass_register.extra_mass_kg = max(0.0, float(extra_mass_kg))
            if total_mass_kg is not None or cg_shift_vtx_m is not None:
                self.mass_register.set_runtime_override(
                    total_mass_kg=total_mass_kg,
                    cg_shift_vtx_m=cg_shift_vtx_m,
                )
        else:
            if passenger_x_offset_m is not None:
                self.mass_register.passenger_x_offset_m = float(passenger_x_offset_m)
            if extra_mass_kg is not None:
                self.mass_register.extra_mass_kg = max(0.0, float(extra_mass_kg))
            self.mass_register.set_runtime_override(
                total_mass_kg=total_mass_kg,
                cg_shift_vtx_m=cg_shift_vtx_m,
                passenger_aboard=passenger_aboard,
                passenger_mass_kg=passenger_mass_kg,
                payload_mass_kg=payload_mass_kg,
                ballast_mass_kg=ballast_mass_kg,
                ballast_x_m=ballast_x_m,
                ballast_y_m=ballast_y_m,
                waterproof=waterproof,
                flood_water_kg=flood_water_kg,
                register_version=register_version,
                fuel_state=fuel_state,
                fuel_mass_kg=fuel_mass_kg,
                propulsion_installation=propulsion_installation,
                propulsion_off=propulsion_off,
            )
        self._apply_mass_to_mujoco()
        return self.mass_properties()

    def update_water_config(self, payload: dict[str, Any] | WaterEnvironmentConfig) -> WaterEnvironmentConfig:
        cfg = self.water_field.reconfigure(payload)
        self.water_config = cfg
        self.wind = self._wind_vector_from_config()
        self._raw_hydro_cache = None
        self._hydro_snapshot_dirty = True
        return cfg

    def set_wind(self, wind) -> None:
        self.wind = np.asarray(wind, dtype=np.float64)

    def spawn(self, x: float, y: float, z: float, yaw_deg: float = 0.0, roll_deg: float = 0.0, pitch_deg: float = 0.0) -> None:
        if self.mass_register.flood_water_kg > 1e-6 or self._last_applied_flood_kg > 1e-6:
            self.mass_register.flood_water_kg = 0.0
            self._apply_mass_to_mujoco()
        mj.mj_resetData(self.model, self.data)
        # When spawning at surface_z (or accidentally passed submerged lakebed terrain_z)
        # over navigable water, initialize near calm draft; explicit test z stays verbatim.
        wl = float(self.water_config.water_level_m)
        bed = float(self.world.terrain_z(x, y))
        target_draft = 0.56 if self.hull_bundle.variant_id == 'concept_a' else 0.37
        if bed < wl - 0.25 and (abs(z - wl) < 0.05 or abs(z - bed) < 0.05):
            spawn_z = max(bed + 0.02, wl - target_draft)
        else:
            spawn_z = max(z, bed + 0.02)
        self.data.qpos[0:3] = np.array([float(x), float(y), spawn_z], dtype=np.float64)
        rot = Rotation.from_euler('xyz', [roll_deg, pitch_deg, yaw_deg], degrees=True)
        qx, qy, qz, qw = rot.as_quat()
        self.data.qpos[3:7] = np.array([qw, qx, qy, qz], dtype=np.float64)
        self.data.qvel[:] = 0.0
        self.data.qfrc_applied[:] = 0.0
        self.data.xfrc_applied[:] = 0.0
        self.data.ctrl[:] = 0.0
        self._targets = dict(self.command)
        self.fuel[:] = self.fuel_initial[:]
        self.energy = {'remaining_kwh': 20.0, 'consumed_kwh': 0.0, 'fuel_burn_kg_s': 0.0}
        self.power = {'engine_w': 0.0, 'propulsion_w': 0.0, 'servo_w': 0.0, 'total_w': 0.0}
        self.last_fan_rpm = [0.0, 0.0]
        self.last_thrust_per_fan_n = [0.0, 0.0]
        self._last_fan_motor_torque_nm = [0.0, 0.0]
        self._last_fan_aero_torque_nm = [0.0, 0.0]
        self._last_servo_saturated.clear()
        self.step_count = 0
        self.crashed = False
        self.capsized = False
        self.max_impact_n = 0.0
        self.events.clear()
        self.flags.clear()
        self._prev_hydro_f.clear()
        self._curr_hydro_f.clear()
        self.legacy_checkpoint_limitations = []
        self._raw_hydro_cache = None
        self._last_ext_force_m = np.zeros(3, dtype=np.float64)
        self._last_ext_torque_m = np.zeros(3, dtype=np.float64)
        if self.profile is not None:
            self._act_target_rad.clear()
            self._act_load_nm.clear()
            self._act_above_rated_s.clear()
            self._prev_ski_added_inertia.clear()
            self.last_ski_telemetry = {}
            self._last_ecu_telemetry = {}
            # Restore base ski joint armature/damping after mj_resetData
            for key, spec, jname in (
                [('port', self.profile['skis'], 'ski_port_incidence'), ('stbd', self.profile['skis'], 'ski_stbd_incidence')]
                if self.profile.get('skis') else []
            ) + ([('aft', self.profile['aft_ski'], 'ski_aft_incidence')] if self.profile.get('aft_ski') else []):
                jid_s = self.jids.get(jname, -1)
                if jid_s >= 0:
                    dof_s = int(self.model.jnt_dofadr[jid_s])
                    self.model.dof_armature[dof_s] = float(spec['actuator']['reflected_armature_kg_m2'])
                    self.model.dof_damping[dof_s] = float(spec['actuator'].get('joint_damping', 5.0 if key != 'aft' else 4.0))
        self.water_field.reset(water_level_m=wl)
        self._last_whirlpool_hazard = (
            self.world.whirlpool_hazard_at(float(x), float(y), config=self.water_config)
            if hasattr(self.world, 'whirlpool_hazard_at')
            else {}
        )
        mj.mj_forward(self.model, self.data)
        # Populate initial hydrostatic state telemetry cleanly at t=0.0
        self._evaluate_and_cache_hydro(t=0.0, force_eval=True, update_stride_state=True)
        self._hydro_snapshot_dirty = False

    def set_command(self, cmd: dict[str, Any]) -> None:
        for key, lim in self.surface_limits.items():
            val = cmd.get(key)
            if val is not None:
                self.command[key] = float(np.clip(float(val), float(lim['min']), float(lim['max'])))

    def _effective_command(self) -> dict[str, float]:
        """Return desired control command, blending opt-in telemetry-only ECU when active underway."""
        if self.profile is None:
            return self.command
        from vtx.ricochet.real_components import classify_rc01_ecu_mode, rc01_ecu_command
        ecu_cfg = self.profile.get('ecu') or {}
        d = self.data
        bid = self.bids['airframe']
        pos_af = d.xpos[bid]
        rot = d.xmat[bid].reshape(3, 3)
        vel6 = np.zeros(6, dtype=np.float64)
        mj.mj_objectVelocity(self.model, d, mj.mjtObj.mjOBJ_BODY, bid, vel6, 0)
        vel_b = rot.T @ vel6[3:]
        omega_b_deg = np.degrees(rot.T @ vel6[:3])
        u_mps = float(vel_b[0])
        enabled = bool(ecu_cfg.get('enabled', False))
        assist = float(np.clip(self.command.get('ecu_assist', float(ecu_cfg.get('default_assist', 1.0))), 0.0, 1.0)) if enabled else 0.0
        target_nu = float(ecu_cfg.get('target_nose_up_deg', 3.0)) if enabled else 0.0
        # Stay cleanly transparent during stationary bench sweeps / moored idle
        if not enabled or (float(self.command.get('throttle', 0.0)) <= 0.02 and abs(u_mps) < 0.8):
            self._last_ecu_telemetry = {
                'enabled': enabled,
                'assist': round(assist, 3),
                'mode': classify_rc01_ecu_mode(u_mps, self.command),
                'target_roll_deg': 0.0,
                'target_nose_up_deg': round(target_nu, 3),
                'effective_command': {k: round(float(v), 4) for k, v in self.command.items()},
            }
            return self.command
        q = d.xquat[bid]
        euler = Rotation.from_quat([q[1], q[2], q[3], q[0]]).as_euler('xyz', degrees=True)
        wl = float(self.last_hydro.waterline_z_world_mean) if self.last_hydro is not None else float(self.water_config.water_level_m)
        keel_clear_m = float(pos_af[2] - wl)
        # Read the same pre-step joint state used to apply the propulsion wrench.
        # A bucket command changes immediately; the thrust direction follows the achieved motion.
        fan_yaw_fraction = 0.0
        if assist > 1e-4 and self.command['differential_thrust'] != 0.0:
            _, omega_port = self.joint('fan_rotor_port_hinge')
            _, omega_stbd = self.joint('fan_rotor_stbd_hinge')
            bucket_port, _ = self.joint('reverse_bucket_port_hinge')
            bucket_stbd, _ = self.joint('reverse_bucket_stbd_hinge')
            gross_port, _, thrust_port = _fan_thrust(omega_port, bucket_port)
            gross_stbd, _, thrust_stbd = _fan_thrust(omega_stbd, bucket_stbd)
            gross_total = abs(gross_port) + abs(gross_stbd)
            if gross_total > 0.0:
                fan_yaw_fraction = (thrust_stbd - thrust_port) / gross_total
        ecu_tel: dict[str, Any] = {}
        eff = rc01_ecu_command(
            ecu_cfg,
            pilot_cmd=self.command,
            u_mps=u_mps,
            roll_deg=float(euler[0]),
            pitch_deg=float(euler[1]),
            roll_rate_deg_s=float(omega_b_deg[0]),
            pitch_rate_deg_s=float(omega_b_deg[1]),
            yaw_rate_deg_s=float(omega_b_deg[2]),
            fan_yaw_fraction=fan_yaw_fraction,
            keel_clear_m=keel_clear_m,
            surface_limits=self.surface_limits,
            telemetry_out=ecu_tel,
        )
        self._last_ecu_telemetry = ecu_tel
        return eff

    def _slew_targets(self, dt: float) -> None:
        """Rate-limit actuator targets toward effective command using physical servo/throttle slew limits."""
        eff_cmd = self._effective_command()
        for key, lim in self.surface_limits.items():
            rate = float(lim.get('rate_deg_s', lim.get('rate_per_s', 100.0)))
            max_delta = rate * dt
            cur = float(self._targets[key])
            des = float(eff_cmd[key])
            delta = float(np.clip(des - cur, -max_delta, max_delta))
            self._targets[key] = float(np.clip(cur + delta, float(lim['min']), float(lim['max'])))

    def _apply_actuator_controls(self, u_rel_mps: float) -> tuple[list[float], list[float]]:
        """Drive physical MuJoCo control servos and fan rotor motors; return (tau_motor, tau_aero_drag)."""
        d = self.data
        # Position servos (target joint angles in radians)
        ail_deg = float(self._targets['aileron_deg'])
        elev_deg = float(self._targets['elevator_deg'])
        rud_deg = float(self._targets['rudder_deg'])
        rev_deg = 85.0 * float(self._targets['reverse_bucket'])

        servo_targets_rad = {
            'aileron_port_servo': math.radians(-ail_deg),  # +aileron_deg = right roll => port TE down (-q)
            'aileron_stbd_servo': math.radians(+ail_deg),  # +aileron_deg = right roll => stbd TE up (+q)
            'elevator_servo': math.radians(elev_deg),
            'rudder_servo': math.radians(rud_deg),
            'reverse_bucket_port_servo': math.radians(rev_deg),
            'reverse_bucket_stbd_servo': math.radians(rev_deg),
        }
        has_power = float(self.fuel[0]) > 1e-4
        if self.profile is not None:
            servo_targets_rad = self._profile_actuator_targets(servo_targets_rad, has_power)
        if has_power:
            for aname, tgt_rad in servo_targets_rad.items():
                aid = self.aids.get(aname, -1)
                if aid >= 0:
                    d.ctrl[aid] = float(tgt_rad)
        else:
            # No electrical/propulsive energy: hold neutral bias / lose active hold torque
            for aname in servo_targets_rad:
                aid = self.aids.get(aname, -1)
                if aid >= 0:
                    jname = aname.replace('_servo', '_hinge').replace('_actuator', '_incidence')
                    d.ctrl[aid] = float(self.joint(jname)[0])

        # Twin ducted fan motors driven by physical motor torque vs aerodynamic blade drag
        fan_diam_m = 0.90
        ct_fan = 0.24
        omega_max = 2.0 * math.pi * math.sqrt(
            self.MAX_THRUST_PER_FAN_N / (ct_fan * RHO_AIR_ISA * (fan_diam_m ** 4))
        )
        k_q = 95.0 / (omega_max ** 2)
        inflow_lapse = max(0.55, min(1.05, 1.0 - 0.18 * (max(u_rel_mps, 0.0) / 45.0)))
        throt = float(self._targets['throttle'])
        diff = float(self._targets['differential_thrust'])
        scales = [
            throt * max(0.0, 1.0 - 0.5 * diff),
            throt * max(0.0, 1.0 + 0.5 * diff),
        ]

        tau_motors = [0.0, 0.0]
        tau_aeros = [0.0, 0.0]
        for idx, (jname, aname, sc) in enumerate((
            ('fan_rotor_port_hinge', 'fan_motor_port', scales[0]),
            ('fan_rotor_stbd_hinge', 'fan_motor_stbd', scales[1]),
        )):
            _, omega_i = self.joint(jname)
            tau_aero_i = k_q * omega_i * abs(omega_i) + 0.04 * omega_i
            tau_aeros[idx] = float(tau_aero_i)
            jid = self.jids.get(jname, -1)
            if jid >= 0:
                dadr = int(self.model.jnt_dofadr[jid])
                d.qfrc_applied[dadr] -= float(tau_aero_i)

            if not has_power or getattr(self.mass_register, 'propulsion_off', False):
                tau_cmd = 0.0
            elif throt > 0.01:
                omega_ref = omega_max * math.sqrt(max(sc * inflow_lapse, 0.0))
                if omega_ref < 94.25 and throt > 0.01:
                    omega_ref = 94.25 * max(0.0, min(1.0, sc / max(throt, 1e-6)))
                tau_ff = k_q * omega_ref * abs(omega_ref) + 0.04 * omega_ref
                # Fast, smooth electric direct-drive speed governor capped at physical torque/power limit
                max_tau_by_power = 68000.0 / max(abs(omega_i), 120.0)
                tau_lim = min(200.0, max_tau_by_power)
                tau_cmd = float(np.clip(tau_ff + 2.2 * (omega_ref - omega_i), -tau_lim, tau_lim))
            else:
                # Idle coast-down with light regenerative drag
                tau_cmd = float(np.clip(-0.45 * omega_i, -45.0, 45.0))

            aid = self.aids.get(aname, -1)
            if aid >= 0:
                d.ctrl[aid] = tau_cmd
            tau_motors[idx] = tau_cmd

        self._last_fan_motor_torque_nm = tau_motors
        self._last_fan_aero_torque_nm = tau_aeros
        return tau_motors, tau_aeros

    def _compute_aero_and_propulsion(self) -> tuple[np.ndarray, np.ndarray]:
        d = self.data
        bid = self.bids['airframe']
        _, xipos, rot, vel_w, omega_w, _, _ = _body_state(d, bid)
        v_air_w = vel_w - self.wind
        v_air_b = rot.T @ v_air_w
        omega_b = rot.T @ omega_w
        u, v, w = float(v_air_b[0]), float(v_air_b[1]), float(v_air_b[2])
        speed = math.sqrt(u * u + v * v + w * w)
        r_cg = self.model.body_ipos[bid]

        # Read achieved MuJoCo joint positions & rotor angular speeds (zero synthetic shortcuts)
        _, omega_fan_p = self.joint('fan_rotor_port_hinge')
        _, omega_fan_s = self.joint('fan_rotor_stbd_hinge')
        q_ail_p, qd_ail_p = self.joint('aileron_port_hinge')
        q_ail_s, qd_ail_s = self.joint('aileron_stbd_hinge')
        q_elev, qd_elev = self.joint('elevator_hinge')
        q_rud, qd_rud = self.joint('rudder_hinge')
        q_rev_p, _ = self.joint('reverse_bucket_port_hinge')
        q_rev_s, _ = self.joint('reverse_bucket_stbd_hinge')

        fan_y_arm = 0.78
        fan_z_pos = 1.56
        t_gross_p, rev_frac_p, t_port = _fan_thrust(omega_fan_p, q_rev_p)
        t_gross_s, rev_frac_s, t_stbd = _fan_thrust(omega_fan_s, q_rev_s)
        self.last_thrust_per_fan_n = [float(t_port), float(t_stbd)]

        rpm_port = abs(omega_fan_p) * 30.0 / math.pi
        rpm_stbd = abs(omega_fan_s) * 30.0 / math.pi
        self.last_fan_rpm = [float(rpm_port), float(rpm_stbd)]

        f_prop_b = np.array([
            t_port + t_stbd,
            0.0,
            0.06 * (abs(t_gross_p) * rev_frac_p + abs(t_gross_s) * rev_frac_s),
        ], dtype=np.float64)
        z_arm = fan_z_pos - float(r_cg[2])
        m_prop_b = np.array([
            0.0,  # Direct rotor motor/drag reaction torque flows physically through MuJoCo rotor hinge joints!
            z_arm * (t_port + t_stbd),
            (t_stbd - t_port) * fan_y_arm,
        ], dtype=np.float64)

        # Aerodynamic wing, winglets & T-tail evaluated at per-surface local airflow v_local = v_air_b + omega_b x r_s
        s_wing = 15.50
        b_wing = 9.60
        if self.hull_bundle.variant_id == 'concept_a':
            if self.profile is not None and '_aero_parasite_cda_m2' in self.profile:
                # Profile-gated Raymer mesh build-up parasite drag (removes 1.925 m^2 legacy double-count)
                cd0_craft = float(self.profile['_aero_parasite_cda_m2']) / s_wing
                hull_drag_area = 0.0
            else:
                cd0_craft = canopy_and_craft_cd0(windshield_rake_deg=24.0, canopy_fineness_ratio=4.0)['cd0_total']
                hull_drag_area = 1.15 + 0.05 * s_wing
        else:
            cd0_craft = canopy_and_craft_cd0(windshield_rake_deg=82.0, canopy_fineness_ratio=2.2)['cd0_total']
            hull_drag_area = 1.8 + 0.08 * s_wing

        # Fan slipstream wash over aft tail/rudder/elevator
        slip_speed = max(0.0, math.sqrt(max(t_gross_p + t_gross_s, 0.0) / (2.0 * RHO_AIR_ISA * math.pi * (0.45 ** 2))))

        def _local_flow(ac_vtx: tuple[float, float, float], has_slipstream: bool = False) -> tuple[np.ndarray, np.ndarray, float, float, float]:
            arm = np.asarray(ac_vtx, dtype=np.float64) - r_cg
            v_loc = v_air_b + _cross3(omega_b, arm)
            if has_slipstream:
                v_loc = np.array([v_loc[0] + 0.55 * slip_speed, v_loc[1], v_loc[2]], dtype=np.float64)
            spd_l = float(np.linalg.norm(v_loc))
            q_loc = 0.5 * RHO_AIR_ISA * spd_l * spd_l
            alpha_l = math.atan2(-v_loc[2], max(abs(v_loc[0]), 0.8)) if spd_l > 0.3 else 0.0
            beta_l = math.atan2(v_loc[1], max(abs(v_loc[0]), 0.5)) if spd_l > 0.3 else 0.0
            return arm, v_loc, q_loc, alpha_l, beta_l

        # Base fuselage / hull / full-wing lift & drag (with profile-gated WIG cushion & post-stall envelope)
        q_dyn = 0.5 * RHO_AIR_ISA * speed * speed
        alpha = math.atan2(-w, max(abs(u), 0.8)) if speed > 0.3 else 0.0
        beta = math.atan2(v, max(abs(u), 0.5)) if speed > 0.3 else 0.0
        mx_wig_ge = 0.0
        wig_tel: dict[str, float] = {}
        if self.profile is not None:
            eta_water = float(self.last_hydro.waterline_z_world_mean) if self.last_hydro is not None else float(self.water_config.water_level_m)
            h_w = max(float(d.xpos[bid, 2]) + 1.05 - eta_water, 0.15)
            hb_ratio = h_w / b_wing
            phi_ge = float(np.clip(16.0 * (hb_ratio ** 2) / (1.0 + 16.0 * (hb_ratio ** 2)), 0.22, 1.0))
            k_l_ge = 1.0 + 0.22 * math.exp(-3.5 * hb_ratio)
            alpha_stall = math.radians(14.0)
            stall_excess = max(0.0, abs(alpha) - alpha_stall)
            stall_rolloff = 1.0 / (1.0 + 8.0 * (stall_excess ** 2))
            cl_wing_base = (0.25 + 4.2 * alpha) * stall_rolloff
            cl_wing = cl_wing_base * k_l_ge
            cd_wing = cd0_craft + 0.048 * phi_ge * (cl_wing * cl_wing) + 1.2 * (stall_excess ** 2)
            f_lift_wing = q_dyn * s_wing * cl_wing * (1.0 if u >= -0.2 else 0.2)
            # WIG roll-restoring ground cushion moment when rolled near water surface
            sin_phi = float(np.clip(rot[2, 1], -0.95, 0.95))
            h_tip_port = max(h_w + 0.5 * b_wing * sin_phi, 0.12)
            h_tip_stbd = max(h_w - 0.5 * b_wing * sin_phi, 0.12)
            kl_port = 1.0 + 0.22 * math.exp(-3.5 * (h_tip_port / b_wing))
            kl_stbd = 1.0 + 0.22 * math.exp(-3.5 * (h_tip_stbd / b_wing))
            f_lift_free = q_dyn * s_wing * max(cl_wing_base, 0.0) * (1.0 if u >= 0.0 else 0.0)
            mx_wig_ge = 0.25 * b_wing * 0.5 * f_lift_free * (kl_port - kl_stbd)
            wig_tel = {
                'h_wing_m': round(h_w, 3),
                'h_over_b': round(hb_ratio, 4),
                'phi_induced_drag_ge': round(phi_ge, 4),
                'k_lift_ge': round(k_l_ge, 4),
                'mx_roll_ge_nm': round(mx_wig_ge, 2),
            }
        else:
            cl_wing = 0.25 + 4.2 * alpha
            cd_wing = cd0_craft + 0.048 * cl_wing * cl_wing
            f_lift_wing = q_dyn * s_wing * cl_wing * (1.0 if u >= -0.2 else 0.2)
        f_hull_wing_b = np.array([
            -0.5 * RHO_AIR_ISA * abs(u) * u * hull_drag_area - q_dyn * s_wing * cd_wing * np.sign(u),
            -0.5 * RHO_AIR_ISA * abs(v) * v * 3.8,
            f_lift_wing - 0.5 * RHO_AIR_ISA * abs(w) * w * 4.5,
        ], dtype=np.float64)

        # Multi-surface local forces & lever-arm moments driven strictly by achieved MuJoCo joint angles
        f_surf_total_b = np.zeros(3, dtype=np.float64)
        m_surf_total_b = np.array([mx_wig_ge, 0.0, 0.0], dtype=np.float64)
        surfaces_telemetry: dict[str, dict[str, float]] = {}
        hinge_moments: dict[str, float] = {}

        # Aileron port (+Y, TE down for -q_ail_p => +Fz) & stbd (-Y, TE up for +q_ail_s => -Fz)
        for side, ac_pt, j_name, q_rad, qd_rad, sign_label in (
            ('port', AILERON_HINGE_PORT_VTX, 'aileron_port_hinge', q_ail_p, qd_ail_p, 1.0),
            ('stbd', AILERON_HINGE_STBD_VTX, 'aileron_stbd_hinge', q_ail_s, qd_ail_s, -1.0),
        ):
            arm, v_loc, q_loc, a_loc, _ = _local_flow(ac_pt, has_slipstream=False)
            s_ail = 0.72
            c_ail = 0.42
            if self.profile is not None:
                fz_roll_damp = 0.85 * q_loc * s_ail * (a_loc - alpha)
                fx_adverse = -0.10 * q_loc * s_ail * max(cl_wing, 0.0) * (-q_rad) if v_loc[0] > 0.5 else 0.0
            else:
                fz_roll_damp = 0.0
                fx_adverse = 0.0
            fz = -2.2 * q_loc * s_ail * q_rad + fz_roll_damp
            fx = -0.18 * q_loc * s_ail * (q_rad * q_rad) * (1.0 if v_loc[0] >= 0.0 else -1.0) + fx_adverse
            f_vec = np.array([fx, 0.0, fz], dtype=np.float64)
            f_surf_total_b += f_vec
            m_surf_total_b += _cross3(arm, f_vec)
            hm = -0.055 * q_loc * s_ail * c_ail * (0.4 * a_loc + 0.75 * q_rad)
            hinge_moments[f'aileron_{side}'] = round(float(hm), 3)
            surfaces_telemetry[f'aileron_{side}'] = {
                'deflection_deg': round(math.degrees(q_rad), 3),
                'rate_deg_s': round(math.degrees(qd_rad), 2),
                'q_loc_pa': round(float(q_loc), 2),
                'alpha_loc_deg': round(math.degrees(a_loc), 2),
                'lift_z_n': round(float(fz), 2),
            }
            jid = self.jids.get(j_name, -1)
            if jid >= 0:
                if self.profile is not None:
                    # Real-component profile: full aero hinge moment reaches the actuator
                    self._act_load_nm[f'aileron_{side}_servo'] = float(hm)
                    d.qfrc_applied[int(self.model.jnt_dofadr[jid])] += float(hm)
                else:
                    d.qfrc_applied[int(self.model.jnt_dofadr[jid])] += float(np.clip(hm, -45.0, 45.0))

        # T-tail Horizontal Stabilizer & Elevator (x=-3.14 m; +q moves TE UP => -Fz tail down => -My nose up)
        arm_el, v_loc_el, q_el, a_el, _ = _local_flow(ELEVATOR_HINGE_VTX, has_slipstream=True)
        s_elev = 1.15
        c_elev = 0.36
        fz_tail_stabilizer = 1.65 * q_el * s_elev * (0.62 * a_el) if self.profile is not None else 0.0
        fz_el = -2.35 * q_el * s_elev * q_elev + fz_tail_stabilizer
        fx_el = -0.22 * q_el * s_elev * (q_elev * q_elev)
        f_el = np.array([fx_el, 0.0, fz_el], dtype=np.float64)
        f_surf_total_b += f_el
        m_surf_total_b += _cross3(arm_el, f_el)
        hm_el = -0.065 * q_el * s_elev * c_elev * (0.45 * a_el + 0.80 * q_elev)
        hinge_moments['elevator'] = round(float(hm_el), 3)
        surfaces_telemetry['elevator'] = {
            'deflection_deg': round(math.degrees(q_elev), 3),
            'rate_deg_s': round(math.degrees(qd_elev), 2),
            'q_loc_pa': round(float(q_el), 2),
            'alpha_loc_deg': round(math.degrees(a_el), 2),
            'lift_z_n': round(float(fz_el), 2),
        }
        jid_el = self.jids.get('elevator_hinge', -1)
        if jid_el >= 0:
            if self.profile is not None:
                self._act_load_nm['elevator_servo'] = float(hm_el)
                d.qfrc_applied[int(self.model.jnt_dofadr[jid_el])] += float(hm_el)
            else:
                d.qfrc_applied[int(self.model.jnt_dofadr[jid_el])] += float(np.clip(hm_el, -55.0, 55.0))

        # Rudder on swept tail pylon (x=-2.59 m; +q moves TE PORT +Y => -Fy stbd force => +Mz left yaw)
        arm_rd, v_loc_rd, q_rd, _, b_rd = _local_flow(RUDDER_HINGE_VTX, has_slipstream=True)
        s_rud = 1.15
        c_rud = 0.44
        cn_beta = 0.095
        cn_r = -0.18
        cn_dr = 0.14
        r_hat = omega_b[2] * (0.5 * b_wing) / max(speed, 2.0)
        cn_yaw = cn_beta * math.sin(beta) + cn_r * r_hat + cn_dr * q_rud
        fy_rud = -2.45 * q_rd * s_rud * q_rud
        fy_fin = q_rd * s_rud * 1.45 * math.sin(b_rd) * (-0.5)
        f_rd = np.array([-0.20 * q_rd * s_rud * (q_rud * q_rud), fy_rud + fy_fin, 0.0], dtype=np.float64)
        f_surf_total_b += f_rd
        m_surf_total_b += _cross3(arm_rd, f_rd)
        hm_rd = -0.065 * q_rd * s_rud * c_rud * (-0.45 * b_rd + 0.80 * q_rud)
        hinge_moments['rudder'] = round(float(hm_rd), 3)
        surfaces_telemetry['rudder'] = {
            'deflection_deg': round(math.degrees(q_rud), 3),
            'rate_deg_s': round(math.degrees(qd_rud), 2),
            'q_loc_pa': round(float(q_rd), 2),
            'beta_loc_deg': round(math.degrees(b_rd), 2),
            'side_y_n': round(float(fy_rud + fy_fin), 2),
        }
        jid_rd = self.jids.get('rudder_hinge', -1)
        if jid_rd >= 0:
            if self.profile is not None:
                self._act_load_nm['rudder_servo'] = float(hm_rd)
                d.qfrc_applied[int(self.model.jnt_dofadr[jid_rd])] += float(hm_rd)
            else:
                d.qfrc_applied[int(self.model.jnt_dofadr[jid_rd])] += float(np.clip(hm_rd, -55.0, 55.0))
        if self.profile is not None:
            # Reverse-bucket jet load about the hinge (opposes deployment) + aerodynamic drag when deployed at speed
            rb = self.profile['reverse_bucket']
            k_jet = float(rb['jet_load_factor']) * float(rb['hinge_offset_from_load_line_m'])
            s_bucket = 0.28
            for side, ac_b, t_g, rf, q_b in (
                ('port', REVERSE_BUCKET_HINGE_PORT_VTX, t_gross_p, rev_frac_p, q_rev_p),
                ('stbd', REVERSE_BUCKET_HINGE_STBD_VTX, t_gross_s, rev_frac_s, q_rev_s),
            ):
                aname = f'reverse_bucket_{side}_servo'
                locked = (q_b >= float(rb['lock_engage_fraction']) * math.radians(85.0)
                          and float(self.command['reverse_bucket']) >= 0.999)
                hm_b = 0.0 if locked else -k_jet * max(float(t_g), 0.0) * rf
                self._act_load_nm[aname] = float(hm_b)
                hinge_moments[f'reverse_bucket_{side}'] = round(float(hm_b), 3)
                jid_b = self.jids.get(f'reverse_bucket_{side}_hinge', -1)
                if jid_b >= 0 and hm_b != 0.0:
                    d.qfrc_applied[int(self.model.jnt_dofadr[jid_b])] += float(hm_b)
                if rf > 1e-4 and abs(u) > 2.0:
                    arm_b = np.asarray(ac_b, dtype=np.float64) - r_cg
                    fx_b = -0.5 * RHO_AIR_ISA * u * abs(u) * s_bucket * 1.15 * rf
                    fb_vec = np.array([fx_b, 0.0, 0.0], dtype=np.float64)
                    f_surf_total_b += fb_vec
                    m_surf_total_b += _cross3(arm_b, fb_vec)

        # Directional weathercock yaw stiffness + rotational aero damping
        yaw_weathercock = q_rd * s_wing * b_wing * (cn_beta * math.sin(beta)) * 0.18
        aero_damp_m = -np.array([120.0 * omega_b[0], 180.0 * omega_b[1], 160.0 * omega_b[2]], dtype=np.float64)

        # Pure aerodynamic slender-body Munk moment (rho_air = 1.225 kg/m^3); water Kirchhoff-Munk torque is computed inside hydrodynamics.py
        ma_air_diag = np.array([0.8, 3.8, 4.5], dtype=np.float64)
        aero_munk_b = -_cross3(v_air_b, ma_air_diag * v_air_b)
        self._last_aero_munk_nm = aero_munk_b
        hydro_munk_b = self.last_hydro.munk_torque_body if self.last_hydro is not None else np.zeros(3, dtype=np.float64)
        self.last_munk_moment_nm = aero_munk_b + hydro_munk_b
        self.last_cn_yaw = float(cn_yaw)
        self.last_cn_beta = float(cn_beta)

        f_aero_b = f_hull_wing_b + f_surf_total_b
        m_aero_b = m_surf_total_b + np.array([0.0, 0.0, yaw_weathercock], dtype=np.float64) + aero_damp_m + aero_munk_b

        f_prop_w = rot @ f_prop_b
        m_prop_w = rot @ m_prop_b
        f_aero_w = rot @ f_aero_b
        m_aero_w = rot @ m_aero_b

        self.last_propulsion_n = f_prop_w
        self.last_propulsion_torque_nm = m_prop_w
        self.last_aero_force_n = f_aero_w
        self.last_aero_torque_nm = m_aero_w
        self.last_aero_detail = {
            'force_body_n': [round(float(x), 3) for x in f_aero_b],
            'moment_body_nm': [round(float(x), 3) for x in m_aero_b],
            'surfaces': surfaces_telemetry,
            'hinge_moments': hinge_moments,
            'dynamic_pressure_pa': round(float(q_dyn), 2),
            'alpha_deg': round(math.degrees(alpha), 2),
            'beta_deg': round(math.degrees(beta), 2),
        }
        if self.profile is not None and wig_tel:
            self.last_aero_detail['wig'] = wig_tel

        tau_m0, tau_m1 = self._last_fan_motor_torque_nm
        tau_a0, tau_a1 = self._last_fan_aero_torque_nm
        p_prop_w = abs(omega_fan_p * tau_m0) + abs(omega_fan_s * tau_m1)
        # Estimate servo power draw from actuator forces
        p_servo_w = 0.0
        for spec in ARTICULATED_CHILD_SPECS:
            if spec['actuator_type'] != 'servo':
                continue
            aid = self.aids.get(spec['actuator_name'], -1)
            jid = self.jids.get(spec['joint'], -1)
            if aid >= 0 and jid >= 0:
                af = float(d.actuator_force[aid])
                qd_j = float(d.qvel[int(self.model.jnt_dofadr[jid])])
                p_servo_w += abs(af * qd_j) + 0.06 * abs(af)
                fmax = abs(float(spec['forcerange'][1]))
                if self.profile is not None and spec['actuator_name'] in self.profile['_servo']:
                    fmax = float(self.profile['_servo'][spec['actuator_name']][2])
                self._last_servo_saturated[spec['body']] = abs(af) >= 0.98 * fmax
        if self.profile is not None:
            ski_act_specs = []
            if self.profile.get('skis'):
                peak_s = float(self.profile['_ski_servo'][2])
                ski_act_specs.extend([
                    ('ski_port', 'ski_port_actuator', 'ski_port_incidence', peak_s),
                    ('ski_stbd', 'ski_stbd_actuator', 'ski_stbd_incidence', peak_s),
                ])
            if self.profile.get('aft_ski'):
                peak_a = float(self.profile['_aft_ski_servo'][2])
                ski_act_specs.append(('ski_aft', 'ski_aft_actuator', 'ski_aft_incidence', peak_a))
            for bname, aname, jname, fmax in ski_act_specs:
                aid = self.aids.get(aname, -1)
                jid = self.jids.get(jname, -1)
                if aid >= 0 and jid >= 0:
                    af = float(d.actuator_force[aid])
                    qd_j = float(d.qvel[int(self.model.jnt_dofadr[jid])])
                    p_servo_w += abs(af * qd_j) + 0.06 * abs(af)
                    self._last_servo_saturated[bname] = abs(af) >= 0.98 * fmax

        self.power = {
            'engine_w': round(float(p_prop_w), 2),
            'propulsion_w': round(float(p_prop_w), 2),
            'servo_w': round(float(p_servo_w), 2),
            'total_w': round(float(p_prop_w + p_servo_w), 2),
        }
        self.rotors[0].update({
            'side': 'port',
            'torque_nm': round(float(tau_m0), 3),
            'aero_torque_nm': round(float(tau_a0), 3),
            'omega_rad_s': round(float(omega_fan_p), 3),
            'rpm': round(float(rpm_port), 1),
            'thrust_n': round(float(t_port), 2),
            'shaft_power_w': round(float(omega_fan_p * tau_m0), 2),
            'reverser_frac': round(float(rev_frac_p), 4),
            'spool_fraction': round(float(np.clip(abs(omega_fan_p) / 545.0, 0.0, 1.0)), 4),
        })
        self.rotors[1].update({
            'side': 'stbd',
            'torque_nm': round(float(tau_m1), 3),
            'aero_torque_nm': round(float(tau_a1), 3),
            'omega_rad_s': round(float(omega_fan_s), 3),
            'rpm': round(float(rpm_stbd), 1),
            'thrust_n': round(float(t_stbd), 2),
            'shaft_power_w': round(float(omega_fan_s * tau_m1), 2),
            'reverser_frac': round(float(rev_frac_s), 4),
            'spool_fraction': round(float(np.clip(abs(omega_fan_s) / 545.0, 0.0, 1.0)), 4),
        })

        return f_prop_w + f_aero_w, m_prop_w + m_aero_w

    @staticmethod
    def _clone_hydro_breakdown(bd: HydroBreakdown) -> HydroBreakdown:
        cloned = dc_replace(bd)
        if hasattr(bd, '_am_data'):
            cloned._am_data = bd._am_data
        return cloned

    def _evaluate_and_cache_hydro(
        self,
        t: float,
        force_eval: bool = False,
        ext_force_m: np.ndarray | None = None,
        ext_torque_m: np.ndarray | None = None,
        update_stride_state: bool = True,
    ) -> None:
        d = self.data
        if force_eval or (self.step_count % self.hydro_stride == 0):
            bid_m = self.bids['airframe']
            bid_p = self.bids['sponson_port']
            bid_s = self.bids['sponson_stbd']

            pos_m, xipos_m, rot_m, vel_m, om_m, acc_m, al_m = _body_state(d, bid_m)
            pos_p, xipos_p, rot_p, vel_p, om_p, acc_p, al_p = _body_state(d, bid_p)
            pos_s, xipos_s, rot_s, vel_s, om_s, acc_s, al_s = _body_state(d, bid_s)

            # Evaluate non-inertial hydro forces first, then couple rigid-assembly virtual mass (M_tot + Ma_tot)^{-1}
            g_w = self.water_config.g_m_s2
            cache_key = (
                float(t),
                d.qpos.tobytes(),
                d.qvel.tobytes(),
                d.xpos.tobytes(),
                d.cvel.tobytes(),
                self._mass_version,
                float(self.water_field.sim_time_s),
                getattr(self.water_field, '_state_version', None),
                getattr(self.water_field.shallow, '_state_version', None),
                tuple(self.calibration.__dict__.values()),
                tuple(self.water_config.__dict__.values()),
            )
            if self._raw_hydro_cache is not None and self._raw_hydro_cache[0] == cache_key:
                cached_m, cached_p, cached_s = self._raw_hydro_cache[1]
                bd_m = self._clone_hydro_breakdown(cached_m)
                bd_p = self._clone_hydro_breakdown(cached_p)
                bd_s = self._clone_hydro_breakdown(cached_s)
            else:
                bd_m = evaluate_mesh_hydrodynamics(
                    self.hull_bundle.main_hull,
                    pos_m,
                    rot_m,
                    vel_m,
                    om_m,
                    acc_m,
                    al_m,
                    xipos_m,
                    self.water_field,
                    t,
                    calibration=self.calibration,
                    rho_water=self.water_config.rho_water_kg_m3,
                    nu_water=self.water_config.nu_water_m2_s,
                    g=g_w,
                    include_inertial_am=False,
                )
                bd_p = evaluate_mesh_hydrodynamics(
                    self.hull_bundle.port_sponson,
                    pos_p,
                    rot_p,
                    vel_p,
                    om_p,
                    acc_p,
                    al_p,
                    xipos_p,
                    self.water_field,
                    t,
                    calibration=self.calibration,
                    rho_water=self.water_config.rho_water_kg_m3,
                    nu_water=self.water_config.nu_water_m2_s,
                    g=g_w,
                    include_inertial_am=False,
                )
                bd_s = evaluate_mesh_hydrodynamics(
                    self.hull_bundle.stbd_sponson,
                    pos_s,
                    rot_s,
                    vel_s,
                    om_s,
                    acc_s,
                    al_s,
                    xipos_s,
                    self.water_field,
                    t,
                    calibration=self.calibration,
                    rho_water=self.water_config.rho_water_kg_m3,
                    nu_water=self.water_config.nu_water_m2_s,
                    g=g_w,
                    include_inertial_am=False,
                )
                self._raw_hydro_cache = (
                    cache_key,
                    (
                        self._clone_hydro_breakdown(bd_m),
                        self._clone_hydro_breakdown(bd_p),
                        self._clone_hydro_breakdown(bd_s),
                    ),
                )

            m_p = float(self.model.body_mass[bid_p])
            m_s = float(self.model.body_mass[bid_s])
            core_bids = [
                int(b) for b in range(1, self.model.nbody)
                if b not in (bid_p, bid_s)
            ]
            m_m = sum(float(self.model.body_mass[b]) for b in core_bids)
            xipos_core = (
                sum(float(self.model.body_mass[b]) * self.data.xipos[b] for b in core_bids)
                / max(m_m, 1e-6)
            )
            m_tot = m_m + m_p + m_s
            x_com_w = (m_m * xipos_core + m_p * xipos_p + m_s * xipos_s) / max(m_tot, 1e-6)
            ext_f_m = np.zeros(3, dtype=np.float64) if ext_force_m is None else np.asarray(ext_force_m, dtype=np.float64)
            ext_t_m = np.zeros(3, dtype=np.float64) if ext_torque_m is None else np.asarray(ext_torque_m, dtype=np.float64)
            f_free_tot = (
                bd_m.total_force_world + bd_p.total_force_world + bd_s.total_force_world
                + ext_f_m + np.array([0.0, 0.0, -m_tot * g_w], dtype=np.float64)
            )
            t_free_tot = (
                bd_m.total_torque_world + _cross3(xipos_m - x_com_w, bd_m.total_force_world)
                + _cross3(xipos_core - x_com_w, np.array([0.0, 0.0, -m_m * g_w]))
                + bd_p.total_torque_world + _cross3(xipos_p - x_com_w, bd_p.total_force_world + np.array([0.0, 0.0, -m_p * g_w]))
                + bd_s.total_torque_world + _cross3(xipos_s - x_com_w, bd_s.total_force_world + np.array([0.0, 0.0, -m_s * g_w]))
                + ext_t_m + _cross3(xipos_m - x_com_w, ext_f_m)
            )
            zero3 = np.zeros(3, dtype=np.float64)
            ma_m, ia_m, aw_m, _, warea_m = getattr(bd_m, '_am_data', (zero3, zero3, zero3, 0.0, 0.0))
            ma_p, ia_p, aw_p, _, warea_p = getattr(bd_p, '_am_data', (zero3, zero3, zero3, 0.0, 0.0))
            ma_s, ia_s, aw_s, _, warea_s = getattr(bd_s, '_am_data', (zero3, zero3, zero3, 0.0, 0.0))
            w_tot = warea_m + warea_p + warea_s
            aw_tot = (warea_m * aw_m + warea_p * aw_p + warea_s * aw_s) / w_tot if w_tot > 1e-9 else zero3

            r_m_b = rot_m.T @ (xipos_core - x_com_w)
            r_p_b = rot_m.T @ (xipos_p - x_com_w)
            r_s_b = rot_m.T @ (xipos_s - x_com_w)

            def _par_scalar(mv: float, rv: np.ndarray) -> np.ndarray:
                return np.array([mv * (rv[1]**2 + rv[2]**2), mv * (rv[0]**2 + rv[2]**2), mv * (rv[0]**2 + rv[1]**2)], dtype=np.float64)

            def _par_vec(mv: np.ndarray, rv: np.ndarray) -> np.ndarray:
                return np.array([mv[2] * rv[1]**2 + mv[1] * rv[2]**2, mv[2] * rv[0]**2 + mv[0] * rv[2]**2, mv[1] * rv[0]**2 + mv[0] * rv[1]**2], dtype=np.float64)

            i_core_b = np.zeros(3, dtype=np.float64)
            for cb in core_bids:
                mc = float(self.model.body_mass[cb])
                rc_b = rot_m.T @ (self.data.xipos[cb] - x_com_w)
                i_core_b += np.asarray(self.model.body_inertia[cb], dtype=np.float64) + _par_scalar(mc, rc_b)

            i_tot_b = (
                i_core_b
                + np.asarray(self.model.body_inertia[bid_p], dtype=np.float64)
                + np.asarray(self.model.body_inertia[bid_s], dtype=np.float64)
                + _par_scalar(m_p, r_p_b) + _par_scalar(m_s, r_s_b)
            )
            ma_tot = ma_m + ma_p + ma_s
            ia_tot = ia_m + ia_p + ia_s + _par_vec(ma_m, r_m_b) + _par_vec(ma_p, r_p_b) + _par_vec(ma_s, r_s_b)

            a_veh_b = (rot_m.T @ f_free_tot - m_tot * (rot_m.T @ aw_tot)) / np.maximum(m_tot + ma_tot, 1e-6)
            alpha_veh_b = (rot_m.T @ t_free_tot) / np.maximum(i_tot_b + ia_tot, 1e-6)

            for bd_i, ma_i, ia_i, aw_i, r_i_b in (
                (bd_m, ma_m, ia_m, aw_m, r_m_b),
                (bd_p, ma_p, ia_p, aw_p, r_p_b),
                (bd_s, ma_s, ia_s, aw_s, r_s_b),
            ):
                if float(np.sum(ma_i) + np.sum(ia_i)) <= 0.0:
                    continue
                a_i_rel_b = a_veh_b + _cross3(alpha_veh_b, r_i_b) + rot_m.T @ (aw_tot - aw_i)
                f_am_in = rot_m @ (-ma_i * a_i_rel_b)
                t_am_in = rot_m @ (-ia_i * alpha_veh_b)
                bd_i.added_mass_force_world = bd_i.added_mass_force_world + f_am_in
                bd_i.added_mass_torque_world = bd_i.added_mass_torque_world + t_am_in
                bd_i.total_force_world = bd_i.total_force_world + f_am_in
                bd_i.total_torque_world = bd_i.total_torque_world + t_am_in

            if update_stride_state:
                self._prev_hydro_f = dict(self._curr_hydro_f) if self._curr_hydro_f else {
                    bid_m: np.concatenate([bd_m.total_force_world, bd_m.total_torque_world]),
                    bid_p: np.concatenate([bd_p.total_force_world, bd_p.total_torque_world]),
                    bid_s: np.concatenate([bd_s.total_force_world, bd_s.total_torque_world]),
                }
                self._curr_hydro_f = {
                    bid_m: np.concatenate([bd_m.total_force_world, bd_m.total_torque_world]),
                    bid_p: np.concatenate([bd_p.total_force_world, bd_p.total_torque_world]),
                    bid_s: np.concatenate([bd_s.total_force_world, bd_s.total_torque_world]),
                }

            # Also assemble whole-vehicle combined breakdown referred to main-hull CoM for telemetry
            tot_vol = bd_m.submerged_volume_m3 + bd_p.submerged_volume_m3 + bd_s.submerged_volume_m3
            tot_area = bd_m.wetted_area_m2 + bd_p.wetted_area_m2 + bd_s.wetted_area_m2
            if tot_vol > 1e-9:
                cob_w = (
                    bd_m.submerged_volume_m3 * bd_m.centre_of_buoyancy_world
                    + bd_p.submerged_volume_m3 * bd_p.centre_of_buoyancy_world
                    + bd_s.submerged_volume_m3 * bd_s.centre_of_buoyancy_world
                ) / tot_vol
            else:
                cob_w = bd_m.centre_of_buoyancy_world.copy()
            cob_b = rot_m.T @ (cob_w - pos_m)

            # Transfer sponson moments about main CoM xipos_m for vehicle-level sum
            arm_p = xipos_p - xipos_m
            arm_s = xipos_s - xipos_m

            def comb(f_attr: str, t_attr: str) -> tuple[np.ndarray, np.ndarray]:
                fp = getattr(bd_p, f_attr)
                fs = getattr(bd_s, f_attr)
                fm = getattr(bd_m, f_attr)
                tm = getattr(bd_m, t_attr)
                tp = getattr(bd_p, t_attr) + _cross3(arm_p, fp)
                ts = getattr(bd_s, t_attr) + _cross3(arm_s, fs)
                return fm + fp + fs, tm + tp + ts

            b_f, b_t = comb('buoyancy_force_world', 'buoyancy_torque_world')
            r_f, r_t = comb('resistance_force_world', 'resistance_torque_world')
            l_f, l_t = comb('dynamic_lift_force_world', 'dynamic_lift_torque_world')
            a_f, a_t = comb('added_mass_force_world', 'added_mass_torque_world')
            d_f, d_t = comb('damping_force_world', 'damping_torque_world')
            w_f, w_t = comb('wave_force_world', 'wave_torque_world')

            tot_gross = (
                self.hull_bundle.main_hull.mesh.gross_volume_m3
                + self.hull_bundle.port_sponson.mesh.gross_volume_m3
                + self.hull_bundle.stbd_sponson.mesh.gross_volume_m3
            )
            self.last_hydro = HydroBreakdown(
                submerged_volume_m3=tot_vol,
                wetted_area_m2=tot_area,
                centre_of_buoyancy_world=cob_w,
                centre_of_buoyancy_body=cob_b,
                waterline_z_world_mean=bd_m.waterline_z_world_mean,
                draft_m=max(bd_m.draft_m, bd_p.draft_m, bd_s.draft_m),
                freeboard_min_m=bd_m.freeboard_min_m,
                submergence_ratio=float(np.clip(tot_vol / max(tot_gross, 1e-6), 0.0, 1.0)),
                ground_clearance_m=bd_m.ground_clearance_m,
                mean_water_depth_m=bd_m.mean_water_depth_m,
                buoyancy_force_world=b_f,
                buoyancy_torque_world=b_t,
                resistance_force_world=r_f,
                resistance_torque_world=r_t,
                dynamic_lift_force_world=l_f,
                dynamic_lift_torque_world=l_t,
                added_mass_force_world=a_f,
                added_mass_torque_world=a_t,
                damping_force_world=d_f,
                damping_torque_world=d_t,
                wave_force_world=w_f,
                wave_torque_world=w_t,
                total_force_world=b_f + r_f + l_f + a_f + d_f + w_f,
                total_torque_world=b_t + r_t + l_t + a_t + d_t + w_t,
                munk_torque_body=rot_m.T @ (
                    rot_m @ bd_m.munk_torque_body
                    + rot_p @ bd_p.munk_torque_body
                    + rot_s @ bd_s.munk_torque_body
                ),
                component_loads={
                    'main_hull': {'submerged_volume_m3': round(bd_m.submerged_volume_m3, 5), 'buoyancy_z_n': round(float(bd_m.buoyancy_force_world[2]), 2)},
                    'sponson_port': {'submerged_volume_m3': round(bd_p.submerged_volume_m3, 5), 'buoyancy_z_n': round(float(bd_p.buoyancy_force_world[2]), 2)},
                    'sponson_stbd': {'submerged_volume_m3': round(bd_s.submerged_volume_m3, 5), 'buoyancy_z_n': round(float(bd_s.buoyancy_force_world[2]), 2)},
                },
            )

    def control_surface_telemetry(self) -> dict[str, Any]:
        """Commanded vs achieved MuJoCo joint positions/rates and limits for all primary/reverse surfaces."""
        q_ail_p, qd_ail_p = self.joint('aileron_port_hinge')
        q_ail_s, qd_ail_s = self.joint('aileron_stbd_hinge')
        q_elev, qd_elev = self.joint('elevator_hinge')
        q_rud, qd_rud = self.joint('rudder_hinge')
        q_rev_p, qd_rev_p = self.joint('reverse_bucket_port_hinge')
        q_rev_s, qd_rev_s = self.joint('reverse_bucket_stbd_hinge')
        ail_eff_deg = 0.5 * (math.degrees(q_ail_s) - math.degrees(q_ail_p))
        ail_rate_deg_s = 0.5 * (math.degrees(qd_ail_s) - math.degrees(qd_ail_p))
        rev_p_deg = math.degrees(q_rev_p)
        rev_s_deg = math.degrees(q_rev_s)
        rev_frac = float(np.clip(0.5 * (rev_p_deg + rev_s_deg) / 85.0, 0.0, 1.0))

        out: dict[str, Any] = {
            'rudder': {
                'commanded_deg': round(float(self.command['rudder_deg']), 3),
                'target_deg': round(float(self._targets['rudder_deg']), 3),
                'achieved_deg': round(math.degrees(q_rud), 3),
                'rate_deg_s': round(math.degrees(qd_rud), 2),
                'min_deg': -30.0,
                'max_deg': 30.0,
                'saturated': bool(self._last_servo_saturated.get('rudder', False)),
            },
            'elevator': {
                'commanded_deg': round(float(self.command['elevator_deg']), 3),
                'target_deg': round(float(self._targets['elevator_deg']), 3),
                'achieved_deg': round(math.degrees(q_elev), 3),
                'rate_deg_s': round(math.degrees(qd_elev), 2),
                'min_deg': -20.0,
                'max_deg': 20.0,
                'saturated': bool(self._last_servo_saturated.get('elevator', False)),
            },
            'aileron': {
                'commanded_deg': round(float(self.command['aileron_deg']), 3),
                'target_deg': round(float(self._targets['aileron_deg']), 3),
                'achieved_deg': round(ail_eff_deg, 3),
                'port_achieved_deg': round(math.degrees(q_ail_p), 3),
                'stbd_achieved_deg': round(math.degrees(q_ail_s), 3),
                'rate_deg_s': round(ail_rate_deg_s, 2),
                'min_deg': -25.0,
                'max_deg': 25.0,
                'saturated': bool(
                    self._last_servo_saturated.get('aileron_port', False)
                    or self._last_servo_saturated.get('aileron_stbd', False)
                ),
            },
            'reverse_bucket': {
                'commanded_frac': round(float(self.command['reverse_bucket']), 4),
                'target_frac': round(float(self._targets['reverse_bucket']), 4),
                'achieved_frac': round(rev_frac, 4),
                'port_achieved_deg': round(rev_p_deg, 3),
                'stbd_achieved_deg': round(rev_s_deg, 3),
                'rate_deg_s': round(0.5 * (math.degrees(qd_rev_p) + math.degrees(qd_rev_s)), 2),
                'min_deg': 0.0,
                'max_deg': 85.0,
                'saturated': bool(
                    self._last_servo_saturated.get('reverse_bucket_port', False)
                    or self._last_servo_saturated.get('reverse_bucket_stbd', False)
                ),
            },
        }
        if self.profile is not None:
            for surf, anames in (
                ('rudder', ('rudder_servo',)),
                ('elevator', ('elevator_servo',)),
                ('aileron', ('aileron_port_servo', 'aileron_stbd_servo')),
                ('reverse_bucket', ('reverse_bucket_port_servo', 'reverse_bucket_stbd_servo')),
            ):
                loads = [abs(float(self._act_load_nm.get(an, 0.0))) for an in anames]
                peaks = [float(self.profile['_env'][an]['peak_nm']) for an in anames if an in self.profile['_env']]
                if peaks:
                    out[surf]['load_nm'] = round(max(loads), 2)
                    out[surf]['peak_nm'] = round(min(peaks), 2)
                    out[surf]['load_pct'] = round(100.0 * max(loads) / max(min(peaks), 1e-6), 1)
            if self.profile.get('skis'):
                q_sp, qd_sp = self.joint('ski_port_incidence')
                q_ss, qd_ss = self.joint('ski_stbd_incidence')
                env_s = self.profile['_ski_env']
                j0, j1 = (float(v) for v in self.profile['skis']['joint_range_deg'])
                lp = float(self._act_load_nm.get('ski_port_actuator', 0.0))
                ls = float(self._act_load_nm.get('ski_stbd_actuator', 0.0))
                pk = max(float(env_s['peak_nm']), 1e-6)
                out['skis'] = {
                    'collective_commanded_deg': round(float(self.command.get('ski_incidence_deg', 0.0)), 3),
                    'differential_commanded_deg': round(float(self.command.get('ski_differential_deg', 0.0)), 3),
                    'collective_target_deg': round(float(self._targets.get('ski_incidence_deg', 0.0)), 3),
                    'differential_target_deg': round(float(self._targets.get('ski_differential_deg', 0.0)), 3),
                    'port_target_deg': round(math.degrees(float(self._act_target_rad.get('ski_port_actuator', q_sp))), 3),
                    'stbd_target_deg': round(math.degrees(float(self._act_target_rad.get('ski_stbd_actuator', q_ss))), 3),
                    'port_achieved_deg': round(math.degrees(q_sp), 3),
                    'stbd_achieved_deg': round(math.degrees(q_ss), 3),
                    'port_rate_deg_s': round(math.degrees(qd_sp), 2),
                    'stbd_rate_deg_s': round(math.degrees(qd_ss), 2),
                    'port_load_nm': round(lp, 2),
                    'stbd_load_nm': round(ls, 2),
                    'rated_nm': round(float(env_s['rated_nm']), 2),
                    'peak_nm': round(pk, 2),
                    'port_load_pct': round(100.0 * abs(lp) / pk, 1),
                    'stbd_load_pct': round(100.0 * abs(ls) / pk, 1),
                    'port_saturated': bool(self._last_servo_saturated.get('ski_port', False)),
                    'stbd_saturated': bool(self._last_servo_saturated.get('ski_stbd', False)),
                    'saturated': bool(self._last_servo_saturated.get('ski_port', False) or self._last_servo_saturated.get('ski_stbd', False)),
                    'min_deg': j0,
                    'max_deg': j1,
                }
            if self.profile.get('aft_ski'):
                q_sa, qd_sa = self.joint('ski_aft_incidence')
                env_a = self.profile['_aft_ski_env']
                j0a, j1a = (float(v) for v in self.profile['aft_ski']['joint_range_deg'])
                la = float(self._act_load_nm.get('ski_aft_actuator', 0.0))
                pka = max(float(env_a['peak_nm']), 1e-6)
                out['aft_ski'] = {
                    'commanded_deg': round(float(self.command.get('aft_ski_incidence_deg', 0.0)), 3),
                    'target_deg': round(float(self._targets.get('aft_ski_incidence_deg', 0.0)), 3),
                    'achieved_deg': round(math.degrees(q_sa), 3),
                    'rate_deg_s': round(math.degrees(qd_sa), 2),
                    'load_nm': round(la, 2),
                    'peak_nm': round(pka, 2),
                    'load_pct': round(100.0 * abs(la) / pka, 1),
                    'saturated': bool(self._last_servo_saturated.get('ski_aft', False)),
                    'min_deg': j0a,
                    'max_deg': j1a,
                }
            q_fp, qd_fp = self.joint('sponson_port_flex_z')
            q_fs, qd_fs = self.joint('sponson_stbd_flex_z')
            out['sponson_flex'] = {
                'port_stroke_m': round(float(q_fp), 5),
                'stbd_stroke_m': round(float(q_fs), 5),
                'port_rate_mps': round(float(qd_fp), 4),
                'stbd_rate_mps': round(float(qd_fs), 4),
                'min_m': -0.06,
                'max_m': 0.06,
            }
            out['fan_rotors'] = {
                'port_rpm': round(float(self.last_fan_rpm[0]), 1),
                'stbd_rpm': round(float(self.last_fan_rpm[1]), 1),
                'port_thrust_n': round(float(self.last_thrust_per_fan_n[0]), 2),
                'stbd_thrust_n': round(float(self.last_thrust_per_fan_n[1]), 2),
            }
            out['dof_count'] = int(self.model.nv)
            if not self._last_ecu_telemetry:
                self._effective_command()
            out['ecu'] = copy.deepcopy(self._last_ecu_telemetry)
        return out

    def step(self) -> None:
        """Advance coupled SWE/wave field and 400 Hz MuJoCo rigid-body step."""
        d = self.data
        dt = float(self.model.opt.timestep)
        t_pre = float(d.time)
        bid_af = self.bids['airframe']

        # Slew control targets smoothly toward held commands and clear external/joint forces
        self._slew_targets(dt)
        d.qfrc_applied[:] = 0.0
        d.xfrc_applied[:] = 0.0

        _, _, rot_af, vel_af_w, _, _, _ = _body_state(d, bid_af)
        u_rel = float((rot_af.T @ (vel_af_w - self.wind))[0])
        self._apply_actuator_controls(u_rel)

        # Compute aerodynamic (per-surface local airflow) + ducted-fan propulsion forces
        # from achieved MuJoCo joint positions & rotor angular speeds before virtual-mass hydro solve
        f_ap, m_ap = self._compute_aero_and_propulsion()
        ski_w = self._ski_wrenches(t_pre) if self.profile is not None else []
        f_ext, m_ext = f_ap, m_ap
        if ski_w:
            # Ski loads join the external wrench used for the hull's added-mass coupling (about airframe xipos)
            xi_af = d.xipos[bid_af]
            xi0, xi1, xi2 = float(xi_af[0]), float(xi_af[1]), float(xi_af[2])
            f_ext = np.asarray(f_ap, dtype=np.float64).copy()
            m_ext = np.asarray(m_ap, dtype=np.float64).copy()
            for bid_s, f_s, m_s in ski_w:
                f_ext += f_s
                xp = d.xipos[bid_s]
                rx, ry, rz = float(xp[0]) - xi0, float(xp[1]) - xi1, float(xp[2]) - xi2
                fx, fy, fz = float(f_s[0]), float(f_s[1]), float(f_s[2])
                m_ext[0] += float(m_s[0]) + (ry * fz - rz * fy)
                m_ext[1] += float(m_s[1]) + (rz * fx - rx * fz)
                m_ext[2] += float(m_s[2]) + (rx * fy - ry * fx)
        self._last_ext_force_m = np.asarray(f_ext, dtype=np.float64).copy()
        self._last_ext_torque_m = np.asarray(m_ext, dtype=np.float64).copy()

        # Evaluate hydrodynamic forces at current d.time (respecting hydro_stride = 4 -> 100 Hz)
        self._evaluate_and_cache_hydro(
            t=t_pre,
            force_eval=(self.step_count == 0),
            ext_force_m=f_ext,
            ext_torque_m=m_ext,
            update_stride_state=True,
        )
        if self.last_hydro is not None:
            self.last_munk_moment_nm = self._last_aero_munk_nm + self.last_hydro.munk_torque_body

        # Interpolate within hydro_stride if > 1 (alpha = 1 when hydro_stride == 1)
        sub_phase = (self.step_count % self.hydro_stride + 1) / float(self.hydro_stride)
        for bid, w_curr in self._curr_hydro_f.items():
            w_prev = self._prev_hydro_f.get(bid, w_curr)
            w_interp = (1.0 - sub_phase) * w_prev + sub_phase * w_curr
            # Safety guard against numerical blowup in extreme crashes
            w_interp[:3] = np.clip(w_interp[:3], -8.0e4, 8.0e4)
            w_interp[3:] = np.clip(w_interp[3:], -8.0e4, 8.0e4)
            d.xfrc_applied[bid] = w_interp

        d.xfrc_applied[bid_af, :3] += f_ap
        d.xfrc_applied[bid_af, 3:] += m_ap
        for bid_s, f_s, m_s in ski_w:
            d.xfrc_applied[bid_s, :3] += f_s
            d.xfrc_applied[bid_s, 3:] += m_s

        # Advance MuJoCo rigid-body integrator and HybridWaterField together
        mj.mj_step(self.model, d)
        self.water_field.step(dt)
        self.step_count += 1
        t_post = float(d.time)

        # Fuel & energy depletion strictly tied to propulsion + servo shaft work
        p_tot_w = float(self.power.get('total_w', 0.0))
        fuel_burn_kg_s = p_tot_w * 1.15e-7
        self.fuel[0] = max(0.0, float(self.fuel[0]) - fuel_burn_kg_s * dt)
        consumed_kwh = float(self.energy.get('consumed_kwh', 0.0)) + p_tot_w * dt / 3_600_000.0
        self.energy['consumed_kwh'] = round(consumed_kwh, 6)
        self.energy['remaining_kwh'] = round(max(0.0, 20.0 - consumed_kwh), 6)
        self.energy['fuel_burn_kg_s'] = round(fuel_burn_kg_s, 6)

        if self.fuel[0] <= 1e-4:
            self.flags.add('FUEL_EXHAUSTED')
        else:
            self.flags.discard('FUEL_EXHAUSTED')
        if not self.mass_register.waterproof:
            self.flags.add('HULL_BREACHED')
        else:
            self.flags.discard('HULL_BREACHED')
        if any(self._last_servo_saturated.values()):
            self.flags.add('SERVO_SATURATED')
        else:
            self.flags.discard('SERVO_SATURATED')

        # Track contacts from the step, then synchronize derived MuJoCo kinematics/velocities/sensors to post-step t_post
        for ci in range(d.ncon):
            cf = np.zeros(6, dtype=np.float64)
            mj.mj_contactForce(self.model, d, ci, cf)
            n_force = float(np.linalg.norm(cf[:3]))
            self.max_impact_n = max(self.max_impact_n, n_force)
            self.max_gear_load_n = self.max_impact_n
        mj.mj_forward(self.model, d)
        self.record_capsize()
        alt = float(d.xpos[bid_af, 2])
        self.max_alt = max(self.max_alt, alt)

        # Couple simulated vessel motion -> SWE momentum & Kelvin wake + whirlpool/bilge status
        bid_m = bid_af
        pos_m = d.xpos[bid_m]
        rot_m = d.xmat[bid_m].reshape(3, 3)
        vel_m = np.zeros(6, dtype=np.float64)
        mj.mj_objectVelocity(self.model, d, mj.mjtObj.mjOBJ_BODY, bid_m, vel_m, 0)
        heading_rad = math.atan2(float(rot_m[1, 0]), float(rot_m[0, 0]))
        if self.last_hydro is not None:
            hydro_react_xy = (
                float(self.last_hydro.resistance_force_world[0] + self.last_hydro.dynamic_lift_force_world[0] + self.last_hydro.damping_force_world[0]),
                float(self.last_hydro.resistance_force_world[1] + self.last_hydro.dynamic_lift_force_world[1] + self.last_hydro.damping_force_world[1]),
            )
            draft_now = float(self.last_hydro.draft_m)
            sub_vol_now = float(self.last_hydro.submerged_volume_m3)
        else:
            hydro_react_xy = (0.0, 0.0)
            draft_now = 0.0
            sub_vol_now = 0.0
        self.water_field.apply_vessel_disturbance(
            x=float(pos_m[0]),
            y=float(pos_m[1]),
            heading_rad=heading_rad,
            vx_world=float(vel_m[3]),
            vy_world=float(vel_m[4]),
            heave_rate_mps=float(vel_m[5]),
            draft_m=draft_now,
            submerged_vol_m3=sub_vol_now,
            hydro_reaction_xy=hydro_react_xy,
            fan_thrust_n=float(self.last_thrust_per_fan_n[0] + self.last_thrust_per_fan_n[1]),
            dt=dt,
            t_s=t_post,
        )
        self._last_whirlpool_hazard = (
            self.world.whirlpool_hazard_at(float(pos_m[0]), float(pos_m[1]), config=self.water_config)
            if hasattr(self.world, 'whirlpool_hazard_at')
            else {}
        )
        self._update_bilge_flooding(dt, rot_m)
        # Mark snapshot hydro stale so physical_snapshot() / ground_clearance() refresh lazily at post-step t_post (zero 1-step lag without 400 Hz re-evaluation)
        self._hydro_snapshot_dirty = True

    def _ensure_hydro_snapshot_fresh(self) -> None:
        if not self._hydro_snapshot_dirty:
            return
        self._evaluate_and_cache_hydro(
            t=float(self.data.time),
            force_eval=True,
            ext_force_m=self._last_ext_force_m,
            ext_torque_m=self._last_ext_torque_m,
            update_stride_state=False,
        )
        if self.last_hydro is not None:
            self.last_munk_moment_nm = self._last_aero_munk_nm + self.last_hydro.munk_torque_body
        self._hydro_snapshot_dirty = False

    def _update_bilge_flooding(self, dt: float, rot_m: np.ndarray) -> None:
        """Progressive Torricelli water ingress when hull waterproof seal is disabled."""
        if self.mass_register.waterproof or self.last_hydro is None:
            return
        if self.last_hydro.submerged_volume_m3 <= 1e-4 or self.last_hydro.mean_water_depth_m <= 0.05:
            return
        rho_w = float(self.water_config.rho_water_kg_m3)
        enclosed_vol = float(
            self.hull_bundle.main_hull.mesh.gross_volume_m3
            + self.hull_bundle.port_sponson.mesh.gross_volume_m3
            + self.hull_bundle.stbd_sponson.mesh.gross_volume_m3
        )
        flood_cap_kg = 0.92 * enclosed_vol * rho_w
        if self.mass_register.flood_water_kg >= flood_cap_kg - 1e-4:
            return
        roll_deg = float(Rotation.from_matrix(rot_m).as_euler('xyz', degrees=True)[0])
        in_core = bool(self._last_whirlpool_hazard.get('in_core', False))
        h_seam = max(0.08, float(self.last_hydro.draft_m))
        overtop = (
            max(0.0, 0.14 - float(self.last_hydro.freeboard_min_m))
            + 0.55 * max(0.0, abs(roll_deg) - 10.0) / 30.0
            + (0.45 if in_core else 0.0)
        )
        dm_dt = rho_w * 0.095 * math.sqrt(2.0 * G_SI * max(h_seam + overtop, 0.02))
        new_flood = min(flood_cap_kg, float(self.mass_register.flood_water_kg) + dm_dt * dt)
        self.mass_register.flood_water_kg = new_flood
        if abs(new_flood - self._last_applied_flood_kg) >= 8.0 or (
            new_flood >= flood_cap_kg - 1e-3 and abs(new_flood - self._last_applied_flood_kg) > 1e-3
        ):
            self._apply_mass_to_mujoco()

    def attachment_loads(self) -> dict[str, Any]:
        """Read physical joint forces & torques on port/stbd sponson hangers from MuJoCo sensors."""
        out = {}
        for side in ('port', 'stbd'):
            f_slice = self._sensor_slices.get(f'sponson_{side}_force')
            t_slice = self._sensor_slices.get(f'sponson_{side}_torque')
            f_vec = self.data.sensordata[f_slice[0]:f_slice[0] + f_slice[1]] if f_slice else np.zeros(3)
            t_vec = self.data.sensordata[t_slice[0]:t_slice[0] + t_slice[1]] if t_slice else np.zeros(3)
            out[f'sponson_{side}'] = {
                'force_n': [round(float(x), 3) for x in f_vec],
                'torque_nm': [round(float(x), 3) for x in t_vec],
            }
        return out

    def ground_clearance(self) -> float | None:
        self._ensure_hydro_snapshot_fresh()
        if self.last_hydro is not None:
            return float(self.last_hydro.ground_clearance_m)
        bid = self.bids['airframe']
        pos = self.data.xpos[bid]
        return float(pos[2] - self.world.terrain_z(float(pos[0]), float(pos[1])))

    def joint(self, name: str) -> tuple[float, float]:
        jid = mj.mj_name2id(self.model, mj.mjtObj.mjOBJ_JOINT, name)
        if jid < 0:
            return 0.0, 0.0
        qadr = int(self.model.jnt_qposadr[jid])
        dadr = int(self.model.jnt_dofadr[jid])
        return float(self.data.qpos[qadr]), float(self.data.qvel[dadr])

    def mass_properties(self) -> dict[str, Any]:
        agg = self.mass_register.aggregate(include_sponsons=True)
        enclosed_vol = float(
            self.hull_bundle.main_hull.mesh.gross_volume_m3
            + self.hull_bundle.port_sponson.mesh.gross_volume_m3
            + self.hull_bundle.stbd_sponson.mesh.gross_volume_m3
        )
        max_buoy_kg = enclosed_vol * float(self.water_config.rho_water_kg_m3)
        agg['mujoco_total_mass_kg'] = round(float(np.sum(self.model.body_mass)), 4)
        agg['enclosed_volume_m3'] = round(enclosed_vol, 5)
        agg['max_buoyancy_kg'] = round(max_buoy_kg, 2)
        agg['reserve_buoyancy_kg'] = round(max_buoy_kg - float(agg['total_mass_kg']), 2)
        return agg

    @property
    def provenance(self) -> dict[str, Any]:
        return {
            'revision': 'RC01-LAKE-1',
            'physics_revision': f"ricochet-{self.hull_bundle.variant_id}-{self.SOLVER_VERSION}",
            'render_asset': f"pinned://ricochet/{self.hull_bundle.variant_id}/{self.hull_bundle.main_hull.mesh.geometry_sha256[:12]}",
            'airframe_variant': self.variant,
            'hull_variant': self.hull_bundle.variant_id,
            'hull_provenance': self.hull_bundle.provenance,
            'hull_geometry_sha256': self.hull_bundle.main_hull.mesh.geometry_sha256,
            'pinned_mujoco_meshes': self._pinned_mujoco_meshes,
            'solver_version': self.SOLVER_VERSION,
            'model_xml_sha256': self._model_xml_sha256,
            'calibration': self.calibration.to_dict(),
        }

    def verify_pinned_geometry(self) -> dict[str, Any]:
        """Verify MuJoCo collision meshes match the hydrodynamic hull/sponson/surface meshes in body frame."""
        checks = {}
        mapping: dict[str, tuple[str, Any, np.ndarray, str]] = {
            'main_hull_mesh': ('main_hull_geom', self.hull_bundle.main_hull.mesh, np.zeros(3), 'airframe'),
            'sponson_port_mesh': ('sponson_port_geom', self.hull_bundle.port_sponson.mesh, np.zeros(3), 'sponson_port'),
            'sponson_stbd_mesh': ('sponson_stbd_geom', self.hull_bundle.stbd_sponson.mesh, np.zeros(3), 'sponson_stbd'),
        }
        for part_key, spec in getattr(self.hull_bundle, 'airframe_meshes', {}).items():
            if spec.get('pin_to_mujoco'):
                mapping[f'{part_key}_mesh'] = (
                    f'{part_key}_geom',
                    spec['mesh'],
                    np.asarray(spec.get('offset', [0.0, 0.0, 0.0]), dtype=np.float64),
                    str(spec.get('body', 'airframe')),
                )
        for mesh_name, (geom_name, wmesh, expected_off, body_name) in mapping.items():
            mid = mj.mj_name2id(self.model, mj.mjtObj.mjOBJ_MESH, mesh_name)
            gid = mj.mj_name2id(self.model, mj.mjtObj.mjOBJ_GEOM, geom_name)
            if mid < 0 or gid < 0:
                raise RuntimeError(f'MuJoCo model is missing pinned mesh/geom asset {mesh_name!r}/{geom_name!r}')
            vadr = int(self.model.mesh_vertadr[mid])
            vnum = int(self.model.mesh_vertnum[mid])
            fnum = int(self.model.mesh_facenum[mid])
            mj_verts = self.model.mesh_vert[vadr:vadr + vnum]
            gq = self.model.geom_quat[gid]  # w, x, y, z
            gp = self.model.geom_pos[gid]
            bpos = np.asarray(CHILD_BODY_POS_BY_NAME.get(body_name, (0.0, 0.0, 0.0)), dtype=np.float64)
            mj_body = Rotation.from_quat([gq[1], gq[2], gq[3], gq[0]]).apply(mj_verts) + bpos + gp - expected_off
            vmin_err = float(np.max(np.abs(mj_body.min(axis=0) - wmesh.vertices.min(axis=0))))
            vmax_err = float(np.max(np.abs(mj_body.max(axis=0) - wmesh.vertices.max(axis=0))))
            checks[mesh_name] = {
                'pinned': (vnum == wmesh.vertices.shape[0] and fnum == wmesh.faces.shape[0] and vmin_err < 1e-4 and vmax_err < 1e-4),
                'body': body_name,
                'vertices': vnum,
                'faces': fnum,
                'geometry_sha256': wmesh.geometry_sha256,
                'bbox_max_err_m': round(max(vmin_err, vmax_err), 6),
            }
        return checks

    def record_capsize(self) -> bool:
        """Latch inversion from the solver's body-up axis without changing the plant."""
        up_z = float(self.data.xmat[self.bids['airframe']].reshape(3, 3)[2, 2])
        if self.capsized or up_z >= 0.0:
            return False
        self.capsized = True
        self.flags.add('CAPSIZED')
        self.events.append(dict(event='capsize', t_s=float(self.data.time), body_up_z=up_z))
        return True

    def visual_geometry(self) -> dict[str, Any]:
        """Export the exact physics-pinned mesh triangles + structural appendages for Three.js rendering."""
        def _mesh_dict(
            body_name: str,
            wmesh,
            color: str,
            *,
            part_name: str | None = None,
            material_role: str = 'hull_default',
            offset: list[float] | None = None,
            pinned: bool = True,
        ) -> dict[str, Any]:
            vis_v = getattr(wmesh, '_visual_vertices', None)
            vis_f = getattr(wmesh, '_visual_faces', None)
            vis_n = getattr(wmesh, '_visual_normals', None)
            vis_c = getattr(wmesh, '_visual_colors_rgb', None)
            use_v = vis_v if vis_v is not None else wmesh.vertices
            use_f = vis_f if vis_f is not None else wmesh.faces
            vc = vis_c if vis_c is not None else getattr(wmesh, '_vertex_colors_rgb', None)
            out = {
                'body': body_name,
                'name': part_name or wmesh.name,
                'sha256': wmesh.geometry_sha256,
                'vertices': np.round(use_v, 4).ravel().tolist(),
                'faces': use_f.astype(int).ravel().tolist(),
                'color': color,
                'material_role': material_role,
                'offset': offset or [0.0, 0.0, 0.0],
                'pinned': bool(pinned),
            }
            if vc is not None:
                out['vertex_colors'] = np.round(vc, 3).ravel().tolist()
            if vis_n is not None:
                out['normals'] = np.round(vis_n, 4).ravel().tolist()
            return out

        role_colors = {
            'carbon_satin': '#1e232a',
            'vtx_gold': '#f4b41a',
            'titanium_strut': '#8b95a5',
            'canopy_glass': '#385873',
            'cockpit_detail': '#171b22',
            'avionics_glow': '#38bdf8',
            'fan_rotor': '#64748b',
        }
        airframe_meshes = getattr(self.hull_bundle, 'airframe_meshes', {})
        if airframe_meshes:
            meshes = [
                _mesh_dict('airframe', self.hull_bundle.main_hull.mesh, role_colors['carbon_satin'], part_name='main_hull', material_role='carbon_satin', pinned=True),
                _mesh_dict('sponson_port', self.hull_bundle.port_sponson.mesh, role_colors['carbon_satin'], part_name='sponson_port', material_role='carbon_satin', pinned=True),
                _mesh_dict('sponson_stbd', self.hull_bundle.stbd_sponson.mesh, role_colors['carbon_satin'], part_name='sponson_stbd', material_role='carbon_satin', pinned=True),
            ]
            for part_key, spec in airframe_meshes.items():
                role = str(spec.get('material_role', 'carbon_satin'))
                bname = str(spec.get('body', 'airframe'))
                raw_off = [float(x) for x in spec.get('offset', [0.0, 0.0, 0.0])]
                if bname == 'airframe':
                    local_off = raw_off
                else:
                    bpos = CHILD_BODY_POS_BY_NAME.get(bname, (0.0, 0.0, 0.0))
                    local_off = [round(raw_off[0] - bpos[0], 5), round(raw_off[1] - bpos[1], 5), round(raw_off[2] - bpos[2], 5)]
                meshes.append(
                    _mesh_dict(
                        bname,
                        spec['mesh'],
                        role_colors.get(role, '#1e232a'),
                        part_name=part_key,
                        material_role=role,
                        offset=local_off,
                        pinned=bool(spec.get('pin_to_mujoco', False)),
                    )
                )
            if self.profile is not None:
                from vtx.ricochet.concept_a_builder import (
                    _part_tuple_to_watertight_mesh,
                    build_profile_ski_mesh,
                    build_profile_ski_strut_mesh,
                )
                if self.profile.get('skis'):
                    ski = self.profile['skis']
                    pv = [float(x) for x in ski['pivot_in_sponson_m']]
                    strut_cfg = ski.get('strut') or {}
                    anchor_x = float(np.clip(pv[0], -0.45, 0.52))
                    anchor = (anchor_x, 0.0, -0.10)
                    aft_brace = (anchor_x - 0.50, 0.0, -0.10) if abs(pv[0] - anchor_x) > 0.12 or pv[2] < -0.25 else None
                    ski_part = build_profile_ski_mesh(ski)
                    strut_part = build_profile_ski_strut_mesh(
                        pv, anchor,
                        chord_m=float(strut_cfg.get('chord_m', 0.18)),
                        thickness_m=float(strut_cfg.get('thickness_m', 0.036)),
                        aft_brace_anchor=aft_brace,
                    )
                    for side in ('port', 'stbd'):
                        ski_wm = _part_tuple_to_watertight_mesh(f'ski_{side}', ski_part, source_id=f'profile:{self.profile_id}')
                        strut_wm = _part_tuple_to_watertight_mesh(f'ski_strut_{side}', strut_part, source_id=f'profile:{self.profile_id}')
                        meshes.append(_mesh_dict(
                            f'ski_{side}', ski_wm, role_colors['carbon_satin'],
                            part_name=f'ski_{side}', material_role='carbon_satin', offset=[0.0, 0.0, 0.0], pinned=False,
                        ))
                        meshes.append(_mesh_dict(
                            f'sponson_{side}', strut_wm, role_colors['titanium_strut'],
                            part_name=f'ski_strut_{side}', material_role='titanium_strut', offset=[0.0, 0.0, 0.0], pinned=False,
                        ))
                if self.profile.get('aft_ski'):
                    aski = self.profile['aft_ski']
                    pva = [float(x) for x in aski['pivot_in_airframe_m']]
                    strut_a = aski.get('strut') or {}
                    anchor_a = (pva[0], pva[1], float(strut_a.get('anchor_z_airframe_m', 0.36)))
                    aft_part = build_profile_ski_mesh(aski)
                    aft_strut_part = build_profile_ski_strut_mesh(
                        pva, anchor_a,
                        chord_m=float(strut_a.get('chord_m', 0.16)),
                        thickness_m=float(strut_a.get('thickness_m', 0.030)),
                        aft_brace_anchor=(pva[0] + 0.30, pva[1], anchor_a[2] - 0.04),
                    )
                    aft_wm = _part_tuple_to_watertight_mesh('ski_aft', aft_part, source_id=f'profile:{self.profile_id}')
                    aft_st_wm = _part_tuple_to_watertight_mesh('ski_strut_aft', aft_strut_part, source_id=f'profile:{self.profile_id}')
                    meshes.append(_mesh_dict(
                        'ski_aft', aft_wm, role_colors['carbon_satin'],
                        part_name='ski_aft', material_role='carbon_satin', offset=[0.0, 0.0, 0.0], pinned=False,
                    ))
                    meshes.append(_mesh_dict(
                        'airframe', aft_st_wm, role_colors['titanium_strut'],
                        part_name='ski_strut_aft', material_role='titanium_strut', offset=[0.0, 0.0, 0.0], pinned=False,
                    ))
            boxes = []
        else:
            meshes = [
                _mesh_dict('airframe', self.hull_bundle.main_hull.mesh, '#dfe7ee'),
                _mesh_dict('sponson_port', self.hull_bundle.port_sponson.mesh, '#ff7a18'),
                _mesh_dict('sponson_stbd', self.hull_bundle.stbd_sponson.mesh, '#ff7a18'),
            ]
            boxes = [
                {'body': 'airframe', 'name': 'wing_port', 'pos': [0.02, 2.80, 1.15], 'half': [0.75, 2.00, 0.06], 'euler_deg': [2.0, 0.0, 0.0], 'color': '#cfd9e2'},
                {'body': 'airframe', 'name': 'wing_stbd', 'pos': [0.02, -2.80, 1.15], 'half': [0.75, 2.00, 0.06], 'euler_deg': [-2.0, 0.0, 0.0], 'color': '#cfd9e2'},
                {'body': 'airframe', 'name': 'tail_pylon', 'pos': [-2.18, 0.0, 1.66], 'half': [0.46, 0.10, 0.68], 'euler_deg': [0.0, -28.0, 0.0], 'color': '#3a4654'},
                {'body': 'airframe', 'name': 'h_tail', 'pos': [-2.62, 0.0, 2.28], 'half': [0.36, 1.25, 0.05], 'euler_deg': [0.0, 0.0, 0.0], 'color': '#cfd9e2'},
                {'body': 'airframe', 'name': 'duct_port', 'pos': [-2.22, 1.22, 1.70], 'half': [0.22, 0.32, 0.32], 'euler_deg': [0.0, 0.0, 0.0], 'color': '#f59e0b'},
                {'body': 'airframe', 'name': 'duct_stbd', 'pos': [-2.22, -1.22, 1.70], 'half': [0.22, 0.32, 0.32], 'euler_deg': [0.0, 0.0, 0.0], 'color': '#f59e0b'},
                {'body': 'fan_rotor_port', 'name': 'fan_rotor_port', 'pos': [0.0, 0.0, 0.0], 'half': [0.025, 0.38, 0.05], 'euler_deg': [0.0, 0.0, 0.0], 'color': '#94a3b8'},
                {'body': 'fan_rotor_stbd', 'name': 'fan_rotor_stbd', 'pos': [0.0, 0.0, 0.0], 'half': [0.025, 0.38, 0.05], 'euler_deg': [0.0, 0.0, 0.0], 'color': '#94a3b8'},
                {'body': 'aileron_port', 'name': 'aileron_port', 'pos': [-0.18, 0.0, 0.0], 'half': [0.16, 0.95, 0.03], 'euler_deg': [3.5, 0.0, 5.6], 'color': '#f4b41a'},
                {'body': 'aileron_stbd', 'name': 'aileron_stbd', 'pos': [-0.18, 0.0, 0.0], 'half': [0.16, 0.95, 0.03], 'euler_deg': [-3.5, 0.0, -5.6], 'color': '#f4b41a'},
                {'body': 'elevator', 'name': 'elevator', 'pos': [-0.14, 0.0, 0.0], 'half': [0.13, 1.15, 0.025], 'euler_deg': [0.0, 0.0, 0.0], 'color': '#f4b41a'},
                {'body': 'rudder', 'name': 'rudder', 'pos': [-0.18, 0.0, 0.0], 'half': [0.16, 0.03, 0.52], 'euler_deg': [0.0, -37.2, 0.0], 'color': '#f4b41a'},
                {'body': 'reverse_bucket_port', 'name': 'reverse_bucket_port', 'pos': [-0.14, 0.0, 0.42], 'half': [0.14, 0.36, 0.04], 'euler_deg': [0.0, 0.0, 0.0], 'color': '#8b95a5'},
                {'body': 'reverse_bucket_stbd', 'name': 'reverse_bucket_stbd', 'pos': [-0.14, 0.0, 0.42], 'half': [0.14, 0.36, 0.04], 'euler_deg': [0.0, 0.0, 0.0], 'color': '#8b95a5'},
            ]
            if self.hull_bundle.variant_id != 'concept_a':
                boxes.append({'body': 'airframe', 'name': 'cabin_canopy', 'pos': [0.84, 0.0, 1.30], 'half': [0.85, 0.42, 0.22], 'euler_deg': [0.0, 0.0, 0.0], 'color': '#263848'})

        return {
            'hull_variant': self.hull_bundle.variant_id,
            'geometry_sha256': self.hull_bundle.main_hull.mesh.geometry_sha256,
            'meshes': meshes,
            'boxes': boxes,
        }

    def physical_snapshot(self) -> dict[str, Any]:
        self._ensure_hydro_snapshot_fresh()
        d = self.data
        bid = self.bids['airframe']
        pos = d.xpos[bid]
        quat = d.xquat[bid]  # w, x, y, z
        euler = Rotation.from_quat([quat[1], quat[2], quat[3], quat[0]]).as_euler('xyz', degrees=True)
        vel = np.zeros(6, dtype=np.float64)
        mj.mj_objectVelocity(self.model, d, mj.mjtObj.mjOBJ_BODY, bid, vel, 0)
        rot = d.xmat[bid].reshape(3, 3)
        vel_body = rot.T @ vel[3:]

        hydro = self.last_hydro.to_telemetry_dict() if self.last_hydro else {}
        body_poses = {}
        for name, b in self.bids.items():
            bp = d.xpos[b]
            bq = d.xquat[b]
            body_poses[name] = {
                'position': [round(float(x), 4) for x in bp],
                'quaternion_wxyz': [round(float(bq[0]), 6), round(float(bq[1]), 6), round(float(bq[2]), 6), round(float(bq[3]), 6)],
                'position_m': [round(float(x), 4) for x in bp],
                'quaternion_xyzw': [round(float(bq[1]), 6), round(float(bq[2]), 6), round(float(bq[3]), 6), round(float(bq[0]), 6)],
            }

        att = self.attachment_loads()
        v_air_w = vel[3:] - self.wind
        q_dyn_snap = 0.5 * RHO_AIR_ISA * float(np.dot(v_air_w, v_air_w))
        aero_b_snap = rot.T @ self.last_aero_force_n
        sp_p_q, _ = self.joint('sponson_port_flex_z')
        sp_s_q, _ = self.joint('sponson_stbd_flex_z')
        hull_hz = float(self.last_hydro.component_loads.get('main_hull', {}).get('buoyancy_z_n', 0.0)) if self.last_hydro else 0.0
        rigidity = compute_structural_loads_snapshot(
            aero_force_body_n=aero_b_snap,
            sponson_port_z_force_n=float(att['sponson_port']['force_n'][2]),
            sponson_stbd_z_force_n=float(att['sponson_stbd']['force_n'][2]),
            hull_hydro_z_n=hull_hz,
            fan_thrust_port_n=float(self.last_thrust_per_fan_n[0]),
            fan_thrust_stbd_n=float(self.last_thrust_per_fan_n[1]),
            dynamic_pressure_pa=q_dyn_snap,
            sponson_port_deflection_m=sp_p_q,
            sponson_stbd_deflection_m=sp_s_q,
        )

        joints_q = {n: round(float(self.joint(n)[0]), 6) for n in self.jids if n != 'root'}
        ctrl_surf = self.control_surface_telemetry()
        mp = self.mass_properties()
        actuator_state = {}
        for spec in ARTICULATED_CHILD_SPECS:
            aid = self.aids.get(spec['actuator_name'], -1)
            actuator_state[spec['actuator_name']] = {
                'ctrl': round(float(d.ctrl[aid]), 5) if aid >= 0 else 0.0,
                'force_nm': round(float(d.actuator_force[aid]), 3) if aid >= 0 else 0.0,
                'saturated': bool(self._last_servo_saturated.get(spec['body'], False)),
            }
        if self.profile is not None:
            for bname, aname in (
                ([('ski_port', 'ski_port_actuator'), ('ski_stbd', 'ski_stbd_actuator')] if self.profile.get('skis') else [])
                + ([('ski_aft', 'ski_aft_actuator')] if self.profile.get('aft_ski') else [])
            ):
                aid = self.aids.get(aname, -1)
                actuator_state[aname] = {
                    'ctrl': round(float(d.ctrl[aid]), 5) if aid >= 0 else 0.0,
                    'force_nm': round(float(d.actuator_force[aid]), 3) if aid >= 0 else 0.0,
                    'saturated': bool(self._last_servo_saturated.get(bname, False)),
                }

        snap = {
            # VTX standard engineering fields
            't_s': round(float(d.time), 4),
            'variant': self.variant,
            'body_poses': body_poses,
            'provenance': self.provenance,
            'events': list(self.events[-20:]),
            'joints': joints_q,
            'mass': mp,
            'propulsors': [dict(r) for r in self.rotors],
            'aero': dict(
                self.last_aero_detail,
                force_world_n=[round(float(x), 2) for x in self.last_aero_force_n],
                moment_world_nm=[round(float(x), 2) for x in self.last_aero_torque_nm],
                cn_yaw=round(float(self.last_cn_yaw), 5),
                cn_beta_per_rad=round(float(self.last_cn_beta), 4),
            ),
            'power': dict(self.power),
            'energy': dict(self.energy),
            'command': dict(self.command),
            'targets': {k: round(float(v), 4) for k, v in self._targets.items()},
            'actuators': actuator_state,
            'fuel_kg': [round(float(x), 4) for x in self.fuel],
            'environment': {
                'wind_world_mps': [round(float(x), 4) for x in self.wind],
                'water_config': self.water_config.to_dict(),
            },
            'contact': {
                'count': int(d.ncon),
                'max_contact_force_n': round(float(self.max_impact_n), 2),
            },
            'flags': sorted(self.flags),
            'crashed': self.crashed,
            'capsized': self.capsized,
            'mechanical_energy_j': round(float(d.energy[0] + d.energy[1]), 3),
            # Ricochet marine/amphibious telemetry fields
            'ricochet': True,
            'airframe_variant': self.variant,
            'hull_variant': self.hull_bundle.variant_id,
            'position_world_m': [round(float(x), 5) for x in pos],
            'quaternion_xyzw': [round(float(quat[1]), 6), round(float(quat[2]), 6), round(float(quat[3]), 6), round(float(quat[0]), 6)],
            'attitude_xyz_deg': [round(float(x), 4) for x in euler],
            'roll_deg': round(float(euler[0]), 4),
            'pitch_deg': round(float(euler[1]), 4),
            'yaw_deg': round(float(euler[2]), 4),
            'velocity_world_mps': [round(float(x), 4) for x in vel[3:]],
            'velocity_body_mps': [round(float(x), 4) for x in vel_body],
            'omega_world_rad_s': [round(float(x), 5) for x in vel[:3]],
            'hydrodynamics': hydro,
            'propulsion_force_world_n': [round(float(x), 2) for x in self.last_propulsion_n],
            'aero_force_world_n': [round(float(x), 2) for x in self.last_aero_force_n],
            'cg_body_m': [round(float(x), 4) for x in self.model.body_ipos[bid]],
            'cb_body_m': hydro.get('centre_of_buoyancy_body_m', [0.0, 0.0, 0.0]),
            'cn_yaw': round(float(self.last_cn_yaw), 5),
            'cn_beta_per_rad': round(float(self.last_cn_beta), 4),
            'munk_moment_nm': [round(float(x), 2) for x in self.last_munk_moment_nm],
            'munk_yaw_nm': round(float(self.last_munk_moment_nm[2]), 2),
            'fan_rpm': [round(float(x), 1) for x in self.last_fan_rpm],
            'thrust_per_fan_n': [round(float(x), 2) for x in self.last_thrust_per_fan_n],
            'control_surfaces': ctrl_surf,
            'surface_limits': self.surface_limits,
            'attachment_loads': att,
            'structural_rigidity': rigidity,
            'water_conservation': self.water_field.shallow.conservation_metrics(),
            'water_config': self.water_config.to_dict(),
            'mass_properties': mp,
            'whirlpool_hazard': dict(self._last_whirlpool_hazard),
            'vessel_wake': self.water_field.get_wake_state(),
            'contacts': int(d.ncon),
            'max_impact_n': round(float(self.max_impact_n), 2),
        }
        if self.profile is not None:
            snap['profile_id'] = self.profile_id
            snap['model_revision'] = self.model_revision
            snap['model_name'] = self.model_name
            snap['skis'] = copy.deepcopy(self.last_ski_telemetry)
        return snap

    def checkpoint_state(self) -> dict[str, Any]:
        """Serialize complete RicochetCraft + MuJoCo + HybridWaterField float64 state (v2)."""
        d = self.data
        ckpt = {
            'checkpoint_version': 'ricochet-checkpoint-v2',
            'variant': self.variant,
            'hull_variant': self.hull_bundle.variant_id,
            'hull_geometry_sha256': self.hull_bundle.main_hull.mesh.geometry_sha256,
            'solver_version': self.SOLVER_VERSION,
            'model_xml_sha256': self._model_xml_sha256,
            # Full MuJoCo integration state
            'time': float(d.time),
            'qpos': d.qpos.astype(np.float64, copy=False).tolist(),
            'qvel': d.qvel.astype(np.float64, copy=False).tolist(),
            'act': d.act.astype(np.float64, copy=False).tolist(),
            'ctrl': d.ctrl.astype(np.float64, copy=False).tolist(),
            'qacc_warmstart': d.qacc_warmstart.astype(np.float64, copy=False).tolist(),
            'qfrc_applied': d.qfrc_applied.astype(np.float64, copy=False).tolist(),
            'xfrc_applied': d.xfrc_applied.astype(np.float64, copy=False).tolist(),
            # Actuator / plant state
            'step_count': int(self.step_count),
            'command': {k: float(v) for k, v in self.command.items()},
            'targets': {k: float(v) for k, v in self._targets.items()},
            'rotors': [dict(r) for r in self.rotors],
            'power': dict(self.power),
            'energy': dict(self.energy),
            'fuel': self.fuel.astype(np.float64, copy=False).tolist(),
            'fuel_initial': self.fuel_initial.astype(np.float64, copy=False).tolist(),
            'wind': self.wind.astype(np.float64, copy=False).tolist(),
            'events': copy.deepcopy(self.events),
            'flags': sorted(self.flags),
            'crashed': bool(self.crashed),
            'capsized': self.capsized,
            'max_alt': float(self.max_alt),
            'max_impact_n': float(self.max_impact_n),
            'max_gear_load_n': float(self.max_gear_load_n),
            'max_nongear_impact_n': float(self.max_nongear_impact_n),
            'last_collision': copy.deepcopy(self.last_collision),
            'last_fan_rpm': [float(x) for x in self.last_fan_rpm],
            'last_thrust_per_fan_n': [float(x) for x in self.last_thrust_per_fan_n],
            '_last_fan_motor_torque_nm': [float(x) for x in self._last_fan_motor_torque_nm],
            '_last_fan_aero_torque_nm': [float(x) for x in self._last_fan_aero_torque_nm],
            '_last_servo_saturated': {str(k): bool(v) for k, v in self._last_servo_saturated.items()},
            '_last_applied_flood_kg': float(self._last_applied_flood_kg),
            '_last_whirlpool_hazard': copy.deepcopy(self._last_whirlpool_hazard),
            '_prev_hydro_f': {str(bid): np.asarray(vec, dtype=np.float64).tolist() for bid, vec in self._prev_hydro_f.items()},
            '_curr_hydro_f': {str(bid): np.asarray(vec, dtype=np.float64).tolist() for bid, vec in self._curr_hydro_f.items()},
            '_last_ext_force_m': self._last_ext_force_m.astype(np.float64, copy=False).tolist(),
            '_last_ext_torque_m': self._last_ext_torque_m.astype(np.float64, copy=False).tolist(),
            '_hydro_snapshot_dirty': bool(self._hydro_snapshot_dirty),
            'last_propulsion_n': self.last_propulsion_n.astype(np.float64, copy=False).tolist(),
            'last_propulsion_torque_nm': self.last_propulsion_torque_nm.astype(np.float64, copy=False).tolist(),
            'last_aero_force_n': self.last_aero_force_n.astype(np.float64, copy=False).tolist(),
            'last_aero_torque_nm': self.last_aero_torque_nm.astype(np.float64, copy=False).tolist(),
            'last_aero_detail': copy.deepcopy(self.last_aero_detail),
            '_last_aero_munk_nm': self._last_aero_munk_nm.astype(np.float64, copy=False).tolist(),
            'last_munk_moment_nm': self.last_munk_moment_nm.astype(np.float64, copy=False).tolist(),
            'last_cn_yaw': float(self.last_cn_yaw),
            'last_cn_beta': float(self.last_cn_beta),
            'stability_assist': float(self.stability_assist),
            # Complete mass_register state
            'register_version': self.mass_register.register_version,
            'load_case': self.mass_register.load_case,
            'mass_load_case': self.mass_register.load_case,
            'passenger_aboard': bool(self.mass_register.passenger_aboard),
            'passenger_mass_kg': float(self.mass_register.passenger_mass_kg),
            'passenger_x_offset_m': float(self.mass_register.passenger_x_offset_m),
            'payload_mass_kg': float(self.mass_register.payload_mass_kg),
            'extra_mass_kg': float(self.mass_register.extra_mass_kg),
            'cg_shift_vtx_m': [float(v) for v in self.mass_register.cg_shift_vtx_m],
            'ballast_mass_kg': float(self.mass_register.ballast_mass_kg),
            'ballast_x_m': float(self.mass_register.ballast_x_m),
            'ballast_y_m': float(self.mass_register.ballast_y_m),
            'waterproof': bool(self.mass_register.waterproof),
            'flood_water_kg': float(self.mass_register.flood_water_kg),
            'fuel_state': self.mass_register.fuel_state,
            'fuel_mass_kg': float(self.mass_register.fuel_mass_kg),
            'propulsion_installation': self.mass_register.propulsion_installation,
            'propulsion_off': bool(self.mass_register.propulsion_off),
            # Water config & complete evolving water field state
            'water_config': self.water_config.to_dict(),
            'water_field': self.water_field.checkpoint_state(),
        }
        if self.profile is not None:
            ski_dof_state = {}
            for jname in ('ski_port_incidence', 'ski_stbd_incidence', 'ski_aft_incidence'):
                jid = self.jids.get(jname, -1)
                if jid >= 0:
                    dof = int(self.model.jnt_dofadr[jid])
                    ski_dof_state[jname] = {
                        'armature': float(self.model.dof_armature[dof]),
                        'damping': float(self.model.dof_damping[dof]),
                    }
            ckpt['profile_id'] = self.profile_id
            ckpt['_act_target_rad'] = {str(k): float(v) for k, v in self._act_target_rad.items()}
            ckpt['_act_load_nm'] = {str(k): float(v) for k, v in self._act_load_nm.items()}
            ckpt['_act_above_rated_s'] = {str(k): float(v) for k, v in self._act_above_rated_s.items()}
            ckpt['_prev_ski_added_inertia'] = {str(k): float(v) for k, v in self._prev_ski_added_inertia.items()}
            ckpt['last_ski_telemetry'] = copy.deepcopy(self.last_ski_telemetry)
            ckpt['_ski_dof_state'] = ski_dof_state
        return ckpt

    def restore_state(self, st: dict[str, Any]) -> None:
        """Restore complete v2 checkpoint deterministically, or legacy v1 checkpoint with limitation flags."""
        is_v2 = (st.get('checkpoint_version') == 'ricochet-checkpoint-v2') and ('water_field' in st)
        if is_v2:
            if 'hull_variant' in st and st['hull_variant'] != self.hull_bundle.variant_id:
                raise ValueError(
                    f"Checkpoint hull_variant {st['hull_variant']!r} differs from {self.hull_bundle.variant_id!r}"
                )
            if 'hull_geometry_sha256' in st and st['hull_geometry_sha256'] != self.hull_bundle.main_hull.mesh.geometry_sha256:
                raise ValueError('Checkpoint hull geometry SHA-256 differs from current RicochetCraft model')

        # 1. Restore water_field / water_config
        if st.get('water_field') is not None:
            self.water_field.restore_state(st['water_field'])
            self.water_config = self.water_field.config
            self.wind = self._wind_vector_from_config()
        else:
            if 'water_config' in st and st['water_config'] is not None:
                self.update_water_config(st['water_config'])
            self.water_field.reset(water_level_m=float(self.water_config.water_level_m))
            self.water_field.sim_time_s = float(st['time'])

        # 2. Restore complete mass_register state (defaulting legacy v1 to 'rc01-lc-v1')
        reg_ver = st.get('register_version') or (DEFAULT_REGISTER_VERSION if is_v2 else LEGACY_REGISTER_VERSION)
        lc = st.get('load_case', st.get('mass_load_case'))
        sponson_z = 0.48 if self.hull_bundle.variant_id == 'concept_a' else 0.42
        self.mass_register = MassPropertiesRegister.for_load_case(
            load_case=lc,
            passenger_aboard=st.get('passenger_aboard'),
            passenger_mass_kg=st.get('passenger_mass_kg'),
            payload_mass_kg=st.get('payload_mass_kg'),
            sponson_z_m=sponson_z,
            ballast_mass_kg=float(st.get('ballast_mass_kg') or 0.0),
            ballast_x_m=float(-0.15 if st.get('ballast_x_m') is None else st['ballast_x_m']),
            ballast_y_m=float(0.0 if st.get('ballast_y_m') is None else st['ballast_y_m']),
            waterproof=True if st.get('waterproof') is None else bool(st['waterproof']),
            register_version=reg_ver,
            fuel_state=st.get('fuel_state'),
            fuel_mass_kg=st.get('fuel_mass_kg'),
            propulsion_installation=st.get('propulsion_installation'),
            propulsion_off=st.get('propulsion_off'),
        )
        self.mass_register.passenger_x_offset_m = float(st.get('passenger_x_offset_m', 0.0))
        self.mass_register.extra_mass_kg = max(0.0, float(st.get('extra_mass_kg', 0.0)))
        if st.get('cg_shift_vtx_m') is not None:
            shift = [float(v) for v in st['cg_shift_vtx_m']]
            self.mass_register.cg_shift_vtx_m = (shift[0], shift[1], shift[2])
        self.mass_register.flood_water_kg = max(0.0, float(st.get('flood_water_kg', 0.0)))
        self._apply_mass_to_mujoco()

        # 3. Restore MuJoCo integration state
        d = self.data
        d.time = float(st['time'])
        for name in ('qpos', 'qvel', 'act', 'ctrl', 'qacc_warmstart', 'qfrc_applied', 'xfrc_applied'):
            if name not in st or st[name] is None:
                continue
            target = getattr(d, name)
            if target.size == 0 and len(st[name]) == 0:
                continue
            arr = np.asarray(st[name], dtype=np.float64)
            if arr.shape != target.shape or not np.all(np.isfinite(arr)):
                raise ValueError(f'Invalid checkpoint MuJoCo array {name!r}: expected {target.shape}, got {arr.shape}')
            target[:] = arr

        # 4. Restore actuator & plant state
        self.step_count = int(st['step_count'])
        self.command.update(st['command'])
        self._targets.update(st.get('targets', st['command']))
        if 'rotors' in st and st['rotors'] is not None:
            self.rotors = [dict(r) for r in st['rotors']]
        if 'power' in st and st['power'] is not None:
            self.power = dict(st['power'])
        if 'energy' in st and st['energy'] is not None:
            self.energy.update(st['energy'])
        if 'fuel_initial' in st and st['fuel_initial'] is not None:
            self.fuel_initial[:] = np.asarray(st['fuel_initial'], dtype=np.float64)
        if 'fuel' in st and st['fuel'] is not None:
            self.fuel[:] = np.asarray(st['fuel'], dtype=np.float64)
        if 'wind' in st and st['wind'] is not None:
            self.wind[:] = np.asarray(st['wind'], dtype=np.float64)
        if 'events' in st and st['events'] is not None:
            self.events = copy.deepcopy(list(st['events']))
        self.flags = set(st.get('flags', ()))
        self.crashed = bool(st.get('crashed', False))
        self.capsized = bool(st.get('capsized', False))
        self.max_alt = float(st.get('max_alt', 0.0))
        self.max_impact_n = float(st.get('max_impact_n', 0.0))
        self.max_gear_load_n = float(st.get('max_gear_load_n', 0.0))
        self.max_nongear_impact_n = float(st.get('max_nongear_impact_n', 0.0))
        self.last_collision = copy.deepcopy(st.get('last_collision'))
        if 'last_fan_rpm' in st and st['last_fan_rpm'] is not None:
            self.last_fan_rpm = [float(x) for x in st['last_fan_rpm']]
        if 'last_thrust_per_fan_n' in st and st['last_thrust_per_fan_n'] is not None:
            self.last_thrust_per_fan_n = [float(x) for x in st['last_thrust_per_fan_n']]
        if '_last_fan_motor_torque_nm' in st and st['_last_fan_motor_torque_nm'] is not None:
            self._last_fan_motor_torque_nm = [float(x) for x in st['_last_fan_motor_torque_nm']]
        if '_last_fan_aero_torque_nm' in st and st['_last_fan_aero_torque_nm'] is not None:
            self._last_fan_aero_torque_nm = [float(x) for x in st['_last_fan_aero_torque_nm']]
        if '_last_servo_saturated' in st and st['_last_servo_saturated'] is not None:
            self._last_servo_saturated = {str(k): bool(v) for k, v in st['_last_servo_saturated'].items()}
        if '_last_applied_flood_kg' in st and st['_last_applied_flood_kg'] is not None:
            self._last_applied_flood_kg = float(st['_last_applied_flood_kg'])
        if '_last_whirlpool_hazard' in st and st['_last_whirlpool_hazard'] is not None:
            self._last_whirlpool_hazard = copy.deepcopy(st['_last_whirlpool_hazard'])
        if 'last_propulsion_n' in st and st['last_propulsion_n'] is not None:
            self.last_propulsion_n = np.asarray(st['last_propulsion_n'], dtype=np.float64)
        if 'last_propulsion_torque_nm' in st and st['last_propulsion_torque_nm'] is not None:
            self.last_propulsion_torque_nm = np.asarray(st['last_propulsion_torque_nm'], dtype=np.float64)
        if 'last_aero_force_n' in st and st['last_aero_force_n'] is not None:
            self.last_aero_force_n = np.asarray(st['last_aero_force_n'], dtype=np.float64)
        if 'last_aero_torque_nm' in st and st['last_aero_torque_nm'] is not None:
            self.last_aero_torque_nm = np.asarray(st['last_aero_torque_nm'], dtype=np.float64)
        if 'last_aero_detail' in st and st['last_aero_detail'] is not None:
            self.last_aero_detail = copy.deepcopy(st['last_aero_detail'])
        if '_last_aero_munk_nm' in st and st['_last_aero_munk_nm'] is not None:
            self._last_aero_munk_nm = np.asarray(st['_last_aero_munk_nm'], dtype=np.float64)
        if 'last_munk_moment_nm' in st and st['last_munk_moment_nm'] is not None:
            self.last_munk_moment_nm = np.asarray(st['last_munk_moment_nm'], dtype=np.float64)
        if 'last_cn_yaw' in st and st['last_cn_yaw'] is not None:
            self.last_cn_yaw = float(st['last_cn_yaw'])
        if 'last_cn_beta' in st and st['last_cn_beta'] is not None:
            self.last_cn_beta = float(st['last_cn_beta'])
        if 'stability_assist' in st and st['stability_assist'] is not None:
            self.stability_assist = float(st['stability_assist'])
        if self.profile is not None:
            if 'profile_id' in st and st['profile_id'] != self.profile_id:
                raise ValueError(f"Checkpoint profile_id {st['profile_id']!r} differs from {self.profile_id!r}")
            self._act_target_rad = {str(k): float(v) for k, v in (st.get('_act_target_rad') or {}).items()}
            self._act_load_nm = {str(k): float(v) for k, v in (st.get('_act_load_nm') or {}).items()}
            self._act_above_rated_s = {str(k): float(v) for k, v in (st.get('_act_above_rated_s') or {}).items()}
            self._prev_ski_added_inertia = {str(k): float(v) for k, v in (st.get('_prev_ski_added_inertia') or {}).items()}
            self.last_ski_telemetry = copy.deepcopy(st.get('last_ski_telemetry') or {})
            for jname, dof_vals in (st.get('_ski_dof_state') or {}).items():
                jid = self.jids.get(jname, -1)
                if jid >= 0:
                    dof = int(self.model.jnt_dofadr[jid])
                    self.model.dof_armature[dof] = float(dof_vals['armature'])
                    self.model.dof_damping[dof] = float(dof_vals['damping'])

        self._raw_hydro_cache = None
        mj.mj_forward(self.model, d)
        if '_last_ext_force_m' in st and st['_last_ext_force_m'] is not None:
            f_ap = np.asarray(st['_last_ext_force_m'], dtype=np.float64)
        else:
            f_ap = self.last_propulsion_n + self.last_aero_force_n
        if '_last_ext_torque_m' in st and st['_last_ext_torque_m'] is not None:
            m_ap = np.asarray(st['_last_ext_torque_m'], dtype=np.float64)
        else:
            m_ap = self.last_propulsion_torque_nm + self.last_aero_torque_nm
        self._last_ext_force_m = f_ap.copy()
        self._last_ext_torque_m = m_ap.copy()
        has_stride_buffers = bool(st.get('_curr_hydro_f') and st.get('_prev_hydro_f'))
        if '_prev_hydro_f' in st and st['_prev_hydro_f'] is not None:
            self._prev_hydro_f = {int(k): np.asarray(v, dtype=np.float64) for k, v in st['_prev_hydro_f'].items()}
        if '_curr_hydro_f' in st and st['_curr_hydro_f'] is not None:
            self._curr_hydro_f = {int(k): np.asarray(v, dtype=np.float64) for k, v in st['_curr_hydro_f'].items()}
        self._evaluate_and_cache_hydro(
            t=float(d.time),
            force_eval=True,
            ext_force_m=f_ap,
            ext_torque_m=m_ap,
            update_stride_state=not has_stride_buffers,
        )
        if self.last_hydro is not None:
            self.last_munk_moment_nm = self._last_aero_munk_nm + self.last_hydro.munk_torque_body
        self._hydro_snapshot_dirty = False

        if is_v2:
            self.legacy_checkpoint_limitations = []
        else:
            limitations: list[str] = []
            if 'water_field' not in st:
                limitations.append(
                    'Legacy v1 checkpoint lacked evolving shallow-water arrays (h, hu, hv), SWE accumulator, '
                    'vessel wake overlay, and water clock; water field was reset to datum at data.time.'
                )
            if 'qacc_warmstart' not in st:
                limitations.append(
                    'Legacy v1 checkpoint lacked MuJoCo qacc_warmstart, act, qfrc_applied, and xfrc_applied buffers.'
                )
            if 'register_version' not in st:
                limitations.append(
                    "Legacy v1 checkpoint lacked register_version; defaulted to 'rc01-lc-v1' to preserve original loading semantics."
                )
            self.legacy_checkpoint_limitations = limitations
