"""Exercise the real placement endpoint offline, without starting the app or clock."""

import argparse
import asyncio
import json
import math
import os
from pathlib import Path
import sys
import tempfile
import time


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--game", type=Path, required=True, help="Candidate game folder with src, public and inputs")
    parser.add_argument("--runtime", type=Path, required=True, help="Folder containing native scenarios.json and proving_access.py")
    parser.add_argument("--output", type=Path, required=True, help="Isolated test output parent")
    args = parser.parse_args()
    game = args.game.resolve(strict=True)
    runtime = args.runtime.resolve(strict=True)
    args.output.mkdir(parents=True, exist_ok=True)
    profile = Path(tempfile.mkdtemp(prefix="placement-", dir=args.output.resolve()))
    scenario = json.loads((runtime / "scenarios.json").read_text(encoding="utf-8"))["loop-approaches"]
    os.environ.update(VTX_DATA_ROOT=str(profile), VTX_DEFAULT_ENVIRONMENT=scenario["environment"],
                      VTX_UNIFIED_VADERLAND="1", VTX_ENFORCE_RELEASE="0")
    os.environ.pop("VERCEL", None)
    sys.dont_write_bytecode = True
    sys.path[:0] = [str(runtime), str(game / "src"), str(game)]
    import proving_access

    proving_access.register()
    from vtx import live_server as server

    print("Profile", profile, "Runtime", server.RUNTIME_SOURCE_SHA256, flush=True)
    lab = server.get_lab()
    assert lab.data_root == profile and lab.world.id == scenario["environment"]
    assert lab.world.version == scenario["version"] and lab._displayed_world_sha256 == scenario["world_hash"]
    assert not lab.inspection_selection_known and lab.run_id is None and not lab.active
    loop = lab.world.vaderland["proving_loop"]
    assert loop["west_start"] == [-6100.0, -4922.0] and loop["east_start"] == [6380.4, -4890.0]
    options = {"environment": lab.world.id, "airframe_variant": "phantom-a10d", "start_configuration": "road"}
    checks = []
    for point, bearing in [(loop["west_start"], 90.0), (loop["east_start"], 270.0),
                           ([-6065.5, -4922.0], 83.7), ([-6065.5, -4922.0], 90.0)]:
        start = time.monotonic()
        view = asyncio.run(server.model_preview(dict(options, departure=point, departure_heading_deg=bearing)))
        elapsed = time.monotonic() - start
        assert view["mode"] == "inspection" and view["inspection_selection_known"]
        assert not view["active"] and not view["paused"] and view["run_id"] is None and view["mission"] is None
        assert not lab.active and not lab.paused and lab.mission is None and lab.log_path is None
        assert not lab.checkpoint_path.exists() and not (profile / "evidence/flights").exists()
        assert view["departure_heading_deg"] == bearing and view["start_configuration"] == "road"
        assert view["environment"]["displayed_world_sha256"] == scenario["world_hash"]
        truth = view["rendering_truth"]
        assert truth["variant"] == "phantom-a10d" and lab.aircraft._identity["verified"]
        assert truth["config_sha256"] == "58d12857e3d38b50deeefa982974f4e54bd37f72823218a3e5c31b9000144ba3"
        pose = truth["body_poses"]["airframe"]
        assert pose["position"][:2] == point and truth["t_s"] == 0.0
        w, x, y, z = pose["quaternion_wxyz"]
        heading = math.degrees(math.atan2(1 - 2 * (y*y + z*z), 2 * (x*y + w*z))) % 360.0
        assert abs(math.remainder(heading - bearing, 360.0)) < 0.001
        checks.append(dict(xyz=pose["position"], requested=bearing, measured=heading, response_seconds=elapsed))
        print(checks[-1], flush=True)

    previous = lab.aircraft
    saved = lab.inspection_path.read_bytes()
    try:
        asyncio.run(server.model_preview(dict(options, departure=[1e6, 1e6], departure_heading_deg=90.0)))
    except server.HTTPException as exc:
        assert exc.status_code == 422
    else:
        raise AssertionError("Out-of-world placement succeeded")
    assert lab.aircraft is previous and lab.inspection_path.read_bytes() == saved
    assert lab.run_id is None and not lab.active and lab.mission is None
    receipt = {"world": scenario["world_hash"], "runtime": server.RUNTIME_SOURCE_SHA256, "checks": checks,
               "invalid_position_rejected": True, "mission_started": False}
    (profile / "result.json").write_text(json.dumps(receipt, indent=2), encoding="utf-8")
    print("PASS placement backend", profile / "result.json", flush=True)


if __name__ == "__main__":
    main()
