extends GSNetBehaviour

const PhNetCommand := preload("ph_net_command.gd")
const PhSeatWire := preload("ph_seat_wire.gd")
const PhPlayer := preload("../ph_player.gd")

## What a networked player replicates: the movement state, health, weapons, and the numbers a hiding prop needs about itself.
## The movement half is gs-player-controller's [GSFpsNetSync.state_specs], not copied here; its type names are strings so the addon can describe a layout without naming gs-net.
## Disguise and side are NOT per-tick fields: they change a few times a round and travel as reliable `DISGUISE`, JOIN and TEAM events (a lost snapshot would leave a client sweeping the old capsule).

## Somebody this client is watching used their weapon, [param times] times since the last
## snapshot. What a game draws a muzzle flash from.
signal weapon_used(times: int, kind: int)

var player: PhPlayer = null
var bridge: Node = null

var net_position: Vector3 = Vector3.ZERO
var net_velocity: Vector3 = Vector3.ZERO
var net_yaw: float = 0.0
var net_pitch: float = 0.0
var net_crouch: float = 0.0
var net_flags: int = 0
var net_modifiers: int = 0

## The jump timers (coyote, jump buffer, cooldown), owner only, for the owner's rewind. Opt-in on gs-player-controller API 10; see its docs/networking.md.
var net_timers: int = 0

## Hit points, and the one field with a hard cap on the wire.
## Sent against 0..1000 rather than the player's own maximum: raising `player_health` mid-round would otherwise change what every earlier number MEANT.
var net_health: float = 100.0

## What full health is: a person's, or the prop they are. For the HUD, which shows how much a
## prop has left of what it could have.
var net_max_health: float = 100.0

## Points this match and the server's ping for the player, for everybody's Tab board.
var net_points: int = 0
var net_ping: int = 0

## How full a hiding prop's forced-taunt meter is, 0..1. Owner only: a hunter who could read
## it would know who is about to make a noise.
var net_taunt_meter: float = 0.0

## Seconds before a prop may show its face again. Owner only, for the HUD.
var net_reveal_wait: int = 0

## Sitting this round out, having joined after it started.
var net_watching: bool = false

#
# Seven fields, and the call a game should make is the pack's `ZeeWeaponNet.all_specs()`; concatenating by hand and forgetting the pack's half
# presents as weapons silent for everybody but the holder. Magazine and reserve are `owner_only`: exact ammunition is information an opponent should not have.

var net_slot: int = 0
var net_magazine: int = 0
var net_reserve: int = 0
var net_fire_seq: int = 0
var net_fire_kind: int = 0
var net_reloading: bool = false
var net_switching: bool = false


## `PhPlayer.blinded`. Owner only: see [method _register_net_vars].
var net_blind: bool = false

## `PhPlayer.beacon`, or the rule's mark on the last props. Everybody's.
var net_beacon: bool = false

## Which of the two the beacon is: true for the rule's mark, false for an admin's.
var net_marked: bool = false

## `PhPlayer.flashlight`. Everybody's: the beam is drawn for the others.
var net_flashlight: bool = false

## `PhPlayer.warps`, four bits of it: how many times the server has put this player
## somewhere rather than moved them there. See [method _forget_the_path].
var net_warp: int = 0

## The last [member net_warp] this mirror acted on.
var _seen_warp: int = -1

## What this watcher last saw of that counter, so a wrap is read as uses rather than as a
## negative. One integer per watched player, which is what lets `ZeeWeaponNet` keep none.
var _seen_fire_seq: int = 0

## Retained, not cleared: a player whose packet was lost keeps moving in a straight line
## rather than stopping dead. The controller says the same of its own command.
var last_move: GSFpsCommand = GSFpsCommand.new()

## And the slot they last asked for, which is simulation state for a hunter: the arsenal is
## edge-triggered against it.
var last_slot: int = 0

## The aim button of the last command a peer sent (the sights up). The server hands it to the body, which the rig and the motor read.
var last_aim: bool = false

var last_state_tick: int = -1


