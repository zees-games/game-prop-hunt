extends GSSimPropDebrisNode

## A piece of furniture shot to bits: its own meshes as loose pieces plus a few chips in its colour, thrown from the shot and gone after seconds. Drawn only (a client).
## They collide with the building and nothing else (world layer): a piece a player could stand on would be one the server does not know of, and the decoy check reads the furniture the server built.

const LIFETIME := 4.0
const CHIPS := 7

## Seconds over which the thrown pieces shrink to nothing: 0 (furniture) keeps them whole to
## the end. A found player's prop pops (`PhClient._burst_prop`): most of Kenney's furniture is
## one mesh, and one whole bookcase thrown is a bookcase knocked over, not a player found.
var pop_seconds: float = 0.0

## How many chips a burst throws.
var chips: int = CHIPS

var _left := LIFETIME
var _bodies: Array[RigidBody3D] = []
var _pieces: Array[MeshInstance3D] = []
var _flight: RefCounted = GSNativeHooks.make(&"GSSimPropFlight", "a burst's pieces do not shrink")
var _age := 0.0
