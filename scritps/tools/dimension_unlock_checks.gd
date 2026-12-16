extends SceneTree

## Headless checks for the "new dimension unlocked" ceremony and the unlock rule
## behind it. Run:
##   godot --headless --path . -s res://scritps/tools/dimension_unlock_checks.gd
## Rule: Twinkle Drift opens when all 20 Tutorial levels are starred; every later
## main dimension opens when ALL levels of the previous one (both 30-level
## chapters) are starred; a dimension that already has stars stays open.
## Covers: detection by snapshot-before/compare-after, persistence, one-shot
## behaviour, the exclusions (develop, playtest, audit, daily/playlist, legacy
## progress), Next routing, and the map ceremony itself. Restores user:// files.

var _fails := 0
var _passes := 0


func _check(cond: bool, label: String) -> void:
	if cond:
		_passes += 1
		print("PASS ", label)
	else:
		_fails += 1
		printerr("FAIL ", label)


func _backup(path: String) -> String:
	return FileAccess.get_file_as_string(path) if FileAccess.file_exists(path) else ""


func _restore(path: String, text: String) -> void:
	if text.is_empty():
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
		return
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()


func _initialize() -> void:
	_run.call_deferred()


func _star_all_but_last(gs: Node, levels: Array) -> void:
	for i in levels.size() - 1:
		gs.level_stars[levels[i].level_id] = 3


func _fresh(gs: Node) -> void:
	gs.develop_mode = false
	gs.playtest_mode = false
	gs.audit_play = false
	gs.clear_level_playlist()
	gs.active_daily_slot = ""
	gs.active_daily_level_id = ""
	gs.reset_progress()


func _open_map(gs: Node) -> Node:
	gs.pending_map_zoom_out = false
	var map: Node = load("res://scenes/ui/dimension_map.tscn").instantiate()
	root.add_child(map)
	await process_frame
	await process_frame
	return map


func _press_event() -> InputEventMouseButton:
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = true
	e.position = Vector2(540, 900)
	return e


