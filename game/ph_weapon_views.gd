extends RefCounted

## Hunter gun views, warmed under the loading cover once per client (zee-gs-weapons' ZeeWeaponViewWarm), with what
## the first shot draws and the lights play turns on.

## zee-gs-weapons' API level with ZeeWeaponViewWarm.start_split.
const SPLIT_LEVEL := 13
## zee-gs-weapons' API level with ZeeWeaponViewWarm.warm_play: the first shot's flash, its fx and the play lights.
const PLAY_WARM_LEVEL := 19


## From zee-gs-weapons 13 only [param handed] (the loadout, [member PhConfig.hunter_weapons]) holds [param gate]; the
## rest of [param all] is read in play and built at first equip. `--cl_weapon_views_deferred=0`, or an older pack:
## every one before the gate, as before. False when nothing was started (headless, no cover).
static func warm(gate: GSLoadGate, camera: Camera3D, handed: Array[StringName], all: Array[StringName], view_model: ZeeViewModel) -> bool:
	if GSAddonApi.build_level("zee_weapons") >= PLAY_WARM_LEVEL:
		(ZeeWeaponViewWarm as Script).call(&"warm_play", gate)  # perf-lint: allow dynamic_call once per session, older zee pack
	elif gate != null:  # a host zee before 19 (the shell's lock): the same warm here until the shell ships it
		gate.set(&"warm_lights", 7)  # perf-lint: allow dynamic_call once at load, older gs-core
		var items: Array = ZeeShotFx.warm()  # perf-lint: allow untyped_array once at load, zee's own return type
		if GSAddonApi.build_level("gs_weapon") >= 73:
			items.append_array((GSWeaponMuzzle as Script).call(&"warm_items"))  # perf-lint: allow dynamic_call once at load
		gate.warm_up(items)
	if GSAddonApi.build_level("zee_weapons") >= SPLIT_LEVEL:
		var warm_script: Script = ZeeWeaponViewWarm  # by name below, so an older zee pack still parses
		return bool(warm_script.call(&"start_split", gate, camera, handed, all, view_model))  # perf-lint: allow dynamic_call once per session
	return ZeeWeaponViewWarm.start_for(gate, camera, all, view_model)