func _register_net_vars() -> void:
	for spec in GSFpsNetSync.state_specs():
		var declaration := replicate(spec["property"], GSNetVar.Type[spec["type"]])

		if int(spec["bits"]) > 0:
			declaration.bits(int(spec["bits"]))

		if bool(spec["interpolated"]):
			declaration.interpolated()

		if spec["property"] == &"net_crouch":
			declaration.range_of(0.0, 1.0)

	# Owner-only jump timers, appended after the movement specs (declaration order is wire order).
	# Guarded: a shell without API 10 has no GSFpsNetSync.rewind_specs().
	if GSAddonApi.build_level("gs_player_controller") >= 10:
		for spec in GSFpsNetSync.rewind_specs():
			var _timers := replicate(spec["property"], GSNetVar.Type[spec["type"]]).bits(int(spec["bits"])).to_owner_only()

	replicate(&"net_health", GSNetVar.Type.FLOAT_RANGE).range_of(0.0, 1000.0).bits(12)
	# 14 bits, not 12: a disguise's health is a fraction, and at 12 the client drew a chair's
	# 98 as 97.9 (headless_net, "and the chair's health").
	replicate(&"net_max_health", GSNetVar.Type.FLOAT_RANGE).range_of(0.0, 1000.0).bits(14)
	replicate(&"net_points", GSNetVar.Type.UINT).bits(16)
	replicate(&"net_ping", GSNetVar.Type.UINT).bits(10).server_driven()
	replicate(&"net_watching", GSNetVar.Type.BOOL)
	var _meter := replicate(&"net_taunt_meter", GSNetVar.Type.FLOAT_RANGE).range_of(0.0, 1.0).bits(7).to_owner_only()
	var _wait := replicate(&"net_reveal_wait", GSNetVar.Type.UINT).bits(10).to_owner_only()

	for spec in ZeeWeaponNet.all_specs():
		var declaration := replicate(spec["property"], GSNetVar.Type[spec["type"]])

		if int(spec["bits"]) > 0:
			declaration.bits(int(spec["bits"]))

		if bool(spec["interpolated"]):
			declaration.interpolated()

		if bool(spec["owner_only"]):
			var _owner := declaration.to_owner_only()

		# Per-player state rather than an event, so a late joiner, a lost snapshot or a re-laid field is corrected by the next snapshot where an event is missed.
		# The blind goes to its owner alone: an opponent who received it would know the moment somebody could not see.
		# No relevance change for a beacon: every player is already always relevant (`PhNetBridge`), and turning `always_relevant` off would drop the player from snapshots.
	var _blind := replicate(&"net_blind", GSNetVar.Type.BOOL).to_owner_only()
	replicate(&"net_beacon", GSNetVar.Type.BOOL)
	replicate(&"net_marked", GSNetVar.Type.BOOL)
	replicate(&"net_flashlight", GSNetVar.Type.BOOL)
	replicate(&"net_warp", GSNetVar.Type.UINT).bits(4)


func _net_apply_input(input: GSNetInput, _tick: int) -> void:
	var command := input as PhNetCommand

	if command != null:
		last_move = command.move
		last_slot = command.slot
		last_aim = command.aim

		if player != null:
			player.wanted_slot = command.slot
			player.aiming = command.aim


## On the authority the whole game ticks as one: the first behaviour through drives the world, and the bridge says all
## of them in one call. On a predicting client the one predicted player is all it may compute.
func _net_simulate(tick: int, delta: float) -> void:
	if player == null:
		return

	if identity != null and identity.is_authoritative:
		if bridge != null:
			bridge.ensure_game_ticked(tick)
	else:
		player.controller.apply_command(last_move.duplicate_command())
		player.step_controller(tick, delta)
		pull()


## What the simulation left this player as.
func pull() -> void:
	if player != null:
		PhSeatWire.pull(self)


## The server's answer, adopted wholesale: on the owner the rewind half of reconciliation. The node of a predicted
## player is not moved, because the predictor reads it as what the client is showing.
func _net_state_applied(tick: int) -> void:
	if player != null:
		PhSeatWire.applied(self, tick)


## Every frame on a remote player.
func _net_interpolated(_tick: int) -> void:
	if player != null:
		PhSeatWire.interpolated(self)
