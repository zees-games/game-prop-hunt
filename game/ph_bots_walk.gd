extends "ph_bots_seek.gd"

## How a stand-in walks: what it remembers, its path along the mesh, and what it does when it is stuck. The per-tick
## arithmetic is gs-sim's ([code]GSSimStandInLegs[/code]) when its library is installed; the script beside it is the
## same walk, and the fallback.

## True (the default): the walk is asked of gs-sim; false: in script. The cvar `ph_native_walk`.
static var native_walk: bool = true

## Overriding one of these keeps the whole walk in script.
const WALK_HOOKS: PackedStringArray = ["_walk_to", "_next_corner", "_walk", "_unstick", "_pick_spot", "_hidden_tick", "_seek",
	"_goal_place", "_state_of", "_drop_path"]

## Whether the walk may be native: -1 not asked yet.
var _legs_ported: int = -1


func _state_of(player: PhPlayer) -> Dictionary:  # perf-lint: allow untyped_array once a stand-in
	var known: Variant = _state.get(player.player_id)
	if known == null:
		var seed := hash(String(player.player_id))
		known = {  # perf-lint: allow alloc once a stand-in
			"aim": GSBotAim.new(seed, settings()),
			"stream": GSRandomStream.new(seed, &"ph_bot"),
			"goal": Vector3.INF, "path": PackedVector3Array(), "corner": 0, "path_at": -INF,
			"mode": &"", "stuck": [player.controller.state.position, now()],  # perf-lint: allow alloc once a stand-in
			"spot": {}, "bad": [], "sprint": false, "legs": null,  # perf-lint: allow alloc once a stand-in
			"search": null, "doubt": {}, "test": {}, "tested_at": -INF, "cleared": {},  # perf-lint: allow alloc once a stand-in
			"prey": StringName(), "prey_seen_at": -INF, "prey_at": Vector3.INF,  # perf-lint: allow alloc once a stand-in
			"hunter_seen_at": -INF, "hunter_at": Vector3.INF, "seek_dirty": true,
		}
		_state[player.player_id] = known
	return known


func aim_of(player: PhPlayer) -> GSBotAim:
	return _state_of(player)["aim"]


## Walks [param player] along the mesh to [param goal]. Returns true when there.
func _walk_to(player: PhPlayer, command: GSFpsCommand, state: Dictionary, goal: Vector3, sprint: bool, look: bool = true) -> bool:  # perf-lint: allow untyped_array the script fallback of the native walk
	var legs := _legs_of(state)
	if legs != null:
		return _walk_native(legs, player, command, state, goal, sprint, look)

	var at := player.controller.state.position
	var flat := Vector2(goal.x - at.x, goal.z - at.z).length()

	if flat < 0.45 and absf(goal.y - at.y) < 1.2:
		state["path"] = PackedVector3Array()
		return true

	var t := now()
	var path: PackedVector3Array = state["path"]
	if path.is_empty() or (state["goal"] as Vector3).distance_to(goal) > 1.0 or t - float(state["path_at"]) > 3.0:
		path = nav.path(at, goal) if nav.is_ready() else PackedVector3Array()
		if path.size() < 2:
			path = PackedVector3Array([at, goal])  # perf-lint: allow alloc the script fallback of the native walk
		state["path"] = path
		state["corner"] = 1
		state["goal"] = goal
		state["path_at"] = t

	var corner := _next_corner(state, at)
	var dir := Vector3(corner.x - at.x, 0.0, corner.z - at.z)

	if t < float(state.get("sidestep_until", -INF)) and dir.length() > 0.01:
		dir = dir.normalized().rotated(Vector3.UP, deg_to_rad(110.0) * float(state.get("sidestep_side", 1.0)))

	if look:
		_look(player, command, Vector3(corner.x, player.eye_position().y + (corner.y - at.y) * 0.5, corner.z))
	_walk(command, dir)
	# Slow for the last metre, or a body overshoots the place beside the piece.
	if flat < 1.0:
		command.move *= clampf(flat, 0.35, 1.0)
	command.set_button(GSFpsCommand.BUTTON_SPRINT, sprint)
	_unstick(player, command, state)
	return false


