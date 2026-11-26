"""Surveyed centre lines and profiles for Cathedral Speedway (east/north metres)."""

from dataclasses import dataclass
import math

import numpy as np
from scipy.interpolate import CubicHermiteSpline, CubicSpline


BEARING_EAST = 5315.56
CROSSING_NORTH = -3770.
CENTRE = (5325., -4010.)
SUNSET_TIE = (BEARING_EAST, -3654.89)
PAD = (5405., -3848.)
JUMP_EAST = 5495.
JUMP_LIP = -4223.
JUMP_TOUCHDOWN = -4287.
JUMP_REJOIN = -4345.
JUMP_RUNOUT_Z = 137.7


@dataclass
class Line:
    name: str
    points: np.ndarray
    width: float
    material: str
    color: str
    closed: bool = False
    profile: str = 'dirt'


def spline(points, closed=False, ends=None, spacing=2.5):
    points = np.asarray(points, dtype=float)
    if closed:
        points = np.vstack((points, points[0]))
    chain = np.r_[0., np.cumsum(np.linalg.norm(np.diff(points, axis=0), axis=1))]
    boundary = 'periodic' if closed else 'natural'
    if ends is not None:
        boundary = ((1, np.asarray(ends[0])), (1, np.asarray(ends[1])))
    curve = CubicSpline(chain, points, axis=0, bc_type=boundary)
    return curve(np.linspace(0., chain[-1], math.ceil(chain[-1] / spacing) + 1))


def oval():
    # Continuous curvature. The quintic curvature easements marry the flat
    # straights to circular bends without a steering or banking step.
    radius = 218.
    easing = 82.
    bend = math.pi * radius + easing
    distance = np.linspace(0., bend, math.ceil(bend / 1.0) + 1)
    q = np.clip(distance / easing, 0., 1.)
    r = np.clip((bend - distance) / easing, 0., 1.)
    curvature = q**3 * (10 - 15*q + 6*q*q) * r**3 * (10 - 15*r + 6*r*r) / radius
    phi = np.r_[0., np.cumsum((curvature[:-1] + curvature[1:]) * np.diff(distance)/2)]
    direction = np.column_stack((np.cos(phi), -np.sin(phi)))
    arc = np.vstack((np.zeros(2), np.cumsum((direction[1:] + direction[:-1]) * np.diff(distance)[:, None]/2, axis=0)))
    arc[:, 0] -= distance / bend * arc[-1, 0]
    arc[:, 1] *= -480. / arc[-1, 1]
    east = 5544.
    west = 5106.
    top = np.column_stack((np.linspace(west, east, 220), np.full(220, CROSSING_NORTH)))
    turn = arc[1:] + [east, CROSSING_NORTH]
    bottom = np.column_stack((np.linspace(east, west, 220)[1:], np.full(219, CROSSING_NORTH-480.)))
    left = -arc[1:] + [west, CROSSING_NORTH-480.]
    return np.vstack((top, turn, bottom, left))


