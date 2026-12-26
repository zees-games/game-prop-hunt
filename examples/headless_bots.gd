extends GSGameCheckSuite

const PhConfig := preload("../game/ph_config.gd")
const PhGame := preload("../game/ph_game.gd")
const PhPlayer := preload("../game/ph_player.gd")
const PhBots := preload("../game/ph_bots.gd")

## Stand-ins play whole rounds against each other on the real maps, and the suite holds how they hide and hunt to bands (props disguised and apart, still unless shot, 35-55% props at medium, a reachable hiding place). Rounds, not a unit test: stand-in props once stood as sinks in a hallway and the hunter found nobody. Ninety-six rounds by default and more for [constant MAP_ROUNDS_OF]'s maps, about 15 minutes.
## `-- --shard <id>` plays one map's twelve rounds of the rotation and prints each as a `ROUND_JSON` line, holding only what is true of any round (disguised, board, reachable); `-- --merge LOG...` reads those lines from the shards' logs and holds the bands over all of them, so a
## sharded run (`game.sh test headless_bots`, up to four shards at once) reports what the one 96-round run reports. `-- --rounds N`, `--first N`, `--map <id>`, `--difficulty <preset>`, `PH_BOTS_TRACE=1`, `PH_ROUND_SECONDS`, `PH_HIDE_SECONDS`; without `maps/` linked it plays the practice house.

const MAPS := ["ph_school", "ph_house", "ph_office", "ph_woods", "ph_office221", "ph_apartment", "ph_hotel", "ph_abandoned_church"]

const TICK_RATE := 32
const TICK := 1.0 / float(TICK_RATE)
const BOTS := 8

const SECTIONS := 4

## A round's result as JSON can carry it: no infinity (a prop that never got a disguise reads 1e9).
static func _wire(result: Dictionary) -> Dictionary:
	var out := result.duplicate()
	for key: String in out:
		if out[key] is float and is_inf(out[key]):
			out[key] = 1e9
	return out


## The rounds the shards printed (`ROUND_JSON` lines in each log), in the order the one run plays them.
static func _load_rounds(paths: PackedStringArray) -> Array[Dictionary]:
	var rounds: Array[Dictionary] = []
	for path in paths:
		var f := FileAccess.open(path, FileAccess.READ)
		if f == null:
			print("  cannot read %s" % path)
			continue
		for line in f.get_as_text().split("\n"):
			if line.begins_with("ROUND_JSON "):
				var parsed: Variant = JSON.parse_string(line.substr(11))
				if parsed is Dictionary:
					rounds.append(parsed)
	rounds.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["round"]) < int(b["round"]))
	return rounds


## Where a prop is looked at again, seconds into the seek (after the moves before a forced taunt
## and the restless ones), and how long the hunters' coverage of the best places is counted.
const LATE_LOOK := 100.0
const COVER_WITHIN := 30.0
## The best places (by the annotator's score, among those a prop may hide beside) a hunter should
## pass within this many metres of, and how many of them there are.
const COVER_NEAR := 8.0
const COVER_TOP := 16
## Watchers a prop's exposure is measured from, apart from the bots' own (seeded, fixed).
const WATCHERS := 64
## Bands for the annotated map, set from a run with `--nav 0` (the first way) and one without.
const NEXT_TO_MIN := 0.9
const AMONG_MIN := 0.7
const TUCKED_MIN := 0.26
## Props end seen by at most this share of what a floor point picked blind is seen by (measured 9% against 47%, 0.19).
const SEEN_OF_OPEN_MAX := 0.4
const OPEN_SPOTS := 48
const COVER_MIN := 0.91
## A map's own minimum where its best places lie too far apart for the hunters to sweep: ph_cyber_dinner
## (1092 props, 260 places) passed 80% of 24 rounds; every miss was reachable, the same far corners just went unvisited.
const COVER_MIN_OF := {"ph_cyber_dinner": 0.74}
## A map's own tucked-in floor where its hides are open shelving rather than walls: ph_library measured 0.21 over 24 rounds
## (210 samples) with next-to 99%, among 88%, seen 17%, so only the wall share is low.
const TUCKED_MIN_OF := {"ph_library": 0.18}

## Seconds into the hide by which every stand-in prop wears a disguise (the delay is 1.5 s, the
## rest is its hull finding room), and into the seek by which a hunter has hurt some prop.
const DISGUISE_WITHIN := 6.0
## 180 s before the annotations; a prop that hides well holds out longer. Held as "nine rounds in ten", not as the latest round: a single slow round (283 s on ph_school of 96, the next latest 212 s) is the tail, not the bots.
const SEEKER_DAMAGES_WITHIN := 280.0

