"""Build the portable VTX game with the original Road cockpit and world renderer."""

from argparse import ArgumentParser
from hashlib import file_digest
import json
import os
from pathlib import Path, PurePosixPath
import shutil
import subprocess
import sys
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))
from native import build_windows as stock
from scripts.launch_unified import ROAD_GAME_QUALITIES

REVIEWED_ROAD = "274d125e00fe47d859a54c63472fb40890978e5b"
REVIEWED_ROAD_RENDERER = "15c006ecc09b8c4c8431151383891fb2955a488f"
PLAYGROUNDS_BASE = "a39383e54664e956d8db3418b44a4b37cb960f3e"
SCENARIO_PATH = "native/runtime/scenarios.json"
GAME_PATHS = (*stock.GAME_PATHS, stock.RICOCHET_COMPONENT_REGISTER, "scripts/launch_unified.py", SCENARIO_PATH)
LAUNCHERS = ("Launch VTX.cmd", "Launch VTX Playgrounds.cmd")
PACKAGE_NAME = "VTX-Original-Game-win-x64.zip"
PORT = 55944

# Run against the staged embedded runtime without binding a socket or opening Edge.
OFFLINE_PROBE = """
import asyncio
import importlib
import json
from pathlib import Path
import sys

game, mode, pin, expected = Path(sys.argv[1]), sys.argv[2], sys.argv[3], sys.argv[4]
sys.path.insert(0, str(game / 'scripts'))
launcher = importlib.import_module('launch_unified')
registry = launcher.road_game_registry()
port = 55944
assert launcher.cockpit_url(port, road_game=True) == f'http://127.0.0.1:{port}/?quality=high'
assert launcher.cockpit_url(port) == f'http://127.0.0.1:{port}/'
assert launcher.cockpit_url(port, road_game=True, fps=0).endswith('?quality=high&fps=0')
assert launcher.cockpit_url(port, road_game=True, quality='ultra').endswith('?quality=ultra&fps=0')
assert launcher.cockpit_url(port, road_game=True, quality='ultra', fps=144).endswith('?quality=ultra&fps=144')
assert launcher.cockpit_url(port, road_game=True, fps=144).endswith('?quality=high&fps=144')

from vtx import live_server
from vtx.ricochet.hull_geometry import load_f03_main_hull_mesh
from vtx.world import make_world

assert live_server.lab is None and live_server.RUNTIME_SOURCE_SHA256 == pin
for scenario in registry.values():
    launcher.verify_road_world(live_server, make_world(scenario['environment']), scenario)
lab = launcher.prepare_road_game(live_server, mode, registry)
scenario = registry[mode]
assert not lab.active
fresh = expected == 'fresh'
if fresh:
    assert not lab.inspection_selection_known and not lab.inspection_path.exists()
    # Exercise the same explicit selection request the original cockpit sends.
    asyncio.run(live_server.model_preview({
        'airframe_variant': scenario['aircraft'],
        'environment': scenario['environment'],
        'start_configuration': scenario['start_configuration'],
    }))
assert lab.inspection_selection_known and lab.aircraft.data.time == 0.0
assert lab.inspection_path.is_file() and lab.aircraft.start_configuration == scenario['start_configuration']
identity = asyncio.run(live_server.identity())
assert identity['variant'] == scenario['aircraft'] and identity['verified']
world = asyncio.run(live_server.world())
assert (world['id'], world['version'], world['displayed_world_sha256']) == (
    scenario['environment'], scenario['version'], scenario['world_hash'],
)
assert any(getattr(route, 'path', None) == '/ws' for route in live_server.app.routes)
load_f03_main_hull_mesh()
print(json.dumps({'world_id': world['id'], 'world_version': world['version'],
                  'world_sha256': world['displayed_world_sha256'], 'phantom': identity,
                  'fresh_start_required_vehicle_selection': fresh,
                  'parked_physics_time_s': float(lab.aircraft.data.time), 'active_sortie': lab.active}))
"""


def verify_archive(stage, archive):
    expected = {stage.name + "/" + path.relative_to(stage).as_posix(): path
                for path in stage.rglob("*") if path.is_file()}
    with ZipFile(archive) as package:
        names = package.namelist()
        if len(names) != len({name.casefold() for name in names}) or set(names) != set(expected):
            raise ValueError("The archive list differs from the verified stage.")
        if package.testzip() is not None:
            raise ValueError("ZIP CRC verification failed.")
        for name in names:
            parts = PurePosixPath(name).parts
            if parts[0] != stage.name or ".." in parts or "\\" in name or ":" in name:
                raise ValueError(f"Unexpected archive path: {name}")
            with package.open(name) as stream:
                if file_digest(stream, "sha256").hexdigest() != stock.file_sha(expected[name]):
                    raise ValueError(f"Archive bytes differ from stage: {name}")
    return len(names)


