"""Vaderland Playground features on the reviewed base survey."""

from .cirque_stage import BASE_FINGERPRINT, BASE_WORLD, align_survey_tree, apply_cirque
from .proving_loop import apply_proving_loop
from .world import make_world, world_fingerprint


ENVIRONMENT = "vaderland-33-playgrounds"
VERSION = "33.1-playgrounds-r1"
SPEEDWAY_WORLD = "vaderland-33-speedway"
SPEEDWAY_FINGERPRINT = "28d9c2a5566487ebb072aa8b2620c81b8d335284831cfb1a90f42268d5ccb96f"


def playgrounds_world(seed=41031):
    world = make_world(SPEEDWAY_WORLD, seed)
    align_survey_tree(world)
    if world_fingerprint(world) != SPEEDWAY_FINGERPRINT:
        raise ValueError("Vaderland Playgrounds requires the reviewed Cathedral Speedway base.")

    apply_proving_loop(world)
    apply_cirque(world)
    world.vaderland["base_environment"] = {"id": BASE_WORLD, "version": "33.1", "sha256": BASE_FINGERPRINT}
    world.id = world.environment_key = ENVIRONMENT
    world.version = VERSION
    world.label = "Vaderland Playgrounds"
    return world
