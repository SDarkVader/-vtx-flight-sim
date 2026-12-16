"""Surveyed tributary masks and the dry Twin Falls right-bank descent."""
import numpy as np

# (east, north, full width). Stays in lockstep with the wet-rock renderer.
HEADWATERS = [[[-5497, 7042, 0.6], [-5495, 7022, 4], [-5507, 6982, 7], [-5529, 6953, 10], [-5539, 6928, 11], [-5528, 6898, 8], [-5505, 6865, 12], [-5487, 6830, 10], [-5479, 6792, 13], [-5492, 6750, 17], [-5512, 6711, 13], [-5540, 6678, 19], [-5563, 6646, 15], [-5574, 6605, 13], [-5580, 6565, 19], [-5577, 6531, 23], [-5583, 6502, 18], [-5590, 6478, 24], [-5590, 6451, 38], [-5589, 6430, 43], [-5580, 6410, 46]],
               [[-5620, 6942, 0.6], [-5620, 6928, 3], [-5616, 6884, 10], [-5629, 6825, 7], [-5620, 6777, 11], [-5626, 6740, 10], [-5623, 6690, 9], [-5615, 6642, 14], [-5595, 6592, 10], [-5580, 6565, 12]],
               [[-5332, 6954, 0.6], [-5346, 6921, 3], [-5343, 6896, 6], [-5365, 6854, 8], [-5360, 6814, 6], [-5388, 6769, 8], [-5402, 6710, 10], [-5441, 6677, 7], [-5462, 6636, 11], [-5474, 6595, 8], [-5500, 6564, 8], [-5537, 6539, 12], [-5583, 6502, 11]]]


def install_headwaters(world):
    v = world.vaderland
    falls = next(s for s in v["streams"] if s["name"] == "Twin Falls")
    river = np.asarray(falls["points"], dtype=float)
    if (falls["width_m"] != 46 or len(river) <= 135 or list(river[0]) != [-5580, 6410]
            or np.linalg.norm(river[134] - [-4847.41, 4469.46]) > 1):
        raise ValueError("Twin Falls channel changed")
    # Keep the conservative water radius local to each tapered section.
    for branch, samples in enumerate(HEADWATERS):
        for i, (a, b) in enumerate(zip(samples, samples[1:])):
            v["streams"].append(dict(name=f"Twin Falls feeder {branch+1}.{i+1}",
                                      points=[a[:2], b[:2]], width_m=max(a[2], b[2])))
    direction = river[2:136] - river[:134]
    direction /= np.linalg.norm(direction, axis=1, keepdims=True)
    bank = river[1:135] + 28. * direction[:, ::-1] * [1., -1.]
    start = np.array([-5614., 6408.])
    line = start + (bank[0] - start) * 20. / np.linalg.norm(bank[0] - start)
    points = np.vstack((start, line, bank)).round(7).tolist()
    if any(world.harbour_overlaps(*p, 2.) for p in points):
        raise ValueError("Twin Falls descent overlaps surveyed water")
    v["routes"].append(dict(name="Twin Falls descent", kind="track", width_m=4.,
                            points=points, start_gate_m=20.))
