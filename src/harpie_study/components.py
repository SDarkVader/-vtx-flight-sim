"""Harpie vectored-thrust wearable aircraft: verified component catalog, materials & structural sizing.

Provenance tags follow the VTX engineering honesty standard:
- DATASHEET_VERIFIED: directly taken from manufacturer/agency datasheets or peer-reviewed papers.
- ARCHIVE_HARPY_01: taken from Harpy_01_Engineering_Pack.zip (SHA-256 70926249...).
- DERIVED_ANALYTICAL: closed-form engineering calculation from datasheet/geometry inputs.
- SYNTHETIC_PROVISIONAL: explicitly declared engineering assumption pending bench/CFD test.
"""
from __future__ import annotations

from dataclasses import dataclass, replace
import math


HARPY_PROVENANCE = {
    "blendstra_workspace": "wsp_816786f2f8ced68922a0d7b529616880cf8b6f22",
    "blendstra_project": "dd0c80ec-b41f-4f61-aace-7f3e3923d441",
    "blendstra_version": "version_94e1de45c2d4ae8c74f2e4116f1b8535534775da52be1dc3bdc6a633c6f3e80e",
    "engineering_pack_sha256": "709262492d6e3381d511e32dd42c620e5aa868c4c3360209f652e050ebf41d7e",
    "source_blend_sha256": "c9a291360b7017cd8307071bfd4cf2833cf6c47997389984a8ab314e5b20bb78",
    "model_glb_sha256": "6aebfa123fd8622182823f2afdcb623f4f552acd7a491c0dbee679b098b951fa",
}


@dataclass(frozen=True)
class MaterialSpec:
    id: str
    name: str
    density_kg_m3: float
    modulus_gpa: float
    strength_mpa: float
    strength_basis: str
    max_temp_c: float
    application: str
    provenance: str
    source_note: str


@dataclass(frozen=True)
class MicroTurbojetSpec:
    id: str
    manufacturer: str
    model: str
    max_thrust_sl_n: float
    idle_thrust_sl_n: float
    dry_mass_kg: float
    sfc_kg_per_n_h: float
    diameter_m: float
    length_m: float
    egt_max_c: float
    electrical_gen_w: float
    tau_spool_up_flight_idle_s: float
    tau_spool_up_low_idle_s: float
    tau_spool_down_s: float
    provenance: str
    source_note: str


@dataclass(frozen=True)
class ActuatorSpec:
    id: str
    manufacturer: str
    model: str
    mass_kg: float
    rated_torque_nm: float
    peak_torque_nm: float
    rated_rate_deg_s: float
    no_load_rate_deg_s: float
    voltage_v: float
    redundant: bool
    provenance: str
    source_note: str


@dataclass(frozen=True)
class ImuSpec:
    id: str
    manufacturer: str
    model: str
    mass_kg: float
    control_rate_hz: float
    gyro_bias_deg_hr: float
    accel_bias_mg: float
    power_w: float
    provenance: str
    source_note: str


