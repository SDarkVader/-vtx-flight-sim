"""Export the native Vaderland Windows package and its verified offline runtime."""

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
    if git_text("status", "--porcelain=v1", "--untracked-files=all", "--", "native", RUNTIME_LOCK, INSTALLER_SCRIPT):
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
        relative = Path(name)
        source = ROOT / relative
        if source.is_symlink():
            raise ValueError(f"Unexpected symlink in portable package: {name}")
        target = destination / (relative.relative_to(prefix) if prefix else relative)
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(source, target)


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
    shutil.copy2(native_source / "runtime" / "proving_access.py", game / "proving_access.py")
    shutil.copy2(native_source / "runtime" / "scenarios.json", game / "scenarios.json")
    shutil.copy2(native_source / "runtime" / "cirque_session.py", game / "cirque_session.py")
    if source_hash(game / "src" / "vtx") != runtime_sha256:
        raise ValueError("Packaged source bytes do not match the verified Windows runtime.")
    for glb in (game / "public" / "assets" / "phantom-a10b-visual.glb",
                native_source / "flight" / "phantom-a10b-visual.glb"):
        if file_sha(glb) != MODEL_SHA256:
            raise ValueError(f"Aircraft GLB does not match the reviewed Phantom visual: {glb}")


def stage_scenario_launchers(output):
    registry = json.loads((output / "game" / "scenarios.json").read_text(encoding="utf-8"))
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
for name, scenario in json.loads((game / "scenarios.json").read_text(encoding="utf-8")).items():
    environment = scenario["environment"]
    if environment not in identities:
        world = make_world(environment)
        identities[environment] = (world.id, world.version, world_fingerprint(world))
        if environment == "vaderland-33-playgrounds":
            playgrounds_world = world
    if identities[environment] != (environment, scenario["version"], scenario["world_hash"]):
        raise ValueError("The packaged world does not match the pin for " + name)
if (game / "src/vtx/harpie_live.py").is_file():
    from vtx.harpie_live import prepare_flight

    if playgrounds_world is None:
        raise ValueError("The packaged Harpie study requires the Playgrounds scenario.")
    prepare_flight(playgrounds_world, "calm")