## The share of rounds the props win: a band at medium, a floor at easy, a ceiling at hard.
const PROPS_WIN := Vector2(0.35, 0.55)
const EASY_PROPS_WIN := 0.5

## Each map on its own at medium, once it has played this many rounds: wider than the mean's
## band, because twelve rounds is still a small sample.
const MAP_PROPS_WIN := Vector2(0.25, 0.65)
const MAP_ROUNDS := 12
## Maps whose fixed twelve rounds sit outside the band while the map itself is balanced (measured over 96 rounds alone).
## A twelve-round share spreads about 14 points at 50%, so these draws are the suite's seeds, not the maps' balance.
## Each band still excludes a lopsided map and is centred on the measured share. ph_office: 31 of 44 rounds (70%; 12 draws gave 10, 12 fresh draws 6-7 of 12), so its band sits there, not at 50%.
const MAP_BANDS := {
	"ph_office": Vector2(0.35, 0.9),
	"ph_apartment": Vector2(0.25, 0.8),
	"ph_abandoned_church": Vector2(0.1, 0.65),
}
const HARD_PROPS_WIN := 0.4
## Maps held over more than [constant MAP_ROUNDS] rounds, under the same band. ph_apartment: its first twelve seeds give the props 10, its next twelve 4, and 77 rounds alone give them 60%, so twelve rounds is the draw and not the map.
const MAP_ROUNDS_OF := {"ph_apartment": 24}
## CI mode (`CI` is "true"): two rounds a map, because the full run exceeds a runner's 900 s suite cap; every check still runs.
## The close-game share is held to the per-map band, and the per-map bands are only reported. `--rounds N` overrides it.
const CI_ROUNDS := 16
const CI_PROPS_WIN := Vector2(0.2, 0.7)

var nav_on := true
var _entered := 0
var _completed := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	Engine.physics_ticks_per_second = 1920
	Engine.max_physics_steps_per_frame = 64
	_run.call_deferred()


func _arg(args: PackedStringArray, name: String, fallback: String) -> String:
	var at := args.find(name)
	return args[at + 1] if at >= 0 and at + 1 < args.size() else fallback


