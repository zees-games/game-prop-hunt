extends GSGameCheckSuite

## PhConfig through GSGameConfigBinder: fields, cvars, strict refusal, the diff, a shipped yml, the workbench round trip and HELLO.
## Run: godot --headless --path . res://examples/headless_config.tscn

const PhConfig := preload("../game/ph_config.gd")
const PhAvatars := preload("../game/ph_avatars.gd")
const PhFigure := preload("../game/ph_figure.gd")
const PhGame := preload("../game/ph_game.gd")
const PhEvents := preload("../game/net/ph_events.gd")
const PhKillcam := preload("../game/ph_killcam.gd")
const _SUBJECT := preload("res://examples/killcam_subject.gd")
## One directory per suite process (the probe child is handed its parent's): user:// is shared by
## every copy of this project on a box, and two suites at once wrote and deleted each other's cfg files.
const ROOT_ARG := "--cfgroot="
var ROOT := _root()
const GAME := "mg-prop-hunt"
const CHECKS := 53
const SECTIONS := 7

var _entered := 0
var _finished := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.FATAL)
	_run.call_deferred()


func _root() -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with(ROOT_ARG):
			return a.substr(ROOT_ARG.length())
	return "user://ph_cfgtest_%d" % OS.get_process_id()


## A build without its own copy of zee's guns (the published pack) draws them from the zee pack's newest mount that holds them.
func _art_root() -> void:
	var paths := preload("../game/ph_paths.gd")
	var pck := ROOT.path_join("zee.pck")
	DirAccess.make_dir_recursive_absolute(ROOT)
	var packer := PCKPacker.new()
	packer.pck_start(pck)
	# What ResourceLoader.exists looks for beside an imported model; 0.1.90 is a mount without the guns.
	for version: String in ["0.1.9", "0.1.78"]:
		packer.add_file_from_buffer("res://zee_mounts/%s/%s.import" % [version, paths.ZEE_PROBE], "[remap]\n".to_utf8_buffer())
	packer.add_file_from_buffer("res://zee_mounts/0.1.90/pack.json", "{}".to_utf8_buffer())
	packer.flush()
	ProjectSettings.load_resource_pack(pck, false)
	var found: String = paths.art_root_in("res://nowhere", "res://zee_mounts")
	_check(found == "res://zee_mounts/0.1.78", "a pack without zee's guns takes them from the newest mount that has them (%s)" % found)
	_check(paths.art_root_in("res://nowhere", "res://no_mounts") == "res://nowhere", "with no such mount the root stays the game's own")
	DirAccess.remove_absolute(pck)
	var early: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://web_early_groups.json"))
	var pool: Array[StringName] = PhConfig.new().hunter_weapon_ids()
	var want := pool.map(func(id: StringName) -> String: return "zee-" + String(id))
	var held: Array = early["zee_weapons"] if early is Dictionary else []
	want.sort()
	held.sort()
	_check(held == want, "web_early_groups.json names the guns of every weapon this game hands out, no more: %s" % str(want))


## Every site skin (all eighteen) becomes a document the server accepts and is drawn by its own atlas; anything else is refused.
func _every_site_skin_is_worn() -> void:
	var wrong := PackedStringArray()
	for letter in "abcdefghijklmnopqr":
		var site := GSAvatar.make(&"builtin")
		site.set_part(&"top", StringName("top.skin-" + letter))
		var ours := PhAvatars.from_site(site)
		var index := PhAvatars.skin_index(ours)
		if index < 0 or not PhAvatars.schema().validate(ours).ok or GSHumanoidLook.from_letter(PhAvatars.skin_atlases[index]) == null \
				or not PhAvatars.skin_atlases[index].ends_with("texture-%s.png" % letter):
			wrong.append(letter)
	var unknown := GSAvatar.make(&"builtin")
	unknown.set_part(&"top", &"top.skin-z")
	var stock := PhAvatars.skin_atlases.slice(0, PhAvatars.STOCK_COUNT)
	_check(wrong.is_empty() and PhAvatars.from_site(unknown) == null
		and stock == PackedStringArray(PhFigure.ATLASES), "every site skin a member can own is worn as itself", ", ".join(wrong))


