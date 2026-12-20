extends GSGameWorkbenchSuite

## mg-prop-hunt: the workbench over the config binder, one edit per profile set, the export and its cfg round trip.
## Run: godot --headless --path . res://examples/headless_workbench.tscn

const PhConfig := preload("../game/ph_config.gd")


func _make_config() -> GSConfig:
	return PhConfig.new()


func _make_binder(config: GSConfig) -> GSGameConfigBinder:
	return PhConfig.make_binder(config)


## One map with a hunter and a prop start, so the F9 section moves one.
func _make_spawn_model() -> GSGameMapEditSpawns:
	var doc := {"spawns": {"hunters": [{"at": [0.0, 0.0, 0.0], "yaw": 0.0}], "props": [{"at": [4.0, 0.0, 2.0], "yaw": 90.0}]}}
	return GSGameMapEditSpawns.make("prop-hunt", func() -> String: return "box", func(_map_id: String) -> Array: return GSGameMapEditSpawns.doc_points(doc, PackedStringArray(["hunters", "props"])))
