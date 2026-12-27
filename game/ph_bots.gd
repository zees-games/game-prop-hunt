extends "ph_bots_survey.gd"

## The stand-ins: props that hide as something that belongs where they stand, and hunters that
## search the rooms and test what looks wrong. The survey is the base script. The thinking is gs-sim's
## [code]GSSimPropMinds[/code], one call a tick for all of them; it asks back here only for what the
## map and the game's rules decide (a place, a disguise, a taunt), a few times a round.
##
## A game's own script may still write [code]_hide(player, command)[/code], [code]_seek(player, command)[/code]
## or [code]_los(from, to)[/code]: gs-sim calls them in place of its own.

const PhPaths := preload("ph_paths.gd")

## Ticks between two reads of the settings.
const TUNE_EVERY := 64

## Seconds a taunt is worth remembering.
const TAUNT_KEPT := 12.0

var _minds: RefCounted = null
var _sight: RefCounted = null
var _asked: bool = false
var _tuned_at: int = -1
var _streams: Dictionary[StringName, GSRandomStream] = {}
var _searches: Dictionary[StringName, GSBotSearch] = {}
var _no_rids: Array[RID] = []


## What every stand-in presses this tick. Called by the game before the bodies move.
func drive() -> void:
	var minds := _native()
	if minds == null or not bool(minds.call(&"any_bots", game)):  # perf-lint: allow dynamic_call the library is optional
		return
	var phase := int(game.get("phase"))
	if phase != 0:
		_prepare()

	var tick := int(game.get("_tick"))
	if _tuned_at < 0 or tick < _tuned_at or tick - _tuned_at >= TUNE_EVERY:
		_tuned_at = tick
		_tune(minds)

	var physics: Object = game.get("physics")
	var mask := 1
	if physics != null:
		mask = int(physics.call(&"layer_mask", &"world")) | int(physics.call(&"layer_mask", &"prop"))  # perf-lint: allow dynamic_call once a tick
	var space := (game as Node3D).get_world_3d().direct_space_state
	_sight.call(&"bind", space, mask, _no_rids, null, null, 0, Vector3.ZERO, 0.0, 0.0)  # perf-lint: allow dynamic_call the library is optional
	var clock := PackedFloat64Array([tick, dt(), phase, game.get("phase_elapsed"), game.get("round_number")])  # perf-lint: allow alloc one a tick
	minds.call(&"drive", self, _sight, clock)  # perf-lint: allow dynamic_call the library is optional

	var tests: Vector2i = minds.call(&"tests")  # perf-lint: allow dynamic_call the library is optional
	tests_on_props = tests.x
	tests_on_furniture = tests.y
	while not _taunts.is_empty() and now() - float(_taunts[0]["t"]) > TAUNT_KEPT:
		_taunts.pop_front()


## gs-sim's minds, made on first ask. Without the library the stand-ins stand still, and it says so once.
func _native() -> RefCounted:
	if _asked:
		return _minds
	_asked = true
	if not GSSim.has(&"prop_minds") or not GSSim.has(&"sight"):
		push_error("[ph] the stand-ins need gs-sim's prop_minds: install the gs-sim library")
		return null
	_minds = ClassDB.instantiate(GSSim.MODULES[&"prop_minds"])
	_sight = ClassDB.instantiate(GSSim.MODULES[&"sight"])
	var stock := load(PhPaths.rebase("res://game/ph_bots.gd")) as Script
	var own := PackedInt32Array([
		int(has_method(&"_hide")),
		int(has_method(&"_seek")),
		int(GSNativeHooks.overridden(self, stock, ["_los"], "prop hunt stand-in sight")),
	])
	_minds.call(&"made_by", _made, own)  # perf-lint: allow dynamic_call once a match
	return _minds


## A new stand-in: the two commands it is driven with, and the keys of its aim's and its own draws.
func _made(player: PhPlayer) -> Array:  # perf-lint: allow untyped_array once a stand-in
	var seed_of := hash(String(player.player_id))
	return [
		GSFpsCommand.new(),
		GSFpsCommand.new(),
		GSBotAim.new(seed_of, settings())._rng._key,
		GSRandomStream.new(seed_of, &"ph_bot")._key,
	]


func _tune(minds: RefCounted) -> void:
	var p := settings().profile
	var config := config_of()
	minds.call(&"tune", PackedFloat64Array([  # perf-lint: allow all once a second
		p.prediction, p.track_lag, p.overshoot, p.aim_floor, p.aim_settle, p.fire_cone, p.turn_smooth,
		p.turn_rate, p.max_range, p.burst_range, p.burst, p.burst_pause, p.reaction, p.react_jitter,
		p.notice, p.aim_error, p.memory, p.fov, p.sight, p.map_knowledge, p.aggression,
		config.get("bot_suspicion"), config.get("bot_relocate_seconds"), config.get("bot_relocate_range"),
		config.get("bot_disguise_delay"), config.get("taunt_range"),
	]))