MATERIALS: dict[str, MaterialSpec] = {
    "toray_t1100g_3960": MaterialSpec(
        id="toray_t1100g_3960",
        name="Toray T1100G / 3960 Toughened Carbon-Epoxy (UD)",
        density_kg_m3=1570.0,
        modulus_gpa=173.0,
        strength_mpa=1523.0,  # compression-governed 0-deg F1c (tensile F1t = 3523 MPa)
        strength_basis="0-deg lamina compressive strength F1c (NCAMP/Toray; tensile F1t=3523 MPa)",
        max_temp_c=150.0,
        application="Primary wing box spar caps, dorsal load-routing exoskeleton spine",
        provenance="DATASHEET_VERIFIED",
        source_note="Torayca T1100G/3960 aerospace prepreg datasheet & NCAMP reports (rho 1.56-1.58 g/cm3, E1t 172-174 GPa)",
    ),
    "hexcel_im7_8552": MaterialSpec(
        id="hexcel_im7_8552",
        name="Hexcel HexPly IM7 / 8552 Carbon-Epoxy",
        density_kg_m3=1570.0,
        modulus_gpa=163.0,
        strength_mpa=1700.0,
        strength_basis="0-deg lamina compressive strength (tensile F1t=2720 MPa RTD)",
        max_temp_c=175.0,
        application="Swept reflex wing skins, shear webs, dorsal aero fairing",
        provenance="DATASHEET_VERIFIED",
        source_note="Hexcel HexPly 8552/IM7 EU/US datasheet (cured density 1.56-1.57 g/cm3, E1t 163-164 GPa)",
    ),
    "ti_6al_4v_ams4911": MaterialSpec(
        id="ti_6al_4v_ams4911",
        name="Ti-6Al-4V Grade 5 (SAE AMS 4911 Annealed)",
        density_kg_m3=4430.0,
        modulus_gpa=110.0,
        strength_mpa=827.0,
        strength_basis="AMS 4911 minimum 0.2% yield strength (UTS min 893 MPa)",
        max_temp_c=400.0,
        application="Wing carry-through lugs, exoskeleton joint clevises, TVC gimbal yokes",
        provenance="DATASHEET_VERIFIED",
        source_note="SAE AMS 4911 / ATI 6-4 Grade 5 UNS R56400 datasheet (4.43 g/cm3, 827 MPa min yield)",
    ),
    "c_sic_cmc": MaterialSpec(
        id="c_sic_cmc",
        name="C/SiC Ceramic Matrix Composite (NASA/Boeing/RTX class)",
        density_kg_m3=2200.0,
        modulus_gpa=90.0,
        strength_mpa=250.0,
        strength_basis="In-plane tensile allowable (damage-tolerant fiber bridging, uncooled)",
        max_temp_c=1400.0,
        application="2-axis spherical/clamshell thrust-vectoring exhaust nozzles (750 C EGT uncooled)",
        provenance="DATASHEET_VERIFIED",
        source_note="NASA Glenn / Axiom / GE Aerospace C/SiC CMC literature (2.0-2.4 g/cm3, 1200-1500 C)",
    ),
    "inconel_718": MaterialSpec(
        id="inconel_718",
        name="Inconel 718 Nickel Superalloy (AMS 5596)",
        density_kg_m3=8190.0,
        modulus_gpa=200.0,
        strength_mpa=1034.0,
        strength_basis="Room-temp 0.2% yield (derated above 650 C)",
        max_temp_c=704.0,
        application="Turbine exhaust transition collar & heat-shield benchmark vs C/SiC",
        provenance="DATASHEET_VERIFIED",
        source_note="NASA/AMS 5596 Inconel 718 property sheets (8.19 g/cm3, max continuous 650-704 C)",
    ),
    "al_6061_t6": MaterialSpec(
        id="al_6061_t6",
        name="Hydro Aluminum 6061-T6/T6511 Extrusion (Harpy-01 Archive Benchmark)",
        density_kg_m3=2700.0,
        modulus_gpa=69.0,
        strength_mpa=240.0,
        strength_basis="Minimum 0.2% proof stress (Hydro datasheet rev 2019/01; welded HAZ lower)",
        max_temp_c=150.0,
        application="Harpy-01 archive straight-spar benchmark (insufficient for 6g ultimate pullout)",
        provenance="ARCHIVE_HARPY_01",
        source_note="Harpy_01_Engineering_Pack.zip / Hydro Alloy 6061 datasheet",
    ),
    "pyrogel_xte_nomex": MaterialSpec(
        id="pyrogel_xte_nomex",
        name="Aspen Pyrogel XTE Aerogel + DuPont Nomex IIIA Thermal Barrier",
        density_kg_m3=200.0,
        modulus_gpa=0.05,
        strength_mpa=10.0,
        strength_basis="Flexible thermal protection blanket (k=0.024-0.035 W/mK @ 300 C)",
        max_temp_c=650.0,
        application="Exhaust radiant/convective thermal shielding over boots, calves, arms & dorsal tank",
        provenance="DATASHEET_VERIFIED",
        source_note="Aspen Aerogels Pyrogel XTE datasheet (200 kg/m3, 650 C max) + DuPont Nomex guide",
    ),
}


