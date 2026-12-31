extends RefCounted

## The players' movement tick as one native loop: gs-player-controller's roster rows (its API 88), one row a player.
## This holds the rows and their seats; gs-sim's game step runs them (`GSSimRosterStep.run_props`).

const PhPlayer := preload("ph_player.gd")
const ROSTER_ROWS := "res://addons/gs_player_controller/fp/nodes/gs_fps_roster_rows.gd"

var _rows: RefCounted = null
var _step: RefCounted = GSNativeHooks.make(&"GSSimRosterStep", "nobody moves")
var _seated: Array[PhPlayer] = []
var _stale := true


func _init() -> void:
	if ResourceLoader.exists(ROSTER_ROWS):
		_rows = (load(ROSTER_ROWS) as GDScript).new()


## Somebody joined or left: the rows are made again before the next tick.
# hot-script: runs when somebody joins or leaves, not per tick
func reseat() -> void:
	_stale = true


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
