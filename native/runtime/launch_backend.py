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


def serve(root, session, parent_pid, scenario_key, scenario):
    os.chdir(root)
    # Windows embedded Python uses an isolated ._pth and does not add the launcher directory.
    sys.path.insert(0, str(root))
    sys.path.insert(0, str(root / "src"))
    sys.dont_write_bytecode = True
    os.environ["VTX_DATA_ROOT"] = str(session)
    os.environ["VTX_DEFAULT_ENVIRONMENT"] = scenario["environment"]
    os.environ["VTX_ENFORCE_RELEASE"] = "0"
    os.environ.pop("VERCEL", None)
    access_token = secrets.token_urlsafe(32)
    os.environ["VTX_CLOUD_ACCESS_TOKEN"] = access_token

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
            async def publish_readiness(identity, world):
                if identity.get("variant") != scenario["aircraft"] or identity.get("verified") is not True:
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
                    write_json(session / "ready.json", {
                        "pid": os.getpid(),
                        "port": port,
                        "token": access_token,
                        "identity": identity,
                        "scenario": scenario_key,
                        "world_hash": scenario["world_hash"],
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

                app = simulator.app
                candidate_lifespan = app.router.lifespan_context

                @asynccontextmanager
                async def native_lifespan(app):
                    simulator.get_lab()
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
                    world = await simulator.world()
                    async with candidate_lifespan(app), publish_readiness(identity, world):
                        yield

                app.router.lifespan_context = native_lifespan

            server = uvicorn.Server(uvicorn.Config(
                app,
                host="127.0.0.1",
                port=port,
                access_log=False,
                use_colors=False,
                timeout_graceful_shutdown=5,
            ))
            server.run(sockets=[listener])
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
            serve(root, session, args.parent_pid, args.scenario, scenarios[args.scenario])
        except Exception as error:
            traceback.print_exc(file=log)
            write_json(session / "error.json", {"message": str(error)})
            return 1
    return 0


if __name__ == "__main__":
    multiprocessing.freeze_support()
    raise SystemExit(main())
