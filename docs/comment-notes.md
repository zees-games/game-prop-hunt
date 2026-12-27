# Design notes moved out of the code

The longer reasoning that used to sit above code in the files below, kept here when the comment was cut to its summary. Each entry starts with the line that stayed in the code.

## `examples/headless_roster_turn.gd`

- A tick with the player lists kept and the toys pushed natively plays exactly as one without. Two seeded servers of the same round in lockstep, each in its own physics world: one walks every player for every `players_on` and pushes toys in script, the other keeps the lists for the tick and hands the whole roster to gs-props' `push_all`. Bodies, disguises, points, the stand-ins' memory and every toy's place must match every tick. The counters line prints how many pushes gs-sim gave.

## `game/ph_config.gd`

- Every weapon a hunter may carry, each once. A stray doc line that sat above it belongs to the hunter count: how many hunters a round with `players` in it has; `per` is a map's own players per hunter (0: the server's); the server's least and most hunters hold either way.

## `game/ph_touch.gd`

- The buttons are the side's. A hunter's fire, reload and aim, a prop's swap, lock and taunt, and jump for both. The client turns a press into what the key would have done. A hunter pays in health for every piece of real furniture shot, which is why the crosshair only marks a living prop's hull as an enemy and auto-fire stays off.

## `tools/visual_qa.gd`

- person_<letter>, weapon_<id>, prop_<id>. `person_<letter>`: one of the six people (PhFigure) walking, running, crouching, jumping; f is a hunter's eye a few metres in front. `weapon_<id>`: a hunter's weapon; f is the real view model (ZeeViewModel with its arms) at the eye, t and o draw the person holding it (PhFigure.hold) through draw, fire and reload. `prop_<id>`: a catalogue prop on a turntable, one full turn in two seconds; f is an eye scaled to the prop looking at it. The outside views and frame saving are gs-game's GSGameVisualQaViews, through GSGameVisualQaCapture.
