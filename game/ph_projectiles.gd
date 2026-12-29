extends RefCounted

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


## Takes everything a tick of weapon use produced. Server side (and solo).
func accept(outcome: GSWeaponOutcome) -> void:
	for spawn in outcome.spawns:
		var _f := launch(spawn)


## Starts [param spawn] flying. [param id] is the server's number for it, on a client; 0 takes
## the next.
func launch(spawn: GSWeaponSpawn, id: int = 0) -> Flying:
	var f := Flying.new()
	if id > 0:
		f.id = id
	else:
		f.id = _next_id
		_next_id += 1
	f.spawn = spawn
	f.position = spawn.origin
	f.velocity = spawn.velocity
	f.sticks = _sticks(spawn)
	f.passes = _passes_at_launch(spawn)
	_live.append(f)
	launched.emit(f)
	return f


## The bodies a projectile launched at [param spawn]'s origin passes through: gs-combat's answer
## for a shot from the same muzzle, so the policy is written once. Called by name, because a
## delivered pack runs on the host's gs-combat and an older one must still load this.
func _passes_at_launch(spawn: GSWeaponSpawn) -> Array:
	if _combat == null or not _combat.has_method(&"pass_through_sets"):
		return []

	var shot := GSShot.make(spawn.id, spawn.owner_entity, spawn.tick, 0)
	shot.origin = spawn.origin
	return Array(_combat.call(&"pass_through_sets", shot))


func _sticks(spawn: GSWeaponSpawn) -> bool:
	if spawn.meta.has(&"sticks"):
		return bool(spawn.meta[&"sticks"])

	if catalogue == null:
		return false

	var def := catalogue.get_def(spawn.id)
	return def != null and bool(def.params.get(&"sticks", false))


func live_count() -> int:
	return _live.size()


## Everything in the air or on the ground, for a client to draw.
func flying() -> Array[Flying]:
	return _live


## Drops everything in flight: a round's start, a map change.
func clear() -> void:
	_live.clear()


## Advances every projectile one tick (GSSimPropFlight flies them all) and detonates the ones that are due, newest first, so removing one moves no other.
## A spawn with no fuse goes off on contact; one with a fuse goes off when it runs out, wherever it has got to.
func tick(delta: float) -> void:
	if _live.is_empty() or _flight == null:
		return

	for i: int in _flight.fly(_live, _combat, _gravity, delta):
		# What an earlier one set off may have cleared the round.
		if i >= _live.size():
			continue
		var f: Flying = _live[i]
		_live.remove_at(i)
		_detonate(f, f.position)


## Turns an arrival into an ordinary [GSShot] with a splash and lets gs-combat do the rest.
## The impact is set by hand and `max_range` is 0 so nothing re-traces it; no believed origin is pinned, so the blast is not moved back to the thrower.
func _detonate(f: Flying, at: Vector3) -> void:
	if _combat != null and _combat.is_authority:
		var shot := GSShot.make(f.spawn.id, f.spawn.owner_entity, f.spawn.tick, 0)
		shot.origin = at
		shot.direction = f.velocity.normalized() if f.velocity != Vector3.ZERO else Vector3.DOWN
		shot.damage = 0.0
		shot.damage_type = f.spawn.damage_type
		shot.splash_type = f.spawn.damage_type
		shot.splash_radius = f.spawn.splash_radius
		shot.splash_damage = f.spawn.splash_damage
		shot.splash_hurts_owner = true
		shot.max_range = 0.0
		shot.impacts = [at]
		shot.pellets = [shot.direction]
		_combat.resolve_shot(shot)
		blasted.emit(at, f.spawn, shot)

	detonated.emit(at, f.spawn)


func describe() -> Dictionary:
	var resting := 0
	for f in _live:
		if f.resting:
			resting += 1
	return {"live": _live.size(), "resting": resting}


func describe_lines() -> PackedStringArray:
	var d := describe()
	return PackedStringArray(["projectiles  %d in flight, %d resting" % [int(d["live"]) - int(d["resting"]), int(d["resting"])]])
