extends RefCounted
## Builds every hunter weapon's first-person view once on a spare under the loading cover (zee-gs-weapons'
## ZeeWeaponViewWarm), so a hunter's first draw of each gun neither loads its model nor makes its materials
## mid-round; the gate's `weapons` reason holds the cover until it is done. PhClient runs it when it builds
## its camera (once a run), for props too: a prop is a hunter next round.

const PhConfig := preload("ph_config.gd")


## Starts the warm under [param camera]; false when it did not start (no cover to hide it, or headless).
## The spare copies [param live]'s look; before the first arming there is no view model yet, and a fresh
## one is what PhClient's arming builds.
static func setup(gate: GSLoadGate, camera: Camera3D, live: ZeeViewModel, config: PhConfig) -> bool:
	if camera == null or config == null:
		return false
	var look := live if live != null and is_instance_valid(live) else ZeeViewModel.new()
	var warm := ZeeWeaponViewWarm.new()
	warm.name = "WeaponViewWarm"
	var begun := warm.begin(gate, camera, look, ZeeWeaponViewWarm.arts_for(from_config(config)), GSLoadBudget.loader_threads_usable())
	if not begun:
		warm.free()
	if look != live:
		look.free()
	return begun


## Every weapon a hunter may carry (PhConfig's defaults and the loadout's choices), each once.
static func from_config(config: PhConfig) -> Array[StringName]:
	var out: Array[StringName] = []
	for id: String in config.hunter_weapons + config.hunter_choices:
		if not out.has(StringName(id)):
			out.append(StringName(id))
	return out