func _next_corner(state: Dictionary, at: Vector3) -> Vector3:  # perf-lint: allow untyped_array the stand-in's state record
	var legs := _legs_of(state)
	if legs != null:
		return legs.call(&"next_corner", at)  # perf-lint: allow dynamic_call the native walk, one call
	var path: PackedVector3Array = state["path"]
	var corner: int = state["corner"]
	while corner < path.size() - 1 and Vector2(path[corner].x - at.x, path[corner].z - at.z).length() < 0.4 \
			and absf(path[corner].y - at.y) < 0.9:
		corner += 1
	state["corner"] = corner
	return path[mini(corner, path.size() - 1)] if not path.is_empty() else at


## Moves along [param world_dir] (flat) whatever way the view is turned.
static func _walk(command: GSFpsCommand, world_dir: Vector3) -> void:
	var flat := Vector3(world_dir.x, 0.0, world_dir.z)
	if flat.length() < 0.01:
		command.move = Vector2.ZERO
		return
	flat = flat.normalized()
	var yaw := deg_to_rad(command.yaw)
	var forward := Vector3(-sin(yaw), 0.0, -cos(yaw))
	var right := Vector3(cos(yaw), 0.0, -sin(yaw))
	command.move = Vector2(flat.dot(right), flat.dot(forward)).limit_length(1.0)


## Turns toward [param point] at the bot's turn rate.
func _look(player: PhPlayer, command: GSFpsCommand, point: Vector3) -> void:
	var view := aim_of(player).look_at_point(player.eye_position(), point, dt())
	command.yaw = view.x
	command.pitch = clampf(view.y, -60.0, 60.0)


## Steps aside, then asks for a fresh path, when it has not moved in a second. Never a hop:
## a disguised prop that hops is a sink in mid-air (the first play test's sliding, jumping
## furniture in the hallway was stand-ins doing exactly that). A hop only as a person.
func _unstick(player: PhPlayer, command: GSFpsCommand, state: Dictionary) -> void:  # perf-lint: allow untyped_array the script fallback of the native walk
	var mark: Array = state["stuck"]  # perf-lint: allow untyped_array the script fallback of the native walk
	var at := player.controller.state.position
	var t := now()
	if t - float(mark[1]) < 1.0:
		return
	var stuck := Vector2(at.x - (mark[0] as Vector3).x, at.z - (mark[0] as Vector3).z).length() < 0.3
	if stuck and player.controller.state.mode == GSFpsState.Mode.GROUND:
		var stream: GSRandomStream = state["stream"]
		if int(state.get("stuck_count", 0)) % 2 == 0 and not player.is_disguised():
			command.set_button(GSFpsCommand.BUTTON_JUMP, true)
		else:
			state["sidestep_until"] = t + 0.7
			state["sidestep_side"] = 1.0 if stream.next_unit() < 0.5 else -1.0
		state["path"] = PackedVector3Array()
		state["stuck_count"] = int(state.get("stuck_count", 0)) + 1
		if int(state["stuck_count"]) >= 3:
			state["stuck_count"] = 0
			_give_up_place(player, state)
	else:
		state["stuck_count"] = 0
	state["stuck"] = [at, t]  # perf-lint: allow alloc the script fallback of the native walk


## Stuck three times over: the place it was going to is dropped, and a prop that cannot reach its place takes
## another one.
func _give_up_place(player: PhPlayer, state: Dictionary) -> void:  # perf-lint: allow untyped_array a stuck stand-in only
	state["goal_place"] = {}  # perf-lint: allow alloc a stuck stand-in only
	if int(game.call("team_of", player.player_id)) != PROPS or state["mode"] == &"hidden":  # perf-lint: allow dynamic_call a stuck stand-in only
		return
	var spot: Dictionary = state["spot"]  # perf-lint: allow untyped_array a stuck stand-in only
	if not spot.is_empty() and int(spot.get("prop", -1)) >= 0:
		(state["bad"] as Array).append(int(spot["prop"]))
	if state["mode"] == &"fleeing":
		state["mode"] = &"hidden"
	else:
		_pick_spot(player, state)


