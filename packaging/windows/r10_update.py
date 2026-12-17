"""R10 offline channel. The installed maintenance runtime and trust root stay fixed."""
import argparse
import base64
import contextlib
from hashlib import sha256, file_digest
import json
import os
import re
from pathlib import Path
import shutil
import subprocess
import tempfile
from zipfile import ZipFile, ZIP_DEFLATED

MANIFEST = "BUILD_MANIFEST.json"
PUBLIC = "update-public.xml"
PATCH = "PATCH_MANIFEST.json"
FIXED = {PUBLIC, "R10_CHANNEL", "Update Meridian.cmd", "r10_update.py"}
GROUPS = {"interface", "engine", "physics", "vehicles", "audio", "environment", "developer-tools"}


def require(ok, message):
    if not ok:
        raise ValueError(message)


def digest(p):
    with p.open("rb") as f:
        return file_digest(f, "sha256").hexdigest()


def packed(obj):
    return json.dumps(obj, sort_keys=True, separators=(",", ":")).encode()


def rsa(key, message, signing=False, sig=b""):
    # Windows' built-in cryptography provider. Hash the exact manifest bytes first.
    cmd = """
$ErrorActionPreference='Stop'
$rsa=[System.Security.Cryptography.RSACryptoServiceProvider]::new()
$rsa.PersistKeyInCsp=$false
try {
    $rsa.FromXmlString([IO.File]::ReadAllText($env:VTX_RSA_KEY))
    if ($rsa.KeySize -ne 3072) { throw 'Expected RSA 3072' }
    $data=[Convert]::FromBase64String($env:VTX_DIGEST)
    if ($env:VTX_OPERATION -eq 'sign') {
        [Convert]::ToBase64String($rsa.SignHash($data,'SHA256'))
    } elseif (!$rsa.VerifyHash($data,'SHA256',[Convert]::FromBase64String($env:VTX_SIGNATURE))) {
        throw 'Update signature invalid'
    }
} finally { $rsa.Dispose() }
"""
    env = dict(os.environ, VTX_RSA_KEY=str(key.resolve()), VTX_OPERATION="sign" if signing else "verify",
               VTX_DIGEST=base64.b64encode(sha256(message).digest()).decode(),
               VTX_SIGNATURE=base64.b64encode(sig).decode())
    shell = Path(os.environ["SystemRoot"]) / "System32/WindowsPowerShell/v1.0/powershell.exe"
    result = subprocess.run([str(shell), "-NoProfile", "-NonInteractive", "-Command", cmd],
                            env=env, capture_output=True, check=False, timeout=30)
    require(result.returncode == 0, "Patch signature or key invalid")
    return base64.b64decode(result.stdout.strip(), validate=True)


def safe(root, name):
    require(isinstance(name, str) and name and not any(c in name for c in '\\:<>"|?*\x00'),
            "Unsafe relative name")
    path = root
    for piece in name.split("/"):
        require(piece and not piece.endswith((".", " ")) and not os.path.isreserved(piece),
                f"Unsafe Windows path {name}")
        path = path / piece
        require(not path.is_symlink() and not path.is_junction(), f"Linked path {path}")
    return path


def validate(doc):
    require(doc["update_channel"] == "R10" and doc["meridian_only_launcher"] is True, "Wrong product")
    groups, files = doc["components"], doc["files"]
    require(set(groups) == GROUPS and len(files) == len(set(k.casefold() for k in files)),
            "Ambiguous content")
    expected = set()
    for group in groups.values():
        entries = {k: files[k] for k in group["files"]}
        require(not expected.intersection(entries), "Duplicate component ownership")
        expected.update(entries)
        require(sha256(json.dumps(entries, sort_keys=True).encode()).hexdigest() == group["version"],
                "Wrong component version")
        for dep, version in group["requires"].items():
            require(groups[dep]["version"] == version, "Incompatible components")
    require(expected == set(files) and FIXED <= expected, "Incomplete release")
    require(not {MANIFEST.lower(), "uninstall.exe", "r10_initial.json", ".updating"}.intersection(
        k.lower() for k in files), "Reserved path")
    return files


def verified(root):
    data = (root / MANIFEST).read_bytes()
    doc = json.loads(data)
    for name, expected in validate(doc).items():
        require(digest(safe(root, name)) == expected, "File mismatch: " + name)
    require((root/"game/BUILD_COMMIT").read_text().strip() == doc["source_git_commit"],
            "Source revision mismatch")
    return data


def delta(old, new):
    a, b = validate(old), validate(new)
    edits = {n: [a.get(n), b.get(n)] for n in sorted(a.keys() | b.keys()) if a.get(n) != b.get(n)}
    require(edits and not any(n in FIXED or n.startswith("maintenance/") for n in edits),
            "Empty patch or changed maintenance runtime. Use a new bootstrap for trust-root changes.")
    require(len(a.keys() | b.keys()) == len({k.lower() for k in a.keys() | b.keys()}), "Case-only rename")
    return edits


