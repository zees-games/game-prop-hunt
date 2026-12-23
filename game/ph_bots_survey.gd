extends RefCounted

## The stand-ins' survey layer (places, kin counts, map annotations); ph_bots.gd is the driving on top of it.

const PhPlayer := preload("ph_player.gd")
const PhNavAnnotator := preload("ph_nav_annotator.gd")
const PhStandIns := preload("ph_stand_ins.gd")

## The stand-ins: props that hide as something that belongs where they stand, and hunters that search
## the rooms and test what looks wrong, on gs-bot's settings and hiding helpers. The map is surveyed
## once when built; pure state per bot, every draw the bot's own GSRandomStream, the clock the game's tick.

const CHANNEL := "ph.bots"

const PROPS := 1
const HUNTERS := 2

## Places surveyed (beside the furniture) and the watchers that score them.
const SURVEY_PLACES := 320

## Most places a map's annotations give the bots, and the score that is the best a spot can have
## (out of sight 2, tucked in 1.5, among its kind 2), which a hunter's weight is measured from.
const NAV_PLACES := 260
const NAV_BEST := 5.5
const WATCHERS := 80

## Metres from a piece's side to where a prop stands beside it.
const BESIDE := 0.45

## Metres within which others of a kind make a place plausible, and how many make it perfect.
const KIN_RADIUS := 6.0
const KIN_FULL := 4

## A hunter's suspicion that starts a test, how long a test fires, and the least gap between two.
const SUSPECT_AT := 1.0
const TEST_SECONDS := 1.1
const TEST_GAP := 4.0

## Metres a hunter weighs furniture within, and the closeness a piece needs to be doubted at all.
const DOUBT_REACH := 12.0

## Metres within which a heard taunt makes a piece suspicious.
const TAUNT_NEAR := 5.0

## The target id a test of real furniture engages: no player has it.
const FURNITURE_TARGET := -7

var game: Node = null

var nav: GSBotNav = GSBotNav.new()

## `[{at, exposure, prop, kind, yaw, kin}]` for the map built, or empty.
var spots: Array[Dictionary] = []
var _stand_ins: PhStandIns = null

## Survey places as the hunters' search sees them (`[{at, exposure}]`).
var _places: Array[Dictionary] = []

var _surveyed: String = ""
var _baked: String = ""
var _first_survey: String = ""

## The map's annotations (gs-npc-ai), made after the first survey on every map so a suite can
## measure against them; the bots use them only with `bot_nav`. Stepped a few slices a tick.
var annotations: GSNpcAiNavAnnotations = null
var _job: PhNavAnnotator = null
## True once the annotations replaced the first survey's places.
var _nav_places: bool = false
## The sight ray's query, built on first use: every line of sight rewrites its ends.
var _los_query: PhysicsRayQueryParameters3D = null
var _los_space: PhysicsDirectSpaceState3D = null
## Slice budget of the annotator each tick (see slice_cost): fixed, so a seeded round replays the same.
const SLICES_PER_TICK := 8
var _survey_at: int = 0
## What the survey needs that no random draw changes, made before its tick: the stages done for `_baked`, the nav answer for each side of each surveyed piece, and the kin counts.
var _ahead_stage: int = 0
var _ahead_sides: Array = []
var _ahead_usable: Array[int] = []
var _ahead_kin: PackedInt32Array = PackedInt32Array()
var _ahead_near: PackedInt32Array = PackedInt32Array()

## player id -> the bot's own state.
var _state: Dictionary = {}

## Map prop index -> how many others of its kind stand within 3.5 m.
var _kin_near: PackedInt32Array = PackedInt32Array()

## Taunts heard lately: `[{at, by, t}]`.
var _taunts: Array[Dictionary] = []

## How long the last survey took, milliseconds.
var survey_ms: float = 0.0

## Counters for the suite: tests fired at players and at furniture.
var tests_on_props: int = 0
var tests_on_furniture: int = 0


func _init(p_game: Node = null) -> void:
	game = p_game


func settings() -> GSBotSettings:
	return GSBotSettings.of(game)


func config_of() -> Object:
	return game.get("config")


func now() -> float:
	return float(int(game.get("_tick"))) / float(maxi(int(game.get("tick_rate")), 1))


