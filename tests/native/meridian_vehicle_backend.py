"""Offline HTTP and GLB smoke for the isolated native vehicle adapters."""
import argparse
import os
from pathlib import Path
import secrets
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
from types import SimpleNamespace

from fastapi import FastAPI
from fastapi.responses import JSONResponse
import uvicorn


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    repo = Path(__file__).resolve().parents[2]
    runtime = repo / "native/runtime"
    sys.path[:0] = [str(runtime), str(repo / "src")]
    sys.dont_write_bytecode = True
    from meridian_grade import make_meridian_world
    import meridian_vehicles

    args.output.mkdir(exist_ok=True, parents=True)
    base = Path(tempfile.mkdtemp(dir=args.output.resolve()))
    os.environ.update(TEMP=str(base), TMP=str(base), APPDATA=str(base), LOCALAPPDATA=str(base))
    tempfile.tempdir = str(base)
    shutil.copytree(runtime / "vehicle_packages", base / "game/vehicle_packages")
    token = secrets.token_urlsafe()
    app = FastAPI()

    @app.middleware("http")
    async def authorize(request, call_next):
        if request.headers.get("authorization") != "Bearer " + token:
            return JSONResponse({}, status_code=401)
        return await call_next(request)

    lab = SimpleNamespace(data_root=base, world=make_meridian_world(), active=False, recovery_blocked=False)
    simulator = SimpleNamespace(app=app, get_lab=lambda:lab, harpie_session=None, _HARPIE_STOCK_MUTATIONS=set())
    meridian_vehicles.install(simulator, runtime)
    import mission_authority
    mission_authority.install(simulator, base)
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        port = sock.getsockname()[1]
        server = uvicorn.Server(uvicorn.Config(app, access_log=False, log_level="error"))
        worker = threading.Thread(target=server.run, kwargs={"sockets":[sock]}, daemon=True)
        worker.start()
        try:
            result = subprocess.run([args.godot, "--headless", "--path", str(repo / "native"),
                "--script", str(Path(__file__).with_name("meridian_vehicle_probe.gd").resolve())],
                env=dict(os.environ, VTX_PROBE_PORT=str(port), VTX_PROBE_TOKEN=token,
                         VTX_NATIVE_BUNDLE_ROOT=str(base)), check=True, timeout=180,
                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
            print(result.stdout)
            assert "MERIDIAN TRANSPORT PASS" in result.stdout and "SCRIPT ERROR" not in result.stdout
        except subprocess.CalledProcessError as error:
            print(error.stdout)
            raise
        finally:
            server.should_exit = True
            worker.join(5)


if __name__ == "__main__":
    main()
