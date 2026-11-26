"""Vaderland Playground features on the reviewed base survey."""

from .cirque_stage import BASE_FINGERPRINT, BASE_WORLD, apply_cirque
from .proving_loop import apply_proving_loop
from .world import make_world, world_fingerprint


ENVIRONMENT = "vaderland-33-playgrounds"
VERSION = "33.1-playgrounds-r1"


def playgrounds_world(seed=41031):
    world = make_world(BASE_WORLD, seed)
    if world_fingerprint(world) != BASE_FINGERPRINT:
        raise ValueError("Vaderland Playgrounds requires the reviewed Vaderland 33.1 survey.")

    apply_proving_loop(world)
    apply_cirque(world)
    world.vaderland["base_environment"] = {"id": BASE_WORLD, "version": "33.1", "sha256": BASE_FINGERPRINT}
    world.id = world.environment_key = ENVIRONMENT
    world.version = VERSION
    world.label = "Vaderland Playgrounds"
    return world