func _run() -> void:
	if OS.get_cmdline_user_args().has("--probe"):
		_probe()
		return
	print("mg-prop-hunt: config binder")
	_entered += 1
	var config := PhConfig.new()
	var binder := PhConfig.make_binder(config)
	binder.strict = true
	_art_root()
	_check(binder.load_layers().ok, "defaults load")
	_every_site_skin_is_worn()
	_check(binder.diff().is_empty(), "no diff at the code defaults")
	var keys := PackedStringArray()
	for e: Dictionary in binder.schema():
		keys.append(e["key"])
	for k in ["hide_seconds", "round_seconds", "players_per_hunter", "decoy_penalty", "reveal_cooldown", "taunt_cooldown",
			"friendly_fire", "min_players_to_start", "accelerate", "friction", "gravity", "map_rotation_file", "hunter_weapons"]:
		_check(keys.has(k), "%s is exposed" % k)

	var console := GSConsole.new()
	add_child(console)
	binder.bind_cvars(console.cvar, GSConVar.FLAG_ARCHIVE, console.has_name)
	console.set_cvar("ph_rounds_per_map", "7")
	var fall := _fall_rules(console)
	console.set_cvar("sv_falldamage", "0")
	_check(not fall.enabled and fall.damage_for(60.0) == 0.0, "the cvar turns it off")
	_check(config.rounds_per_map == 7 and binder.source_of("rounds_per_map") == "cvar", "a cvar writes the field")
	_check(binder.diff_yaml().contains("rounds_per_map: 7"), "the diff names the edit")
	var schema_path := ROOT + "_config_schema.json"
	_check(binder.write_schema(schema_path).ok and FileAccess.file_exists(schema_path), "write_schema writes the schema")
	DirAccess.remove_absolute(schema_path)

	_finished += 1

	_entered += 5
	_strict_refuses_an_unknown_key()
	_finished += 1
	_layers()
	_finished += 1
	_templates(binder)
	_finished += 1
	_killcam_icon()
	_finished += 1

	var wb := GSGameWorkbench.new()
	wb.panel_mode = 1
	wb.config = {"enabled": false}
	for set: GSProfileSet in binder.profile_sets():
		wb.add_set(set, set.rel_path)
	add_child(wb)
	_check(wb.start().ok, "the workbench starts")
	binder.attach(wb.api.runtime)
	var listed := PackedStringArray()
	for kind: String in wb.api.kinds():
		var got: GSResult = wb.api.handle(GSGameWorkbench.LOCAL_ACTOR, {"op": "get", "kind": kind, "id": binder.profile_id})
		if got.ok:
			listed.append_array(PackedStringArray((got.value as Dictionary).get("values", {}).keys()))
	var missing := PackedStringArray()
	for k in keys:
		if not listed.has(k):
			missing.append(k)
	_check(missing.is_empty() and binder.profile_sets().size() == 4, "the workbench lists all %d keys over %d files" % [keys.size(), binder.profile_sets().size()], ",".join(missing))
	var res: GSResult = wb.api.handle(GSGameWorkbench.LOCAL_ACTOR, {"op": "set", "kind": "config_round", "id": binder.profile_id, "key": "hide_seconds", "value": 90.0})
	_check(res.ok and config.hide_seconds == 90.0, "a workbench edit reaches the live config")
	var files: Dictionary = wb.exporter.call("collect")
	var text: String = files.get("cfg/game/mg-prop-hunt/config_round/game.yml", "")
	_check(text.contains("hide_seconds: 90"), "the export holds the edit in the cfg layout")

	_hello_carries_movement(config)

	wb.free()
	console.free()
	_finished += 1
	_space_query_audit()
	_report_sections(_entered, _finished, SECTIONS, CHECKS)


func _hello_carries_movement(config: PhConfig) -> void:
	var move := config.movement_floats()
	var hello := PhEvents.read_hello(GSNetReader.new(PhEvents.write_hello(3, 64, 10, 30.0, 300.0, 2.0, 60.0, move, true)))
	_check(bool(hello["ok"]) and hello["move"] == move and bool(hello["auto_hop"]), "the HELLO carries the movement numbers")


## Every function in game/ that asks the physics space a question, by grep. On a physics thread a
## query only works inside the step; a new caller fails here until listed in gs-physics docs/threading.md.
const QUERY_FUNCS := {
	"game/ph_game.gd": ["_look", "_make_room"],
	"game/ph_game_report.gd": ["clear_between"],
	"game/ph_bots_survey.gd": ["_los", "_los_prepare"],  # the bots' sight ray: the space bound once, rays from _step
	"game/ph_bots_seek.gd": ["_sense_hunters"],  # binds the native seek batch's ray to the space, from _step via _drive_bots
	"game/ph_stand_ins.gd": ["watches"],  # binds the native watch ray to the space, from the bots' tick
	"game/ph_client.gd": ["_process"],
	"game/ph_touch.gd": ["_crosshair", "crosshair_kind"],  # the auto-fire crosshair, from the overlay's _process
}
const QUERY_NEEDLES: Array[String] = ["direct_space_state", "space.intersect_", "space.cast_motion(", "space.get_rest_info("]