PROPULSION_CATALOG: dict[str, MicroTurbojetSpec] = {
    "concept_dorsal_booster": MicroTurbojetSpec(
        id="concept_dorsal_booster",
        manufacturer="VTX simulation",
        model="Virtual dorsal booster",
        max_thrust_sl_n=800.0,
        idle_thrust_sl_n=32.0,
        dry_mass_kg=4.8,
        sfc_kg_per_n_h=0.155,
        diameter_m=0.17,
        length_m=0.34,
        egt_max_c=0.0,
        electrical_gen_w=0.0,
        tau_spool_up_flight_idle_s=1.7,
        tau_spool_up_low_idle_s=4.0,
        tau_spool_down_s=1.1,
        provenance="SYNTHETIC_PROVISIONAL",
        source_note="Simulation inputs selected within the concept art thrust range. The mass, envelope, and response are assumed.",
    ),
    "pbs_tj40_g2": MicroTurbojetSpec(
        id="pbs_tj40_g2",
        manufacturer="PBS Aerospace",
        model="TJ40-G2",
        max_thrust_sl_n=425.0,
        idle_thrust_sl_n=18.0,
        dry_mass_kg=3.80,
        sfc_kg_per_n_h=0.150,
        diameter_m=0.147,
        length_m=0.373,
        egt_max_c=750.0,
        electrical_gen_w=1100.0,
        tau_spool_up_flight_idle_s=1.9,
        tau_spool_up_low_idle_s=4.5,
        tau_spool_down_s=1.2,
        provenance="DATASHEET_VERIFIED",
        source_note="PBS Aerospace TJ40-G2 datasheet (395-425 N, 3.80 kg, SFC 0.147-0.153 kg/N/h, 1100 W gen); spool lag SYNTHETIC_PROVISIONAL per L'Erario et al. 2019",
    ),
    "jetcat_p220_rxi": MicroTurbojetSpec(
        id="jetcat_p220_rxi",
        manufacturer="JetCat",
        model="P220-RXi",
        max_thrust_sl_n=220.0,
        idle_thrust_sl_n=9.0,
        dry_mass_kg=1.93,
        sfc_kg_per_n_h=0.158,
        diameter_m=0.1168,
        length_m=0.307,
        egt_max_c=750.0,
        electrical_gen_w=120.0,
        tau_spool_up_flight_idle_s=1.6,
        tau_spool_up_low_idle_s=3.8,
        tau_spool_down_s=1.0,
        provenance="DATASHEET_VERIFIED",
        source_note="JetCat P220-RXi datasheet (220 N, 1.93 kg system incl. pump/valves, SFC 0.158 kg/N/h) + arXiv:1909.13296 bench ID",
    ),
    "jetcat_p400_pro_gl": MicroTurbojetSpec(
        id="jetcat_p400_pro_gl",
        manufacturer="JetCat",
        model="P400-PRO-GL",
        max_thrust_sl_n=397.0,
        idle_thrust_sl_n=14.0,
        dry_mass_kg=3.65,
        sfc_kg_per_n_h=0.158,
        diameter_m=0.1484,
        length_m=0.353,
        egt_max_c=750.0,
        electrical_gen_w=85.0,
        tau_spool_up_flight_idle_s=2.1,
        tau_spool_up_low_idle_s=5.0,
        tau_spool_down_s=1.3,
        provenance="DATASHEET_VERIFIED",
        source_note="JetCat P400-PRO-GL datasheet (397 N, 3.65 kg, SFC 0.158 kg/N/h, 148.4 mm OD)",
    ),
    "jetcat_p550_pro": MicroTurbojetSpec(
        id="jetcat_p550_pro",
        manufacturer="JetCat",
        model="P550-PRO",
        max_thrust_sl_n=550.0,
        idle_thrust_sl_n=28.0,
        dry_mass_kg=4.90,
        sfc_kg_per_n_h=0.144,
        diameter_m=0.1786,
        length_m=0.426,
        egt_max_c=750.0,
        electrical_gen_w=85.0,
        tau_spool_up_flight_idle_s=2.4,
        tau_spool_up_low_idle_s=5.8,
        tau_spool_down_s=1.5,
        provenance="DATASHEET_VERIFIED",
        source_note="JetCat P550-PRO datasheet (550 N, 4.90 kg, SFC 0.144 kg/N/h, 178.6 mm OD)",
    ),
    "jetcat_p100_rx_archive": MicroTurbojetSpec(
        id="jetcat_p100_rx_archive",
        manufacturer="JetCat",
        model="P100-RX-BL (Harpy-01 Archive Ref)",
        max_thrust_sl_n=100.0,
        idle_thrust_sl_n=4.0,
        dry_mass_kg=1.08,
        sfc_kg_per_n_h=0.175,
        diameter_m=0.097,
        length_m=0.245,
        egt_max_c=730.0,
        electrical_gen_w=0.0,
        tau_spool_up_flight_idle_s=1.3,
        tau_spool_up_low_idle_s=3.0,
        tau_spool_down_s=0.9,
        provenance="ARCHIVE_HARPY_01",
        source_note="HARPY-01-REFERENCES.md + L'Erario et al. arXiv:1909.13296",
    ),
    "pw_tj150_rtx_benchmark": MicroTurbojetSpec(
        id="pw_tj150_rtx_benchmark",
        manufacturer="Pratt & Whitney / RTX (Raytheon MALD)",
        model="TJ150 (Trade Benchmark)",
        max_thrust_sl_n=667.0,
        idle_thrust_sl_n=35.0,
        dry_mass_kg=14.0,
        sfc_kg_per_n_h=0.128,
        diameter_m=0.190,
        length_m=0.510,
        egt_max_c=800.0,
        electrical_gen_w=2000.0,
        tau_spool_up_flight_idle_s=2.5,
        tau_spool_up_low_idle_s=6.0,
        tau_spool_down_s=1.5,
        provenance="SYNTHETIC_PROVISIONAL",
        source_note="RTX/P&W TJ150 class reference (150 lbf nominal, 2 kW PMG); heavy for limb pod, retained as single-dorsal trade study",
    ),
}


ACTUATOR_CATALOG: dict[str, ActuatorSpec] = {
    "concept_flight_actuator": ActuatorSpec(
        id="concept_flight_actuator",
        manufacturer="VTX simulation",
        model="Virtual flight actuator",
        mass_kg=0.0,
        rated_torque_nm=5.0,
        peak_torque_nm=12.0,
        rated_rate_deg_s=170.0,
        no_load_rate_deg_s=170.0,
        voltage_v=0.0,
        redundant=False,
        provenance="SYNTHETIC_PROVISIONAL",
        source_note="Simulation torque and rate limits. Mass is included in the aggregate wing and vector hardware allocations.",
    ),
    "volz_da26_d": ActuatorSpec(
        id="volz_da26_d",
        manufacturer="Volz Servos",
        model="DA 26-D (Duplex Redundant MIL-STD-810)",
        mass_kg=0.64,
        rated_torque_nm=5.0,
        peak_torque_nm=12.0,
        rated_rate_deg_s=170.0,
        no_load_rate_deg_s=250.0,
        voltage_v=28.0,
        redundant=True,
        provenance="DATASHEET_VERIFIED",
        source_note="Volz DA 26-D datasheet (28 VDC, 640 g duplex redundant, 5 Nm rated / 12 Nm peak, 170 deg/s, IP67)",
    ),
    "volz_da26_single": ActuatorSpec(
        id="volz_da26_single",
        manufacturer="Volz Servos",
        model="DA 26 (Single-Channel Brushless)",
        mass_kg=0.31,
        rated_torque_nm=2.7,
        peak_torque_nm=5.0,
        rated_rate_deg_s=200.0,
        no_load_rate_deg_s=290.0,
        voltage_v=28.0,
        redundant=False,
        provenance="DATASHEET_VERIFIED",
        source_note="Volz DA 26 datasheet (28 VDC, 2.7 Nm rated / 5.0 Nm peak, 200 deg/s)",
    ),
    "volz_da30_ht": ActuatorSpec(
        id="volz_da30_ht",
        manufacturer="Volz Servos",
        model="DA 30-HT (High-Torque Aerospace)",
        mass_kg=0.95,
        rated_torque_nm=18.0,
        peak_torque_nm=32.0,
        rated_rate_deg_s=110.0,
        no_load_rate_deg_s=160.0,
        voltage_v=28.0,
        redundant=False,
        provenance="DATASHEET_VERIFIED",
        source_note="Volz DA 30-HT datasheet (28 VDC, 18 Nm rated, IP67 MIL-DTL-38999)",
    ),
}


