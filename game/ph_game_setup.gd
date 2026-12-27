extends "ph_game_rotation.gd"

## The setup half of [code]ph_game.gd[/code]: the effects, progress and spectate nodes, sides drawn and set, a hunter armed, movement adopted.

## Where a host that runs this game with no server (the client shell's Solo play) publishes
## the map packs it mounted for it. See [GSGameMapPacks].
const SOLO_SERVICE := &"gs_solo"

signal side_changed(player_id: StringName, side: int)
signal achievement_earned(player_id: StringName, title: String, points: int)
signal player_armed(player_id: StringName, weapon_id: StringName)

## Aim-down-sights numbers (`zee_ads_rules`, REPLICATED): the server's cfg over the shipped defaults, handed to every weapon
## rig. Bound by the module and followed by a client, so its prediction agrees. Nothing sets the aim bit yet.
var ads_rules: ZeeAdsRules = ZeeAdsRules.load_config()
## The burst drawn where a grenade went off (gs-fx).
const BLAST_FX := &"blast"
var effects: GSFxManager = null
## Who has had the hunters' role, for [GSTeamRotation].
var hunter_history: Dictionary = {}
const HUNTERS := 2
var map: PhMap = null

## The F9 spawn edits over [member map] (gs-game), kept across map changes.
var spawn_model: GSGameMapEditSpawns = null
## The map this round is played on.
var map_doc: Dictionary = {}

## The map the start menu asked for, kept until it can be laid out (its pack may still be arriving).
var start_map_id: StringName = asked_start_map()

## The map the next round plays, set by the players' vote or an operator, used once.
var next_map_id: StringName = &""

## What the start menu's player set by hand, over what a map asks for.
var start_changes: Dictionary[String, bool] = asked_changes()
var match_node: GSMatch = null
const PhMap := preload("ph_map.gd")
const PhSpawnEdit := preload("ph_spawn_edit.gd")
const PhPaths := preload("ph_paths.gd")
const PhPlayer := preload("ph_player.gd")
const PhProgress := preload("ph_progress.gd")
const PhProjectiles := preload("ph_projectiles.gd")
const PhRows := preload("ph_rows.gd")
const PhSpectate := preload("ph_spectate.gd")
## player id -> PhPlayer.
var players: Dictionary = {}
## Everybody's movement tick as one native loop.
var _rows := PhRows.new()
var progress: PhProgress = null
## The hunters' grenades in flight (`ph_projectiles.gd`): flown on the server and solo, and as
## copies on a client from the LAUNCH events (`PhNetBridge`), which decide nothing.
var projectiles: PhProjectiles = null
## The two sides. Fixed ids, because the whole game is about which of the two somebody is.
const PROPS := 1
var round_number: int = 0
var _round_seed: int = 0
## player id -> side.
var sides: Dictionary = {}
var spectate: PhSpectate = null
var _tick: int = 0
## False: every `players_on` walks the players again (what `headless_roster_turn` compares with).
static var keep_rosters: bool = true
var _rosters: Dictionary[int, Array] = {}
var _rosters_kept: bool = false
var _push_feet: PackedVector3Array = PackedVector3Array()
var _push_velocities: PackedVector3Array = PackedVector3Array()
var _push_radii: PackedFloat64Array = PackedFloat64Array()
var _push_heights: PackedFloat64Array = PackedFloat64Array()
@export var authoritative: bool = true
@export_range(1, 240, 1) var tick_rate: int = 64
## Whether the map is drawn. A client sets it.
@export var draw_world: bool = false


## The gravity the movement is tuned against, on this world's own physics SPACE: a project
## setting does not travel with a delivered pack.
func _apply_gravity() -> void:
	var world := get_world_3d()

	if world == null:
		return

	PhysicsServer3D.area_set_param(world.space, PhysicsServer3D.AREA_PARAM_GRAVITY, config.gravity)


## The server's movement numbers (its HELLO), so this client predicts with what the server simulates.
func adopt_movement(move: PackedFloat32Array, auto_hop: bool) -> void:
	if move.size() < 9:
		return
	config.run_speed = move[0]
	config.walk_speed_scale = move[1]
	config.jump_height = move[2]
	config.gravity = move[3]
	config.air_accelerate = move[4]
	config.accelerate = move[5]
	config.friction = move[6]
	config.stop_speed = move[7]
	config.crouch_speed_scale = move[8]
	config.auto_bunny_hop = auto_hop
	_apply_gravity()
	if projectiles != null:
		projectiles.set_gravity(config.gravity)
	if map != null:
		map.gravity = config.gravity
	for id: StringName in players:
		(players[id] as PhPlayer).retune()


