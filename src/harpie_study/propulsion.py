"""Vectored-thrust micro-turbojet dynamics for the Harpie simulation.

Models:
- Individual engine throttle-to-thrust nonlinear asymmetric spool lag (informed by
  L'Erario et al. 2019 arXiv:1909.13296 JetCat P100-RX / P220-RXi bench identification).
- ISA altitude density & Mach thrust lapse: T_avail = T_sl * sigma^0.85 * (1 - 0.12*M + 0.08*M^2).
- C/SiC spherical/clamshell thrust-vectoring turning loss: eta_tvc = 1 - 0.06*sin^2(delta).
- Real Jet-A1 fuel consumption from datasheet SFC, depleting onboard fuel mass & shifting CG.
- Per-engine fault / flameout injection for asymmetric-thrust edge-case testing.
"""
from __future__ import annotations

from dataclasses import dataclass
import math
import numpy as np

from .components import HarpieAirframeConfig, MicroTurbojetSpec, pod_mount_layout
from .environment import AtmosphereState


ENGINE_ORDER = ("arm_left", "arm_right", "aft_left", "aft_right")


@dataclass
class EngineState:
    name: str
    spec: MicroTurbojetSpec
    spool_norm: float       # Normalized thrust state in [0, 1] (0 = idle, 1 = max)
    thrust_n: float         # Current net thrust magnitude after lapse & TVC turning loss
    fuel_flow_kg_s: float
    healthy: bool = True
    started: bool = True


class HarpiePropulsionSystem:
    """Configured micro-turbojet array with modeled lag, lapse and fuel burn."""

    def __init__(
        self,
        config: HarpieAirframeConfig,
        flight_idle_staged: bool = True,
        fuel_kg: float | None = None,
    ) -> None:
        self.config = config
        self.fuel_kg = config.fuel_load_kg if fuel_kg is None else max(0.0, float(fuel_kg))
        self.initial_fuel_kg = self.fuel_kg
        self.total_fuel_burned_kg = 0.0

        init_spool = 0.18 if (flight_idle_staged and config.powered_flight_enabled) else 0.0
        self.engines: dict[str, EngineState] = {
            pod["name"]: EngineState(
                pod["name"], pod["spec"], init_spool, 0.0, 0.0, started=config.powered_flight_enabled
            )
            for pod in pod_mount_layout(config)
        }

    def set_engine_health(self, engine_name: str, healthy: bool) -> None:
        """Inject or clear an engine flameout fault."""
        self.engines[engine_name].healthy = bool(healthy)

    def _altitude_mach_lapse(self, atm: AtmosphereState, mach: float) -> float:
        m = max(0.0, min(float(mach), 0.85))
        return (atm.density_ratio_sigma ** 0.85) * (1.0 - 0.12 * m + 0.08 * m * m)

    def step(
        self,
        dt: float,
        throttle_cmds: dict[str, float],
        tvc_total_deflection_rad: dict[str, float],
        atm: AtmosphereState,
        mach: float,
    ) -> dict[str, float]:
        """Advance spool dynamics, compute net thrust per engine, and burn Jet-A1 fuel."""
        if not self.config.powered_flight_enabled:
            for eng in self.engines.values():
                eng.spool_norm = 0.0
                eng.thrust_n = 0.0
                eng.fuel_flow_kg_s = 0.0
            return dict.fromkeys(self.engines, 0.0)

        lapse = self._altitude_mach_lapse(atm, mach)
        out_thrust: dict[str, float] = {}
        fuel_step_kg = 0.0

        for name, eng in self.engines.items():
            has_fuel = self.fuel_kg > 1e-6
            cmd = float(np.clip(throttle_cmds.get(name, 0.0), 0.0, 1.0)) if (eng.healthy and eng.started and has_fuel) else 0.0

            # Nonlinear asymmetric spool dynamics: slower spool-up from low RPM (<0.20),
            # brisker response once above flight-idle (matching micro-turbine ECU ramp limits).
            if cmd > eng.spool_norm:
                low_rpm_weight = float(np.clip((0.25 - eng.spool_norm) / 0.25, 0.0, 1.0))
                tau = (
                    low_rpm_weight * eng.spec.tau_spool_up_low_idle_s
                    + (1.0 - low_rpm_weight) * eng.spec.tau_spool_up_flight_idle_s
                )
            else:
                tau = eng.spec.tau_spool_down_s

            alpha_f = 1.0 - math.exp(-dt / max(tau, 1e-4))
            eng.spool_norm = float(np.clip(eng.spool_norm + alpha_f * (cmd - eng.spool_norm), 0.0, 1.0))

            if eng.healthy and eng.started and has_fuel:
                raw_sl_thrust = eng.spec.idle_thrust_sl_n + eng.spool_norm * (
                    eng.spec.max_thrust_sl_n - eng.spec.idle_thrust_sl_n
                )
            else:
                # Flameout windmilling/spool-down decay to zero
                raw_sl_thrust = eng.spool_norm * eng.spec.idle_thrust_sl_n

            delta = abs(float(tvc_total_deflection_rad.get(name, 0.0)))
            nozzle_eff = 1.0 - 0.06 * (math.sin(delta) ** 2)
            net_thrust = max(0.0, raw_sl_thrust * lapse * nozzle_eff)
            eng.thrust_n = net_thrust

            # Fuel flow from datasheet SFC (kg/N/h) applied to sea-level-equivalent core work
            if eng.healthy and eng.started and has_fuel:
                # Idle minimum fuel floor plus thrust-proportional burn
                mdot = max(
                    (eng.spec.idle_thrust_sl_n * eng.spec.sfc_kg_per_n_h) / 3600.0,
                    (raw_sl_thrust * lapse * eng.spec.sfc_kg_per_n_h) / 3600.0,
                )
            else:
                mdot = 0.0
            eng.fuel_flow_kg_s = mdot
            fuel_step_kg += mdot * dt
            out_thrust[name] = net_thrust

        burned = min(self.fuel_kg, fuel_step_kg)
        self.fuel_kg -= burned
        self.total_fuel_burned_kg += burned
        return out_thrust

    def summary(self) -> dict:
        return {
            "total_thrust_n": sum(e.thrust_n for e in self.engines.values()),
            "total_fuel_flow_kg_s": sum(e.fuel_flow_kg_s for e in self.engines.values()),
            "fuel_remaining_kg": self.fuel_kg,
            "fuel_burned_kg": self.total_fuel_burned_kg,
            "per_engine": {
                name: {
                    "model": e.spec.model,
                    "spool_norm": round(e.spool_norm, 4),
                    "thrust_n": round(e.thrust_n, 2),
                    "fuel_flow_kg_s": round(e.fuel_flow_kg_s, 5),
                    "healthy": e.healthy,
                }
                for name, e in self.engines.items()
            },
        }