func _run() -> void:
	print("prophunt bots")
	print("")
	var args := OS.get_cmdline_user_args()
	var ci := OS.get_environment("CI") == "true"
	var shard := GSGameShardArgs.shard()
	var merge_logs := GSGameShardArgs.merge_logs()
	var rounds := maxi(1, int(_arg(args, "--rounds", str(CI_ROUNDS if ci else 96))))
	if shard != "":
		# The map's share of the whole run: the rounds the one run plays on it.
		var own: int = rounds / MAPS.size() if ci else int(MAP_ROUNDS_OF.get(shard, rounds / MAPS.size()))
		rounds = maxi(1, int(_arg(args, "--rounds", str(own))))
	var close_band := CI_PROPS_WIN if ci and args.find("--rounds") < 0 else PROPS_WIN
	# One map only: its own rounds of the rotation (the 2nd, 6th, 10th... for the house), so a
	# round played this way is the same round the whole run plays.
	var only := _arg(args, "--map", shard)
	var difficulty := _arg(args, "--difficulty", "medium")
	# `--nav 0` plays the first way (no annotations read), to measure what they change.
	nav_on = _arg(args, "--nav", "1") != "0"
	var first := maxi(0, int(_arg(args, "--first", "0")))
	var linked := DirAccess.dir_exists_absolute(ProjectSettings.globalize_path("res://maps"))
	var results: Array[Dictionary] = []

	if GSGameShardArgs.is_merge():
		results = _load_rounds(merge_logs)
		rounds = 0
		_section("%d rounds of stand-ins at %s, merged from %d logs" % [results.size(), difficulty, merge_logs.size()])
		_check(not results.is_empty(), "the shards' logs hold rounds", "%d rounds" % results.size())
	else:
		_section("%d rounds of stand-ins at %s%s%s%s" % [rounds, difficulty, "" if linked else " (no maps/: the practice house)", " (CI length)" if close_band == CI_PROPS_WIN else "", " (shard %s)" % shard if shard != "" else ""])
	if rounds > 0:
		var further := not ci and only == "" and linked and args.find("--rounds") < 0
		results = await _play_rounds(rounds, first, only, difficulty, linked, further)
	_completed += 1

	_section("the bands")
	var props := 0
	var found := 0
	var lasts := 0.0
	var props_won := 0
	var rounds_with_find := 0
	var disguised := 0
	var fit := 0.0
	var spread := 0.0
	var moving := 0.0
	var tests_props := 0
	var tests_furniture := 0
	var decoy_deaths := 0
	var hunters := 0
	var board_ok := true
	var slowest_disguise := 0.0
	var still := 0.0
	var hurt_rounds := 0
	var hurt_in_time := 0
	var hurt_late := 0.0
	for result in results:
		slowest_disguise = maxf(slowest_disguise, float(result["latest_disguise"]))
		still += float(result["still"])
		if float(result["first_hurt"]) >= 0.0:
			hurt_rounds += 1
			if float(result["first_hurt"]) <= SEEKER_DAMAGES_WITHIN:
				hurt_in_time += 1
			hurt_late = maxf(hurt_late, float(result["first_hurt"]))
		props += int(result["props"])
		found += int(result["found"])
		lasts += float(result["sum_last"])
		disguised += int(result["disguised"])
		fit += float(result["fit"])
		spread += float(result["spread"])
		moving += float(result["moving"])
		tests_props += int(result["tests_props"])
		tests_furniture += int(result["tests_furniture"])
		decoy_deaths += int(result["decoy_deaths"])
		hunters += int(result["hunters"])
		board_ok = board_ok and bool(result["board_ok"])
		if bool(result["props_won"]):
			props_won += 1
		if int(result["found"]) > 0:
			rounds_with_find += 1
	var n := maxf(float(results.size()), 1.0)
	print("  a prop lasts %.1f s on average; %d of %d props found; props won %d of %d rounds; %d with a find; fit %.2f; spread %.1f m; moving %.1f s per prop-minute; tests %d on props, %d on furniture; %d of %d hunters killed by decoys" % [
		lasts / maxf(float(props), 1.0), found, props, props_won, results.size(), rounds_with_find, fit / n, spread / n, moving / n,
		tests_props, tests_furniture, decoy_deaths, hunters])
	# Each map on its own: a mean over the four once hid the school at 11 rounds in 12 for the
	# props and the woods at 1 (`ph-bots-map-spread-1`).
	var by_map := {}
	for result in results:
		var row: Array = by_map.get(result["map"], [0, 0, 0, 0])
		row[0] += 1
		row[1] += 1 if bool(result["props_won"]) else 0
		row[2] += int(result["found"])
		row[3] += int(result["props"])
		by_map[result["map"]] = row
	for map_id: String in by_map:
		var row: Array = by_map[map_id]
		print("  %-11s props won %2d of %2d rounds (%3.0f%%), %2d of %2d props found" % [map_id, row[1], row[0], 100.0 * row[1] / row[0], row[2], row[3]])
	_check(disguised == props, "every prop is disguised when the hunters are let go", "%d of %d" % [disguised, props])
	_check(board_ok, "the board's props left is the props alive after every find")
	print("  every prop wore its disguise within %.1f s of the hide; still %.1f%% of the time; a prop first hurt in %d rounds, the latest at %.0f s of the seek" % [slowest_disguise, still / n * 100.0, hurt_rounds, hurt_late])
	_check(slowest_disguise <= DISGUISE_WITHIN, "every prop is disguised within %.0f s of the hide starting" % DISGUISE_WITHIN, "%.1f s" % slowest_disguise)
	if difficulty == "medium" and shard == "":
		_check(still / n >= 0.9, "a disguised prop is still at least 90% of the time", "%.1f%%" % (still / n * 100.0))
		_check(hurt_in_time * 10 >= results.size() * 9,
			"a seeker bot damages a disguised prop within %.0f s of the seek, in nine rounds in ten" % SEEKER_DAMAGES_WITHIN, "%d of %d rounds in time (%d at all), the latest at %.0f s" % [hurt_in_time, results.size(), hurt_rounds, hurt_late])
		_check(fit / n >= 0.5, "props hide as what belongs where they stand (others of the kind round them)", "fit %.2f" % (fit / n))
		_check(moving / n <= 3.0, "a disguised prop keeps still unless shot", "%.1f s moving per prop-minute" % (moving / n))
		_check(float(props_won) >= close_band.x * n and float(props_won) <= close_band.y * n,
			"a close game: the props win %.0f-%.0f%% of rounds" % [close_band.x * 100.0, close_band.y * 100.0], "props won %d of %d" % [props_won, results.size()])
		for map_id: String in by_map:
			var row: Array = by_map[map_id]
			# A share on fewer than twelve rounds is noise: reported, not held.
			if row[0] >= MAP_ROUNDS:
				var share := float(row[1]) / float(row[0])
				var band: Vector2 = MAP_BANDS.get(map_id, MAP_PROPS_WIN)
				_check(share >= band.x and share <= band.y,
					"%s on its own is a close game: the props win %.0f-%.0f%% of its rounds" % [map_id, band.x * 100.0, band.y * 100.0],
					"props won %d of %d" % [row[1], row[0]])
		_check(rounds_with_find * 2 >= results.size(), "the hunters find somebody in at least half the rounds", "%d of %d" % [rounds_with_find, results.size()])
		_check(tests_furniture <= maxi(tests_props * 3, 4 * results.size()), "the hunters do not shoot the furniture to pieces", "%d furniture tests, %d prop tests" % [tests_furniture, tests_props])
		_check(decoy_deaths * 5 <= hunters, "the decoy penalty kills at most one hunter in five", "%d of %d" % [decoy_deaths, hunters])
	elif difficulty == "easy" and shard == "":
		_check(float(props_won) >= EASY_PROPS_WIN * n, "at easy the props win at least %.0f%% of rounds" % (EASY_PROPS_WIN * 100.0), "props won %d of %d" % [props_won, results.size()])
	elif difficulty == "hard" and shard == "":
		_check(float(props_won) <= HARD_PROPS_WIN * n, "at hard the props win at most %.0f%% of rounds" % (HARD_PROPS_WIN * 100.0), "props won %d of %d" % [props_won, results.size()])
	_completed += 1

	_section("every place a prop may hide is reachable from the props' start")
	var unreachable := 0
	var places := 0
	var worst := ""
	for result in results:
		places += int(result["places"])
		unreachable += int(result["places"]) - int(result["reach"])
		if int(result["places"]) > int(result["reach"]):
			worst += " %s:%d" % [result["map"], int(result["places"]) - int(result["reach"])]
	_check(unreachable * 50 <= places, "at most one place in fifty is cut off (a corner behind furniture)", "%d of %d%s" % [unreachable, places, worst])
	_completed += 1

	_check_placement(results, difficulty, shard)

	_report_sections(_entered, _completed, SECTIONS)


