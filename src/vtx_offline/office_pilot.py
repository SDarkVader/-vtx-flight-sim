"""Offline contact prototype for Arthur's rotating office.

The source frame is +X along the drum. The isolated fixture translates that
frame up in world Z. The room has a motor-driven hinge and Raymond a free joint.
Numerical pilot dimensions and jet limits are prototype settings, not GLB data.
"""
from __future__ import annotations

from copy import deepcopy
from dataclasses import dataclass
from functools import lru_cache
import math
from xml.etree import ElementTree as ET

import mujoco as mj
import numpy as np

from vtx.phantom.plant import PhantomAircraft
from vtx.world import TestWorld


RAYMOND_ASSET = 'raymond-winston-fa124932.glb'
RAYMOND_ASSET_SHA256 = 'ad14812c56cfbab463e7dd662c6a885532edf1d6239579529101cd6ebaed6af3'
VEHICLE_VARIANT = 'phantom-a10d'
OFFICE_ORIGIN_M = (0.0, 0.0, 24.0)
OFFICE_X_M = (-22.2, 20.695)
OFFICE_CLEAR_RADIUS_M = 11.0
OFFICE_FLOOR_RADIUS_M = 14.84
OFFICE_RATE_RAD_S = math.radians(30.0)
OFFICE_STEP_S = 1.0 / 400.0
VEHICLE_PARKED_X_M = 8.0
PILOT_MASS_KG = 88.0
JET_FORCE_N = 1450.0
JET_TORQUE_NM = 92.0
JET_RESERVE_KG = 4.0
JET_FULL_FLOW_KG_S = 0.245


def _xml_vector(values):
    return ' '.join(f'{float(value):.16g}' for value in values)


def _unit_command(values):
    vector = np.asarray(values, dtype=float)
    if vector.shape != (3,) or not np.all(np.isfinite(vector)):
        raise ValueError('Pilot inputs must each be a finite three-component vector')
    scale = max(1.0, np.max(np.abs(vector)))
    vector = vector / scale
    return vector / max(1.0 / scale, math.hypot(*vector))


@dataclass(frozen=True, slots=True)
class PilotCommand:
    """Direct normalized ENU thrust and body-axis torque. Zero means jets off."""

    thrust_world: tuple[float, float, float] = (0.0, 0.0, 0.0)
    torque_body: tuple[float, float, float] = (0.0, 0.0, 0.0)


@lru_cache(maxsize=1)
def _stock_parked_parts():
    """Read stock road-pose collision shapes using the shipping A10-D constructor."""
    aircraft = PhantomAircraft(TestWorld(), VEHICLE_VARIANT, start_configuration='road',
                               engines_running=False)
    aircraft.spawn(VEHICLE_PARKED_X_M, 0.0, -OFFICE_FLOOR_RADIUS_M)
    home = aircraft.data.xpos[aircraft.bids['airframe']]
    original = ET.fromstring(aircraft.xml)
    meshes = [deepcopy(node) for node in original.findall('./asset/mesh')]
    defaults = original.find('./default/geom').attrib
    parts = []
    for body in original.findall('.//worldbody//body'):
        contact = [deepcopy(node) for node in body.findall('geom') if node.get('name')]
        if not contact:
            continue
        name = body.get('name')
        index = aircraft.bids[name]
        pose = aircraft.data.xpos[index] - home
        for node in contact:
            node.attrib.update({**defaults, **node.attrib})
        parts.append((name, tuple(pose), tuple(aircraft.data.xquat[index]), contact))
    return tuple(home), meshes, parts, aircraft.P.config_sha256


