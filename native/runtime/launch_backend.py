"""Start one private VTX runtime for a native Windows game process."""

import argparse
import asyncio
from contextlib import asynccontextmanager
import ctypes
import json
import multiprocessing
import os
from pathlib import Path
import secrets
import socket
import sys
import traceback


class WindowsParent:
    """Hold the original process handle so PID reuse cannot keep this server alive."""

    def __init__(self, pid):
        kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)
        kernel32.OpenProcess.argtypes = (ctypes.c_ulong, ctypes.c_int, ctypes.c_ulong)
        kernel32.OpenProcess.restype = ctypes.c_void_p
        kernel32.WaitForSingleObject.argtypes = (ctypes.c_void_p, ctypes.c_ulong)
        kernel32.WaitForSingleObject.restype = ctypes.c_ulong
        kernel32.CloseHandle.argtypes = (ctypes.c_void_p,)
        kernel32.CloseHandle.restype = ctypes.c_int
        self.kernel32 = kernel32
        self.handle = kernel32.OpenProcess(0x00100000, False, pid)
        if not self.handle:
            raise ctypes.WinError(ctypes.get_last_error())

    def is_running(self):
        # WAIT_TIMEOUT means the parent process has not signaled its exit.
        return self.kernel32.WaitForSingleObject(self.handle, 0) == 258

    def close(self):
        self.kernel32.CloseHandle(self.handle)


def write_json(path, value):
    temporary = path.with_suffix(".tmp")
    temporary.write_text(json.dumps(value, separators=(",", ":")), encoding="utf-8")
    temporary.replace(path)


def install_dashboard_data(app, session):
    """Use the Road dashboard's versioned contract with a private offline store."""
    from fastapi import Request
    from fastapi.responses import JSONResponse
    from fastapi.routing import APIRoute
    import msvcrt

    path = session.parent / "dashboard-store.json"
    lock_path = session.parent / ".dashboard-store.lock"
    limit = 1_600_000

    def read_store():
        if not path.exists():
            return {"data": "{}", "version": 1}
        if path.resolve(strict=True) != path or path.stat().st_size > 4 * limit:
            raise ValueError("Invalid local dashboard store.")
        record = json.loads(path.read_bytes())
        if not isinstance(record.get("data"), str) or type(record.get("version")) is not int:
            raise ValueError("Invalid local dashboard record.")
        return record

    async def dashboard_data(request: Request):
        try:
            if request.method == "GET":
                record = read_store()
            else:
                body = await request.body()
                if len(body) > limit:
                    return JSONResponse({"error": "Record too large"}, status_code=413)
                incoming = json.loads(body)
                if not isinstance(incoming, dict) or not isinstance(incoming.get("data"), dict):
                    return JSONResponse({"error": "Invalid dashboard record"}, status_code=400)
                if lock_path.exists() and lock_path.resolve(strict=True) != lock_path:
                    raise ValueError("Invalid local dashboard lock.")
                with lock_path.open("a+b") as lock:
                    lock.seek(0)
                    msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
                    current = read_store()
                    if incoming.get("version") != current["version"]:
                        return JSONResponse({"error": "Dashboard changed. Reload the current version."}, status_code=409)
                    record = {"data": json.dumps(incoming["data"], allow_nan=False), "version": current["version"] + 1}
                    write_json(path, record)
            return JSONResponse(record, headers={"Cache-Control": "no-store"})
        except (OSError, ValueError, AttributeError, TypeError):
            return JSONResponse({"error": "Local dashboard storage is unavailable."}, status_code=409)

    app.router.routes.insert(0, APIRoute("/api/data", dashboard_data, methods=["GET", "PUT"]))