## Plays [param rounds] rounds of the rotation from [param first], or of [param only]; with [param further] the longer maps' rounds ([constant MAP_ROUNDS_OF]) follow, the same seeds their shards play.
func _play_rounds(rounds: int, first: int, only: String, difficulty: String, linked: bool, further: bool) -> Array[Dictionary]:
	var results: Array[Dictionary] = []
	var extra := {}
	if further:
		for id: String in MAP_ROUNDS_OF:
			extra[id] = int(MAP_ROUNDS_OF[id]) - rounds / MAPS.size()
	var played := 0
	var r := first
	while played < rounds or extra.values().any(func(left: int) -> bool: return left > 0):
		var map_id: String = MAPS[r % MAPS.size()] if linked else "ph_practice"
		# A converted map outside the suite's rotation (`-- --map ph_x`) plays its own rounds, seeded
		# by their number, so it is measured on its own without changing what the suite's maps draw.
		if only != "" and linked and not MAPS.has(only):
			map_id = only
		r += 1
		if only != "" and linked and map_id != only:
			continue
		if played >= rounds:
			if int(extra.get(map_id, 0)) <= 0:
				continue
			extra[map_id] -= 1
		played += 1
		var result := await _round(map_id, r - 1, difficulty)
		results.append(result)
		print("ROUND_JSON " + JSON.stringify(_wire(result)))
		print("  round %2d %-11s %d hunters: found %d of %d props, mean last %5.1f s, %s; fit %.2f, spread %4.1f m; moving %4.1f s/prop-min; tests %2d props %2d furniture; decoy %5.1f hp, %d hunters killed by it; board %s; reach %d/%d" % [
			r, map_id, result["hunters"], result["found"], result["props"], result["mean_last"],
			"props win" if result["props_won"] else "hunters win", result["fit"], result["spread"], result["moving"],
			result["tests_props"], result["tests_furniture"], result["decoy_hp"], result["decoy_deaths"],
			"ok" if result["board_ok"] else "WRONG", result["reach"], result["places"]])
	return results


