extends CharacterBody3D

const PhConfig := preload("ph_config.gd")
const PhController := preload("ph_controller.gd")
const PhFigure := preload("ph_figure.gd")
const PhAvatars := preload("ph_avatars.gd")
const PhProps := preload("ph_props.gd")

## One person: how they move, which side they are on, and, on the props' side, what they are hiding as.
## A disguise changes the hull on both ends from one replicated value ([method apply_disguise] writes the controller's tunables in place), so a predicting client sweeps the capsule the server does and a sofa is not corrected every step.
## The hitbox is the prop's box, not the hull: a hunter shoots what they can see. [method _fit_hitboxes] turns it every tick on the server, where shots resolve.

## Metres above a player's feet that their eyes are, in their own body.
const EYE_HEIGHT := 1.6

## A player's own body hull, in metres: the family's.
const BODY_RADIUS := 0.35
const BODY_HEIGHT := 1.8
const BODY_CROUCH := 0.95
const BODY_STEP := 0.4

const ROSTER_WALK := "res://addons/gs_player_controller/fp/nodes/gs_fps_roster_walk.gd"

## gs-player-controller's roster walk (its API 79), one for all players, while `native_walk` is on. Null on an older addon.
static var walk: RefCounted = null
static var _walk_looked := false

@export var player_id: StringName = &"local"
@export var display_name: String = "Player"
@export var samples_input: bool = false
@export var is_bot: bool = false

## What this player looks like, as a gs-user-avatar document; null is the stock person.
var avatar: GSAvatar = null

var config: PhConfig = null
var catalogue: PhProps = null
var rules: GSPropDisguiseRules = null

var controller: PhController = null
var sampler: GSFpsSampler = null
var health: GSHealth = null
var hitboxes: GSHitboxSet = null
var _chest_box: GSHitbox = null
var _head_box: GSHitbox = null
var _prop_box: GSHitbox = null

## A hunter's weapons. Null on a prop.
var weapons: ZeeWeaponRig = null

## The aim button, held, as the last command said it (the server: from the wire; offline and the predicting client: from the sights).
## The rig takes it as `BUTTON_AIM`, and its aimed pace scales the motor (`step_controller`).
var aiming: bool = false

## Which side they are on this round: [constant PhGame.PROPS] or [constant PhGame.HUNTERS].
var team: int = 0

## Which side they asked for: 0 either, or a side. Server side; read by the draw.
var side_wish: int = 0

var points: int = 0
var ping_ms: int = -1
var entity_id: int = 0

## How many times the server has PUT this player somewhere. Replicated, so a watcher's
## interpolator draws a teleport as one rather than as a flight across the map.
var warps: int = 0

## Sitting this round out, having joined after it started.
var watching: bool = false

## What they are hiding as. Empty: their own body.
var disguise: GSPropDisguise = GSPropDisguise.new()

## The disguise they took off to show their face, kept so the same key puts it back on.
var set_aside: GSPropDisguise = null

## When they last showed their face, and when they may next; simulated seconds. Server side.
var revealed_at: float = -1.0
var reveal_ready_at: float = 0.0

## Points-worth of seconds earned showing their face since the last reveal. Server side.
var reveal_paid: float = 0.0

## Seconds before they may show their face again. Kept by the server, replicated to the owner.
var reveal_wait: float = 0.0

## How full the forced-taunt meter is, 0..1. Server side, replicated to the owner.
var taunt_meter: float = 0.0

## Whether a taunt is playing from them now, which one, and since when. For the drawn mouth.
var taunting_id: StringName = &""

## Whether the rule that gives the last props away has marked them. Server side; replicated
## with an admin's beacon as one flag.
var marked: bool = false

## An administrator's `blind` and `beacon`.
var blinded: bool = false
var beacon: bool = false

var beacon_marker: GSFxBeacon = null

## The flashlight is on (server-owned, replicated); `flashlight_ready` is cleared on a new map so the next tick sets its start state.
var flashlight: bool = false
var flashlight_ready: bool = false

