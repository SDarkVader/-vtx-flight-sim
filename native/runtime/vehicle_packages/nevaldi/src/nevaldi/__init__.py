"""VTX JS - Nevaldi (R0.1) — 400 Hz MuJoCo Physics Package."""

from .gates import (
    GateResult,
    run_acceptance_gates,
    run_baseline_reference_audit,
    run_static_self_collision_check,
    run_unoccupied_check,
    run_visual_parity_check,
    run_zero_power_freefall_check,
)
from .mjcf_builder import (
    MASS_GEOM_METADATA,
    VisualMeshAttachment,
    build_nevaldi_mjcf,
    compute_hull_collider_geometry,
    discover_visual_mesh_attachments,
    map_material_to_mjcf_class,
)
from .physics_register import (
    assemble_full_physics_register,
    extract_configuration_register,
    sha256_file,
)
from .plant import (
    ContactSummary,
    ControlCommand,
    NevaldiController,
    NevaldiEnvironment,
    TelemetryFrame,
    VehicleMode,
    compute_composite_mass_properties,
    evaluate_kinematic_roll_contact_clearance,
    evaluate_static_lean_clearance,
    quat_to_euler_xyz,
    save_telemetry_csv,
)
from .profiles import (
    PROFILES,
    VehicleProfile,
    build_parameters_r01_dict,
    compute_analytic_calculations,
    compute_mass_budget,
)

__all__ = [
    "ContactSummary",
    "ControlCommand",
    "GateResult",
    "MASS_GEOM_METADATA",
    "NevaldiController",
    "NevaldiEnvironment",
    "PROFILES",
    "TelemetryFrame",
    "VehicleMode",
    "VehicleProfile",
    "VisualMeshAttachment",
    "assemble_full_physics_register",
    "build_nevaldi_mjcf",
    "build_parameters_r01_dict",
    "compute_analytic_calculations",
    "compute_composite_mass_properties",
    "compute_hull_collider_geometry",
    "compute_mass_budget",
    "discover_visual_mesh_attachments",
    "evaluate_kinematic_roll_contact_clearance",
    "evaluate_static_lean_clearance",
    "extract_configuration_register",
    "map_material_to_mjcf_class",
    "quat_to_euler_xyz",
    "run_acceptance_gates",
    "run_baseline_reference_audit",
    "run_static_self_collision_check",
    "run_unoccupied_check",
    "run_visual_parity_check",
    "run_zero_power_freefall_check",
    "save_telemetry_csv",
    "sha256_file",
]
