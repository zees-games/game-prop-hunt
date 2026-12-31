extends RefCounted

const PhPlayer := preload("ph_player.gd")

## What [PhGame] reports about itself and about a hit, kept out of the simulation file: the death a body gets, the hit confirmations, the describe text.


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
