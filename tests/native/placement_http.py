"""Private loopback regression for Meridian. No lifecycle clock or cockpit."""
import argparse
import http.client
import json
import math
import os
from pathlib import Path
import secrets
import socket
import subprocess
import sys
import tempfile
import threading
import time

import numpy as np
import uvicorn


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--godot", type=Path)
    parser.add_argument("--game", type=Path, default=Path(__file__).resolve().parents[2])
    parser.add_argument("--runtime", type=Path)
    args = parser.parse_args()
    root = args.game.resolve(strict=True)
    runtime = (args.runtime or root / "native/runtime").resolve(strict=True)
    sys.path[:0] = [str(runtime), str(root/"src"), str(root)]
    args.output.mkdir(parents=True, exist_ok=True)
    session = Path(tempfile.mkdtemp(prefix="placement-http-", dir=args.output.resolve()))
    scenario = json.loads((runtime/"scenarios.json").read_bytes())["meridian"]
    token = secrets.token_urlsafe(32)
    os.environ.update(VTX_DATA_ROOT=str(session), VTX_DEFAULT_ENVIRONMENT=scenario["environment"],
                      VTX_CLOUD_ACCESS_TOKEN=token, VTX_ENFORCE_RELEASE="0", VTX_UNIFIED_VADERLAND="1")
    os.environ.pop("VERCEL", None)
    import proving_access
    proving_access.register()
    import meridian_grade
    import r6_placement
    from vtx import live_server as s

    meridian_grade.register_pin()
    s._UNIFIED_WORLD = meridian_grade.ENVIRONMENT
    r6_placement.install(s)
    lab = s.get_lab()
    assert lab._displayed_world_sha256 == scenario["world_hash"] and lab.data_root == session
    result = dict(world=lab._displayed_world_sha256, runtime=s.RUNTIME_SOURCE_SHA256, checks=[])
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        addr = sock.getsockname()
        server = uvicorn.Server(uvicorn.Config(s.app, host=addr[0], port=addr[1], lifespan="off", access_log=False))
        worker = threading.Thread(target=server.run, kwargs={"sockets": [sock]}, daemon=True)
        worker.start()
        try:
            deadline = time.monotonic() + 15
            while not server.started:
                assert worker.is_alive() and time.monotonic() < deadline
                time.sleep(.02)

            def post(point, heading, status, variant="r6", authenticated=True):
                body = dict(airframe_variant=variant, environment=lab.world.id, departure=point,
                            departure_heading_deg=heading, start_configuration="road")
                headers = {"Content-Type": "application/json"}
                if authenticated:
                    headers["Authorization"] = f"Bearer {token}"
                conn = http.client.HTTPConnection(*addr, timeout=120)
                start = time.monotonic()
                conn.request("POST", "/api/model-preview", json.dumps(body), headers)
                reply = conn.getresponse()
                view = json.loads(reply.read())
                conn.close()
                check = dict(variant=variant, xy=point, bearing=heading, http=reply.status,
                             detail=view.get("detail"), seconds=time.monotonic()-start)
                print(check, flush=True)
                result["checks"].append(check)
                assert reply.status == status, check
                if status != 200:
                    return
                assert view["mode"] == "inspection" and not view["active"] and view["run_id"] is None
                assert view["departure_heading_deg"] == heading and view["inspection_selection_known"]
                assert view["environment"]["displayed_world_sha256"] == scenario["world_hash"]
                craft = lab.aircraft
                assert craft.data.time == 0 and not np.any(craft.data.qvel)
                assert all(c.dist >= 0 for c in craft.data.contact)
                np.testing.assert_allclose(craft.data.qpos[:2], point, rtol=0, atol=1.e-7)
                basis = craft.data.xmat[craft.bids["airframe"]].reshape(3, 3)
                forward = -basis[:, 1] if variant == "r6" else basis[:, 0]
                bearing = math.degrees(math.atan2(*forward[:2])) % 360
                assert abs(math.remainder(bearing-heading, 360)) < .001
                check.update(measured=bearing, height=float(craft.data.qpos[2]), pose=craft.data.qpos[:7].tolist())
                if variant == "r6":
                    assert craft.provenance["ledger_sha256"] == "787b032b82c724984a88df596e81708687a5ae5f4d23396113e88fc1a162ab3e"
                    craft.set_command(dict(engine=1.))
                else:
                    assert craft._identity["verified"]
                for _ in range(400):
                    craft.step()
                assert not craft.crashed
                contacts = {int(g) for c in craft.data.contact if c.efc_address >= 0 for g in c.geom}
                if variant == "r6":
                    assert set(craft.foot_geoms) <= contacts
                else:
                    assert craft.support_count() == 4
                check.update(drift_m=float(np.linalg.norm(craft.data.qpos[:2]-point)),
                             speed_mps=float(np.linalg.norm(craft.data.qvel[:3])))
                print("settled", check, flush=True)
                assert check["drift_m"] < .065 and check["speed_mps"] < .03

            post([-26.4, 1237.7], 90., 401, authenticated=False)
            post([-26.4, 1237.7], 90., 200)
            post([-7.65, 638.87], 212.3, 200)
            post([-26.4, 1237.7], 90., 200)
            assert result["checks"][1]["pose"] == result["checks"][3]["pose"]
            previous = lab.aircraft
            saved = lab.inspection_path.read_bytes()
            for xy in ([-3340, 5760], [125, 125], [1e6, 0], [500, 500]):
                post(xy, 90., 422)
                assert lab.aircraft is previous and lab.inspection_path.read_bytes() == saved
            post([-26.4, 1237.7], 90., 200, "phantom-a10d")
            if args.godot:
                env = dict(os.environ, APPDATA=str(session/"roaming"), LOCALAPPDATA=str(session/"local"),
                           VTX_QA_PORT=str(addr[1]))
                for key in ("APPDATA", "LOCALAPPDATA"):
                    Path(env[key]).mkdir()
                subprocess.run([args.godot, "--headless", "--path", Path(__file__).resolve().parents[2]/"native",
                                "--script", Path(__file__).resolve().with_suffix(".gd")], env=env,
                               timeout=150, check=True)
            assert not lab.active and lab.run_id is None and not lab.checkpoint_path.exists()
            assert not (session/"evidence/flights").exists()
        finally:
            server.should_exit = True
            worker.join(10)
            assert not worker.is_alive()
    (session/"result.json").write_text(json.dumps(result, indent=2), encoding="utf-8")
    print("PASS placement HTTP", session/"result.json")


if __name__ == "__main__":
    main()
