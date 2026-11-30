# Harpie Documentation & Engineering Index (`Harpie` Branch)

This directory contains the engineering specifications, verification reports, and showcase media for the **Harpie** vectored-thrust wearable flying-wing aircraft on the `Harpie` branch.

## Canonical Pinned Model (`harpie-vaderland-r1-20261130`)

- **[Harpie Vaderland Pinned Model & 400 Hz City Flight Simulator](HARPIE_VADERLAND_MODEL_AND_CITY_FLIGHT.md)** — Canonical sculpted Blender 5.2 + MuJoCo MJCF + Godot/Vaderland GLB asset (`113.000 kg`, `21` bodies, `19` internal DOFs, `8` multi-layer PBR material sets), 10-scenario physics audit, SHA-256 pins ([`inputs/harpie_pinned_model.json`](../../inputs/harpie_pinned_model.json)), and 400 Hz Takeoff → Transition → City Flight simulator.
- **[Harpie Foot-Centred Rotation Diagnostic SSOT](HARPIE_FOOT_ROTATION_SSOT.md)** — Single Source of Truth proving CPU MuJoCo `3.17.0` rotates free-flight Harpie strictly about `subtree_com` (`1.99e-15 m` rigid RK4 ICR error) rather than the foot-sole root datum (`xpos = [0, 0, 0]`), with downstream Blender/GLB/client pivot contracts.

## Prior Harpie Engineering Studies & Component Bench

- **[Harpie Northwest Cirque Flight Study](HARPIE_ENGINEERING_DESIGN_AND_TEST_REPORT.md)** — Surveyed `801 × 801` Northwest Cirque 400 Hz cliff-launch, pullout, crosswind/gust, and single-booster fault study.
- **[Component Construction & Ratings](COMPONENT_CONSTRUCTION.md)** — Calibrated unilateral tensile links, folding-wing latch requirements, cable release, and recovery parachute engineering notes.

## Media Gallery (`docs/harpie/media/`)

- [`harpie_city_flight_showcase.mp4`](media/harpie_city_flight_showcase.mp4) & [`harpie_city_flight_keyframes.png`](media/harpie_city_flight_keyframes.png) — 400 Hz Takeoff → Transition → City Flight showcase with telemetry HUD.
- [`harpie_vaderland_turntable.mp4`](media/harpie_vaderland_turntable.mp4) & [`harpie_vaderland_turntable_keyframes.png`](media/harpie_vaderland_turntable_keyframes.png) — 360° Filament PBR turntable, joint sweep, and collider inspection.
- [`render_details_grid.jpg`](media/render_details_grid.jpg), [`six_view_inspection_sheet.jpg`](media/six_view_inspection_sheet.jpg), [`wireframe_and_uv_sheet.jpg`](media/wireframe_and_uv_sheet.jpg), [`blender_diag_sheet.jpg`](media/blender_diag_sheet.jpg), [`harpie_vaderland_scenarios.png`](media/harpie_vaderland_scenarios.png).
