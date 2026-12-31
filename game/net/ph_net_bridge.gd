extends GSSimPhNet

const _io_result := GSResult
const Movement := GSFpsNetSync
const Death := GSPlayerDeath
const Spawn := GSWeaponSpawn
const CHAT_KINDS := GSChatMessage.KIND_NAMES
var net: GSNetManager = null
var link: Node = null
var rtt_source: Callable = Callable()

const PhEvent := preload("ph_event.gd")
const PhEvents := preload("ph_events.gd")
const PhNetCommand := preload("ph_net_command.gd")
const PhNetLink := preload("ph_net_link.gd")
const PhPlayerNet := preload("ph_player_net.gd")
const PhSeatWire := preload("ph_seat_wire.gd")
const PhToyNet := preload("ph_toy_net.gd")
const PhWeaponNet := preload("ph_weapon_net.gd")
const PhInterest := preload("ph_interest.gd")
const PhRequest := preload("ph_request.gd")

const PhGame := preload("../ph_game.gd")
const PhMapDoc := preload("../ph_map_doc.gd")
const PhPlayer := preload("../ph_player.gd")
const _identity_type := GSNetIdentity
const _avatar_type := GSAvatar
const _toy_type := PhToyNet
const _map_doc_type := PhMapDoc
const _disguise_type := GSPropDisguise

## Joins a [PhGame] to a [GSNetManager]: the netcode seam, and the only file that names both.
## Usage: attach(game, net), open_link(...), then server_tick / client_tick; see the gs-game netcode.
## The game's tick is whole-world while gs-net ticks per entity; [method ensure_game_ticked] reconciles them.

const CHANNEL := "ph.net"

## Bytes of acknowledgement in front of every input packet. [method GSNetManager.encode_ack].
const ACK_BYTES := 4

## Commands per input packet: this tick's and the four before it, so one lost ENet packet costs no tick.
## Measured in game-fatal-contact: 80% of ticks right at 20% loss with one copy, 99-100% with three, five closed the rest.
const INPUT_COPIES := 5

## How often the round clock and its numbers go out, in ticks (twice a second).
## They change only when somebody is found or a second passes; the client advances the clock between messages.
const CLOCK_EVERY := 32

## The client has been told who it is. [param player_id] is the session id.
signal hello_received(player_id: int)

## Somebody joined, left or changed sides. Client side; the HUD and a scoreboard read it.
signal roster_changed(player_id: int)

## A round began or ended. [param why] is the server's sentence about who won.
signal round_changed(number: int, began: bool, winner: int, why: String)

## The round changed half. Client side.
signal phase_received(phase: int)

## Somebody died, and what did it.
signal death_received(player_id: int, by: int, why: StringName, weapon_id: StringName)

## Somebody was handed, or picked up, a weapon. The HUD names it.
signal armed_received(player_id: int, weapon_id: StringName)
## Your shot landed (see [signal PhGame.hit_landed]); only ever to the shooter.
signal hit_received(point: Vector3, killed: bool, headshot: bool)

signal notice_received(text: String)

## Client side: the server moved this client's own camera. [param mode] is
## [enum GSSpectatorView.Mode]; the view has already been adopted by the world's mirror.
signal spectate_received(viewer: int, mode: int, target: int)

## Client side: somebody else used their weapon [param times] times since the last snapshot; [param kind] is a `ZeeWeaponNet.KIND_*`.
## Relayed from that player's own behaviour, the only place a client builds them per JOIN.
signal weapon_used_by(session_id: int, times: int, kind: int)

## Client side: the map was rebuilt from what the server sent. The HUD names it.
signal map_received(map_id: StringName)

## Client side: somebody's disguise changed. [param revealed] says they took a prop off to
## show their face.
signal disguise_received(player_id: int, revealed: bool)

## Client side: somebody taunted.
signal taunt_received(player_id: int, taunt_id: StringName, forced: bool)

## Client side: this client's hunter shot the furniture and paid [param amount] for it.
signal decoy_received(amount: float)

## Somebody pressed Enter. Server side; the bridge carries chat and decides nothing about it.
## Who may say what is [GSChatRouter]'s, in the services layer.
signal say_requested(peer_id: int, channel_id: StringName, text: String)

## A voice frame arrived. Server side; the payload is unparsed and must not be trusted —
## [method GSVoiceRouter.relay] is what stamps the speaker, from the peer id below.
signal voice_requested(peer_id: int, payload: PackedByteArray)

## Client side: one routed line, and one voice frame.
signal chat_received(wire: Dictionary)
signal voice_arrived(payload: PackedByteArray)

var game: PhGame = null

## Which session this process is. Zero on a server.
var local_player_id: int = 0