## What other people see this player as: a person, or a prop. Client side.
var figure: PhFigure = null
var prop_model: Node3D = null

## How this player's body falls on their death: the server's pick ([method PhGame.decide_death]),
## carried on DEATH and set here before anybody hears of it. Null before a first death.
var death: GSPlayerDeath = null
var _drawn_prop: StringName = &""

## Which weapon slot they have asked for, from this game's input message.
var wanted_slot: int = 0

## Remote weapon state, for drawing a gun in a watched hunter's hand. See mg-deathrun.
var mirrored: bool = false
var dealt: Array[StringName] = []
var dealt_round: int = -1
var mirror_slot: int = 0
var mirror_switching: bool = false
var mirror_fired: int = 0
var mirror_fire_kind: int = 0
var _seen_fire_seq: int = -1
static var _slots: Dictionary = {}

var tick_rate: int = 64:
	set(value):
		tick_rate = value
		if controller != null:
			controller.tick_rate = value

## The key gs-weapon's player bridge identifies this carrier by.
var player_key: String:
	get:
		return String(player_id)


func _ready() -> void:
	controller = PhController.new()
	controller.name = "Controller"
	controller.tick_rate = tick_rate
	# EXTERNAL even offline: the world owns the tick, which is the shape a dedicated server
	# needs and the one a predicting client replays.
	controller.drive = GSFpsController.Drive.EXTERNAL
	controller.tunables = tunables_for(config)
	controller.admin_abilities = true
	add_child(controller)

	if samples_input:
		sampler = make_sampler(controller.tunables)
		register_actions(sampler)


## How a player moves in their own body. Static: a connected client builds a sampler before it
## has a player, and the two must agree.
static func tunables_for(config: PhConfig) -> GSFpsTunables:
	# Pinned: the numbers below and the bots' pacing were tuned on the legacy motor, not the classic default.
	var t := GSFpsTunables.with_profile("legacy")
	t.max_speed = config.run_speed if config != null else 6.5
	t.gravity = config.gravity if config != null else 20.0
	t.jump_height = config.jump_height if config != null else 1.15
	t.auto_hop = config.auto_bunny_hop if config != null else false
	t.walk_speed_scale = config.walk_speed_scale if config != null else 0.45
	t.can_walk = true
	t.can_sprint = false
	t.can_crouch = true
	t.crouch_speed_scale = config.crouch_speed_scale if config != null else 0.45
	t.accelerate = config.accelerate if config != null else 10.0
	t.friction = config.friction if config != null else 6.0
	t.stop_speed = config.stop_speed if config != null else 2.5
	t.air_accelerate = config.air_accelerate if config != null else 20.0
	t.max_air_wish_speed = 1.2
	t.coyote_time = 0.1
	t.jump_buffer_time = 0.12
	t.max_slope_angle = 46.0
	t.radius = BODY_RADIUS
	t.stand_height = BODY_HEIGHT
	t.crouch_height = BODY_CROUCH
	t.step_height = BODY_STEP
	return t


## Touch on a phone (a stick and a look drag; the client holds its buttons), the keyboard and mouse elsewhere.
static func make_sampler(p_tunables: GSFpsTunables) -> GSFpsSampler:
	if not GSPlatform.has_touch():
		return GSFpsSampler.new(p_tunables)

	var touch := GSFpsTouchSampler.new(p_tunables)
	touch.set_screen_width(1152.0)
	return touch


## The movement actions, and the slow walk on shift.
static func register_actions(p_sampler: GSFpsSampler = null) -> void:
	var _added := GSFpsSampler.register_default_actions(p_sampler)
	var walk := &"gs_fps_walk"

	if not InputMap.has_action(walk):
		return

	for event in InputMap.action_get_events(walk):
		var key := event as InputEventKey
		if key != null and key.physical_keycode == KEY_SHIFT:
			return

	var shift := InputEventKey.new()
	shift.physical_keycode = KEY_SHIFT
	InputMap.action_add_event(walk, shift)


