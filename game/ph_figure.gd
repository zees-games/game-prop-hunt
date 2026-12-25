extends ZeeHeldFigure

## Somebody ELSE: the family's [GSPlayerFigure] at its stock side tint, the held weapon in the right hand ([ZeeHeldFigure]).
## Client side only; top level, placed by the client every frame.
## Their shot sounds from the counter (`PhAudio.on_weapon`); the hand draws the flash and the tracer.


func _init() -> void:
	channel = "ph.figure"