IMU_CATALOG: dict[str, ImuSpec] = {
    "honeywell_hg4930": ImuSpec(
        id="honeywell_hg4930",
        manufacturer="Honeywell Aerospace",
        model="HG4930 (Tactical-Grade MEMS IMU)",
        mass_kg=0.140,
        control_rate_hz=600.0,
        gyro_bias_deg_hr=0.25,
        accel_bias_mg=0.025,
        power_w=2.0,
        provenance="DATASHEET_VERIFIED",
        source_note="Honeywell HG4930 datasheet (140 g, 600 Hz control ODR, 0.25-0.45 deg/hr gyro bias, <2 W)",
    ),
    "adis16505": ImuSpec(
        id="adis16505",
        manufacturer="Analog Devices",
        model="ADIS16505-1 (Dissimilar Voter Channel)",
        mass_kg=0.025,
        control_rate_hz=2000.0,
        gyro_bias_deg_hr=2.3,
        accel_bias_mg=0.0027,
        power_w=0.18,
        provenance="DATASHEET_VERIFIED",
        source_note="Analog Devices ADIS16505 datasheet (2 kHz internal clock, 2.3 deg/hr gyro bias, ~0.18 W)",
    ),
}


@dataclass(frozen=True)
class HarpieAirframeConfig:
    """Complete physical configuration for a Harpie variant."""

    variant_id: str
    description: str
    operator_mass_kg: float
    exoskeleton_spine_mass_kg: float
    wing_total_mass_kg: float
    wing_span_m: float
    wing_area_m2: float
    wing_root_chord_m: float
    wing_tip_chord_m: float
    wing_le_sweep_deg: float
    wing_root_le_z_body_m: float  # Superior station (+Z_B) of wing root leading edge
    wing_dorsal_x_body_m: float   # Posterior/dorsal offset (-X_B is back/dorsal)
    wing_cm0: float               # Reflex airfoil zero-lift pitching moment
    wing_cl_max: float
    wing_cd0: float
    wing_oswald_e: float
    elevon_area_fraction: float
    elevon_max_deg: float
    winglet_area_each_m2: float
    arm_engine_id: str | None
    aft_engine_id: str
    tvc_hardware_mass_total_kg: float
    thermal_protection_mass_kg: float
    avionics_battery_mass_kg: float
    ballistic_chute_mass_kg: float
    fuel_system_dry_mass_kg: float
    fuel_load_kg: float
    fuel_tank_z_body_m: float
    fuel_tank_x_body_m: float
    tvc_pitch_limit_deg: float
    tvc_yaw_limit_deg: float
    arm_pod_cant_outboard_deg: float
    fuselage_displaced_volume_m3: float  # Human + dorsal fairing + helmet (for Munk + buoyancy)
    fuselage_length_m: float
    fuselage_cda_prone_m2: float
    fuselage_cda_broadside_m2: float
    powered_flight_enabled: bool
    actuator_id: str = "volz_da26_d"
    trunk_density_kg_m3: float = 1030.0
    folded_width_target_m: float | None = None
    suited_height_target_m: float | None = None
    wet_suit_mass_target_kg: float | None = None
    parameter_provenance: str = "SYNTHETIC_PROVISIONAL"

    @property
    def aspect_ratio(self) -> float:
        return (self.wing_span_m ** 2) / self.wing_area_m2

    @property
    def taper_ratio(self) -> float:
        return self.wing_tip_chord_m / self.wing_root_chord_m

    @property
    def mac_m(self) -> float:
        lam = self.taper_ratio
        return (2.0 / 3.0) * self.wing_root_chord_m * (1.0 + lam + lam * lam) / (1.0 + lam)

    @property
    def y_mac_m(self) -> float:
        lam = self.taper_ratio
        return (self.wing_span_m / 6.0) * (1.0 + 2.0 * lam) / (1.0 + lam)

    @property
    def wing_ac_z_body_m(self) -> float:
        """Superior/forward station (+Z_B) of the swept wing aerodynamic center (MAC c/4)."""
        sweep_rad = math.radians(self.wing_le_sweep_deg)
        return self.wing_root_le_z_body_m - self.y_mac_m * math.tan(sweep_rad) - 0.25 * self.mac_m

    @property
    def propulsion_dry_mass_kg(self) -> float:
        return sum(pod["spec"].dry_mass_kg for pod in pod_mount_layout(self))

    @property
    def dry_equipment_mass_kg(self) -> float:
        return (
            self.exoskeleton_spine_mass_kg
            + self.wing_total_mass_kg
            + self.propulsion_dry_mass_kg
            + self.tvc_hardware_mass_total_kg
            + self.thermal_protection_mass_kg
            + self.avionics_battery_mass_kg
            + self.ballistic_chute_mass_kg
            + self.fuel_system_dry_mass_kg
        )

    @property
    def total_mass_kg(self) -> float:
        return self.operator_mass_kg + self.dry_equipment_mass_kg + self.fuel_load_kg

    @property
    def max_sl_thrust_n(self) -> float:
        if not self.powered_flight_enabled:
            return 0.0
        return sum(pod["spec"].max_thrust_sl_n for pod in pod_mount_layout(self))


