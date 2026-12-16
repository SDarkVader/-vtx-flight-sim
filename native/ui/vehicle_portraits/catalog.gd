extends RefCounted
## These are model specifications, not achieved speeds or live telemetry.
## Keep numeric claims tied to the original selection's parameter file.

const MODELS := {
	"phantom": ["Phantom", "A10-D", "Road  /  VTOL"],
	"r6": ["Argon", "R6", "Rotorcraft"],
	"harpie": ["Harpie", "Flight suit", "Cliff launch"],
	"ricochet": ["Ricochet", "RC-01", "Water launch"],
	"habilis": ["Habilis", "JS  /  R0.1", "Submersible"],
	"nevaldi-nv001": ["Nevaldi", "NV-001", "Road  /  Hover"],
}

const SPECS := {
	# inputs/phantom_parameters_v1.json, phantom-fx parent of A10-B/C/D.
	"phantom": [
		["Fan diameter", "0.90 m"], ["Peak per fan motor", "490 kW"], ["Battery capacity", "80 kWh"],
		["Tyre radius", "0.55 m"], ["Per hub motor", "60 kW"], ["Nominal voltage", "800 V"],
	],
	# evidence/source/airframe_ledger_r6.json and src/vtx/aircraft.py.
	"r6": [
		["Empty mass", "816.7 kg"], ["Rotor diameter", "2.26 m"], ["Fuel capacity", "110 kg"],
		["Rotors", "4"], ["Blades per rotor", "4"], ["Shaft limit range", "10–469.8 kW"],
	],
	# src/harpie_study/components.py, harpie_zipline_concept_config().
	"harpie": [
		["Wingspan", "3.60 m"], ["Wing area", "1.90 m²"], ["Fuel load", "4 kg"],
		["Wing mass", "5.2 kg"], ["Leading edge sweep", "37°"], ["Thrust vector pitch", "±35°"],
	],
	# src/vtx/ricochet/spec_math.py, RC-01 Concept A.
	"ricochet": [
		["Design mass", "900 kg"], ["Wingspan", "9.60 m"], ["Hull beam", "1.60 m"],
		["Length", "6.80 m"], ["Design draft", "0.56 m"], ["Float spacing", "7.60 m"],
	],
	# native/runtime/vehicle_packages/habilis/src/habilis/hydro_cmg_plant.py, HabilisParams.
	"habilis": [
		["Nominal wet mass", "1,282 kg"], ["Shaft power", "320 kW"], ["Boost power", "450 kW"],
		["Hull length", "4.80 m"], ["Ballast capacity", "90 L"], ["Gyro speed", "10,000 rpm"],
	],
	# native/runtime/vehicle_packages/nevaldi/src/nevaldi/profiles.py, nv001.
	"nevaldi-nv001": [
		["Loaded mass", "300 kg"], ["Peak motor power", "260 kW"], ["Wheelbase", "2.42 m"],
		["Length", "3.40 m"], ["Peak motor torque", "980 N·m"], ["Steering limit", "±28°"],
	],
}

# Opt in only after the assembled native actor and its confirmed pose have
# been reviewed. Add the PNG source SHA-256 under the exact family key and
# place <family>.png beside this script. No substitutes or inferred filenames.
const PORTRAIT_SHA256 := {
	"r6": "c489cec367945b9acb5289d8e58c93224a78fff18a6e5e97a42ff1ffca5b2c20",
	"phantom": "d9752ee55a7ddfa7c51aa607d912c2e40c344f53b69a590513bbe38474554771",
	"harpie": "2db544b3491ca8916b57b795aece203a14ccd28ed9163d1978739b7dbe6198b4",
	"ricochet": "7ee586ff50f3f199fcffd8b0940acc8042228c33c9535edacb6715c9b8be2cb3",
	"ricochet-h1": "bebcd167ec9ace63512bda04688769c7c87865c89d444adf4c8859d5a7189fb5",
	"habilis": "64a5b061826482282c28868b8919debdf4b2d9edb2080dab501479af54777f5e",
	"nevaldi-nv001": "089ccb96916e1e4b74cb04269d527ea1b5c43d7cf73fd006b1acb107e5a2746a",
}


static func portrait(family: String, profile := "") -> Texture2D:
	if not MODELS.has(family):
		return null
	var key := "ricochet-h1" if family == "ricochet" and profile == "rc01-hydrofoil-ski-v1" else family
	if not PORTRAIT_SHA256.has(key):
		return null
	var path := "res://ui/vehicle_portraits/%s.png" % key
	# The exported pack contains imported textures. The loose source is
	# checked before export by the catalog test and in offline previews.
	if FileAccess.file_exists(path):
		if FileAccess.get_sha256(path) != PORTRAIT_SHA256[key]:
			return null
		if not FileAccess.file_exists(path + ".import"):
			var image := Image.new()
			if image.load_png_from_buffer(FileAccess.get_file_as_bytes(path)) != OK:
				return null
			image.generate_mipmaps()
			return ImageTexture.create_from_image(image)
	return load(path) as Texture2D if ResourceLoader.exists(path) else null
