"""Offline identity, geometry and supported-rest checks for the unplaced OVB catalogue."""
from hashlib import sha256
import json
from pathlib import Path
import struct
import unittest
from xml.etree import ElementTree as ET

import mujoco as mj
import numpy as np


BASE = Path(__file__).resolve().parents[1] / "assets" / "vtx_ovb"
MANIFEST_SHA256 = "47b8b223036ed2de6f8fd912e337fd955f79e82fc49929b6054c76c1907c7615"


def pinned(path, digest):
    file = (BASE / path).resolve(strict=True)
    assert file.is_relative_to(BASE)
    raw = file.read_bytes()
    assert sha256(raw).hexdigest() == digest, path
    return raw


def visual_bounds(blob, model):
    """Read the original flat GLBs' actual position buffers and invert (E, U, -N)."""
    assert struct.unpack_from("<4sII", blob) == (b"glTF", 2, len(blob))
    size, kind = struct.unpack_from("<I4s", blob, 12)
    assert kind == b"JSON"
    gltf = json.loads(blob[20:20 + size])
    assert struct.unpack_from("<I4s", blob, 20 + size) == (len(blob) - 28 - size, b"BIN\x00")
    assert len(gltf["buffers"]) == 1 and "uri" not in gltf["buffers"][0]
    assert sorted(gltf["scenes"][gltf["scene"]]["nodes"]) == list(range(len(gltf["nodes"])))
    to_enu = np.array([[1, 0, 0], [0, 0, 1], [0, -1, 0]])
    origins, points = {}, []
    for node in gltf["nodes"]:
        assert set(node) <= {"mesh", "name", "translation", "rotation"}
        translation = np.array(node.get("translation", [0, 0, 0]))
        assert node["name"] not in origins
        origins[node["name"]] = translation @ to_enu
        rotation = np.eye(3)
        if "rotation" in node:
            q = np.array(node["rotation"])[[3, 0, 1, 2]]
            mj.mju_quat2Mat(rotation.reshape(-1), q / np.linalg.norm(q))
        for mesh in gltf["meshes"][node["mesh"]]["primitives"]:
            acc = gltf["accessors"][mesh["attributes"]["POSITION"]]
            assert acc["componentType"] == 5126 and acc["type"] == "VEC3"
            view = gltf["bufferViews"][acc["bufferView"]]
            offset = 28 + size + view.get("byteOffset", 0) + acc.get("byteOffset", 0)
            vertices = np.ndarray((acc["count"], 3), dtype="<f4", buffer=blob,
                                  offset=offset, strides=(view.get("byteStride", 12), 4))
            points.append((vertices @ rotation.T + translation) @ to_enu)
    for i in range(1, model.nbody):
        body = model.body(i)
        assert np.linalg.norm(origins[body.name] - body.pos) < 0.00001, body.name
    vertices = np.concatenate(points)
    return [vertices.min(axis=0), vertices.max(axis=0)]


def collision_bounds(model):
    data = mj.MjData(model)
    mj.mj_forward(model, data)
    finite = (model.geom_type != mj.mjtGeom.mjGEOM_PLANE) & (model.geom_contype != 0)
    rotation = data.geom_xmat[finite].reshape(-1, 3, 3)
    center = data.geom_xpos[finite] + (rotation @ model.geom_aabb[finite, :3, None]).squeeze(-1)
    radius = (np.abs(rotation) @ model.geom_aabb[finite, 3:, None]).squeeze(-1)
    return [(center - radius).min(axis=0), (center + radius).max(axis=0)]


def supported_models(xml, fragment):
    """Recreate only the original host settings and ground, never a game world."""
    source, host = ET.fromstring(xml), ET.Element("mujoco")
    for name in ("compiler", "option"):
        if source.find(name) is not None:
            host.append(source.find(name))
    plane = source.find("worldbody/geom[@type='plane']")
    if plane is None:
        # Standalone cargo has no support plane. Use the same test floor for both runs.
        plane = ET.SubElement(source.find("worldbody"), "geom", type="plane", size="2 2 0.1")
    defaults = source.find("default/geom")
    attrs = {**(defaults.attrib if defaults is not None else {}), **plane.attrib}
    attrs.pop("material", None)
    ET.SubElement(ET.SubElement(host, "worldbody"), "geom", attrs)
    ET.SubElement(host, "include", file="part.xml")
    return (mj.MjModel.from_xml_string(ET.tostring(source, encoding="unicode")),
            mj.MjModel.from_xml_string(ET.tostring(host, encoding="unicode"), assets={"part.xml": fragment}))


