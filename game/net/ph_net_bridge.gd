extends GSSimPhNet

const _io_result := GSResult
const Movement := GSFpsNetSync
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
const PhMapJoin := preload("ph_map_join.gd")
const PhRequest := preload("ph_request.gd")

const PhGame := preload("../ph_game.gd")
const PhMapDoc := preload("../ph_map_doc.gd")
const PhPlayer := preload("../ph_player.gd")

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

func _on_request(message: GSNetMessage) -> void:
	var ask := message as PhRequest

	if ask == null or net == null or not net.is_server:
		return

	# [b]From the message, which gs-net stamped from the TRANSPORT.[/b] A peer id inside a
	# body is a claim; `sender_peer_id` is what the socket said, which is the only version
	# of it a server may act on.
	var peer_id := ask.sender_peer_id

	match ask.kind:
		PhEvents.Ask.READY:
			_admit(peer_id)
		PhEvents.Ask.SAY:
			var said := PhEvents.read_say(ask.reader())

			if bool(said["ok"]):
				# Emitted rather than acted on: everything about what a line means is
				# [GSChatRouter]'s, and the router is the module's.
				say_requested.emit(
					peer_id, StringName(str(said["channel"])), str(said["text"])
				)
		PhEvents.Ask.SPECTATE:
			var step := PhEvents.read_ask_spectate(ask.reader())

			if bool(step["ok"]):
				_spectate_step(peer_id, int(step["direction"]), bool(step["roam"]))
		PhEvents.Ask.DISGUISE:
			game.queue_disguise(player_key(player_for_peer(peer_id)))
		PhEvents.Ask.REVEAL:
			game.queue_reveal(player_key(player_for_peer(peer_id)))
		PhEvents.Ask.TURN:
			var turned := PhEvents.read_turn(ask.reader())
			if bool(turned["ok"]):
				var _did := game.turn(player_key(player_for_peer(peer_id)), int(turned["how"]))
		PhEvents.Ask.FLASHLIGHT:
			var _switched := game.toggle_flashlight(player_key(player_for_peer(peer_id)))
		PhEvents.Ask.DROP_WEAPON:
			var _thrown := game.weapon_layer.throw_for(player_key(player_for_peer(peer_id)))
		PhEvents.Ask.TAUNT:
			var asked := PhEvents.read_ask_taunt(ask.reader())
			if bool(asked["ok"]):
				var _said := game.taunt(player_key(player_for_peer(peer_id)), asked["taunt_id"])


## Somebody who is out asked to look at somebody else. The server's list, the server's rule.
## A refusal goes back as a notice, because a key that silently does nothing is reported as broken.
func _spectate_step(peer_id: int, direction: int, roam: bool = false) -> void:
	var session_id := player_for_peer(peer_id)

	if session_id == 0 or game.spectate == null:
		return

	var moved: GSResult = game.spectate.toggle_roam(player_key(session_id)) if roam \
		else game.spectate.step(player_key(session_id), direction)

	if not moved.ok:
		notice(peer_id, moved.error.message)


## Everything in the world, to one peer, once its own copy exists.
## Sent on READY, not on connect: the client builds its scene after signon, so earlier JOIN and MAP messages land on a missing node.
func _admit(peer_id: int) -> void:
	if peer_id <= 0:
		return

	if not _player_of_peer.has(peer_id):
		_ready_unseated[peer_id] = true
		return

	_ready_peers[peer_id] = true

	if not net.peers().has(peer_id):
		net.add_peer(peer_id)

	if profile_link != null:
		profile_link.peer_joined(peer_id)

	var session_id := int(_player_of_peer[peer_id])

	_tell(peer_id, PhEvents.Kind.HELLO, PhEvents.write_hello(
		session_id,
		game.tick_rate,
		net.clock.tick,
		game.hide_limit(),
		game.round_limit(),
		game.config.beacon_period,
		game.config.taunt_range,
		game.config.movement_floats(),
		game.config.auto_bunny_hop
	))

	# The map, before anything that stands on it, and what of it is already broken.
	if not _map_messages.is_empty():
		for message: Array in _map_messages:
			_tell(peer_id, message[0], message[1])
		# The map's toys by net id in toy order, which the joiner's own copies are paired with.
		if not _toys_body.is_empty():
			_tell(peer_id, PhEvents.Kind.TOYS, _toys_body)
		weapon_net.send_snapshot(peer_id, game.weapon_layer)
		if game.map != null:
			for index in game.map.broken_indices():
				_tell(peer_id, PhEvents.Kind.BROKEN, PhEvents.write_broken(index, Vector3.ZERO, true))

	for other in _behaviours.keys():
		_tell(peer_id, PhEvents.Kind.JOIN, _join_body(int(other)))

	# Everybody already hiding: a joiner who was not told would see a hunter shooting at a
	# person standing in the open, and could not sweep its own prop's hull either. A hunter
	# joining during the hide is told when the seek starts, like every other hunter.
	if not (game.phase == PhGame.Phase.HIDE and _is_hunter_peer(peer_id)):
		_tell_every_disguise(peer_id)

	_tell(peer_id, PhEvents.Kind.PHASE, PhEvents.write_phase(game.phase))
	_tell(peer_id, PhEvents.Kind.CLOCK, _clock_body())


