extends GSGameAudio

const PhPlayer := preload("ph_player.gd")
const PhPaths := preload("ph_paths.gd")
const PhAmbience := preload("ph_ambience.gd")

## What this game makes a noise about, and the noise, on the client; never on a server, never deciding anything.
## A taunt is the only thing that says where a prop is, so it is heard where the prop is and played from a pooled voice on the player (CC0 files in `taunts/`, see `taunts/taunts.json`). The scaffolding is gs-audio's [GSGameAudio].
## [method sound_catalogue] names paths under `audio/` and [method sound_recipes] the synthesised stand-in for each until a real `.ogg` is dropped in.

const CHANNEL := "ph.audio"

static var SOUND_DIR := PhPaths.rebase("res://audio")

## A round begins and the props scatter.
const HIDE := &"hide"
## The hunters are let go.
const SEEK := &"seek"
## The last seconds of hiding.
const COUNTDOWN := &"countdown"
## A prop found, somewhere. Positional.
const PROP_FOUND := &"prop_found"
## A hunter beaten by the furniture. Positional.
const HUNTER_DOWN := &"hunter_down"
## You, out. Flat.
const YOU_ARE_OUT := &"you_are_out"
const ROUND_WON := &"round_won"
const ROUND_LOST := &"round_lost"
## Becoming something, and showing your face. Positional, quiet, short: a prop that changes
## shape in front of a hunter should be heard doing it.
const DISGUISE := &"disguise"
const REVEAL := &"reveal"
## The furniture biting back.
const DECOY := &"decoy"
const WEAPON_SHOT := &"weapon_shot"
const WEAPON_SWING := &"weapon_swing"
const WEAPON_LAUNCH := &"weapon_launch"
const WEAPON_BEAM := &"weapon_beam"
const WEAPON_THROW := &"weapon_throw"
## A grenade going off.
const BLAST := &"blast"
const UI_CLICK := &"ui_click"
const UI_DENY := &"ui_deny"

## Taunt list path -> stream, the taunts loaded so far.
var _taunts: Dictionary[String, AudioStream] = {}


static func ids() -> Array[StringName]:
	var out: Array[StringName] = [
		HIDE, SEEK, COUNTDOWN, PROP_FOUND, HUNTER_DOWN, YOU_ARE_OUT, ROUND_WON, ROUND_LOST,
		DISGUISE, REVEAL, DECOY, WEAPON_SHOT, WEAPON_SWING, WEAPON_LAUNCH, WEAPON_BEAM,
		WEAPON_THROW, BLAST, UI_CLICK, UI_DENY,
	]
	# A typed array plus a typed array is an untyped one: appended, not added.
	out.append_array(GSAudioStock.ids())
	return out


static func sound_catalogue() -> GSAudioCatalogue:
	var c := GSAudioCatalogue.new()

	# Footsteps and ambience beds, the family's stock.
	GSAudioStock.add_to(c)

	c.add(_flat(HIDE, &"UI", 1, 85))
	c.add(_flat(SEEK, &"UI", 1, 90))
	var beep := _flat(COUNTDOWN, &"UI", 1, 70)
	beep.cooldown_ms = 400
	c.add(beep)
	c.add(_placed(PROP_FOUND, 60.0, 10.0, 3, 70, 0.95, 1.05))
	c.add(_placed(HUNTER_DOWN, 60.0, 10.0, 3, 70, 0.95, 1.05))
	c.add(_flat(YOU_ARE_OUT, &"SFX", 1, 100))
	c.add(_flat(ROUND_WON, &"UI", 1, 80))
	c.add(_flat(ROUND_LOST, &"UI", 1, 80))
	c.add(_placed(DISGUISE, 18.0, 4.0, 3, 50, 0.9, 1.1))
	c.add(_placed(REVEAL, 18.0, 4.0, 3, 50, 0.9, 1.1))
	var decoy := _flat(DECOY, &"SFX", 1, 75)
	decoy.cooldown_ms = 120
	c.add(decoy)

	var shot := _placed(WEAPON_SHOT, 110.0, 14.0, 3, 80, 0.94, 1.06)
	shot.tags = [&"weapon"]
	c.add(shot)
	var swing := _placed(WEAPON_SWING, 30.0, 6.0, 2, 55, 0.9, 1.1)
	swing.tags = [&"weapon"]
	c.add(swing)
	var launch := _placed(WEAPON_LAUNCH, 140.0, 16.0, 2, 82, 0.95, 1.05)
	launch.tags = [&"weapon"]
	c.add(launch)
	var beam := _placed(WEAPON_BEAM, 90.0, 12.0, 1, 75, 1.0, 1.0)
	beam.cooldown_ms = 180
	beam.tags = [&"weapon"]
	c.add(beam)
	var throw := _placed(WEAPON_THROW, 40.0, 8.0, 2, 55, 0.95, 1.05)
	throw.tags = [&"weapon"]
	c.add(throw)
	# The heavy shot pitched right down (as game-fatal-contact's): the lowest thing the synthesiser makes
	# is what reads as a blast rather than a gun.
	var blast := _placed(BLAST, 140.0, 22.0, 3, 85, 0.42, 0.5)
	blast.tags = [&"weapon"]
	c.add(blast)

	var click := _flat(UI_CLICK, &"UI", 2, 60)
	click.cooldown_ms = 60
	c.add(click)
	var deny := _flat(UI_DENY, &"UI", 1, 60)
	deny.cooldown_ms = 250
	c.add(deny)

	# A body landing: gs-player-char's stock death sounds (Kenney, CC0), shipped in the addon.
	var _falls := GSGameAudio.add_rows(c, GSPlayerDeathSounds.rows(), 45.0, 8.0, 3, 50)

	# The map's toys: gs-props' stock toy sounds (Kenney, CC0), shipped in the addon.
	var _toys := GSGameAudio.add_rows(c, GSPropBodySounds.rows(), 0.0, 6.0, 3, 30)
	return c


