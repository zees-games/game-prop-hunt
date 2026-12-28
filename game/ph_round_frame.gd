extends RefCounted
## gs-sim's round frame for this game: every player's body, beacon and flashlight, and the killcam's record and replay,
## each in one native call a frame. There is no script version: without the library nobody is drawn.

## The two sides' colours, props then hunters.
const TEAM_COLOURS: Array[Color] = [
	Color(0.30, 0.58, 0.96),
	Color(0.97, 0.56, 0.16),
]
## Nobody's side.
const PLAIN := Color(0.7, 0.7, 0.7)
## gs-sim's WATCHERS, PROPS and RIGS.
const FLAGS := 1 | 4 | 8

static var _native: Object = null
static var _asked := false
static var _alone := GSHumanoidFigureBatch.new()

## The shared native pass, or null (said once) without the gs-sim library.
static func native() -> Object:
	if _native != null or _asked:
		return _native

	_asked = true

	if not GSSim.has(&"round_frame"):
		push_error("[ph] drawing the players needs gs-sim's round_frame: install the gs-sim library")
		return null

	_native = ClassDB.instantiate(GSSim.MODULES[&"round_frame"])
	var slots := {}

	for def in ZeeWeaponPack.weapons():
		slots[def.id] = def.slot

	# perf-lint: allow dynamic_call the library is optional
	_native.call(
		&"setup", FLAGS, Vector2(1.6, 1.6), GSHumanoidFigure.AIM_LIMIT, ZeeWeaponNet.FIRE_SEQ_WRAP, PackedColorArray(TEAM_COLOURS), PLAIN, slots
	)
	return _native


## Draws one player outside the frame loop: a tool, a suite.
static func one(body: Node, hidden: bool, at: Vector3, colour: Color, batch: GSHumanoidFigureBatch) -> bool:
	var pass_native := native()

	if pass_native == null:
		return false

	# perf-lint: allow dynamic_call the library is optional
	return pass_native.call(
		&"one", body, hidden, at, colour, body.get_process_delta_time(), batch if batch != null else _alone
	)
