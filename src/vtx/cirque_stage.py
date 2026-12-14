"""Optional Northwest Cirque scenario geometry on the original Vaderland survey."""

from .rooftop_quarter import RooftopQuarter


STAGE_KEY = "vaderland-33-nw-cirque-stage"
STAGE_VERSION = "33.1-cirque-2"
STAGE_FINGERPRINT = "0a36086cf83d1084c8658478c1f672e016169075eae1d355ce99479dba1b9465"
BASE_WORLD = "vaderland-33"
BASE_FINGERPRINT = "3333e153ac809f473db60750c57f181207e0378e99e078a872a9a3d854317bed"
SURVEY_SOURCE = "d41e84452e398d71e1e23bd3779ad7c4485983fd"
LEDGE_ID = "cirque-launch-ledge"
LEDGE_XY = (-6954.0, 6417.0)
LEDGE_TOP_M = 2177.0
LEDGE_HALF_M = 7.0
LEDGE_BOTTOM_M = 2148.0
ROCK_STEP_ID = "cirque-ledge-rock-step"
ROCK_STEP_WIDTH_M = 2.8
ROCK_STEP_LENGTH_M = 2.4
ARRIVAL_XY = (-4786.0, 3630.0)
ARRIVAL_GROUND_M = 174.55
BENCH_FINISH_XY = (-4786.0, 3720.0)
BENCH_WIDTH_M = 3.6
LEG_WIDTHS_M = (40.0, 40.0, 40.0, 8.0)
AIRBORNE_ROUTE = (
    (-6946.43, 6407.69, 2176.0),
    (-6626.0, 6013.0, 1800.0),
    (-6076.0, 5336.0, 1040.0),
    (-4829.44, 3687.43, 219.55),
    (-4786.0, 3630.0, 192.55),
)


def align_survey_tree(world):
    """Use the reviewed northing only in the two portable, hash-pinned derivatives.

    Legacy worlds retain their original platform-specific coordinates. NumPy
    sin can differ by two ULPs here. Never round unrelated survey geometry.
    """
    if world.seed == 41031:
        for obstacle in world.obstacles:
            if obstacle["id"] == "tree-9" and obstacle["center"][1] == -123.37121412333633:
                obstacle["center"][1] = -123.37121412333636


class CirqueStage(RooftopQuarter):
    """The unchanged 33.1 survey with a separate, versioned deployable ledge."""

    id = environment_key = STAGE_KEY
    version = STAGE_VERSION
    label = "Vaderland Northwest Cirque · ledge and descent stage"
    default_departure = LEDGE_XY
    default_destination = ARRIVAL_XY

    def __init__(self, seed=41031):
        if seed != 41031:
            raise ValueError("The Northwest Cirque stage requires the surveyed Vaderland seed 41031")
        super().__init__(seed)
        align_survey_tree(self)
        apply_cirque(self)


def apply_cirque(world):
    """Attach the surveyed geometry and map markers to a checked base world."""
    world.ledge = dict(
        id=LEDGE_ID,
        kind="box",
        center=[*LEDGE_XY, (LEDGE_TOP_M + LEDGE_BOTTOM_M) / 2.0],
        half=[LEDGE_HALF_M, LEDGE_HALF_M, (LEDGE_TOP_M - LEDGE_BOTTOM_M) / 2.0],
        color="#677a8b",
        role="architecture",
        landable=True,
    )
    # A narrow threshold meets the steep natural rock on the north side of
    # the ledge. The southeast departure and the surveyed fall line stay open.
    world.rock_step = dict(
        id=ROCK_STEP_ID,
        kind="box",
        center=[LEDGE_XY[0], LEDGE_XY[1] + LEDGE_HALF_M + ROCK_STEP_LENGTH_M / 2.0, 2173.5],
        half=[ROCK_STEP_WIDTH_M / 2.0, ROCK_STEP_LENGTH_M / 2.0, 3.5],
        color="#677a8b",
        role="architecture",
        landable=False,
    )
    world.obstacles.extend([world.ledge, world.rock_step])
    world.vaderland["places"].extend([
        {"name": "Northwest Cirque ledge", "point": list(LEDGE_XY)},
        {"name": "Northwest Cirque dry finish", "point": list(ARRIVAL_XY)},
        {"name": "Dry bench traverse end", "point": list(BENCH_FINISH_XY)},
    ])
    world.vaderland["cirque_stage"] = {
        "source_world": BASE_WORLD,
        "source_world_sha256": BASE_FINGERPRINT,
        "survey_source_revision": SURVEY_SOURCE,
        "ledge": world.ledge,
        "route_leg_widths_m": list(LEG_WIDTHS_M),
        "airborne_profile": [list(point) for point in AIRBORNE_ROUTE],
        "dry_finish": list(ARRIVAL_XY),
        "dry_finish_ground_m": ARRIVAL_GROUND_M,
        "local_access": {
            "rock_step_id": ROCK_STEP_ID,
            "dry_bench": {
                "centreline": [list(ARRIVAL_XY), list(BENCH_FINISH_XY)],
                "width_m": BENCH_WIDTH_M,
            },
        },
    }
