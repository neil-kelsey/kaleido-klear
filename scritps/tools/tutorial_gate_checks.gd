extends SceneTree

## Headless checks: new players must do the Tutorial dimension first. Run:
##   godot --headless --path . -s res://scritps/tools/tutorial_gate_checks.gd
## Fresh install and Settings > Reset progress: Tutorial is the only open
## dimension and the map's CURRENT. Finishing every Tutorial level opens
## Twinkle Drift. Existing players who already have stars on the main path
## (or finished the Tutorial) keep Twinkle Drift open. Restores user:// files.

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


func _write(path: String, text: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()


## Loads the real dimension map scene and returns the section index it marks CURRENT.
func _map_current(gs: Node) -> int:
	gs.pending_map_zoom_out = false
	## These checks are about CURRENT, not the unlock ceremony (dimension_unlock_checks covers it).
	gs.pending_dimension_unlocks.clear()
	var map: Node = load("res://scenes/ui/dimension_map.tscn").instantiate()
	root.add_child(map)
	await process_frame
	await process_frame
	var current: int = map._furthest_unlocked_dimension()
	var selected: int = map._selected_index
	map.queue_free()
	await process_frame
	return current if current == selected else -100 - selected


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var gs: Node = root.get_node("GameSession")
	var lc: Node = root.get_node("LevelCatalog")
	var progress_backup := _backup(gs.PROGRESS_PATH)
	var settings_backup := _backup(gs.SETTINGS_PATH)
	var saved_develop: bool = gs.develop_mode
	gs.develop_mode = false
	lc.reload_levels_as_exported()

	var tut: int = lc.get_tutorial_section_index()
	var tut_levels: Array = lc.get_section_levels(tut)
	var d0: Array = lc.get_section_levels(0)
	_check(tut == 8 and tut_levels.size() == 20, "Tutorial is section 8 with 20 levels (%d)" % tut_levels.size())

	# --- fresh install: no progress.json ---
	if FileAccess.file_exists(gs.PROGRESS_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(gs.PROGRESS_PATH))
	gs._load_progress()
	_check(gs.level_stars.is_empty(), "fresh install has no stars")
	_check(lc.is_dimension_unlocked(tut), "fresh: Tutorial is unlocked")
	_check(not lc.is_dimension_unlocked(0), "fresh: Twinkle Drift is locked")
	_check(not gs.is_level_unlocked(d0[0]), "fresh: Twinkle Drift level 1 is locked")
	_check(gs.is_level_unlocked(tut_levels[0]), "fresh: Tutorial level 1 is unlocked")
	var later_locked := true
	for i in range(1, 8):
		if lc.is_dimension_unlocked(i):
			later_locked = false
	_check(later_locked, "fresh: dimensions 3-9 on the map stay locked")
	_check(gs.current_dimension_index == tut, "fresh: saved map position is the Tutorial")
	_check(await _map_current(gs) == tut, "fresh: dimension map CURRENT is the Tutorial (1/9)")

	# --- partial tutorial does not open Twinkle Drift ---
	for i in tut_levels.size() - 1:
		gs.record_level_stars(tut_levels[i], 2)
	_check(not lc.is_dimension_unlocked(0), "Tutorial one level short: Twinkle Drift still locked")
	_check(await _map_current(gs) == tut, "Tutorial one level short: CURRENT still the Tutorial")

	# --- finishing the tutorial opens Twinkle Drift ---
	gs.record_level_stars(tut_levels[tut_levels.size() - 1], 1)
	_check(lc.is_dimension_unlocked(0), "Tutorial complete: Twinkle Drift unlocked")
	_check(gs.is_level_unlocked(d0[0]), "Tutorial complete: Twinkle Drift level 1 unlocked")
	_check(not gs.is_level_unlocked(d0[1]), "Tutorial complete: Twinkle Drift level 2 waits for level 1")
	_check(not lc.is_dimension_unlocked(1), "Tutorial complete: Dewfall Nebula still locked")
	_check(await _map_current(gs) == 0, "Tutorial complete: CURRENT is Twinkle Drift (2/9)")

	# --- order continues: ALL 60 levels of Twinkle Drift (both chapters) open Dewfall Nebula ---
	var first30: Array = lc.get_first_subsection_levels(0)
	for level in first30:
		gs.record_level_stars(level, 1)
	_check(not lc.is_dimension_unlocked(1), "Twinkle Drift first subsection complete: Dewfall Nebula still locked")
	var all_d0: Array = lc.get_section_levels(0)
	for i in all_d0.size() - 1:
		gs.record_level_stars(all_d0[i], 1)
	_check(not lc.is_dimension_unlocked(1), "Twinkle Drift one level short of 60: Dewfall Nebula still locked")
	gs.record_level_stars(all_d0[all_d0.size() - 1], 1)
	_check(lc.is_dimension_unlocked(1), "Twinkle Drift fully complete: Dewfall Nebula unlocked")
	_check(await _map_current(gs) == 1, "CURRENT moves on to Dewfall Nebula")

	# --- reset progress (then reset tutorials, as Neil did) ---
	gs.mark_tutorial_seen("basic_training_1")
	gs.reset_progress()
	gs.reset_tutorials()
	_check(not lc.is_dimension_unlocked(0), "after reset: Twinkle Drift locked")
	_check(lc.is_dimension_unlocked(tut), "after reset: Tutorial unlocked")
	_check(gs.current_dimension_index == tut, "after reset: saved map position is the Tutorial")
	_check(await _map_current(gs) == tut, "after reset: dimension map CURRENT is the Tutorial")
	gs._load_progress()
	_check(not lc.is_dimension_unlocked(0) and await _map_current(gs) == tut, "after reset + reload: still Tutorial first")

	# --- reset tutorials alone keeps real progress ---
	gs.level_stars.clear()
	gs.record_level_stars(d0[0], 3)
	gs.reset_tutorials()
	_check(lc.is_dimension_unlocked(0), "reset tutorials alone keeps Twinkle Drift open for a player with stars there")

	# --- upgrade: existing save that skipped the Tutorial but has main-path stars ---
	_write(gs.PROGRESS_PATH, JSON.stringify({
		"level_stars": {d0[3].level_id: 2},
		"current_dimension_index": 0,
	}))
	gs._load_progress()
	_check(lc.is_dimension_unlocked(0), "upgrade, skipped Tutorial with Twinkle Drift stars: Twinkle Drift stays open")
	_check(gs.is_level_unlocked(d0[3]) and gs.is_level_unlocked(d0[4]), "upgrade: starred level and the next stay reachable")
	_check(await _map_current(gs) == 0, "upgrade: CURRENT stays Twinkle Drift")

	var d5: Array = lc.get_section_levels(5)
	_write(gs.PROGRESS_PATH, JSON.stringify({
		"level_stars": {d5[2].level_id: 1},
		"current_dimension_index": 5,
	}))
	gs._load_progress()
	_check(lc.is_dimension_unlocked(0) and lc.is_dimension_unlocked(5), "upgrade, stars only in Glass Tempest: Twinkle Drift and Glass Tempest stay open")

	# --- upgrade: finished the Tutorial, no main-path stars yet ---
	var all_tut := {}
	for level in tut_levels:
		all_tut[level.level_id] = 3
	_write(gs.PROGRESS_PATH, JSON.stringify({"level_stars": all_tut, "current_dimension_index": tut}))
	gs._load_progress()
	_check(lc.is_dimension_unlocked(0), "upgrade, Tutorial finished: Twinkle Drift open")
	_check(await _map_current(gs) == 0, "upgrade, Tutorial finished: CURRENT is Twinkle Drift")

	# --- upgrade: old save with no stars at all behaves like a fresh install ---
	_write(gs.PROGRESS_PATH, JSON.stringify({"level_stars": {}, "current_dimension_index": 0}))
	gs._load_progress()
	_check(not lc.is_dimension_unlocked(0), "upgrade, old save with no stars: Twinkle Drift locked")
	_check(await _map_current(gs) == tut, "upgrade, old save with no stars: CURRENT is the Tutorial")

	# --- cleanup ---
	gs.develop_mode = saved_develop
	_restore(gs.PROGRESS_PATH, progress_backup)
	_restore(gs.SETTINGS_PATH, settings_backup)
	gs._load_progress()
	print("tutorial_gate_checks: %d passed, %d failed" % [_passes, _fails])
	quit(1 if _fails > 0 else 0)
