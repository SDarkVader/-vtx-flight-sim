"""Harpie vectored-thrust wearable aircraft engineering & MuJoCo MjSpec flight laboratory."""
from .aerodynamics import (
    analyze_longitudinal_stability_and_trim,
    lamb_apparent_mass_factors,
    munk_pitching_moment_nm,
)
from .anthropometry import (
    HUMAN_SEGMENTS_85KG,
    compute_assembly_cg_and_cb,
    evaluate_pilot_g_loads,
    operator_standing_cg_cb_inertia,
)
from .components import (
    ACTUATOR_CATALOG,
    HARPY_PROVENANCE,
    IMU_CATALOG,
    MATERIALS,
    PROPULSION_CATALOG,
    evaluate_wing_spar_structure,
    harpie_mk2_ground_up_config,
    harpie_zipline_concept_config,
    harpy_01_archive_baseline_config,
)
from .environment import (
    clear_drop_3000m_environment,
    isa_atmosphere,
    northwest_cirque_environment,
    synthetic_cirque_environment,
    verify_mujoco_environment,
)
from .flight_controller import HarpieFlightController
from .pinned_model import (
    PINNED_HARPIE_REVISION,
    PINNED_HARPIE_VARIANT,
    load_pinned_harpie_spec,
    pinned_harpie_blend_path,
    pinned_harpie_glb_path,
    pinned_harpie_manifest,
    pinned_harpie_xml_path,
    verify_pinned_harpie_identity,
)
from .simulator import HarpieMuJoCoSimulator, SensorConfig, SimulationResult, hg4930_realistic_sensor_config
from .spec_builder import build_harpie_asset_spec, build_harpie_scene_spec, harpie_root_body_name

__all__ = [
    "ACTUATOR_CATALOG",
    "HARPY_PROVENANCE",
    "HUMAN_SEGMENTS_85KG",
    "IMU_CATALOG",
    "MATERIALS",
    "PINNED_HARPIE_REVISION",
    "PINNED_HARPIE_VARIANT",
    "PROPULSION_CATALOG",
    "HarpieFlightController",
    "HarpieMuJoCoSimulator",
    "SensorConfig",
    "SimulationResult",
    "analyze_longitudinal_stability_and_trim",
    "build_harpie_asset_spec",
    "build_harpie_scene_spec",
    "clear_drop_3000m_environment",
    "compute_assembly_cg_and_cb",
    "evaluate_pilot_g_loads",
    "evaluate_wing_spar_structure",
    "harpie_mk2_ground_up_config",
    "harpie_zipline_concept_config",
    "harpie_root_body_name",
    "harpy_01_archive_baseline_config",
    "hg4930_realistic_sensor_config",
    "isa_atmosphere",
    "lamb_apparent_mass_factors",
    "load_pinned_harpie_spec",
    "munk_pitching_moment_nm",
    "northwest_cirque_environment",
    "pinned_harpie_blend_path",
    "pinned_harpie_glb_path",
    "pinned_harpie_manifest",
    "pinned_harpie_xml_path",
    "synthetic_cirque_environment",
    "operator_standing_cg_cb_inertia",
    "verify_mujoco_environment",
    "verify_pinned_harpie_identity",
]