func _build_effects() -> void:
	if authoritative and not draw_world:
		return

	var fx := GSFxCatalogue.new()

	var go := GSFxDef.new()
	go.id = &"go"
	go.kind = GSFxDef.Kind.SCREEN
	go.flash_peak = 0.18
	go.flash_colour = Color(0.98, 0.86, 0.35, 1.0)
	go.flash_decay_ms = 380
	fx.add(go)

	var hurt := GSFxDef.new()
	hurt.id = &"hurt"
	hurt.kind = GSFxDef.Kind.SCREEN
	hurt.flash_peak = 0.3
	hurt.flash_colour = Color(0.9, 0.1, 0.1, 1.0)
	hurt.flash_decay_ms = 260
	fx.add(hurt)

	# A grenade going off: a fireball, smoke, sparks and a light (game-fatal-contact's scene, copied). At
	# every quality: where something went off is information, not decoration.
	var blast := GSFxDef.new()
	blast.id = BLAST_FX
	blast.scene_path = PhPaths.rebase("res://scenes/fx/explosion.tscn")
	blast.lifetime_ms = 1400
	blast.cost = 10
	blast.priority = 85
	blast.max_distance = 140.0
	fx.add(blast)

	effects = GSFxManager.new()
	effects.name = "Effects"
	effects.catalogue = fx
	effects.config = GSFxConfig.new()
	effects.register_as_service = false
	add_child(effects)
	GSLog.result(CHANNEL, "the effects layer", effects.setup())


func _build_spectate() -> void:
	spectate = PhSpectate.new()
	spectate.name = "Spectate"
	spectate.players = players
	spectate.sides = sides
	spectate.authoritative = authoritative
	spectate.tick_rate = tick_rate
	spectate.force_camera = config.spectate_camera
	add_child(spectate)

	var ready_now := spectate.setup()

	if not ready_now.ok:
		GSLog.warn(CHANNEL, "spectating is off", {"why": ready_now.error.message})
		remove_child(spectate)
		spectate.queue_free()
		spectate = null


func _build_progress() -> void:
	if not authoritative or not config.keep_progress:
		return

	progress = PhProgress.new()
	progress.name = "Progress"
	progress.players = players
	progress.sides = sides
	add_child(progress)

	var ready_now := progress.setup(config.progress_directory, config.report_progress)

	if not ready_now.ok:
		GSLog.warn(CHANNEL, "progress is off", {"why": ready_now.error.message})
		remove_child(progress)
		progress.queue_free()
		progress = null
		return

	progress.earned.connect(func(id: StringName, title: String, points: int) -> void:
		achievement_earned.emit(id, title, points)
	)


## Who hunts this round: [GSTeamRotation], with the server's mode and the players' wishes.
func _draw_sides() -> void:
	var keys: Array[StringName] = []

	for id: StringName in players:
		keys.append(id)

	keys.sort_custom(func(a: StringName, b: StringName) -> bool: return String(a) < String(b))

	var wishes := {}

	if config.allow_side_choice:
		for id in keys:
			match (players[id] as PhPlayer).side_wish:
				HUNTERS:
					wishes[id] = 1
				PROPS:
					wishes[id] = -1

	# A map may ask for its own share of hunters: a big school with a hiding place every few
	# metres wants more of them than a cottage (`ph-bots-map-spread-1`).
	var want := config.hunters_for(keys.size(), float(map_doc.get("players_per_hunter", 0.0)) if not start_changes.has("ph_players_per_hunter") else 0.0)
	var picked: Dictionary = GSTeamRotation.pick(
		keys, want, config.hunter_pick as GSTeamRotation.Mode, hunter_history, _round_seed, wishes
	)
	GSTeamRotation.note(hunter_history, keys, picked["picked"], round_number)

	for id in keys:
		_set_side(id, HUNTERS if (picked["picked"] as Array).has(id) else PROPS)

	if not keys.is_empty():
		GSLog.debug(CHANNEL, "hunters drawn", {"why": str(picked["why"])})


## The players on [param side], in joining order; the array is the caller's own. During a tick the lists are kept,
## so a write to [member sides] past [method _set_side] shows from the next tick.
func players_on(side: int) -> Array[PhPlayer]:
	var out: Array[PhPlayer] = []  # perf-lint: allow alloc callers keep, sort and clear their list
	if _rosters_kept and _rosters.has(side):
		out.assign(_rosters[side])
		return out

	for id: StringName in players:
		if int(sides.get(id, 0)) == side:
			out.append(players[id])

	if _rosters_kept:
		var kept: Array[PhPlayer] = []  # perf-lint: allow alloc once a side and tick
		kept.assign(out)
		_rosters[side] = kept
	return out


## Starts keeping [method players_on]'s lists: called right before a tick's work.
func _open_rosters() -> void:
	_rosters.clear()
	_rosters_kept = keep_rosters


func _close_rosters() -> void:
	_rosters_kept = false
	_rosters.clear()


func _set_side(id: StringName, side: int) -> void:
	var player: PhPlayer = players.get(id)

	if player == null:
		return

	var was := int(sides.get(id, 0))
	sides[id] = side
	_rosters.clear()
	player.team = side

	if match_node != null and was != side:
		var _moved := match_node.switch_team(String(id), side, _tick)

	if was != side:
		side_changed.emit(id, side)


