extends GSNetInput

const PhNetCommand := preload("ph_net_command.gd")

## One tick of a player's intent, on the wire: a movement command and a weapon slot.
## The three game buttons ride in [member GSFpsCommand.buttons] like a jump: per-tick, held, and ordered against the movement they were aimed with,
## where a reliable request would arrive a round trip later against a position already left. The slot is its own field ([GSFpsCommand] has eight buttons; see [member PhPlayer.wanted_slot]).

## Fire. `BUTTON_USER_0`, which gs-player-controller reserves.
const BUTTON_FIRE := GSFpsCommand.BUTTON_USER_0

## The alt-fire, which on every blaster in the pack is a bash.
const BUTTON_ALT := GSFpsCommand.BUTTON_USER_1

const BUTTON_RELOAD := GSFpsCommand.BUTTON_USER_2

## How many bits the slot takes. Eight slots is one more than the pack uses.
const SLOT_BITS := 3

var move: GSFpsCommand = GSFpsCommand.new()

## Which weapon the player has asked for, or zero for "leave it alone".
var slot: int = 0

## The aim button, held: the sights are up. One bit after the slot, so the command is still 53 bits and seven bytes, but a batch is bit-packed:
## a server of a build before this one reads the next input from the wrong bit, so client and server must be the same build (see docs/design.md "Aim on the wire").
var aim: bool = false

func _write(writer: GSNetWriter) -> void:
	move.write(writer)
	writer.write_uint(clampi(slot, 0, (1 << SLOT_BITS) - 1), SLOT_BITS)
	writer.write_bool(aim)


## [method _read] as rows of kind, bits, min and max ([code]GSNetReader.Field[/code] by number), so gs-sim reads a packet's commands in one call.
## Change it with [method _write]: a debug build says so when the two differ.
const _WIRE_ROWS: PackedFloat64Array = [
	0, SLOT_BITS, 0, 0,
	1, 0, 0, 0,
]
const _WIRE_NAMES: PackedStringArray = ["slot", "aim"]


func _wire_layout() -> PackedFloat64Array:
	# Empty with an older gs-player-controller: _read reads.
	return move.call(&"wire_layout", _WIRE_ROWS) if move.has_method(&"wire_layout") else PackedFloat64Array()  # perf-lint: allow dynamic_call once per script, an older addon lacks it


func _wire_names() -> PackedStringArray:
	return move.call(&"wire_names", "move", _WIRE_NAMES) if move.has_method(&"wire_names") else PackedStringArray()  # perf-lint: allow dynamic_call once per script, an older addon lacks it


func _read(reader: GSNetReader) -> void:
	move = GSFpsCommand.new()
	move.read(reader)
	slot = reader.read_uint(SLOT_BITS)
	aim = reader.read_bool()


## Not optional. Quantisation bounds each field; it cannot bound the relationship between
## them, and a move vector of (1, 1) is 41% more speed than anybody else — a prop that crosses
## a room before a hunter can turn round.
func _sanitise() -> void:
	move.sanitise()
	slot = clampi(slot, 0, (1 << SLOT_BITS) - 1)


func _equals(other: GSNetInput) -> bool:
	var them := other as PhNetCommand
	return them != null and slot == them.slot and aim == them.aim and move.equals(them.move)