func _join_body(session_id: int) -> PackedByteArray:
	var behaviour: PhPlayerNet = _behaviours.get(session_id)

	if behaviour == null or behaviour.identity == null or behaviour.player == null:
		return PackedByteArray()

	return PhEvents.write_join(
		session_id,
		behaviour.identity.net_id,
		behaviour.player.display_name,
		game.team_of(behaviour.player.player_id),
		behaviour.player.avatar
	)


## Tells everybody who somebody is now: a late profile, a wardrobe change, an operator's rename. Server only.
## Through JOIN, which a client applies idempotently to a player it has, so no second "changed" message is needed.
## An empty [param display_name] keeps the current one.
func refresh_player(session_id: int, display_name: String, avatar: GSAvatar) -> bool:
	if net == null or not net.is_server or game == null:
		return false

	var player: PhPlayer = game.players.get(player_key(session_id))

	if player == null or not _behaviours.has(session_id):
		return false

	if display_name != "":
		player.display_name = display_name

	player.avatar = avatar
	_broadcast(PhEvents.Kind.JOIN, _join_body(session_id))
	return true


func ask_ready() -> void:
	_ask(PhEvents.Ask.READY, PackedByteArray([0]))


## Says something. The server decides what it means and who hears it.
func ask_say(channel_id: StringName, text: String) -> void:
	if text.strip_edges() == "":
		return

	_ask(PhEvents.Ask.SAY, PhEvents.write_say(channel_id, text))


## Out, and asking to watch somebody else: +1 next, -1 previous, 0 the other camera.
func ask_spectate(direction: int) -> void:
	_ask(PhEvents.Ask.SPECTATE, PhEvents.write_ask_spectate(direction))


## The free-camera key.
func ask_spectate_roam() -> void:
	_ask(PhEvents.Ask.SPECTATE, PhEvents.write_ask_spectate_roam())


## Become what I am looking at. The server looks, from where it has this player's eyes.
func ask_disguise() -> void:
	_ask(PhEvents.Ask.DISGUISE, PackedByteArray([0]))


## Show my face, or put the prop back on.
func ask_reveal() -> void:
	_ask(PhEvents.Ask.REVEAL, PackedByteArray([0]))


## Lock, tilt or straighten my prop: [enum PhGame.Turn].
func ask_turn(how: int) -> void:
	_ask(PhEvents.Ask.TURN, PhEvents.write_turn(how))


## Switch the flashlight. The server owns on/off and answers in the player's replicated state.
func ask_flashlight() -> void:
	_ask(PhEvents.Ask.FLASHLIGHT, PackedByteArray([0]))


## Throw the gun in hand. The server decides whether it may.
func ask_drop_weapon() -> void:
	_ask(PhEvents.Ask.DROP_WEAPON, PackedByteArray([0]))


## Taunt: [param taunt_id] from the list, or empty for any.
func ask_taunt(taunt_id: StringName = &"") -> void:
	_ask(PhEvents.Ask.TAUNT, PhEvents.write_ask_taunt(taunt_id))


## Sends one encoded voice packet to the server. Client side.
func send_voice(payload: PackedByteArray) -> void:
	if link != null and net != null and not net.is_server:
		link.send_voice(1, payload)


