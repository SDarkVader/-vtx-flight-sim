extends SceneTree
## Pass pinned-world Phantom / Argon-Harpie / Ricochet fixture paths as three arguments.

const VehicleTransport = preload("res://runtime/vehicle_transport.gd")
const RUNTIME := "117168863cd5dd8c0ab3f063ffed828ded43bd03bb744ac468acdf8c2cdc8457"
const STOCK := {
	"active": false, "paused": false, "run_id": null, "authority": "manual", "mode": "inspection",
	"runtime_source_sha256": RUNTIME, "runtime_hash_scheme": "vtx-python-tree-at-import-v1",
}

class Cockpit extends "res://main.gd":
	func _ready() -> void:
		bridge.select_scenario("playgrounds")
		bridge.runtime_identity = {"runtime_source_sha256": RUNTIME}
		bridge._ready = true
		add_child(bridge)
		bridge.set_process(false)
		bridge.view_received.connect(on_measured_view)
		bridge.session_command_finished.connect(on_session_command_finished)
		world.free()
		add_child(aircraft)
		add_child(camera)
		create_hud()
		world_ready = true
		set_process(false)

	func road_asset_root() -> String:
		return ProjectSettings.globalize_path("res://../public/assets").simplify_path()

var _failures := 0
var _observed := {}


func _initialize() -> void:
	run.call_deferred()


func check(passed: bool, label: String) -> void:
	if not passed:
		_failures += 1
		push_error(label)


func load_json(path: String) -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string(path))


func expect_banner(app: Cockpit, step: String, text: String, tooltip := "") -> void:
	var label := app.road_vehicle_identity
	_observed[step] = {"banner": label.text, "tooltip": label.tooltip_text, "flight_ready": app.flight_ready}
	check(label.text == text and label.tooltip_text == tooltip, "%s banner should be %s; got %s" % [step, text, label.text])


func accept_boat(transport: Node, source: Dictionary, generation: int, valid_geometry := true) -> String:
	var boat: Dictionary = source.boat
	transport.family = "ricochet"
	transport._boat_id = boat.id
	transport._profile = boat.profile_id
	transport._model_xml = boat.configuration.model_xml_sha256
	transport._model = source.boat_model if valid_geometry else {}
	transport._generation = generation
	return transport._adopt_boat({"schema": "vtx-harbour-fleet-public-v1", "selectedId": boat.id,
		"generation": generation, "t_s": 0.0, "boats": [boat]})


func run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 3:
		push_error("Pass fixtures for the pinned Phantom pose, Argon/Harpie poses, and the Ricochet fixture folder.")
		quit(2)
		return
	var phantom_data := load_json(args[0])
	var aircraft_data := load_json(args[1])
	var planing := load_json(args[2].path_join("ricochet-airport.json"))
	var hydrofoil := load_json(args[2].path_join("ricochet-marina.json"))
	var world: Dictionary = aircraft_data.harpie.environment
	check(phantom_data.world_sha256 == world.displayed_world_sha256 and planing.world_fingerprint == world.displayed_world_sha256
		and hydrofoil.world_fingerprint == world.displayed_world_sha256, "All pose fixtures refer to the exact Road world")
	var app := Cockpit.new()
	var surface := SubViewport.new()
	surface.size = Vector2i(1920, 1080)
	root.add_child(surface)
	surface.add_child(app)
	var transport := VehicleTransport.new()
	app.bridge.add_child(transport)
	app.bridge._vehicles = transport
	transport._world = world
	transport.snapshot.connect(app.bridge._on_vehicle_snapshot)
	transport.operation_finished.connect(app.bridge._on_vehicle_finished)
	var phantom := STOCK.duplicate()
	phantom.merge({"environment": world, "inspection_selection_known": true, "rendering_truth": phantom_data.rendering_truth})
	var r6 := STOCK.duplicate()
	r6.merge({"environment": world, "inspection_selection_known": false, "rendering_truth": aircraft_data.r6.rendering_truth,
		"observation": {"configuration": {"airframe_variant": "r6"}}})
	expect_banner(app, "before selection", "No aircraft selected")
	app.bridge._stock_variant = "r6"
	app.bridge._stock_unselected = true
	app.bridge._accept_snapshot(JSON.stringify(r6).to_utf8_buffer(), Time.get_ticks_msec(), false)
	expect_banner(app, "unselected", "No aircraft selected")
	app.bridge._on_stock_selected("phantom", phantom)
	expect_banner(app, "Phantom", "Phantom A10-D")
	check(app.flight_ready, "Verified Phantom pose reaches readiness")
	r6.inspection_selection_known = true
	app.bridge._on_stock_selected("r6", r6)
	expect_banner(app, "Argon", "Argon R6")
	check(app.flight_ready, "Verified Argon pose reaches readiness")
	transport.family = "harpie"
	check(transport._adopt_harpie(aircraft_data.harpie).is_empty(), "Transport confirms the pinned Harpie study")
	expect_banner(app, "Harpie", "Harpie")
	check(app.flight_ready, "Verified Harpie pose reaches readiness")

	check(accept_boat(transport, planing, 1, false).is_empty(), "Confirmed ferry selection can outpace model availability")
	expect_banner(app, "geometry unavailable", "Vehicle unavailable")
	check(not app.flight_ready, "Corrupt local geometry cannot report an adopted vehicle")
	check(accept_boat(transport, planing, 1).is_empty(), "Transport confirms the planing model")
	expect_banner(app, "planing repaired", "Ricochet RC-01P-1", planing.boat.model_name)
	check(app.flight_ready, "A valid same-family packet retries local model adoption")
	check(accept_boat(transport, hydrofoil, 2).is_empty(), "Transport confirms the hydrofoil model")
	expect_banner(app, "hydrofoil", "Ricochet RC-01H-1", hydrofoil.boat.model_name)
	check(app.flight_ready, "Verified hydrofoil pose reaches readiness")
	var mislabeled := hydrofoil.duplicate()
	mislabeled.boat = hydrofoil.boat.duplicate()
	mislabeled.boat.model_name = planing.boat.model_name
	check(accept_boat(transport, mislabeled, 2).is_empty(), "A valid boat pose can carry conflicting display metadata")
	expect_banner(app, "conflicting name", "Ricochet profile unavailable")
	check(accept_boat(transport, hydrofoil, 2).is_empty(), "Fresh verified metadata restores the banner")
	app.begin_flight_command("vehicle/select")
	expect_banner(app, "pending", "Ricochet RC-01H-1", hydrofoil.boat.model_name)
	transport._finish("vehicle/select", "Vehicle request failed (HTTP 409). The previous selection remains available.")
	expect_banner(app, "rejected", "Ricochet RC-01H-1", hydrofoil.boat.model_name)
	check(app.flight_command.is_empty(), "The rejected selection completes without changing the displayed vehicle")
	transport._clear()
	app.bridge._on_stock_selected("phantom", phantom)
	expect_banner(app, "return to Phantom", "Phantom A10-D")
	check(app.flight_ready, "Returning to Phantom adopts the original pinned model")
	print(JSON.stringify({"failures": _failures, "observed": _observed}))
	root.remove_child(surface)
	surface.free()
	quit(0 if _failures == 0 else 1)
