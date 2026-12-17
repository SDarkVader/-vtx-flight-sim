"""Offline signed component update integration checks. No engine process is launched."""
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch
from zipfile import ZipFile
import json
import os
import shutil
import subprocess
import sys
import unittest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "packaging/windows"))
sys.path.insert(0, str(ROOT / "native"))
import r10_update as update
from modular_export import inventory


def stage(root, key, commit):
    root.mkdir()
    files = {
        "game/BUILD_COMMIT": commit,
        "runtime/python.exe": "python",
        "runtime/pythonw.exe": "pythonw",
        "runtime/python314.dll": "lib",
        "devtools/editor": "tools",
        "VTX Native Flight.exe": "stub",
        "VTX Native Flight.pck": "x" * 2500 + "A\t" + commit + "A\t" + "y" * 2500,
        "vehicles.pck": "vehicles",
        "audio.pck": "audio",
        "environment.pck": "world",
        "r10_update.py": "update",
        "Update Meridian.cmd": "update",
        "R10_CHANNEL": "R10",
        "update-public.xml": key.read_text(),
        "game/" + commit[:3] + ".py": "test"
    }
    for name, text in files.items():
        path = root/name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)
    digests = {name: update.digest(root/name) for name in files}
    doc = dict(source_git_commit=commit, update_channel="R10", files=digests,
               meridian_only_launcher=True, components=inventory(digests))
    (root/update.MANIFEST).write_text(json.dumps(doc))
    return update.verified(root)


@unittest.skipUnless(os.name == "nt", "Windows offline updater")
class UpdateTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = TemporaryDirectory()
        cls.addClassCleanup(cls.tmp.cleanup)
        cls.root = Path(cls.tmp.name)
        subprocess.run(["powershell.exe", "-NoProfile", "-NonInteractive", "-Command", """
            $ErrorActionPreference='Stop'
            $rsa=[System.Security.Cryptography.RSACryptoServiceProvider]::new(3072)
            $rsa.PersistKeyInCsp=$false
            [IO.File]::WriteAllText("$PWD/public.xml",$rsa.ToXmlString($false))
            [IO.File]::WriteAllText("$PWD/test.xml",$rsa.ToXmlString($true))
            $rsa.Dispose()
        """], check=True, cwd=cls.root)
        cls.a = cls.root/"base"
        cls.b = cls.root/"target"
        cls.prev = stage(cls.a, cls.root/"public.xml", "a"*40)
        cls.new = stage(cls.b, cls.root/"public.xml", "b"*40)
        cls.package = cls.root/"change.vtxpatch"
        update.create(cls.a, cls.b, cls.package, cls.root/"test.xml")

    def setUp(self):
        self.live = self.root/self._testMethodName
        shutil.copytree(self.a, self.live)

    def test_signed_patch_and_rollback(self):
        with ZipFile(self.package) as z:
            self.assertTrue(json.loads(z.read(update.PATCH))["reuse"]["VTX Native Flight.pck"])
            self.assertLess(len(z.read("payload/VTX Native Flight.pck")), 3000)
            self.assertEqual(sorted(n for n in z.namelist() if n.startswith("payload/")),
                             ["payload/VTX Native Flight.pck", "payload/game/BUILD_COMMIT", "payload/game/bbb.py"])
        with update.maintenance(self.live) as work:
            update.apply(self.live, self.package, work, True)
            self.assertEqual(update.verified(self.live), self.new)
            self.assertFalse((self.live/"game/aaa.py").exists())
            with self.assertRaisesRegex(ValueError, "Wrong base"):
                update.apply(self.live, self.package, work, True)
            self.assertEqual(update.verified(self.live), self.new)
            update.rollback(self.live, work, True)
            self.assertFalse((self.live/"game/bbb.py").exists())
        self.assertEqual(update.verified(self.live), self.prev)

    def test_tamper(self):
        for item in ("signature.bin", "payload/game/bbb.py", "payload/VTX Native Flight.pck", update.MANIFEST):
            bad = self.root/"forged.vtxpatch"
            with ZipFile(self.package) as src, ZipFile(bad, "w") as dst:
                for name in src.namelist():
                    dst.writestr(name, src.read(name) if name != item else b"corrupt")
            with update.maintenance(self.live) as work, self.assertRaises(ValueError):
                update.apply(self.live, bad, work, True)
            self.assertEqual(update.verified(self.live), self.prev)

    def test_interrupted_update_recovered(self):
        with update.maintenance(self.live) as work:
            pending = work/"pending"
            pending.mkdir()
            update.backup(self.live, pending, self.prev, self.new)
            (self.live/"game/aaa.py").unlink()
            (self.live/"game/bbb.py").write_text("partial")
        self.assertTrue((self.live/".updating").exists())
        with update.maintenance(self.live):
            self.assertEqual(update.verified(self.live), self.prev)
        self.assertFalse((self.live/".updating").exists())

    def test_fault_rolls_back(self):
        orig = update.replace
        def fail_once(root, source, name, digest):
            if name == "game/bbb.py" and digest is not None:
                raise OSError("test write fault")
            orig(root, source, name, digest)
        with update.maintenance(self.live) as work, patch.object(update, "replace", fail_once):
            with self.assertRaises(OSError):
                update.apply(self.live, self.package, work, True)
            self.assertEqual(update.verified(self.live), self.prev)

    def test_optional_import(self):
        local = self.live/"local"
        roaming = self.live/"roaming"
        installed = local/"VTX/Applications/Meridian-R10"
        installed.mkdir(parents=True)
        (installed/update.MANIFEST).write_text(json.dumps({"scenarios":{"meridian":{"world_hash":"test"}}}))
        origin = roaming/"VTX Meridian 713540269b17"
        origin.mkdir(parents=True)
        (origin/"keyboard_bindings.cfg").write_text("steve")
        (origin/"ready.json").write_text("session")
        target = roaming/"VTX Meridian R10"
        with patch.dict(os.environ, LOCALAPPDATA=str(local), APPDATA=str(roaming)):
            update.import_apex(installed)
            self.assertEqual((target/"keyboard_bindings.cfg").read_text(), "steve")
            self.assertFalse((target/"ready.json").exists())
            (target/"keyboard_bindings.cfg").write_text("custom")
            update.import_apex(installed)
            self.assertEqual((target/"keyboard_bindings.cfg").read_text(), "custom")
            self.assertEqual((origin/"keyboard_bindings.cfg").read_text(), "steve")

    def test_busy_install(self):
        with (self.live/"VTX Native Flight.exe").open("rb"), self.assertRaises(ValueError):
            update.idle(self.live)

    def test_traversal(self):
        for name in ("../x", "C:/x", "\\\\host", "/tmp", "name:alt", "a/../b", "PRN"):
            with self.assertRaises(ValueError):
                update.safe(self.live, name)


if __name__ == "__main__":
    unittest.main()