## One simulated tick. On the server and offline; a client predicts through its behaviour.
## Offline only: puts the client's buttons (fire, alt, reload) on the command [member sampler] has just made, stamped after sampling,
## or a fresh sample overwrote them and no hunter's trigger ever reached the rig (docs/history.md).
var command_stamp: Callable = Callable()


func simulate(tick: int, delta: float) -> void:
	if not before_tick(delta):
		return

	step_controller(tick, delta, true)
	global_position = controller.state.position


## What comes before the controller's tick: the command. False when this body does not move this tick.
# hot-script: the game's own key sampling and load gate, as simulate did it
func before_tick(delta: float) -> bool:
	# The world calls this by name, so a body the load gate froze is skipped here.
	if is_inside_tree() and not can_process():
		return false

	if sampler != null:
		# Settling under the cover runs the body with its input off (falls, lands, no keys).
		var gate := GSLoadGate.of(self) if is_inside_tree() else null
		var sampled := sampler.sample(delta) if gate == null or gate.is_open() else GSFpsCommand.new()

		if command_stamp.is_valid():
			command_stamp.call(sampled)  # perf-lint: allow dynamic_call the client's own hook

		controller.apply_command(sampled)

	return true


func delta_for_tick() -> float:
	return 1.0 / float(maxi(tick_rate, 1))


func is_disguised() -> bool:
	return disguise != null and disguise.is_disguised()


## Wears [param next], or their own body for an empty one, and moves the hull to match.
## The hull is written into the live tunables, not swapped: the motor holds them by reference and reads them every sweep,
## and a new object would need the motor rebuilt, which mid-round resets the state a predicting client is replaying.
func apply_disguise(next: GSPropDisguise) -> void:
	disguise = next if next != null else GSPropDisguise.new()

	var t := controller.tunables if controller != null else null

	if t == null:
		return

	if disguise.is_disguised() and rules != null:
		# The leant box's hull: a bottle on its side is low and long (gs-props' standing_hull).
		var hull := disguise.standing_hull(rules)
		t.radius = hull.x
		t.stand_height = hull.y
		# A prop does not crouch: it is the height it is. The crouch height equal to the stand
		# height is what tells the motor so, and keeps validate() happy (never shorter than
		# twice the radius).
		t.crouch_height = hull.y
		# A step under the hull's own height, or a bottle steps up onto a table.
		t.step_height = minf(BODY_STEP, hull.y * 0.45)
		t.can_crouch = false
	else:
		t.radius = BODY_RADIUS
		t.stand_height = BODY_HEIGHT
		t.crouch_height = BODY_CROUCH
		t.step_height = BODY_STEP
		t.can_crouch = true

	if body_ready():
		_fit_hitboxes()


## The hull's height now: a prop's, or a person's.
func hull_height() -> float:
	return controller.tunables.stand_height if controller != null else BODY_HEIGHT


func body_ready() -> bool:
	return hitboxes != null and is_instance_valid(hitboxes)


## Where this player's eyes are: a person's, or the middle-top of the prop they are.
func eye_position() -> Vector3:
	var height := EYE_HEIGHT

	if is_disguised():
		height = clampf(disguise.standing_size().y * 0.8, 0.2, 2.0)

	return controller.state.position + Vector3(0.0, height, 0.0)


## Which way they are looking, as a unit vector. From yaw and pitch, never a camera.
func aim_direction() -> Vector3:
	var view := Basis.from_euler(Vector3(
		deg_to_rad(controller.state.pitch), deg_to_rad(controller.state.yaw), 0.0
	))
	return -view.z


## The way the prop they are faces: their view, or what it was locked at.
func prop_basis() -> Basis:
	return disguise.hit_basis(controller.state.yaw if controller != null else 0.0)