static func sound_recipes() -> Dictionary:
	return {
		HIDE: GSAudioSynth.Voice.SPAWN,
		SEEK: GSAudioSynth.Voice.SHOT_HEAVY,
		COUNTDOWN: GSAudioSynth.Voice.BLIP,
		PROP_FOUND: GSAudioSynth.Voice.HURT,
		HUNTER_DOWN: GSAudioSynth.Voice.HURT,
		YOU_ARE_OUT: GSAudioSynth.Voice.DIE,
		ROUND_WON: GSAudioSynth.Voice.PICKUP,
		ROUND_LOST: GSAudioSynth.Voice.DENY,
		# Becoming something is arriving as it: an upward sweep. A click (the first choice) is
		# 30 ms long, which tools/audio_probe refuses as too short to be heard as a cue.
		DISGUISE: GSAudioSynth.Voice.SPAWN,
		REVEAL: GSAudioSynth.Voice.PICKUP,
		DECOY: GSAudioSynth.Voice.HURT,
		WEAPON_SHOT: GSAudioSynth.Voice.SHOT,
		WEAPON_SWING: GSAudioSynth.Voice.STEP,
		WEAPON_LAUNCH: GSAudioSynth.Voice.SHOT_HEAVY,
		WEAPON_BEAM: GSAudioSynth.Voice.SHOT_TIGHT,
		WEAPON_THROW: GSAudioSynth.Voice.CLICK,
		BLAST: GSAudioSynth.Voice.SHOT_HEAVY,
		UI_CLICK: GSAudioSynth.Voice.CLICK,
		UI_DENY: GSAudioSynth.Voice.DENY,
		# Stand-ins only for a build without gs-props' toy files.
		GSPropBodySounds.BOUNCE: GSAudioSynth.Voice.IMPACT,
		GSPropBodySounds.THUMP: GSAudioSynth.Voice.IMPACT,
		GSPropBodySounds.KNOCK: GSAudioSynth.Voice.IMPACT,
		GSPropBodySounds.PIN: GSAudioSynth.Voice.CLICK,
		GSPropBodySounds.WOOD: GSAudioSynth.Voice.IMPACT,
		GSPropBodySounds.RUBBER: GSAudioSynth.Voice.IMPACT,
		GSPropBodySounds.PUNCH: GSAudioSynth.Voice.HURT,
		GSPropBodySounds.METAL: GSAudioSynth.Voice.CLICK,
		GSPropBodySounds.BELL: GSAudioSynth.Voice.PICKUP,
		GSPropBodySounds.CLICK: GSAudioSynth.Voice.CLICK,
		GSPropBodySounds.WATER: GSAudioSynth.Voice.STEP,
		GSPropBodySounds.BOING: GSAudioSynth.Voice.SPAWN,
		GSPropBodySounds.HORN: GSAudioSynth.Voice.BLIP,
		# Stand-ins only for a build without gs-player-char's files.
		GSPlayerDeathReactions.SOUND_THUD: GSAudioSynth.Voice.IMPACT,
		GSPlayerDeathReactions.SOUND_FACE_PLANT: GSAudioSynth.Voice.IMPACT,
		GSPlayerDeathReactions.SOUND_SLUMP: GSAudioSynth.Voice.STEP,
		GSPlayerDeathReactions.SOUND_WHOOSH: GSAudioSynth.Voice.SPAWN,
	}


static func weapon_sound(kind: int) -> StringName:
	match kind:
		ZeeWeaponNet.KIND_SHOT:
			return WEAPON_SHOT
		ZeeWeaponNet.KIND_SWING:
			return WEAPON_SWING
		ZeeWeaponNet.KIND_SPAWN:
			return WEAPON_LAUNCH
		ZeeWeaponNet.KIND_BEAM:
			return WEAPON_BEAM
		ZeeWeaponNet.KIND_THROW:
			return WEAPON_THROW
		_:
			return &""


static func _placed(
	id: StringName, max_distance: float, unit_size: float, concurrent: int, priority: int,
	pitch_min: float, pitch_max: float
) -> GSAudioDef:
	return GSGameAudio.make_placed_def(id, SOUND_DIR, max_distance, unit_size, concurrent, priority, pitch_min, pitch_max)