""", cwd=game)


def stage_runtime(output, original, revision, runner=()):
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
    probe = run(*runner, str(built / "python.exe"), "-B", "-c",
                "import fastapi, mujoco, struct, sys, uvicorn; "
                "assert struct.calcsize('P') == 8; "
                "assert sys.version_info[:3] == (3, 14, 3); "
                "assert mujoco.__version__ == '3.17.0'; "
                "print(f'{sys.version.split()[0]}, MuJoCo {mujoco.__version__}, FastAPI {fastapi.__version__}, Uvicorn {uvicorn.__version__}')",
                capture_output=True, text=True)
    return probe.stdout.strip()


def require_windows_application(path, *, embedded_pack=False):
    with path.open("rb") as stream:
        dos = stream.read(64)
        if len(dos) != 64 or dos[:2] != b"MZ":
            raise ValueError(f"Missing Windows executable header: {path}")
        stream.seek(struct.unpack_from("<I", dos, 60)[0])
        header = stream.read(24)
        if (len(header) != 24 or header[:4] != b"PE\0\0"
                or struct.unpack_from("<H", header, 4)[0] != 0x8664):
            raise ValueError(f"Expected a 64-bit Windows application: {path}")
        optional = stream.read(struct.unpack_from("<H", header, 20)[0])
        if len(optional) < 70 or optional[:2] != b"\x0b\x02" or optional[68:70] != b"\x02\0":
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


def export_project(temp, output, godot, template, source_ref):
    project = temp / "export-project"
    if source_ref:
        copy_tracked_files(project, source_ref, ("native",), prefix="native")
    else:
        shutil.copytree(SOURCE, project, ignore=shutil.ignore_patterns(".godot", "__pycache__"))
    path = project / "export_presets.cfg"
    preset = path.read_text(encoding="utf-8")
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
    require_windows_application(executable, embedded_pack=True)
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


def compile_installer(workspace, stage, compiler, revision):
    build_id = revision[:12]
    install = workspace / f"Vaderland-Road-Native-{build_id}-win-x64-Setup.exe"
    uninstall = workspace / "uninstall-files.nsh"
    script = ROOT / INSTALLER_SCRIPT
    paths = sorted(stage.rglob("*"))
    if any(path.is_symlink() for path in paths):
        raise ValueError("The Windows installer payload must contain regular files and directories.")
    installed = [(path, str(path.relative_to(stage)).replace("/", "\\")) for path in paths]
    if any(re.search(r'[\x00-\x1f"$]', value) for value in (str(stage), str(workspace), str(script),
                                                            *(name for _, name in installed))):
        raise ValueError("An installer path contains a character that NSIS cannot represent.")
    delete = [f'  Delete "$INSTDIR\\{name}"' for path, name in installed if path.is_file()]
    directories = sorted(((path, name) for path, name in installed if path.is_dir()),
                         key=lambda entry: (-len(entry[0].parts), entry[1]))
    delete.extend(f'  RMDir "$INSTDIR\\{name}"' for _, name in directories)
    uninstall.write_text("\n".join(delete) + "\n", encoding="utf-8-sig")
    prefix = "/" if sys.platform == "win32" else "-"
    run(str(compiler), f"{prefix}V2", f"{prefix}DBUILD_ID={build_id}", f"{prefix}DSTAGE_DIR={stage}",
        f"{prefix}DOUTPUT_FILE={install}", f"{prefix}DUNINSTALL_FILES={uninstall}", str(script))
    require_windows_application(install)
    (workspace / "installer.sha256").write_text(f"{file_sha(install)}  {install.name}\n", encoding="ascii")
    return install


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True, help="New build workspace")
    parser.add_argument("--godot", type=Path, required=True, help="Godot 4.7.2 console executable")
    parser.add_argument("--template", type=Path, required=True, help="Matching verified Windows x64 release template")
    parser.add_argument("--runtime-from", type=Path, required=True, help="Verified preview runtime folder")
    parser.add_argument("--wine", type=Path, help="Wine launcher for the bundled Windows Python probes on Linux")
    parser.add_argument("--installer-compiler", type=Path, help="NSIS 3.13 makensis for the native installer")
    parser.add_argument("--source-ref", help="Build the exact checked-out commit and use its integrated runtime pin")
    parser.add_argument("--benchmark-data", type=Path, help="Verified Meridian world and replay data directory")
    parser.add_argument("--skip-zip", action="store_true", help="Stage an unpacked build for readiness checks.")
    parser.add_argument("--archive-name", default="VTX.zip", help="Filename for the Windows archive")
    args = parser.parse_args()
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
    native_ref = revision if args.source_ref is not None else None
    executable = export_project(workspace, output, godot, template, native_ref)
    if native_ref:
        # Side-by-side releases get separate settings, saved flights and checkpoint ownership.
        (output / "override.cfg").write_text(
            f'[application]\nconfig/custom_user_dir_name="VTX Road Native {revision[:12]}"\n',
            encoding="utf-8",
        )
    native_source = workspace / "export-project" if native_ref else SOURCE
    stage_game(output, revision, runtime_sha256, game_paths, native_source)
    runtime_versions = stage_runtime(output, args.runtime_from.resolve(strict=True), revision, runner)
    verify_staged_scenarios(output, runner)
    for name in ("README.md", "GODOT-LICENSE.txt", "Run VTX Mobile.cmd"):
        shutil.copy2(native_source / name, output / name)
    if file_sha(template) != template_sha256:
        raise ValueError("The Windows export template changed during the build.")
    identity = {
        "type": "Local unsigned Vaderland native Windows x64 build",
        "physics_source": revision, "physics_source_sha256": runtime_sha256,
        "godot": version, "python_runtime": runtime_versions,
        "runtime_validation": validation, "runtime_lock_sha256": file_sha(ROOT / RUNTIME_LOCK),
        "windows_export_template_sha256": template_sha256,
        "executable_sha256": file_sha(executable), "phantom_visual_sha256": MODEL_SHA256,
        "scenarios": stage_scenario_launchers(output),
    }
    if native_ref:
        require_pinned_native_checkout(revision)
        identity.update(source_git_commit=revision, source_git_tree=git_text("rev-parse", f"{revision}^{{tree}}"),
                        native_source_tree=git_text("rev-parse", f"{revision}:native"))
    if args.benchmark_data:
        identity["meridian_benchmark_sha256"] = stage_benchmark(output, args.benchmark_data.resolve(strict=True),
                                                               native_source)
    identity["files"] = {path.relative_to(output).as_posix(): file_sha(path)
                         for path in sorted(output.rglob("*")) if path.is_file()}
    (output / "BUILD_MANIFEST.json").write_text(json.dumps(identity, indent=2) + "\n", encoding="utf-8")
    if not args.skip_zip:
        make_zip(output, workspace / args.archive_name)
    print(executable, flush=True)
    if args.installer_compiler:
        print(compile_installer(workspace, output, args.installer_compiler.resolve(strict=True), revision),
              flush=True)


if __name__ == "__main__":
    main()