## The hitboxes: a person's capsule and head, or one box the prop's size, turned.
func build_hitboxes(combat: GSCombatManager) -> void:
	hitboxes = GSHitboxSet.new()
	hitboxes.name = "Hitboxes"
	hitboxes.owner_ref = GSNodeRef.of_path(^"..")
	add_child(hitboxes)

	var chest := GSHitbox.new()
	chest.name = "Chest"
	chest.group = GSHitGroup.CHEST
	chest.shape = GSHitbox.Shape.CAPSULE
	chest.radius = 0.34
	chest.height = 1.25
	chest.position = Vector3(0.0, 0.78, 0.0)
	hitboxes.add_child(chest)

	var head := GSHitbox.new()
	head.name = "Head"
	head.group = GSHitGroup.HEAD
	head.shape = GSHitbox.Shape.SPHERE
	head.radius = 0.19
	head.position = Vector3(0.0, EYE_HEIGHT + 0.06, 0.0)
	head.damage_scale = 2.0
	head.precedence = 10
	hitboxes.add_child(head)

	var prop := GSHitbox.new()
	prop.name = "Prop"
	prop.group = GSHitGroup.CHEST
	prop.shape = GSHitbox.Shape.BOX
	prop.enabled = false
	hitboxes.add_child(prop)

	_chest_box = chest
	_head_box = head
	_prop_box = prop
	hitboxes.refresh()
	hitboxes.register_with(combat, entity_id)
	_fit_hitboxes()


## Turns the hitboxes to whoever this player is now. Every tick on the server.
## A prop has no head: every hit is the same hit, which is what makes a small prop survivable; a headshot multiplier on a bottle kills it with a pistol.
func _fit_hitboxes() -> void:
	if not body_ready():
		return

	var disguised := is_disguised()
	if _chest_box != null:
		_chest_box.enabled = not disguised
	if _head_box != null:
		_head_box.enabled = not disguised

	if _prop_box != null:
		_prop_box.enabled = disguised

		if disguised:
			# The box turned about its middle, the middle at half the leant height: what is drawn.
			var size := disguise.size
			_prop_box.half_extents = size * 0.5
			_prop_box.transform = disguise.box_transform(controller.state.yaw if controller != null else 0.0)
			hitboxes.bounds_offset = Vector3(0.0, disguise.middle_height(), 0.0)
			hitboxes.bounds_radius = maxf(size.length() * 0.6, 0.5)
		else:
			hitboxes.bounds_offset = Vector3(0.0, 0.9, 0.0)
			hitboxes.bounds_radius = 1.5


## Every tick on the authority: the prop's hitbox follows the view while it is not locked.
func refit() -> void:
	if is_disguised() and not disguise.locked:
		_fit_hitboxes()


## The duck-typed lookup gs-weapon's player bridge asks a carrier for.
func component(type_name: StringName) -> Object:
	match String(type_name):
		"GSPlayerController", "GSFpsController":
			return controller
		"GSHealth":
			return health
		"ZeeWeaponRig":
			return weapons
		_:
			return null


## Puts a player somewhere, facing somewhere, with nothing carried over.
func place_at(at: Vector3, yaw_degrees: float) -> void:
	warps += 1
	global_position = at
	controller.teleport(at, yaw_degrees, 0.0)

	if sampler != null:
		sampler.look_at_angles(yaw_degrees, 0.0)

	var facing := GSFpsCommand.new()
	facing.yaw = yaw_degrees
	controller.apply_command(facing)


## Back to the start of a round: their own body, nothing set aside, nothing marked.
func reset_round() -> void:
	watching = false
	set_aside = null
	revealed_at = -1.0
	reveal_ready_at = 0.0
	reveal_paid = 0.0
	taunt_meter = 0.0
	taunting_id = &""
	marked = false
	apply_disguise(GSPropDisguise.new())


func retune() -> void:
	if controller == null:
		return

	var held := disguise
	controller.tunables = tunables_for(config)

	if sampler != null:
		sampler.tunables = controller.tunables

	apply_disguise(held)


func is_alive() -> bool:
	return health == null or health.alive