func _on_event(message: GSNetMessage) -> void:
	var event := message as PhEvent

	if event == null or game == null or net == null or net.is_server:
		return

	var reader := event.reader()

	if weapon_net.apply(event.kind, reader, game.weapon_layer):
		return

	match event.kind:
		PhEvents.Kind.HELLO:
			_apply_hello(reader)
		PhEvents.Kind.MAP, PhEvents.Kind.MAP_PART:
			_apply_map(reader, event.kind == PhEvents.Kind.MAP_PART)
		PhEvents.Kind.TOYS:
			var told := PhEvents.read_toys(reader)
			if bool(told["ok"]):
				_apply_toys(told)
		PhEvents.Kind.JOIN:
			_apply_join(reader)
		PhEvents.Kind.LEAVE:
			var session_id := PhEvents.read_player(reader)
			_release_entity(session_id)
			game.remove_player(player_key(session_id))
			roster_changed.emit(session_id)
		PhEvents.Kind.TEAM:
			var side := PhEvents.read_team(reader)

			if bool(side["ok"]):
				var id := player_key(int(side["player_id"]))
				game.sides[id] = int(side["team"])

				if game.players.has(id):
					(game.players[id] as PhPlayer).team = int(side["team"])

				roster_changed.emit(int(side["player_id"]))
		PhEvents.Kind.CLOCK:
			_apply_clock(reader)
		PhEvents.Kind.ROUND:
			_apply_round(reader)
		PhEvents.Kind.PHASE:
			var moved := PhEvents.read_phase(reader)

			if bool(moved["ok"]):
				game.phase = int(moved["phase"])
				game.phase_elapsed = 0.0

				phase_received.emit(int(moved["phase"]))
		PhEvents.Kind.DEATH:
			var death := PhEvents.read_death(reader)

			if bool(death["ok"]):
				# The fall goes on the player before anybody hears of the death, so the client
				# that draws it reads the server's pick.
				var fell: PhPlayer = game.players.get(player_key(int(death["player_id"]))) \
					if game != null else null
				if fell != null and death.has("death"):
					fell.death = death["death"]
				death_received.emit(
					int(death["player_id"]), int(death["by"]), death["why"], death["weapon_id"]
				)
		PhEvents.Kind.LAUNCH:
			var launch := PhEvents.read_launch(reader)

			if bool(launch["ok"]) and game.projectiles != null:
				var thrower: PhPlayer = game.players.get(player_key(int(launch["thrower"])))
				var owner := thrower.entity_id if thrower != null else 0
				var _copy: RefCounted = game.projectiles.launch(PhEvents.spawn_from_launch(launch, owner), int(launch["id"]))
		PhEvents.Kind.HIT:
			var hit := PhEvents.read_hit(reader)

			if bool(hit["ok"]):
				hit_received.emit(hit["point"], bool(hit["killed"]), bool(hit["headshot"]))
		PhEvents.Kind.ARMED:
			var armed := PhEvents.read_armed(reader)

			if bool(armed["ok"]):
				# Noted on the player here rather than by whoever listens, so every client
				# draws the gun in a watched player's hand: see `PhPlayer.dealt`.
				var dealt_to: PhPlayer = game.players.get(player_key(int(armed["player_id"]))) \
					if game != null else null
				if dealt_to != null:
					dealt_to.note_dealt(armed["weapon_id"], game.round_number)
				armed_received.emit(int(armed["player_id"]), armed["weapon_id"])
		PhEvents.Kind.CHAT:
			var wire := PhEvents.read_chat(reader)

			if bool(wire["ok"]):
				chat_received.emit(wire)
		PhEvents.Kind.NOTICE:
			var text := PhEvents.read_notice(reader)

			if bool(text["ok"]):
				notice_received.emit(str(text["text"]))
		PhEvents.Kind.SPECTATE:
			var view := PhEvents.read_spectate(reader)

			if bool(view["ok"]) and game.spectate != null:
				game.spectate.apply_view(
					player_key(int(view["viewer"])),
					int(view["mode"]),
					player_key(int(view["target"])) if int(view["target"]) != 0 else &"",
					player_key(int(view["killer"])) if int(view["killer"]) != 0 else &"",
					view["death_at"]
				)
				spectate_received.emit(
					int(view["viewer"]), int(view["mode"]), int(view["target"])
				)
		PhEvents.Kind.DISGUISE:
			var worn := PhEvents.read_disguise(reader)

			if bool(worn["ok"]):
				var id := player_key(int(worn["player_id"]))
				var wearer: PhPlayer = game.players.get(id)
				game.apply_disguise_wire(id, worn["wire"])
				if wearer != null:
					# What the HUD reads to say "press Q to hide again".
					wearer.set_aside = GSPropDisguise.new() if bool(worn["revealed"]) else null
				disguise_received.emit(int(worn["player_id"]), bool(worn["revealed"]))
		PhEvents.Kind.TAUNT:
			var heard := PhEvents.read_taunt(reader)

			if bool(heard["ok"]):
				taunt_received.emit(int(heard["player_id"]), heard["taunt_id"], bool(heard["forced"]))
		PhEvents.Kind.DECOY:
			var cost := PhEvents.read_decoy(reader)

			if bool(cost["ok"]):
				decoy_received.emit(float(cost["amount"]))
		PhEvents.Kind.BROKEN:
			var broke := PhEvents.read_broken(reader)

			if bool(broke["ok"]):
				game.apply_broken(int(broke["index"]), broke["direction"], bool(broke["quiet"]))


