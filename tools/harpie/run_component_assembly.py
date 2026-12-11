"""Run explicitly calibrated components against a user-authored MuJoCo model.

The assembly JSON supplies a positive integer "steps" and a nonempty
"components" array. Each component supplies "name", "kind"
("releasable_tensile_link"), "site_a", "site_b", "slack_length_m",
"stiffness_n_m", "damping_n_s_m", "rated_load_n", and an "evidence"
reference. Optional "release_step" is a zero-based solver step.
"""

from __future__ import annotations

import argparse
from dataclasses import asdict, dataclass
import hashlib
import json
import math
from pathlib import Path
import sys

import mujoco
import numpy as np

ROOT = Path(__file__).resolve().parents[2]
if str(ROOT / "src") not in sys.path:
    sys.path.insert(0, str(ROOT / "src"))

from harpie_study import mechanisms


LINK_KIND = "releasable_tensile_link"
PARAMETERS = ("slack_length_m", "stiffness_n_m", "damping_n_s_m", "rated_load_n")
TEXT_FIELDS = ("name", "kind", "site_a", "site_b", "evidence")
REQUIRED_FIELDS = set(PARAMETERS + TEXT_FIELDS)


@dataclass
class Component:
    definition: dict
    link: mechanisms.ReleasableTensileLink
    peak_tension_n: float = 0.0
    first_exceedance_step: int | None = None


def unique_keys(pairs: list[tuple[str, object]]) -> dict:
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"Duplicate JSON key {key!r}")
        result[key] = value
    return result


def whole_number(value: object) -> bool:
    return type(value) is int or (type(value) is float and value.is_integer())


def bind_components(model: mujoco.MjModel, assembly: object) -> tuple[int, list[Component]]:
    if not isinstance(assembly, dict) or set(assembly) != {"steps", "components"}:
        raise ValueError('Assembly must contain exactly "steps" and "components"')
    requested_steps = assembly["steps"]
    if not whole_number(requested_steps) or requested_steps < 1:
        raise ValueError("steps must be a positive integer")
    steps = int(requested_steps)
    definitions = assembly["components"]
    if not isinstance(definitions, list) or not definitions:
        raise ValueError("components must be a nonempty array")

    names = set()
    components = []
    for index, definition in enumerate(definitions):
        if not isinstance(definition, dict):
            raise ValueError(f"Component {index} must be an object")
        missing = REQUIRED_FIELDS - definition.keys()
        extra = definition.keys() - REQUIRED_FIELDS - {"release_step"}
        if missing or extra:
            raise ValueError(f"Component {index} has missing fields {sorted(missing)} and unknown fields {sorted(extra)}")
        for key in TEXT_FIELDS:
            value = definition[key]
            if not isinstance(value, str) or not value.strip():
                raise ValueError(f"Component {index} requires nonempty {key}")
        name = definition["name"]
        if name in names:
            raise ValueError(f"Duplicate component name {name!r}")
        names.add(name)
        if definition["kind"] != LINK_KIND:
            raise ValueError(f"Unknown component kind {definition['kind']!r} for {name!r}")
        if "release_step" in definition:
            step = definition["release_step"]
            if not whole_number(step) or not 0 <= step < steps:
                raise ValueError(f"{name!r} release_step must be an integer from 0 to {steps - 1}")
        for key in PARAMETERS:
            value = definition[key]
            if type(value) not in (int, float) or not math.isfinite(value):
                raise ValueError(f"{name!r} {key} must be a finite number")
        try:
            link = mechanisms.ReleasableTensileLink(
                model,
                definition["site_a"],
                definition["site_b"],
                **{key: float(definition[key]) for key in PARAMETERS},
            )
        except ValueError as exc:
            raise ValueError(f"Component {name!r}: {exc}") from exc
        components.append(Component(definition, link))
    return steps, components


def state_receipt(data: mujoco.MjData) -> dict:
    return {"time_s": data.time, "qpos": data.qpos.tolist(), "qvel": data.qvel.tolist()}


