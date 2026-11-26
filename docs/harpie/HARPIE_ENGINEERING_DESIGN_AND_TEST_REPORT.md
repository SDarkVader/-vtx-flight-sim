# Harpie Northwest Cirque flight study

The Zipline Harpie concept completed a virtual cliff release, vectored-thrust pullout and level hold on the surveyed Northwest Cirque in calm air, headwind and crosswind with a gust. The single-booster fault run hit terrain before achieving level flight. The study uses offline MuJoCo 3.17.0 at 400 Hz.

## Flight results

Each case used the same 113 kg deployed-wing model and an initial 4.0 m/s airborne release 1.75 m past the ledge edge. The speed and initial position are test inputs. Ledge standing was exercised independently with the boosters off. Standing contact settled over one second, with 1,105.57 N of support, 2.58 N of buoyancy and a 0.002 N force-balance residual.

| Surveyed condition | Settled level hold | Minimum COM clearance | Outcome |
|---|---:|---:|---|
| Calm | 22.0 s | 31.34 m | Level hold, no terrain contact |
| 10 m/s headwind | 22.3 s | 31.01 m | Level hold, no terrain contact |
| 8 m/s crosswind with lateral and downward gust | 21.9 s | 31.34 m | Level hold, no terrain contact |
| Right booster out at 6.0 s | 0.0 s | 0.61 m | Terrain contact at 26.91 s |

The level-flight gate requires five settled seconds, altitude standard deviation at most 8 m, absolute vertical speed at most 3 m/s, flight-path angle at most 4°, roll at most 5° for these cases, complete clearance coverage and zero terrain contact. Passing cases averaged 53.14–53.47 m/s airspeed during the level hold and peaked at 2.71–2.94 g in this simulation. Clearance is the altitude of the model's center of mass above the highest modelled collision surface directly below it. The solver checks terrain contact against the full aircraft geometry. The failed case illustrates why both measurements matter.

In the fault run, yaw rotated 39° in the first second after the right booster went out. The surviving booster's yaw moment retained the same sign across the tested gimbal range. It produced 37.4 N·m of residual yaw at the nominal pullout gimbal pitch, maximum opposing yaw and 340 N of thrust. Two fault-aware throttle probes also hit terrain. Cutting both boosters in a diagnostic run avoided contact for 35 seconds and ended in descent. Engine-out level flight remains open.

## Scene and controller

The surveyed environment is 'vaderland-33-nw-cirque-stage', version '33.1-cirque-2', from source 'b427ca8'. It places the 14 × 14 m ledge at East −6,954 m, North 6,417 m and 2,177.00 m MSL. The dry finish is 174.55 m MSL, a relief of 2,002.45 m. The scene includes the full 801 × 801 survey and 1,905 local obstacle colliders in the recorded Cirque bounds. The compiled heightfield matches the source elevations within 0.17 mm. The airframe controller uses air-relative flight-path angle for the pullout and ground-relative vertical velocity to confirm that descent has stopped. [MuJoCo heightfield reference](https://mujoco.readthedocs.io/en/stable/XMLreference.html#asset-hfield)

The inherited four-pod Mk-II runs on its separately identified synthetic regression cliffs. The 3,000 m fixture is synthetic. Surveyed sites with 3,000 m of clear drop and the powered route through to the dry finish remain open.

## Concept geometry and modeling assumptions

| Item | Simulation evidence |
|---|---|
| Deployed wings | 3.6 m span, 1.9 m² reference area |
| Propulsion | Two virtual dorsal boosters, each modelled at 800 N sea-level thrust |
| Total mass | 85 kg reference pilot, 24 kg dry equipment and 4 kg virtual fuel |
| Mass distribution | Analytical and MuJoCo standing center of mass agree to floating-point precision. Standing and prone pitch inertia are 17.10 and 17.27 kg·m². |
| Standing nozzle clearance | 0.513 m at neutral above the boot datum |
| Rig detail | Dorsal trolley and harness geometry, forearm control unit, recovery pack and beacon markers |

The concept's 28 kg is an equipment allocation in the simulation. For comparison, the manufacturer rates the JetCat P550-PRO at 550 N and 4.9 kg, below the concept's 600 N minimum per booster. An example in the requested thrust range is 900 N at 12 kg, so a pair alone consumes 24 kg of the allocation before the rest of the modeled equipment. The virtual booster mass, gimbal and spool response remain engineering assumptions. [JetCat datasheet](https://www.jetcat.de/jetcat/anleitungen/P550-PRO-Datasheet.pdf) · [900 N manufacturer datasheet](https://www.pbs.cz/getmedia/d3f975c7-1bb0-4588-8900-85422ab594be/PBS-Data-Sheet-PBS-TJ80-EN.pdf.aspx?ext=.pdf)

A 14-segment reference operator, buoyancy and the body Munk couple are included. The longitudinal estimate gives 30.72 m/s for 1 g wing-only stall speed and a 27.8 mm forward neutral-point shift from the Munk term. Its simplified best lift-to-drag estimate is 5.69 against the concept target of roughly 3.8. The simulation still needs measured aero data and installed component response for calibration. The load flags use game-study thresholds. NASA's human acceleration requirements depend on support, direction, duration and mission context. [de Leva segment inertias](https://pubmed.ncbi.nlm.nih.gov/8872282/) · [Munk NACA report](https://ntrs.nasa.gov/citations/19930091249) · [NASA human-system standard](https://standards.nasa.gov/node/237)

A rigid-panel fold screen tested 88 poses. A pose with 0.882 m width cleared the suit, but required a 1.239 m fore–aft envelope that conflicts with the illustrated pack. The exported asset represents deployed flight. Compact fold geometry, dynamic zipline release, chute deployment and landing remain open.

## Reproduce

Use the repository's pinned Python environment and an unused output directory outside the checkout. The runner writes the concept and historical Mk-II XML files, hashes, full surveyed trajectories at 10 Hz, collision outcomes and the synthetic regression matrix.

~~~powershell
$env:PYTHONPATH = (Join-Path (Get-Location) 'src')
python -B tools/harpie/run_harpie_flight_study.py --output-dir C:/path/to/new-harpie-results
python -B -m pytest -q -p no:cacheprovider tests/test_harpie_system.py
~~~

The offline module is 'src/harpie_study'. It sits outside the pinned runtime source tree, so existing Phantom identity and checkpoint tests can use the original runtime fingerprint. The Antigravity XML and JSON under 'assets/derived/harpie_mk2' and 'evidence/harpie' are the historical inputs. The archived HARPY 01 engineering pack has SHA-256 '709262492d6e3381d511e32dd42c620e5aa868c4c3360209f652e050ebf41d7e'. Its four-skid preview remains a separate inspection case.