def harpie_mk2_ground_up_config(fuel_load_kg: float = 14.0) -> HarpieAirframeConfig:
    """Full ground-up unlimited-budget Harpie Mk-II aerospace configuration.

    Architecture (mass ledger 100% consistent with component datasheets):
    - 85.0 kg 14-segment de Leva anthropomorphic operator (1.800 m stature)
    - 9.50 kg Toray T1100G/3960 carbon-epoxy dorsal exoskeleton + Ti-6Al-4V AMS 4911 load-routing joints & skids
    - 12.20 kg 2.60 m span / 2.10 m2 swept reflexed flying wing (MH 60 class, Hexcel IM7/8552 skins + T1100G box spar + 2x Volz DA 26-D elevon servos = 1.28 kg)
    - 11.46 kg propulsion dry: 2x JetCat P220-RXi (220 N SL each, 1.93 kg) arm pylons + 2x PBS TJ40-G2 (425 N SL each, 3.80 kg, 1,100 W gen) aft booms
    - 7.04 kg TVC hardware: 8x Volz DA 26-D duplex redundant servos (8 x 0.64 = 5.12 kg) + 4x C/SiC CMC 2-axis nozzles & Ti-6Al-4V gimbal rings (4 x 0.48 = 1.92 kg)
    - 2.80 kg Aspen Pyrogel XTE + DuPont Nomex IIIA thermal protection system
    - 2.30 kg avionics & backup 28 V battery (dual Honeywell HG4930 + ADIS16505 voter + triplex FCC)
    - 3.50 kg ballistic recovery parachute
    - 2.00 kg fuel bladder/pumps/valves dry + 14.00 kg Jet-A1 fuel near dorsal CG (~15-18 min cruise endurance)
    """
    return HarpieAirframeConfig(
        variant_id="harpie-mk2-vectored-aerospace",
        description="Ground-up aerospace vectored-thrust wearable jet-wing (PBS TJ40-G2 + JetCat P220-RXi + T1100G/IM7 reflex wing + C/SiC TVC)",
        operator_mass_kg=85.0,
        exoskeleton_spine_mass_kg=9.50,
        wing_total_mass_kg=12.20,
        wing_span_m=2.60,
        wing_area_m2=2.10,
        wing_root_chord_m=1.08,
        wing_tip_chord_m=0.535,
        wing_le_sweep_deg=26.0,
        wing_root_le_z_body_m=1.40,
        wing_dorsal_x_body_m=-0.22,
        wing_cm0=0.012,     # MH 60 / reflex flying-wing section (+0.007 to +0.014)
        wing_cl_max=1.28,
        wing_cd0=0.016,
        wing_oswald_e=0.80,
        elevon_area_fraction=0.22,
        elevon_max_deg=25.0,
        winglet_area_each_m2=0.14,
        arm_engine_id="jetcat_p220_rxi",
        aft_engine_id="pbs_tj40_g2",
        tvc_hardware_mass_total_kg=7.04,     # 8x Volz DA 26-D (5.12 kg) + 4x C/SiC nozzle/Ti gimbal (1.92 kg)
        thermal_protection_mass_kg=2.80,
        avionics_battery_mass_kg=2.30,
        ballistic_chute_mass_kg=3.50,
        fuel_system_dry_mass_kg=2.00,
        fuel_load_kg=fuel_load_kg,
        fuel_tank_z_body_m=1.04,
        fuel_tank_x_body_m=-0.16,
        tvc_pitch_limit_deg=30.0,
        tvc_yaw_limit_deg=15.0,
        arm_pod_cant_outboard_deg=6.0,
        fuselage_displaced_volume_m3=0.132,  # ~0.080 m3 human + 0.052 m3 dorsal fairing/tank/helmet
        fuselage_length_m=1.85,
        fuselage_cda_prone_m2=0.145,         # Streamlined dorsal fairing + visor helmet
        fuselage_cda_broadside_m2=0.72,      # Flat-body skydiver broadside drag area
        powered_flight_enabled=True,
    )