## A round began or ended: the number, the clocks and (on a start) every broken piece.
func _apply_round(reader: GSNetReader) -> void:
	var round_info := PhEvents.read_round(reader)

	if not bool(round_info["ok"]):
		return

	game.round_number = int(round_info["round"])

	if bool(round_info["began"]):
		game.phase_elapsed = 0.0
		game.seek_elapsed = 0.0
		# The server put every broken piece back.
		if game.map != null:
			game.map.restore_all()

	round_changed.emit(
		int(round_info["round"]),
		bool(round_info["began"]),
		int(round_info["winner"]),
		str(round_info["why"])
	)


func _apply_hello(reader: GSNetReader) -> void:
	var hello := PhEvents.read_hello(reader)

	if not bool(hello["ok"]):
		return

	local_player_id = int(hello["player_id"])

	# The server's tick rate, applied before anything is derived from it and before `sync_from_server`.
	# The clock converts its error and lead through `tick_rate`; an unread HELLO rate left a browser client
	# at 60 against a server on 128, with every replicated time out by 128/60.
	_adopt_tick_rate(int(hello["tick_rate"]))

	var rtt := float(rtt_source.call()) if rtt_source.is_valid() else 0.0
	net.clock.sync_from_server(int(hello["server_tick"]), maxf(0.0, rtt))

	game.config.hide_seconds = float(hello["hide_seconds"])
	game.config.round_seconds = float(hello["round_seconds"])
	game.config.beacon_period = float(hello["beacon_period"])
	game.config.taunt_range = float(hello["taunt_range"])
	game.adopt_movement(hello["move"], bool(hello["auto_hop"]))

	_claim_local_player()

	hello_received.emit(local_player_id)


## Puts the whole client, the world, every controller and the ENGINE, on the server's rate.
## At 60 against 128 the simulation ran in bursts of two and three ticks per frame and the camera lurched.
## A server never calls this: its rate is `sv_tickrate`.
func _adopt_tick_rate(rate: int) -> void:
	if net == null or net.is_server or game == null or rate <= 0 or rate == game.tick_rate:
		return

	var before := game.tick_rate

	if not game.set_tick_rate(rate):
		return

	net.config.tick_rate = game.tick_rate
	# The LIVE one, which is built from the config back at `setup()` and is therefore not
	# updated by writing the config alone.
	net.clock.tick_rate = game.tick_rate
	# gs-net API 7 has GSNetClock.adopt_tick_rate(), which also raises the engine's step cap to
	# a quarter second of ticks, so a slow-frame client keeps up with the server. A shell built
	# before it gets the same rule here; remove this branch when the oldest shell is API 7.
	if GSAddonApi.build_level("gs_net") >= 7:
		GSNetClock.adopt_tick_rate(game.tick_rate)
	else:
		Engine.max_physics_steps_per_frame = maxi(Engine.max_physics_steps_per_frame, ceili(0.25 * float(game.tick_rate)))
		Engine.physics_ticks_per_second = game.tick_rate

	GSLog.info(CHANNEL, "adopted the server's tick rate", {
		"was": before, "now": game.tick_rate, "engine": Engine.physics_ticks_per_second,
	})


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


