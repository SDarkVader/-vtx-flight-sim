"""Command-line interface for VTX Spec-First Asset Pipeline.

Usage:
    python -m vtx_asset_pipeline build <spec.json> --out <dir>
    python -m vtx_asset_pipeline verify <manifest.json>
"""
from __future__ import annotations

import argparse
import json
import sys
from typing import Sequence

from .catalogue import build_asset_package, verify_manifest


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="vtx_asset_pipeline",
        description="VTX reusable zero-Blender Spec-First Asset Pipeline",
    )
    sub = parser.add_subparsers(dest="command", required=True)

    p_build = sub.add_parser(
        "build",
        help="Compile a declarative VTX asset spec JSON into GLB + standalone MJCF + fragment + manifest",
    )
    p_build.add_argument("spec", help="Path to vtx.asset.specs.* JSON file")
    p_build.add_argument("--out", required=True, help="Output catalogue directory")
    p_build.add_argument("--json", action="store_true", dest="as_json", help="Print full JSON summary")

    p_verify = sub.add_parser(
        "verify",
        help="Verify SHA-256 pins, binary GLB bounds, GLB-to-MuJoCo origins, fragment purity & rest parity",
    )
    p_verify.add_argument("manifest", help="Path to manifest.json")
    p_verify.add_argument(
        "--floor-z",
        type=float,
        default=-1.0,
        help="Common support floor Z (metres) for fragment-vs-standalone rest parity (default: -1.0)",
    )
    p_verify.add_argument(
        "--steps",
        type=int,
        default=400,
        help="400 Hz simulation steps for fragment-vs-standalone rest parity (default: 400)",
    )
    p_verify.add_argument("--json", action="store_true", dest="as_json", help="Print full JSON summary")
    return parser


def main(argv: Sequence[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)

    if args.command == "build":
        res = build_asset_package(args.spec, args.out)
        if args.as_json:
            print(json.dumps(res, indent=2))
        else:
            entry = res["manifest"]["assets"][0]
            print(
                f"[BUILD OK] {res['asset_id']} built in {res['elapsed_s']:.3f} s -> {res['out_dir']}\n"
                f"  bodies={entry['bodies']} dofs={entry['dofs']['kinematic']} "
                f"(independent={entry['dofs']['independent']}) mass={entry['nominal_mass_kg']:.2f} kg\n"
                f"  CG={entry['compiled_cg_m']} I={entry['compiled_inertia_cg_kg_m2']}\n"
                f"  manifest_sha256={res['manifest_sha256']}\n"
                f"  glb_sha256={entry['glb_sha256']}\n"
                f"  mjcf_sha256={entry['mjcf_sha256']}\n"
                f"  fragment_sha256={entry['fragment_sha256']}"
            )
        return 0

    if args.command == "verify":
        res = verify_manifest(
            args.manifest,
            floor_z_m=args.floor_z,
            parity_steps=args.steps,
        )
        if args.as_json:
            print(json.dumps(res, indent=2))
        else:
            print(f"[VERIFY PASS] manifest_sha256={res['manifest_sha256']}")
            for a in res["assets"]:
                print(
                    f"  {a['id']}: bodies={a['bodies']} dofs={a['kinematic_dofs']}/{a['independent_dofs']} "
                    f"mass={a['total_mass_kg']:.2f} kg self_col={a['self_collisions']} "
                    f"origin_err={a['max_world_origin_err_m']:.2e} m "
                    f"parity({a['parity_steps']} steps) qpos={a['max_qpos_diff']:.2e} qvel={a['max_qvel_diff']:.2e}"
                )
        return 0

    return 2


if __name__ == "__main__":
    sys.exit(main())
