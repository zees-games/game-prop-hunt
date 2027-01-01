extends CanvasLayer

## The phone's controls: gs-mobile's stick, drag-look and buttons over the HUD, driving the client's own [GSFpsTouchSampler].
## The buttons are the side's ([method touch_layout], shown by [method show_for]; the sets: docs/comment-notes.md). Auto-fire
## is the server's (`sv_autofire`, off here); the crosshair is gs-sim's (`GSSimPhTouch`): only a living prop's
## hull within 60 m and in sight is an enemy. A subclass's own [code]_crosshair() -> int[/code] answers in its place.

# No CHANNEL: buttons that emit signals; what they cause is logged where it happens.

signal pressed(id: StringName)
signal released(id: StringName)

var controls: GSMobileControls = null
## The GSGameClient that fits the buttons each time the set changes.
var client: Object = null
## The PhClient: its player, game and camera, read by the crosshair and the live test.
var owner_client: Node = null
var _hunter: bool = false
var _loadout: bool = false

## gs-ui's buttons inside the overlay.
var buttons: GSTouchButtons:
	get:
		return controls.buttons if controls != null else null


## Whether this device wants them.
static func wanted() -> bool:
	return GSPlatform.has_touch()


## gs-game's fps preset, cut to what the side uses. A hunter keeps fire and reload and adds aim (and gear on a host with a loadout menu); a prop swaps fire for swap, lock and taunt. Jump keeps its home for both.
static func touch_layout(hunter: bool, loadout: bool = false) -> GSGameTouchLayout:
	var cut := {&"alt": null, &"crouch": null, &"use": null, &"next": null, &"prev": null, &"board": null, &"chat": null}
	if hunter:
		cut[&"aim"] = {"slot": &"secondary", "label": "AIM"}
		if loadout:
			cut[&"loadout"] = {"slot": &"inner", "label": "GEAR"}
	else:
		cut[&"fire"] = null
		cut[&"reload"] = null
		cut[&"disguise"] = {"slot": &"primary", "label": "SWAP"}
		cut[&"lock"] = {"slot": &"secondary", "label": "LOCK"}
		cut[&"taunt"] = {"slot": &"inner", "label": "TAUNT"}
	var res := GSGameTouchLayout.build(GSGameTouchLayout.FPS, cut)
	if not res.ok:
		push_error("mg-prop-hunt touch layout refused: %s" % str(res.error))
		return GSGameTouchLayout.custom()
	return res.value


## The set as gs-mobile rows: [method touch_layout]'s, with jump held on the sampler's jump bit.
static func rows(hunter: bool, loadout: bool = false) -> Array[Dictionary]:
	var out := touch_layout(hunter, loadout).buttons()
	for row in out:
		if row["id"] == &"jump":
			row["hold"] = GSFpsCommand.BUTTON_JUMP
	return out


func _init() -> void:
	name = "Touch"
	layer = 6


## Wires the overlay into [param host] on [param sampler]: its buttons go to [param on_button] (id, down).
func attach(host: Node, platform: Object, sampler: GSFpsSampler, rules: GSMobileRules, on_button: Callable) -> void:
	client = platform
	owner_client = host
	build(sampler, rules)
	pressed.connect(on_button.bind(true))
	released.connect(on_button.bind(false))
	host.add_child(self)


## Builds the overlay on [param sampler], following [param rules] (the server's; null keeps gs-mobile's defaults).
func build(sampler: GSFpsSampler, rules: GSMobileRules = null) -> void:
	controls = GSMobileControls.new()
	controls.name = "TouchControls"
	controls.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if rules != null:
		controls.rules = rules
	if owner_client != null:
		controls.ignore_fn = func(at: Vector2) -> bool: return bool(owner_client.call(&"touch_ignores", at))  # hot-script: hook callback for events, setup or a script override, not on a traced tick path. Per-tick work here: WRITE IT IN RUST.
		controls.live_fn = Callable(owner_client, &"touch_live")
	controls.button_pressed.connect(func(id: StringName) -> void: pressed.emit(id))
	controls.button_released.connect(func(id: StringName) -> void: released.emit(id))
	controls.setup(sampler, rows(_hunter, _loadout))
	add_child(controls)
	_fit()


## Another sampler (offline play keeps one on the player): the overlay drives it from now on.
## A thumb on FIRE sets the client's `_firing`; auto-fire (`sv_autofire`, off by default) is read through [method is_held].
func bind_sampler(sampler: GSFpsSampler) -> void:
	if controls != null and sampler is GSFpsTouchSampler and sampler != controls.sampler:
		controls.setup(sampler, rows(_hunter, _loadout))
		_fit()


## True over the Menu button, which the overlay leaves to the button.
static func over_menu_button(settings: Object, at: Vector2) -> bool:
	var button: Control = settings.menu.menu_button if settings != null and settings.menu != null else null
	return button != null and button.is_visible_in_tree() and button.get_global_rect().has_point(at)


## A declared button held by a thumb, or Fire held by auto-fire.
func is_held(id: StringName) -> bool:
	return controls != null and controls.is_held(id)


## True when the overlay is up and forwards [param event] itself, or [param event] is the mouse Godot emulates from a
## touch, which would turn the view and fire a second time.
func takes(event: InputEvent) -> bool:
	if controls == null or not controls.touch:
		return false
	return controls.takes(event) or (event is InputEventMouse and event.device == InputEvent.DEVICE_ID_EMULATION)


func active() -> bool:
	return controls != null and controls.touch


## Called every frame by the client: the overlay is down while a menu, a line of chat, the console or the cover has the screen.
## A bool [param hunter] also swaps the button set to that side ([method show_for]).
func sync(busy: bool, hunter: Variant = null) -> void:
	if hunter is bool:
		show_for(hunter)
	if controls != null:
		controls.paused = busy


func describe() -> Dictionary:
	return controls.describe() if controls != null else {"built": false}


## Adds the button that opens the loadout menu, on a host that has one.
func offer_loadout(on: bool) -> void:
	if on != _loadout:
		_loadout = on
		_apply()


## Swaps the set when the side changes; a held button is let go, so nothing stays down under another label.
func show_for(hunter: bool) -> void:
	if controls != null and hunter != _hunter:
		_hunter = hunter
		_apply()


func _apply() -> void:
	if controls != null:
		controls.setup(controls.sampler, rows(_hunter, _loadout))
		_fit()


func _fit() -> void:
	if client != null and client.has_method(&"fit_touch_buttons") and controls.buttons != null:
		client.call(&"fit_touch_buttons", controls.buttons, rows(_hunter, _loadout))
