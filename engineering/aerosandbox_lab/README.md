# VTX engineering laboratory — AeroSandbox canard v1

Isolated experiment based on VTX main b6e08adb857526febd8306fe54939aa9719d8fd4. No live simulator, deployment, API calls, or promotion. The laboratory branch excludes itself from the inherited push-triggered simulator regression/preview pipeline; main is unchanged. Do not merge this branch's workflow isolation change into main as part of a component promotion.

## Component
Synthetic rectangular NACA 0009 canard, span 0.58 m, area 0.278 m², chord area/span. Geometry is derived from the A10 handover, blob b797feb549ef1a909afe4088e01328bb83302ccd. Rectangular planform is an assumption; not an exact CAD reconstruction.

## Experiment
Python 3.11, AeroSandbox 4.2.10. GitHub Actions installs dependencies on a temporary runner and executes the same 2D section-polar interpolation against an invented fixture and then AeroSandbox/NeuralFoil. The receipt records 36 grid conditions, 24 withheld conditions, error gates, reference provenance, and versions. Outside-domain queries are rejected. Fixture and solver-reference receipts are never interchangeable. Holdout accuracy measures interpolation fidelity to the chosen reference, not physical accuracy. The confidence values are recorded where supplied, not yet an acceptance gate.

See the Actions run summary and download the vtx-canard-calibration-evidence artifact (30-day retention). The initial experiment runs on branch pushes, independent of Vercel.

## Next gates
Finite-span aerodynamic model with explicit moment reference and coordinate transform; compare against VTX surface forces; isolated MuJoCo force/hinge response and runtime timing; owner review. No runtime or existing vehicle changes in this experiment. No OpenAI API key needed for this first deterministic stage. A future agent can orchestrate bounded test calls and interpret the resulting receipts, without synthesizing numerical evidence or auto-promoting components.

Repository continuity snapshot is historical; no access to or changes in the owner's local checkout during this cloud experiment.
