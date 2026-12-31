extends GSSimPhProjectiles

## A hunter's grenades in flight, and what happens where they go off; copied from game-fatal-contact's `FcProjectiles` because gs-weapon spawns nothing.
## Everything is a pure function of the tick, so the wire carries one LAUNCH per grenade; a client's copies resolve no damage and only draw the burst.
## A blast is a gs-combat shot with a splash; what it COSTS is the game's ([signal blasted], docs/design.md "Grenades").

## One projectile, mid-air, rolling, or stuck to something.
class Flying extends RefCounted:
	## This game's: the server's number for it, so a client's copy and the server's are one.
	var id: int = 0
	var spawn: GSWeaponSpawn = null
	var position: Vector3 = Vector3.ZERO
	var velocity: Vector3 = Vector3.ZERO
	var age_ticks: int = 0
	## Bounces on a fuse, and stops on whatever it touches with `sticks`.
	var sticks: bool = false
	## Stopped: on the floor, or stuck. A stopped projectile is not swept.
	var resting: bool = false
	## What a sticky stuck to, if it was a body that moves, and where on it.
	var stuck_to: Node3D = null
	var stuck_offset: Vector3 = Vector3.ZERO
	var bounces: int = 0
	## Hitbox sets that held the launch point: team-mates the thrower stood inside (hunters do
	## not collide with each other). See [method _passes_at_launch].
	var passes: Array = []


## Emitted where a projectile went off, everywhere (a client draws the burst from it).
signal detonated(at: Vector3, spawn: GSWeaponSpawn)

## This game's: emitted on the authority after gs-combat resolved the blast, with the shot it
## resolved (its `damages` are who it hurt), for what the blast costs and what it throws.
signal blasted(at: Vector3, spawn: GSWeaponSpawn, shot: GSShot)

## Emitted when one is launched, for whoever tells clients about it.
signal launched(flying: Flying)

## What the `sticks` param is read from: a spawn carries the weapon's id and the definition
## carries the rule. Null leaves every fused spawn a bouncer.
var catalogue: GSWeaponCatalogue = null

var _flight_class: Script = Flying
var _live: Array[Flying] = []
var _combat: GSCombatManager = null
var _gravity: float = 20.0
var _next_id: int = 1
var _flight: RefCounted = GSNativeHooks.make(&"GSSimPropFlight", "no grenade flies")


func set_gravity(gravity: float) -> void:
	_gravity = gravity


func setup(combat: GSCombatManager, gravity: float = 20.0) -> void:
	_combat = combat
	_gravity = gravity


## Starts [param spawn] flying. [param id] is the server's number for it, on a client; 0 takes
## the next.
func launch(spawn: GSWeaponSpawn, id: int = 0) -> Flying:
	return launch_one(spawn, id) as Flying


func live_count() -> int:
	return _live.size()


## Everything in the air or on the ground, for a client to draw.
func flying() -> Array[Flying]:
	return _live


## Drops everything in flight: a round's start, a map change.
func clear() -> void:
	_live.clear()


func describe() -> Dictionary:
	var resting := 0
	for f in _live:
		if f.resting:
			resting += 1
	return {"live": _live.size(), "resting": resting}


func describe_lines() -> PackedStringArray:
	var d := describe()
	return PackedStringArray(["projectiles  %d in flight, %d resting" % [int(d["live"]) - int(d["resting"]), int(d["resting"])]])