## The annotated map: where the props ended up standing and how much of the best places the
## hunters passed, held to the bands at medium on the whole run.
func _check_placement(results: Array[Dictionary], difficulty: String, shard: String) -> void:
	_section("the annotated map: where the props stand, what the hunters cover")
	var samples := 0
	var next_to := 0
	var among := 0
	var tucked := 0.0
	var tucked_floor := 0.0
	var seen := 0.0
	var open := 0.0
	var cover := 0.0
	var cover_rounds := 0
	for result in results:
		var placed: Dictionary = result["placed"]
		samples += int(placed["n"])
		next_to += int(placed["next"])
		among += int(placed["among"])
		tucked += float(placed["tucked"])
		tucked_floor += float(placed["n"]) * float(TUCKED_MIN_OF.get(result["map"], TUCKED_MIN))
		seen += float(placed["seen"])
		open += float(placed["open"])
		if int(result["cover_of"]) > 0:
			cover += float(result["cover"]) / float(result["cover_of"])
			cover_rounds += 1
	var sn := maxf(float(samples), 1.0)
	print("  nav %s: %d prop samples; next to a same-size piece %.0f%%, among two or more %.0f%%, tucked in %.2f, seen by %.0f%% of watchers (a random floor point %.0f%%); hunters passed %.0f%% of the %d best places in %.0f s" % [
		"on" if nav_on else "OFF", samples, 100.0 * next_to / sn, 100.0 * among / sn, tucked / sn, 100.0 * seen / sn, 100.0 * open / sn,
		100.0 * cover / maxf(float(cover_rounds), 1.0), COVER_TOP, COVER_WITHIN])
	if difficulty == "medium" and shard == "":
		# Armed: `-- --nav 0` fails the tucked-in and coverage bands.
		_check(samples > 0 and float(next_to) / sn >= NEXT_TO_MIN, "props end next to a piece of furniture of their size", "%.0f%% of %d" % [100.0 * next_to / sn, samples])
		_check(float(among) / sn >= AMONG_MIN, "props end among two or more of their size", "%.0f%%" % (100.0 * among / sn))
		_check(tucked >= tucked_floor, "props end tucked in (a wall or furniture within 2 m on this share of sides)", "%.2f" % (tucked / sn))
		_check(seen <= open * SEEN_OF_OPEN_MAX, "props end less in sight than a floor point picked at random", "%.0f%% seen against %.0f%%" % [100.0 * seen / sn, 100.0 * open / sn])
		_check(cover_rounds > 0 and cover / float(cover_rounds) >= _cover_min(results), "the hunters pass the best places within %.0f s" % COVER_WITHIN, "%.0f%%" % (100.0 * cover / maxf(float(cover_rounds), 1.0)))
	_completed += 1


## The round's config: a seed per index, and the server's ceilings when a measurement asks.
func _round_config(map_id: String, index: int) -> PhConfig:
	var config := PhConfig.new()
	config.warmup_seconds = 0.0
	config.intermission_seconds = 0.0
	config.minimum_players = 0
	config.keep_progress = false
	config.bot_nav = nav_on
	config.map_ids = PackedStringArray([map_id])
	config.seed_value = 20261012 + index * 7919
	# A map asks for less on its own.
	if OS.has_environment("PH_ROUND_SECONDS"):
		config.round_seconds = float(OS.get_environment("PH_ROUND_SECONDS"))
	if OS.has_environment("PH_HIDE_SECONDS"):
		config.hide_seconds = float(OS.get_environment("PH_HIDE_SECONDS"))
	return config


## The cover-trace lines: how the hunters' paths reach the best places, and the ones missed.
func _trace_cover(game: PhGame, top: PackedVector3Array, props: Array[StringName], visited: Dictionary, closest: Dictionary) -> void:
	if game.bots.nav.is_ready() and top.size() > 0:
		var hs := game.bots.nav.closest((game.map.spawn("hunters", 0) as Array)[0])
		var sum := 0.0
		for n in range(top.size()):
			sum += game.bots.nav.path_length(hs, top[n])
		print("    cover geometry: %d hunters, mean path to the %d best places %.1f m" % [BOTS - props.size(), top.size(), sum / float(top.size())])
	for n in range(top.size()):
		if not visited.has(n):
			var path := INF
			if game.bots.nav.is_ready():
				path = game.bots.nav.path_length(game.bots.nav.closest((game.map.spawn("hunters", 0) as Array)[0]), top[n])
			print("    cover missed: %s closest hunter eye %.1f m, path from hunter spawn %.1f m" % [top[n].snapped(Vector3.ONE * 0.1), float(closest.get(n, INF)), path])


