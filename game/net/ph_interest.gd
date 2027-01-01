extends GSNetInterest

const PhGame := preload("../ph_game.gd")

## Who a client is told about: everybody, except that a hunter is told nothing about the props while they hide.
## The blindfold made true on the wire: a client never told where somebody is cannot draw them, whatever it does to its renderer.
## Evaluated every snapshot with nothing lingering, unlike the default's quarter-second cache: a prop sent for a second after the hide began would show where everybody ran.

## The world whose phase and sides this reads. Set by the bridge.
var game: PhGame = null

var _native: RefCounted = GSNativeHooks.make(&"GSSimPropInterest", "no client is told about anybody")


func _init() -> void:
	strategy_name = "prophunt"
	evaluation_interval_sec = 0.0


## One peer's whole list in one call to gs-sim.
@warning_ignore("native_method_override")
# hot-script: hook the native tick asks it only where a game overrides it. Per-tick work here: WRITE IT IN RUST.
func _evaluate_into(out: Variant, observer: Object, all: Variant, _context: Dictionary) -> void:
	if _native != null:
		_native.fill(out, observer, all, game)
