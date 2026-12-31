extends GSSpectatorHost

const PhPlayer := preload("ph_player.gd")

## Where somebody who is out looks, and what the server lets them see: [GSSpectatorHost] with this game's numbers.
## No delay: every client already receives every player's live position, so one would hide nothing. No `class_name`; reached by preload from [PhGame], which hands it two dictionaries so there is no cycle.

const CHANNEL := "ph.spectate"

## How far above the floor a faller's death camera hangs, looking straight down the drop.
## A fall is recorded at the kill height, where nothing is worth seeing, so the camera goes back up over the point they left.
const DROP_CAM_RISE := 6.0

## player id -> PhPlayer. The world's own dictionary, shared rather than copied, so a join is visible here the moment the world has it.
var players: Dictionary = {}

## player id -> team id. Also the world's own.
var sides: Dictionary = {}

## [member PhConfig.spectate_camera], applied when the rules are built.
var force_camera: int = 0


func _init() -> void:
	death_cam_seconds = 1.5
	freeze_cam_seconds = 1.5
	chase_distance = 4.6
	chase_height = 1.2
	history_seconds = 0.0
	eye_height = 0.0
	prefer_own_side = true
	guard_roam = true
	fixed_index_fn = func(_key: String) -> int: return 0


func _channel() -> String:
	return CHANNEL


func _tune_rules(r: GSSpectatorRules) -> GSSpectatorRules:
	r.force_camera = clampi(force_camera, 0, 2)
	# Dead players stay dead until the next round, so a list including them would be bodies at the kill height.
	r.cycle_includes_dead = false
	r.delay_ticks = 0
	return r