def create(base, target, output, private):
    first, last = verified(base), verified(target)
    a, b = json.loads(first), json.loads(last)
    edits = delta(a, b)
    payload = packed(dict(channel="R10", base=a["source_git_commit"], target=b["source_git_commit"],
                          old=sha256(first).hexdigest(), new=sha256(last).hexdigest(), changes=edits))
    signature = rsa(private, payload, True)
    rsa(base/PUBLIC, payload, sig=signature)
    with ZipFile(output, "x", compression=ZIP_DEFLATED) as zipfile:
        zipfile.writestr(PATCH, payload)
        zipfile.writestr("signature.bin", signature)
        zipfile.writestr(MANIFEST, last)
        for n, (_, new) in edits.items():
            if new:
                zipfile.write(target/n, "payload/" + n)


def show(before, after, count, yes):
    groups = [k for k, v in after["components"].items()
              if before["components"][k]["version"] != v["version"]]
    print(before["source_git_commit"][:12], "->", after["source_git_commit"][:12], count, "changed files")
    print("Components:", ", ".join(groups))
    if not yes:
        require(input("Apply these changes? [y/N] ").strip().lower() == "y", "Cancelled")


def replace(root, source, name, checksum):
    path = safe(root, name)
    if checksum is None:
        path.unlink(missing_ok=True)
        return
    original = safe(source, name)
    require(digest(original) == checksum, "Invalid staged bytes: " + name)
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as f:
        tmp = Path(f.name)
    try:
        shutil.copyfile(original, tmp)
        os.replace(tmp, path)
    finally:
        tmp.unlink(missing_ok=True)


def swap(root, source, previous, target):
    for name, (_, new) in delta(json.loads(previous), json.loads(target)).items():
        replace(root, source, name, new)
    replace(root, source, MANIFEST, sha256(target).hexdigest())
    require(verified(root) == target, "Unexpected result after update")


def backup(root, stage, prev, target):
    (stage / MANIFEST).write_bytes(prev)
    (stage / "after.json").write_bytes(target)
    for n, (old, _) in delta(json.loads(prev), json.loads(target)).items():
        path = safe(root, n)
        if old:
            dest = stage/n
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(path, dest)
            require(digest(dest) == old, "Backup failed")
        else:
            require(not path.exists(), "Refusing to replace an unowned file: " + n)


def restore(root, journal):
    swap(root, journal, (journal/"after.json").read_bytes(), (journal/MANIFEST).read_bytes())


def apply(root, patch, work, yes):
    prev = verified(root)
    with ZipFile(patch) as z, tempfile.TemporaryDirectory(dir=work) as tmpdir:
        tmp = Path(tmpdir)
        data = z.read(PATCH)
        rsa(root/PUBLIC, data, sig=z.read("signature.bin"))
        info = json.loads(data)
        target = z.read(MANIFEST)
        require(info["channel"] == "R10" and sha256(prev).hexdigest() == info["old"]
                and sha256(target).hexdigest() == info["new"], "Wrong base build or damaged package")
        a, b = json.loads(prev), json.loads(target)
        edits = delta(a, b)
        require(info["changes"] == edits and a["source_git_commit"] == info["base"]
                and b["source_git_commit"] == info["target"], "Patch manifest disagreement")
        expected = {PATCH, "signature.bin", MANIFEST} | {"payload/" + n for n, (_, new) in edits.items() if new}
        require(sorted(expected) == sorted(z.namelist()), "Unexpected or duplicate payload paths")
        print("Package bytes:", patch.stat().st_size)
        show(a, b, len(edits), yes)
        (tmp/MANIFEST).write_bytes(target)
        for n, (_, checksum) in edits.items():
            path = safe(tmp, n)
            if checksum:
                path.parent.mkdir(parents=True, exist_ok=True)
                with z.open("payload/" + n) as src, path.open("xb") as dst:
                    shutil.copyfileobj(src, dst)
                require(digest(path) == checksum, "Corrupt file: " + n)
        journal = work/"pending"
        old = tmp/"backup"
        old.mkdir()
        backup(root, old, prev, target)
        old.rename(journal)
        try:
            swap(root, tmp, prev, target)
            journal.rename(work/("restore-" + info["new"]))
        except BaseException:
            restore(root, journal)
            journal.rename(tmp/"restored")
            raise


def recover(root, work):
    pending = work/"pending"
    if pending.exists():
        restore(root, pending)
        with tempfile.TemporaryDirectory(dir=work) as tmp:
            pending.rename(Path(tmp)/"done")
        print("Recovered original release")


def rollback(root, work, yes):
    active = verified(root)
    archive = work/("restore-" + sha256(active).hexdigest())
    require(archive.is_dir() and (archive/"after.json").read_bytes() == active, "No rollback for this version")
    before, after = json.loads(active), json.loads((archive/MANIFEST).read_bytes())
    show(before, after, len(delta(before, after)), yes)
    archive.rename(work/"pending")
    recover(root, work)


