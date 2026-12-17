"""Export the native VTX Windows package and its verified offline runtime."""

import argparse
from hashlib import file_digest, sha256
import json
from pathlib import Path
import re
import shutil
import struct
import subprocess
import sys
from zipfile import ZIP_DEFLATED, ZipFile


ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "native"
BASE = "274d125e00fe47d859a54c63472fb40890978e5b"
RUNTIME_SHA256 = "bed80ec18f8c30fedf7723b05db37ca726e692d6fd8e9d7f75a46fd5e9cdaac5"
MODEL_SHA256 = "45364301f2950ca57e5b34ac73d29b0abe11471dd82f0fe0e5068da70418a93e"
RICOCHET_COMPONENT_REGISTER = "docs/ricochet/components/components.json"
RUNTIME_REGISTRY = "inputs/flight_revisions.json"
RUNTIME_LOCK = "packaging/windows/runtime-win-x64.txt"
INSTALLER_SCRIPT = "packaging/windows/RoadNative.nsi"
WINDOWS_TEMPLATE_SHA256 = "d34d36f3be1a6c49c56525ae86469b92e4f417ddf0b43cf00dd80c385c4b0562"
GAME_PATHS = (
    "public", "inputs", "assets", "src/vtx", "src/harpie_study", "docs/phantom", "docs/harpy", "evidence/source",
    "LICENSE", "VERSION.txt", "experiments/ricochet/rc01_f03/model/RC01_F03_cad_stations.npz",
    "tools/harpie/run_component_assembly.py", "tools/harpie/engineering_bench.xml",
    "tools/vtx_pilot_mcp.py", "docs/AI_PILOT_CONNECTION.md",
    "pilot/flight_records/20261103T125202-92636c/PILOT_RECORD.md",
    *("evidence/phantom/" + name for name in (
        "a10_handover.json", "a10_mujoco_fragment.xml", "a10b_characteristics.json",
        "a9_handover.json", "a9_mujoco_fragment.xml", "hull_lift_vlm.json",
        "phantom_geometry.json", "wing_loads_results.json",
    )),
)


def file_sha(path):
    with path.open("rb") as stream:
        return file_digest(stream, "sha256").hexdigest()


def run(*args, **options):
    options.setdefault("cwd", ROOT)
    return subprocess.run(args, check=True, **options)


def git_text(*args):
    return run("git", *args, capture_output=True, encoding="utf-8").stdout.strip()


def require_pinned_native_checkout(revision):
    if git_text("rev-parse", "HEAD") != revision:
        raise ValueError("The Windows source ref must be checked out at HEAD.")
    if git_text("status", "--porcelain=v1", "--untracked-files=all", "--", "native", "packaging/workspaces", RUNTIME_LOCK, INSTALLER_SCRIPT, "packaging/windows/r10_update.py", "packaging/windows/Update Meridian.cmd"):
        raise ValueError("The pinned native source has local changes. Build from a clean checkout.")


def resolve_source_ref(ref):
    revision = git_text("rev-parse", "--verify", "--end-of-options", f"{ref}^{{commit}}")
    require_pinned_native_checkout(revision)
    registry = json.loads(git_text("show", f"{revision}:{RUNTIME_REGISTRY}"))
    runtime_sha256 = registry.get("integrated_runtime_sha256")
    if not isinstance(runtime_sha256, str) or not re.fullmatch(r"[0-9a-f]{64}", runtime_sha256):
        raise ValueError("The pinned commit has no valid integrated runtime SHA-256.")
    return revision, runtime_sha256


def source_hash(directory):
    digest = sha256()
    for path in sorted(directory.rglob("*.py"), key=lambda p: p.relative_to(directory).as_posix()):
        name = path.relative_to(directory).as_posix().encode()
        data = path.read_bytes()
        digest.update(len(name).to_bytes(4, "big"))
        digest.update(name)
        digest.update(len(data).to_bytes(8, "big"))
        digest.update(data)
    return digest.hexdigest()


def copy_tracked_files(destination, revision, paths, prefix=None):
    tracked = run("git", "ls-tree", "-rz", "--name-only", revision, "--", *paths, capture_output=True)
    for name in tracked.stdout.decode("utf-8").split("\0"):
        if not name:
            continue
        if name == "public/assets/harpie-zipline-physics.glb":
            # The legacy browser source stays available in Git for old replays.
            continue
        relative = Path(name)
        source = ROOT / relative
        if source.is_symlink():
            raise ValueError(f"Unexpected symlink in portable package: {name}")
        target = destination / (relative.relative_to(prefix) if prefix else relative)
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(source, target)


# R07 live Argon and replay deliberately have different rigs. Verify the
# canonical Windows bytes separately from the enclosing runtime digest.
# The flight XML is generated with the current world, gear and mission. An
# archived valley XML cannot identify the active Meridian aircraft.
MERIDIAN_ARGON_FILES = {
    "public/assets/airframe-r6-connected-r2.glb": "0e91bb0667bcc5d756ad0478a0d7bf86525263ecd2e8289d7e64fe3773186a04",
    "public/assets/airframe-r6.glb": "d001ae20ba7665cbdbb8e910e4006df07bc855cbcf85c58211ff81e04ac82034",
    "evidence/source/airframe_ledger_r6.json": "787b032b82c724984a88df596e81708687a5ae5f4d23396113e88fc1a162ab3e",
    "src/vtx/aircraft.py": "b9072611d3032e3bab380c2f9047c380d34ad91a34a7d2314313d224de92c86a",
}
MERIDIAN_ARGON_SCRIPTS = {
    "flight/road_air_vehicle.gd": "9d93145209a3d81873c0c8a7b26e60ebd70737ede4f24f0407d1a5f6c7521a21",
    "flight/r6_manual_yaw.gd": "ad51bee4441b9841f0e44585f436b2d0657ee111e4862099145798b3a90f8958",
    "runtime/r6_placement.py": "c2f8100263d590d60cbad4885d1ca603a7c6cd5769820e824cd2bd7768b3d57e",
}


