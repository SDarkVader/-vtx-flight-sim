"""Unified VTX PC entry point. Physical cockpit by default; API optional.

The original cockpit lets the operator choose the first vehicle. Saved
aircraft, flights and authority remain under the operator's control.
"""
from __future__ import annotations

import argparse
from contextlib import asynccontextmanager
import hashlib
import json
import os
from pathlib import Path
import shutil
import socket
import subprocess
import sys
import threading
import time
import webbrowser
from urllib.parse import urlencode

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "src"))
VTX_HOME = Path(os.environ.get("LOCALAPPDATA") or (Path.home() / ".local" / "share")) / "VTX"
DEFAULT_PORT = 8770
PORT_SEARCH = 20
ROAD_GAME_WORLDS = {"standard": "vaderland-33", "playgrounds": "vaderland-33-playgrounds"}
ROAD_GAME_MODES = ROOT / "native" / "runtime" / "scenarios.json"
ROAD_GAME_QUALITIES = ("low", "lite", "medium", "high", "ultra")


class RevalidateFrontend:
    """Require a fresh validation of public files on every page load.

    Keep this at the launcher boundary: it does not modify the flight runtime
    fingerprint or add middleware to the frequently polled game APIs.
    """

    def __init__(self, app):
        self.app = app

    async def __call__(self, scope, receive, send):
        path = scope.get("path", "")
        if (scope["type"] != "http" or scope.get("method") not in ("GET", "HEAD")
                or any(path == prefix or path.startswith(prefix + "/")
                       for prefix in ("/api", "/docs", "/evidence"))):
            await self.app(scope, receive, send)
            return

        async def send_revalidated(message):
            if message["type"] == "http.response.start":
                headers = [(key, value) for key, value in message.get("headers", [])
                           if key.lower() != b"cache-control"]
                headers.append((b"cache-control", b"no-cache"))
                message = {**message, "headers": headers}
            await send(message)

        await self.app(scope, receive, send_revalidated)


def checkout_data_root(root: Path = ROOT) -> Path:
    """One data folder per checkout, so a checkpoint left by another clone or an
    older build can never block this one. Stable across updates of the same clone,
    so its own interrupted flights are still recovered."""
    root = root.resolve()
    tag = hashlib.sha256(str(root).lower().encode()).hexdigest()[:8]
    return VTX_HOME / "checkouts" / f"{root.name.strip('-') or 'vtx'}-{tag}"


DEFAULT_DATA_ROOT = Path(os.environ["VTX_DATA_ROOT"]) if os.environ.get("VTX_DATA_ROOT") else checkout_data_root()


def port_available(host: str, port: int) -> bool:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as sock:
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        return sock.connect_ex((host, port)) != 0


def first_free_port(start: int, count: int = PORT_SEARCH) -> int:
    for port in range(start, start + count):
        if port_available("127.0.0.1", port):
            return port
    raise RuntimeError(f"No free port in {start}-{start + count - 1}; another simulator may be running")


def configure(data_root: Path, port: int) -> None:
    if not (1024 <= port <= 65535):
        raise ValueError("Invalid TCP port")
    if not port_available("127.0.0.1", port):
        raise RuntimeError(f"Port {port} is already occupied; refusing to replace or stop the running flight")
    os.environ["VTX_DATA_ROOT"] = str(data_root.resolve())
    os.environ["VTX_ENFORCE_RELEASE"] = "0"


def find_edge():
    installed = (Path(os.environ[key]) / "Microsoft/Edge/Application/msedge.exe"
                 for key in ("ProgramFiles(x86)", "ProgramFiles", "LOCALAPPDATA") if key in os.environ)
    return next((path for path in installed if path.is_file()), shutil.which("msedge"))


def open_cockpit(url, desktop=False, profile=None):
    if desktop and os.name == "nt":
        edge = find_edge()
        if edge:
            command = [str(edge), f"--app={url}"]
            if profile is not None:
                command += [f"--user-data-dir={profile.resolve()}",
                            "--no-first-run", "--no-default-browser-check", "--disable-background-mode"]
            subprocess.Popen(command)
            return
        if profile is not None:
            raise RuntimeError("Microsoft Edge is required for the VTX Game profile.")
    webbrowser.open(url)


def road_game_registry():
    """Reuse the canonical and Playgrounds identities from the packaged registry."""
    all_scenarios = json.loads(ROAD_GAME_MODES.read_text(encoding="utf-8"))
    registry = {mode: all_scenarios[mode] for mode in ROAD_GAME_WORLDS}
    for mode, environment in ROAD_GAME_WORLDS.items():
        scenario = registry[mode]
        if (scenario.get("environment") != environment or scenario.get("inspection_only")
                or scenario.get("aircraft") != "phantom-a10d"):
            raise ValueError(f"Unexpected Road game scenario {mode!r}.")
    return registry


def prepare_road_game(simulator, mode, registry):
    lab = simulator.get_lab()
    if lab.recovery_blocked:
        return lab
    if not lab.inspection_selection_known:
        verify_road_world(simulator, lab.world, registry[mode])
    else:
        for scenario in registry.values():
            if lab.world.id == scenario["environment"]:
                verify_road_world(simulator, lab.world, scenario)
    return lab