func dt() -> float:
	return 1.0 / float(maxi(int(game.get("tick_rate")), 1))


## gs-sim's answers for these stand-ins (ph_stand_ins.gd), made on first ask.
func stand_ins() -> PhStandIns:
	if _stand_ins == null:
		_stand_ins = PhStandIns.new(self, KIN_FULL)
	return _stand_ins


## A new round: every bot forgets what it was doing.
func reset() -> void:
	_state.clear()
	_taunts.clear()
	tests_on_props = 0
	tests_on_furniture = 0


func forget(player_id: StringName) -> void:
	_state.erase(player_id)


## A taunt was played: every hunter within earshot hears where.
func on_taunted(player_id: StringName) -> void:
	var players: Dictionary = game.get("players")
	if not players.has(player_id):
		return
	var who: PhPlayer = players[player_id]
	_taunts.append({"at": who.controller.state.position, "by": player_id, "t": now()})



## Bakes the map just built, ahead of the round's first tick, so the survey still lands on the
## same tick but the bake is not in it. Only where bots already are.
func prepare_ahead() -> void:
	var map: Node3D = game.get("map")
	if map == null or not bool(game.get("authoritative")):
		return
	var players: Dictionary = game.get("players")
	for id: StringName in players:
		if (players[id] as PhPlayer).is_bot:
			var doc: Dictionary = game.get("map_doc")
			var key := "%s|%d" % [str(doc.get("id", "")), map.get_instance_id()]
			if key != _baked:
				_bake(map, doc, key)
			while nav.is_ready() and _ahead_stage < AHEAD_STAGES:
				_prepare_ahead_step(map)
			return


func _bake(map: Node3D, doc: Dictionary, key: String) -> void:
	_baked = key
	_job = null
	annotations = null
	spots.clear()
	stand_ins().spots_changed()
	_places.clear()
	_nav_places = false
	_ahead_stage = 0
	_ahead_sides.clear()
	_ahead_usable.clear()
	_ahead_kin = PackedInt32Array()
	_ahead_near = PackedInt32Array()
	var still: Array = [map.get("_solid"), map.get("_furniture")]
	nav.cache_dir = "user://nav_cache"
	nav.cache_id = str(doc.get("id", ""))
	var agent := {"radius": PhPlayer.BODY_RADIUS, "height": PhPlayer.BODY_CROUCH, "climb": PhPlayer.BODY_STEP}
	var failed := _bake_failed.bind(key, str(doc.get("id", "")))
	# Off the tick only on a live server: a harness that ticks by hand needs the mesh on the tick for a seeded round to replay.
	var live := (game as Node).is_physics_processing()
	if live:
		# Never inside the frame that builds the scene: the sliced parse parents a host on the tree's root,
		# and the root refuses a child while it is still setting up the main scene (add_child fails, the
		# parse then reads a node that is not in the tree and an exported build crashes).
		_survey_at = -1
		await (game as Node).get_tree().process_frame
		# The map may have been freed or replaced meanwhile.
		if _baked != key or not is_instance_valid(map) or not map.is_inside_tree():
			return
		var started := nav.bake_in_background(map, agent, 0, still, failed)
		# Parse failures never reach `done`; _bake_failed ignores a failure it already logged.
		if not started.ok:
			failed.call(started)
		return
	failed.call(nav.bake(map, agent, 0, still))
	_survey_at = -1


func _bake_failed(res: GSResult, key: String, map_id: String) -> void:
	if not res.ok and _baked == key and _surveyed != key:
		_surveyed = key
		GSLog.warn(CHANNEL, "no walkable mesh for the bots; they walk straight", {"map": map_id, "why": res.error.message})


## Drops a bake still in flight, so it cannot land on a map that has been freed.
func release() -> void:
	nav.clear()


## The survey comes a quarter second of game time after the first round tick, always the same tick.
func _set_survey_tick() -> void:
	_survey_at = int(game.get("_tick")) + maxi(int(game.get("tick_rate")) / 4, 1)


