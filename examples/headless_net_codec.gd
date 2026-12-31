extends "headless_net_base.gd"
## The wire codec checks of the headless net suite; headless_net.gd extends this.


## What GDScript still encodes, against its decoder: a command, a map document, a disguise and the event envelope.
func _test_the_codec() -> void:
	_section("every event decodes to what was encoded")

	_test_the_command_codec()

	var doc := PhCatalogue.practice()
	var decoded := PhMapDoc.decode(PhMapDoc.encode(doc))
	_check(decoded.ok and PhMapDoc.digest(decoded.value) == PhMapDoc.digest(doc), "a map document decodes whole")

	var worn := GSPropDisguise.new()
	worn.prop_id = &"furniture_chair"
	worn.size = Vector3(0.9, 1.8, 0.95)
	worn.yaw = 135.0
	worn.pitch = 15.0
	worn.locked = true
	var back := GSPropDisguise.from_wire(worn.to_wire())
	_check(back != null and back.prop_id == worn.prop_id and back.locked
		and absf(back.yaw - 135.0) < 0.5 and absf(back.pitch - 15.0) < 0.5,
		"a disguise's wire carries the prop, how it is turned and the lock", str(worn.to_wire()))

	_test_the_codec_rest()


## The command's wire form: the aim bit rides after the slot, alone and in a batch with commands that do not carry it.
func _test_the_command_codec() -> void:
	var sent_commands: Array = []
	for i in range(3):
		var sent := PhNetCommand.new()
		sent.tick = 40 + i
		sent.delta = 1.0 / 64.0
		sent.slot = 2 + i
		sent.aim = i != 1
		sent.move.yaw = 10.0 * float(i)
		sent.move.move = Vector2(0.0, 1.0)
		sent.move.set_button(PhNetCommand.BUTTON_FIRE, i == 2)
		sent_commands.append(sent)
	var writer := GSNetWriter.new()
	GSNetInput.write_batch(writer, sent_commands)
	var got := GSNetInput.read_batch(writer.to_reader(), func() -> GSNetInput: return PhNetCommand.new())
	var round_trip := got.size() == 3
	for i in range(mini(got.size(), 3)):
		var back_cmd := got[i] as PhNetCommand
		round_trip = round_trip and back_cmd != null and back_cmd.aim == (i != 1) and back_cmd.slot == 2 + i \
			and back_cmd.move.is_pressed(PhNetCommand.BUTTON_FIRE) == (i == 2) and absf(back_cmd.move.yaw - 10.0 * float(i)) < 1.0
	_check(round_trip, "a batch of commands keeps each one's aim bit, slot and buttons", "%d back" % got.size())
	var plain := PhNetCommand.new()
	var bits_plain := GSNetWriter.new()
	plain._write(bits_plain)
	plain.aim = true
	var bits_aim := GSNetWriter.new()
	plain._write(bits_aim)
	_check(bits_plain.to_bytes().size() == bits_aim.to_bytes().size() and plain._equals(plain) and not plain._equals(PhNetCommand.new()),
		"the bit costs no byte, and a command with it is not equal to one without", "%d bytes" % bits_aim.to_bytes().size())


## The size limit and the kind fields. The events' own bodies are gs-sim's; the live link checks carry them.
func _test_the_codec_rest() -> void:
	# The largest MAP a reader accepts must survive the event's own body cap, or it is read back as no bytes, silently.
	var biggest := PackedByteArray()
	biggest.resize(PhEvents.MAP_BYTES)
	var body := GSNetWriter.new()
	body.write_bytes(biggest)
	var outgoing := PhEvent.new(PhEvents.Kind.MAP, body.to_bytes())
	var wire := GSNetWriter.new()
	outgoing._write(wire)
	var incoming := PhEvent.new()
	incoming._read(GSNetReader.new(wire.to_bytes()))
	var carried := GSNetReader.new(incoming.body).read_bytes(PhEvents.MAP_BYTES).size()
	_check(carried == PhEvents.MAP_BYTES, "a MAP as large as a reader accepts fits in an event",
		"%d of %d bytes" % [carried, PhEvents.MAP_BYTES])

	# A kind goes out in a fixed field the writer masks without a word, so one past it aliases a smaller kind.
	_check(PhEvent.fits(), "every event kind fits the event's kind field",
		"%d kinds in %d bits" % [PhEvents.Kind.size(), PhEvent.KIND_BITS])
	_check(PhRequest.fits(), "every request kind fits the request's kind field",
		"%d kinds in %d bits" % [PhEvents.Ask.size(), PhRequest.KIND_BITS])
	_check(PhEvents.chat_kinds_fit(), "every chat kind fits the chat line's kind field",
		"%d kinds in %d bits" % [GSChatMessage.KIND_NAMES.size(), PhEvents.CHAT_KIND_BITS])

	_finished()