func _audit_files(dir: String, out: Array[String]) -> void:
	for f in DirAccess.get_files_at(dir):
		if f.ends_with(".gd"):
			out.append(dir.path_join(f))
	for d in DirAccess.get_directories_at(dir):
		_audit_files(dir.path_join(d), out)


func _space_query_audit() -> void:
	_entered += 1
	print("space-query audit")
	var files: Array[String] = []
	_audit_files("res://game", files)
	var found := {}
	for path in files:
		for chunk in FileAccess.get_file_as_string(path).replace("\nstatic func ", "\nfunc ").split("\nfunc "):
			var hit := false
			for n in QUERY_NEEDLES:
				hit = hit or chunk.contains(n)
			if hit:
				var rel := path.trim_prefix("res://")
				var name := chunk.get_slice("(", 0).replace("static ", "").strip_edges()
				if not found.has(rel):
					found[rel] = []
				(found[rel] as Array).append(name)
	for rel in found:
		(found[rel] as Array).sort()
	var want := {}
	for rel in QUERY_FUNCS:
		var names: Array = (QUERY_FUNCS[rel] as Array).duplicate()
		names.sort()
		want[rel] = names
	_check(files.size() > 10, "the audit found the game's scripts")
	_check(found == want, "the functions that query the space are exactly the documented ones", str(found))
	var game_text := FileAccess.get_file_as_string("res://game/ph_game.gd")
	_check(game_text.contains("func _physics_process("), "the world steps in _physics_process")
	_check(not game_text.contains("call_deferred(&\"_look\"") and not game_text.contains("call_deferred(&\"_make_room\""), "no query function of the world is deferred")
	_finished += 1


func _strict_refuses_an_unknown_key() -> void:
	var bad := FileAccess.open(ROOT + "_config_bad.json", FileAccess.WRITE)
	bad.store_string('{"no_such_field": 1}')
	bad.close()
	var strict := PhConfig.make_binder(PhConfig.new(), ROOT + "_config_bad.json")
	strict.strict = true
	_check(not strict.load_layers().ok, "strict: an unknown key is refused")
	DirAccess.remove_absolute(ROOT + "_config_bad.json")


## Fall damage as this game binds it: on by default, a hard landing hurts, only a very high speed kills.
func _fall_rules(console: GSConsole) -> GSFallDamageRules:
	var fall := PhGame.make_fall_rules()
	var _made := fall.bind_cvars(console.cvar, GSConVar.FLAG_NOTIFY)
	_check(console.get_int("sv_falldamage") == 1 and fall.enabled, "fall damage is on in this game")
	_check(fall.damage_for(20.0) > 0.0 and fall.damage_for(5.0) == 0.0, "a hard landing hurts, a small one does not")
	_check(console.get_int("sv_falldamage_lethal") == 40 and fall.damage_for(45.0) > 1000.0, "only a very high speed kills outright")
	return fall


## Child process: loads the layers strictly over the test root and prints what the live config holds.
func _probe() -> void:
	var config := PhConfig.new()
	var binder := PhConfig.make_binder(config)
	binder.strict = true
	binder.roots = PackedStringArray([ProjectSettings.globalize_path(ROOT)])
	var loaded := binder.load_layers()
	var console := GSConsole.new()
	add_child(console)
	binder.bind_cvars(console.cvar, GSConVar.FLAG_ARCHIVE, console.has_name)
	print("PROBE ok=%s round=%s round_src=%s cooldown=%s cooldown_src=%s cvar=%s speed=%s speed_src=%s penalty=%s penalty_src=%s" % [
		loaded.ok, config.round_seconds, binder.source_of("round_seconds"), config.reveal_cooldown, binder.source_of("reveal_cooldown"),
		console.find_cvar("ph_reveal_cooldown").get_string(), config.run_speed, binder.source_of("run_speed"),
		config.decoy_penalty, binder.source_of("decoy_penalty")])
	get_tree().quit(0)


