extends GSNetBehaviour

## One of the map's toys on the wire (gs-props' [GSPropBody]): where its moving part is and how it is turned, whether it is on, and how often it has been used.
## The server's physics, never predicted: Godot's rigid-body solver differs between machines, so the client's toy is frozen and posed from these ([method GSPropBody.show_state]).
## Paired by index, so the TOYS event carries only net ids in toy order. A use count rather than an event (eight bits, wraps): a client plays the sound when it moves, so a joiner or lost packet costs only a late sound.

var toy: GSPropBody = null

var net_position: Vector3 = Vector3.ZERO
var net_rotation: Quaternion = Quaternion.IDENTITY
var net_on: bool = false
var net_count: int = 0


var _body_mirror := GSSimBodyMirror.new()


func _register_net_vars() -> void:
	_body_mirror.bind(self, "ph_toy_net.gd", "toy")
	replicate(&"net_position", GSNetVar.Type.VECTOR3_POSITION).interpolated()
	# Nine bits an element, under a degree: nobody lines a ball up to a degree.
	replicate(&"net_rotation", GSNetVar.Type.QUATERNION).bits(9).interpolated()
	replicate(&"net_on", GSNetVar.Type.BOOL)
	replicate(&"net_count", GSNetVar.Type.UINT).bits(8)


## Whether a state has arrived: before one the fields are zero, and a toy posed from them would
## jump to the world's origin.
var _seen: bool = false