def run_assembly(model_path: Path, assembly_path: Path, *, record_loads: bool = False) -> dict:
    model_bytes = model_path.read_bytes()
    assembly_bytes = assembly_path.read_bytes()
    assembly = json.loads(assembly_bytes, object_pairs_hook=unique_keys)
    model = mujoco.MjModel.from_xml_path(str(model_path.resolve(strict=True)))
    if model_path.read_bytes() != model_bytes:
        raise ValueError("Model XML changed during compilation")
    if model.opt.integrator == mujoco.mjtIntegrator.mjINT_RK4:
        raise ValueError("RK4 is incompatible with the split-step external-force runner")
    steps, components = bind_components(model, assembly)
    model_binary = np.zeros(mujoco.mj_sizeModel(model), dtype=np.uint8)
    mujoco.mj_saveModel(model, buffer=model_binary)

    data = mujoco.MjData(model)
    initial = state_receipt(data)
    loads = []
    load_trace = [] if record_loads else None
    for step in range(steps):
        previous_time = data.time
        mujoco.mj_step1(model, data)
        data.qfrc_applied.fill(0.0)
        loads = []
        for component in components:
            if component.definition.get("release_step") == step:
                component.link.release()
            load = component.link.apply(data)
            loads.append(load)
            component.peak_tension_n = max(component.peak_tension_n, load.tension_n)
            if load.rated_load_exceeded and component.first_exceedance_step is None:
                component.first_exceedance_step = step
        if not np.isfinite(data.qfrc_applied).all():
            raise ValueError(f"Nonfinite applied force at step {step}")
        if load_trace is not None:
            load_trace.append({
                "step": step,
                "time_s": previous_time,
                "tension_n": [load.tension_n for load in loads],
            })
        mujoco.mj_step2(model, data)
        if data.time <= previous_time or data.warning.number.any():
            raise ValueError(f"MuJoCo raised a numerical or capacity warning at step {step}")

    findings = []
    for component, load in zip(components, loads, strict=True):
        findings.append({
            **component.definition,
            "peak_tension_n": component.peak_tension_n,
            "first_exceedance_step": component.first_exceedance_step,
            "last_step_load": asdict(load),
        })
    exceeded = any(finding["first_exceedance_step"] is not None for finding in findings)
    receipt = {
        "schema": "harpie-component-assembly-receipt-v1",
        "mujoco_version": mujoco.__version__,
        "model_xml_sha256": hashlib.sha256(model_bytes).hexdigest(),
        "compiled_model_mjb_sha256": hashlib.sha256(model_binary).hexdigest(),
        "assembly_json_sha256": hashlib.sha256(assembly_bytes).hexdigest(),
        "runner_sha256": hashlib.sha256(Path(__file__).read_bytes()).hexdigest(),
        "mechanisms_sha256": hashlib.sha256(Path(mechanisms.__file__).read_bytes()).hexdigest(),
        "timestep_s": model.opt.timestep,
        "integrator": mujoco.mjtIntegrator(model.opt.integrator).name,
        "completed_steps": steps,
        "initial_state": initial,
        "final_state": state_receipt(data),
        "rated_load_exceeded": exceeded,
        "components": findings,
    }
    if load_trace is not None:
        receipt["load_trace"] = load_trace
    return receipt


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description=__doc__,
        epilog="Exit 0 on completion, 3 on completion with a rated-load exceedance, or 2 on invalid input or solver failure.",
    )
    parser.add_argument("--model", type=Path, required=True, help="Source MuJoCo MJCF file")
    parser.add_argument("--assembly", type=Path, required=True, help="Component definitions in JSON")
    parser.add_argument("--output", type=Path, required=True, help="New JSON receipt file in an existing directory")
    parser.add_argument(
        "--record-loads", action="store_true",
        help="Record each pre-advance tension sample in input component order",
    )
    args = parser.parse_args(argv)
    try:
        if args.output.exists():
            raise FileExistsError(f"Output already exists: {args.output}")
        report = run_assembly(args.model, args.assembly, record_loads=args.record_loads)
        payload = (json.dumps(report, indent=2, ensure_ascii=False, allow_nan=False) + "\n").encode("utf-8")
        with args.output.open("xb") as output:
            output.write(payload)
    except (OSError, ValueError, RuntimeError, OverflowError) as exc:
        parser.error(str(exc))
    print(f"SHA-256 {hashlib.sha256(payload).hexdigest()}  {args.output}")
    return 3 if report["rated_load_exceeded"] else 0


if __name__ == "__main__":
    sys.exit(main())
