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

func _wire_layout() -> PackedFloat64Array:
	return stock_layout()


func _wire_names() -> PackedStringArray:
	return stock_names()


func _equals(other: GSNetInput) -> bool:
	var them := other as PhNetCommand
	return them != null and slot == them.slot and aim == them.aim and move.equals(them.move)