## The next map, built; also every map this server plays, as the map menu (M) lists them: `{id, name, detail, current}`.
## Solo the client's list, online the server's (the module hands it to gs-vote's map menu), so both say the same.
func map_rows() -> Array:
	var out: Array = []
	if catalogue == null:
		return out
	var now := StringName(str(map_doc.get("id", "")))
	for id in catalogue.playable(config.map_ids):
		var doc: Dictionary = catalogue.maps.get(id, {})
		var detail := str(doc.get("blurb", ""))
		if not catalogue.in_rotation(id):
			detail = ("%s (not in rotation)" % detail).strip_edges()
		var row := {"id": String(id), "name": catalogue.label_of(id), "current": id == now,
			"detail": detail}
		if doc.has("thumbnail"):
			row["thumbnail"] = str(doc["thumbnail"])
		if doc.has("banner"):
			row["banner"] = doc["banner"]
		out.append(row)
	return out


func weapon_command_for(player: PhPlayer) -> GSWeaponCommand:
	var command := GSWeaponCommand.new()
	var pending := player.controller.current_command

	if pending == null:
		return command

	command.set_button(GSWeaponCommand.BUTTON_ATTACK, pending.is_pressed(GSFpsCommand.BUTTON_USER_0))
	command.set_button(GSWeaponCommand.BUTTON_ALT, pending.is_pressed(GSFpsCommand.BUTTON_USER_1))
	command.set_button(GSWeaponCommand.BUTTON_RELOAD, pending.is_pressed(GSFpsCommand.BUTTON_USER_2))
	command.set_button(GSWeaponCommand.BUTTON_AIM, player.aiming)
	command.yaw = pending.yaw
	command.pitch = pending.pitch
	command.slot = player.wanted_slot
	return command


## Everybody against the map's toys, after they moved: a walk into a barrel or a ball
## sends it on; then the box's own tick (the awake cap, the lost sent home). Server side.
func _advance_toys(delta: float) -> void:
	if map == null or map.toys == null or map.toys.count() == 0:
		return
	_push_feet.clear()
	_push_velocities.clear()
	_push_radii.clear()
	_push_heights.clear()
	for id: StringName in players:
		var player: PhPlayer = players[id]
		if not player.is_alive() or player.watching:
			continue
		var state := player.controller.state
		var tunables := player.controller.tunables
		var radius := tunables.radius if tunables != null else 0.35
		var height := lerpf(tunables.stand_height, tunables.crouch_height, state.crouch_fraction) if tunables != null else 1.8
		var _f := _push_feet.push_back(state.position)
		var _v := _push_velocities.push_back(state.velocity)
		var _r := _push_radii.push_back(radius)
		var _h := _push_heights.push_back(height)
	if map.toys.has_method(&"push_all"):  # perf-lint: allow dynamic_call one a tick
		map.toys.call(&"push_all", _push_feet, _push_velocities, _push_radii, _push_heights)  # perf-lint: allow dynamic_call one a tick; gs-props before API 15 has no push_all
	else:
		for i in _push_feet.size():
			var _pushed := map.toys.push_from(_push_feet[i], _push_velocities[i], _push_radii[i], _push_heights[i])
	map.toys.advance(delta)


## The options the player changed in the start menu (a set of cvar names): a map's own value gives way to these.
# hot-script: read when a session opens, never per tick
static func asked_changes() -> Dictionary[String, bool]:
	var path := "res://addons/gs_game/runtime/gs_game_start_options.gd"
	var out: Dictionary[String, bool]
	if ResourceLoader.exists(path):
		out.assign(load(path).changed_keys())
	return out


## True while the start menu's choice waits to be laid out and can be.
# hot-script: runs when a map is laid out, not per tick
func _start_map_ready() -> bool:
	return start_map_id != &"" and catalogue != null and catalogue.holds(start_map_id)


## What the start menu asked for becomes the next map as soon as this session has it; a vote since then outranks it.
# hot-script: runs when a map is laid out, not per tick
func _take_start_map() -> void:
	if next_map_id == &"" and _start_map_ready():
		next_map_id = start_map_id
	if next_map_id != &"":
		start_map_id = &""


## The map this session was asked to open on (the start menu, a "Play map" link), or empty. By path:
## a GameSpice Game without the reader asks for none.
# hot-script: read when a session opens, never per tick
static func asked_start_map() -> StringName:
	var path := "res://addons/gs_game/runtime/gs_game_start_options.gd"
	return load(path).start_map() if ResourceLoader.exists(path) else solo_start_map()


## The map the client shell was asked to start solo on (`--solo-map`, a hotspot "Play map" link): its
## `start_map`, or empty with no host, no such property or none asked. Duck-typed.
# hot-script: read when a session opens, never per tick
static func solo_start_map() -> StringName:
	var host: Object = GSRegistry.get_service(SOLO_SERVICE)
	if host == null or not (&"start_map" in host):
		return &""
	return StringName(str(host.get(&"start_map")))  # perf-lint: allow all read once, at the start