def check_staged_runtime(stage, receipts, runtime_pin):
    python = stage / "runtime/python.exe"
    game = stage / "game"
    registry = json.loads((game / SCENARIO_PATH).read_text(encoding="utf-8"))
    modes = {}
    for mode in ("standard", "playgrounds"):
        scenario = registry[mode]
        check_data = receipts / f"check-unused-{mode}-data"
        check_edge = receipts / f"check-unused-{mode}-edge"
        cmd = [str(python), "-B", str(game / "scripts/launch_unified.py"), "--desktop",
               "--road-game", mode, "--check", "--data-root", str(check_data),
               "--desktop-profile", str(check_edge)]
        check = subprocess.check_output(cmd, cwd=game, text=True)
        ultra_check = subprocess.check_output([*cmd, "--quality", "ultra"], cwd=game, text=True)
        if "?quality=ultra&fps=0;" not in ultra_check:
            raise ValueError("The Ultra preset did not request uncapped rendering.")
        if check_data.exists() or check_edge.exists():
            raise ValueError("The offline launch check unexpectedly created a profile.")
        env = dict(os.environ, VTX_DATA_ROOT=str(receipts / f"parked-{mode}"), VTX_ENFORCE_RELEASE="0",
                   VTX_DEFAULT_ENVIRONMENT=scenario["environment"])
        cmd = [str(python), "-B", "-c", OFFLINE_PROBE, str(game), mode, runtime_pin]
        parked = subprocess.check_output([*cmd, 'fresh'], cwd=game, env=env, text=True)
        reopened = subprocess.check_output([*cmd, 'reopen'], cwd=game, env=env, text=True)
        modes[mode] = {"launch_check": check.splitlines(), "ultra_uncapped_launch_check": ultra_check.splitlines(),
                       "explicit_vehicle_selection": json.loads(parked),
                       "reopened_existing_selection": json.loads(reopened)}
    return modes


def pinned_sources():
    revision = stock.git_text("rev-parse", "HEAD")
    if stock.git_text("status", "--porcelain=v1", "--untracked-files=all"):
        raise ValueError("Build from a clean, isolated commit.")
    stock.run("git", "merge-base", "--is-ancestor", PLAYGROUNDS_BASE, revision)
    if stock.git_text("rev-parse", f"{REVIEWED_ROAD}:public/vtx-env/vaderland") != REVIEWED_ROAD_RENDERER:
        raise ValueError("The reviewed Road rendering reference changed.")
    runtime_pin = json.loads(stock.git_text("show", f"{revision}:{stock.RUNTIME_REGISTRY}"))["integrated_runtime_sha256"]
    if stock.source_hash(ROOT / "src/vtx") != runtime_pin:
        raise ValueError("The checkout differs from its integrated runtime pin.")
    return revision, runtime_pin


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True, help="New package directory")
    parser.add_argument("--runtime-from", type=Path, required=True, help="Verified Windows portable runtime folder")
    args = parser.parse_args()
    if sys.platform != "win32":
        parser.error("Build on Windows.")
    revision, runtime_pin = pinned_sources()
    output = args.output.resolve()
    output.mkdir()
    stage = output / "VTX"
    game = stage / "game"
    stock.copy_tracked_files(game, revision, GAME_PATHS)
    (game / "BUILD_COMMIT").write_text(revision + "\n", encoding="ascii")
    if stock.source_hash(game / "src/vtx") != runtime_pin:
        raise ValueError("The packaged physics differs from its integrated runtime pin.")
    if stock.file_sha(game / "public/assets/phantom-a10b-visual.glb") != stock.MODEL_SHA256:
        raise ValueError("The bundled Phantom visual differs from its pin.")
    tracked = subprocess.check_output(["git", "ls-tree", "-r", "-z", "--name-only", revision, "--", *GAME_PATHS],
                                      cwd=ROOT).decode("utf-8").split("\0")
    paths = [path for path in tracked if path]
    for name in paths:
        if stock.file_sha(ROOT / name) != stock.file_sha(game / name):
            raise ValueError(f"Staged game source mismatch: {name}")
    print(f"Staged {len(paths)} tracked game files.", flush=True)

    runtime_versions = stock.stage_runtime(stage, args.runtime_from.resolve(strict=True), revision)
    folder = Path(__file__).resolve().parent
    for name in LAUNCHERS:
        shutil.copy2(folder / name, stage / name)
    shutil.copy2(folder / "ORIGINAL_GAME.md", stage / "README.md")
    identity = check_staged_runtime(stage, output, runtime_pin)
    manifest = {
        "type": "Original VTX desktop game using the Road renderer and browser cockpit",
        "source_git_commit": revision,
        "source_git_tree": stock.git_text("rev-parse", f"{revision}^{{tree}}"),
        "playgrounds_base": PLAYGROUNDS_BASE,
        "physics_source_sha256": runtime_pin,
        "full_frontend_tree": stock.git_text("rev-parse", f"{revision}:public"),
        "vaderland_renderer_tree": stock.git_text("rev-parse", f"{revision}:public/vtx-env/vaderland"),
        "reviewed_road_commit": REVIEWED_ROAD,
        "reviewed_road_renderer_tree": REVIEWED_ROAD_RENDERER,
        "runtime": runtime_versions,
        "phantom_visual_sha256": stock.MODEL_SHA256,
        "desktop_window": "Microsoft Edge app mode, dedicated profile",
        "default_quality": "high",
        "desktop_quality_options": list(ROAD_GAME_QUALITIES),
        "default_software_fps_cap": None,
        "manual_software_fps_cap": "--fps N (0 follows display refresh)",
        "loopback_port": PORT,
        "verified_tracked_game_files": len(paths),
        "offline_startup": identity,
    }
    (stage / "BUILD_MANIFEST.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    archive = output / PACKAGE_NAME
    print("Creating and checking the portable ZIP.", flush=True)
    stock.make_zip(stage, archive)
    entries = verify_archive(stage, archive)
    receipt = {
        "launch": str(stage / LAUNCHERS[0]),
        "launch_playgrounds": str(stage / LAUNCHERS[1]),
        "zip": str(archive),
        "zip_bytes": archive.stat().st_size,
        "zip_sha256": stock.file_sha(archive),
        "zip_entries_verified_by_crc_and_sha256": entries,
        "manifest": manifest,
    }
    receipt_path = output / "PACKAGE_VERIFICATION.json"
    receipt_path.write_text(json.dumps(receipt, indent=2) + "\n", encoding="utf-8")
    print(f"{receipt_path}\n{receipt['launch']}\n{receipt['zip_sha256']}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
