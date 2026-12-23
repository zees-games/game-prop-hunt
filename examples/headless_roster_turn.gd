extends "headless_lockstep_base.gd"

## A bot match with the player lists kept through each tick ([member PhGame.keep_rosters]) and the roster's toy pushes
## in gs-sim ([member GSPropBodyPush.native]) plays as one with neither, to the bit (how: docs/comment-notes.md).

const CHECKS_PER_MAP := 4
const LIST_CHECKS := 5

var _entered := 0
var _finished := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("Prop Hunt roster turn")
	print("")
	var maps: Array = MAPS if DirAccess.dir_exists_absolute(ProjectSettings.globalize_path("res://maps")) else ["ph_practice"]

	_entered += 1
	print("the lists follow the players")
	await _lists()
	_finished += 1

	for id: String in maps:
		_entered += 1
		print("%s: every list walked and script pushes, against kept lists and native pushes" % id)
		await _on_map(id)
		_finished += 1

	PhGame.keep_rosters = true
	GSPropBodyPush.native = true
	_report_sections(_entered, _finished, 1 + maps.size(), LIST_CHECKS + CHECKS_PER_MAP * maps.size())


func _lists() -> void:
	var game := _make_game("ph_practice", "lists")
	await get_tree().physics_frame
	_start(game)
	game._rosters_kept = true
	var props := game.players_on(PhGame.PROPS)
	var before := props.size()
	var mover := props[0]
	props.clear()
	_check(game.players_on(PhGame.PROPS).size() == before, "a caller's array is its own: clearing it leaves the kept list")
	var seekers := game.players_on(PhGame.HUNTERS).size()
	game._set_side(mover.player_id, PhGame.HUNTERS)
	_check(game.players_on(PhGame.HUNTERS).size() == seekers + 1 and not game.players_on(PhGame.PROPS).has(mover),
		"a change of side inside a tick shows at once on both sides")
	var _late := game.add_player(&"late", "Late")
	var in_all := game.players_on(PhGame.PROPS).size() + game.players_on(PhGame.HUNTERS).size() + game.players_on(0).size()
	_check(in_all == game.players.size(), "so does somebody joining", "%d of %d" % [in_all, game.players.size()])
	game.remove_player(&"late")
	in_all = game.players_on(PhGame.PROPS).size() + game.players_on(PhGame.HUNTERS).size() + game.players_on(0).size()
	_check(in_all == game.players.size(), "and somebody leaving", "%d of %d" % [in_all, game.players.size()])
	game._rosters_kept = false
	game.simulate(1.0 / TICK_RATE)
	_check(not game._rosters_kept and game._rosters.is_empty(), "nothing is kept once the tick is over")
	_drop(game)
	await get_tree().process_frame


## One tick of [param game], with the kept lists and native pushes ([param fast]) or neither.
func _step(game: PhGame, fast: bool) -> void:
	PhGame.keep_rosters = fast
	GSPropBodyPush.native = fast
	game.simulate(1.0 / TICK_RATE)


## Everything the lists, the stand-ins' turn and the pushes steer, to the bit.
func _digest(game: PhGame) -> PackedByteArray:
	var rows: Array = [game.phase]
	for id: StringName in game.players:
		var player: PhPlayer = game.players[id]
		var body: Object = player.controller.state
		var state: Dictionary = game.bots.call("_state_of", player)
		rows.append([id, game.sides[id], body.position, body.velocity, body.yaw, body.pitch, player.is_alive(), player.points,
			player.marked, player.reveal_wait, player.disguise.prop_id, player.disguise.locked, state["mode"], state["spot"],
			state["hunter_seen_at"], state["hunter_at"], state["doubt"], state["prey"], state["sprint"]])
	if game.map != null and game.map.toys != null:
		for i in game.map.toys.count():
			rows.append(game.map.toys.toy(i).body.global_transform)
	return var_to_bytes(rows)


## Hunters the props have on record: work for the watch.
func _watched(game: PhGame) -> int:
	var n := 0
	for player: PhPlayer in game.players_on(PhGame.PROPS):
		n += 1 if (game.bots.call("_state_of", player)["hunter_at"] as Vector3) != Vector3.INF else 0
	return n


func _on_map(id: String) -> void:
	var a := _make_game(id, "plain")
	var b := _make_game(id, "kept")
	await get_tree().physics_frame
	await get_tree().physics_frame
	_start(a)
	_start(b)
	var ticks := 0
	var seek_ticks := 0
	var differ_at := -1
	var watched := 0
	var pushes := 0
	var script_pushes := 0
	var guard := (int(a.config.hide_seconds) + 10) * TICK_RATE + SEEK_TICKS
	while ticks < guard and seek_ticks < SEEK_TICKS:
		_step(a, false)
		_step(b, true)
		ticks += 1
		if a.phase == PhGame.Phase.SEEK:
			seek_ticks += 1
		watched += _watched(b)
		pushes = maxi(pushes, _native_pushes(b))
		script_pushes = maxi(script_pushes, _native_pushes(a))
		if _digest(a) != _digest(b):
			differ_at = ticks
			print("  first difference at tick %d (phase %s)" % [ticks, a.phase])
			break
		await get_tree().physics_frame
	var toys := b.map.toys.count() if b.map != null and b.map.toys != null else 0
	print("  counters: %d toys, %d native pushes, %d on the script side, %d prop-ticks with a hunter on record" % [toys, pushes, script_pushes, watched])
	_check(differ_at < 0 and seek_ticks >= SEEK_TICKS, "the two match to the bit every tick (%d ticks, %d seeking)" % [ticks, seek_ticks],
		"differ at tick %d, %d seek ticks played" % [differ_at, seek_ticks])
	_check(watched > 0, "props saw hunters (the watch had work)")
	_check(script_pushes == 0, "the plain side never pushes natively")
	await _walk_into_a_toy(b, toys)
	_drop(a)
	_drop(b)
	await get_tree().process_frame


## A body walked into the first toy, so the native push is seen running even where no stand-in met one.
func _walk_into_a_toy(game: PhGame, toys: int) -> void:
	var native := toys > 0 and ClassDB.class_exists(&"GSSimToyPush") and game.map.toys.has_method(&"push_all")
	if toys == 0 or not native:
		_check(OS.get_environment("GS_SIM_REQUIRE_NATIVE") != "1" or toys == 0, "SKIPPED the native push, this build has %s (%d toys)" % ["no toys" if toys == 0 else "no GSSimToyPush", toys])
		return
	var before := _native_pushes(game)
	var ball := game.map.toys.toy(0)
	var walker: PhPlayer = null
	for id: StringName in game.players:
		var player: PhPlayer = game.players[id]
		if player.is_alive() and not player.watching:
			walker = player
			break
	walker.place_at(ball.body.global_position + Vector3(-0.4, -0.12, 0.0), 0.0)
	GSPropBodyPush.native = true
	for _i in range(10):
		walker.controller.state.velocity = Vector3(5.0, 0.0, 0.0)
		game._advance_toys(1.0 / TICK_RATE)
		await get_tree().physics_frame
	var given := _native_pushes(game) - before
	_check(given > 0, "walking into a toy pushes it natively (%d pushes)" % given)


func _native_pushes(game: PhGame) -> int:
	if game.map == null or game.map.toys == null:
		return 0
	return game.map.toys._push.pushes()