static func _flat(id: StringName, bus: StringName, concurrent: int, priority: int) -> GSAudioDef:
	return GSGameAudio.make_flat_def(id, SOUND_DIR, bus, concurrent, priority)


func setup() -> GSResult:
		# Measured toward the family's -17 LUFS (gs-audio docs/loudness.md): a 40 s stand-in round read -20.1 LUFS integrated with the beds and steps in.
	var ready_now := setup_manager(sound_catalogue(), 24, 7.0, "prophunt audio")
	if not ready_now.ok:
		return ready_now
	setup_footsteps(&"concrete")
	steps.default_gear = &"light"
	steps.gear_of = _gear_of
	setup_beds(&"amb_outdoor")
	setup_moods(PhAmbience.DEFAULT_MOOD, PhAmbience.make_rules(), &"amb_outdoor")
	ambient.prefix_moods = PhAmbience.PREFIX_MOODS
	var sink := godot_sink()
	if sink != null:
		sink.bank = GSAudioSynth.bank(manager.catalogue, sound_recipes())
		GSLog.info(CHANNEL, "no audio files; synthesised stand-ins are in use", {
			"ids": sound_recipes().size(), "dir": SOUND_DIR,
		})
	return GSResult.success(null)


## Each map's bed outdoors and the ground nobody named, for a document that says neither
## (`"ambience"` and `"surface"` in a map document win). Indoors is found, not listed: see
## [method on_map_doc].
const MAP_SOUND := {
	&"ph_house": [&"amb_outdoor", &"wood"],
	&"ph_office": [&"amb_city", &"carpet"],
	&"ph_school": [&"amb_outdoor", &"concrete"],
	&"ph_woods": [&"amb_outdoor", &"grass"],
}


## A map arrived. Its bed and ground, and an indoor zone under every ceiling or roof box: the
## room tone plays where there is something over your head, which is what indoors means, and
## no map has to list its rooms twice.
func on_map_doc(id: StringName, doc: Dictionary) -> void:
	var row: Array = MAP_SOUND.get(id, [&"amb_outdoor", &"concrete"])
	on_map_document(id, doc, row[0], row[1])


# Asked only as a step plays: what that player has in hand.
func _gear_of(body: Node3D) -> StringName:  # hot-script: asked once per audible step
	var who := body as PhPlayer
	if who == null:
		return &""
	# A disguised prop carries nothing to rustle.
	return &"none" if who.is_disguised() else GSAudioStock.gear_of_weapon(who.held_id())


## Everybody this client knows steps, once a frame: players and bots alike.
func keep_walkers(bodies: Array) -> void:
	if steps != null:
		steps.keep(bodies)


## A taunt from [param from], which it follows. [param sound] is the path in the taunt list,
## relative to this game's root; [param range_metres] is how far it carries. Returns the voice
## (pooled: it goes back when it finishes), or null when there was nothing to play.
func taunt(from: Node3D, sound: String, range_metres: float) -> AudioStreamPlayer3D:
	if from == null or sound == "":
		return null
	var stream: AudioStream = _taunts.get(sound) if _taunts.has(sound) else _load_taunt(sound)
	return play_attached(from, stream, range_metres, range_metres * 0.18, Vector3(0.0, 0.6, 0.0), &"SFX", &"Taunt")


# A taunt's stream by its list path, rebased once (null when the file is missing; cached too).
func _load_taunt(sound: String) -> AudioStream:
	var stream := cached_stream(PhPaths.rebase("res://" + sound.trim_prefix("res://")))
	_taunts[sound] = stream
	return stream


func on_hide() -> bool:
	return _flat_play(HIDE)


func on_seek() -> bool:
	return _flat_play(SEEK)


func on_countdown() -> bool:
	return _flat_play(COUNTDOWN)


func on_death(at: Vector3, mine: bool, was_hunter: bool) -> bool:
	if mine:
		return _flat_play(YOU_ARE_OUT)

	return _at(HUNTER_DOWN if was_hunter else PROP_FOUND, at)


func on_round_end(won: bool) -> bool:
	return _flat_play(ROUND_WON if won else ROUND_LOST)


func on_disguise(at: Vector3, revealed: bool) -> bool:
	return _at(REVEAL if revealed else DISGUISE, at)


func on_decoy() -> bool:
	return _flat_play(DECOY)


func on_weapon(at: Vector3, kind: int) -> bool:
	var id := weapon_sound(kind)
	return _at(id, at) if id != &"" else false


## A grenade went off at [param at].
func on_blast(at: Vector3) -> bool:
	return _at(BLAST, at)


func click() -> bool:
	return _flat_play(UI_CLICK)


func deny() -> bool:
	return _flat_play(UI_DENY)


func _at(id: StringName, at: Vector3, volume: float = 1.0) -> bool:
	return play_at_point(id, at, volume)


func _flat_play(id: StringName) -> bool:
	return play_flat(id)


func describe() -> Dictionary:
	var out := describe_base()
	out["ids"] = ids().size()
	out["taunts_loaded"] = _taunts.size()
	return out