func _write(rel: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(ROOT.path_join(rel).get_base_dir())
	var f := FileAccess.open(ROOT.path_join(rel), FileAccess.WRITE)
	f.store_string(text)
	f.close()


func _child() -> String:
	var out: Array = []
	OS.execute(OS.get_executable_path(), ["--headless", "--path", ProjectSettings.globalize_path("res://"),
		"res://examples/headless_config.tscn", "--", "--probe", ROOT_ARG + ROOT, "--ph-run-speed=7.5", "--ph-decoy-penalty=0.9"], out, true)
	return "".join(PackedStringArray(out))


## A value set in a cfg file, the environment and argv each reaches the live config, and later layers win.
func _layers() -> void:
	_write("game/%s/config_round/game.yml" % GAME, "round_seconds: 222.0\n")
	_write("game/%s/config_props/game.yml" % GAME, "reveal_cooldown: 4.5\n")
	OS.set_environment("PH_REVEAL_COOLDOWN", "3.25")
	var text := _child()
	_check(text.contains("PROBE ok=true"), "the layers load strictly in a fresh process", text.right(300))
	_check(text.contains("round=222") and text.contains("round_src=yml"), "a cfg file reaches the live config")
	_check(text.contains("cooldown=3.25") and text.contains("cooldown_src=env") and text.contains("cvar=3.25"), "the environment beats a second file and reaches the cvar")
	_check(text.contains("speed=7.5") and text.contains("speed_src=argv"), "argv alone reaches the config")
	_check(text.contains("penalty=0.9") and text.contains("penalty_src=argv"), "a second argv flag reaches it too")
	OS.unset_environment("PH_REVEAL_COOLDOWN")
	_write("game/%s/config_round/game.yml" % GAME, "reveal_cooldown: 4.5\n")
	_check(_child().contains("PROBE ok=false"), "strict: a key in the wrong file is refused")
	var removed := GSPaths.remove_tree(ProjectSettings.globalize_path(ROOT))
	_check(removed.ok and not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(ROOT)), "the per-process cfg fixture directory is removed", ROOT if removed.ok else str(removed.error))


## The shipped cfg files hold every key, in step with PhConfig, and change nothing as they are.
func _templates(binder: GSGameConfigBinder) -> void:
	var files := binder.template_files()
	_check(files.size() == 4, "four shipped cfg files", str(files.size()))
	var stale := PackedStringArray()
	for path: String in files:
		if not FileAccess.file_exists("res://" + path) or FileAccess.get_file_as_string("res://" + path) != files[path]:
			stale.append(path)
	_check(stale.is_empty(), "the shipped files match the config (run addons/gs_game/qa/gs_game_cfg_templates.gd)", ",".join(stale))


## The killcam banner's weapon icon: DEATH carries the id, the moment keeps it, the banner draws it.
func _killcam_icon() -> void:
	var fatal := PhEvents.read_death(GSNetReader.new(PhEvents.write_death(5, 6, PhGame.DIED_SHOT, null, &"pistol")))
	_check(bool(fatal["ok"]) and fatal.get("weapon_id", &"") == &"pistol", "a DEATH carries the weapon id")
	var kc := PhKillcam.new()
	add_child(kc)
	kc.note_moment(&"a", "found", "Bo", &"pistol")
	var moment := kc.buffer.last_event(&"moment")
	_check(moment["data"].get("weapon_id", "") == "pistol", "the moment keeps the weapon id")
	var provider: Callable = kc.killcam.icon_provider
	_check(provider.call("pistol") != null and provider.call("") == null and provider.call("no_such_weapon") == null, "the icon provider gives a picture for a known weapon and none for \"\" or an unknown one")
	var seen: Array[String] = []
	kc.killcam.icon_provider = func(id: String) -> Texture2D:
		seen.append(id)
		return provider.call(id)
	var subject := Node.new()
	subject.set_script(_SUBJECT)
	kc.now_fn = func() -> float: return 10.0
	kc.player_for_fn = func(_key: StringName) -> Node: return subject
	kc.buffer.clear()
	kc.buffer.push_frame(5.0, {})
	kc.note_moment(&"a", "found", "Bo", &"pistol")
	_check(kc.round_ended() and kc.killcam.banner != null, "round_ended starts the killcam from the noted moment")
	_check(seen == ["pistol"] and kc.killcam.banner.icon_rect.visible and kc.killcam.banner.icon_rect.texture != null, "round_ended hands the moment's weapon id to the banner, which shows its picture", str(seen))
	subject.free()
	_check(kc.camera_mode_fn.call() == GSKillViewRules.Camera.EYE, "the killcam camera is the eye until the server says")
	var pov := preload("../game/ph_kill_pov.gd")
	_check(pov.weapon_name(pov.hash_of(&"pistol")) != "" and pov.weapon_name(0.0) == "" and pov.aux_of(null) == [0.0], "the killer's screen names a recorded weapon and nothing for an empty hand")
	var framing := GSKillcamFraming.new(null, 1)
	var eye := Transform3D(Basis.IDENTITY, Vector3(0, 1.6, 0))
	var placed: Dictionary = framing.place(GSKillViewRules.Camera.BEHIND, eye, 75.0, Vector3(0, 1.2, -20))
	_check((placed["transform"] as Transform3D).origin.z > 1.0, "the behind camera sits behind the killer's eye")
	kc.free()