# Meridian reads the station geometry from the Godot pack and the cargo
# catalogue from the adjacent game directory. Both must ship on first run.
MERIDIAN_WORLD_DATA = {
    "world/freight01/surfaces.bin": "5524840c929180caaa810deb3a16c0112e239635238cc5abc0dd5745a3327443",
    "world/freight01/surfaces.json": "895961a85260281dbcb49d4fd350b965af1281d52352dc4642c35508a4159acb",
    "world/meridian-courts.bin": "b9803457f86f837ea39e211993f684b59fdb55d62d1acd55b85a38a5ae179bc1",
    "runtime/ovb_sites.json": "32c681ceed21b8b80f3d8240621813b8ffe3cc51601423c768c326ba8545a1f0",
}


def require_meridian_world(game, native):
    def check(path, expected):
        if path.is_symlink() or not path.is_file() or file_sha(path) != expected:
            raise ValueError(f"Meridian world asset missing or changed: {path}")

    preset = (native / "export_presets.cfg").read_text(encoding="utf-8")
    included = re.search(r'^include_filter="([^"]*)"', preset, re.MULTILINE)
    if not included or not MERIDIAN_WORLD_DATA.keys() <= set(included[1].split(",")):
        raise ValueError("Meridian export omits required world data.")
    for name, digest in MERIDIAN_WORLD_DATA.items():
        check(native / name, digest)

    assets = game / "assets"
    catalogue = assets / "vtx_ovb"
    manifest = catalogue / "manifest.json"
    check(manifest, "47b8b223036ed2de6f8fd912e337fd955f79e82fc49929b6054c76c1907c7615")
    data = json.loads(manifest.read_bytes())
    check(catalogue / data["spec"], data["spec_sha256"])
    for entry in data["assets"]:
        for field, key in (("glb", "glb_sha256"), ("mjcf", "mjcf_sha256"), ("fragment_mjcf", "fragment_sha256")):
            check(catalogue / entry[field], entry[key])

    # Reuse the same render-skin pins as the runtime loader.
    source = (native / "world/ovb_finish.gd").read_text(encoding="utf-8")
    finishes = dict(re.findall(r'"(C0[1-6])":\s*"([0-9a-f]{64})"', source))
    if len(finishes) != 6:
        raise ValueError("Missing Meridian cargo finish identities.")
    for code, digest in finishes.items():
        check(assets / "vtx_cargo_finish" / (code + ".glb"), digest)


def require_meridian_argon(game, native, *, staged=False):
    for relative, expected in MERIDIAN_ARGON_FILES.items():
        path = game / relative
        if path.is_symlink() or not path.is_file() or file_sha(path) != expected:
            raise ValueError(f"Meridian Argon R6 payload mismatch: {relative}")
    for relative, expected in MERIDIAN_ARGON_SCRIPTS.items():
        path = native / relative
        if staged and relative == "runtime/r6_placement.py":
            path = game / "r6_placement.py"
        if (path.is_symlink() or not path.is_file()
                or sha256(path.read_bytes().replace(b"\r\n", b"\n")).hexdigest() != expected):
            raise ValueError(f"Meridian Argon R6 selector, placement or yaw mismatch: {relative}")


def stage_game(output, revision, runtime_sha256, game_paths, native_source):
    # Use the reviewed Windows checkout bytes. Git archive can normalize the
    # line endings that the simulator includes in its runtime identity.
    run("git", "diff", "--quiet", revision, "--", *game_paths)
    game = output / "game"
    copy_tracked_files(game, revision, game_paths)
    (game / "BUILD_COMMIT").write_text(revision + "\n", encoding="ascii")
    shutil.copy2(native_source / "runtime" / "launch_backend.py", game / "launch_backend.py")
    shutil.copy2(native_source / "runtime" / "flight_archive.py", game / "flight_archive.py")
    shutil.copy2(native_source / "runtime" / "checkpoint_recovery.py", game / "checkpoint_recovery.py")
    if file_sha(game / "public/assets/harpie-3d08e6f4.glb") != "918dd1cd4749ad04f110c8f2a6bdc6b929a29ca4799881759eb28bf924166917":
        raise ValueError("Harpie does not match the selected Blendstra version.")
    for module in ("harpie_visual", "harpie_launch", "harpie_mission", "boat_mission",
                   "r6_placement", "meridian_vehicles", "nevaldi_manual", "meridian_summit", "meridian_headwaters", "ovb_service", "ovb_load", "mission_authority", "proving_access", "meridian_grade", "meridian_crossing",
                   "meridian_alpine", "meridian_freight", "meridian_roofs", "meridian_ribs", "mission_tours", "air_tours", "coastal_tours"):
        shutil.copy2(native_source / "runtime" / (module + ".py"), game / (module + ".py"))
    # The export project's runtime directory contains only Git-tracked files.
    for module_path in (native_source / "runtime").glob("*.py"):
        shutil.copy2(module_path, game / module_path.name)
    packages = native_source / "runtime" / "vehicle_packages"
    # Only files from the tracked export are included. These GLBs are loaded
    # directly with their original package names and byte identities.
    shutil.copytree(packages, game / "vehicle_packages",
                    ignore=shutil.ignore_patterns(".gitattributes", ".gdignore", "__pycache__", "*.pyc"))
    vehicles = json.loads((packages / "manifest.json").read_bytes())
    if set(vehicles) != {"nevaldi-nv001", "habilis"}:
        raise ValueError("Unexpected Meridian vehicle manifest")
    for spec in vehicles.values():
        root = game / "vehicle_packages" / spec["package"]
        for name, expected in spec["files"].items():
            if file_sha(root / name) != expected:
                raise ValueError(f"Vehicle package bytes changed: {name}")
    shutil.copy2(native_source / "runtime" / "scenarios.json", game / "scenarios.json")
    shutil.copy2(native_source / "runtime" / "station_contacts.json", game / "station_contacts.json")
    shutil.copy2(native_source / "runtime" / "ovb_sites.json", game / "ovb_sites.json")
    shutil.copy2(native_source / "runtime" / "cirque_session.py", game / "cirque_session.py")
    if source_hash(game / "src" / "vtx") != runtime_sha256:
        raise ValueError("Packaged source bytes do not match the verified Windows runtime.")
    for glb in (game / "public" / "assets" / "phantom-a10b-visual.glb",
                native_source / "flight" / "phantom-a10b-visual.glb"):
        if file_sha(glb) != MODEL_SHA256:
            raise ValueError(f"Aircraft GLB does not match the reviewed Phantom visual: {glb}")