func reset() -> void:
	super()
	_streams.clear()
	_searches.clear()
	_tuned_at = -1
	if _minds != null:
		_minds.call(&"reset")


func forget(player_id: StringName) -> void:
	super(player_id)
	var _s := _streams.erase(player_id)
	var _f := _searches.erase(player_id)
	if _minds != null:
		_minds.call(&"forget", player_id)


## The draws behind the places a stand-in picks here; gs-sim's own draws are another stream.
func _stream_of(player_id: StringName) -> GSRandomStream:
	if not _streams.has(player_id):
		_streams[player_id] = GSRandomStream.new(hash(String(player_id)), &"ph_bot_pick")
	return _streams[player_id]


## Wears [param spot]'s piece, facing as the piece faces. False when the game refuses.
func _become(player: PhPlayer, spot: Dictionary) -> bool:
	player.controller.state.yaw = float(spot["yaw"])
	return bool(game.call("disguise_as", player.player_id, StringName(spot["kind"])))


## Locks the prop at the piece's facing, upright.
func _settle(player: PhPlayer, spot: Dictionary) -> void:
	if not player.is_disguised():
		return
	var d := player.disguise
	if d.pitch != 0.0 or d.roll != 0.0:
		var _straight: bool = game.call("turn", player.player_id, 5)
	if d.locked:
		var _unlocked: bool = game.call("turn", player.player_id, 0)
	player.controller.state.yaw = float(spot["yaw"])
	var _locked: bool = game.call("turn", player.player_id, 0)


## No mesh to survey: becomes the nearest piece it may.
func _become_nearest(player: PhPlayer) -> void:
	var map: Node3D = game.get("map")
	var catalogue: Object = game.get("props_catalogue")
	var rules: GSPropDisguiseRules = game.get("rules")
	var at := player.controller.state.position
	var best: StringName = &""
	var best_d := INF
	for prop: Dictionary in (map.get("props") as Array):
		var d := at.distance_to((prop["transform"] as Transform3D).origin)
		if d < best_d and bool(catalogue.call("may_disguise", prop["id"])) and GSPropDisguise.may_take(prop["size"], rules).ok:
			best_d = d
			best = prop["id"]
	if best != &"":
		var _worn: bool = game.call("disguise_as", player.player_id, best)


## A place: plausible for its piece, little seen, apart from [param taken], away from the hunters'
## spawns, and reachable in the hiding time left. With [param near] finite, a move to another place
## within that reach. Answers [code][place or {}, tries so far, seconds to wait when there is none][/code].
func _pick_spot(player: PhPlayer, near: float, kind: StringName, taken: PackedVector3Array, bad: PackedInt32Array, retries: int) -> Array:  # perf-lint: allow untyped_array a pick, not a tick
	var phase := int(game.get("phase"))
	if spots.is_empty():
		if _surveyed == _baked and phase == 2 and not player.is_disguised():
			_become_nearest(player)
		return [{}, retries, 0.1]

	var at := player.controller.state.position
	var pool := stand_ins().pool(spots, at, near, kind, bad, _nav_places and near == INF)
	if pool.is_empty():
		return [{}, retries, 1.0]

	var map: Node3D = game.get("map")
	var threats := PackedVector3Array()
	for i in 2:
		var _t := threats.push_back((map.call("spawn", "hunters", i) as Array)[0])
	var stream := _stream_of(player.player_id)
	var knowledge := settings().profile.map_knowledge
	var left := float(game.call("seconds_left")) if phase == 1 else 20.0
	var reach := maxf(left - 3.0, 6.0) * player.controller.tunables.max_speed * 0.85
	var start := nav.closest(at) if nav.is_ready() else at
	var reachable := func(spot: Dictionary) -> bool:
		var to: Vector3 = spot["at"]
		return (nav.path_length(start, to) if nav.is_ready() else start.distance_to(to)) < reach

	var far_from := threats if near == INF else PackedVector3Array()
	var chosen: Dictionary = GSBotHiding.choose(pool, at, far_from, taken, stream, knowledge, reachable)
	if chosen.is_empty() and retries >= 3:
		chosen = GSBotHiding.choose(pool, at, threats, taken, stream, knowledge)
	return [chosen, retries + 1, 1.0]


## Where a prop runs from [param threat]: a place out of its sight, else straight away from it.
func _flee_spot(player: PhPlayer, threat: Vector3, eye: Vector3) -> Dictionary:
	var state := player.controller.state
	var spot: Dictionary = GSBotHiding.flee_spot(spots, state.position, threat, eye, _los, PackedVector3Array(), 25.0, 7.0, 0.5)
	if not spot.is_empty():
		return spot
	var away := state.position - threat
	away.y = 0.0
	away = away.normalized() if away.length_squared() > 0.0001 else Vector3.FORWARD
	var to := state.position + away * 8.0
	return {
		"at": nav.closest(to) if nav.is_ready() else to,
		"prop": -1,
		"kind": player.disguise.prop_id,
		"yaw": state.yaw,
		"kin": 1,
	}