## Bakes and surveys the map now built, once per map. Only where bots run.
## Indices of the floor furniture a prop may become.
func _usable_furniture(props: Array, catalogue: Object, rules: GSPropDisguiseRules) -> Array[int]:
	var usable: Array[int] = []
	var floor_y := _ground_floor(game.get("map_doc"))
	for i in range(props.size()):
		var prop: Dictionary = props[i]
		var frame: Transform3D = prop["transform"]
		if frame.origin.y > floor_y + 0.3:
			continue
		if not bool(catalogue.call("may_disguise", prop["id"])) or not GSPropDisguise.may_take(prop["size"], rules).ok:
			continue
		usable.append(i)
	return usable


## The ground floor the furniture stands on: 0, or the props' lowest start (feet 0.05 m up) when that is
## above 0. ph_library's ground floor is at 1.2 m, so no piece was usable and its props never left the start.
static func _ground_floor(doc: Dictionary) -> float:
	var lowest := INF
	for spawn: Dictionary in ((doc.get("spawns", {}) as Dictionary).get("props", []) as Array):
		lowest = minf(lowest, float((spawn["at"] as Array)[1]) - 0.05)
	return maxf(0.0, lowest) if lowest < INF else 0.0


const AHEAD_STAGES := 3


## One stage of the survey's stream-free work, so the survey tick only draws and casts rays.
func _prepare_ahead_step(map: Node3D) -> void:
	var props: Array = map.get("props")
	if _ahead_stage == 0:
		_ahead_usable = _usable_furniture(props, game.get("props_catalogue"), game.get("rules"))
		_ahead_sides = _sides_beside(props, _ahead_usable)
	elif _ahead_stage == 1:
		_ahead_kin = stand_ins().kin(props, KIN_RADIUS)
		if _ahead_kin.size() != props.size():
			_ahead_kin.resize(props.size())
			for i in range(props.size()):
				_ahead_kin[i] = _kin_count(props, props[i]["id"], (props[i]["transform"] as Transform3D).origin, KIN_RADIUS)
	else:
		_ahead_near = stand_ins().kin(props, 3.5)
		if _ahead_near.size() != props.size():
			_ahead_near.resize(props.size())
			for i in range(props.size()):
				_ahead_near[i] = _kin_count(props, props[i]["id"], (props[i]["transform"] as Transform3D).origin)
		for i in range(props.size()):
			_ahead_near[i] -= 1
	_ahead_stage += 1


## For each surveyed piece, the nav place beside each of its four sides, or none: `[{prop, on: [Vector3 or null]}]`.
func _sides_beside(props: Array, usable: Array[int]) -> Array:
	var out := []
	var step := maxf(1.0, float(usable.size()) / float(SURVEY_PLACES))
	var k := 0.0
	while int(k) < usable.size():
		var i := usable[int(k)]
		k += step
		var prop: Dictionary = props[i]
		var frame: Transform3D = prop["transform"]
		var size: Vector3 = prop["size"]
		var sides := [Vector3(size.x * 0.5 + BESIDE, 0.0, 0.0), Vector3(-size.x * 0.5 - BESIDE, 0.0, 0.0),
			Vector3(0.0, 0.0, size.z * 0.5 + BESIDE), Vector3(0.0, 0.0, -size.z * 0.5 - BESIDE)]
		var ons := []
		for local: Vector3 in sides:
			var beside := frame.origin + frame.basis * local
			beside.y = frame.origin.y
			var on := nav.closest(beside)
			if Vector2(on.x - beside.x, on.z - beside.z).length() < 0.35 and absf(on.y - beside.y) < 0.5:
				ons.append(on)
			else:
				ons.append(null)
		out.append({"prop": i, "on": ons})
	return out


## A place beside the furniture, on the nav mesh, per surveyed piece: `[positions, owner indices]`.
func _places_beside(sides: Array, stream: GSRandomStream) -> Array:
	var candidates := PackedVector3Array()
	var owners: Array[int] = []
	for piece: Dictionary in sides:
		var first := stream.next_range_i(0, 3)
		for j in range(4):
			var on: Variant = (piece["on"] as Array)[(first + j) % 4]
			if on != null:
				candidates.append(on)
				owners.append(piece["prop"])
				break
	return [candidates, owners]


