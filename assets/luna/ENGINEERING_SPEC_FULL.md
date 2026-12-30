# VTX JS - Luna Engineering Specification

**Aircraft Class**: High-wing, strut-braced, single-engine tractor light aircraft (Cessna 172S / 180 hp class) with fixed tricycle landing gear and streamlined wheel pants.  
**Coordinate Frame (VTX / MuJoCo)**: `+X` forward, `+Y` left (port), `+Z` up.

---

## 1. Geometry & Dimensions

| Parameter | Value | Notes |
|---|---|---|
| **Wingspan ($b$)** | `11.00 m` | High-wing, `z = +0.68 m` above fuselage datum |
| **Mean Aerodynamic Chord (MAC)** | `1.49 m` | |
| **Reference Wing Area ($S_{\text{ref}}$)** | `16.20 m²` | |
| **Aspect Ratio ($AR$)** | `7.47` | $b^2 / S_{\text{ref}}$ |
| **Overall Length** | `8.28 m` | |
| **Main Wing Airfoil** | `NACA 2412` | Incidence `+2.5°`, Dihedral `+3.0°`, VTX-E blended winglets |
| **Horizontal Stabilizer** | `NACA 0012` | Span `3.40 m`, Incidence `-3.0°` |
| **Vertical Stabilizer** | `NACA 0012` | Height `1.58 m`, Leading-edge sweep `31°` |
| **Propeller** | `Ø1.90 m` | 2-blade radial blade-element (3 segments/blade) |
| **Landing Gear** | Wide-Track Aft Tricycle | `3.04 m` track (`y = ±1.52 m`), `2.16 m` wheelbase (`x = -0.38 m` mains, `+1.78 m` nose, `19.4%` static nose load), oleo struts & physical disc brakes |

---

## 2. Structural Materials & Mass Breakdown

### Material Properties
| Material | Density ($\text{kg/m}^3$) | $E$ ($\text{GPa}$) | $G$ ($\text{GPa}$) | Yield Strength ($\text{MPa}$) | Primary Usage |
|---|---|---|---|---|---|
| **Al 2024-T3** | 2780 | 73.1 | 28.0 | 345 | Wing/fuselage skins & main spars |
| **Al 6061-T6** | 2700 | 68.9 | 26.0 | 276 | Ribs, frames, bulkheads, strut fittings |
| **CFRP T700/Epoxy** | 1560 | 70.0 | 5.0 | 520 | Cowling, wheel pants, wingtips, control skins |
| **4130 Chromoly Steel** | 7850 | 205.0 | 80.0 | 460 | Gear legs, engine mount, wing struts |
| **Cast Acrylic / Lexan** | 1190 | 3.1 | 1.1 | 70 | Windshield & cabin glazing |
| **Al 7075-T6** | 2810 | 71.7 | 26.9 | 503 | 2-blade propeller |

### Component Mass Breakdown (Flight-Test Mass = `940.0 kg`)
Empty mass `745.0 kg` + Pilot `85.0 kg` + Fuel `110.0 kg` = **`940.0 kg`**:

| Component | Mass (kg) | $x$ (m) | $y$ (m) | $z$ (m) | $I_{xx,\text{loc}}$ | $I_{yy,\text{loc}}$ | $I_{zz,\text{loc}}$ |
|---|---|---|---|---|---|---|---|
| Fuselage Structure & Cabin | 210.0 | -0.380 | 0.0 | -0.220 | 32.0 | 260.0 | 250.0 |
| Engine & Mount (180 hp) | 145.0 | +1.750 | 0.0 | -0.080 | 12.0 | 18.0 | 18.0 |
| Propeller & Spinner | 22.0 | +2.450 | 0.0 | -0.080 | 3.8 | 1.9 | 1.9 |
| Cowling & Anti-Glare | 18.0 | +1.700 | 0.0 | -0.050 | 4.5 | 6.0 | 6.0 |
| Main Wing (NACA 2412) | 135.0 | +0.120 | 0.0 | +0.680 | 920.0 | 28.0 | 940.0 |
| Wing Struts & Fittings | 24.0 | +0.100 | 0.0 | +0.250 | 38.0 | 2.0 | 38.0 |
| Ailerons, Flaps & Wingtips | 26.0 | -0.350 | 0.0 | +0.680 | 195.0 | 4.0 | 198.0 |
| Empennage (H-Stab + V-Stab) | 42.0 | -3.550 | 0.0 | +0.350 | 18.0 | 14.0 | 22.0 |
| Main Gear & Wheel Pants | 52.0 | -0.380 | ±1.52 | -0.930 | 36.0 | 4.0 | 36.0 |
| Nose Gear & Wheel Pant | 21.0 | +1.780 | 0.0 | -0.840 | 1.5 | 2.0 | 1.2 |
| Avionics, Seats & Glazing | 50.0 | +0.145 | 0.0 | -0.250 | 8.0 | 15.0 | 15.0 |
| **Pilot (1x)** | 85.0 | +0.150 | 0.0 | -0.280 | 6.0 | 8.0 | 5.0 |
| **Fuel (Wing Tanks, 100LL)** | 110.0 | +0.050 | 0.0 | +0.660 | 220.0 | 6.0 | 224.0 |
| **Total (Calibrated Datum)** | **940.0** | **+0.040** | **0.0** | **-0.040** | — | — | — |

*(Calibrated CG target: `(x=+0.04, y=0.0, z=-0.04) m`, ~25.0% MAC, static margin ~16.5% MAC; high-wing pendulum stability with wing at `z=+0.68 m` and `3.0°` dihedral. Main gear sits `0.42 m` aft of CG (`19.4%` of `2.16 m` wheelbase), delivering rock-solid 3-wheel landing stability and crisp rotation at `54–58 kt`.)*

