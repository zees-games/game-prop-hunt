extends RefCounted
## The replicated half of every seated player and toy, through gs-sim's [code]GSSimSeatWire[/code] in one call a
## tick. Movement and the weapon's fields are its own; the tables here are this game's: `[target, op, source, a, b]`.

## What the world left a player as, onto the behaviour.
const PULLS: Array[Array] = [
	["net_health", "copy", "health.health"],
	["net_max_health", "copy", "health.max_health"],
	["net_points", "clamp", "points", 0, 65535],
	["net_watching", "copy", "watching"],
	["net_taunt_meter", "copy", "taunt_meter"],
	["net_reveal_wait", "ceil", "reveal_wait", 0, 1023],
	["net_blind", "copy", "blinded"],
	["net_beacon", "any", "beacon", "marked"],
	["net_marked", "and_not", "marked", "beacon"],
	["net_flashlight", "copy", "flashlight"],
]

## The server's alone: the client's own warps and ping_ms differ from the snapshot (a predicted pad, replays), so
## copying them made the prediction disagree with every snapshot (a replay storm).
const SERVER_PULLS: Array[Array] = [
	["net_ping", "clamp", "ping_ms", 0, 1023],
	["net_warp", "mask", "warps", 15],
]

## A snapshot onto a mirrored player: what the server decided about it.
const ADOPTS: Array[Array] = [
	["health.max_health", "least", "net_max_health", 1.0],
	["health.health", "copy", "net_health"],
	["health.alive", "above", "net_health", 0.0],
	["points", "copy", "net_points"],
	["ping_ms", "copy", "net_ping"],
	["watching", "copy", "net_watching"],
	["taunt_meter", "copy", "net_taunt_meter"],
	["reveal_wait", "float", "net_reveal_wait"],
	["blinded", "copy", "net_blind"],
	["beacon", "and_not", "net_beacon", "net_marked"],
	["marked", "copy", "net_marked"],
	["flashlight", "copy", "net_flashlight"],
]

## What a peer asked for besides its movement.
const COMMANDS: Array[Array] = [
	["wanted_slot", "copy", "last_slot"],
	["aiming", "copy", "last_aim"],
]

## A command onto the behaviour, for gs-sim's [code]GSSimNetPlayerWork[/code]: `[target, op, source, bits]`.
const INPUTS: Array[Array] = [
	["last_move", "copy", "move"],
	["last_slot", "copy", "slot"],
	["last_aim", "copy", "aim"],
]

## And onto its player.
const SEAT_INPUTS: Array[Array] = [
	["wanted_slot", "copy", "slot"],
	["aiming", "copy", "aim"],
]

static var _wire: Object = null
static var _work: RefCounted = null


## A player's input and tick, one object for every behaviour, or null without the library.
static func work() -> RefCounted:
	if _work == null:
		_work = GSNativeHooks.make(&"GSSimNetPlayerWork", "players take no input and do not tick")
		if _work != null:
			_work.setup(INPUTS, SEAT_INPUTS, &"step_controller", true, false, false)

	return _work


## The one wire every behaviour shares, or null without the library.
static func wire() -> Object:
	if _wire == null and GSSim.has(&"seat_wire"):
		_wire = ClassDB.instantiate(&"GSSimSeatWire")
		_wire.call(&"setup", PULLS, SERVER_PULLS, ADOPTS, COMMANDS, true)  # perf-lint: allow dynamic_call the library is optional

	return _wire


## The commands the peers sent, onto their players. A bot has no peer and is left alone.
static func commands(behaviours: Dictionary) -> void:
	var native := wire()

	if native != null:
		native.call(&"commands", behaviours)  # perf-lint: allow dynamic_call the library is optional


## The ticked world onto everything replicated: players, then props and toys. A freed prop leaves [param bodies].
static func pull_world(behaviours: Dictionary, bodies: Dictionary, toys: Array) -> void:  # perf-lint: allow untyped_array behaviours of two kinds
	var native := wire()

	if native != null:
		native.call(&"pull_bodies", bodies, toys)  # perf-lint: allow dynamic_call the library is optional
		native.call(&"pull_all", behaviours, GSFpsNetSync.timer_scale)  # perf-lint: allow dynamic_call the library is optional


## One player, on registration or after a predicted tick.
static func pull(behaviour: GSNetBehaviour) -> void:
	var native := wire()

	if native != null:
		native.call(&"pull", behaviour, GSFpsNetSync.timer_scale)  # perf-lint: allow dynamic_call the library is optional


## One prop or toy, on registration.
static func pull_body(behaviour: GSNetBehaviour) -> void:
	var native := wire()

	if native != null:
		native.call(&"pull_bodies", {}, [behaviour])  # perf-lint: allow dynamic_call the library is optional


## A snapshot, onto the player it is about. A predicted player's node is not moved.
static func applied(behaviour: GSNetBehaviour, tick: int) -> void:
	var native := wire()

	if native != null:
		native.call(&"applied", behaviour, tick, GSFpsNetSync.timer_scale, false)  # perf-lint: allow dynamic_call the library is optional


## A frame between snapshots, onto a remote player.
static func interpolated(behaviour: GSNetBehaviour) -> void:
	var native := wire()

	if native != null:
		native.call(&"interpolated", behaviour, GSFpsNetSync.timer_scale)  # perf-lint: allow dynamic_call the library is optional