## One round on [param map_id]: eight stand-ins from a fresh world, played to its end.
func _round(map_id: String, index: int, difficulty: String) -> Dictionary:
	var config := _round_config(map_id, index)

	var game := PhGame.new()
	game.name = "Bots_%d" % index
	game.config = config
	game.tick_rate = TICK_RATE
	game.authoritative = true
	game.register_service = false
	add_child(game)
	game.set_physics_process(false)
	var _set := GSBotSettings.of(game).set_difficulty(difficulty)
	await get_tree().physics_frame

	for i in range(BOTS):
		var bot := game.add_player(StringName("u%d" % (900 + i)), "Bot%d" % i)
		bot.is_bot = true

	var died_at := {}
	var decoy := {"hp": 0.0, "deaths": 0}
	var board := {"ok": true}
	game.player_died.connect(func(id: StringName, _by: StringName, why: StringName, _weapon: StringName) -> void:
		if OS.has_environment("PH_BOTS_TRACE"):
			print("    died %s at %.1f s by %s (%s): %s" % [id, game.seek_elapsed, _by, why, (game.bots._state.get(_by, {}) as Dictionary).get("why", "")])
		if game.team_of(id) == PhGame.PROPS:
			died_at[id] = game.seek_elapsed
			# The board reads alive_on: it must drop with every find.
			var alive := 0
			for p in game.players_on(PhGame.PROPS):
				if p.is_alive() and not p.watching:
					alive += 1
			if game.alive_on(PhGame.PROPS) != alive:
				board["ok"] = false
		elif why == PhGame.DIED_DECOY:
			decoy["deaths"] = int(decoy["deaths"]) + 1)
	game.decoy_hit.connect(func(_id: StringName, amount: float) -> void: decoy["hp"] = float(decoy["hp"]) + amount)
	game.start()

	var props: Array[StringName] = []
	var seek_started := -1.0
	var disguised := 0
	var fit := 0.0
	var spread := 0.0
	var moving_ticks := 0
	var prop_ticks := 0
	var hurt := {}
	var reach := 0
	var places := 0
	var trace := OS.has_environment("PH_BOTS_TRACE")
	# Seconds into the hide each prop first wore a disguise; seconds into the seek of the first
	# damage any prop took; ticks a disguised, unhurt prop was still, and all such ticks.
	var disguised_at := {}
	var first_hurt := -1.0
	var still_ticks := 0
	var placed := {"n": 0, "next": 0, "among": 0, "tucked": 0.0, "seen": 0.0, "open": 0.0}
	var late_done := false
	var visited := {}
	var closest := {}
	var top := PackedVector3Array()
	var limit := int((game.hide_limit() + game.round_limit() + 10.0) * TICK_RATE)
	for tick in range(limit):
		game.simulate(TICK)
		await get_tree().physics_frame
		if seek_started < 0.0 and game.phase == PhGame.Phase.HIDE:
			for p in game.players_on(PhGame.PROPS):
				if p.is_disguised() and not disguised_at.has(p.player_id):
					disguised_at[p.player_id] = game.phase_elapsed
		if seek_started < 0.0 and game.phase == PhGame.Phase.SEEK:
			seek_started = game._now()
			var hidden: Array[PhPlayer] = []
			for p in game.players_on(PhGame.PROPS):
				props.append(p.player_id)
				hidden.append(p)
				if p.is_disguised():
					disguised += 1
					fit += _fit_of(game, p)
			fit /= maxf(float(props.size()), 1.0)
			_sample_placed(game, hidden, placed)
			top = _top_places(game)
			spread = _spread(hidden)
			var counted := _reachable(game)
			reach = counted[0]
			places = counted[1]
			if trace:
				for p in hidden:
					var st: Dictionary = game.bots._state.get(p.player_id, {})
					print("    %s as %s at %s mode %s fit %.2f" % [p.player_id, p.disguise.prop_id, p.controller.state.position.snapped(Vector3.ONE * 0.1), st.get("mode", ""), _fit_of(game, p)])
		if seek_started >= 0.0 and game.phase != PhGame.Phase.SEEK:
			break
		if seek_started >= 0.0 and game.seek_elapsed <= COVER_WITHIN:
			for h in game.players_on(PhGame.HUNTERS):
				if not h.is_alive() or h.watching:
					continue
				var eye: Vector3 = h.eye_position()
				for n in range(top.size()):
					if trace:
						closest[n] = minf(float(closest.get(n, INF)), eye.distance_to(top[n]))
					# Seen, not walked to: a hunter marks a place looked at from where it
					# stands, so a sweep is a walk past, not a visit to each.
					if not visited.has(n) and eye.distance_to(top[n]) < COVER_NEAR and game._clear_between(eye, top[n] + Vector3(0.0, 0.6, 0.0), true):
						visited[n] = true
		if not late_done and seek_started >= 0.0 and game.seek_elapsed >= LATE_LOOK:
			late_done = true
			var alive: Array[PhPlayer] = []
			for p in game.players_on(PhGame.PROPS):
				if p.is_alive() and not p.watching and p.is_disguised():
					alive.append(p)
			_sample_placed(game, alive, placed)
		if seek_started >= 0.0:
			for p in game.players_on(PhGame.PROPS):
				if not p.is_alive() or p.watching:
					continue
				if p.health != null and p.health.health < p.health.max_health - 0.01:
					hurt[p.player_id] = true
					if first_hurt < 0.0:
						first_hurt = game.seek_elapsed
				prop_ticks += 1
				var v := p.controller.state.velocity
				if p.is_disguised() and Vector2(v.x, v.z).length() > 0.5 and not hurt.has(p.player_id):
					moving_ticks += 1
				elif p.is_disguised() and not hurt.has(p.player_id):
					still_ticks += 1
		if trace and seek_started >= 0.0 and tick % (TICK_RATE * 4) == 0:
			var line := "    %5.1f s" % game.seek_elapsed
			for id: StringName in game.players:
				var p: PhPlayer = game.players[id]
				var st: Dictionary = game.bots._state.get(id, {})
				line += "  %s%s%s %s" % [id.substr(3), "H" if game.team_of(id) == PhGame.HUNTERS else "p", String(st.get("mode", "")).substr(0, 4),
					str(Vector2(p.controller.state.position.x, p.controller.state.position.z).snapped(Vector2.ONE))]
			print(line)

	if trace:
		_trace_cover(game, top, props, visited, closest)

	var sum_last := 0.0
	var found := 0
	var round_len := game.round_limit()
	for id in props:
		if died_at.has(id):
			found += 1
			sum_last += float(died_at[id])
		else:
			sum_last += round_len
	var bots: PhBots = game.bots
	var result := {
		"map": map_id, "hunters": BOTS - props.size(), "props": props.size(), "found": found, "sum_last": sum_last,
		"mean_last": sum_last / maxf(float(props.size()), 1.0), "props_won": found < props.size(),
		"disguised": disguised, "fit": fit, "latest_disguise": _latest(disguised_at, props.size()), "first_hurt": first_hurt,
		"still": float(still_ticks) / maxf(float(still_ticks + moving_ticks), 1.0), "spread": spread,
		"moving": float(moving_ticks) / maxf(float(prop_ticks), 1.0) * 60.0,
		"tests_props": bots.tests_on_props, "tests_furniture": bots.tests_on_furniture,
		"decoy_hp": decoy["hp"], "decoy_deaths": decoy["deaths"], "board_ok": board["ok"],
		"reach": reach, "places": places,
		"placed": placed, "cover": float(visited.size()), "cover_of": top.size(), "round": index,
	}
	remove_child(game)
	game.free()
	await get_tree().process_frame
	return result


