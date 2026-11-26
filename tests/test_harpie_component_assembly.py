"""Exercise the offline component runner with synthetic mathematical fixtures."""

import hashlib
import json
from pathlib import Path
import subprocess
import sys

import pytest


RUNNER = Path(__file__).resolve().parents[1] / "tools" / "harpie" / "run_component_assembly.py"


@pytest.fixture
def assembly_files(tmp_path):
    model = tmp_path / "fixture.xml"
    model.write_text(
        """
        <mujoco>
          <option timestep=".001" gravity="0 0 0" integrator="Euler"/>
          <worldbody>
            <site name="anchor_a"/>
            <site name="anchor_b"/>
            <body name="slider" pos="2 0 0">
              <joint type="slide" axis="1 0 0"/>
              <geom type="sphere" size=".1" mass="1"/>
              <site name="slider_a"/>
              <site name="slider_b"/>
            </body>
          </worldbody>
        </mujoco>
        """,
        encoding="utf-8",
    )
    common = {
        "kind": "releasable_tensile_link",
        "slack_length_m": 1.0,
        "damping_n_s_m": 0.0,
        "evidence": "Synthetic fixture for spring force, independent release and solver accumulation",
    }
    config = {
        "steps": 3,
        "components": [
            {
                **common,
                "name": "a",
                "site_a": "anchor_a",
                "site_b": "slider_a",
                "stiffness_n_m": 100.0,
                "rated_load_n": 90.0,
                "release_step": 1,
            },
            {
                **common,
                "name": "b",
                "site_a": "anchor_b",
                "site_b": "slider_b",
                "stiffness_n_m": 200.0,
                "rated_load_n": 250.0,
                "release_step": 2,
            },
        ],
    }
    return model, tmp_path / "assembly.json", config


def run_cli(model, assembly, output, *flags):
    return subprocess.run(
        [sys.executable, "-B", str(RUNNER), "--model", str(model), "--assembly", str(assembly),
         "--output", str(output), *flags],
        cwd=output.parent,
        capture_output=True,
        text=True,
        timeout=20,
    )


def test_cli_accumulates_independent_links_and_reports_overload(assembly_files):
    model, assembly, config = assembly_files
    assembly.write_text(json.dumps(config), encoding="utf-8")
    output = assembly.with_name("receipt.json")
    run = run_cli(model, assembly, output)
    assert run.returncode == 3, run.stderr
    payload = output.read_bytes()
    assert hashlib.sha256(payload).hexdigest() in run.stdout
    report = json.loads(payload)
    assert "load_trace" not in report
    assert report["model_xml_sha256"] == hashlib.sha256(model.read_bytes()).hexdigest()
    assert report["assembly_json_sha256"] == hashlib.sha256(assembly.read_bytes()).hexdigest()
    assert len(report["compiled_model_mjb_sha256"]) == 64
    assert report["timestep_s"] == 0.001
    assert report["completed_steps"] == 3
    assert report["initial_state"] == {"time_s": 0.0, "qpos": [0.0], "qvel": [0.0]}
    # Unit mass sees 300 N on step 0, 199.94 N on step 1, and zero on step 2.
    assert report["final_state"]["qpos"] == pytest.approx([-0.00129988])
    assert report["final_state"]["qvel"] == pytest.approx([-0.49994])
    assert report["final_state"]["time_s"] == pytest.approx(0.003)
    assert report["rated_load_exceeded"]
    first, second = report["components"]
    assert first["peak_tension_n"] == pytest.approx(100.0)
    assert second["peak_tension_n"] == pytest.approx(200.0)
    assert first["first_exceedance_step"] == 0
    assert second["first_exceedance_step"] is None
    assert first["last_step_load"]["released"]
    assert second["last_step_load"]["released"]
    assert first["last_step_load"]["tension_n"] == second["last_step_load"]["tension_n"] == 0.0

    repeat = output.with_name("repeat.json")
    run = run_cli(model, assembly, repeat)
    assert run.returncode == 3, run.stderr
    assert repeat.read_bytes() == payload
    run = run_cli(model, assembly, output)
    assert run.returncode == 2 and "already exists" in run.stderr
    assert output.read_bytes() == payload


def test_cli_release_before_first_step_and_completion_status(assembly_files):
    model, assembly, config = assembly_files
    first, second = config["components"]
    first["release_step"] = 0
    del second["release_step"]
    assembly.write_text(json.dumps(config), encoding="utf-8")
    output = assembly.with_name("receipt.json")
    run = run_cli(model, assembly, output)
    assert run.returncode == 0, run.stderr
    report = json.loads(output.read_bytes())
    assert report["components"][0]["peak_tension_n"] == 0.0
    assert report["components"][0]["last_step_load"]["released"]
    assert report["components"][1]["last_step_load"]["tension_n"] > 0.0
    assert not report["components"][1]["last_step_load"]["released"]
    assert not report["rated_load_exceeded"]


def test_cli_records_pre_advance_loads_in_input_order(assembly_files):
    model, assembly, config = assembly_files
    config["components"].reverse()
    assembly.write_text(json.dumps(config), encoding="utf-8")
    output = assembly.with_name("trace.json")
    run = run_cli(model, assembly, output, "--record-loads")
    assert run.returncode == 3, run.stderr
    trace = json.loads(output.read_bytes())["load_trace"]
    assert [(row["step"], row["time_s"]) for row in trace] == [(0, 0.0), (1, 0.001), (2, 0.002)]
    assert trace[0]["tension_n"] == [200.0, 100.0]
    assert trace[1]["tension_n"] == pytest.approx([199.94, 0.0])
    assert trace[2]["tension_n"] == [0.0, 0.0]


@pytest.mark.parametrize(("update", "message"), [
    ({"evidence": " "}, "evidence"),
    ({"rated_load_n": float("nan")}, "finite number"),
    ({"release_step": True}, "release_step must be an integer"),
    ({"release_step": 3}, "release_step must be an integer"),
    ({"site_a": "absent"}, "sites must exist"),
    ({"name": "b"}, "Duplicate component name"),
])
def test_cli_rejects_unbound_or_uncalibrated_components(assembly_files, update, message):
    model, assembly, config = assembly_files
    config["components"][0].update(update)
    assembly.write_text(json.dumps(config), encoding="utf-8")
    output = assembly.with_name("receipt.json")
    run = run_cli(model, assembly, output)
    assert run.returncode == 2
    assert message in run.stderr
    assert not output.exists()


def test_cli_rejects_rk4_instead_of_substituting_euler(assembly_files):
    model, assembly, config = assembly_files
    model.write_text(model.read_text(encoding="utf-8").replace('integrator="Euler"', 'integrator="RK4"'), encoding="utf-8")
    assembly.write_text(json.dumps(config), encoding="utf-8")
    output = assembly.with_name("receipt.json")
    run = run_cli(model, assembly, output)
    assert run.returncode == 2
    assert "RK4 is incompatible" in run.stderr
    assert not output.exists()
