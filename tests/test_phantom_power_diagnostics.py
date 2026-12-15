"""A10-D power closure, derate and pilot indication checks."""
import json
import math
from types import SimpleNamespace

import numpy as np
import pytest

from vtx.phantom.energy_bus import EnergyBus
from vtx.phantom.ledger import PhantomLedger
from vtx.phantom.live import summary_extras
from vtx.phantom.params import Params
from vtx.phantom.plant import PhantomAircraft
from vtx.phantom.propulsion import DuctedFan
from vtx.world import TestWorld


def bus(variant='phantom-a10d'):
    p = Params(variant)
    return EnergyBus(p, PhantomLedger(p))


@pytest.mark.parametrize('build', [DuctedFan.pod, DuctedFan.booster])
def test_no_shaft_power_step_as_axial_flow_reverses(build):
    fan = build(Params('phantom-a10d'))
    rpm_rad_s = .84 * fan.omega_max
    static = fan.state(rpm_rad_s)
    assert static['power_w'] == pytest.approx(fan.hover_power(static['thrust_n']))
    for axial in (-1e-7, 1e-7):
        state = fan.state(rpm_rad_s, axial)
        assert state['power_w'] == pytest.approx(static['power_w'], rel=1e-7)
        assert state['descending_wake'] == (axial < 0)
    # The far end of the fit must meet the windmill branch as well.
    thrust = static['thrust_n']
    vh = fan.induced(thrust, 0.)[0]
    assert fan.induced(thrust, -1.999999999 * vh)[0] == pytest.approx(vh, rel=1e-7)
    assert fan.induced(thrust, -2.000000001 * vh)[0] == pytest.approx(vh, rel=.0001)
    # Historical airframes retain their own calibration.
    old = build(Params('phantom-a10c'))
    assert old.state(rpm_rad_s, -1e-7)['power_w'] == pytest.approx(static['power_w'] * 1.15)
    assert old.state(rpm_rad_s, 2.) == fan.state(rpm_rad_s, 2.)


@pytest.mark.parametrize('hot,load_w', [(False, 1.3e6), (True, 1.3e6), (False, 0.)])
def test_pack_loop_and_motor_energy_is_counted_once(hot, load_w):
    b = bus()
    dt = .01
    # Start the loop and motors at ambient, so their heat rejection is zero.
    # The hotter pack also exercises conductive transfer and power arbitration.
    b.buf_T += 46. if hot else 2.
    before = b.buf_T, b.loop_T, b.motor_T[:], b.soc
    shaft = [load_w * b.eta_drive / 4] * 4
    b.gen_power[0] = b.gen_rating
    scale, _ = b.step(dt, 1., dict(propulsion=load_w, actuators=0.), 100., motor_shaft_w=shaft)
    pack_j = (b.buf_T - before[0]) * b.buf_C
    loop_j = (b.loop_T - before[1]) * b.loop_C
    motor_j = sum(t - start for t, start in zip(b.motor_T, before[2])) * b.motor_C
    pack_loss = (before[3] - b.soc) * b.e_total - b.last['buffer_w'] * dt
    generator_loss = b.last['generator_w'] * (1/b.gen_eff - 1.) * dt
    motor_loss = (load_w - sum(shaft)) * scale * dt
    assert pack_j + loop_j + motor_j == pytest.approx(pack_loss + generator_loss + motor_loss, abs=1e-6)
    assert b.last['balance_residual_w'] == pytest.approx(0., abs=1.e-6)
    if hot:
        assert scale < 1.
        assert b.last['buffer_discharge_limit_w'] == pytest.approx(.25 * b.p_cont)


def test_sustained_hover_bus_demand_spans_rating_expiry_without_spurious_pack_derate():
    # Bench load near the 1.34 MW R02 cruise total. This tests the bus alone.
    b = bus()
    demand = dict(propulsion=1.32e6, actuators=0.)
    for step in range(36500):
        scale, _ = b.step(.01, 1., demand, 99.)
        if step >= 1000:
            assert scale == 1.
        if step == 29000:
            status, lamps = b.pilot_status()
            assert 'GENERATOR_RATING_ENDING' in lamps
            seconds = status['takeoff_rating_remaining_s']
            assert 0 < seconds < 30
            assert status['buffer_reserve_s'] < (b.soc - b.soc_min)*b.e_total*b.eta_buf/b.last['buffer_w']
    assert b.gen_power[0] == pytest.approx(600000.)
    assert b.soc > b.soc_min and b.buf_T < b.buf_Tmax
    status, lamps = b.pilot_status()
    assert status['takeoff_rating_remaining_s'] == 0
    assert 'GENERATOR_CONTINUOUS' in lamps and 'BUFFER_LOW' in lamps
    assert 0 < status['buffer_reserve_s'] <= 60
    assert status['power_limit_reason'] == ''


def test_pack_reserve_and_thermal_cautions_do_not_disable_limits():
    b = bus()
    assert b.pilot_status()[0]['buffer_reserve_s'] is None
    b.last['buffer_w'] = -1000.
    assert b.pilot_status()[0]['buffer_reserve_s'] is None
    b.loop_T = b.loop_Tlim - 1.
    assert 'COOLANT_HOT' in b.pilot_status()[1]
    b.loop_T = b.loop_Tlim
    gauges, lamps = b.pilot_status()
    assert 'COOLANT_LIMIT' in lamps and gauges['loop_limit_c'] == 95.
    assert not gauges['power_limit_reason']
    b.buf_T = b.buf_Tmax - 1.
    assert 'BUFFER_HOT' in b.pilot_status()[1]
    b.motor_T[1] = b.motor_Tlim
    assert b.pilot_status()[0]['power_limit_reason'] == 'MOTOR_THERMAL'
    b.soc = b.soc_min
    b.step(.01, 1., dict(propulsion=1.4e6, actuators=0.), 99.)
    gauges, lamps = b.pilot_status()
    assert b.soc >= b.soc_min
    assert gauges['buffer_reserve_s'] == gauges['buffer_limit_kw'] == 0
    assert gauges['power_limit_reason'] == 'BUFFER_RESERVE' and 'BUFFER_LOW' in lamps
    assert b.pilot_status(True)[0]['power_limit_reason'] == 'FUEL_EXHAUSTED'
    assert bus('phantom-a10c').pilot_status() == ({}, [])


def test_power_indication_survives_checkpoint_and_compact_summary():
    p = PhantomAircraft(TestWorld(), 'phantom-a10d')
    p.spawn(0., 0., p.world.surface_z(0., 0.))
    p.bus.buf_T = p.bus.buf_Tmax
    p.prop_scale, _ = p.bus.step(.01, 1., dict(propulsion=1.4e6, actuators=0.), 99.)
    snap = json.loads(json.dumps(p.checkpoint_state(), allow_nan=False))
    p.restore_state(snap)
    o = p.sensor_observation(np.random.default_rng(1))
    assert {'BUFFER_HOT', 'BUFFER_THERMAL', 'POWER_LIMITED'} <= set(o['warning_lamps'])
    assert o['buffer_limit_c'] == 60. and o['buffer_min_soc'] == .1
    assert o['power_limit_reason'] == 'BUFFER_THERMAL'
    lab = SimpleNamespace(aircraft=p, time_scale=1., lease_expired=False)
    terminal = summary_extras(lab)['terminal_power']
    assert terminal['power_limit_reason'] == 'BUFFER_THERMAL'
    assert terminal['buffer_limit_kw'] == o['buffer_limit_kw']
    assert terminal['unmet_w'] > 0. and terminal['propulsion_scale'] < 1.