def routes():
    left = (.81, .58)
    right = (-.81, .58)
    wn, ws = (5234., -3955.), (5234., -4065.)
    en, es = (5386., -3955.), (5386., -4065.)
    w = spline([wn, (5150,-3897), (5025,-3902), (4958,-3986), (4987,-4111),
                (5105,-4173), (5190,-4138), ws], ends=(right,left))
    e = spline([en, (5473,-3897), (5610,-3917), (5690,-4015), (5628,-4138),
                (5527,-4148), (5450,-4125), es], ends=(left,right))
    w_turn = spline([ws, (5270,-4010), wn], ends=(left,right))
    e_turn = spline([es, (5350,-4010), en], ends=(right,left))
    nw_se = spline([es, (5310,-4010), wn], ends=(right,right))
    sw_ne = spline([ws, (5310,-4010), en], ends=(left,left))
    handling = spline([(5020,-4015),(5055,-3944),(5148,-3942),(5190,-3990),
                       (5172,-4045),(5128,-4033),(5090,-4072),(5035,-4075)], closed=True)
    access = spline([SUNSET_TIE, (BEARING_EAST,-3735), (BEARING_EAST,-3807), (BEARING_EAST,-3848),
                     (5340,-3875), (5405,-3867)],
                    ends=((0.,-1.),(1.,0.2)))
    paddock = spline([(BEARING_EAST,-3848.), (5359,-3835), (5420,-3832), (5450,-3850),
                      (5438,-3873), (5370,-3876), (5335,-3866), (BEARING_EAST,-3848.)])
    west_link = spline([(5318,-3857),(5284,-3894),(5220,-3890),(5150,-3897)],
                       ends=((-.6,-.8),(-1.,0.)))
    east_link = spline([(5405,-3867),(5450,-3870),(5473,-3897),(5525,-3894)],
                       ends=((1.,.2),(1.,-.06)))
    practice_link = spline([(5025,-3902),(5052,-3918),(5055,-3944)],
                           ends=((.95,-.2),(.2,-.95)))
    practice_exit = spline([(5035,-4075),(5032,-4106),(4987,-4111)],
                           ends=((0.,-1.),(-1.,.1)))
    bypass = spline([(BEARING_EAST,-3706),(5210,-3696),(5118,-3690),(5000,-3712),(4902,-3744),
                     (4822,-3830),(4789,-3985),(4794,-4161),(4852,-4272),
                     (4960,-4320),(5210,-4335),(5425,JUMP_REJOIN),(JUMP_EAST,JUMP_REJOIN)],
                    ends=((-1.,0.),(1.,0.)))
    oval_entry = spline([(4995,-3713),(5045,-3725),(5100,-3748),(5165,-3766),
                         (5224,CROSSING_NORTH),(5270,CROSSING_NORTH)], ends=((.97,-.26),(1.,0.)))
    stage_bend = spline([(5473,-3897),(5502,-3935),(5504,-3984),(JUMP_EAST,-4020)],
                        ends=((.65,-.76),(0.,-1.)))
    stage_straight = np.column_stack((np.full(80,JUMP_EAST),np.linspace(-4022.,-4180.,80)))
    stage = np.vstack((stage_bend,stage_straight))
    jump = np.column_stack((np.full(84, JUMP_EAST), np.linspace(-4180., JUMP_REJOIN, 84)))
    mixed = spline([(5259,-3991),(5224,-3981),(5190,-3990),(5183,-4023),
                    (5172,-4045),(5213,-4071),(5254,-4050),(5268,-4010)],
                   closed=True)
    return {
        'oval': Line('Banked Oval', oval(), 30., 'asphalt', '#ffd179', True, 'oval'),
        'handling': Line('Flat Handling Circuit', handling, 15., 'asphalt', '#9cddff', True, 'practice'),
        'dirt-west': Line('West Dirt Loop', np.vstack((w,w_turn[1:])), 16., 'dirt', '#ffc08a', True),
        'dirt-east': Line('East Dirt Loop', np.vstack((e,e_turn[1:])), 16., 'dirt', '#ffd998', True),
        'figure-eight': Line('Dirt Figure Eight', np.vstack((w,sw_ne[1:],e[1:],nw_se[1:])), 16., 'dirt', '#e6a2ff', True),
        'mixed': Line('Mixed Short Circuit', mixed, 15., 'hardpack', '#b0f6ac', True),
        'access': Line('Sunset Tunnel Access', access, 15., 'asphalt', '#b0f6e5', False, 'access'),
        'paddock': Line('Infield Paddock', paddock, 16., 'concrete', '#f8f2db', False, 'paddock'),
        'west-link': Line('West Dirt Link', west_link, 14., 'gravel', '#c8d5cb'),
        'east-link': Line('East Dirt Link', east_link, 14., 'gravel', '#c8d5cb'),
        'handling-link': Line('Handling Entry', practice_link, 14., 'gravel', '#c8d5cb'),
        'handling-exit': Line('Handling Return', practice_exit, 14., 'gravel', '#c8d5cb'),
        'bypass': Line('Outside Bypass and Recovery', bypass, 16., 'gravel', '#e2efbb', False, 'bypass'),
        'oval-entry': Line('Oval Entry and Return', oval_entry, 15., 'asphalt', '#f5e1a9', False, 'oval-entry'),
        'jump-stage': Line('High Jump Staging', stage, 16., 'hardpack', '#fd9d89', False, 'stage'),
        'jump': Line('South Oval Jump', jump, 19., 'hardpack', '#ffb488', False, 'jump'),
    }


PROFILES = {
    # Each rise is a designed dirt feature on the outer lobe, away from crossing junctions.
    'west-rollers': [(x, y, length, rise) for x, y, length, rise in
                     [(4966,-4025,34.,.53),(4966,-4058,37.,.65),(5009,-4134,44.,.85)]],
    'east-tables': [(x, y, length, rise) for x, y, length, rise in
                    [(5673,-3962,68.,1.45),(5668,-4073,78.,2.35),(5570,-4152,70.,1.70)]],
}


# World-space southbound station measured from the staging straight.
JUMP_PROFILE = CubicHermiteSpline(
    [-45., -32., -16., 0., 15., 30., 43., 51., 55., 88., 94., 103., 112., 125., 148., 165.],
    [143.27, 143.45, 143.89, 144.89, 146.52, 148.85, 151.35, 148.3, 145.6, 149.0, 147.57, 145.10, 141.93, 138.62, 137.72, JUMP_RUNOUT_Z],
    [.007, .022, .04, .09, .132, .186, .236, -.63, -.4, -.14, -.263, -.337, -.350, -.157, -.006, 0.],
)


def smooth(u):
    u = np.clip(u, 0., 1.)
    return u**3 * (10. + u * (-15. + 6.*u))


def dirt_plane(x, y):
    return 141.1 + .007*(x-5310.) - .007*(y+4010.)


def oval_plane(x, y):
    return 145.5 + .007*(x-5310.) - .004*(y+4010.)


def entry_level(x, y, ground):
    a = smooth((x-4995.) / 125.)
    return (1.-a)*ground + a*oval_plane(x,y)