def harpie_zipline_concept_config(fuel_load_kg: float = 4.0) -> HarpieAirframeConfig:
    """VTX Choice 3 geometry and an assumed mass and thrust budget for game simulation."""
    span_m = 3.6
    area_m2 = 1.9
    root_chord_m = 0.92
    # Two virtual propulsors account for 9.6 kg of the 24.0 kg dry allocation.
    # Physical candidates in the handoff approach 26 kg for the pair alone.
    return replace(
        harpie_mk2_ground_up_config(fuel_load_kg),
        variant_id="harpie-zipline-concept",
        description="VTX Choice 3 articulated game prototype with two virtual dorsal boosters",
        exoskeleton_spine_mass_kg=3.0,
        wing_total_mass_kg=5.2,
        wing_span_m=span_m,
        wing_area_m2=area_m2,
        wing_root_chord_m=root_chord_m,
        wing_tip_chord_m=2.0 * area_m2 / span_m - root_chord_m,
        wing_le_sweep_deg=37.0,
        wing_root_le_z_body_m=1.60,
        wing_dorsal_x_body_m=-0.22,
        wing_cm0=0.012,
        wing_cl_max=1.25,
        wing_cd0=0.024,
        wing_oswald_e=0.70,
        winglet_area_each_m2=0.045,
        arm_engine_id=None,
        aft_engine_id="concept_dorsal_booster",
        tvc_hardware_mass_total_kg=1.8,
        thermal_protection_mass_kg=0.8,
        avionics_battery_mass_kg=1.1,
        ballistic_chute_mass_kg=1.6,
        fuel_system_dry_mass_kg=0.9,
        tvc_pitch_limit_deg=35.0,
        arm_pod_cant_outboard_deg=0.0,
        fuselage_displaced_volume_m3=0.130,
        fuselage_cda_prone_m2=0.17,
        actuator_id="concept_flight_actuator",
        trunk_density_kg_m3=1000.0,
        folded_width_target_m=0.9,
        suited_height_target_m=1.85,
        wet_suit_mass_target_kg=28.0,
    )


def harpy_01_archive_baseline_config() -> HarpieAirframeConfig:
    """Archived Harpy-01 preview geometry baseline (0.6357 m2 stubby wing, 4x P100-RX class study).

    Used to benchmark and prove quantitatively why the small flat-plate wing cannot
    sustain level flight or safely pull out from a BASE jump without full redesign.
    """
    return HarpieAirframeConfig(
        variant_id="harpy-01-archive-baseline",
        description="Harpy-01 preview baseline (0.636 m2 flat wing, 110 kg allocation, 4x P100-RX study)",
        operator_mass_kg=85.0,
        exoskeleton_spine_mass_kg=7.50,
        wing_total_mass_kg=4.00,
        wing_span_m=2.01,
        wing_area_m2=0.635725,
        wing_root_chord_m=0.41,
        wing_tip_chord_m=0.22,
        wing_le_sweep_deg=22.0,
        wing_root_le_z_body_m=1.35,
        wing_dorsal_x_body_m=-0.17,
        wing_cm0=-0.01,
        wing_cl_max=1.10,
        wing_cd0=0.032,
        wing_oswald_e=0.68,
        elevon_area_fraction=0.0,
        elevon_max_deg=0.0,
        winglet_area_each_m2=0.02,
        arm_engine_id="jetcat_p100_rx_archive",
        aft_engine_id="jetcat_p100_rx_archive",
        tvc_hardware_mass_total_kg=1.20,
        thermal_protection_mass_kg=0.98,
        avionics_battery_mass_kg=1.00,
        ballistic_chute_mass_kg=0.0,
        fuel_system_dry_mass_kg=1.00,
        fuel_load_kg=5.00,
        fuel_tank_z_body_m=1.19,
        fuel_tank_x_body_m=-0.18,
        tvc_pitch_limit_deg=15.0,
        tvc_yaw_limit_deg=10.0,
        arm_pod_cant_outboard_deg=0.0,
        fuselage_displaced_volume_m3=0.115,
        fuselage_length_m=1.80,
        fuselage_cda_prone_m2=0.22,
        fuselage_cda_broadside_m2=0.72,
        powered_flight_enabled=True,
    )


def pod_mount_layout(config: HarpieAirframeConfig) -> list[dict]:
    """Pod positions, neutral nozzle angles, and attachment points in the standing body frame.

    Historical Mk-II coordinates (+X anterior, +Y left, +Z superior):
    - Arm pods (2x JetCat P220-RXi) sit on outboard shoulder-braced pylons at [0.04, +-0.50, 1.44] m,
      clear of upper arms, forearms, and swept dorsal wing, with 6 deg outboard exhaust cant.
    - Aft pods (2x PBS TJ40-G2) sit on dorsal-outboard leg exoskeleton booms at [-0.08, +-0.38, 0.40] m,
      giving >11.8 cm nozzle ground clearance above cliff ledge, >5 cm lateral clearance from shanks,
      >3 cm ventral clearance from swept wing, and vertical thrust centroid aligned within ~5 mm of CG_x.
    """
    aft_spec = PROPULSION_CATALOG[config.aft_engine_id]
    if config.arm_engine_id is None:
        return [
            {
                "name": f"dorsal_{side}",
                "spec": aft_spec,
                "pos": (-0.21, sign * 0.24, 0.80),
                "side_sign": sign,
                "cant_rad": 0.0,
                "neutral_pitch_rad": math.radians(-26.5),  # About -Y_B, approximately through the standing CG.
                "strut_root": (-0.17, sign * 0.17, 0.96),
            }
            for side, sign in (("left", 1.0), ("right", -1.0))
        ]
    arm_spec = PROPULSION_CATALOG[config.arm_engine_id]
    cant_rad = math.radians(config.arm_pod_cant_outboard_deg)
    return [
        {
            "name": "arm_left",
            "spec": arm_spec,
            "pos": (0.04, +0.50, 1.44),
            "side_sign": +1.0,
            "cant_rad": +cant_rad,
            "strut_root": (-0.14, +0.20, 1.32),
        },
        {
            "name": "arm_right",
            "spec": arm_spec,
            "pos": (0.04, -0.50, 1.44),
            "side_sign": -1.0,
            "cant_rad": -cant_rad,
            "strut_root": (-0.14, -0.20, 1.32),
        },
        {
            "name": "aft_left",
            "spec": aft_spec,
            "pos": (-0.08, +0.38, 0.40),
            "side_sign": +1.0,
            "cant_rad": 0.0,
            "strut_root": (-0.16, +0.22, 0.92),
        },
        {
            "name": "aft_right",
            "spec": aft_spec,
            "pos": (-0.08, -0.38, 0.40),
            "side_sign": -1.0,
            "cant_rad": 0.0,
            "strut_root": (-0.16, -0.22, 0.92),
        },
    ]


