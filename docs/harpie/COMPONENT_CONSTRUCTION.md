# VTX Engineering component construction

The Engineering workbench extends the existing VTX Engineering Inspection site. Open it from the workspace navigation or from a vehicle in the inspector. The first test environment is a guided mass with four named mounting sites and manually releasable tensile links. The inspected vehicle supplies context for the session. The rig on the bench has its own model identity and uses an independent offline MuJoCo instance.

## Build and test a model

- **Guided.** Load the labelled solver demonstration to see two links carry load and release at different times. To test a measured link, enter both mounting sites, the unloaded length, calibrated stiffness and damping, the applicable tensile limit and its evidence. The result shows peak tension, the first limit exceedance and the release state.
- **Advanced.** Edit or export the same assembly JSON, keep all components on explicit anchors, and inspect every force sample and the model and input hashes. The standalone runner accepts a user-authored MuJoCo MJCF with its own fixtures, masses, joints and starting state. A completed run with a limit exceedance retains its receipt.
- **Component record.** Keep the exact supplier identifier and drawing revision, material and process, mass properties, anchor frames, moving axes and travel, rating type and conditions, and the test evidence that supplies each force law. A component with unresolved data can be inspected in the library. Its unknown properties stay blank until the assembly has evidence for them.

The tensile link applies equal and opposite forces at the exact solver sites. It carries tension after its unloaded length is exceeded and stops adding force at the specified release step. An exceeded load remains visible in the result. This law needs calibrated axial measurements. A supplier load rating does not supply an axial stiffness, damping or release delay.

## Hardware and structures to model

| Mechanism | Existing parts and evidence | Build the simulator component |
|---|---|---|
| Compact wing and deployed lock | The DHV-tested A.I.R. Atos has carbon rigid wings and folding ribs, with a published 90–150 kg flying mass and 80 km/h VNE for that aircraft. The HexPly 8552 IM7 woven data supplies material-specific cured ply thickness and density. Volz's DA 30-HT-D documents 36 N·m at 115°/s, 64 N·m peak, and a separate degraded mode. Ganter's GN 214.6 uses an AISI 303 pin and AISI 304 pawls. Its 8 mm size lists 35 kN approximate double-shear breaking strength in the published test configuration. [Atos test](https://service.dhv.de/db1/technictestreport1.php?fieldname=&fieldvalue=2780&lang=EN&nopr=1&printtemplatesetid=-2) · [Hexcel data](https://www.hexcel.com/wp-content/uploads/2025/12/HexPly_8552_eu_DataSheet1.pdf) · [Volz datasheet](https://www.volz-servos.com/fileadmin/user_upload/Downloads/Datasheets/DA-30-HT_Duplex_Datasheet_Rev_F.pdf) · [Ganter pin](https://www.ganternorm.com/en/products/product-family/Stainless-Steel/GN-214.6-Locking-Pins-Stainless-Steel-with-Axial-Lock-Pawl) | Design a segmented wing with a separate actuator and positive deployed lock. Derive the pivot axes, panel mass properties and clearance from CAD. Get actuator speed under load, stop and lock contact behavior, and hinge moment and panel deflection from fixture tests. Measure aerodynamic forces through intermediate positions. The pin breaking figure is a bench reference for that pin and load direction. The complete lock and fittings need their own allowable load. |
| Cable carriage and commanded release | Petzl's TRAC GUIDE LT trolley lists an aluminium body, stainless steel sheaves and nylon parts, 9–13 mm cable, 25 m/s maximum speed, and 1.4 kN working load in the technical notice. Its connector stays closed in use. The Tost E 85 aerospace tow release documents a 14.1 kN maximum cable load and manual release for its aircraft application. [Petzl product](https://www.petzl.com/INT/en/Operators/Pulleys/TRAC-GUIDE-LT) · [Petzl technical notice](https://media.petzl.com/sfc/servlet.shepherd/version/download/068Tx00000CT8rJIAT) · [Tost E 85](https://www.tost.de/katalog/e-85-series/?lang=en) | Model the carriage and closed load path separately from the release interface. Record attachment frames, force versus extension and speed, release delay versus load and direction, and the resulting separation. Use the tensile link for the measured axial load path. A dynamic Harpie release needs a matched carriage, lock and harness as an assembly. |
| Emergency recovery | Ozone's Angel SQ family uses Porcher PN9 fabric and Cousin Dyneema lines. The SQ v2 120 report lists a 120 kg maximum flying mass, 3.59 s opening and 5.47 m/s calculated descent. Its 40 m/s opening-shock strength test used a 110.15 kg corrected mass. [Ozone materials](https://flyozone.com/speed/products/reserves/angel-sq) · [Laboratory test](https://para-test.com/storage/app/media/certificates/ozone-gliders-ltd/parachute/angel-sq-v2-120/EP_285-2019_Test_AngelZSQ_v2_120_p.pdf) | Build distinct extraction, line stretch, inflation and steady descent states. Use the actual canopy and riser attachments. Derive time-dependent drag area and opening load from matching instrumented tests. Published opening time and settled descent can serve as reference checks for that system and test envelope. Harpie's release and descent envelope requires its own evidence. [NASA load and inflation reconstruction](https://ntrs.nasa.gov/citations/20130010409) |

The folding screen of the deployed Harpie wing reached 0.882 m width with 1.239 m depth. The compact pack requires different segmented geometry. The tested Harpie also exceeded 40 m/s in the modeled pullout, so the cited paragliding reserve's shock test cannot establish suitability for Harpie's complete envelope.

## Run the local workbench

Run the local server with the VTX repository's pinned MuJoCo environment. Give it the isolated inspection site's static directory and a separate output directory. Open the loopback URL it prints. The existing static inspector can still export assembly input where the solver is unavailable.

~~~powershell
python -B tools/harpie/serve_engineering.py --site-dist C:/path/to/inspection/dist --results C:/path/to/bench-results
~~~

For command-line use, point the runner to the bench XML or a user-authored equivalent with matching named sites, then supply its assembly JSON. Use a fresh output file.

~~~powershell
python -B tools/harpie/run_component_assembly.py --model tools/harpie/engineering_bench.xml --assembly tools/harpie/engineering_bench_demo.json --output C:/path/to/bench-results/run.json --record-loads
~~~

The initial workbench runs the tensile and release fixture with measured inputs supplied by the user or the explicitly marked synthetic demonstration. Revolute and lock components, recovery dynamics and arbitrary model import in the guided browser interface are further work. The advanced runner already accepts user-authored MJCF and multiple independent instances of the tensile link.
