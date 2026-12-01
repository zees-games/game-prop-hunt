extends RefCounted

## Hunter gun views, warmed under the loading cover once per client (zee-gs-weapons' ZeeWeaponViewWarm).

## zee-gs-weapons' API level with ZeeWeaponViewWarm.start_split.
const SPLIT_LEVEL := 13


## From zee-gs-weapons 13 only [param handed] (the loadout, [member PhConfig.hunter_weapons]) holds [param gate]; the
## rest of [param all] is read in play and built at first equip. `--cl_weapon_views_deferred=0`, or an older pack:
## every one before the gate, as before. False when nothing was started (headless, no cover).
static func warm(gate: GSLoadGate, camera: Camera3D, handed: Array[StringName], all: Array[StringName], view_model: ZeeViewModel) -> bool:
	if GSAddonApi.build_level("zee_weapons") >= SPLIT_LEVEL:
		var warm_script: Script = ZeeWeaponViewWarm  # by name below, so an older zee pack still parses
		return bool(warm_script.call(&"start_split", gate, camera, handed, all, view_model))  # perf-lint: allow dynamic_call once per session
	return ZeeWeaponViewWarm.start_for(gate, camera, all, view_model)
