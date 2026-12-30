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

static var _alone := GSHumanoidFigureBatch.new()
## The shared native pass, or null (said once) without the gs-sim library.
static var native: RefCounted = _make_native()

## The shared native pass, or null (said once) without the gs-sim library.
static func _make_native() -> RefCounted:
	var made: RefCounted = GSNativeHooks.make(&"GSSimRoundFrame", "prop hunt's players are not drawn")
	if made == null:
		return null
	var slots: Dictionary[Variant, Variant] = {}
	for def in ZeeWeaponPack.weapons():
		slots[def.id] = def.slot
	made.setup(
		FLAGS, Vector2(1.6, 1.6), GSHumanoidFigure.AIM_LIMIT, ZeeWeaponNet.FIRE_SEQ_WRAP, PackedColorArray(TEAM_COLOURS), PLAIN, slots
	)
	return made


## Draws one player outside the frame loop: a tool, a suite.
# native-twin: GSSimRoundFrame.one
static func one(body: Node, hidden: bool, at: Vector3, colour: Color, batch: GSHumanoidFigureBatch) -> bool:
	return native != null and native.one(
		body, hidden, at, colour, body.get_process_delta_time(), batch if batch != null else _alone
	)