### Parallel-Axis Inertia Tensor (about CG, $\text{kg}\cdot\text{m}^2$)
- $I_{xx} = 1698.0\text{ kg}\cdot\text{m}^2$
- $I_{yy} = 1782.6\text{ kg}\cdot\text{m}^2$
- $I_{zz} = 2965.5\text{ kg}\cdot\text{m}^2$
- $I_{xz} = 85.8\text{ kg}\cdot\text{m}^2$ ($I_{xy} = I_{yz} = 0$)

---

## 3. Centre of Buoyancy (CB)
- **Aerostatic Buoyancy**: Displaced air volume $V_{\text{disp}} \approx 8.15\text{ m}^3$ at $\rho_{\text{air}} = 1.225\text{ kg/m}^3$ yields $F_B = \rho_{\text{air}} g V_{\text{disp}} \approx 97.9\text{ N}$ (~1.06% of aircraft weight).
- **Volume-Weighted CB**: `(x=-0.18, y=0.0, z=+0.16) m` relative to CG.
- **Buoyancy Torque**: $\boldsymbol{\tau}_B = (\mathbf{r}_{\text{CB}} - \mathbf{r}_{\text{CG}}) \times \mathbf{F}_B$, negligible (< 18 N·m pitch) compared to aerodynamic control/trim moments (~1,500–4,000 N·m).
- **Emergency Ditching (Hydrostatic)**: Cabin/wing-tank volume provides > 1.8 m³ reserve buoyancy; high-wing configuration places CB above fuselage waterline, requiring lateral wing-tip floatation or rapid egress if inverted.

---

## 4. Munk Moment & Directional/Pitch Stability
- **Analytical Max Munk (1924) / Lamb Apparent-Mass**:
  For the slender fuselage ellipsoid ($a \approx 4.14\text{ m}$, $b \approx 0.65\text{ m}$, fineness $f = a/b \approx 6.37$):
  - Longitudinal apparent-mass factor $k_1 \approx 0.045$, transverse $k_2 \approx 0.915$.
  - Destabilizing pitch/yaw Munk moment:
    $$M_{\text{Munk}} = \frac{1}{2} \rho V^2 \text{Vol}_{\text{fus}} (k_2 - k_1) \sin(2\alpha)$$
- **MuJoCo Native C Engine (`mj_addedMassForces` in `src/engine/engine_passive.c`)**:
  Computes `added_mass_torque1 = (rho * m_a * v) x v` natively for each ellipsoid geom with **zero scripted physics**.
- **Tail Stabilization**: The H-stab (`3.40 m` span, moment arm `4.59 m`) and swept V-stab (`1.58 m` height, `31°` LE sweep) overcome the unstable fuselage Munk moment to guarantee $C_{m_\alpha} = -2.13\text{ /rad} < 0$ (strong static pitch stability) and $C_{n_\beta} = +0.107\text{ /rad} > 0$ (weathercock directional stability).

---

## 5. Aerodynamics & MuJoCo Solver Configuration
- **MuJoCo Fluid Model (`mj_viscousForces`, `doc/computation/fluid.rst`)**:
  - `density="1.225"`, `viscosity="1.8e-5"`, `fluidshape="ellipsoid"`
  - Computes blunt drag ($C_{D,\text{blunt}}$), slender-body viscous drag ($C_{D,\text{slender}}$), angular drag ($C_{D,\text{ang}}$), Kutta-Joukowski lift ($C_K$), and Magnus/added-mass torque ($C_M$).
- **Solver & Integrator (`doc/computation/index.rst`)**:
  - **Timestep**: `dt = 0.0025 s` (`400 Hz`)
  - **Integrator**: `implicitfast` (recommended for stiff joint/actuator damping) or `RK4` (4th-order Runge-Kutta for high-accuracy fluid/flight dynamics without numerical damping); `implicit` for full velocity-derivative Jacobian.
  - **Constraint Solver**: `Newton` (quadratic convergence for coupled gear/contact) vs `PGS` (first-order, cheaper for many contacts).

---

## 6. Full 11-Actuator / 10-Surface Control Mappings (`specs/vtx_js_luna_controls.json`)
Every moving surface and ground effector has its own independent native MuJoCo actuator (all angles in SI radians, `+X fwd, +Y left, +Z up`):
- `aileron_l_act`, `aileron_r_act`: `[-0.384, +0.384] rad` (±22°), independent or differential coupled roll (`A/D` coupled, `Q/E` & `U/O` independent).
- `flap_l_act`, `flap_r_act`: `[-0.5236, 0.0] rad` (0° to 30° down), independent or coupled high-lift flaps (`F/V` coupled, `3/4` & `5/6` independent).
- `elevator_act`: `[-0.4363, +0.4363] rad` (±25°), pitch / rotation / flare (`W/S`).
- `rudder_act`: `[-0.4363, +0.4363] rad` (±25°), yaw coordination (`Z/C`).
- `nose_steer_act`: `[-0.4363, +0.4363] rad` (±25°), tricycle nosewheel steering (`J/L`).
- `prop_act`: `[0, 320] rad/s` velocity actuator driving the 6-segment radial blade-element propeller (`Shift/Ctrl`), synced with `throttle_lever_act`.
- `brake_l_act`, `brake_r_act`: `[-220, 0] N·m` physical wheel disc brake motors on `main_wheel_l` / `main_wheel_r` (`B` coupled, `,/.` differential).
- Plus **7 native `<equality><joint/>` kinematic linkages** driving pilot & copilot yokes (pitch + roll), left/right rudder pedals, and cockpit flap lever directly from physical surface angles.