def verify_road_world(simulator, world, scenario):
    if (world.id, world.version, simulator.world_fingerprint(world)) != (
        scenario["environment"], scenario["version"], scenario["world_hash"]
    ):
        raise RuntimeError(f"The shipped {scenario['title']} world did not match its reviewed identity.")


def cockpit_url(port, road_game=False, fps=None, quality=None):
    selected_quality = quality or ("high" if road_game else None)
    options = {"quality": selected_quality} if selected_quality else {}
    if fps is None and road_game and selected_quality != "high":
        fps = 0
    if fps is not None:
        options["fps"] = fps
    return f"http://127.0.0.1:{port}/" + (f"?{urlencode(options)}" if options else "")


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", type=int, default=None,
                        help=f"Fixed port (refused if busy). Default: first free port from {DEFAULT_PORT}")
    parser.add_argument("--data-root", type=Path, default=DEFAULT_DATA_ROOT)
    parser.add_argument("--initial-environment", help="Environment for a new workspace")
    parser.add_argument("--no-browser", action="store_true")
    parser.add_argument("--desktop", action="store_true", help="Bind locally and open a dedicated Windows app window")
    parser.add_argument("--road-game", choices=ROAD_GAME_WORLDS,
                        help="Open the original cockpit with a reviewed Vaderland world")
    parser.add_argument("--desktop-profile", type=Path, help="Use a dedicated Microsoft Edge profile")
    parser.add_argument("--quality", choices=ROAD_GAME_QUALITIES, help="Choose the desktop graphics preset")
    parser.add_argument("--fps", type=int, help="Optional manual render cap in frames per second (0 disables it)")
    parser.add_argument("--check", action="store_true", help="Check configuration without launching")
    args = parser.parse_args(argv)
    if args.fps is not None and args.fps < 0:
        parser.error("--fps must be zero or a positive integer")
    if args.desktop_profile and (not args.desktop or os.name != "nt" or not find_edge()):
        parser.error("--desktop-profile requires --desktop and Microsoft Edge on Windows")
    if args.road_game:
        if not args.desktop_profile:
            parser.error("--road-game requires a dedicated --desktop-profile")
        if args.initial_environment not in (None, ROAD_GAME_WORLDS[args.road_game]):
            parser.error("conflicting --road-game and --initial-environment")
        args.initial_environment = ROAD_GAME_WORLDS[args.road_game]
    if args.port is None:
        args.port = first_free_port(DEFAULT_PORT)
    configure(args.data_root, args.port)
    if args.initial_environment:
        os.environ["VTX_DEFAULT_ENVIRONMENT"] = args.initial_environment
    checkpoint = args.data_root / "pilot" / "live-flight-checkpoint.json"
    if checkpoint.exists():
        print(f"Note: an interrupted flight is saved at {checkpoint}; it will be offered for recovery.", flush=True)
    registry = road_game_registry() if args.road_game else None
    url = cockpit_url(args.port, args.road_game, args.fps, args.quality)
    if args.check:
        if args.road_game:
            print(f"VTX Game ({args.road_game}): {url}; Edge profile: {args.desktop_profile.resolve()}", flush=True)
        print(f"VTX unified launch OK: port={args.port}, data={args.data_root.resolve()}, no flight started", flush=True)
        return 0

    import uvicorn
    if args.road_game:
        from vtx import live_server
        app = live_server.app
        original_lifespan = app.router.lifespan_context

        @asynccontextmanager
        async def road_game_lifespan(application):
            prepare_road_game(live_server, args.road_game, registry)
            async with original_lifespan(application):
                yield

        app.router.lifespan_context = road_game_lifespan
    else:
        from vtx.dashboard_site import app

    host = "127.0.0.1" if args.desktop else "0.0.0.0"
    server = uvicorn.Server(uvicorn.Config(RevalidateFrontend(app), host=host, port=args.port, log_level="warning"))
    if not args.no_browser:
        def open_when_ready():
            for _ in range(120):
                if server.started:
                    open_cockpit(url, args.desktop, args.desktop_profile)
                    return
                time.sleep(0.5)
        threading.Thread(target=open_when_ready, daemon=True).start()
    print(f"VTX unified cockpit: port={args.port}, data={args.data_root.resolve()}, physics mode=live", flush=True)
    if args.road_game:
        # Reserve the private port before startup can open this package's save files.
        # A simultaneous double-click then fails before either workspace is shared.
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as listener:
            listener.setsockopt(socket.SOL_SOCKET, socket.SO_EXCLUSIVEADDRUSE, 1)
            try:
                listener.bind((host, args.port))
            except OSError as exc:
                print(f"VTX Game could not reserve loopback port {args.port}: {exc}", file=sys.stderr)
                return 1
            server.run(sockets=[listener])
    else:
        server.run()
    return 0 if server.started else 1


if __name__ == "__main__":
    raise SystemExit(main())