func _prepare() -> void:
	var map: Node3D = game.get("map")
	var doc: Dictionary = game.get("map_doc")
	var key := "%s|%d" % [str(doc.get("id", "")), map.get_instance_id() if map != null else 0]

	if map == null or key == _surveyed:
		return

	if _job != null and key == _first_survey:
		_step_annotator(key)
		return

	if key != _baked:
		_bake(map, doc, key)
		_set_survey_tick()
		return

	if _survey_at < 0:
		_set_survey_tick()
		return

	if not nav.is_ready():
		return
	if _ahead_stage < AHEAD_STAGES:
		_prepare_ahead_step(map)
		return
	if int(game.get("_tick")) < _survey_at:
		return

	_first_survey = key
	var started := Time.get_ticks_usec()
	var random: GSRandomManager = game.get("random")
	var stream := random.stream_for(&"bot_survey", hash(str(doc.get("id", ""))) % 65536)
	var catalogue: Object = game.get("props_catalogue")
	var rules: GSPropDisguiseRules = game.get("rules")
	var props: Array = map.get("props")

	var usable := _ahead_usable
	var placed := _places_beside(_ahead_sides, stream)
	var candidates: PackedVector3Array = placed[0]
	var owners: Array[int] = placed[1]

	var watchers := PackedVector3Array()
	for _i in range(WATCHERS):
		watchers.append(nav.random_point(stream) + Vector3(0.0, PhPlayer.EYE_HEIGHT, 0.0))

	_kin_near = _ahead_near
	stand_ins().spots_changed()

	var surveyed := GSBotHiding.survey(candidates, watchers, _los, GSBotHiding.REACH, 0.5)
	for n in range(surveyed.size()):
		var prop: Dictionary = props[owners[n]]
		var frame: Transform3D = prop["transform"]
		var kin := _ahead_kin[owners[n]]
		var spot := surveyed[n]
		spot["prop"] = owners[n]
		spot["kind"] = prop["id"]
		spot["yaw"] = rad_to_deg(frame.basis.get_euler(EULER_ORDER_YXZ).y)
		spot["kin"] = kin
		spots.append(spot)
		_places.append({"at": spot["at"], "exposure": spot["exposure"]})

	survey_ms = (Time.get_ticks_usec() - started) / 1000.0 + nav.bake_ms
	GSLog.debug(CHANNEL, "surveyed the map for the bots", {
		"map": str(doc.get("id", "")), "spots": spots.size(), "nav_ms": snappedf(nav.bake_ms, 0.1), "ms": snappedf(survey_ms, 0.1),
	})
	_start_annotator(map, props, usable, catalogue)


## Sets the annotator going over the baked mesh, told which pieces of furniture a prop may be.
func _start_annotator(map: Node3D, props: Array, usable: Array[int], _catalogue: Object) -> void:
	_job = null
	annotations = null
	if not nav.is_ready() or nav.mesh == null:
		_surveyed = _first_survey
		return
	var job := PhNavAnnotator.new(nav.mesh, map.get_world_3d())
	job.agent_radius = PhPlayer.BODY_RADIUS
	job.crouch_height = PhPlayer.BODY_CROUCH
	job.climb = PhPlayer.BODY_STEP
	job.beside = float(config_of().get("bot_beside"))
	job.kin_radius = KIN_RADIUS
	job.kin_full = KIN_FULL
	job.los_fn = _los
	var physics: Object = game.get("physics")  # perf-lint: allow dynamic_call once per game
	job.collision_mask = (int(physics.call("layer_mask", &"world")) | int(physics.call("layer_mask", &"prop"))) if physics != null else 1
	var seeds := PackedVector3Array()
	for side in ["props", "hunters"]:
		for i in range(2):
			var spawn: Array = map.call("spawn", side, i)
			seeds.append(spawn[0])
	job.seeds = seeds
	var piece_list: Array[Dictionary] = []
	for i in usable:
		var prop: Dictionary = props[i]
		var frame: Transform3D = prop["transform"]
		piece_list.append({
			"i": i, "frame": frame, "size": prop["size"], "kind": prop["id"],
			"kin": _ahead_kin[i],
			"yaw": rad_to_deg(frame.basis.get_euler(EULER_ORDER_YXZ).y),
		})
	job.pieces = piece_list
	job.index_pieces()
	job.random_seed = hash(str((game.get("map_doc") as Dictionary).get("id", ""))) % 65536 + 1
	_job = job
	_annotate_ms = 0.0


var _annotate_ms: float = 0.0