def meridian_launcher(build_id):
    """Use the same entry point for a portable package and both installed shortcuts."""
    if not re.fullmatch(r"[0-9a-f]{12}", build_id):
        raise ValueError("Expected a Meridian build ID.")
    script = (SOURCE / "Play Meridian.cmd").read_text(encoding="ascii")
    marker = 'set "MERIDIAN_BUILD=portable"'
    if script.count(marker) != 1:
        raise ValueError("Missing or ambiguous Meridian launcher revision.")
    return script.replace(marker, 'set "MERIDIAN_BUILD=R10"')


def stage_scenario_launchers(output, meridian_only=False):
    registry = json.loads((output / "game" / "scenarios.json").read_text(encoding="utf-8"))
    if meridian_only:
        if "meridian" not in registry:
            raise ValueError("Missing Meridian scenario")
        launcher_name = "Play Meridian.cmd"
        revision = (output / "game" / "BUILD_COMMIT").read_text(encoding="ascii").strip()
        (output / launcher_name).write_text(meridian_launcher(revision[:12]), encoding="ascii", newline="\r\n")
        return {"meridian": dict(registry["meridian"], launcher=launcher_name)}
    for key, scenario in registry.items():
        if not re.fullmatch(r"[a-z][a-z0-9-]*", key):
            raise ValueError(f"Invalid native scenario key: {key!r}")
        name = scenario.get("launcher")
        if name is None:
            continue
        if not re.fullmatch(r"Run [A-Za-z0-9 -]+\.cmd", name):
            raise ValueError(f"Invalid native scenario launcher: {name!r}")
        with (output / name).open("x", encoding="ascii", newline="\r\n") as launcher:
            launcher.write(f'@echo off\n"%~dp0VTX Native Flight.exe" -- --scenario={key}\n')
    return registry


def verify_staged_scenarios(output, runner=()):
    game = output / "game"
    run(*runner, str(output / "runtime" / "python.exe"), "-B", "-c", """
import json
from pathlib import Path
import sys

game = Path.cwd()
sys.path.insert(0, str(game / "src"))
sys.path.insert(0, str(game))
from proving_access import register

register()
from vtx.live_server import make_world, world_fingerprint

identities = {}
playgrounds_world = None
approaches_world = None
meridian_world = None
for name, scenario in json.loads((game / "scenarios.json").read_text(encoding="utf-8")).items():
    environment = scenario["environment"]
    if environment not in identities:
        world = make_world(environment)
        identities[environment] = (world.id, world.version, world_fingerprint(world))
        if environment == "vaderland-33-playgrounds":
            playgrounds_world = world
        elif environment == "vaderland-33-meridian":
            meridian_world = world
        elif environment == "vaderland-33-loop-approaches":
            approaches_world = world
    if identities[environment] != (environment, scenario["version"], scenario["world_hash"]):
        raise ValueError("The packaged world does not match the pin for " + name)
if (game / "src/vtx/harpie_live.py").is_file():
    from vtx.harpie_live import prepare_flight

    if playgrounds_world is None:
        raise ValueError("The packaged Harpie study requires the Playgrounds scenario.")
    prepare_flight(playgrounds_world, "calm")
    if approaches_world is not None:
        prepare_flight(approaches_world, "calm")
    if meridian_world is None:
        raise ValueError("Missing graded world")
    import harpie_visual, meridian_grade, harpie_mission, mission_authority, mission_tours
    harpie_visual.install()
    meridian_grade.register_pin()
    from harpie_launch import prepare_grounded, sites
    if len(sites(meridian_world)) != 5:
        raise ValueError("Missing Harpie launch site")
    prepare_grounded(meridian_world, "calm", "tower")
""", cwd=game)