## Server: an entity for each of the map's toys, and TOYS naming them.
func _register_toys() -> void:
	if net == null or not net.is_server or game == null:
		return
	_release_toys()
	var ids := PackedInt64Array()
	if game.map != null and game.map.toys != null:
		for toy in game.map.toys.toys:
			var behaviour := _toy_entity(toy, toy, 0)
			if behaviour == null:
				break
			ids.append(behaviour.identity.net_id)
	_toys_body = PhEvents.write_toys(game.map.id() if game.map != null else &"", ids)
	_broadcast(PhEvents.Kind.TOYS, _toys_body)


## A toy's behaviour and identity under [param parent], registered under [param net_id] (0
## allocates: the server); null when the registry refused it. The behaviour before the
## identity, which collects behaviours in its `_ready`.
func _toy_entity(toy: GSPropBody, parent: Node, net_id: int) -> PhToyNet:
	var behaviour := PhToyNet.new()
	behaviour.name = "Net"
	behaviour.toy = toy
	var holder := Node3D.new() if parent != toy else null
	if holder != null:
		holder.name = "Toy%d" % _toy_nets.size()
		parent.add_child(holder)
	var at: Node = holder if holder != null else toy
	at.add_child(behaviour)
	if net.is_server:
		behaviour.pull()
	var identity := GSNetIdentity.new()
	identity.name = "Identity"
	identity.owner_peer_id = 0
	identity.authority = GSNetIdentity.Authority.SERVER
	# Under [PhInterest]: no toy to a hunter while the props hide.
	identity.always_relevant = false
	identity.interest_linger_sec = 0.0
	at.add_child(identity)
	var registered := net.registry.register(identity, net_id, net.clock.tick, net.config)
	if not registered.ok:
		GSLog.warn(CHANNEL, "could not replicate a toy", {"toy": _toy_nets.size(), "error": str(registered.error)})
		at.remove_child(behaviour)
		at.remove_child(identity)
		behaviour.queue_free()
		identity.queue_free()
		if holder != null:
			parent.remove_child(holder)
			holder.queue_free()
		return null
	_toy_nets.append(behaviour)
	return behaviour


## Every toy entity out of the registry and out of the tree at once: a new identity on the same
## toy collects every behaviour under it in its `_ready`, and a freed one found there broke the
## next snapshot. The server's, on a map change or a new set.
func _release_toys() -> void:
	for behaviour: PhToyNet in _toy_nets:
		if not is_instance_valid(behaviour):
			continue
		if behaviour.identity != null and net != null and net.registry.has(behaviour.identity.net_id):
			if net.is_server:
				_unregister(behaviour.identity.net_id)
			else:
				net.registry.unregister(behaviour.identity.net_id)
		var at := behaviour.get_parent()
		for node: Node in [behaviour.identity, behaviour]:
			if node != null and is_instance_valid(node) and node.get_parent() != null:
				node.get_parent().remove_child(node)
				node.queue_free()
		if at != null and at.get_parent() == _toy_holder and _toy_holder != null:
			_toy_holder.remove_child(at)
			at.queue_free()
	_toy_nets.clear()


## Client, on TOYS: a mirror for every id at once, whether this end's toys for that map exist yet or not.
## A client must know every entity a snapshot carries: gs-net stops reading at the first unknown one,
## freezing every player after it. Paired with its toy by index as soon as both are here.
func _apply_toys(told: Dictionary) -> void:
	if net == null or net.is_server:
		return
	_release_toys()
	if _toy_holder == null:
		_toy_holder = Node3D.new()
		_toy_holder.name = "ToyMirrors"
		add_child(_toy_holder)
	_toys_map = told["map_id"]
	for id in (told["ids"] as PackedInt64Array):
		var _mirror := _toy_entity(null, _toy_holder, int(id))
	_pair_pending_toys()