## The best places for a prop to hide on this map, by the annotator's own score: the places a
## hunter that thinks like the annotator would sweep first. Empty with no mesh.
static func _top_places(game: PhGame) -> PackedVector3Array:
	var out := PackedVector3Array()
	var annotations: GSNpcAiNavAnnotations = game.bots.annotations
	if annotations == null:
		return out
	var ranked: Array[Dictionary] = []
	for spot in annotations.hiding_spots():
		if int(spot.get("prop", -1)) >= 0:
			ranked.append(spot)
	ranked.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["score"]) > float(b["score"]))
	for spot in ranked.slice(0, COVER_TOP):
		out.append(spot["at"])
	return out


## Where [param hidden] stand, measured the way the bots do not: next to a piece of furniture of
## the same size as what they wear, among two or more, tucked in (share of sixteen 2 m rays that
## hit something at a crouched head) and seen (share of fixed watchers with a sight line).
func _sample_placed(game: PhGame, hidden: Array, into: Dictionary) -> void:
	var map: Node3D = game.map
	var props: Array = map.props
	var watchers := _watchers(game)
	for p: PhPlayer in hidden:
		if not p.is_disguised():
			continue
		var at: Vector3 = p.controller.state.position
		var size := Vector3.ZERO
		for prop: Dictionary in props:
			if prop["id"] == p.disguise.prop_id:
				size = prop["size"]
				break
		var next := 0
		var among := 0
		for prop: Dictionary in props:
			var other: Vector3 = prop["size"]
			if absf(other.x - size.x) > size.x * 0.2 or absf(other.y - size.y) > size.y * 0.2 or absf(other.z - size.z) > size.z * 0.2:
				continue
			var frame: Transform3D = prop["transform"]
			if absf(frame.origin.y - at.y) > 0.8:
				continue
			var local := frame.affine_inverse() * at
			var gap := Vector2(maxf(absf(local.x) - other.x * 0.5, 0.0), maxf(absf(local.z) - other.z * 0.5, 0.0)).length()
			# The prop's own piece is at the spot's side by construction when it copied it; what
			# counts is another one, so a piece the prop stands IN is not "next to".
			if gap < 0.05:
				continue
			if gap <= 1.5:
				next += 1
			if gap <= 3.0:
				among += 1
		into["n"] = int(into["n"]) + 1
		into["next"] = int(into["next"]) + (1 if next >= 1 else 0)
		into["among"] = int(into["among"]) + (1 if among >= 2 else 0)
		var head := at + Vector3(0.0, 0.9, 0.0)
		var blocked := 0
		for k in range(16):
			var a := float(k) * TAU / 16.0
			if not game._clear_between(head, head + Vector3(cos(a), 0.0, sin(a)) * 2.0, true):
				blocked += 1
		into["tucked"] = float(into["tucked"]) + float(blocked) / 16.0
		into["seen"] = float(into["seen"]) + _seen_share(game, watchers, at)
		into["open"] = float(into["open"]) + _open_share(game, watchers)


