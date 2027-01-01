extends RefCounted

## The stand-ins' asks of gs-sim ([code]GSSimStandIns[/code]): hiding places, and kin round each piece.

const PhPaths := preload("ph_paths.gd")
## No place to pick.
const NONE: Array[Variant] = []

## How many of its kind make a place as good as it gets (ph_bots_survey.gd's KIN_FULL).
var _full: int = 0
# Weak: the stand-ins hold this object.
var _bots: WeakRef = null
var _table: RefCounted = null
var _asked: bool = false
var _kin_stock: bool = false
var _dirty: bool = true
var _spots_ok: bool = false
var _kinds: Dictionary[StringName, int] = {}


func _init(bots: RefCounted, full: int) -> void:
	_bots = weakref(bots)
	_full = full


## Whether the stand-ins' script leaves every one of [param hooks] as this game wrote it.
func stock(hooks: PackedStringArray, system: String) -> bool:
	var base := load(PhPaths.rebase("res://game/ph_bots.gd")) as Script
	return not GSNativeHooks.overridden(_bots.get_ref() as Object, base, hooks, system)


func _native() -> RefCounted:
	if not _asked:
		_asked = true
		if GSSim.has(&"stand_ins"):
			_table = ClassDB.instantiate(GSSim.MODULES.get(&"stand_ins", &""))  # perf-lint: allow dynamic_call made once; MODULES.get keeps an older gs-sim parsing
			_kin_stock = stock(["_kin_count"], "prop hunt kin count")  # perf-lint: allow alloc once a match
	return _table


## The hiding places changed: the next [method hides] sends them again.
func spots_changed() -> void:
	_dirty = true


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


## Which of [param props] a player may hide as and that start no higher than [param top].
# hot-script: rules runs on a player, entity or button event. Per-tick work here: WRITE IT IN RUST.
func usable(props: Array, catalogue: Object, rules: GSPropDisguiseRules, top: float) -> PackedInt32Array:  # perf-lint: allow untyped_array a survey, not a tick
	if _native() == null:
		return PackedInt32Array()
	return _table.call(&"usable", props, catalogue, rules, top)  # perf-lint: allow dynamic_call a survey, not a tick


## The kind of the piece nearest to [param at] a player may hide as, or none.
# hot-script: rules runs on a player, entity or button event. Per-tick work here: WRITE IT IN RUST.
func nearest(props: Array, catalogue: Object, rules: GSPropDisguiseRules, at: Vector3) -> StringName:  # perf-lint: allow untyped_array a pick, not a tick
	if _native() == null:
		return &""
	return _table.call(&"nearest", props, catalogue, rules, at)  # perf-lint: allow dynamic_call a pick, not a tick


func _code(kind: StringName) -> int:
	if not _kinds.has(kind):
		_kinds[kind] = _kinds.size()
	return _kinds[kind]


## Whether [method pool] can answer; sends [param spots] when they changed.
func hides(spots: Array[Dictionary]) -> bool:
	if _native() == null:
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


## The places that pass, copies of the places that pass, scored, in the order surveyed.
func pool(spots: Array[Dictionary], at: Vector3, near: float, kind: StringName, bad: PackedInt32Array, snug: bool) -> Array[Variant]:
	if not hides(spots):
		return NONE
	return _table.picks(spots, at, near, -1 if kind == &"" else _code(kind), bad, snug)
