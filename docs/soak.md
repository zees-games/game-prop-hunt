<p align="right"><a href="README.md">← Back to docs</a></p>

# Bot soak

`./game.sh soak [map] [minutes]` runs `tools/soak.tscn`: six stand-ins in the real `PhGame` on one map (`ph_house` by default), driven by gs-bot's `GSBotSoak` with gs-spawn's `GSSpawnWatch` for stuck and fell-out verdicts, ticked externally at 32 Hz. The hide is cut to 10 s and the round to 90 s so a run sees several rounds and teardowns. Only a live hunter in the seek counts as a mover with a goal: props stand still by design and hunters are held in the hide. Rounds run back to back. The report is `.godot/test-logs/soak-<map>.json` plus one `SOAK {...}` line (with `rounds`, `rounds_over` and `seek_sec`), and the exit code is 1 on failure. There is no navigation mesh in this harness, so off-nav and unreachable are off, and the harness does not see this game's combat, so its kill and damage counters stay 0.

**Needs the linked `addons/gs_spawn`** (gitignored like the other links, made by gs-bootstrap or `ln -s ../../gs-spawn/addons/gs_spawn addons/gs_spawn`; used by the tool only, never by the game), and an `--import` after adding it.

First run, 2026-10-22: `ph_house` 2 simulated minutes, `ph_school` and `ph_woods` 1.5 each. All pass: no stuck hunter, no fell-out, tick p95 1.4 to 3.2 ms, object growth under 0.2 percent, 2 to 3 rounds each.

- The worst tick is not the round change (profiled 2026-10-22): it is the bots' first survey of a map, in the first ticks of the first round. `ph_school`: the navigation bake 180 ms on tick 2 (kept synchronous so a seeded round replays; `GSBotNav.bake_in_background` would spread it at the price of that), the survey 86 ms and the annotator 24 to 80 ms a tick (`SLICES_PER_TICK`). A rebuild of the same map at a round change costs about 20 ms. Spreading the survey over ticks (same results, later) fails `headless_bots` balance (the props win 2 of 12 on three maps), because the hiders need the spots in the first ticks of the hide; the survey has to land on the same tick, so only an earlier start or a cached bake per map can move it.

The nav bake now runs when the map is built (`PhBots.prepare_ahead`, from `build_map` and the round start), not on the first round tick; the survey tick is unchanged. `ph_school` 1 minute: worst tick 84 ms (the survey), down from about 180 ms plus survey.

The annotator is stepped by a slice budget per tick (`SLICES_PER_TICK`), and a route or chokepoint slice costs the whole budget (`PhNavAnnotator.slice_cost`), so no tick steps more than one of them; the survey's kin counts come from the prepare-ahead stage. `ph_school` 1 minute: worst tick about 16 ms, down from 49. What is left is the round start arming each hunter (`arm_hunter`: about 2.5 to 4 ms a hunter, 2 ms of it the loadout lookup), which a round of four hunters pays on one tick; spreading it over the hide would change when a hunter holds a gun, so it is not done.
