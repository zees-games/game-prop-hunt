extends RefCounted

## What a player looks like, as a gs-user-avatar document: the schema, the stock avatar, and which skin a document asks for.
## One slot, because every Blocky Character shares geometry and UVs: the eighteen people [PhFigure] draws are eighteen atlases on one mesh, and the side is a torso tint the game decides.
## Data only, so a dedicated server validates without the art; [constant SKINS] and [member skin_atlases] are the same list in the same order.

const SCHEMA_ID := &"ph_people"

const SLOT_SKIN := &"skin"

## All eighteen of the kit's people, so every site skin is drawn as itself. The letter is the kit's own.
## The first [constant STOCK_COUNT] are [code]PhFigure.ATLASES[/code], in order.
const SKINS: Array[StringName] = [
	&"skin_a", &"skin_b", &"skin_c", &"skin_e", &"skin_f", &"skin_k",
	&"skin_d", &"skin_g", &"skin_h", &"skin_i", &"skin_j", &"skin_l",
	&"skin_m", &"skin_n", &"skin_o", &"skin_p", &"skin_q", &"skin_r",
]

## How many of [constant SKINS] a player with no avatar of their own is drawn from.
const STOCK_COUNT := 6

## The atlas of each of [constant SKINS], in the same order, built once: the kit names the file by the same letter.
static var skin_atlases := PackedStringArray(SKINS.map(func(skin: StringName) -> String:
	return "res://assets/kenney/characters/Textures/texture-%s.png" % String(skin).trim_prefix("skin_")))


## Built once per game; it is content, not state.
static func schema() -> GSAvatarSchema:
	var s := GSAvatarSchema.new()
	s.id = SCHEMA_ID
	s.version = 1

	var skin := GSAvatarSlot.new()
	skin.id = SLOT_SKIN
	skin.display_name = "Person"
	skin.required = true
	skin.default_part = SKINS[0]
	s.slots.append(skin)

	for id in SKINS:
		var part := GSAvatarPart.new()
		part.id = id
		part.slot = SLOT_SKIN
		part.display_name = "Person %s" % String(id).trim_prefix("skin_").to_upper()
		# Free and shipped in the pack: nobody has to own a face.
		part.free = true
		part.colour_channels = 0
		s.parts.append(part)

	return s


## The avatar a player with none of their own wears: the skin their id hashes to.
## [param player_id] is the game's own key (`u<session>`) and the hash is [code]PhPlayer[/code]'s from before documents, so nobody's character changed.
static func stock_avatar(player_id: StringName) -> GSAvatar:
	var avatar := GSAvatar.make(SCHEMA_ID)
	avatar.set_part(SLOT_SKIN, SKINS[stock_index(player_id)])
	return avatar


static func stock_index(player_id: StringName) -> int:
	return int(hash(String(player_id)) & 0x7fffffff) % STOCK_COUNT


## Which of [constant SKINS] a document asks for, or -1 for none this game has.
## -1 rather than a guess: another schema or an unshipped skin is not this game's to reinterpret, and the stock person is real rather than wrong.
static func skin_index(avatar: GSAvatar) -> int:
	if avatar == null or avatar.schema_id != SCHEMA_ID:
		return -1

	return SKINS.find(avatar.part_in(SLOT_SKIN))


## A member's site avatar as one of the kit's people: their top's skin (`GSPlatformIdentity.avatar_translate_fn`).
## Null for a skin not drawn or a document not the site's, so the member is their stock person.
static func from_site(foreign: GSAvatar) -> GSAvatar:
	var top := _site_skin(foreign, &"top")
	var skin := StringName("skin_%s" % top)

	if top == "" or not SKINS.has(skin):
		return null

	var avatar := GSAvatar.make(SCHEMA_ID)
	avatar.set_part(SLOT_SKIN, skin)
	return avatar


## The letter of the site's skin in [param slot] of its `builtin` document, or "".
## The site's avatar is the Kenney kit's eighteen skins, `skin-a` to `skin-r`, chosen per face, top and legs: the atlases this game draws, spelt the site's way.
static func _site_skin(foreign: GSAvatar, slot: StringName) -> String:
	if foreign == null or foreign.schema_id != &"builtin":
		return ""

	# [b]The site files a part as `<slot>.<option>`[/b] (`top.skin-k`; its GodotPartId), so
	# the slot's own prefix comes off first. A bare `skin-k` is still read: checking only
	# the bare form refused every real site avatar, and every member wore a stock look.
	var part := String(foreign.part_in(slot)).trim_prefix(String(slot) + ".")

	if part.length() != 6 or not part.begins_with("skin-"):
		return ""

	var letter := part.substr(5, 1)
	return letter if letter >= "a" and letter <= "r" else ""