def wing_trapezoid_strips(config: HarpieAirframeConfig) -> dict:
    """Exact inner/outer trapezoidal half-wing strip areas, centroids, local MACs & AC stations.

    Guarantees:
    - 2 * (S_in + S_out) == config.wing_area_m2 (exact trapezoidal area)
    - Area-weighted AC across the 4 strips matches config.wing_ac_z_body_m to < 1e-4 m!
    """
    half_span = 0.5 * config.wing_span_m
    tan_le = math.tan(math.radians(config.wing_le_sweep_deg))
    c_r = config.wing_root_chord_m
    c_t = config.wing_tip_chord_m
    c_mid = 0.5 * (c_r + c_t)

    def _sub_trap(y0: float, y1: float, c0: float, c1: float) -> dict:
        dy = y1 - y0
        area_raw = 0.5 * (c0 + c1) * dy
        lam = c1 / max(c0, 1e-9)
        mac_s = (2.0 / 3.0) * c0 * (1.0 + lam + lam * lam) / (1.0 + lam)
        y_ac = y0 + (dy / 3.0) * (1.0 + 2.0 * lam) / (1.0 + lam)
        z_ac = config.wing_root_le_z_body_m - y_ac * tan_le - 0.25 * mac_s
        return {
            "y0": y0,
            "y1": y1,
            "area_raw": area_raw,
            "mac_m": mac_s,
            "y_ac_m": y_ac,
            "z_ac_m": z_ac,
        }

    inner = _sub_trap(0.0, 0.5 * half_span, c_r, c_mid)
    outer = _sub_trap(0.5 * half_span, half_span, c_mid, c_t)
    # Normalize areas exactly to config.wing_area_m2 (handles minor rounding in spec area)
    raw_total = 2.0 * (inner["area_raw"] + outer["area_raw"])
    scale = config.wing_area_m2 / max(raw_total, 1e-9)
    inner["area_m2"] = inner["area_raw"] * scale
    outer["area_m2"] = outer["area_raw"] * scale

    # Elevon hinge & trailing-edge parameters on outer half-wing
    y_el_in = 0.52 * half_span
    y_el_out = 0.98 * half_span
    y_el_mid = 0.5 * (y_el_in + y_el_out)
    c_el_mid = c_r + (y_el_mid / half_span) * (c_t - c_r)
    el_chord = config.elevon_area_fraction * c_el_mid if config.elevon_area_fraction > 0.0 else 0.0
    z_el_hinge = config.wing_root_le_z_body_m - y_el_mid * tan_le - (1.0 - config.elevon_area_fraction) * c_el_mid

    return {
        "inner": inner,
        "outer": outer,
        "elevon": {
            "y_in_m": y_el_in,
            "y_out_m": y_el_out,
            "y_mid_m": y_el_mid,
            "span_m": y_el_out - y_el_in,
            "chord_m": el_chord,
            "z_hinge_m": z_el_hinge,
        },
    }


