"""Guard the original native selector art without loading any simulator."""
from __future__ import annotations

import ast
from hashlib import sha256
from pathlib import Path
import struct
import unittest


ROOT = Path(__file__).resolve().parents[1]
PORTRAITS = ROOT / "native" / "ui" / "vehicle_portraits"
CATALOG = (PORTRAITS / "catalog.gd").read_text(encoding="utf8")


def mapping(name):
    raw = CATALOG.split(f"const {name} := ", 1)[1].split("\n}", 1)[0]
    return ast.literal_eval(raw + "\n}")


class TestVehiclePortraits(unittest.TestCase):
    def test_original_native_captures(self):
        names = set(mapping("MODELS"))
        expected = mapping("PORTRAIT_SHA256")
        self.assertEqual({p.stem for p in PORTRAITS.glob("*.png")}, set(expected))
        self.assertEqual(names, set(mapping("SPECS")))
        self.assertEqual(set(expected), names | {"ricochet-h1"})
        for family, digest in expected.items():
            with self.subTest(family=family):
                data = (PORTRAITS / (family + ".png")).read_bytes()
                self.assertEqual(sha256(data).hexdigest(), digest)
                self.assertEqual(data[:8], b"\x89PNG\r\n\x1a\n")
                width, height, depth, colour = struct.unpack(">IIBB", data[16:26])
                self.assertGreaterEqual(width, 660)
                self.assertGreaterEqual(height, 235)
                self.assertEqual((depth, colour), (8, 6))  # RGBA, 8 bits/channel

    def test_specifications_have_labels_and_units(self):
        specs = mapping("SPECS")
        for family, entries in specs.items():
            with self.subTest(family=family):
                self.assertEqual(len(entries), 6)
                self.assertEqual(len({label for label, _ in entries}), 6)
                for label, value in entries:
                    self.assertTrue(label.strip() and value.strip())
                    self.assertRegex(value, r"[0-9]")
                    if label not in ("Rotors", "Blades per rotor"):
                        self.assertRegex(value, r"[a-zA-Z°]")


if __name__ == "__main__":
    unittest.main()