# Microsoft VC++ x64 14.51.36247.0. Keep the application-local set together.
MERIDIAN_CRT = {
    "msvcp140.dll": "7c26614e1d733892c2deac7e245ce115504b1d80592dd0a01b08e3e5a55f89ca",
    "msvcp140_atomic_wait.dll": "3d0cbfaa1bf3eecf5a3f4491d2960ee803cb994f30292c6adc4a07c498f60e2b",
    "vcruntime140.dll": "d1f4225df2cd877dbf130d5668a021dce3f94118455ff5ec952061c30afc9ce7",
    "vcruntime140_1.dll": "a7146c08f89fe5b04541ab507cdb59ff7b44534d4ba3c668a426c6450a03434e",
}


def stage_meridian_crt(built, source, runner=()):
    for name, expected in MERIDIAN_CRT.items():
        src = source / name
        if not src.is_file() or file_sha(src) != expected:
            raise ValueError(f"Supply the pinned VC++ x64 14.51.36247.0 redist directory via --vc-redist-dir ({name})")
    for name, expected in MERIDIAN_CRT.items():
        if source.resolve() != built.resolve():
            shutil.copyfile(source / name, built / name)
        if file_sha(built / name) != expected:
            raise ValueError(f"Staged VC++ dependency changed: {name}")
    # A successful import alone can silently use the build machine's installed CRT.
    run(*runner, str(built / "python.exe"), "-I", "-B", "-c", """
import ctypes, pathlib, sys
import mujoco
base = pathlib.Path(sys.executable).resolve().parent
kernel = ctypes.WinDLL("kernel32", use_last_error=True)
kernel.GetModuleHandleW.restype = ctypes.c_void_p
kernel.GetModuleFileNameW.argtypes = (ctypes.c_void_p, ctypes.c_wchar_p, ctypes.c_uint)
for name in sys.argv[1:]:
    buf = ctypes.create_unicode_buffer(32768)
    handle = kernel.GetModuleHandleW(name)
    if not handle or not kernel.GetModuleFileNameW(handle, buf, len(buf)) or pathlib.Path(buf.value).resolve() != base / name:
        raise RuntimeError(f"Expected local {name}, got {buf.value!r}")
""", *MERIDIAN_CRT)


def stage_runtime(output, original, revision, runner=(), *, crt_source=None):
    run("git", "diff", "--quiet", "8266b5cc", revision, "--", RUNTIME_LOCK)
    built = output / "runtime"
    shutil.copytree(original, built, symlinks=True, ignore=shutil.ignore_patterns("__pycache__", "*.pyc"))
    for path in built.rglob("*"):
        if path.is_symlink():
            raise ValueError(f"Unexpected symlink in packaged Python runtime: {path}")
    if (built / "python314._pth").read_text(encoding="ascii").splitlines() != [
        "python314.zip", ".", "Lib/site-packages"
    ]:
        raise ValueError("The embedded Python runtime must use only its bundled search paths.")
    if crt_source is not None:
        stage_meridian_crt(built, crt_source, runner)
    probe = run(*runner, str(built / "python.exe"), "-B", "-c",
                "import fastapi, mujoco, struct, sys, uvicorn; "
                "assert struct.calcsize('P') == 8; "
                "assert sys.version_info[:3] == (3, 14, 3); "
                "assert mujoco.__version__ == '3.17.0'; "
                "print(f'{sys.version.split()[0]}, MuJoCo {mujoco.__version__}, FastAPI {fastapi.__version__}, Uvicorn {uvicorn.__version__}')",
                capture_output=True, text=True)
    return probe.stdout.strip()


def require_windows_application(path, *, embedded_pack=False, x86_bootstrap=False):
    if x86_bootstrap and embedded_pack:
        raise ValueError("The Godot application must be x64.")
    machine, magic = (0x14C, b"\x0b\x01") if x86_bootstrap else (0x8664, b"\x0b\x02")
    with path.open("rb") as stream:
        dos = stream.read(64)
        if len(dos) != 64 or dos[:2] != b"MZ":
            raise ValueError(f"Missing Windows executable header: {path}")
        stream.seek(struct.unpack_from("<I", dos, 60)[0])
        header = stream.read(24)
        if (len(header) != 24 or header[:4] != b"PE\0\0"
                or struct.unpack_from("<H", header, 4)[0] != machine):
            raise ValueError(f"Unexpected Windows application architecture: {path}")
        optional = stream.read(struct.unpack_from("<H", header, 20)[0])
        if len(optional) < 70 or optional[:2] != magic or optional[68:70] != b"\x02\0":
            raise ValueError(f"Expected a Windows GUI application: {path}")
        if embedded_pack:
            sections = stream.read(40 * struct.unpack_from("<H", header, 6)[0])
            for offset in range(0, len(sections), 40):
                section = sections[offset:offset + 40]
                if len(section) != 40 or section[:8].rstrip(b"\0") != b"pck":
                    continue
                stream.seek(struct.unpack_from("<I", section, 20)[0])
                if stream.read(4) == b"GDPC":
                    return
            raise ValueError(f"The Windows application lacks an embedded Godot pack: {path}")


# SHA-256 of the sorted SHA256SUMS lines for the original addon v1.0.0.
# The pin covers both extension binaries, editor scripts and NVIDIA lockfile.
RTX_ADDON_SHA256 = "8af0bff9c22c91720b41849cb3b15b2cd94e4f3f438bfb3474fbff9b8047a828"
RTX_ADDON = "addons/latency_upscaling"
RTX_EXTENSION = "godot_latency_upscaling.windows.template_release.x86_64.dll"


