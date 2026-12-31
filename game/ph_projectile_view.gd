extends GSSimPropFlightNode

const PhProjectiles := preload("ph_projectiles.gd")

## Every grenade the world is flying, drawn. Client side; game-fatal-contact's `FcProjectileView`, copied.
## Reads the simulation's list once a frame and moves one node per entry, writing nothing back. A grenade is its own model from zee-gs-weapons' art table with a small red fuse light:
## without one a frag fourteen metres away was two brown pixels, and a grenade nobody sees is one nobody gets away from.

const ROUND_RADIUS := 0.11
const ROUND_COLOUR := Color(1.0, 0.62, 0.22)
const FUSE_COLOUR := Color(1.0, 0.18, 0.12)

## The layer whose list is drawn.
var projectiles: PhProjectiles = null

var _drawn: Dictionary = {}
var _flight: RefCounted = GSNativeHooks.make(&"GSSimPropFlight", "no grenade is drawn")
var _round_mesh: SphereMesh = null
var _round_material: StandardMaterial3D = null


func _ready() -> void:
	# Top level, so the world's position is the only one.
	top_level = true


func drawn_count() -> int:
	return _drawn.size()


func clear() -> void:
	for node in _drawn.values():
		(node as Node3D).queue_free()
	_drawn.clear()
