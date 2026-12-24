extends GSGameRealMatch

## Prop-Hunt's real-match capture on gs-game's shared GSGameRealMatch (docs/real-match.md there): the shipped client offline with bots, one stretch of play.
## The game has no map picker, so it plays the map it boots into.


## A hunter stands blindfolded (a black screen) while the props hide: the clip waits for the blindfold to come off.
func _ready_to_film() -> bool:
	if not super._ready_to_film():
		return false
	var hud: Object = client.get("hud")
	return hud == null or not hud.has_method(&"is_blindfolded") or not bool(hud.is_blindfolded())


## No map picker: --maps changes map through the server's own map change.
func _change_map(map_id: String, mode: String) -> GSResult:
	if map_id == "boot":
		return await super._change_map(map_id, mode)
	return (client.get("game") as Object).call("change_map_now", StringName(map_id))
