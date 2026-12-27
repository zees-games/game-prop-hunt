extends RefCounted

## The players' movement tick as one native loop: gs-player-controller's roster rows (its API 88), one row a player.
## An aimed weapon slows its row; a loose disguise is fitted after everybody has moved ([method PhPlayer.refit]).
## [method ready] is false on an older addon or without the native class: the game then ticks each player itself.

const PhPlayer := preload("ph_player.gd")
const ROSTER_ROWS := "res://addons/gs_player_controller/fp/nodes/gs_fps_roster_rows.gd"
## The rows' `After` values.
const AFTER_NEVER := 0
const AFTER_ALWAYS := 1

var _rows: RefCounted = null
var _seated: Array[PhPlayer] = []
var _stale := true


func _init() -> void:
	if ResourceLoader.exists(ROSTER_ROWS):
		_rows = (load(ROSTER_ROWS) as GDScript).new()


## Somebody joined or left: the rows are made again before the next tick.
# hot-script: runs when somebody joins or leaves, not per tick
func reseat() -> void:
	_stale = true


## Whether [method tick] may run for [param players] now.
# hot-script: one question to the addon a tick, no loop over players
func ready(players: Dictionary) -> bool:  # perf-lint: allow untyped_array the game's own table
	if _rows == null:
		return false
	if _stale:
		_seat(players)
	return _rows.call(&"ready")  # perf-lint: allow dynamic_call an addon script older pins lack; once a tick


# hot-script: runs once after a join or a leave, not per tick
func _seat(players: Dictionary) -> void:  # perf-lint: allow untyped_array the game's own table
	_stale = false
	_seated.clear()
	var controllers: Array[GSFpsController] = []  # perf-lint: allow alloc once per join
	var nodes: Array[Node3D] = []  # perf-lint: allow alloc once per join
	for key: StringName in players:
		var player: PhPlayer = players[key]
		_seated.append(player)
		controllers.append(player.controller)
		nodes.append(player)
	_rows.call(&"set_rows", controllers, nodes)  # perf-lint: allow dynamic_call an addon script older pins lack; once per join


## Ticks everybody alive and in play: commands, one native call for the movement, then the disguises' hitboxes.
# hot-script: gathers the game's own state (keys, aim, disguise) into columns; the walk is GSSimRosterLanes.run
func tick(tick_number: int, delta: float) -> void:
	var on := PackedByteArray()
	var scales := PackedFloat64Array()
	var after := PackedByteArray()
	for player in _seated:
		var moves := player.is_alive() and not player.watching and player.before_tick(delta)
		on.append(int(moves))
		scales.append(player.aim_scale() if moves else 1.0)
		after.append(AFTER_ALWAYS if player.is_disguised() and not player.disguise.locked else AFTER_NEVER)
	_rows.set(&"on", on)  # perf-lint: allow dynamic_call one column for everybody, once a tick
	_rows.set(&"scales", scales)  # perf-lint: allow dynamic_call one column for everybody, once a tick
	_rows.set(&"after_rows", after)  # perf-lint: allow dynamic_call one column for everybody, once a tick

	var due: PackedInt64Array = _rows.call(&"tick", tick_number, delta)  # perf-lint: allow dynamic_call an addon script older pins lack; once a tick
	for row in due:
		_seated[row].refit()
