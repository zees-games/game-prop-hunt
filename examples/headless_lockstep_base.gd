extends GSGameCheckSuite
## A seeded bot match in its own world, for the suites that play one match two ways in lockstep.

const PhConfig := preload("../game/ph_config.gd")
const PhGame := preload("../game/ph_game.gd")
const PhPlayer := preload("../game/ph_player.gd")

## Maps played when `maps/` is linked in; the practice house alone otherwise (CI clones this repository alone).
const MAPS := ["ph_practice", "ph_house", "ph_school"]
const BOTS := 16
const TICK_RATE := 32
## Seek ticks played after the hide phase, per map.
const SEEK_TICKS := 640


func _make_game(id: String, tag: String) -> PhGame:
	var view := SubViewport.new()
	view.name = "View_%s_%s" % [id, tag]
	view.own_world_3d = true
	view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(view)
	var config := PhConfig.new()
	config.warmup_seconds = 0.0
	config.intermission_seconds = 0.0
	config.minimum_players = 0
	config.keep_progress = false
	config.map_ids = PackedStringArray([id])
	config.seed_value = 20261117
	config.hide_seconds = 20.0
	config.round_seconds = 600.0
	var game := PhGame.new()
	game.name = "Game"
	game.config = config
	game.tick_rate = TICK_RATE
	game.authoritative = true
	game.draw_world = false
	game.register_service = false
	view.add_child(game)
	game.set_physics_process(false)
	var _set := GSBotSettings.of(game).set_difficulty("medium")
	return game


func _start(game: PhGame) -> void:
	for i in range(BOTS):
		var bot := game.add_player(StringName("u%d" % (900 + i)), "Bot%d" % i)
		bot.is_bot = true
	game.start()


func _drop(game: PhGame) -> void:
	var view := game.get_parent()
	remove_child(view)
	view.free()