def checked_rtx_addon(addon):
    files = sorted(p.relative_to(addon).as_posix() for p in addon.rglob("*")
                   if p.is_file() and not p.is_relative_to(addon / "bin/nvidia"))
    sums = "".join(f"{file_sha(addon / name)}  {name}\n" for name in files)
    if sha256(sums.encode()).hexdigest() != RTX_ADDON_SHA256:
        raise ValueError("Expected the original Latency & Upscaling 1.0.0 addon and NVIDIA lockfile.")
    return files


def stage_local_rtx(project, source):
    """Stage the pinned local test plugin without copying the owner's receipt."""
    files = checked_rtx_addon(source)
    meta = json.loads((source / "nvidia_runtime.json").read_text(encoding="utf-8"))
    lock = json.loads((source / "nvidia_runtime.lock.json").read_text(encoding="utf-8"))
    runtime = source / "bin/nvidia"
    receipt = json.loads((runtime / meta["acceptance_record"]).read_text(encoding="utf-8"))
    accepted = {row["file"]: row["sha256"] for row in receipt["licences"] if row["accepted"] is True}
    if (not all(str(receipt.get(key) or "").strip() for key in ("accepted_by", "how", "accepted_on"))
            or any(receipt.get(key) != meta[key] for key in ("repository", "tag", "asset", "commit"))
            or receipt.get("sha256") != lock["sha256"]
            or set(receipt["files"]) != set(lock["files"]) or set(meta["export_files"]) != set(lock["files"])
            or any(accepted.get(row["file"]) != lock["files"][row["file"]]["sha256"]
                   for row in meta["licences"] if row["acceptance"] == "required")):
        raise ValueError("The local NVIDIA runtime requires an existing acceptance for the pinned licences.")
    addon = project / RTX_ADDON
    addon.mkdir(parents=True)
    for name in files:
        target = addon / name
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source / name, target)
    checked_rtx_addon(addon)
    folder = addon / "bin/nvidia"
    folder.mkdir()
    (folder / ".gdignore").touch()
    for name, expected in lock["files"].items():
        target = folder / name
        shutil.copyfile(runtime / name, target)
        if target.stat().st_size != expected["size"] or file_sha(target) != expected["sha256"]:
            raise ValueError(f"Local NVIDIA file differs from its lockfile: {name}")
    # The addon's EditorExportPlugin places the verified runtime under nvidia/.
    config = project / "project.godot"
    contents = config.read_text(encoding="utf-8")
    if "[editor_plugins]" in contents or "[latency_upscaling]" in contents:
        raise ValueError("Review the existing plugin configuration before enabling the local RTX test.")
    with config.open("a", encoding="utf-8") as stream:
        # Streamline only loads the frame generation feature at process start.
        # Permit it here. The flight graphics panel still controls activation.
        stream.write("\n[latency_upscaling]\nfg/enabled=true\nfg/mode=1\ndlss/enabled=true\ndlss/quality=1\n")
        stream.write(f'\n[editor_plugins]\nenabled=PackedStringArray("res://{RTX_ADDON}/plugin.cfg")\n')


def verify_local_rtx(project, output):
    addon = project / RTX_ADDON
    lockfile = addon / "nvidia_runtime.lock.json"
    lock = json.loads(lockfile.read_text(encoding="utf-8"))
    exports = {f"nvidia/{name}": entry["sha256"] for name, entry in lock["files"].items()}
    if {(p.relative_to(output).as_posix()) for p in (output / "nvidia").rglob("*") if p.is_file()} != set(exports):
        raise ValueError("The Godot addon did not export exactly the locked NVIDIA runtime and notices.")
    exports[RTX_EXTENSION] = file_sha(addon / "bin" / RTX_EXTENSION)
    for name, expected in exports.items():
        if file_sha(output / name) != expected:
            raise ValueError(f"Invalid local RTX export: {name}")
    notices = output / "licenses/latency_upscaling"
    notices.mkdir(parents=True)
    for name in ("LICENSE", "THIRD_PARTY_NOTICES.md"):
        shutil.copyfile(addon / name, notices / name)
    return dict(scope="Local QA only. Do not distribute.", addon_sha256=RTX_ADDON_SHA256,
                streamline=lock["tag"], lock_sha256=file_sha(lockfile), exports_sha256=exports)


def export_project(temp, output, godot, template, source_ref, *, local_rtx_test=None, modular=False):
    project = temp / "export-project"
    if source_ref:
        copy_tracked_files(project, source_ref, ("native",), prefix="native")
    else:
        shutil.copytree(SOURCE, project, ignore=shutil.ignore_patterns(".godot", "__pycache__"))
    if local_rtx_test is not None:
        stage_local_rtx(project, local_rtx_test)
    path = project / "export_presets.cfg"
    preset = path.read_text(encoding="utf-8")
    if modular:
        preset = preset.replace("binary_format/embed_pck=true", "binary_format/embed_pck=false")
        with (project / "project.godot").open("a", encoding="utf-8") as config:
            config.write("\n[vtx]\nmodular=true\n")
    setting = 'custom_template/release=""'
    if preset.count(setting) != 1:
        raise ValueError("The Windows release preset is missing.")
    engine_template = template.as_posix()
    if '"' in engine_template or "\n" in engine_template:
        raise ValueError("Unsupported export template path.")
    path.write_text(preset.replace(setting, f'custom_template/release="{engine_template}"'), encoding="utf-8")
    command = [str(godot), "--headless", "--path", str(project)]
    with (temp / "godot-import.log").open("wb") as log:
        run(*command, "--editor", "--import", stdout=log, stderr=subprocess.STDOUT)
    executable = output / "VTX Native Flight.exe"
    with (temp / "godot-export.log").open("wb") as log:
        run(*command, "--export-release", "Windows x64", str(executable), stdout=log, stderr=subprocess.STDOUT)
    if not executable.is_file():
        raise ValueError("The Godot export did not produce a Windows executable.")
    require_windows_application(executable, embedded_pack=not modular)
    if modular:
        from modular_export import split
        split(output)
    return executable


