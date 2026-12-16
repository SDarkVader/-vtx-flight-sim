extends PanelContainer
## External belly lens looking vertically down in the selected aircraft’s world.

const RoadAirVehicle = preload("res://flight/road_air_vehicle.gd")
const PhantomView = preload("res://flight/phantom_view.gd")
const InstrumentStyle = preload("road_instrument_style.gd")
const PANEL_SIZE := Vector2i(246, 150)
# sensors.radar_position_m is the authored hull-belly datum. The virtual lens
# sits 15 mm below that datum and leaves the sensor and physics model untouched.
const BELLY_LENS := Vector3(0.0, 0.0, 0.17 - 0.015)

# The R6 turbine heat shield starts at z=0.225 in the connected airframe.
# A virtual lens below it is clear of the gear at full compression.
const ARGON_LENS := Vector3(0.0, 0.0, 0.210)
var title := Label.new()
var _viewport := SubViewport.new()
var _camera := Camera3D.new()
var _picture := TextureRect.new()
var _aim := Label.new()
var _waiting := Label.new()
var _readout := Label.new()
var _enabled := false
var _eligible := false
var _has_world := false
var _nose := Vector3.RIGHT


func _ready() -> void:
	name = "PhantomDownwardView"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	size_flags_horizontal = Control.SIZE_SHRINK_END
	add_theme_stylebox_override("panel", InstrumentStyle.rule(Color("#101d28")))
	var rows := VBoxContainer.new()
	rows.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rows.add_theme_constant_override("separation", 3)
	add_child(rows)
	title.text = "Phantom belly view"
	title.add_theme_font_override("font", InstrumentStyle.DISPLAY)
	title.add_theme_font_size_override("font_size", 12)
	rows.add_child(title)

	var image_area := ColorRect.new()
	image_area.color = Color("#182833")
	image_area.mouse_filter = Control.MOUSE_FILTER_IGNORE
	image_area.custom_minimum_size = Vector2(PANEL_SIZE)
	rows.add_child(image_area)
	_picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	image_area.add_child(_picture)
	_picture.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	_viewport.name = "BellyViewport"
	_viewport.size = PANEL_SIZE * 3
	_picture.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	_viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA
	_viewport.disable_3d = true
	_viewport.gui_disable_input = true
	_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(_viewport)
	_picture.texture = _viewport.get_texture()
	_camera.name = "BellyCamera"
	_camera.fov = 68.0
	_camera.near = 0.025
	_camera.far = 6000.0
	_camera.set_cull_mask_value(PhantomView.AIRFRAME_RENDER_LAYER, false)
	_viewport.add_child(_camera)
	_camera.make_current()

	_aim.text = "+"
	_aim.add_theme_font_size_override("font_size", 18)
	_aim.add_theme_color_override("font_color", Color("#d4f66a"))
	_aim.add_theme_color_override("font_outline_color", Color("#101515"))
	_aim.add_theme_constant_override("outline_size", 4)
	_center_label(image_area, _aim)
	_waiting.text = "Waiting for current telemetry"
	_waiting.add_theme_font_size_override("font_size", 11)
	_center_label(image_area, _waiting)
	_readout.add_theme_font_size_override("font_size", 11)
	rows.add_child(_readout)
	visibility_changed.connect(_visibility_changed)
	_sync_visibility()


func mount_world(shared_world: World3D) -> void:
	if _viewport.world_3d == shared_world and _has_world:
		return
	_suspend_rendering()
	_viewport.world_3d = shared_world
	_has_world = shared_world != null


func set_enabled(enabled: bool) -> void:
	if _enabled == enabled:
		return
	_enabled = enabled
	_sync_visibility()


func present(actor: Node3D, view: Dictionary, enabled: bool, fresh: bool) -> void:
	var argon: bool = is_instance_valid(actor) and actor is RoadAirVehicle and actor.family == "r6" and actor.asset_sha256 == RoadAirVehicle.R6_DISPLAY_SHA
	_eligible = enabled and is_instance_valid(actor) and (actor is PhantomView or argon) and actor.is_visible_in_tree()
	_sync_visibility()
	if not is_visible_in_tree():
		return
	title.text = "Argon belly view" if argon else "Phantom belly view"
	if not _has_world or not fresh or not actor.pose_ready or not _aim_camera(actor.global_transform, argon):
		_suspend_rendering()
		return
	var observation: Variant = view.get("observation")
	_update_readout(observation if observation is Dictionary else {})
	if _viewport.render_target_update_mode == SubViewport.UPDATE_DISABLED:
		_viewport.disable_3d = false
		_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		_picture.show()
		_aim.show()
		_waiting.hide()


func _aim_camera(body_pose: Transform3D, argon := false) -> bool:
	if not body_pose.is_finite():
		return false
	var nose := (-body_pose.basis.y if argon else body_pose.basis.x).slide(Vector3.UP)
	if nose.length_squared() >= 0.0001:
		_nose = nose.normalized()
	var origin := body_pose * (ARGON_LENS if argon else BELLY_LENS)
	_camera.global_position = origin
	_camera.global_basis = Basis.looking_at(Vector3.DOWN, _nose)
	return true


func _visibility_changed() -> void:
	if not is_visible_in_tree():
		_suspend_rendering()


func _sync_visibility() -> void:
	visible = _enabled and _eligible
	if not _eligible:
		_nose = Vector3.RIGHT
	if not visible:
		_suspend_rendering()


func _suspend_rendering() -> void:
	if _viewport.render_target_update_mode != SubViewport.UPDATE_DISABLED:
		_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
		_viewport.disable_3d = true
	if not _picture.visible:
		return
	_picture.hide()
	_aim.hide()
	_waiting.show()
	_update_readout({})


func _update_readout(observation: Dictionary) -> void:
	var velocity: Variant = observation.get("velocity_world_m_s", observation.get("gnss_velocity_mps"))
	var rate: Variant = velocity[2] if velocity is Array and velocity.size() >= 3 else null
	_readout.text = "Radar height %s  ·  V/S %s" % [
		_units(observation.get("radar_altimeter_m", observation.get("radar_clearance_m")), "m"), _units(rate, "m/s", true)]


static func _units(value: Variant, unit: String, signed := false) -> String:
	if not (value is float or value is int) or not is_finite(float(value)):
		return "—"
	return ("%+.2f %s" if signed else "%.2f %s") % [value, unit]


static func _center_label(parent: Control, label: Label) -> void:
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	parent.add_child(label)
	label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