## The next [method _walk_to] asks for a fresh path.
func _drop_path(state: Dictionary) -> void:  # perf-lint: allow untyped_array the stand-in's state record
	state["path"] = PackedVector3Array()
	var legs: RefCounted = state["legs"]
	if legs != null:
		legs.call(&"drop_path")  # perf-lint: allow dynamic_call the native walk, one call


## Takes another hiding place (ph_bots.gd).
func _pick_spot(_player: PhPlayer, _state: Dictionary, _near: float = INF, _kind: StringName = &"") -> void:  # perf-lint: allow untyped_array a stub
	pass


## The stand-in's native walk ([code]GSSimStandInLegs[/code]), made on its first step from the mark the script would
## have used; null in script mode, with no library, or when a game's own script overrides a step of the walk.
func _legs_of(state: Dictionary) -> RefCounted:  # perf-lint: allow untyped_array the stand-in's state record
	if _legs_ported < 0:
		_legs_ported = 1 if GSSim.has(&"stand_in_legs") and stand_ins().stock(WALK_HOOKS, "prop hunt stand-in walk") else 0
	if not native_walk or _legs_ported == 0:
		state["legs"] = null
		return null
	var legs: RefCounted = state["legs"]
	if legs == null:
		legs = ClassDB.instantiate(GSSim.MODULES.get(&"stand_in_legs", &""))  # perf-lint: allow dynamic_call,alloc once a stand-in; MODULES.get keeps an older gs-sim parsing
		var mark: Array = state["stuck"]  # perf-lint: allow untyped_array the stand-in's state record
		legs.call(&"reset", mark[0], mark[1])  # perf-lint: allow dynamic_call once a stand-in
		state["legs"] = legs
	return legs


## [method _walk_to] with the path, the corner, the sidestep and the stuck clock in gs-sim. The mesh, the aim, the
## random stream and what giving up means stay here, asked in the script's order.
func _walk_native(legs: RefCounted, player: PhPlayer, command: GSFpsCommand, state: Dictionary, goal: Vector3, sprint: bool, look: bool) -> bool:  # perf-lint: allow untyped_array the stand-in's state record
	var at := player.controller.state.position
	var t := now()
	var want := int(legs.call(&"step", at, goal, t))  # perf-lint: allow dynamic_call the native walk
	if want == 0:
		return true
	if want == 2:
		var path := nav.path(at, goal) if nav.is_ready() else PackedVector3Array()
		legs.call(&"set_path", path, at, goal, t)  # perf-lint: allow dynamic_call a fresh path only
	var corner: Vector3 = legs.call(&"next_corner", at)  # perf-lint: allow dynamic_call the native walk
	if look:
		var point: Vector3 = legs.call(&"look_point", at, corner, player.eye_position().y)  # perf-lint: allow dynamic_call the native walk
		_look(player, command, point)
	command.move = legs.call(&"stride", at, corner, command.yaw, t)  # perf-lint: allow dynamic_call the native walk
	command.set_button(GSFpsCommand.BUTTON_SPRINT, sprint)

	var grounded := player.controller.state.mode == GSFpsState.Mode.GROUND
	var count := int(legs.call(&"stuck", at, t, grounded))  # perf-lint: allow dynamic_call the native walk
	if count < 0:
		return false
	if count % 2 == 0 and not player.is_disguised():
		command.set_button(GSFpsCommand.BUTTON_JUMP, true)
	else:
		var stream: GSRandomStream = state["stream"]
		legs.call(&"sidestep", t + 0.7, 1.0 if stream.next_unit() < 0.5 else -1.0)  # perf-lint: allow dynamic_call a stuck stand-in only
	if count + 1 >= 3:
		_give_up_place(player, state)
	return false