def evaluate_wing_spar_structure(
    total_mass_kg: float,
    half_span_m: float,
    load_factor_g: float,
    material_id: str,
    depth_m: float,
    width_m: float,
    cap_thickness_m: float,
    web_thickness_m: float,
    torsion_nm: float = 80.0,
    fitting_factor: float = 1.15,
    gravity: float = 9.80665,
) -> dict:
    """Closed-form cantilever box-spar structural check (elliptic lift centroid at 4/(3*pi)*b/2).

    Evaluates:
    - Bending stress & compressive strain (0-deg UD caps + +-45-deg shear webs for CFRP laminates,
      isotropic cross-section for metals)
    - Combined web shear stress (transverse lift shear V/(2*h_mid*t_web) + Bredt-Batho torsion)
    - Compressive cap local plate buckling (simply-supported flange k=4.0)
    - Tip deflection, torsional twist, spar mass per side, and governing safety ratio.
    Tagged DERIVED_ANALYTICAL; does not replace full ply-by-ply FEA, crippling, or fatigue tests.
    """
    mat = MATERIALS[material_id]
    is_composite = material_id in ("toray_t1100g_3960", "hexcel_im7_8552")

    # Half aircraft lift per wing at design load factor (conservative: 100% lift on wings)
    wing_lift_n = 0.5 * total_mass_kg * gravity * load_factor_g
    root_shear_n = wing_lift_n * fitting_factor
    # Elliptic spanwise center of pressure arm: 4/(3*pi) * half_span (~0.4244 * half_span)
    cp_arm_m = (4.0 / (3.0 * math.pi)) * half_span_m
    root_moment_nm = root_shear_n * cp_arm_m

    # Hollow rectangular box beam section properties
    inner_h = max(depth_m - 2.0 * cap_thickness_m, 1e-6)
    inner_w = max(width_m - 2.0 * web_thickness_m, 1e-6)
    area_m2 = depth_m * width_m - inner_h * inner_w
    i_caps_m4 = width_m * (depth_m ** 3 - inner_h ** 3) / 12.0
    i_webs_m4 = (2.0 * web_thickness_m) * (inner_h ** 3) / 12.0
    i_strong_m4 = i_caps_m4 + i_webs_m4

    # Bredt-Batho closed thin-walled torsion constant J = 4*A_m^2 / oint(ds/t)
    h_mid = depth_m - cap_thickness_m
    w_mid = width_m - web_thickness_m
    a_enclosed_m2 = h_mid * w_mid
    j_torsion_m4 = (4.0 * (a_enclosed_m2 ** 2)) / (
        2.0 * w_mid / cap_thickness_m + 2.0 * h_mid / web_thickness_m
    )

    e_cap_pa = mat.modulus_gpa * 1e9
    if is_composite:
        # Aerospace box-spar layup: 0-deg UD spar caps (E_cap) + +-45-deg shear webs (E_x ~ 20 GPa, G_xy ~ 32 GPa)
        e_web_pa = 20.0e9
        g_eff_pa = 32.0e9
        ei_eff = e_cap_pa * i_caps_m4 + e_web_pa * i_webs_m4
        nu_buck = 0.30
        # Orthotropic transverse stiffness knockdown for UD compression flange buckling (~sqrt(E1*E2))
        e_buck_pa = math.sqrt(e_cap_pa * 11.0e9)
    else:
        g_eff_pa = e_cap_pa / (2.0 * (1.0 + 0.30))
        ei_eff = e_cap_pa * i_strong_m4
        nu_buck = 0.33
        e_buck_pa = e_cap_pa

    # Bending stress & strain in outer cap fiber
    bending_strain = root_moment_nm * (0.5 * depth_m) / ei_eff
    bending_stress_pa = e_cap_pa * bending_strain

    # Combined shear stress in webs: transverse vertical shear + Bredt-Batho torsional shear
    web_shear_pa = root_shear_n / (2.0 * h_mid * web_thickness_m)
    torsion_shear_pa = (torsion_nm * fitting_factor) / (2.0 * a_enclosed_m2 * min(cap_thickness_m, web_thickness_m))
    total_shear_pa = web_shear_pa + torsion_shear_pa

    # Local compressive flange plate buckling (simply-supported long plate, k = 4.0)
    k_plate = 4.0
    buckling_stress_pa = (
        k_plate * (math.pi ** 2) * e_buck_pa / (12.0 * (1.0 - nu_buck ** 2))
    ) * ((cap_thickness_m / max(w_mid, 1e-6)) ** 2)
    buckling_ratio = buckling_stress_pa / max(bending_stress_pa, 1e-6)

    # Approximate tip deflection for elliptic-like distributed load (~0.13 * F * L^3 / (E*I))
    tip_deflection_m = 0.13 * wing_lift_n * (half_span_m ** 3) / ei_eff
    twist_rad = (torsion_nm * fitting_factor) * half_span_m / (g_eff_pa * j_torsion_m4)
    spar_mass_each_kg = area_m2 * half_span_m * mat.density_kg_m3

    if is_composite:
        allowable_strain = 0.0045 if load_factor_g >= 8.0 else 0.0035
        strain_ratio = allowable_strain / max(bending_strain, 1e-12)
        shear_allow_mpa = 180.0  # Conservative notched/hot-wet +-45 CFRP web shear allowable
        shear_ratio = shear_allow_mpa / max(total_shear_pa / 1e6, 1e-12)
        ratios = {
            f"notched CFRP cap strain <= {allowable_strain * 1e6:.0f} microstrain": strain_ratio,
            f"+-45 CFRP web shear <= {shear_allow_mpa:.0f} MPa": shear_ratio,
            "compression cap local buckling": buckling_ratio,
        }
        criterion, margin_factor = min(ratios.items(), key=lambda kv: kv[1])
    else:
        von_mises_mpa = math.hypot(bending_stress_pa / 1e6, math.sqrt(3.0) * total_shear_pa / 1e6)
        vm_ratio = mat.strength_mpa / max(von_mises_mpa, 1e-12)
        ratios = {
            f"metallic von Mises yield/proof <= {mat.strength_mpa:.0f} MPa": vm_ratio,
            "compression flange local buckling": buckling_ratio,
        }
        criterion, margin_factor = min(ratios.items(), key=lambda kv: kv[1])

    return {
        "material_id": material_id,
        "load_factor_g": load_factor_g,
        "fitting_factor": fitting_factor,
        "wing_lift_each_n": wing_lift_n,
        "root_bending_moment_nm": root_moment_nm,
        "bending_stress_mpa": bending_stress_pa / 1e6,
        "bending_microstrain": bending_strain * 1e6,
        "web_shear_mpa": web_shear_pa / 1e6,
        "torsion_shear_mpa": torsion_shear_pa / 1e6,
        "total_shear_mpa": total_shear_pa / 1e6,
        "buckling_stress_mpa": buckling_stress_pa / 1e6,
        "buckling_safety_ratio": buckling_ratio,
        "tip_deflection_mm": tip_deflection_m * 1e3,
        "tip_twist_deg": math.degrees(twist_rad),
        "spar_mass_each_kg": spar_mass_each_kg,
        "safety_ratio": margin_factor,
        "passes": margin_factor >= 1.0,
        "criterion": criterion,
        "provenance": "DERIVED_ANALYTICAL",
    }
