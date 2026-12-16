extends RefCounted
## Keyboard action IDs are part of the saved profiles. Describe their actual
## destinations in the mixer without renaming an ID or combining two keys.

const GROUPS := {
	"r6": ["Fan mixing", "Power and cabin"],
	"harpie": ["Suit control", "Posture"],
	"ricochet": ["Helm", "Propulsion"],
	"habilis": ["Pump jet and trim", "Dive systems"],
	"nevaldi-nv001": ["Drive and lift", "Mode and cut-offs"],
}
# First action in a row → title, logical controller, tooltip, compact HUD label.
const ROWS := {
	"nevaldi-nv001": {
		"collective_up": ["Drive / surge + −", "RT / LT", "Adjust road drive or hover surge. The brake remains independent.", "Drive"],
		"boost_up": ["Hover lift + −", "RB / LB", "Raise or lower lift. You can set this before entering hover.", "Lift"],
		"pods_vertical": ["Fine steer left / right", "D-pad up / down", "Apply 10% steering or hover yaw before sensitivity. Release to return to neutral.", "Fine steer"],
		"wheel_drive": ["Brake", "Right stick back", "Hold to brake independently of drive or lift.", "Brake"],
		"pitch_up": ["Drive / brake or pitch", "Left stick back / forward", "Road keys apply full drive while held or brake. Push the stick forward to brake. In hover both control pitch.", "Drive / pitch"],
		"roll_left": ["Road steer / hover roll", "Left stick left / right", "Steer on the road or bank in hover.", "Steer / roll"],
		"yaw_left": ["Road steer / hover yaw", "Right stick left / right", "Steer on the road or turn in hover.", "Steer / yaw"],
		"legs": ["Road / hover", "A", "Switch modes without resetting the drive and lift settings.", "Mode"],
		"brakes": ["Cut drive", "D-pad right", "Set drive to zero. Leave lift and brake unchanged.", "Drive cut"],
		"airbrake": ["Cut drive and lift", "Hold B (½ s)", "Zero drive and lift together.", "Cut both"],
	},
	"habilis": {
		"collective_up": ["Thrust + −", "RT / LT", "Adjust signed pump jet thrust through zero into reverse.", "Thrust"],
		"boost_up": ["Ballast fill / drain", "RB / LB", "Trim ballast between 0 and 90 L. Use the cockpit for 0.01 L steps.", "Ballast"],
		"pitch_up": ["Pitch up / down", "Left stick back / forward", "Raise or lower the nose in the water.", "Pitch"],
		"roll_left": ["Roll left / right", "Left stick left / right", "Bank the hull.", "Roll"],
		"yaw_left": ["Steer left / right", "Right stick left / right", "Turn the hull.", "Steer"],
		"legs": ["Dive / skim", "A", "Switch between submerged and surface operation.", "Dive / skim"],
		"pods_vertical": ["Wings deploy / sweep", "D-pad up / down", "Select deployed or swept wings. Separate surface overrides remain available.", "Wings"],
		"deploy_wings": ["Overboost", "X", "Toggle the pump jet boost request within the remaining power budget.", "Boost"],
		"stow_wings": ["Auto wing sweep", "D-pad left", "Return wing sweep to automatic.", "Auto wings"],
		"brakes": ["Cut thrust", "D-pad right", "Set signed thrust to zero. The gyro and servos remain powered.", "Cut"],
		"airbrake": ["Cut thrust · alternate", "Hold B (½ s)", "Alternate control for zero pump jet thrust.", "Cut"],
		"manual_collective": ["Gyro mode", "Press right stick", "Cycle lock, sport, free-roll and off.", "Gyro"],
	},
	"r6": {
		"collective_up": ["Fan collective + −", "RT / LT", "Change collective on all fans or the direct fan selection.", "Collective"],
		"boost_up": ["Direct fan governor + −", "RB / LB", "Adjust engine demand in direct fan mode. Bumpers turn in mixed mode.", "Governor"],
		"pitch_up": ["Pitch / direct fan tilt", "Left stick back / forward", "Mix pitch or tilt the selected fans.", "Pitch"],
		"roll_left": ["Roll / direct fan tilt", "Left stick left / right", "Mix roll or tilt the selected fans.", "Roll"],
		"yaw_left": ["Turn / cabin yaw", "LB / RB · direct right stick", "Turn in mixed mode. In direct fan mode turn the cabin.", "Turn"],
		"legs": ["Cabin levelling", "A", "Toggle cabin levelling.", "Level"],
		"deploy_wings": ["Engine on / off", "X", "Toggle engine power.", "Engine"],
		"airbrake": ["Feather fans", "Hold B (½ s)", "Cut the engine and zero all four collective targets.", "Feather"],
	},
	"harpie": {
		"collective_up": ["Throttle + −", "RT / LT", "Adjust suit throttle.", "Throttle"],
		"pitch_up": ["Pitch up / down", "Left stick back / forward", "Command pitch.", "Pitch"],
		"roll_left": ["Roll left / right", "Left stick left / right", "Command roll.", "Roll"],
		"yaw_left": ["Yaw left / right", "Right stick left / right", "Command yaw.", "Yaw"],
		"legs": ["Cycle posture", "A", "Cycle standing, swan dive and prone.", "Posture"],
		"pods_vertical": ["Stand / prone", "D-pad up / down", "Select standing or prone directly.", "Stand / prone"],
		"airbrake": ["Centre axes", "Hold B (½ s)", "Centre pitch, roll and yaw.", "Centre"],
		"manual_collective": ["Centre axes · alternate", "Press right stick", "Centre pitch, roll and yaw.", "Centre"],
	},
	"ricochet": {
		"collective_up": ["Throttle + −", "RT / LT", "Change propulsion demand.", "Throttle"],
		"boost_up": ["Differential thrust + −", "RB / LB", "Adjust port and starboard thrust bias.", "Thrust bias"],
		"pitch_up": ["Elevator up / down", "Left stick back / forward", "Move the elevator within the selected hull limits.", "Elevator"],
		"roll_left": ["Ailerons left / right", "Left stick left / right", "Move the ailerons within the selected hull limits.", "Ailerons"],
		"yaw_left": ["Rudder left / right", "Right stick left / right", "Steer with the rudder.", "Rudder"],
		"legs": ["Reverse bucket", "A", "Toggle the reverse bucket.", "Reverse"],
		"brakes": ["Cut throttle", "D-pad right", "Set throttle to zero.", "Cut"],
		"airbrake": ["Cut throttle · alternate", "Hold B (½ s)", "Alternate control for zero throttle.", "Cut"],
	},
}


static func row(family: String, first: String) -> Array:
	return ROWS.get(family, {}).get(first, [])


static func unused(family: String, first: String) -> bool:
	return ROWS.has(family) and not ROWS[family].has(first)