def _fixture_xml():
    root = ET.Element('mujoco', model='arthur-office-pilot-offline')
    ET.SubElement(root, 'compiler', angle='radian', inertiafromgeom='false', fusestatic='false')
    ET.SubElement(root, 'option', timestep=str(OFFICE_STEP_S), gravity='0 0 -9.81',
                  integrator='implicitfast', iterations='60', cone='elliptic')
    default = ET.SubElement(root, 'default')
    ET.SubElement(default, 'geom', condim='4', friction='.78 .006 .001',
                  solref='.012 1', solimp='.94 .99 .001', margin='.001')
    assets = ET.SubElement(root, 'asset')
    world = ET.SubElement(root, 'worldbody')
    surface = dict(contype='2', conaffinity='1')
    ET.SubElement(world, 'geom', name='fixture_ground', type='plane', size='0 0 .1', **surface)
    rotor = ET.SubElement(world, 'body', name='office', pos=_xml_vector(OFFICE_ORIGIN_M))
    ET.SubElement(rotor, 'inertial', pos='0 0 0', mass='8000', diaginertia='900000 1700000 1700000')
    ET.SubElement(rotor, 'joint', name='office_spin', type='hinge', axis='1 0 0', limited='false')
    start, end = OFFICE_X_M
    count, thickness = 64, .48
    outer = OFFICE_FLOOR_RADIUS_M + thickness
    mid_radius = OFFICE_FLOOR_RADIUS_M + thickness / 2.0
    half_width = outer * math.tan(math.pi / count)
    size = _xml_vector(((end - start) / 2.0, half_width, thickness / 2.0))
    for index in range(count):
        angle = math.tau * index / count
        position = ((start + end) / 2.0, math.sin(angle) * mid_radius, -math.cos(angle) * mid_radius)
        rotation = (math.cos(angle / 2), math.sin(angle / 2), 0, 0)
        ET.SubElement(rotor, 'geom', name=f'office_panel_{index:02d}', type='box',
                      size=size, pos=_xml_vector(position), quat=_xml_vector(rotation), **surface)

    parked_position, meshes, parts, cfg_sha = _stock_parked_parts()
    assets.extend(deepcopy(meshes))
    mounted = ET.SubElement(rotor, 'body', name='parked_phantom_a10d', pos=_xml_vector(parked_position))
    for name, position, quat, contact in parts:
        body = ET.SubElement(mounted, 'body', name=f'parked_{name}',
                             pos=_xml_vector(position), quat=_xml_vector(quat))
        for node in deepcopy(contact):
            node.set('name', 'parked_' + node.get('name'))
            node.attrib.update(surface)
            body.append(node)

    raymond = ET.SubElement(world, 'body', name='raymond')
    ET.SubElement(raymond, 'freejoint', name='raymond_free')
    ET.SubElement(raymond, 'inertial', pos='0 0 0', mass=str(PILOT_MASS_KG), diaginertia='20 20 4.5')
    pilot = dict(contype='1', conaffinity='2')
    ET.SubElement(raymond, 'geom', name='raymond_suit', type='capsule',
                  fromto='0 0 -.50 0 0 .51', size='.265', **pilot)
    for side, y in [('left', .145), ('right', -.145)]:
        ET.SubElement(raymond, 'geom', name=f'raymond_boot_{side}', type='ellipsoid',
                      pos=f'.06 {y} -.70', size='.18 .11 .115', **pilot)
    actuators = ET.SubElement(root, 'actuator')
    ET.SubElement(actuators, 'velocity', name='office_motor', joint='office_spin', kv='2000000',
                  forcelimited='true', forcerange='-120000 120000')
    return ET.tostring(root, encoding='unicode'), cfg_sha


