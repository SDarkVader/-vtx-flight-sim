"""Load the reviewed Proving Apron course as a separate Vaderland world."""

import gzip
import json

import numpy as np

from .rooftop_quarter import RooftopQuarter
from .vaderland import PACK
from .world import world_fingerprint


ENVIRONMENT = "vaderland-33-proving-loop"
VERSION = "33.1-proving-r1"
BASE_WORLD_HASH = "3333e153ac809f473db60750c57f181207e0378e99e078a872a9a3d854317bed"
COURSE_FILE = PACK / "proving-loop.json.gz"


def apply_proving_loop(world):
    """Attach the reviewed course to a checked world, retaining its start and identity."""
    with gzip.open(COURSE_FILE, "rt", encoding="utf-8") as file:
        course = json.load(file)
    if (
        course["id"] != "proving-apron-grand-loop"
        or course["units"] != "m"
        or course["world_fingerprint_before_overlay"] != BASE_WORLD_HASH
    ):
        raise ValueError("The Proving Apron course requires the reviewed Vaderland 33.1 survey.")

    solids = course["solids"]
    added_ids = {solid["id"] for solid in solids}
    base_ids = {solid["id"] for solid in world.obstacles}
    if not solids or len(added_ids) != len(solids) or added_ids & base_ids or any(
        not name.startswith("proving-loop-") for name in added_ids
    ):
        raise ValueError("The Proving Apron course has invalid obstacle identities.")

    routes = course["routes"]
    added_names = {route["name"] for route in routes}
    base_names = {route["name"] for route in world.vaderland["routes"]}
    if not routes or len(added_names) != len(routes) or added_names & base_names:
        raise ValueError("The Proving Apron course has invalid route identities.")

    profile = course["profile"]
    world.obstacles.extend(solids)
    world._shells.extend((solid, np.asarray(solid["planes"])) for solid in solids if solid["kind"] == "mesh")
    world.vaderland["routes"].extend(routes)
    world.vaderland["places"].append({"name": "Proving Apron Grand Loop", "point": profile["start"]})
    world.vaderland["proving_loop"] = profile
    return profile


def proving_loop_world(seed=41031):
    world = RooftopQuarter(seed)
    if world_fingerprint(world) != BASE_WORLD_HASH:
        raise ValueError("The Proving Apron course requires the reviewed Vaderland 33.1 survey.")
    profile = apply_proving_loop(world)
    world.default_departure = profile["start"]
    world.default_destination = profile["finish"]
    world.vaderland["base_environment"] = {"id": "vaderland-33", "version": "33.1", "sha256": BASE_WORLD_HASH}
    world.id = world.environment_key = ENVIRONMENT
    world.version = VERSION
    world.label = "Vaderland · Proving Apron Grand Loop"
    return world