## Draws the beacon at [param at], from the admin's flag or the rule's. Returns whether it
## pinged.
func present_beacon(delta: float, at: Vector3, local_view: bool, period: float) -> bool:
	if not (beacon or marked) or not is_alive():
		if beacon_marker != null:
			beacon_marker.queue_free()
			beacon_marker = null
		return false

	if beacon_marker == null:
		beacon_marker = GSFxBeacon.new()
		beacon_marker.name = "Beacon"
		beacon_marker.period = period
		# The rule's marker is the props' blue, so it reads as "a prop is here" and not as an
		# admin's punishment; an admin's is the family's magenta.
		beacon_marker.colour = Color(0.98, 0.22, 0.86) if beacon else Color(0.35, 0.7, 1.0)
		beacon_marker.column_base = maxf(hull_height(), 0.6) + 0.4
		add_child(beacon_marker)

	beacon_marker.local_view = local_view
	beacon_marker.global_position = at
	return beacon_marker.advance(delta)


## What the figure is told of its movement, kept so a frame builds no dictionary.
var _motion: Dictionary = {}  # perf-lint: allow untyped_array the native figure takes it untyped


## Draws this player for one frame at [param at]: their own body, or the prop they are, or
## nothing. Returns whether anything was shown.
func present_body(hidden: bool, at: Vector3, team_colour: Color, batch: GSHumanoidFigureBatch = null) -> bool:
	var alive := is_alive()
	var as_prop := is_disguised() and alive

	if as_prop:
		if figure != null:
			figure.visible = false
		_present_prop(not hidden, at)
		return not hidden

	if prop_model != null:
		prop_model.visible = false

	var shown := not hidden and alive

	if figure == null:
		if not shown:
			return false
		figure = PhFigure.new()
		figure.name = "Figure"
		add_child(figure)

	var atlas := _atlas()

	if figure.atlas != atlas or not figure.team_colour.is_equal_approx(team_colour):
		figure.build(BODY_HEIGHT, atlas, team_colour)

	figure.visible = shown

	if shown:
		_present_held()
		var velocity := controller.state.velocity
		_motion["on_floor"] = controller.state.mode == GSFpsState.Mode.GROUND
		_motion["vertical"] = velocity.y
		_motion["crouched"] = controller.state.crouch_fraction > 0.5
		# The view's pitch: the upper body, the arms and the gun follow it.
		_motion["aim"] = deg_to_rad(controller.state.pitch)
		figure.set_motion(_motion)
		figure.pose(at, deg_to_rad(controller.state.yaw), Vector2(velocity.x, velocity.z).length(), batch)

	return shown


## Draws the furniture they are at [param at], for a replay of a moment that is over.
func show_prop_at(at: Vector3) -> void:
	_present_prop(true, at)


func _present_prop(shown: bool, at: Vector3) -> void:
	if catalogue == null:
		return

	if prop_model == null or _drawn_prop != disguise.prop_id:
		if prop_model != null:
			prop_model.queue_free()
		prop_model = catalogue.instance(disguise.prop_id)
		prop_model.top_level = true
		add_child(prop_model)
		# The map's own copies of a small prop cast no sun shadow (PhMap.PROP_SHADOW_MIN): nor does a disguise, or it is a tell.
		var _cut := GSGameShadowRules.trim_props(prop_model)
		_drawn_prop = disguise.prop_id

	prop_model.visible = shown

	if shown:
		# Lifted so the lowest corner rests on the floor whatever the lean (gs-props'
		# model_transform): turned about its foot, half a bottle on its side was under the floor.
		prop_model.global_transform = disguise.model_transform(at, controller.state.yaw if controller != null else 0.0)


## Breaks this player's body apart: a hunter killed by the furniture. Client side.
func break_body(break_rules: GSPlayerBreakRules, direction: Vector3, seed_value: int) -> GSPlayerBodyBreak:
	if figure == null or not figure.visible or break_rules == null:
		return null

	var model := figure.body_node()

	if model == null:
		return null

	return GSPlayerBodyBreak.break_apart(
		model, get_parent(), break_rules, figure.global_position, direction, seed_value, true, true
	)


func note_dealt(weapon_id: StringName, round_number: int) -> void:
	if round_number != dealt_round:
		dealt.clear()
		dealt_round = round_number

	if not dealt.has(weapon_id):
		dealt.append(weapon_id)


