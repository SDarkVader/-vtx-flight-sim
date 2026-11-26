"""Cathedral Speedway collision, routing and preserved-world regressions."""

import mujoco as mj
import numpy as np
import pytest

from vtx.cathedral_speedway import ASSET, BOUNDS
from vtx.live_server import world_fingerprint
from vtx.phantom.plant import PhantomAircraft
from vtx.world import make_world


@pytest.fixture(scope='module')
def worlds():
    return make_world('vaderland-33'), make_world('vaderland-33-speedway')


def test_additive_geography_and_routes(worlds):
    baseline, speedway = worlds
    assert baseline.runway == speedway.runway
    assert baseline.approach_corridor == speedway.approach_corridor
    assert speedway.obstacles[:len(baseline.obstacles)] == baseline.obstacles
    assert speedway.vaderland['routes'] == baseline.vaderland['routes']
    assert speedway.timing.courses[:len(baseline.timing.courses)] == baseline.timing.courses
    assert speedway.timing.air == baseline.timing.air
    assert speedway.timing.missions == baseline.timing.missions
    x0,y0,x1,y1=BOUNDS
    x,y=np.meshgrid(np.linspace(-8000,8000,801),np.linspace(-8000,8000,801))
    outside=(x<=x0)|(x>=x1)|(y<=y0)|(y>=y1)
    np.testing.assert_array_equal(baseline.heights[outside],speedway.heights[outside])
    assert world_fingerprint(speedway) != world_fingerprint(baseline)
    starts={r['id'] for r in speedway.speedway_routes if r['startable']}
    assert {'oval','dirt-west','dirt-east','handling','figure-eight','mixed','access','jump-stage'} <= starts


def test_shared_collision_grid_and_underpass(worlds):
    _, world = worlds
    plane=PhantomAircraft(world,'phantom-a10d',start_configuration='road')
    course=world.vaderland['cathedral_speedway']
    grid=course['terrain_grid']
    samples=np.asarray(grid['heights_cm']).reshape(grid['rows'],grid['columns'])/100
    model,data=plane.model,plane.data
    np.testing.assert_array_equal(samples,world.speedway_heights)
    field=model.hfield(ASSET).id
    start=model.hfield_adr[field]
    native=model.hfield_data[start:start+samples.size].astype(float).reshape(samples.shape)
    native=native*model.hfield_size[field,2]+model.geom(ASSET).pos[2]
    np.testing.assert_allclose(native,samples,atol=4e-6,rtol=0)
    x,y=course['crossing']['point']
    axis=np.array([0.,0.,-1.])
    selected=np.array([1,0,0,0,0,0], dtype=np.uint8)
    scan=np.array([-1],dtype=np.int32)

    def ray(z):
        distance=mj.mj_ray(model,data,np.array([x,y,z]),axis,selected,1,-1,scan)
        assert distance>=0
        return z-distance,mj.mj_id2name(model,mj.mjtObj.mjOBJ_GEOM,int(scan[0]))

    deck,name=ray(170.)
    assert name.startswith('cathedral-speedway-bridge-')
    floor,name=ray(deck-2)
    assert name==ASSET
    assert floor==pytest.approx(world.terrain_z(x,y),abs=5e-5)
    assert deck-course['crossing']['deck_depth_m']-floor>=5.7


@pytest.mark.parametrize(('id','mu'),[('oval',1.04),('dirt-west',.66)])
def test_real_tyre_contact_uses_material(worlds,id,mu):
    _,world=worlds
    plane=PhantomAircraft(world,'phantom-a10d',start_configuration='road')
    route=next(r for r in world.speedway_routes if r['id']==id)
    x,y=route['start']
    plane.spawn_on_surface(x,y,world.surface_z(x,y),route['heading_deg'])
    for _ in range(70):
        plane.step()
    assert len(plane.support)==4
    geom=plane.model.geom(ASSET).id
    contacts=[c for c in plane.data.contact[:plane.data.ncon] if geom in c.geom and c.efc_address>=0]
    assert contacts
    assert [float(c.friction[0]) for c in contacts]==pytest.approx([mu]*len(contacts),abs=.006)