func _step_annotator(key: String) -> void:
	var started := Time.get_ticks_usec()
	var budget := SLICES_PER_TICK
	while budget > 0:
		var cost := _job.slice_cost()
		if cost > budget and budget < SLICES_PER_TICK:
			break
		budget -= cost
		if not _job.step():
			break
	_annotate_ms += (Time.get_ticks_usec() - started) / 1000.0
	if not _job.is_settled():
		return
	var job := _job
	_job = null
	_surveyed = key
	if job.result == null or not job.result.ok:
		GSLog.warn(CHANNEL, "the map's annotations failed; the bots use the first survey", {"why": job.result.error.message if job.result != null else "no result"})
		return
	annotations = job.result.value
	GSLog.debug(CHANNEL, "annotated the map for the bots", {"ms": snappedf(_annotate_ms, 0.1), "spots": annotations.spots.size(), "hiding": annotations.hiding.size(), "chokepoints": annotations.chokepoints.size()})
	if bool(config_of().get("bot_nav")):
		_adopt_annotations(job)


## Hiding places for the props and search places for the hunters, from the annotations: the
## spots beside a piece a prop may be, best first, apart; and those, with the chokepoints.
func _adopt_annotations(job: PhNavAnnotator) -> void:
	var ranked: Array[Dictionary] = []
	for spot in annotations.spots:
		if int(spot.get("prop", -1)) >= 0:
			ranked.append(spot)
	ranked.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["score"]) > float(b["score"]))
	var chosen: Array[Dictionary] = []
	var apart := job.spot_spacing
	for spot in ranked:
		var at: Vector3 = spot["at"]
		var crowded := false
		for other in chosen:
			if (other["at"] as Vector3).distance_to(at) < apart:
				crowded = true
				break
		if crowded:
			continue
		chosen.append(spot)
		if chosen.size() >= NAV_PLACES:
			break
	if chosen.size() < 8:
		# A map with almost no furniture beside its walls: the first survey still stands.
		GSLog.debug(CHANNEL, "too few annotated places; the bots use the first survey", {"places": chosen.size()})
		return
	spots = chosen
	stand_ins().spots_changed()
	_nav_places = true
	if float(config_of().get("bot_sweep")) <= 0.0:
		# No sweeping: the hunters keep the first survey's places and only the props use the spots.
		return
	_places.clear()
	for spot in chosen:
		_places.append({"at": spot["at"], "exposure": 1.0 - clampf(float(spot["score"]) / NAV_BEST, 0.0, 1.0), "q": clampf((float(spot["score"]) / NAV_BEST - 0.3) / 0.6, 0.0, 1.0)})
	for choke in annotations.chokepoints:
		# Where routes cross: not where a prop hides, but where a hunter sees down the way, so
		# visited, and after the places that are likelier.
		_places.append({"at": choke["at"], "exposure": 0.6, "q": 0.35})


func _los(a: Vector3, b: Vector3) -> bool:
	# the same ray as PhGame._clear_between(.., furniture = true), on one query object
	if _los_query == null:
		_los_prepare()
	_los_query.from = a
	_los_query.to = b
	return _los_space.intersect_ray(_los_query).is_empty()


func _los_prepare() -> void:
	var physics: Object = game.get("physics")  # perf-lint: allow dynamic_call once per game
	_los_space = (game as Node3D).get_world_3d().direct_space_state  # perf-lint: allow singleton_lookup once per game
	_los_query = PhysicsRayQueryParameters3D.new()  # perf-lint: allow alloc once, the query is reused
	var world_mask := int(physics.call("layer_mask", &"world")) if physics != null else 1  # perf-lint: allow dynamic_call once per game
	var prop_mask := int(physics.call("layer_mask", &"prop")) if physics != null else 0  # perf-lint: allow dynamic_call once per game
	_los_query.collision_mask = world_mask | prop_mask


## How plausible a place is for its disguise, 0..1: how many of its kind stand round it.
static func _kin_count(props: Array, kind: StringName, at: Vector3, within: float = 3.5) -> int:
	var count := 0
	for other: Dictionary in props:
		if other["id"] == kind and (other["transform"] as Transform3D).origin.distance_to(at) < within:
			count += 1
	return count


static func fit(spot: Dictionary) -> float:
	return clampf(float(int(spot.get("kin", 1)) - 1) / float(KIN_FULL - 1), 0.0, 1.0)