class TestOVBCatalogue(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.catalogue = json.loads(pinned("manifest.json", MANIFEST_SHA256))
        cls.assets = cls.catalogue["assets"]

    def test_inventory(self):
        specs = json.loads(pinned(self.catalogue["spec"], self.catalogue["spec_sha256"]))
        cargo = {entry["code"]: entry for entry in specs["cargo_assets"]}
        self.assertEqual(self.catalogue["source_revision"], "R0.2")
        self.assertEqual(self.catalogue["placements"], [])
        self.assertEqual([a["id"] for a in self.assets], ["ovb_fortress", "ovb_cargo_range", *cargo])
        self.assertEqual(len(cargo), 6)
        for a in self.assets:
            self.assertTrue(a["identity_transform"] and a["static_preview_only"])
            self.assertEqual(a["ground_pivot_enu_m"], [0, 0, 0])
            if a["id"] in cargo:
                self.assertEqual(a["nominal_mass_kg"], cargo[a["id"]]["nominal_mass_kg"])
            else:
                self.assertEqual(a["contains_cargo"], list(cargo))

    def test_original_pairs(self):
        for a in self.assets:
            with self.subTest(asset=a["id"]):
                model = mj.MjModel.from_xml_string(pinned(a["mjcf"], a["mjcf_sha256"]).decode())
                self.assertEqual(model.nbody - 1, a["free_bodies"])
                self.assertEqual(model.neq, a["welds"])
                self.assertEqual(np.count_nonzero(model.geom_type == mj.mjtGeom.mjGEOM_PLANE),
                                 int(a["source_infinite_ground"]))
                if "nominal_mass_kg" in a:
                    self.assertAlmostEqual(model.body_mass.sum(), a["nominal_mass_kg"], delta=1e-5)
                visual = visual_bounds(pinned(a["glb"], a["glb_sha256"]), model)
                for key, actual in (("bounds_enu_m", visual), ("collision_bounds_enu_m", collision_bounds(model))):
                    expect = [a[key]["min"], a[key]["max"]]
                    np.testing.assert_allclose(actual, expect, atol=1e-6, rtol=0)

    def test_fragments(self):
        for a in self.assets:
            with self.subTest(asset=a["id"]):
                xml = pinned(a["mjcf"], a["mjcf_sha256"])
                fragment = pinned(a["fragment_mjcf"], a["fragment_sha256"])
                root = ET.fromstring(fragment)
                self.assertEqual(root.tag, "mujocoinclude")
                self.assertEqual(a["fragment_prefix"], a["id"] + "__")
                for node in root.iter():
                    self.assertIn(node.tag, {"mujocoinclude", "asset", "material", "worldbody", "body",
                                             "freejoint", "geom", "site", "contact", "exclude", "equality", "weld"})
                    self.assertNotIn("class", node.attrib)
                    self.assertNotEqual(node.get("type"), "plane")
                    for key in ("name", "material", "body1", "body2"):
                        if key in node.attrib:
                            self.assertTrue(node.get(key).startswith(a["fragment_prefix"]))
                alone = mj.MjModel.from_xml_string('<mujoco><include file="part.xml"/></mujoco>',
                                                   assets={"part.xml": fragment})
                self.assertEqual(alone.nbody - 1, a["free_bodies"])
                self.assertEqual(alone.neq, a["welds"])
                original, derived = supported_models(xml, fragment)
                for key in ("qpos0", "body_mass", "body_inertia", "body_ipos", "body_iquat", "geom_type",
                            "geom_bodyid", "geom_size", "geom_pos", "geom_quat", "geom_condim", "geom_friction",
                            "geom_contype", "geom_conaffinity", "geom_solref", "geom_solimp", "eq_type",
                            "eq_data", "eq_obj1id", "eq_obj2id", "eq_solref", "eq_solimp", "exclude_signature"):
                    np.testing.assert_array_equal(getattr(original, key), getattr(derived, key), err_msg=key)
                reference, sample = mj.MjData(original), mj.MjData(derived)
                for model, state in ((original, reference), (derived, sample)):
                    mj.mj_forward(model, state)
                    self.assertTrue(any(0 in model.geom_bodyid[c.geom] for c in state.contact))
                    mj.mj_step(model, state, nstep=round(1 / model.opt.timestep))
                    self.assertAlmostEqual(state.time, 1)
                    self.assertFalse(state.warning.number.any())
                    self.assertTrue(state.eq_active.all())
                    self.assertLess(np.linalg.norm(state.qvel.reshape(-1, 6)[:, :3], axis=1).max(), 1e-4)
                np.testing.assert_allclose(reference.qpos, sample.qpos, rtol=0, atol=1e-10)
                np.testing.assert_allclose(reference.qvel, sample.qvel, rtol=0, atol=1e-10)


if __name__ == "__main__":
    unittest.main()
