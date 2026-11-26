"""Read-only native Harpy preview on the composed Northwest Cirque stage."""

import asyncio
from hashlib import sha256
import hmac
from pathlib import Path

import numpy as np
from fastapi import FastAPI, WebSocket, WebSocketDisconnect

from vtx import cirque_stage
from vtx.harpy import plant
from vtx.live_server import world_fingerprint
from vtx.world import make_world


SCENARIO = "northwest-cirque"
RENDER_ASSET = "res://flight/harpy_rig.gd"
READINESS_REASON = "Flight awaits measured wing loads, booster response and installed suit mass properties."


class CirquePreview:
    def __init__(self, world=None, expected_hash=cirque_stage.STAGE_FINGERPRINT):
        # Only the ledge is simulated in inspection mode. Retain its reviewed
        # collider set and distinguish that from the map the client displays.
        physics_world = make_world(cirque_stage.STAGE_KEY)
        if world is None:
            world = physics_world
        physics_hash = world_fingerprint(physics_world)
        world_hash = world_fingerprint(world)
        if (
            world_hash != expected_hash
            or physics_hash != cirque_stage.STAGE_FINGERPRINT
            or world.vaderland.get("cirque_stage") != physics_world.vaderland["cirque_stage"]
        ):
            raise ValueError("The runtime did not load the reviewed Northwest Cirque stage.")
        harpy = plant.Harpy(physics_world)
        self.environment = {
            "id": world.id,
            "version": world.version,
            "scenario": SCENARIO,
            "displayed_world_sha256": world_hash,
            "physics_world_sha256": physics_hash,
            "mujoco_hfield_sha256": sha256(
                np.ascontiguousarray(harpy.model.hfield_data, dtype="<f4").tobytes()
            ).hexdigest(),
        }
        self.world = {**world.public(), **self.environment}
        provenance = {
            "design_archive_sha256": plant.REFERENCE_SHA256,
            "plant_sha256": sha256(Path(plant.__file__).read_bytes()).hexdigest(),
            "render_asset": RENDER_ASSET,
        }
        self.identity = {
            "variant": plant.VARIANT,
            "label": plant.LABEL,
            "verified": True,
            "experimental": True,
            "simulation_only": True,
            "launch_available": False,
            "readiness_reason": READINESS_REASON,
            "config_sha256": provenance["plant_sha256"],
            "provenance": provenance,
        }
        # Settle through the same contact physics used by the offline checks.
        for _ in range(round(1.0 / harpy.model.opt.timestep)):
            harpy.step()
        snapshot = harpy.snapshot()
        if not snapshot["supported"]:
            raise ValueError("The Harpy preview did not settle on the launch ledge.")
        self.view = {
            "active": False,
            "authority": "manual",
            "mode": "preview",
            "run_id": None,
            "paused": False,
            "time_scale": 1.0,
            "environment": self.environment,
            "observation": {
                "t_s": snapshot["t_s"],
                "baro_m": snapshot["position_enu_m"][2],
                "velocity_world_m_s": snapshot["velocity_enu_m_s"],
            },
            "rendering_truth": {
                **snapshot,
                "support_count": len({skid for _, skid, _ in harpy.support_contacts()}),
                "variant": plant.VARIANT,
                "config_sha256": self.identity["config_sha256"],
                "provenance": provenance,
            },
        }


def create_app(preview, access_token, lifespan):
    app = FastAPI(title="VTX Northwest Cirque Harpy Preview", lifespan=lifespan,
                  docs_url=None, redoc_url=None, openapi_url=None)
    bearer = b"Bearer " + access_token.encode("ascii")

    @app.websocket("/ws")
    async def stream(socket: WebSocket):
        authorization = socket.headers.get("authorization", "").encode("utf-8")
        if not hmac.compare_digest(authorization, bearer):
            await socket.close(code=1008)
            return
        await socket.accept()
        try:
            while True:
                await socket.send_json(preview.view)
                await asyncio.sleep(0.1)
        except (WebSocketDisconnect, OSError):
            pass

    return app
