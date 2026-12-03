extends RefCounted

## Hunter gun views, warmed under the loading cover once per client (zee-gs-weapons' ZeeWeaponViewWarm), with what
## the first shot draws and the lights play turns on.

## zee-gs-weapons' API level with ZeeWeaponViewWarm.start_split.
const SPLIT_LEVEL := 13


## From zee-gs-weapons 13 only [param handed] (the loadout, [member PhConfig.hunter_weapons]) holds [param gate]; the
## rest of [param all] is read in play and built at first equip. `--cl_weapon_views_deferred=0`, or an older pack:
## every one before the gate, as before. False when nothing was started (headless, no cover).
static func warm(gate: GSLoadGate, camera: Camera3D, handed: Array[StringName], all: Array[StringName], view_model: ZeeViewModel) -> bool:
	warm_play(gate)
	if GSAddonApi.build_level("zee_weapons") >= SPLIT_LEVEL:
		var warm_script: Script = ZeeWeaponViewWarm  # by name below, so an older zee pack still parses
		return bool(warm_script.call(&"start_split", gate, camera, handed, all, view_model))  # perf-lint: allow dynamic_call once per session
	return ZeeWeaponViewWarm.start_for(gate, camera, all, view_model)


## gs-core's GSLoadGate.warm_lights: all three (omni, spot, shadowed). By name, so an older gs-core still runs.
const WARM_LIGHTS := 7


## The first shot's flash, tracers, sparks, marks and brass go to [param gate]'s warm-up; the cover draws it all
## again under an omni, a spot and a shadowed light (gs-core 62): a flash, lamp or flashlight first lighting a
## material compiled 22 programs (2.6 s, web cold) some 10 s into a round.
static func warm_play(gate: GSLoadGate) -> void:
	if gate == null:
		return
	gate.set(&"warm_lights", WARM_LIGHTS)  # perf-lint: allow dynamic_call once at load, older gs-core
	var items: Array = ZeeShotFx.warm()  # perf-lint: allow untyped_array once at load, zee's own return type
	if GSAddonApi.build_level("gs_weapon") >= 73:
		items.append_array((GSWeaponMuzzle as Script).call(&"warm_items"))  # perf-lint: allow dynamic_call once at load
	gate.warm_up(items)
