extends RefCounted

## What the stand-ins ask of gs-sim ([code]GSSimStandIns[/code]): the first hunter a hidden prop sees, the pool of
## hiding places it chooses among, and how many of its kind stand round each piece. Every ask has its script beside it
## in ph_bots*.gd, which answers with no library, with [member native_hide] off, or when a game's own script overrides
## a method the native answer stands for.

const PhPaths := preload("ph_paths.gd")

## True (the default): asked of gs-sim; false: in script. The cvar `ph_native_hide`.
static var native_hide: bool = true

## How many of its kind make a place as good as it gets (ph_bots_survey.gd's KIN_FULL).
var _full: int = 0
# Weak: the stand-ins hold this object.
var _bots: WeakRef = null
var _table: RefCounted = null
var _ray: RefCounted = null
var _asked: bool = false
var _watch_stock: bool = false
var _pool_stock: bool = false
var _kin_stock: bool = false
var _bound_tick: int = -1
var _dirty: bool = true
var _spots_ok: bool = false
var _kinds: Dictionary[StringName, int] = {}
var _no_rids: Array[RID] = []


func _init(bots: RefCounted, full: int) -> void:
	_bots = weakref(bots)
	_full = full


## Whether the stand-ins' script leaves every one of [param hooks] as this game wrote it.
func stock(hooks: PackedStringArray, system: String) -> bool:
	var base := load(PhPaths.rebase("res://game/ph_bots.gd")) as Script
	return not GSNativeHooks.overridden(_bots.get_ref() as Object, base, hooks, system)


func _native() -> RefCounted:
	if not native_hide:
		return null
	if not _asked:
		_asked = true
		if GSSim.has(&"stand_ins") and GSSim.has(&"sight"):
			_table = ClassDB.instantiate(GSSim.MODULES.get(&"stand_ins", &""))  # perf-lint: allow dynamic_call made once; MODULES.get keeps an older gs-sim parsing
			_ray = ClassDB.instantiate(GSSim.MODULES[&"sight"])
			_table.call(&"set_sight", _ray)  # perf-lint: allow dynamic_call once a match
			_watch_stock = stock(["_los"], "prop hunt stand-in watch")  # perf-lint: allow alloc once a match
			_pool_stock = stock(["fit", "_pool"], "prop hunt hiding pool")  # perf-lint: allow alloc once a match
			_kin_stock = stock(["_kin_count"], "prop hunt kin count")  # perf-lint: allow alloc once a match
	return _table


## The hiding places changed: the next [method hides] sends them again.
func spots_changed() -> void:
	_dirty = true


## Whether [method first_seen] can answer this tick; binds its ray to the world the first time a tick asks.
func watches() -> bool:
	if _native() == null or not _watch_stock:
		return false
	var game: Node3D = (_bots.get_ref() as Object).get("game")  # perf-lint: allow dynamic_call once every fourth tick a stand-in
	var tick := int(game.get("_tick"))  # perf-lint: allow dynamic_call once every fourth tick a stand-in
	if tick != _bound_tick:
		_bound_tick = tick
		var physics: Object = game.get("physics")  # perf-lint: allow dynamic_call once every fourth tick a stand-in
		var mask := 1
		if physics != null:
			mask = int(physics.call(&"layer_mask", &"world")) | int(physics.call(&"layer_mask", &"prop"))  # perf-lint: allow dynamic_call once a tick
		_ray.call(&"bind", game.get_world_3d().direct_space_state, mask, _no_rids, null, null, 0, Vector3.ZERO, 0.0, 0.0)  # perf-lint: allow all once a tick
	return true


## The first of [param heads] nearer than [param sight] to [param eye] with nothing in between; -1 for none.
func first_seen(eye: Vector3, heads: PackedVector3Array, sight: float) -> int:
	return int(_table.call(&"first_seen", eye, heads, sight))  # perf-lint: allow dynamic_call one native ask


## For each of [param props], how many of its kind stand within [param radius], itself among them; empty when script
## has to count.
func kin(props: Array, radius: float) -> PackedInt32Array:  # perf-lint: allow untyped_array a survey, not a tick
	if _native() == null or not _kin_stock:
		return PackedInt32Array()
	var at := PackedVector3Array()
	var kinds := PackedInt32Array()
	for prop: Dictionary in props:
		var _a := at.push_back((prop["transform"] as Transform3D).origin)
		var _k := kinds.push_back(_code(prop["id"]))
	return _table.call(&"kin", at, kinds, radius)  # perf-lint: allow dynamic_call a survey, not a tick


func _code(kind: StringName) -> int:
	if not _kinds.has(kind):
		_kinds[kind] = _kinds.size()
	return _kinds[kind]


## Whether [method pool] can answer; sends [param spots] when they changed.
func hides(spots: Array[Dictionary]) -> bool:
	if _native() == null or not _pool_stock:
		return false
	if _dirty:
		_dirty = false
		_spots_ok = _send(spots)
	return _spots_ok


func _send(spots: Array[Dictionary]) -> bool:
	var at := PackedVector3Array()
	var props := PackedInt32Array()
	var kinds := PackedInt32Array()
	var kin_of := PackedInt32Array()
	var exposure := PackedFloat64Array()
	var enclosure := PackedFloat64Array()
	for spot: Dictionary in spots:
		var _a := at.push_back(spot["at"])
		var _p := props.push_back(int(spot["prop"]))
		var _k := kinds.push_back(_code(StringName(spot["kind"])))  # perf-lint: allow alloc after a survey, not a tick
		var _n := kin_of.push_back(int(spot.get("kin", 1)))
		var _e := exposure.push_back(float(spot["exposure"]))
		var _c := enclosure.push_back(float(spot["enclosure"]) if spot.has("enclosure") else -1.0)
	return bool(_table.call(&"set_spots", at, props, kinds, kin_of, exposure, enclosure, _full))  # perf-lint: allow dynamic_call after a survey, not a tick


## The same list as ph_bots.gd's [code]_pool[/code]: copies of the places that pass, scored, in the order surveyed.
func pool(spots: Array[Dictionary], at: Vector3, near: float, kind: StringName, bad: Array, snug: bool) -> Array:  # perf-lint: allow untyped_array a pick, not a tick
	var out: Array = []  # perf-lint: allow all a pick, not a tick
	var code := -1 if kind == &"" else _code(kind)
	var picked: PackedInt32Array = _table.call(&"pool", at, near, code, PackedInt32Array(bad), snug)  # perf-lint: allow dynamic_call a pick, not a tick
	for i in picked:
		var scored := spots[i].duplicate()  # perf-lint: allow alloc a pick, not a tick
		scored["exposure"] = float(_table.call(&"scored", i))  # perf-lint: allow dynamic_call a pick, not a tick
		out.append(scored)
	return out
