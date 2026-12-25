extends RefCounted
## Teaches gs-map's GSMapImport this game's map documents (thin glue; the intake, the folder and ZIP walk and the dialog are the addon's).

const PhConfig := preload("ph_config.gd")
const PhMapDoc := preload("ph_map_doc.gd")
const PhCatalogue := preload("ph_catalogue.gd")


## What the refusal says this game takes.
const DROP_TAKES := "a Prop Hunt map (.json of kind prophunt_map, or a .zip or folder of them)"
## `--ph-<key> <value>` is a config option on the command line, never a dropped path.
const DROP_CONFIG_PREFIX := "--ph-"
## The gs-map API level that has GSMapImport (requires.floor.json holds the same number).
const NEEDS_LEVEL := 52


## Teaches [param importer] (a [GSMapImport]) this game's map documents: a .json of kind prophunt_map, a folder or a .zip of
## them. Config options on the command line are no drops, and the paths on this process's command line are handled once,
## deferred. [param solo] says whether dropped maps may join (solo only).
static func wire(catalogue: PhCatalogue, importer: GSMapImport, solo: Callable) -> void:
	var intake := importer.intake
	intake.value_flags.append("--config")
	intake.config_prefixes = PackedStringArray([DROP_CONFIG_PREFIX])
	var config := PhConfig.new()
	intake.option_takes_value = func(_prefix: String, stem: String) -> bool: return GSMapDropIntake.config_takes_value(config, stem)
	intake.add_acceptor(DROP_TAKES, func(path: String, into: String) -> Dictionary:
		return GSMapDocDrop.accept(path, into, PackedStringArray([PhMapDoc.KIND]), intake.search_depth,
			func(doc: Dictionary, text: String, name: String, dest: String) -> Dictionary:
				return _take(catalogue, doc, text, name, dest, bool(solo.call()))))
	(func() -> void: var _taken: Dictionary = intake.take_cmdline()).call_deferred()


## One dropped document: checked as the catalogue checks one, written to [param dest] and joined to the catalogue.
static func _take(catalogue: PhCatalogue, _raw: Variant, text: String, name: String, dest: String, solo: bool) -> Dictionary[String, Variant]:
	if not solo or catalogue == null:
		return {"error": "dropped maps play in solo only"}
	var parsed := PhMapDoc.parse_json(text, name)
	if not parsed.ok:
		return {"error": "%s %s" % [parsed.error.message, parsed.error.detail]}
	var doc: Variant = parsed.value
	var id := str(doc["id"])
	var target := dest.path_join(id + ".json")
	if catalogue.maps.has(StringName(id)) and not _dropped(catalogue).has(StringName(id)) and not FileAccess.file_exists(target):
		return {"error": "%s is already one of this game's maps" % id}
	if GSMapDocDrop.write_doc(dest, id, text) == "":
		return {"error": "cannot write %s" % target}
	add_dropped(catalogue, doc, target)
	return {"added": {"id": id, "name": str(doc.get("name", id)), "title": str(doc.get("name", id)), "path": target}}


## id -> the user://maps file of each map dropped this run, which a later drop may replace (kept on the catalogue's meta).
static func _dropped(catalogue: PhCatalogue) -> Dictionary[StringName, String]:
	if not catalogue.has_meta(&"dropped"):
		var fresh: Dictionary[StringName, String] = {}
		catalogue.set_meta(&"dropped", fresh)
	return catalogue.get_meta(&"dropped")


## A checked map copied to [param path]: listed at once, in place of an earlier drop of the same id.
static func add_dropped(catalogue: PhCatalogue, doc: Variant, path: String) -> void:
	var id := StringName(str(doc["id"]))
	_dropped(catalogue)[id] = path
	catalogue.maps[id] = doc
	catalogue.refused.erase(path.get_file())
	catalogue._rebuild_order()


## One line about a dropped map, in the chat (GSMapImport), else the console.
static func say(line: String, chat: Object) -> void:
	if chat != null:
		chat.notice(line)
	else:
		GSLog.info("ph_map_import", line)


## Installs gs-map's GSMapImport on [param owner] (the client): a drop on the window or the executable, `--map-path=`, and an
## "Import a map" row in the settings [param menu]. Solo only; no converted (BSP) maps in this game.
static func build(owner: Node, game: Object, chat: Object, menu: Object) -> GSMapImport:
	if GSAddonApi.build_level("gs_map") < NEEDS_LEVEL:
		GSLog.warn("ph_map_import", "dropped maps are off: this build's gs-map is older than API %d" % NEEDS_LEVEL)
		return null
	var importer := GSMapImport.install(owner, false)
	wire(game.catalogue, importer, func() -> bool: return game.authoritative)
	importer.said.connect(func(line: String) -> void: say(line, chat))
	if menu != null:
		var _row := GSMapImport.add_menu_row(menu, importer)
	return importer
