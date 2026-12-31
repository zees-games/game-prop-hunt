extends RefCounted

## The kinds of everything on the wire that is not a snapshot or an input. Both ends of every body are gs-sim's
## (`gs_net/prop_hunt`), which numbers these kinds in this order: add at the end, there and here.
## `MAP` carries the normalised document whole, deflated (see [PhMapDoc]); after that only `DISGUISE` and taunts change the world, and a snapshot carries players.

enum Kind {
	## Who you are, how fast the server ticks, and how long each part of a round is.
	HELLO,
	## The map, as a document. Build it from this.
	MAP,
	## A player is in the world: net id, name, side, face.
	JOIN,
	LEAVE,
	## A player changed sides: the draw at the top of a round.
	TEAM,
	## The round clock and the numbers a client cannot count for itself.
	CLOCK,
	## A round began or ended, and who won.
	ROUND,
	## The round moved on: hiding, seeking.
	PHASE,
	## Somebody is out, and what did it.
	DEATH,
	## Somebody was handed a weapon.
	ARMED,
	## Text for one player.
	NOTICE,
	## One routed chat line.
	CHAT,
	## What this one player's camera is on now that they are out. To its owner only.
	SPECTATE,
	## What somebody is hiding as now: a prop, turned, or their own body.
	DISGUISE,
	## Somebody taunted: which taunt, and whether it was forced on them.
	TAUNT,
	## The furniture bit back: to the hunter who shot it, how much it cost.
	DECOY,
	## A breakable piece of the map was shot to bits: which, from where, and whether quietly
	## (told to a joiner, no debris).
	BROKEN,
	## Your shot landed: where, whether it killed, whether to the head. To the shooter only.
	HIT,
	## The map's toys: the map's id, then their net ids in toy order (both ends build them in
	## the same order from the map). After MAP, and to a joiner after theirs.
	TOYS,
	## A hunter threw a grenade: the server's number for it, the weapon, where from, how fast,
	## its fuse. A client flies its own copy (`PhProjectiles`), which decides nothing.
	LAUNCH,
	## A gun hit the floor: its id, weapon, ammunition, pose, velocity, life left and whether it already rests.
	WEAPON_DROP,
	## A dropped gun came to rest where it lies.
	WEAPON_SETTLED,
	## A dropped gun is gone: taken, timed out or cleared.
	WEAPON_GONE,
	## A hunter's gun left their hands (thrown or dropped dead): who and which. Encoded as ARMED is.
	WEAPON_LOST,
	## One piece of a map too large for one MAP ([constant PhMapDoc.PART_BYTES] and up): its
	## index, how many pieces, the whole size, then the bytes. Sent in order instead of MAP; a
	## client joins them and builds as from a MAP. Appended, so every kind before it reads the same.
	MAP_PART,
}

enum Ask {
	## I have built my world and can receive. Tell me everything in it.
	READY,
	## I typed a line. The server decides what channel it lands on and who hears it.
	SAY,
	## I am out: show me the next person, the previous one, or the other camera.
	SPECTATE,
	## Make me what I am looking at. The server looks.
	DISGUISE,
	## Show my face, or put back the prop I took off.
	REVEAL,
	## Lock my turn, or tilt me: [enum PhGame.Turn].
	TURN,
	## Taunt: one by index, or any.
	TAUNT,
	## Switch my flashlight.
	FLASHLIGHT,
	## Throw the gun in my hand.
	DROP_WEAPON,
}

## The most one MAP or MAP_PART carries: a piece ([constant PhMapDoc.PART_BYTES]) and its
## header. Not a limit on a map: a larger one goes as several MAP_PARTs.
const MAP_BYTES := 65536 + 16


static func kind_name(kind: int) -> String:
	var names := Kind.keys()
	return String(names[kind]) if kind >= 0 and kind < names.size() else "?"


static func ask_name(ask: int) -> String:
	var names := Ask.keys()
	return String(names[ask]) if ask >= 0 and ask < names.size() else "?"


## A chat line's kind field, as gs-sim writes it.
const CHAT_KIND_BITS := 4


## Whether every [enum GSChatMessage.Kind] fits in [constant CHAT_KIND_BITS]. gs-chat owns
## that enum, so it can grow under this game; headless_net reads this.
static func chat_kinds_fit() -> bool:
	return GSChatMessage.KIND_NAMES.size() <= (1 << CHAT_KIND_BITS)