def make_zip(output, archive):
    with ZipFile(archive, "x", compression=ZIP_DEFLATED, compresslevel=3) as package:
        for path in sorted(output.rglob("*")):
            if path.is_file():
                package.write(path, Path("VTX") / path.relative_to(output))
    (archive.parent / "SHA256SUMS.txt").write_text(f"{file_sha(archive)}  {archive.name}\n", encoding="utf-8")


def stage_benchmark(output, source, native_source):
    target = output / "benchmark-data"
    target.mkdir()
    fingerprints = {}
    for filename in ("world.json", "route.json", "provenance.json"):
        entry = target / filename
        shutil.copy2(source / filename, entry)
        fingerprints[filename] = file_sha(entry)
    shutil.copy2(native_source / "benchmark" / "Run Meridian Graphics Test.cmd", output)
    return fingerprints


def use_x86_bootstrap(compiler):
    """Prefer native NSIS. Portable NSIS 3.13 may only ship the R02 x86 setup stub."""
    for root in (compiler.parent, compiler.parent.parent):
        stubs = root / "Stubs"
        if (stubs / "lzma_solid-amd64-unicode").is_file():
            return False
        if (stubs / "lzma_solid-x86-unicode").is_file():
            return True
    raise ValueError("Cannot find the NSIS solid LZMA Unicode stub beside makensis.")


def verify_meridian_payload(stage, revision, paths):
    manifest = json.loads((stage / "BUILD_MANIFEST.json").read_bytes())
    if (manifest.get("source_git_commit") != revision or manifest.get("meridian_only_launcher") is not True
            or manifest.get("local_rtx_test") or set(manifest["scenarios"]) != {"meridian"}
            or manifest["scenarios"]["meridian"]["launcher"] != "Play Meridian.cmd"
            or (stage / "game/BUILD_COMMIT").read_text(encoding="ascii").strip() != revision
            or (stage / "Play Meridian.cmd").read_text(encoding="ascii") != meridian_launcher(revision[:12])):
        raise ValueError("Meridian installer identity does not match the staged launcher.")
    require_windows_application(stage / "VTX Native Flight.exe")
    if not all((stage / name).is_file() for name in (
            "VTX Native Flight.pck", "vehicles.pck", "environment.pck", "audio.pck", "update-public.xml")):
        raise ValueError("Missing modular R10 packages")
    actual = {p.relative_to(stage).as_posix(): file_sha(p) for p in paths
              if p.is_file() and p != stage / "BUILD_MANIFEST.json"}
    if actual != manifest["files"]:
        raise ValueError("Meridian payload changed after manifest generation.")