def idle(root):
    import ctypes
    from ctypes import wintypes as w
    kernel = ctypes.WinDLL("kernel32", use_last_error=True)
    create = kernel.CreateFileW
    create.argtypes = (w.LPCWSTR, w.DWORD, w.DWORD, w.LPVOID, w.DWORD, w.DWORD, w.HANDLE)
    create.restype = w.HANDLE
    kernel.CloseHandle.argtypes = (w.HANDLE,)
    for name in ("VTX Native Flight.exe", "runtime/python.exe", "runtime/pythonw.exe", "runtime/python314.dll"):
        handle = create(str(root/name), 0x40000000, 0, None, 3, 0, None)
        require(handle != w.HANDLE(-1).value, "Close Meridian before updating: " + name)
        kernel.CloseHandle(handle)


@contextlib.contextmanager
def maintenance(root):
    import msvcrt
    work = root.with_name(root.name + ".patches")
    require(not work.is_symlink() and not work.is_junction(), "Invalid backup location")
    work.mkdir(exist_ok=True)
    with (work/"lock").open("ab+") as f:
        msvcrt.locking(f.fileno(), msvcrt.LK_NBLCK, 1)
        marker = root/".updating"
        idle(root)
        marker.touch()
        try:
            idle(root)
            recover(root, work)
            yield work
        finally:
            if not (work/"pending").exists():
                marker.unlink(missing_ok=True)


def import_apex(root):
    """Optional, copy-only import. Never copy replay, authority, caches or secrets."""
    local = Path(os.environ["LOCALAPPDATA"])
    roaming = Path(os.environ["APPDATA"])
    require(root == local/"VTX/Applications/Meridian-R10", "Use installed R10 for import")
    source = safe(roaming, "VTX Meridian 713540269b17")
    dest = safe(roaming, "VTX Meridian R10")
    survey = json.loads((root/MANIFEST).read_bytes())["scenarios"]["meridian"]["world_hash"]
    names = {"graphics_settings.cfg", "vehicle_steering.cfg", "cockpit_radio.cfg",
             "phantom_cockpit_hud.cfg", "vaderland-console-layouts.json", "vehicle-sounds.json"}
    entries = []
    if source.is_dir():
        for item in source.iterdir():
            name = item.name
            if name in names or re.fullmatch(r"(joystick|keyboard_bindings|xbox_controls)[a-zA-Z0-9_-]*\.cfg", name):
                entries.append((safe(source, name), safe(dest, name)))
        sounds = safe(source, "vehicle-sounds")
        if sounds.is_dir():
            for item in sounds.iterdir():
                if re.fullmatch(r"[a-f0-9]{64}\.(ogg|mp3|wav)", item.name):
                    audio = safe(sounds, item.name)
                    require(digest(audio) == audio.stem, "Invalid Studio audio pin")
                    entries.append((audio, safe(dest, "vehicle-sounds/" + audio.name)))
    for family in ("phantom-a10d", "r6"):
        name = f"Player Data/sessions/positions/{family}.json"
        point = safe(local, "VTX/Meridian/713540269b17/" + name)
        if point.is_file() and point.stat().st_size <= 1024:
            data = json.loads(point.read_bytes())
            p = data["position"]
            if (p["variant"] == family and p["schema"] == "meridian-position-v1"
                    and p["world_sha256"] == survey and sha256(packed(p)).hexdigest() == data["sha256"]):
                entries.append((point, safe(local, "VTX/Meridian/R10/" + name)))
    count = 0
    for item, out in entries:
        if out.exists():
            continue
        out.parent.mkdir(parents=True, exist_ok=True)
        with item.open("rb") as src, out.open("xb") as dst:
            shutil.copyfileobj(src, dst)
        require(digest(out) == digest(item), "Source changed while importing " + out.name)
        count += 1
    print("Imported", count, "missing R10 settings, sound assets and bookmarks")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("apply", "rollback", "recover", "cleanup", "import-apex"))
    parser.add_argument("patch", nargs="?", type=Path)
    args = parser.parse_args()
    root = Path(__file__).resolve().parent
    require((root/"R10_CHANNEL").read_text().strip() == "R10", "Wrong installation")
    with maintenance(root) as work:
        if args.action == "apply":
            require(args.patch is not None, "Choose a signed .vtxpatch file")
            apply(root, args.patch.resolve(), work, False)
        elif args.action == "rollback":
            rollback(root, work, False)
        elif args.action == "import-apex":
            import_apex(root)
        elif args.action == "cleanup":
            # Restore the initial installer inventory before NSIS removes its own files.
            initial = (root/"R10_INITIAL.json").read_bytes()
            while (root/MANIFEST).read_bytes() != initial:
                rollback(root, work, True)
    print("Meridian maintenance complete")


if __name__ == "__main__":
    main()