## How full a prop's standing-still meter is.
func _meter(player: PhPlayer) -> float:
	var taunts: Object = game.get("taunts")
	return float(taunts.call(&"meter", player.player_id, now())) if taunts != null else 0.0


func _shout(player: PhPlayer) -> void:
	var _played: Variant = game.call("taunt", player.player_id)


## A hunter heard something at [param where]. [param seen] is when gs-sim last saw each place of its
## search; the answer is the places, those times, and the search's two reaches.
func _heard(player: PhPlayer, where: Vector3, at_time: float, weight: float, seen: PackedFloat64Array) -> Array:  # perf-lint: allow untyped_array a taunt, not a tick
	var search := _search_of(player.player_id, seen)
	search.heard(where, at_time, weight)
	return _places_of(search)


## Where a hunter looks next: [code][place][/code], then what [method _heard] answers.
func _goal_place(player: PhPlayer, at: Vector3, at_time: float, claimed: PackedVector3Array, seen: PackedFloat64Array) -> Array:  # perf-lint: allow untyped_array a pick, not a tick
	var search := _search_of(player.player_id, seen)
	var stream := _stream_of(player.player_id)
	var distance := func(a: Vector3, b: Vector3) -> float:
		return nav.path_length(a, b) if nav.is_ready() else a.distance_to(b)
	var place: Dictionary = search.next(at, at_time, claimed, stream, distance)
	if place.is_empty():
		search.recheck = 30.0
		place = search.next(at, at_time, claimed, stream, distance)
	var to := at
	if not place.is_empty():
		to = place["at"]
	elif nav.is_ready():
		to = nav.random_point(stream)
	var answer: Array = [to]
	answer.append_array(_places_of(search))
	return answer


func _search_of(player_id: StringName, seen: PackedFloat64Array) -> GSBotSearch:
	if not _searches.has(player_id):
		_searches[player_id] = _new_search(settings().profile)
	var search := _searches[player_id]
	for n in mini(seen.size(), search.places.size()):
		var place: Dictionary = search.places[n]
		if float(place["seen_at"]) != seen[n]:
			place["seen_at"] = seen[n]
			place["heard_at"] = -INF
	return search


func _places_of(search: GSBotSearch) -> Array:  # perf-lint: allow untyped_array a pick, not a tick
	var at := PackedVector3Array()
	var seen := PackedFloat64Array()
	for place: Dictionary in search.places:
		var _a := at.push_back(place["at"])
		var _s := seen.push_back(float(place["seen_at"]))
	return [at, seen, search.recheck, search.look_reach]


## A hunter's search over the map's places; with annotations, the good ones weigh most.
func _new_search(profile: GSBotProfile) -> GSBotSearch:
	var search := GSBotSearch.new()
	var sweep := float(config_of().get("bot_sweep")) if _nav_places else 0.0
	search.setup(_places, maxf(profile.map_knowledge, sweep))
	if _nav_places:
		# Good places (snug, a chokepoint) weigh most: a hunter sweeps, not wanders.
		for n in range(mini(search.places.size(), _places.size())):
			var q: float = float(_places[n].get("q", 0.0))
			search.places[n]["weight"] = lerpf(1.0, 0.1 + 3.5 * q * q, sweep)
	return search


## What stand-in [param player_id] is up to: [code]{mode, spot: {kind, at}, goal, prey, target}[/code]; empty for none.
func thinking(player_id: StringName) -> Dictionary:
	if _minds == null:
		return {}
	var row: Array = _minds.call(&"mind", player_id)
	if row.is_empty():
		return {}
	var spot := {}
	if StringName(row[1]) != &"":
		spot = {"kind": row[1], "at": row[2]}
	return {"mode": row[0], "spot": spot, "goal": row[3], "prey": row[4], "target": row[5]}


func describe() -> Dictionary:
	return {
		"spots": spots.size(),
		"survey_ms": snappedf(survey_ms, 0.1),
		"nav": nav.describe(),
		"bots": _bot_ids().size(),
		"tests_on_props": tests_on_props,
		"tests_on_furniture": tests_on_furniture,
	}


func describe_lines() -> PackedStringArray:
	var lines := PackedStringArray(["bots  %d places surveyed in %.0f ms; tests: %d on props, %d on furniture" % [
		spots.size(), survey_ms, tests_on_props, tests_on_furniture]])
	lines.append_array(nav.describe_lines())
	for id in _bot_ids():
		var mind := thinking(id)
		var spot: Dictionary = mind.get("spot", {})
		var _l := lines.push_back("  %-10s %-8s %s %s" % [id, mind.get("mode", &"-"), spot.get("kind", "-"), spot.get("at", "-")])
	return lines


func _bot_ids() -> Array[StringName]:
	var ids: Array[StringName] = []
	var players: Dictionary = game.get("players")
	for id: StringName in players:
		if (players[id] as PhPlayer).is_bot:
			ids.append(id)
	return ids