def serve(root, session, parent_pid, scenario_key, scenario, diagnostic_preview=False):
    os.chdir(root)
    # Windows embedded Python uses an isolated ._pth and does not add the launcher directory.
    sys.path.insert(0, str(root))
    sys.path.insert(0, str(root / "src"))
    sys.dont_write_bytecode = True
    os.environ["VTX_DATA_ROOT"] = str(session)
    os.environ["VTX_DEFAULT_ENVIRONMENT"] = scenario["environment"]
    os.environ["VTX_ENFORCE_RELEASE"] = "0"
    os.environ.pop("VTX_UNIFIED_VADERLAND", None)
    if scenario.get("multi_vehicle") and scenario["environment"] in ("vaderland-33-playgrounds", "vaderland-33-loop-approaches", "vaderland-33-meridian"):
        os.environ["VTX_UNIFIED_VADERLAND"] = "1"
    os.environ.pop("VERCEL", None)
    from proving_access import register

    register()
    scoped = scenario_key == "meridian" and not diagnostic_preview and scenario.get("multi_vehicle")
    access_token = os.environ.pop("VTX_R10_COCKPIT", "") if scoped else secrets.token_urlsafe(32)
    developer_token = os.environ.pop("VTX_R10_DEVELOPER", "")
    if scoped and (len(access_token) != 64 or len(developer_token) != 64 or developer_token == access_token):
        raise RuntimeError("Start Meridian through the matching R10 cockpit")
    pilot_token = secrets.token_urlsafe(32) if scoped else access_token
    os.environ["VTX_CLOUD_ACCESS_TOKEN"] = access_token

    manifest = {
        "schema": 1,
        "scenario": scenario_key,
        "diagnostic": diagnostic_preview,
        "established": False,
        "recording_profile": os.environ.get("VTX_RECORDING_PROFILE", "engineering"),
        "environment": scenario["environment"],
        "version": scenario["version"],
        "world_hash": scenario["world_hash"],
    }
    if (scenario_key == "meridian" and scenario.get("multi_vehicle")
            and not diagnostic_preview and manifest["recording_profile"] == "compact"):
        manifest["player_save"] = os.environ.get("VTX_PLAYER_SAVE", "position")
        if manifest["player_save"] not in ("compact", "position"):
            raise ValueError("Unknown Meridian player save mode.")
    write_json(session / "native-scenario.json", manifest)

    import uvicorn
    parent = WindowsParent(parent_pid)
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as listener:
            listener.bind(("127.0.0.1", 0))
            port = listener.getsockname()[1]

            async def watch_parent():
                while parent.is_running() and not (session / "stop-server.flag").exists():
                    await asyncio.sleep(0.25)
                server.should_exit = True

            @asynccontextmanager
            async def publish_readiness(identity, world, unselected=False, startup_status="empty"):
                if unselected or (scenario.get("multi_vehicle") and identity.get("variant") == "r6"):
                    if (identity.get("variant") != "r6" or identity.get("pinned") is not False
                            or identity.get("verified") is not None or identity.get("active") is not False
                            or identity.get("run_id") is not None or identity.get("mismatches") != []):
                        raise ValueError("The idle Road simulator reported an unexpected identity.")
                elif identity.get("variant") != scenario["aircraft"] or identity.get("verified") is not True:
                    raise ValueError("The selected aircraft failed the candidate identity checks.")
                if (
                    world.get("id") != scenario["environment"]
                    or world.get("version") != scenario["version"]
                    or world.get("displayed_world_sha256") != scenario["world_hash"]
                ):
                    raise ValueError("The runtime did not load the reviewed scenario world.")
                if not parent.is_running() or (session / "stop-server.flag").exists():
                    raise RuntimeError("The native game closed during startup.")
                watcher = asyncio.create_task(watch_parent())
                try:
                    write_json(session / "initial-world.json", world)
                    if startup_status not in {"recovery", "busy"}:
                        manifest["established"] = True
                        write_json(session / "native-scenario.json", manifest)
                    write_json(session / "ready.json", {
                        "pid": os.getpid(),
                        "port": port,
                        "token": pilot_token,
                        "pilot_scoped": bool(scoped),
                        "identity": identity,
                        "scenario": scenario_key,
                        "world_hash": scenario["world_hash"],
                        "unselected": unselected,
                        "startup_status": startup_status,
                    })
                    yield
                finally:
                    watcher.cancel()
                    await asyncio.gather(watcher, return_exceptions=True)

            if scenario.get("inspection_only"):
                from cirque_session import CirquePreview, create_app
                from vtx.world import make_world

                preview = CirquePreview(make_world(scenario["environment"]), scenario["world_hash"])

                @asynccontextmanager
                async def native_preview(_app):
                    async with publish_readiness(preview.identity, preview.world):
                        yield

                app = create_app(preview, access_token, native_preview)
            else:
                from vtx import live_server as simulator

                from flight_archive import check_prior_session, install_flight_archive

                import harpie_visual
                import r6_placement
                harpie_visual.install()
                r6_placement.install(simulator)
                app = simulator.app
                if scenario["environment"] == "vaderland-33-meridian":
                    import meridian_grade
                    if scenario["world_hash"] != meridian_grade.PIN or simulator.lab is not None:
                        raise ValueError("An idle verified Meridian session is required")
                    meridian_grade.register_pin()
                    simulator._UNIFIED_WORLD = meridian_grade.ENVIRONMENT
                    import meridian_freight
                    meridian_freight.install_departures(simulator, root)
                    import ovb_service
                    ovb_service.install(simulator, root)
                fleet = None
                if scenario.get("multi_vehicle") and not diagnostic_preview:
                    import boat_mission, harpie_mission, mission_authority, mission_tours
                    harpie_mission.install(simulator)
                    boat_mission.install(simulator)
                    if scenario["environment"] == "vaderland-33-meridian":
                        simulator.parked_positions = session.parent / "positions"
                        import meridian_vehicles
                        meridian_vehicles.install(simulator, root)
                    mission_authority.install(simulator, session)
                    fleet = mission_tours.install(simulator, root, scenario, session)
                install_flight_archive(simulator, session)
                install_dashboard_data(app, session)
                if scoped:
                    import pilot_boundary
                    pilot_boundary.install(simulator, access_token, pilot_token, developer_token)
                candidate_lifespan = app.router.lifespan_context

                @asynccontextmanager
                async def native_lifespan(app):
                    road_workspace = scenario.get("multi_vehicle", False) and not diagnostic_preview
                    previous = check_prior_session(session, scenario) if road_workspace else {}
                    lab = simulator.get_lab()
                    unselected = road_workspace and not lab.inspection_selection_known
                    if not road_workspace:
                        request = {
                            "airframe_variant": scenario["aircraft"],
                            "environment": scenario["environment"],
                            "start_configuration": scenario["start_configuration"],
                        }
                        if scenario_key != "standard":
                            request["departure_heading_deg"] = scenario["start_heading_deg"]
                        if "departure" in scenario:
                            request["departure"] = scenario["departure"]
                        await simulator.model_preview(request)
                    identity = await simulator.identity()
                    if previous.get("status") == "recovery":
                        lab.recovery_blocked = True
                    world = await simulator.world()
                    monitor = None
                    if road_workspace and scenario_key == "meridian":
                        from vtx import player_storage, player_position
                        lab.native_pilot_gate = True
                        if manifest.get("player_save") == "position":
                            lab.positions = player_position.Positions(session.parent / "positions")
                            lab.harbour_session.set_recording(False)
                        ready = asyncio.Event()
                        monitor = asyncio.create_task(player_storage.watch(lab, session, ready))
                        await ready.wait()
                    async with candidate_lifespan(app), publish_readiness(
                            identity, world, unselected, previous.get("status", "empty")):
                        try:
                            yield
                        finally:
                            if monitor is not None:
                                monitor.cancel()
                                await asyncio.gather(monitor, return_exceptions=True)
                            if fleet is not None:
                                await fleet.close()

                app.router.lifespan_context = native_lifespan

            server = uvicorn.Server(uvicorn.Config(
                app,
                host="127.0.0.1",
                port=port,
                access_log=False,
                use_colors=False,
                timeout_graceful_shutdown=5,
            ))
            # Use the Windows proactor for the four subprocess pipes.
            asyncio.run(server.serve(sockets=[listener]))
            if not server.started:
                raise RuntimeError("The local simulator failed to start. See backend.log.")
    finally:
        parent.close()
        (session / "ready.json").unlink(missing_ok=True)
        (session / "initial-world.json").unlink(missing_ok=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--session", type=Path, required=True)
    parser.add_argument("--parent-pid", type=int, required=True)
    parser.add_argument("--scenario", default="standard")
    parser.add_argument("--diagnostic-preview", action="store_true")
    args = parser.parse_args()
    session = args.session.resolve(strict=True)
    root = Path(__file__).resolve().parent
    if not session.is_dir() or session == root or session.is_relative_to(root):
        parser.error("Use a separate native session directory.")
    if not (root / "src" / "vtx" / "live_server.py").is_file():
        parser.error("Missing bundled VTX runtime sources.")
    with (session / "backend.log").open("w", encoding="utf-8", buffering=1) as log:
        sys.stdout = sys.stderr = log
        try:
            scenarios = json.loads((root / "scenarios.json").read_text(encoding="utf-8"))
            if args.scenario not in scenarios:
                raise ValueError(f"Unknown native scenario {args.scenario!r}.")
            serve(root, session, args.parent_pid, args.scenario, scenarios[args.scenario], args.diagnostic_preview)
        except Exception as error:
            traceback.print_exc(file=log)
            write_json(session / "error.json", {"message": str(error)})
            return 1
    return 0


if __name__ == "__mp_main__":
    # multiprocessing.spawn imports this launcher in the harbour worker.
    # Recreate the same survey registry before deserializing a named world.
    import proving_access, boat_mission
    proving_access.register()
    boat_mission.install_worker()


if __name__ == "__main__":
    multiprocessing.freeze_support()
    raise SystemExit(main())