## The id of the weapon in this player's hand now (the killer's screen in a killcam records it), or &"".
func held_id() -> StringName:
	var rig := _rig()
	if rig != null and rig.arsenal != null:
		var def := rig.arsenal.current_def()
		return def.id if def != null else &""
	return held_by_slot(dealt, mirror_slot) if mirrored else &""


func _present_held() -> void:
	var rig := _rig()
	var id := &""
	var switching := false
	var fired := 0
	var kind := 0

	if rig != null and rig.arsenal != null:
		var def := rig.arsenal.current_def()
		id = def.id if def != null else &""
		switching = rig.arsenal.is_switching()
		var seq := rig.fire_seq % ZeeWeaponNet.FIRE_SEQ_WRAP
		fired = ZeeWeaponNet.uses_between(_seen_fire_seq, seq) if _seen_fire_seq >= 0 else 0
		_seen_fire_seq = seq
		kind = rig.fire_kind
	elif mirrored:
		id = held_by_slot(dealt, mirror_slot)
		switching = mirror_switching
		fired = mirror_fired
		kind = mirror_fire_kind

	mirror_fired = 0
	figure.hold(id, switching)
	figure.fired(fired, kind)


static func held_by_slot(ids: Array[StringName], slot: int) -> StringName:
	if slot <= 0 or ids.is_empty():
		return &""

	if _slots.is_empty():
		for def in ZeeWeaponPack.weapons():
			_slots[def.id] = def.slot

	for id in ids:
		if int(_slots.get(id, -1)) == slot:
			return id

	return &""


func _rig() -> ZeeWeaponRig:
	if weapons != null:
		return weapons

	return get_node_or_null(^"Weapons") as ZeeWeaponRig


## What this person's own first-person arms wear: the body others see, in [param team_colour] on the top.
func arms_look(team_colour: Color) -> GSHumanoidLook:
	return GSPlayerFigure.side_look(_atlas(), team_colour)


func _atlas() -> String:
	var index := PhAvatars.skin_index(avatar)

	if index < 0:
		index = PhAvatars.stock_index(player_id)

	return PhAvatars.skin_atlases[index]


func describe() -> Dictionary:
	return {
		"id": String(player_id),
		"side": team,
		"alive": is_alive(),
		"health": health.health if health != null else 0.0,
		"disguise": disguise.describe(),
		"watching": watching,
		"armed": weapons != null,
		"marked": marked,
		"blinded": blinded,
		"beacon": beacon,
		"flashlight": flashlight,
		"points": points,
	}


## The motor's tick at the weapon's ADS pace while the rig says it is aimed. The server, offline and a predicting client all come through here
## and read the same rig rule, so the prediction agrees. The top speed is scaled for the one tick and put back (the tunables are shared).
## [param served]: the server's own tick, which may go through [member walk]. A client's replay never does.
func step_controller(tick: int, delta: float, served: bool = false) -> void:
	var tunables := controller.tunables
	var scale := aim_scale()

	if tunables == null or scale >= 1.0:
		_tick_controller(tick, delta, served)
		return

	var kept := tunables.max_speed
	tunables.max_speed = kept * scale
	_tick_controller(tick, delta, served)
	tunables.max_speed = kept


## What an aimed weapon leaves of the top speed; 1 when it is not aimed.
# hot-script: one read of the weapon rig, which is a script
func aim_scale() -> float:
	var rig := _rig()
	return clampf(rig.ads_move_scale(), 0.05, 1.0) if rig != null else 1.0


func _tick_controller(tick: int, delta: float, served: bool) -> void:
	var walking := served and config != null and config.native_walk
	if walking and not _walk_looked:
		_walk_looked = true
		if ResourceLoader.exists(ROSTER_WALK):
			walk = (load(ROSTER_WALK) as GDScript).new()
	if walk == null or not walking:
		controller.simulate_tick(tick, delta)
		return
	var _walked: bool = walk.call(&"tick", controller, tick, delta)  # perf-lint: allow dynamic_call an addon script older pins lack
