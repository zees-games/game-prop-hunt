extends RefCounted

## F9 spawn editing for prop-hunt: gs-game's [GSGameMapEditSpawns] over the map document's two sides (hunters are team 1, props team 2). [PhMap.spawn] asks the model first, so a saved edit moves where a side starts and a map keeps its own spawns until somebody edits one.

const GAME_ID := "prop-hunt"
const TEAMS := ["1", "2"]
const SIDES := ["hunters", "props"]


## The model over [param game]'s current map, whatever it is when asked.
static func make_model(game: Node) -> GSGameMapEditSpawns:
	var id_fn := func() -> String: return String(game.map.id()) if game.map != null else ""
	var base_fn := func(_map_id: String) -> Array: return GSGameMapEditSpawns.doc_points(game.map.doc, PackedStringArray(SIDES)) if game.map != null else []
	return GSGameMapEditSpawns.make(GAME_ID, id_fn, base_fn)


## The team the model keeps a map side under.
static func team_of_side(side: String) -> String:
	return TEAMS[maxi(SIDES.find(side), 0)]


## A fresh map for [param game], over the game's spawn model (made on the first call, kept across map changes).
static func make_map(game: Node) -> Node3D:
	if game.spawn_model == null:
		game.spawn_model = make_model(game)
	# The game's own const, not a preload here: the map script preloads this one.
	var map: Node3D = game.PhMap.new()
	map.set("spawn_model", game.spawn_model)
	return map


## Registers the model's profile set on [param wb] before it starts, adds [param wb] to [param host], and attaches F9 once its api exists.
static func wire(game: Node, wb: GSGameWorkbench, host: Node, with_editor: bool) -> void:
	if game.spawn_model != null:
		game.spawn_model.register(wb)
	host.add_child(wb)
	if with_editor and game.spawn_model != null:
		game.spawn_model.attach_when_ready(host, wb, func() -> Camera3D: return host.get_viewport().get_camera_3d(), func() -> Node: return game.map)