def compile_installer(workspace, stage, compiler, revision, *, meridian_only=False):
    build_id = "R10" if meridian_only else revision[:12]
    product = "VTX-Meridian" if meridian_only else "Vaderland-Road-Native"
    install = workspace / f"{product}-{build_id}-win-x64-Setup.exe"
    uninstall = workspace / "uninstall-files.nsh"
    script = ROOT / INSTALLER_SCRIPT
    paths = sorted(stage.rglob("*"))
    if any(path.is_symlink() or (hasattr(path, "is_junction") and path.is_junction()) for path in paths):
        raise ValueError("The Windows installer payload must contain regular files and directories.")
    installed = [(path, str(path.relative_to(stage)).replace("/", "\\")) for path in paths]
    if any(re.search(r'[\x00-\x1f"$]', value) for value in (str(stage), str(workspace), str(script),
                                                            *(name for _, name in installed))):
        raise ValueError("An installer path contains a character that NSIS cannot represent.")
    # Keep the Meridian commit marker until all checked deletions succeed so
    # a second attempt can verify the same installation after a sharing error.
    if meridian_only:
        delete = [f'  !insertmacro RemoveMeridianFile "$INSTDIR\\{name}"'
                  for path, name in installed if path.is_file() and name != "R10_CHANNEL"]
    else:
        delete = [f'  Delete "$INSTDIR\\{name}"' for path, name in installed if path.is_file()]
    directories = sorted(((path, name) for path, name in installed if path.is_dir()),
                         key=lambda entry: (-len(entry[0].parts), entry[1]))
    delete.extend(f'  RMDir "$INSTDIR\\{name}"' for _, name in directories)
    uninstall.write_text("\n".join(delete) + "\n", encoding="utf-8-sig")
    prefix = "/" if sys.platform == "win32" else "-"
    defines = []
    x86_bootstrap = False
    if meridian_only:
        verify_meridian_payload(stage, revision, paths)
        version = run(str(compiler), f"{prefix}VERSION", capture_output=True, text=True).stdout.strip()
        if not re.fullmatch(r"v?3\.13(?:\.0)?", version):
            raise ValueError("Expected NSIS 3.13.")
        defines.extend((f"{prefix}DMERIDIAN", f"{prefix}DSOURCE_REVISION={revision}"))
        x86_bootstrap = use_x86_bootstrap(compiler)
        if x86_bootstrap:
            defines.append(f"{prefix}DX86_BOOTSTRAP")
    run(str(compiler), f"{prefix}V2", *defines, f"{prefix}DBUILD_ID={build_id}", f"{prefix}DSTAGE_DIR={stage}",
        f"{prefix}DOUTPUT_FILE={install}", f"{prefix}DUNINSTALL_FILES={uninstall}", str(script))
    require_windows_application(install, x86_bootstrap=x86_bootstrap)
    (workspace / "installer.sha256").write_text(f"{file_sha(install)}  {install.name}\n", encoding="ascii")
    return install


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True, help="New build workspace")
    parser.add_argument("--godot", type=Path, required=True, help="Godot 4.7.2 console executable")
    parser.add_argument("--update-public-key", type=Path, help="R10 RSA-3072 public XML")
    parser.add_argument("--template", type=Path, required=True, help="Matching verified Windows x64 release template")
    parser.add_argument("--vc-redist-dir", type=Path, help="Microsoft x64 app-local CRT directory for Meridian")
    parser.add_argument("--runtime-from", type=Path, required=True, help="Verified preview runtime folder")
    parser.add_argument("--webview2-sdk", type=Path, help="Microsoft.Web.WebView2 1.0.3179.45 nupkg for embedded tools")
    parser.add_argument("--wine", type=Path, help="Wine launcher for the bundled Windows Python probes on Linux")
    parser.add_argument("--installer-compiler", type=Path, help="NSIS 3.13 makensis for the native installer")
    parser.add_argument("--source-ref", help="Build the exact checked-out commit and use its integrated runtime pin")
    parser.add_argument("--benchmark-data", type=Path, help="Verified Meridian world and replay data directory")
    parser.add_argument("--meridian-only", action="store_true", help="Stage the single isolated Meridian launcher.")
    parser.add_argument("--skip-zip", action="store_true", help="Stage an unpacked build for readiness checks.")
    parser.add_argument("--local-rtx-test", type=Path,
                        help="Local QA only. Path to the pinned latency_upscaling addon with accepted runtime.")
    parser.add_argument("--archive-name", default="VTX.zip", help="Filename for the Windows archive")
    args = parser.parse_args()
    if args.local_rtx_test and (not args.skip_zip or args.installer_compiler):
        parser.error("--local-rtx-test requires --skip-zip and cannot build an installer.")
    if not re.fullmatch(r"[A-Za-z0-9_-]+\.zip", args.archive_name):
        parser.error("Use a ZIP filename without a directory.")
    runner = ()
    validation = {"host": "windows"}
    if sys.platform == "linux" and args.wine:
        wine = args.wine.resolve(strict=True)
        wine_version = run(str(wine), "--version", capture_output=True, text=True).stdout.strip()
        if not wine_version.startswith("wine-"):
            parser.error("Expected a Wine launcher for bundled Windows Python verification.")
        runner = (str(wine),)
        validation = {"host": "linux", "wine": wine_version}
    elif sys.platform != "win32" or args.wine:
        parser.error("Build on Windows or specify --wine on Linux.")
    if args.installer_compiler and not args.source_ref:
        parser.error("Specify a pinned --source-ref when building an installer.")
    revision, runtime_sha256 = BASE, RUNTIME_SHA256
    game_paths = GAME_PATHS
    if args.source_ref is not None:
        revision, runtime_sha256 = resolve_source_ref(args.source_ref)
        game_paths = (*GAME_PATHS, RICOCHET_COMPONENT_REGISTER)
        if source_hash(ROOT / "src" / "vtx") != runtime_sha256:
            raise ValueError("Checkout source bytes do not match the integrated runtime pin.")
    if args.source_ref and not args.webview2_sdk:
        parser.error("Provide --webview2-sdk to include the offline developer workspaces.")
    if args.meridian_only:
        if not args.source_ref:
            parser.error("Meridian requires the integrated --source-ref. No historical fallback.")
        require_meridian_argon(ROOT, SOURCE)
        require_meridian_world(ROOT, SOURCE)
    workspace = args.output.resolve()
    workspace.mkdir()
    output = workspace / ("VTX Meridian Flight Update" if args.benchmark_data else "VTX Native Flight")
    output.mkdir()
    godot = args.godot.resolve(strict=True)
    template = args.template.resolve(strict=True)
    version = run(str(godot), "--version", capture_output=True, text=True).stdout.strip()
    if version != "4.7.2.stable.official.ed1daf0bf":
        parser.error("Expected the pinned Godot 4.7.2 stable editor.")
    template_sha256 = file_sha(template)
    if template_sha256 != WINDOWS_TEMPLATE_SHA256:
        parser.error("Expected the verified Godot 4.7.2 Windows x64 release template.")
    if args.webview2_sdk:
        run(sys.executable, "-B", str(ROOT / "packaging/workspaces/build.py"),
            str(output / "devtools"), str(args.webview2_sdk.resolve(strict=True)), *runner)
    native_ref = revision if args.source_ref is not None else None
    executable = export_project(workspace, output, godot, template, native_ref, modular=args.meridian_only,
                                local_rtx_test=args.local_rtx_test.resolve(strict=True) if args.local_rtx_test else None)
    local_rtx = verify_local_rtx(workspace / "export-project", output) if args.local_rtx_test else None
    if native_ref or local_rtx:
        # Side-by-side releases get separate settings, saved flights and checkpoint ownership.
        suffix = " RTX Test" if local_rtx else ""
        flags = "\n[vtx]\nlocal_rtx_test=true\n" if local_rtx else ""
        profile = "VTX Meridian R10" if args.meridian_only else "VTX Road Native " + revision[:12]
        (output / "override.cfg").write_text(
            f'[application]\nconfig/custom_user_dir_name="{profile}{suffix}"\n{flags}',
            encoding="utf-8",
        )
    native_source = workspace / "export-project" if native_ref else SOURCE
    stage_game(output, revision, runtime_sha256, game_paths, native_source)
    if args.meridian_only:
        require_meridian_argon(output / "game", native_source, staged=True)
        require_meridian_world(output / "game", native_source)
    runtime_versions = stage_runtime(output, args.runtime_from.resolve(strict=True), revision, runner,
                                     crt_source=(args.vc_redist_dir or args.runtime_from) if args.meridian_only else None)
    verify_staged_scenarios(output, runner)
    documents = ["README.md", "GODOT-LICENSE.txt"]
    if not args.meridian_only:
        documents.append("Run VTX Mobile.cmd")
    for name in documents:
        source_name = "MERIDIAN.md" if args.meridian_only and name == "README.md" else name
        shutil.copy2(native_source / source_name, output / name)
    if native_ref:
        # In the bundle, documentation lives below game instead of beside native.
        readme = output / "README.md"
        text = readme.read_text(encoding="utf-8")
        readme.write_text(text.replace("(../docs/AI_PILOT_CONNECTION.md)", "(game/docs/AI_PILOT_CONNECTION.md)"),
                          encoding="utf-8")
    if file_sha(template) != template_sha256:
        raise ValueError("The Windows export template changed during the build.")
    identity = {
        "type": "Local unsigned VTX native Windows x64 build",
        "physics_source": revision, "physics_source_sha256": runtime_sha256,
        "godot": version, "python_runtime": runtime_versions,
        "runtime_validation": validation, "runtime_lock_sha256": file_sha(ROOT / RUNTIME_LOCK),
        "windows_export_template_sha256": template_sha256,
        "executable_sha256": file_sha(executable), "phantom_visual_sha256": MODEL_SHA256,
        "scenarios": stage_scenario_launchers(output, args.meridian_only),
        "meridian_vehicle_registry_sha256": file_sha(output / "game/vehicle_packages/manifest.json"),
        "meridian_vehicles": json.loads((output / "game/vehicle_packages/manifest.json").read_bytes()),
        "meridian_only_launcher": args.meridian_only,
    }
    if native_ref:
        require_pinned_native_checkout(revision)
        if args.meridian_only:
            identity["argon_r6"] = {
                "variant": "r6", "display": "airframe-r6-connected-r2.glb",
                "recorded_reference": "airframe-r6.glb", "files_sha256": MERIDIAN_ARGON_FILES,
                "native_lf_sha256": MERIDIAN_ARGON_SCRIPTS,
            }
        identity.update(source_git_commit=revision, source_git_tree=git_text("rev-parse", f"{revision}^{{tree}}"),
                        native_source_tree=git_text("rev-parse", f"{revision}:native"))
    if args.benchmark_data:
        identity["meridian_benchmark_sha256"] = stage_benchmark(output, args.benchmark_data.resolve(strict=True),
                                                               native_source)
    if local_rtx:
        identity["local_rtx_test"] = local_rtx
    if args.meridian_only:
        from xml.etree import ElementTree
        import base64
        key = args.update_public_key.read_bytes() if args.update_public_key else b""
        if not key or len(key)>2048:
            parser.error("R10 requires --update-public-key")
        rsa = ElementTree.fromstring(key)
        if (rsa.tag != "RSAKeyValue" or [child.tag for child in rsa] != ["Modulus", "Exponent"]
                or len(base64.b64decode(rsa[0].text, validate=True)) != 384 or rsa[1].text != "AQAB"):
            parser.error("Expected a 3072-bit public key only")
        (output / "update-public.xml").write_text(ElementTree.tostring(rsa, encoding="unicode"), encoding="ascii")
        tools = output / "maintenance"
        tools.mkdir()
        for name in ("python.exe", "python314.dll", "python314.zip", "vcruntime140.dll",
                     "vcruntime140_1.dll", "_hashlib.pyd", "libcrypto-3.dll", "_bz2.pyd",
                     "_lzma.pyd", "_ctypes.pyd", "libffi-8.dll", "select.pyd", "_zstd.pyd"):
            shutil.copy2(output / "runtime" / name, tools / name)
        (tools / "python314._pth").write_text("python314.zip\n.\n", encoding="ascii")
        for name in ("r10_update.py", "Update Meridian.cmd"):
            shutil.copy2(ROOT / "packaging/windows" / name, output / name)
        (output / "R10_CHANNEL").write_text("R10\n", encoding="ascii")
    identity["files"] = {path.relative_to(output).as_posix(): file_sha(path)
                         for path in sorted(output.rglob("*")) if path.is_file()}
    if args.meridian_only:
        from modular_export import inventory
        identity.update(update_channel="R10", components=inventory(identity["files"]))
    (output / "BUILD_MANIFEST.json").write_text(json.dumps(identity, indent=2) + "\n", encoding="utf-8")
    if not args.skip_zip:
        make_zip(output, workspace / args.archive_name)
    print(executable, flush=True)
    if args.installer_compiler:
        print(compile_installer(workspace, output, args.installer_compiler.resolve(strict=True), revision,
                                meridian_only=args.meridian_only),
              flush=True)


if __name__ == "__main__":
    main()
