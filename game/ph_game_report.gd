extends RefCounted

const PhPlayer := preload("ph_player.gd")

## What [PhGame] reports about itself and about a hit, kept out of the simulation file: the death a body gets, the hit confirmations, the describe text.


## Whether nothing solid is between two points: the walls, and with [param furniture] the map's props as well.
static func clear_between(world: World3D, physics: Object, from: Vector3, to: Vector3, furniture: bool) -> bool:
	if world == null:
		return true

	var query := PhysicsRayQueryParameters3D.create(from, to)
	query.collision_mask = physics.layer_mask(&"world") if physics != null else 1

	if furniture and physics != null:
		query.collision_mask |= physics.layer_mask(&"prop")

	return world.direct_space_state.intersect_ray(query).is_empty()


## The `describe_lines` of a [PhGame] (passed untyped: this file cannot name it without a cycle).
static func describe_lines(game: Variant) -> PackedStringArray:
	var lines := PackedStringArray(["prophunt, round %d" % game.round_number])
	var facts: Dictionary = game.describe()

	for key: String in facts:
		lines.append("  %-10s %s" % [key, facts[key]])

	for id: StringName in game.players:
		var player: PhPlayer = game.players[id]
		lines.append("  %-8s %-18s %s%s" % [
			game.side_name(game.team_of(id)), player.display_name,
			game.props_catalogue.title_of(player.disguise.prop_id) if player.is_disguised() else "-",
			"" if player.is_alive() else " (out)",
		])

	if game.map != null:
		lines.append_array(game.map.describe_lines())

	return lines