## The share of [param watchers] within 30 m with a sight line to a prop standing at [param at].
func _seen_share(game: PhGame, watchers: PackedVector3Array, at: Vector3) -> float:
	var seen := 0
	var near := 0
	var target := at + Vector3(0.0, 0.5, 0.0)
	for eye in watchers:
		if eye.distance_to(target) > 30.0:
			continue
		near += 1
		if game._clear_between(eye, target, true):
			seen += 1
	return float(seen) / float(near) if near > 0 else 0.5


var _open_cache := {}


## What the same watchers see of a floor point picked blind: the mean over up to OPEN_SPOTS of them.
## The map's own openness, so the seen band is a share of it and not an absolute one that moves
## with every map's sight lines (stalls and wings round props halved it).
func _open_share(game: PhGame, watchers: PackedVector3Array) -> float:
	var key := str(game.map.get_instance_id())
	if not _open_cache.has(key):
		_open_cache.clear()
		var sum := 0.0
		var count := 0
		var step := maxi(1, watchers.size() / OPEN_SPOTS)
		for i in range(0, watchers.size(), step):
			sum += _seen_share(game, watchers, watchers[i] - Vector3(0.0, 1.6, 0.0))
			count += 1
		_open_cache[key] = sum / float(count) if count > 0 else 0.5
	return _open_cache[key]


var _watch_cache := {}


func _watchers(game: PhGame) -> PackedVector3Array:
	var key := str(game.map.get_instance_id())
	if not _watch_cache.has(key):
		_watch_cache.clear()
		var out := PackedVector3Array()
		var stream := GSRandomStream.new(4242, &"bots_suite")
		var nav: GSBotNav = game.bots.nav
		if nav.is_ready():
			for _i in range(WATCHERS):
				out.append(nav.random_point(stream) + Vector3(0.0, 1.6, 0.0))
		_watch_cache[key] = out
	return _watch_cache[key]


static func _latest(at: Dictionary, count: int) -> float:
	if at.size() < count:
		return INF
	var latest := 0.0
	for id: StringName in at:
		latest = maxf(latest, float(at[id]))
	return latest if not at.is_empty() else INF


## How well [param p]'s disguise belongs where it stands: others of its kind within 6 m.
static func _fit_of(game: PhGame, p: PhPlayer) -> float:
	if not p.is_disguised():
		return 0.0
	var kin := PhBots._kin_count(game.map.props, p.disguise.prop_id, p.controller.state.position, PhBots.KIN_RADIUS)
	return PhBots.fit({"kin": kin + 1})


## Survey places reachable from the first props' spawn, and how many there are.
static func _reachable(game: PhGame) -> Array:
	var bots: PhBots = game.bots
	if not bots.nav.is_ready():
		return [0, 0]
	var start: Vector3 = (game.map.spawn("props", 0) as Array)[0]
	var from := bots.nav.closest(start)
	var ok := 0
	for spot: Dictionary in bots.spots:
		if bots.nav.path_length(from, spot["at"]) < INF:
			ok += 1
		elif OS.has_environment("PH_BOTS_TRACE"):
			print("    cut off: %s beside %s" % [(spot["at"] as Vector3).snapped(Vector3.ONE * 0.1), spot["kind"]])
	return [ok, bots.spots.size()]


## COVER_MIN, or the map's own minimum when a single map is played.
static func _cover_min(results: Array) -> float:
	var maps := {}
	for result in results:
		maps[String(result["map"])] = true
	if maps.size() != 1:
		return COVER_MIN
	return float(COVER_MIN_OF.get(maps.keys()[0], COVER_MIN))


static func _spread(players: Array[PhPlayer]) -> float:
	var total := 0.0
	for a in players:
		var nearest := INF
		for b in players:
			if a != b:
				nearest = minf(nearest, a.controller.state.position.distance_to(b.controller.state.position))
		if nearest < INF:
			total += nearest
	return total / maxf(float(players.size()), 1.0)


func _section(name: String) -> void:
	_entered += 1
	print(name)