class OfficePilot:
    """One private solver fixture. The parked stock vehicle is fixed to the rotor.

    Office axes and the default starting pose are source-local. Command vectors
    use ENU for thrust and Raymond body axes for torque. A zero command produces
    no support or attitude compensation. Terrain, vehicle and rotor poses are
    left to the solver after initialization.
    """

    def __init__(self, *, position_local_m=(-10.0, 0.0, -7.0), velocity_world_m_s=(0., 0., 0.),
                 propellant_kg=JET_RESERVE_KG):
        position = np.asarray(position_local_m, dtype=float)
        velocity = np.asarray(velocity_world_m_s, dtype=float)
        if position.shape != (3,) or velocity.shape != (3,) or not np.all(np.isfinite([position, velocity])):
            raise ValueError('Initial position and velocity must be finite three-component vectors')
        if not math.isfinite(propellant_kg) or not 0 <= propellant_kg <= JET_RESERVE_KG:
            raise ValueError('Propellant load outside fixture limits')
        self.xml, self.parked_config_sha256 = _fixture_xml()
        self.model = mj.MjModel.from_xml_string(self.xml)
        self.data = mj.MjData(self.model)
        self._office = self.model.body('office').id
        self._raymond = self.model.body('raymond').id
        self._parked = self.model.body('parked_phantom_a10d').id
        self._spin = self.model.joint('office_spin')
        self._free = self.model.joint('raymond_free')
        self._motor = self.model.actuator('office_motor').id
        self._force = self.data.xfrc_applied[self._raymond]
        self._torque_world = np.empty(3)
        self.propellant_kg = float(propellant_kg)
        self.data.qpos[self._free.qposadr[0]:self._free.qposadr[0]+3] = position + OFFICE_ORIGIN_M
        self.data.qvel[self._free.dofadr[0]:self._free.dofadr[0]+3] = velocity
        self.data.qvel[self._spin.dofadr[0]] = OFFICE_RATE_RAD_S
        self.data.ctrl[self._motor] = OFFICE_RATE_RAD_S
        mj.mj_forward(self.model, self.data)

    def advance(self, command: PilotCommand = PilotCommand(), steps: int = 1):
        if type(steps) is not int or steps < 1:
            raise ValueError('steps must be a positive integer')
        thrust = _unit_command(command.thrust_world)
        torque = _unit_command(command.torque_body)
        dt = self.model.opt.timestep
        demand = math.hypot(*thrust, *torque)
        thrust /= max(1.0, demand)
        torque /= max(1.0, demand)
        burn = JET_FULL_FLOW_KG_S * dt * min(1.0, demand)
        q = self._free.qposadr[0]
        for _ in range(steps):
            usage = min(self.propellant_kg, burn)
            scale = usage / burn if burn else 0.0
            self.propellant_kg -= usage
            self._force[:3] = thrust * (scale * JET_FORCE_N)
            mj.mju_rotVecQuat(self._torque_world, torque, self.data.qpos[q+3:q+7])
            self._force[3:] = self._torque_world * (scale * JET_TORQUE_NM)
            mj.mj_step(self.model, self.data)
        mj.mj_forward(self.model, self.data)
        return self.state()

    def state(self):
        model, data = self.model, self.data
        q, v = self._free.qposadr[0], self._free.dofadr[0]
        rotation = data.xmat[self._office].reshape(3, 3)
        position = data.qpos[q:q+3]
        local = rotation.T @ (position - data.xpos[self._office])
        contacts = []
        wrench = np.empty(6)
        for index in range(data.ncon):
            hit = data.contact[index]
            a, b = map(int, hit.geom)
            if model.geom_bodyid[b] == self._raymond:
                a, b = b, a
            if model.geom_bodyid[a] != self._raymond:
                continue
            mj.mj_contactForce(model, data, index, wrench)
            contacts.append(dict(pilot_geom=model.geom(a).name, surface_geom=model.geom(b).name,
                                 point_world_m=hit.pos.tolist(), normal_force_n=float(wrench[0])))
        return dict(time_s=float(data.time), room_angle_rad=float(data.qpos[self._spin.qposadr[0]]),
                    room_rate_rad_s=float(data.qvel[self._spin.dofadr[0]]),
                    room_origin_world_m=list(OFFICE_ORIGIN_M),
                    clear_radius_m=OFFICE_CLEAR_RADIUS_M, liner_radius_m=OFFICE_FLOOR_RADIUS_M,
                    raymond_position_world_m=position.tolist(), raymond_position_room_m=local.tolist(),
                    raymond_quaternion_wxyz=data.qpos[q+3:q+7].tolist(),
                    raymond_velocity_world_m_s=data.qvel[v:v+3].tolist(),
                    raymond_angular_velocity_body_rad_s=data.qvel[v+3:v+6].tolist(),
                    parked_vehicle_position_world_m=data.xpos[self._parked].tolist(),
                    parked_vehicle_quaternion_wxyz=data.xquat[self._parked].tolist(),
                    propellant_kg=self.propellant_kg, jet_force_world_n=self._force[:3].tolist(),
                    jet_torque_world_nm=self._force[3:].tolist(), contacts=contacts)