## Where a voice frame goes on the server. Assigned by [GSGameModule] to the services
## layer's `relay_voice`, because the bridge is the only thing that names both ends.
var voice_relay_fn: Callable = Callable()

## `func(session_id: int) -> GSAvatar`: what a player looks like, asked once as they are
## seated. Assigned by the module, which is what has the identity layer; unset, or answering
## null, is the stock person, which is what everybody was before there was one.
var avatar_fn: Callable = Callable()

var _entities: Node = null

## session id -> [PhPlayerNet].
var _behaviours: Dictionary = {}

## The next session id for somebody the world made itself, well above anything gs-server issues.
## A player id is `u<session>` and a name like `bot` parses back to session ZERO, so two bots would share an entry and gs-net's broadcast address.
const FIRST_BOT_SESSION := 900000

var _next_bot_session: int = FIRST_BOT_SESSION

var _player_of_peer: Dictionary = {}
var _peer_of_player: Dictionary = {}
var _ready_peers: Dictionary = {}
## Carries the game's profile runtime over this manager; null when the types would not register.
var profile_link: GSNetProfileLink = null
## Server: peers whose READY came before their seat ([method add_player]), admitted when seated.
## Over lossy ENet READY can overtake `loaded`, and dropping it left that client waiting for a world for ever.
var _ready_unseated: Dictionary = {}

var _tick: int = 0
var _game_ticked_for: int = -1

## Server only: whether [method GSNetManager.server_tick] is on the stack, and the net ids released during it.
## An entity released mid-tick would leak a lag-compensation track, because `server_tick` still holds the identity list it took earlier.
## The ids are forgotten again here once the manager lets go of that list.
var _in_server_tick := false
var _unregistered_in_tick: Array[int] = []
var _client_ticked_for: int = -1

## The guns on the floor, over the link; a client connects to its `lost_received`.
var weapon_net := PhWeaponNet.new()

## The map the clients were last sent, as `[kind, body]` messages (one MAP, or MAP_PARTs in
## order), so a late joiner is sent the same bytes.
var _map_messages: Array = []

## A client's map while it arrives in MAP_PARTs, joined in Rust: the next piece expected, how many, the whole size
## and the bytes so far.
var _map_next: int = 0
var _map_count: int = 0
var _map_total: int = 0
var _map_joined: PackedByteArray = PackedByteArray()


func _exit_tree() -> void:
	# The link and the runtime hold each other through broadcast; left, both outlive the process's exit.
	if profile_link != null:
		profile_link.release()
		profile_link = null


## [param p_game] and [param p_net], in the shape [GSGameNetcode] calls it.
func attach(p_game: Object, p_net: GSNetManager) -> GSResult:
	var world := p_game as PhGame

	if world == null or p_net == null:
		return GSResult.fail(GSError.CODE_INVALID, "A bridge needs a world and a manager.")

	if world.authoritative != p_net.is_server:
		return GSResult.fail(
			GSError.CODE_STATE,
			"The world and the manager disagree about who is authoritative.",
			"world=%s net.is_server=%s" % [world.authoritative, p_net.is_server]
		)

	game = world
	net = p_net
	weapon_net.attach(self)

	_entities = Node.new()
	_entities.name = "Entities"
	add_child(_entities)

	net.send_fn = _send

	var event := net.messages.register(
		PhEvent.NAME, PhEvent,
		GSNetMessage.Delivery.RELIABLE, GSNetMessage.Direction.TO_CLIENT
	)

	if not event.ok:
		return event

	var request := net.messages.register(
		PhRequest.NAME, PhRequest,
		GSNetMessage.Delivery.RELIABLE, GSNetMessage.Direction.TO_SERVER
	)

	if not request.ok:
		return request

	net.messages.on(PhEvent.NAME, _on_event)
	net.messages.on(PhRequest.NAME, _on_request)

	# Edited profiles reach every client, so a remote admin's panel shows what the server holds; edits themselves go through the remote workbench.
	profile_link = GSNetProfileLink.attach(net, world.ensure_runtime())

	# Both ends. The server's tick is `server_tick` and the client's is `client_tick`, which
	# simulates what it predicts and leaves the rest to interpolation. A world still running
	# its own `_physics_process` would move every player twice.
	game.external_tick = true

	# The map's toys: the server's leave the registry before their nodes go and the new ones are
	# named after MAP; a client's mirrors stay registered and are handed this end's toys when
	# its map is built.
	if net.is_server:
		game.world_clearing.connect(_release_toys)
	else:
		game.world_clearing.connect(_unpair_toys)
		game.world_rebuilt.connect(_pair_pending_toys)

	if net.is_server:
		# See [PhInterest]: no prop in a hunter's snapshot while the props hide.
		var interest := PhInterest.new()
		interest.game = game
		net.interest = interest

		game.player_added.connect(_on_player_added)
		game.player_removed.connect(_on_player_removed)
		game.world_rebuilt.connect(_on_world_rebuilt)
		game.round_began.connect(_on_round_began)
		game.round_over.connect(_on_round_over)
		game.phase_changed.connect(_on_phase_changed)
		game.player_died.connect(_on_player_died)
		game.side_changed.connect(_on_side_changed)
		game.disguise_changed.connect(_on_disguise_changed)
		game.taunted.connect(_on_taunted)
		# Here and not in the module: the net suite has no module, and mg-deathrun found a handout
		# wired there that reached nobody in it.
		game.player_armed.connect(announce_armed)
		# To the shooter alone: a hit marker is that player's business.
		game.hit_landed.connect(_on_hit_landed)
		# To the one who asked or paid, never broadcast: a refusal is that person's business, and
		# what a decoy cost a hunter tells everybody else where they are standing.
		game.refused.connect(func(id: StringName, why: String) -> void:
			var peer_id := peer_for_player(session_of(id))
			if peer_id > 0:
				notice(peer_id, why))
		# Everybody: a bottle shot to bits is a bottle gone for everybody, and its debris is
		# what tells a hunter across the room that somebody is shooting there.
		game.prop_broken.connect(_on_prop_broken)
		game.decoy_hit.connect(_on_decoy_hit)
		# Everybody: a grenade in the air is everybody's business, and the throw is all a client
		# needs to fly the same one. Hunters throw only in the seek, so nothing here crosses the
		# blindfold.
		if game.projectiles != null:
			game.projectiles.launched.connect(_on_launched)
		if game.spectate != null:
			game.spectate.view_changed.connect(_on_spectate_changed)

		_wire_lag_compensation()
		weapon_net.watch(game.weapon_layer)

	return GSResult.success(true)


