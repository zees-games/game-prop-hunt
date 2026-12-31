extends GSNetBehaviour

## One of the map's toys on the wire (gs-props' [GSPropBody]): where its moving part is and how it is turned, whether it is on, and how often it has been used.
## The server's physics, never predicted: Godot's rigid-body solver differs between machines, so the client's toy is frozen and posed from these ([method GSPropBody.show_state]).
## Paired by index, so the TOYS event carries only net ids in toy order. A use count rather than an event (eight bits, wraps): a client plays the sound when it moves, so a joiner or lost packet costs only a late sound.

var toy: GSPropBody = null

var net_position: Vector3 = Vector3.ZERO
var net_rotation: Quaternion = Quaternion.IDENTITY
var net_on: bool = false
var net_count: int = 0


## Whether a state has arrived: before one the fields are zero, and a toy posed from them would
## jump to the world's origin.
var _seen: bool = false