## Client: each mirror handed this end's toy at its index, once this end's toys are for the map
## TOYS named; none while they are not (a map change on the way, or another map).
func _pair_pending_toys() -> void:
	if net == null or net.is_server or game == null:
		return
	var box := game.map.toys if game.map != null and game.map.toys != null and game.map.id() == _toys_map else null
	if box != null and box.count() != _toy_nets.size():
		GSLog.warn(CHANNEL, "the server's map has a different number of toys", {"server": _toy_nets.size(), "here": box.count()})
	for i in range(_toy_nets.size()):
		var behaviour: PhToyNet = _toy_nets[i]
		behaviour.toy = box.toy(i) if box != null else null


## Client: the old map's toys are about to go; the mirrors stay registered, without them.
func _unpair_toys() -> void:
	for behaviour: PhToyNet in _toy_nets:
		if is_instance_valid(behaviour):
			behaviour.toy = null


## How many toys this end replicates (a client: mirrors paired with a toy). For a check.
func toy_count() -> int:
	var n := 0
	for behaviour: PhToyNet in _toy_nets:
		if is_instance_valid(behaviour) and (net.is_server or behaviour.toy != null):
			n += 1
	return n


## The map, which on a client is a document it builds exactly as the server did: whole, or
## from its pieces once all of them are in ([code]ph_map_join.gd[/code]).
func _apply_map(reader: GSNetReader, in_parts: bool) -> void:
	var told := PhEvents.read_map_part(reader) if in_parts else PhEvents.read_map(reader)

	if not bool(told["ok"]) or game == null:
		return

	var doc: Variant = _map_join.part(told) if in_parts else _map_join.whole(told)

	if doc != null and game.build_map(doc).ok:
		map_received.emit(game.map.id())


func _apply_join(reader: GSNetReader) -> void:
	var join := PhEvents.read_join(reader)

	if not bool(join["ok"]):
		return

	var session_id := int(join["player_id"])
	var id := player_key(session_id)
	var player: PhPlayer = game.players.get(id)

	if player == null:
		player = game.add_player(id, str(join["name"]), int(join["team"]))

		if player == null:
			return

		# A client never samples: the client loop hands it commands, and the local player is
		# the only one whose commands exist at all.
		player.sampler = null
		player.samples_input = false

		# This client's own player is owned by this client, and nobody else's is: otherwise `is_owner` is false locally,
		# `registry.predicted()` is empty and the player moves only when a snapshot returns. Keyed by session, not a wire peer id,
		# because JOIN carries none and `is_owner` compares against this registry's local peer. HELLO precedes every JOIN in `_admit`.
		var identity := _build_entity(player, _mirror_owner(session_id))
		var registered := net.registry.register(
			identity, int(join["net_id"]), net.clock.tick, net.config
		)

		if not registered.ok:
			GSLog.warn(CHANNEL, "could not mirror a player", {"error": str(registered.error)})
			return
	else:
		player.display_name = str(join["name"])

	# Both branches: a JOIN for somebody this client already has is the server saying who
	# they are NOW — see [method refresh_player].
	player.avatar = join["avatar"]
	game.sides[id] = int(join["team"])
	player.team = int(join["team"])
	roster_changed.emit(session_id)


## Who owns a mirrored player on this client: this client for its own player, the server's 0 otherwise.
## Never the local peer for anybody else, or this client would predict a person whose keys it never had.
## A local peer of 0 claims nothing: gs-net's `is_owner` is already true of every owner-0 mirror there.
func _mirror_owner(session_id: int) -> int:
	if net == null or net.local_peer_id <= 0:
		return 0

	if local_player_id != 0 and session_id == local_player_id:
		return net.local_peer_id

	return 0


## The local player's mirror, claimed if it arrived before HELLO said whose it was.
## Belt and braces: `_admit` sends HELLO first, but a JOIN ahead of it would leave the player unpredicted all session
## with every check passing, which is the bug [method _apply_join] documents.
func _claim_local_player() -> void:
	var mine: PhPlayerNet = _behaviours.get(local_player_id)

	if mine == null or mine.identity == null or not mine.identity.is_registered():
		return

	var claimed := _mirror_owner(local_player_id)

	if claimed == 0 or mine.identity.owner_peer_id == claimed:
		return

	GSLog.debug(CHANNEL, "claimed the local player after HELLO", {
		"session": local_player_id, "net_id": mine.identity.net_id,
	})
	var _changed := net.registry.change_owner(mine.identity.net_id, claimed)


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