## Hands gs-combat the rewind and restore callables that make lag compensation real.
## Unset, gs-combat resolves every shot against the present while the flag claims it is on; gs-net already records the history.
## The shooter is not excluded: `resolve_shot` fixes `shot.origin` before rewinding, and self damage is refused separately.
func _wire_lag_compensation() -> void:
	if game.combat == null or net == null:
		return

	if game.combat.config != null:
		game.combat.config.lag_compensation = true

	game.combat.rewind_fn = func(target_tick: float) -> void:
		var _rewound := net.history.rewind(
			net.registry.all(), int(target_tick), net.clock.tick
		)

	game.combat.restore_fn = func() -> int:
		return net.history.restore()

	GSLog.debug(CHANNEL, "lag compensation is wired to the netcode's history", {
		"max_rewind_ms": game.combat.config.max_rewind_ms if game.combat.config != null else 0.0,
	})


## Opens the link under [param parent], whose NAME is half the RPC routing.
## Godot routes an RPC by node path, so a link opened elsewhere sends every message nowhere, with no error.
func open_link(parent: Node) -> void:
	if parent == null or link != null:
		return

	link = PhNetLink.attached_to(parent, self, net != null and net.is_server)
	# Not parent.add_child: the link has to sit under `Server` (RPCs route by path) but must
	# die with this bridge. A bare add_child left a second link after every module reload, and
	# Godot renamed the live one `@Node@n`, so RPCs to real clients were silently lost.
	GSGameLink.attach(link, parent, self, PhNetLink.NODE_NAME)


static func player_key(session_id: int) -> StringName:
	return StringName("u%d" % session_id)


static func session_of(id: StringName) -> int:
	return String(id).trim_prefix("u").to_int()


## The map's toys on the wire, one behaviour per toy in toy order, and the TOYS event that names
## their net ids (kept for a joiner).
var _toy_nets: Array = []
var _toys_body: PackedByteArray = PackedByteArray()

## Client: which map the last TOYS was for. Its mirrors are registered at once and handed their
## toys when this end's toys for that map exist ([method _pair_pending_toys]).
var _toys_map: StringName = &""

## Client: where the mirrors live, which is not under the toys: a client registers them the
## moment TOYS arrives, before its own map may be built, and keeps them through a map change.
var _toy_holder: Node3D = null


func describe() -> Dictionary:
	var out := {
		"server": net != null and net.is_server,
		"players": _behaviours.size(),
		"ready_peers": _ready_peers.size(),
		"tick": _tick,
	}

	if not (net != null and net.is_server):
		out["local_player"] = local_player_id

	if link != null:
		out["link"] = link.describe()

	return out


func describe_lines() -> PackedStringArray:
	var lines := PackedStringArray([
		"bridge     %s" % ("server" if net != null and net.is_server else "client"),
		"players    %d" % _behaviours.size(),
		"peers      %d ready" % _ready_peers.size(),
		"tick       %d" % _tick,
	])

	if link != null:
		lines.append_array(link.describe_lines())

	return lines
