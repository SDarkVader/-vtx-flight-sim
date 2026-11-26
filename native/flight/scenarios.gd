extends RefCounted
## Scenes and vehicle profiles are explicit pairs. Each uses a separate private session.

const DEFAULT := "phantom-runway"
const CIRQUE := "northwest-cirque"
const CIRQUE_PHANTOM := "northwest-cirque-phantom"
const CHOICES := [DEFAULT, CIRQUE, CIRQUE_PHANTOM]
const PHANTOM := "phantom-a10d"
const HARPY := "harpy-01-cirque-experimental"
const VADERLAND := "vaderland-33"
const VADERLAND_SHA := "3333e153ac809f473db60750c57f181207e0378e99e078a872a9a3d854317bed"
const CIRQUE_ENVIRONMENT := "vaderland-33-nw-cirque-stage"
const CIRQUE_SHA := "0a36086cf83d1084c8658478c1f672e016169075eae1d355ce99479dba1b9465"
const PHANTOM_CONFIG := "58d12857e3d38b50deeefa982974f4e54bd37f72823218a3e5c31b9000144ba3"
const HARPY_ASSET := "res://flight/harpy_rig.gd"


static func menu_label(scenario: String) -> String:
	if scenario == CIRQUE:
		return "Northwest Cirque · Harpy 01"
	if scenario == CIRQUE_PHANTOM:
		return "Northwest Cirque · Phantom A10-D"
	return "Vaderland airfield · Phantom A10-D"


static func world_sha(scenario: String) -> String:
	return CIRQUE_SHA if is_cirque(scenario) else VADERLAND_SHA


static func world_id(scenario: String) -> String:
	return CIRQUE_ENVIRONMENT if is_cirque(scenario) else VADERLAND


static func world_version(scenario: String) -> String:
	return "33.1-cirque-2" if is_cirque(scenario) else "33.1"


static func variant(scenario: String) -> String:
	return HARPY if scenario == CIRQUE else PHANTOM


static func is_cirque(scenario: String) -> bool:
	return scenario in [CIRQUE, CIRQUE_PHANTOM]