func _run() -> void:
	var gs: Node = root.get_node("GameSession")
	var lc: Node = root.get_node("LevelCatalog")
	var progress_backup := _backup(gs.PROGRESS_PATH)
	var settings_backup := _backup(gs.SETTINGS_PATH)
	var saved_develop: bool = gs.develop_mode
	lc.reload_levels_as_exported()

	var tut: int = lc.get_tutorial_section_index()
	var tut_levels: Array = lc.get_section_levels(tut)
	var d0: Array = lc.get_section_levels(0)
	var d1: Array = lc.get_section_levels(1)
	_check(tut_levels.size() == 20 and d0.size() == 60 and d1.size() == 60, "layout: Tutorial 20, Twinkle Drift 60, Dewfall 60")

	# --- unlock rule ---
	_fresh(gs)
	_star_all_but_last(gs, tut_levels)
	_check(not lc.is_dimension_unlocked(0), "rule: 19 of 20 Tutorial levels do not open Twinkle Drift")
	gs.level_stars[tut_levels[19].level_id] = 1
	_check(lc.is_dimension_unlocked(0), "rule: all 20 Tutorial levels open Twinkle Drift")
	for lv in lc.get_first_subsection_levels(0):
		gs.level_stars[lv.level_id] = 1
	_check(not lc.is_dimension_unlocked(1), "rule: first chapter (30) of Twinkle Drift does NOT open Dewfall Nebula")
	for i in 59:
		gs.level_stars[d0[i].level_id] = 1
	_check(not lc.is_dimension_unlocked(1), "rule: 59 of 60 does not open Dewfall Nebula")
	gs.level_stars[d0[59].level_id] = 1
	_check(lc.is_dimension_unlocked(1), "rule: all 60 open Dewfall Nebula")
	_check(not lc.is_dimension_unlocked(2), "rule: the dimension after that stays locked")

	# --- detection: Tutorial -> Twinkle Drift ---
	_fresh(gs)
	_star_all_but_last(gs, tut_levels)
	gs.set_level(tut_levels[19])
	gs.record_level_stars(tut_levels[19], 3, true)
	var pend: Array = gs.pending_dimension_unlocks
	_check(pend.size() == 1 and int(pend[0].dimension) == 0 and int(pend[0].from) == tut, "detect: last Tutorial level queues Twinkle Drift (from Tutorial)")
	_check(gs.next_routes_to_unlock_ceremony(tut_levels[19]), "route: Next after that win goes to the map ceremony")
	_check(not gs.next_routes_to_unlock_ceremony(d0[0]), "route: a level in another dimension does not")
	# persistence
	var saved := JSON.parse_string(FileAccess.get_file_as_string(gs.PROGRESS_PATH)) as Dictionary
	_check(saved.has("pending_dimension_unlocks") and (saved.pending_dimension_unlocks as Array).size() == 1, "persist: pending unlock is written to progress.json at the win")
	gs._load_progress()
	_check(gs.pending_dimension_unlocks.size() == 1 and int(gs.pending_dimension_unlocks[0].dimension) == 0, "persist: pending unlock survives an app restart")
	_check(not gs.peek_dimension_unlock().is_empty(), "persist: and is still offered to the map")
	# replaying the same level queues nothing extra
	gs.record_level_stars(tut_levels[19], 3, true)
	_check(gs.pending_dimension_unlocks.size() == 1, "detect: re-winning does not queue a duplicate")
	# one-shot
	gs.consume_dimension_unlock(0)
	_check(not gs.has_pending_dimension_unlock() and gs.pending_dimension_unlocks.is_empty(), "one-shot: consumed")
	gs._load_progress()
	_check(gs.pending_dimension_unlocks.is_empty(), "one-shot: stays consumed after a restart")
	gs.record_level_stars(tut_levels[19], 3, true)
	_check(gs.pending_dimension_unlocks.is_empty(), "one-shot: replaying the level does not replay the ceremony")
	_check(not gs.next_routes_to_unlock_ceremony(tut_levels[19]), "route: nothing pending, Next behaves as before")

	# --- detection: main dimension -> next ---
	_fresh(gs)
	for lv in tut_levels:
		gs.level_stars[lv.level_id] = 3
	for lv in lc.get_first_subsection_levels(0):
		gs.level_stars[lv.level_id] = 3
	gs.set_level(d0[29])
	gs.record_level_stars(d0[29], 3, true)
	_check(gs.pending_dimension_unlocks.is_empty(), "detect: level 30 (end of chapter 1) opens nothing now")
	for i in range(30, 59):
		gs.level_stars[d0[i].level_id] = 3
	gs.set_level(d0[59])
	gs.record_level_stars(d0[59], 2, false)
	pend = gs.pending_dimension_unlocks
	_check(pend.size() == 1 and int(pend[0].dimension) == 1 and int(pend[0].from) == 0, "detect: level 60 of Twinkle Drift queues Dewfall Nebula")
	_check(gs.next_routes_to_unlock_ceremony(d0[59]), "route: Next after level 60 goes to the map ceremony")

	# --- exclusions ---
	var cases := ["develop", "playtest", "audit", "daily", "playlist"]
	for c in cases:
		_fresh(gs)
		for lv in tut_levels:
			if lv != tut_levels[19]:
				gs.level_stars[lv.level_id] = 3
		var lvl = tut_levels[19]
		match c:
			"develop":
				gs.develop_mode = true
			"playtest":
				gs.playtest_mode = true
			"audit":
				gs.audit_play = true
			"daily":
				gs.active_daily_slot = "daily"
				gs.active_daily_date = "2026-12-15"
				gs.active_daily_level_id = lvl.level_id
			"playlist":
				var one: Array[LevelConfig] = [lvl]
				gs.set_level_playlist(one)
		gs.record_level_stars(lvl, 3, true)
		_check(gs.pending_dimension_unlocks.is_empty(), "exclude: %s win queues no ceremony" % c)
		_check(not gs.next_routes_to_unlock_ceremony(lvl), "exclude: %s win does not route Next to the map" % c)
	gs.develop_mode = false
	gs.playtest_mode = false
	gs.audit_play = false
	gs.clear_level_playlist()
	gs.active_daily_slot = ""
	gs.active_daily_level_id = ""

	# Legacy: a dimension that already has stars (opened by old rules) never gets a ceremony.
	_fresh(gs)
	for lv in tut_levels:
		gs.level_stars[lv.level_id] = 3
	for i in 59:
		gs.level_stars[d0[i].level_id] = 3
	gs.level_stars[d1[0].level_id] = 1
	_check(lc.is_dimension_unlocked(1), "legacy: Dewfall already started is open before the win")
	gs.set_level(d0[59])
	gs.record_level_stars(d0[59], 3, true)
	_check(gs.pending_dimension_unlocks.is_empty(), "legacy: finishing Twinkle Drift does not celebrate an already-open Dewfall")
	# Legacy: finishing the Tutorial with Twinkle Drift already open from old stars.
	_fresh(gs)
	_star_all_but_last(gs, tut_levels)
	gs.level_stars[d0[3].level_id] = 2
	gs.record_level_stars(tut_levels[19], 3, true)
	_check(gs.pending_dimension_unlocks.is_empty(), "legacy: Twinkle Drift already open from old stars, no ceremony at Tutorial end")
	# Only real progress changes count: a stale entry for a dimension that is no longer open is dropped.
	_fresh(gs)
	gs.pending_dimension_unlocks.append({"dimension": 3, "from": 2, "level": "x"})
	_check(gs.peek_dimension_unlock().is_empty() and gs.pending_dimension_unlocks.is_empty(), "stale: entries for locked dimensions are dropped")
	# Reset progress clears a waiting ceremony.
	_fresh(gs)
	_star_all_but_last(gs, tut_levels)
	gs.record_level_stars(tut_levels[19], 3, true)
	_check(gs.has_pending_dimension_unlock(), "reset: ceremony waiting")
	gs.reset_progress()
	_check(gs.pending_dimension_unlocks.is_empty(), "reset: Reset progress clears it")

	# --- Main.gd routes Next to the ceremony ahead of any next-level logic ---
	var main_src := FileAccess.get_file_as_string("res://scritps/Main.gd")
	var adv := main_src.find("func _advance_to_next_level")
	var route := main_src.find("next_routes_to_unlock_ceremony", adv)
	var nxt := main_src.find("GameSession.get_next_level", adv)
	_check(adv >= 0 and route > adv and route < nxt, "Main: _advance_to_next_level checks the ceremony before the next level")

	# --- map: input is locked, a tap skips (never opens a tile), one-shot ---
	_fresh(gs)
	_star_all_but_last(gs, tut_levels)
	gs.record_level_stars(tut_levels[19], 3, true)
	var map: Node = await _open_map(gs)
	_check(map.is_ceremony_active(), "map: ceremony starts when the map opens with a pending unlock")
	_check(map._selected_index == tut, "map: starts focused on the dimension we just finished")
	_check(gs.has_pending_dimension_unlock(), "map: still pending until the ceremony ends")
	var tile: Vector2 = map._positions[tut]
	var screen: Vector2 = map.get_viewport().get_canvas_transform() * tile
	var click := _press_event()
	click.position = screen
	map._unhandled_input(click)
	_check(not map.is_ceremony_active(), "map: a tap fast-forwards the ceremony")
	_check(not map._navigating and map._dive_progress == 0.0, "map: that tap did not open anything")
	_check(map._selected_index == 0 and gs.current_dimension_index == 0, "map: ends with Twinkle Drift highlighted and CURRENT")
	_check(not gs.has_pending_dimension_unlock(), "map: ceremony is consumed (one-shot)")
	map.queue_free()
	await process_frame
	map = await _open_map(gs)
	_check(not map.is_ceremony_active() and map._selected_index == 0, "map: reopening plays no second ceremony")
	map.queue_free()
	await process_frame

	# Full run, untouched: it plays itself out, locks input meanwhile, then re-enables it.
	_fresh(gs)
	for lv in tut_levels:
		gs.level_stars[lv.level_id] = 3
	for i in 59:
		gs.level_stars[d0[i].level_id] = 3
	gs.record_level_stars(d0[59], 3, true)
	map = await _open_map(gs)
	_check(map.is_ceremony_active() and map._selected_index == 0, "run: main ceremony starts on Twinkle Drift")
	var done := [false]
	map.ceremony_finished.connect(func(d: int) -> void: done[0] = (d == 1))
	var wheel := InputEventMouseButton.new()
	wheel.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel.pressed = true
	var zoom_before: float = map.camera.zoom.x
	map._unhandled_input(wheel)
	_check(map.is_ceremony_active() and is_equal_approx(map.camera.zoom.x, zoom_before), "run: wheel/zoom input is ignored while it plays")
	_check(not map._ceremony_revealed and map._enabled_blend(1) == 0.0, "run: new tile starts in the disabled styling")
	var t0 := Time.get_ticks_msec()
	while not done[0] and Time.get_ticks_msec() - t0 < 15000:
		await process_frame
	_check(done[0], "run: ceremony finishes by itself")
	var secs := float(Time.get_ticks_msec() - t0) / 1000.0
	_check(secs > 2.0 and secs < 6.0, "run: takes a few seconds (%.1fs)" % secs)
	_check(map._selected_index == 1 and gs.current_dimension_index == 1 and map._enabled_blend(1) == 1.0, "run: Dewfall Nebula highlighted, current and enabled")
	_check(not gs.has_pending_dimension_unlock(), "run: consumed")
	map.queue_free()
	await process_frame

	# Develop mode never plays one (and leaves the queue alone).
	_fresh(gs)
	_star_all_but_last(gs, tut_levels)
	gs.record_level_stars(tut_levels[19], 3, true)
	gs.develop_mode = true
	map = await _open_map(gs)
	_check(not map.is_ceremony_active(), "map: develop mode plays no ceremony")
	map.queue_free()
	await process_frame
	gs.develop_mode = false

	# --- cleanup ---
	gs.develop_mode = saved_develop
	_restore(gs.PROGRESS_PATH, progress_backup)
	_restore(gs.SETTINGS_PATH, settings_backup)
	gs._load_progress()
	print("dimension_unlock_checks: %d passed, %d failed" % [_passes, _fails])
	quit(1 if _fails > 0 else 0)
