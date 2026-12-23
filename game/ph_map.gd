extends GSMapBoxWorld

const PhMaterials := preload("ph_materials.gd")
const PhSpawnEdit := preload("ph_spawn_edit.gd")
const PhPaths := preload("ph_paths.gd")

## A prop-hunt map: gs-map's [GSMapBoxWorld] (the boxes, furniture, lamps and sky, the same collision on every
## machine) with this game's materials, toys, and props that break and come back each round.
## The sun's shadow reach is the map's `sun_shadow_distance`, else the `ph_sun_shadow_distance` cvar (default 60 m).

const CHANNEL := "ph.map"

## Props whose longest side is under this many metres cast no sun shadow (a disguise too, PhPlayer, so it is no tell), and the sun's cascades (gs-game
## GSGameShadowRules; `cl_prop_shadow_min` / `cl_shadow_splits` override them, -1 keeps these, 0 the old way).
const PROP_SHADOW_MIN := 1.0
const SUN_SHADOW_SPLITS := 2

## Bumped whenever [member props] is rebuilt or a piece breaks or comes back: what a copy of
## the pieces (the bots' native doubt table) checks before it is trusted.
var props_version: int = 0

## The map's toys (gs-props' [GSPropBodyBox]): loose ones only on this game's maps (barrels,
## tyres, balls, pins), simulated where [member authoritative], posed from snapshots elsewhere,
## under the game's `sv_toys*` [member toy_rules]. Set by the game before it builds.
var toys: GSPropBodyBox = null

## The F9 spawn edits (gs-game), set by the game; null keeps the map document's own spawns.
var spawn_model: GSGameMapEditSpawns = null


## Where seat [param seat] of [param side] starts: the map's own spawns, with a saved F9 edit over them.
func spawn(side: String, seat: int) -> Array[Variant]:
	if spawn_model != null:
		var edited := spawn_model.seat(PhSpawnEdit.team_of_side(side), seat, String(id()))
		if not edited.is_empty():
			return edited
	return super.spawn(side, seat)


func _init() -> void:
	log_channel = CHANNEL
	GSGameShadowRules.set_game_defaults(PROP_SHADOW_MIN, SUN_SHADOW_SPLITS)


func _box_material(mat: String, tint: Color) -> Material:
	return PhMaterials.material(mat, tint)


func _is_transparent(mat: String) -> bool:
	return PhMaterials.is_transparent(mat)


## Also never a breakable prop: its shade is one mesh, built at load, and would stay behind.
func _shades_floor(prop_id: StringName, raw: Dictionary) -> bool:
	if catalogue == null or float(catalogue.call(&"breaks", prop_id)) > 0.0:
		return false
	return super(prop_id, raw)


## Every prop starts whole.
func _on_prop(entry: Dictionary) -> void:  # perf-lint: allow untyped_array (GSMapBoxWorld hook signature)
	entry["broken"] = false
	props_version += 1


func _prop_live(index: int) -> bool:
	return not bool(props[index]["broken"])


func _build_moving() -> void:
	toys = _make_toys() as GSPropBodyBox


## Small props lose their sun shadow.
func _after_environment() -> void:
	var _cut := GSGameShadowRules.trim_props(_drawn)
	GSGameShadowRules.apply_splits(_sun)


func _on_clear() -> void:
	props_version += 1
	toys = null


func nearest_on_prop(index: int, point: Vector3) -> Vector3:
	var prop: Dictionary = props[index]
	var size: Vector3 = prop["size"]
	var frame: Transform3D = prop["transform"]
	var local: Vector3 = frame.affine_inverse() * point
	var half := size * 0.5
	local = Vector3(clampf(local.x, -half.x, half.x), clampf(local.y, 0.0, size.y), clampf(local.z, -half.z, half.z))
	return frame * local


## Whether [method nearest_on_prop] is this file's, so gs-sim's [code]GSSimPropBoxes.near[/code] may stand for it.
func _near_is_stock() -> bool:
	return not GSNativeHooks.overridden(self, load(PhPaths.rebase("res://game/ph_map.gd")) as Script, ["nearest_on_prop"], "prop hunt props near")  # perf-lint: allow alloc a blast, not a tick


## Every unbroken prop whose box comes within [param radius] of [param point], nearest first.
func props_near(point: Vector3, radius: float) -> Array[int]:
	var found: Array[int] = []
	var table := prop_table() if _near_is_stock() else null
	if table != null:
		for index: int in (table.call(&"near", point, radius) as PackedInt32Array):  # perf-lint: allow dynamic_call one native ask a blast
			if _prop_live(index):
				found.append(index)
		return found
	var distances := {}
	for index in range(props.size()):
		if bool(props[index]["broken"]):
			continue
		var d := nearest_on_prop(index, point).distance_to(point)
		if d <= radius:
			found.append(index)
			distances[index] = d
	found.sort_custom(func(a: int, b: int) -> bool: return float(distances[a]) < float(distances[b]))
	return found


## Breaks prop [param index]: nothing collides with it or draws it until [method restore_all].
## False when it was already broken or there is no such prop. Whether it MAY break is the
## game's (the catalogue's `breaks`).
func break_prop(index: int) -> bool:
	if index < 0 or index >= props.size() or bool(props[index]["broken"]):
		return false

	props[index]["broken"] = true
	props_version += 1

	for shape: CollisionShape3D in props[index]["shapes"]:
		shape.disabled = true

	var drawn: Variant = _drawn_at.get(index)

	if drawn is Node3D:
		(drawn as Node3D).visible = false
	elif drawn is Array:
		for entry: Array in drawn:
			var at: Transform3D = entry[2]
			(entry[0] as MultiMesh).set_instance_transform(int(entry[1]), Transform3D(Basis().scaled(Vector3.ZERO), at.origin))

	return true


## Every broken prop whole again: a new round.
func restore_all() -> void:
	for index in range(props.size()):
		if not bool(props[index]["broken"]):
			continue

		props[index]["broken"] = false
		props_version += 1

		for shape: CollisionShape3D in props[index]["shapes"]:
			shape.disabled = false

		var drawn: Variant = _drawn_at.get(index)

		if drawn is Node3D:
			(drawn as Node3D).visible = true
		elif drawn is Array:
			for entry: Array in drawn:
				(entry[0] as MultiMesh).set_instance_transform(int(entry[1]), entry[2])


func broken_indices() -> PackedInt32Array:
	var out := PackedInt32Array()
	for index in range(props.size()):
		if bool(props[index]["broken"]):
			out.append(index)
	return out


## The meshes prop [param index] is drawn with, each `[Mesh, Transform3D]` in the world: what
## its debris is made of. Empty on a server.
func drawn_parts(index: int) -> Array:
	var out: Array = []
	var drawn: Variant = _drawn_at.get(index)
	if drawn is Array:
		for entry: Array in drawn:
			out.append([(entry[0] as MultiMesh).mesh, entry[2]])
	return out


