extends Node

## Eight campaign dimensions plus Tutorial. Project levels come from levels_manifest.json
## (DirAccess can't list res:// inside Android APKs). Device drafts in user://
## are still merged for on-phone creator work until synced.

const PRIMARY_BLUE := Color(0.0, 0.28, 0.66, 1.0)

var SECTIONS: Array[Dictionary] = [
	## Dimension 1 is the root of the main path; Tutorial is a leading side branch.
	{
		"title_key": "UI_DIMENSION_1",
		"color": Color(0.0, 0.28, 0.66, 1.0),
		"background": "res://assets/backgrounds/section_1_fields.png",
		"parent": -1,
	},
	{
		"title_key": "UI_DIMENSION_2",
		"color": Color(0.12, 0.62, 0.48, 1.0),
		"background": "",
		"parent": 0,
	},
	{
		"title_key": "UI_DIMENSION_3",
		"color": Color(0.82, 0.28, 0.38, 1.0),
		"background": "",
		"parent": 1,
	},
	{
		"title_key": "UI_DIMENSION_4",
		"color": Color(0.72, 0.42, 0.95, 1.0),
		"background": "",
		"parent": 2,
	},
	{
		"title_key": "UI_DIMENSION_5",
		"color": Color(0.95, 0.55, 0.18, 1.0),
		"background": "",
		"parent": 3,
	},
	{
		"title_key": "UI_DIMENSION_6",
		"color": Color(0.15, 0.72, 0.85, 1.0),
		"background": "",
		"parent": 4,
	},
	{
		"title_key": "UI_DIMENSION_7",
		"color": Color(0.9, 0.72, 0.15, 1.0),
		"background": "",
		"parent": 5,
	},
	{
		## Reuses the The Maw title strings (UI_DIMENSION_10) and its red.
		"title_key": "UI_DIMENSION_10",
		"color": Color(0.72, 0.05, 0.08, 1.0),
		"background": "",
		"parent": 6,
	},
	## Tutorial sits at the bottom of the map; main dimensions climb upward from there.
	## Index 8 (was 10 when two empty stubs followed The Maw).
	{
		"title_key": "UI_DIMENSION_TUTORIAL",
		"color": Color(0.45, 0.78, 0.35, 1.0),
		"background": "",
		"parent": -1,
		"starts_unlocked": true,
		"side_branch": true,
	},
]

## Cached project levels grouped by dimension index.
var _project_levels_by_section: Array = []
## Merged list the map actually uses. Built at startup, and again after a
## developer-mode save. Published builds never rescan device drafts.
var _runtime_levels_by_section: Array = []
var _runtime_ready := false
## Packaged (APK) levels with a daily_date, gathered in the same scan as the map.
var _project_daily_levels: Array[LevelConfig] = []
const EXTRA_GROUPS_PATH := "res://resources/catalog/dimension_groups.json"
const EXTRA_DIMENSIONS_PATH := "res://resources/catalog/extra_dimensions.json"
## section_index (as string) -> Array of group_title_key strings created in audit.
var _extra_group_keys: Dictionary = {}
## title_key values shipped in SECTIONS, so extras can be saved separately.
var _builtin_dimension_keys: Dictionary = {}


func _ready() -> void:
	for section in SECTIONS:
		_builtin_dimension_keys[str(section.get("title_key", ""))] = true
	_load_extra_group_keys()
	_load_extra_dimensions()
	reload_levels()


func reload_levels() -> void:
	_reload_from_paths(CustomLevelStore.list_project_level_paths())


func reload_levels_as_exported() -> void:
	## LevelRegistry only — the same path list an exported APK uses.
	## Editor / headless `--path -s` checks otherwise disk-scan res:// and can
	## count levels that are not in the shipped registry.
	_reload_from_paths(CustomLevelStore.list_packaged_level_paths())


func _reload_from_paths(paths: PackedStringArray) -> void:
	if CustomLevelStore != null and CustomLevelStore.has_method("invalidate_project_index"):
		CustomLevelStore.invalidate_project_index()
	_project_levels_by_section.clear()
	_project_levels_by_section.resize(SECTIONS.size())
	for i in SECTIONS.size():
		var bucket: Array[LevelConfig] = []
		_project_levels_by_section[i] = bucket
	_project_daily_levels.clear()

	for path in paths:
		var level := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE) as LevelConfig
		if level == null:
			continue
		## Daily puzzles live in DailyCatalog, not on the dimension map.
		if DailyCatalog.is_daily_level(level):
			_project_daily_levels.append(level)
		if (
			DailyCatalog.is_daily_level(level)
			or level.section_index == DailyCatalog.SECTION_DAILY
			or level.section_index < 0
		):
			continue
		var index := clampi(level.section_index, 0, SECTIONS.size() - 1)
		(_project_levels_by_section[index] as Array).append(level)

	for i in SECTIONS.size():
		sort_levels_by_chapter(_project_levels_by_section[i] as Array)
	_rebuild_runtime_levels()
	DailyCatalog.invalidate_cache()


## Shipped levels only (never device drafts) for one dimension.
func get_project_section_levels(section_index: int) -> Array[LevelConfig]:
	var out: Array[LevelConfig] = []
	if section_index < 0 or section_index >= _project_levels_by_section.size():
		return out
	for level in _project_levels_by_section[section_index]:
		out.append(level as LevelConfig)
	return out


func get_project_daily_levels() -> Array[LevelConfig]:
	return _project_daily_levels.duplicate()


func refresh_runtime_levels() -> void:
	## Re-merge device drafts onto the packaged list without re-reading the APK.
	if _project_levels_by_section.is_empty():
		reload_levels()
		return
	_rebuild_runtime_levels()
	DailyCatalog.invalidate_cache()


## Test hook: apply an explicit draft map the same way a device would in
## develop mode. Production still goes through uses_dynamic_level_list().
func refresh_runtime_levels_with_overrides(overrides: Dictionary) -> void:
	if _project_levels_by_section.is_empty():
		reload_levels()
	_rebuild_runtime_levels_from(overrides, true)
	DailyCatalog.invalidate_cache()


func _rebuild_runtime_levels() -> void:
	var dynamic := CustomLevelStore != null and CustomLevelStore.uses_dynamic_level_list()
	var overrides: Dictionary = CustomLevelStore._user_levels_by_id() if dynamic else {}
	_rebuild_runtime_levels_from(overrides, dynamic)


func _rebuild_runtime_levels_from(overrides: Dictionary, apply_device_rules: bool) -> void:
	var packaged_ids: Dictionary = {}
	_runtime_levels_by_section.clear()
	_runtime_levels_by_section.resize(SECTIONS.size())
	for section_index in SECTIONS.size():
		var levels: Array[LevelConfig] = []
		for level in _project_levels_by_section[section_index]:
			var packaged := level as LevelConfig
			if packaged == null:
				continue
			if not packaged.level_id.strip_edges().is_empty():
				packaged_ids[packaged.level_id] = true
			## A user:// draft of a shipped id is a stale snapshot (old chapter,
			## sort, and often an old rating). Prefer the packaged level entirely
			## so campaign placement and final ratings win. Stars stay on level_id.
			if apply_device_rules and CustomLevelStore != null and CustomLevelStore.is_level_deleted(packaged.level_id):
				continue
			levels.append(packaged)
		_runtime_levels_by_section[section_index] = levels
	if apply_device_rules:
		for level_id in overrides.keys():
			if packaged_ids.has(level_id) or CustomLevelStore.is_level_deleted(level_id):
				continue
			var custom_level: LevelConfig = overrides[level_id]
			if custom_level == null:
				continue
			if (
				DailyCatalog.is_daily_level(custom_level)
				or custom_level.section_index == DailyCatalog.SECTION_DAILY
				or custom_level.section_index < 0
			):
				continue
			var index := clampi(custom_level.section_index, 0, SECTIONS.size() - 1)
			var bucket: Array[LevelConfig] = _runtime_levels_by_section[index]
			bucket.append(custom_level)
			_runtime_levels_by_section[index] = bucket
	for section_index in SECTIONS.size():
		sort_levels_by_chapter(_runtime_levels_by_section[section_index] as Array)
	_runtime_ready = true


## Keep each chapter contiguous. Order chapters by the earliest sort_index in
## that group, then order levels inside the chapter by sort_index.
func sort_levels_by_chapter(levels: Array) -> void:
	if levels.size() < 2:
		return
	var chapter_min: Dictionary = {}
	for item in levels:
		var level := item as LevelConfig
		if level == null:
			continue
		var key := level.group_title_key.strip_edges()
		if not chapter_min.has(key) or level.sort_index < int(chapter_min[key]):
			chapter_min[key] = level.sort_index
	levels.sort_custom(func(a: Variant, b: Variant) -> bool:
		var la := a as LevelConfig
		var lb := b as LevelConfig
		if la == null or lb == null:
			return false
		var ka := la.group_title_key.strip_edges()
		var kb := lb.group_title_key.strip_edges()
		if ka != kb:
			var ma := int(chapter_min.get(ka, la.sort_index))
			var mb := int(chapter_min.get(kb, lb.sort_index))
			if ma != mb:
				return ma < mb
			return ka < kb
		if la.sort_index != lb.sort_index:
			return la.sort_index < lb.sort_index
		return la.level_id < lb.level_id
	)


func get_dimension_count() -> int:
	return SECTIONS.size()


func get_dimension_color(section_index: int) -> Color:
	if section_index < 0 or section_index >= SECTIONS.size():
		return PRIMARY_BLUE
	return SECTIONS[section_index].get("color", PRIMARY_BLUE) as Color


func get_dimension_parent(section_index: int) -> int:
	if section_index < 0 or section_index >= SECTIONS.size():
		return -1
	return int(SECTIONS[section_index].get("parent", -1))


func get_dimension_title(section_index: int) -> String:
	if section_index < 0 or section_index >= SECTIONS.size():
		return ""
	return tr(str(SECTIONS[section_index].get("title_key", "")))


func is_dimension_side_branch(section_index: int) -> bool:
	## Side branches (e.g. Tutorial) sit off the main unlock path and never own CURRENT.
	if section_index < 0 or section_index >= SECTIONS.size():
		return false
	return bool(SECTIONS[section_index].get("side_branch", false))


func is_tutorial_dimension(section_index: int) -> bool:
	if section_index < 0 or section_index >= SECTIONS.size():
		return false
	return str(SECTIONS[section_index].get("title_key", "")) == "UI_DIMENSION_TUTORIAL"


func get_tutorial_section_index() -> int:
	for i in SECTIONS.size():
		if is_tutorial_dimension(i):
			return i
	return -1


func is_first_level_of_group(level: LevelConfig) -> bool:
	if level == null:
		return false
	var group := level.group_title_key.strip_edges()
	if group.is_empty():
		return false
	var context := find_level_context(level.level_id)
	if context.is_empty():
		return false
	var section_levels := get_section_levels(int(context.section_index))
	var index := int(context.level_index)
	for i in index:
		var earlier: LevelConfig = section_levels[i]
		if earlier != null and earlier.group_title_key.strip_edges() == group:
			return false
	return true


func is_dimension_unlocked(section_index: int) -> bool:
	if section_index < 0 or section_index >= SECTIONS.size():
		return false
	## Develop mode: any dimension that has at least one level is open; empty stubs stay locked.
	if GameSession.develop_mode:
		return not get_section_levels(section_index).is_empty()
	## Tutorial (and any other marked side branch) starts unlocked. The first
	## main dimension (Twinkle Drift) opens once the Tutorial dimension is
	## complete, so new players do the tutorial first. Each later main-path
	## dimension opens once EVERY level of the previous dimension (both
	## 30-level chapters, 60 levels) has a star.
	## Existing stars anywhere on the main path also keep Twinkle Drift open,
	## and existing stars in a dimension unlock it, so players upgrading from
	## builds where Twinkle Drift started open (or after a reshuffle) are not
	## locked out of a world they already started.
	var section: Dictionary = SECTIONS[section_index]
	if bool(section.get("starts_unlocked", false)):
		return true
	if dimension_has_progress(section_index):
		return true
	if section_index == 0:
		return is_tutorial_dimension_complete() or main_path_has_progress()
	return is_dimension_complete(section_index - 1)


func is_dimension_complete(section_index: int) -> bool:
	if section_index < 0 or section_index >= SECTIONS.size():
		return false
	var levels := get_section_levels(section_index)
	if levels.is_empty():
		## Stub dimensions can't be completed yet.
		return false
	for level in levels:
		if GameSession.get_level_stars(level.level_id) <= 0:
			return false
	return true


## First chapter in the sorted section (two subsections of 30 in the campaign).
## Not used by the unlock rule any more (that needs the whole previous dimension).
func get_first_subsection_levels(section_index: int) -> Array[LevelConfig]:
	var out: Array[LevelConfig] = []
	var levels := get_section_levels(section_index)
	if levels.is_empty():
		return out
	var key := levels[0].group_title_key.strip_edges()
	for level in levels:
		if level == null:
			continue
		if level.group_title_key.strip_edges() != key:
			break
		out.append(level)
	return out


func is_first_subsection_complete(section_index: int) -> bool:
	var first := get_first_subsection_levels(section_index)
	if first.is_empty():
		return false
	for level in first:
		if GameSession.get_level_stars(level.level_id) <= 0:
			return false
	return true


## True once every Tutorial level has at least one star.
func is_tutorial_dimension_complete() -> bool:
	var tutorial := get_tutorial_section_index()
	if tutorial < 0 or get_section_levels(tutorial).is_empty():
		## No tutorial shipped: nothing to gate behind.
		return true
	return is_dimension_complete(tutorial)


## True when any main-path (non side-branch) dimension has a starred level.
func main_path_has_progress() -> bool:
	for i in SECTIONS.size():
		if not is_dimension_side_branch(i) and dimension_has_progress(i):
			return true
	return false


func dimension_has_progress(section_index: int) -> bool:
	for level in get_section_levels(section_index):
		if level != null and GameSession.get_level_stars(level.level_id) > 0:
			return true
	return false


func is_dimension_perfect(section_index: int) -> bool:
	if not is_dimension_complete(section_index):
		return false
	for level in get_section_levels(section_index):
		if not GameSession.is_perfect_clear(level.level_id):
			return false
	return true


func get_section_background(section_index: int) -> String:
	if section_index < 0 or section_index >= SECTIONS.size():
		return ""
	var section: Dictionary = SECTIONS[section_index]
	return str(section.get("background", ""))


func get_level_label(level: LevelConfig) -> String:
	return get_level_label_for_locale(level, GameSession.locale)


func get_level_label_for_locale(level: LevelConfig, locale_code: String) -> String:
	if level == null:
		return ""
	var code := locale_code.strip_edges()
	if code.is_empty():
		code = GameSession.locale
	var localized := ""
	if level.locale_display_names.has(code):
		localized = str(level.locale_display_names[code]).strip_edges()
	if not localized.is_empty():
		return localized
	if not level.display_name.strip_edges().is_empty():
		return level.display_name.strip_edges()
	var key := level.level_name_key.strip_edges()
	if not key.is_empty():
		var translation := TranslationServer.get_translation_object(code)
		if translation != null:
			var msg := str(translation.get_message(key)).strip_edges()
			if not msg.is_empty() and msg != key:
				return msg
		return tr(key)
	return level.level_id


func list_group_title_keys(section_index: int) -> Array[String]:
	var seen: Dictionary = {}
	var keys: Array[String] = []
	for level in get_section_levels(section_index):
		if level == null:
			continue
		var key := level.group_title_key.strip_edges()
		if key.is_empty() or seen.has(key):
			continue
		seen[key] = true
		keys.append(key)
	for extra in extra_group_keys_for(section_index):
		if extra.is_empty() or seen.has(extra):
			continue
		seen[extra] = true
		keys.append(extra)
	keys.sort()
	return keys


func extra_group_keys_for(section_index: int) -> PackedStringArray:
	var packed: PackedStringArray = PackedStringArray()
	var raw: Variant = _extra_group_keys.get(str(section_index), [])
	if raw is PackedStringArray:
		return raw
	if raw is Array:
		for item in raw:
			packed.append(str(item).strip_edges())
	return packed


func register_dimension(title_key: String) -> Error:
	var key := title_key.strip_edges()
	if key.is_empty():
		return ERR_INVALID_PARAMETER
	if _dimension_key_taken(key):
		return ERR_ALREADY_EXISTS
	var parent := _last_main_dimension_index()
	SECTIONS.append({
		"title_key": key,
		"color": _color_for_extra_dimension(SECTIONS.size()),
		"background": "",
		"parent": parent,
	})
	var err := _save_extra_dimensions()
	if err != OK:
		SECTIONS.pop_back()
		return err
	reload_levels()
	return OK


func make_dimension_title_key(english_name: String) -> String:
	var slug := _slug_token(english_name)
	if slug.is_empty():
		slug = "CUSTOM"
	var base := "UI_DIMENSION_%s" % slug
	var candidate := base
	var n := 2
	while _dimension_key_taken(candidate):
		candidate = "%s_%d" % [base, n]
		n += 1
	return candidate


func _dimension_key_taken(key: String) -> bool:
	for section in SECTIONS:
		if str(section.get("title_key", "")) == key:
			return true
	return false


func _last_main_dimension_index() -> int:
	var last := 0
	for i in SECTIONS.size():
		if not is_dimension_side_branch(i):
			last = i
	return last


func _color_for_extra_dimension(index: int) -> Color:
	var palette: Array[Color] = [
		Color(0.42, 0.36, 0.82, 1.0),
		Color(0.18, 0.58, 0.42, 1.0),
		Color(0.78, 0.32, 0.48, 1.0),
		Color(0.22, 0.48, 0.72, 1.0),
		Color(0.72, 0.48, 0.18, 1.0),
	]
	return palette[posmod(index, palette.size())]


func _load_extra_dimensions() -> void:
	if not FileAccess.file_exists(EXTRA_DIMENSIONS_PATH):
		return
	var file := FileAccess.open(EXTRA_DIMENSIONS_PATH, FileAccess.READ)
	if file == null:
		return
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	file.close()
	if typeof(parsed) != TYPE_DICTIONARY:
		return
	var rows: Variant = (parsed as Dictionary).get("dimensions", [])
	if not rows is Array:
		return
	for row in rows:
		if not row is Dictionary:
			continue
		var key := str((row as Dictionary).get("title_key", "")).strip_edges()
		if key.is_empty() or _dimension_key_taken(key):
			continue
		var parent := int((row as Dictionary).get("parent", _last_main_dimension_index()))
		var color := Color.html(str((row as Dictionary).get("color", "6b5cd1")))
		SECTIONS.append({
			"title_key": key,
			"color": color,
			"background": "",
			"parent": parent,
		})


func _save_extra_dimensions() -> Error:
	var rows: Array = []
	for section in SECTIONS:
		var key := str(section.get("title_key", ""))
		if _builtin_dimension_keys.has(key):
			continue
		var color: Color = section.get("color", PRIMARY_BLUE)
		rows.append({
			"title_key": key,
			"color": color.to_html(false),
			"parent": int(section.get("parent", -1)),
		})
	var text := JSON.stringify({"dimensions": rows}, "\t")
	var abs_path := ProjectSettings.globalize_path(EXTRA_DIMENSIONS_PATH)
	DirAccess.make_dir_recursive_absolute(abs_path.get_base_dir())
	var file := FileAccess.open(abs_path, FileAccess.WRITE)
	if file == null:
		file = FileAccess.open(EXTRA_DIMENSIONS_PATH, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(text)
	file.close()
	return OK


func register_extra_group_key(section_index: int, group_key: String) -> Error:
	var key := group_key.strip_edges()
	if key.is_empty() or section_index < 0 or section_index >= SECTIONS.size():
		return ERR_INVALID_PARAMETER
	var bucket: PackedStringArray = extra_group_keys_for(section_index)
	if bucket.has(key):
		return OK
	bucket.append(key)
	_extra_group_keys[str(section_index)] = bucket
	return _save_extra_group_keys()


func _slug_token(english_name: String) -> String:
	var slug := ""
	var upper := english_name.strip_edges().to_upper()
	for i in upper.length():
		var ch := upper.substr(i, 1)
		var code := ch.unicode_at(0)
		if (code >= 65 and code <= 90) or (code >= 48 and code <= 57):
			slug += ch
		elif ch == " " or ch == "-" or ch == "_":
			if not slug.ends_with("_"):
				slug += "_"
	return slug.trim_prefix("_").trim_suffix("_")


func make_group_title_key(english_name: String) -> String:
	var slug := _slug_token(english_name)
	if slug.is_empty():
		slug = "SECTION"
	var base := "UI_GROUP_%s" % slug
	var candidate := base
	var n := 2
	while _group_key_taken(candidate):
		candidate = "%s_%d" % [base, n]
		n += 1
	return candidate


func _group_key_taken(key: String) -> bool:
	for i in SECTIONS.size():
		if extra_group_keys_for(i).has(key):
			return true
		for level in get_section_levels(i):
			if level != null and level.group_title_key.strip_edges() == key:
				return true
	return false


func _load_extra_group_keys() -> void:
	_extra_group_keys.clear()
	if not FileAccess.file_exists(EXTRA_GROUPS_PATH):
		return
	var file := FileAccess.open(EXTRA_GROUPS_PATH, FileAccess.READ)
	if file == null:
		return
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	file.close()
	if typeof(parsed) != TYPE_DICTIONARY:
		return
	var groups: Variant = (parsed as Dictionary).get("groups", {})
	if groups is Dictionary:
		_extra_group_keys = (groups as Dictionary).duplicate(true)


func _save_extra_group_keys() -> Error:
	var groups := {}
	for key in _extra_group_keys.keys():
		var values: Array = []
		for item in extra_group_keys_for(int(str(key))):
			values.append(str(item))
		groups[str(key)] = values
	var payload := {"groups": groups}
	var text := JSON.stringify(payload, "\t")
	var abs_path := ProjectSettings.globalize_path(EXTRA_GROUPS_PATH)
	DirAccess.make_dir_recursive_absolute(abs_path.get_base_dir())
	var file := FileAccess.open(abs_path, FileAccess.WRITE)
	if file == null:
		file = FileAccess.open(EXTRA_GROUPS_PATH, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(text)
	file.close()
	return OK


func get_section_levels(section_index: int) -> Array[LevelConfig]:
	var levels: Array[LevelConfig] = []
	if section_index < 0 or section_index >= SECTIONS.size():
		return levels
	if not _runtime_ready:
		reload_levels()
	return _runtime_levels_by_section[section_index]


func get_all_levels() -> Array[LevelConfig]:
	var levels: Array[LevelConfig] = []
	for section_index in SECTIONS.size():
		levels.append_array(get_section_levels(section_index))
	return levels


func find_level_context(level_id: String) -> Dictionary:
	for section_index in SECTIONS.size():
		var section_levels := get_section_levels(section_index)
		for level_index in section_levels.size():
			var level: LevelConfig = section_levels[level_index]
			if level.level_id == level_id:
				return {
					"section_index": section_index,
					"level_index": level_index,
					"level": level,
				}
	return {}


func get_next_level(current: LevelConfig) -> LevelConfig:
	if current == null:
		return null
	var context: Dictionary = find_level_context(current.level_id)
	if context.is_empty():
		return null
	var section_levels := get_section_levels(context.section_index)
	var next_index: int = context.level_index + 1
	if next_index < section_levels.size():
		return section_levels[next_index] as LevelConfig
	return null


func is_last_level_in_section(level: LevelConfig) -> bool:
	if level == null:
		return false
	var context: Dictionary = find_level_context(level.level_id)
	if context.is_empty():
		return false
	var section_levels := get_section_levels(context.section_index)
	return context.level_index == section_levels.size() - 1


func has_next_section(current: LevelConfig) -> bool:
	## True only when there is a real, playable level to move on to. An empty
	## stub dimension (no levels yet) or a locked one is not a "next section".
	return get_first_level_of_next_section(current) != null


func get_first_level_of_next_section(current: LevelConfig) -> LevelConfig:
	## First level of the next main-path dimension, or null when there isn't one
	## the player can actually play (end of content, empty stub, locked, or the
	## next slot is a side branch such as Tutorial).
	if current == null:
		return null
	var context: Dictionary = find_level_context(current.level_id)
	if context.is_empty():
		return null
	var section_index: int = int(context.section_index)
	if is_dimension_side_branch(section_index):
		return null
	var next_section_index: int = section_index + 1
	if next_section_index >= SECTIONS.size():
		return null
	if is_dimension_side_branch(next_section_index):
		return null
	if not is_dimension_unlocked(next_section_index):
		return null
	var section_levels := get_section_levels(next_section_index)
	if section_levels.is_empty():
		return null
	return section_levels[0] as LevelConfig


## Bottom → top map order: Tutorial first, then campaign dimensions 1 → 8.
func get_dimension_map_order() -> Array[int]:
	var order: Array[int] = []
	## Side branches that should lead the path (Tutorial) go first.
	for i in SECTIONS.size():
		if is_dimension_side_branch(i) and int(SECTIONS[i].get("parent", -1)) < 0:
			order.append(i)
	for i in SECTIONS.size():
		if not is_dimension_side_branch(i):
			order.append(i)
	## Any remaining side branches sit just before their parent.
	for i in SECTIONS.size():
		if not is_dimension_side_branch(i):
			continue
		if order.has(i):
			continue
		var parent_i := get_dimension_parent(i)
		var insert_at := order.find(parent_i)
		if insert_at >= 0:
			order.insert(insert_at, i)
		else:
			order.append(i)
	return order


func build_dimension_positions(step_distance: float = 280.0) -> Array[Vector2]:
	var count := SECTIONS.size()
	var positions: Array[Vector2] = []
	positions.resize(count)
	var order := get_dimension_map_order()
	for slot in order.size():
		var idx: int = order[slot]
		positions[idx] = Vector2(0.0, -step_distance * float(slot))
	return positions


## Level-select grid under a hub at the origin. 5 columns, rows grow +Y.
## Index 0 is top-left of the grid (under the hub).
func build_level_grid_positions(
	level_count: int,
	columns: int = 5,
	col_spacing: float = 100.0,
	row_spacing: float = 100.0,
	hub_gap: float = 160.0
) -> Array[Vector2]:
	var positions: Array[Vector2] = []
	var cols := maxi(columns, 1)
	for i in level_count:
		var col := i % cols
		var row := int(i / cols)
		var x := (float(col) - float(cols - 1) * 0.5) * col_spacing
		var y := hub_gap + float(row) * row_spacing
		positions.append(Vector2(x, y))
	return positions


## Group all levels of a chapter together, then lay out each chapter as a grid.
## headers: Array[{ "title_key": String, "position": Vector2 }]
func build_grouped_level_layout(
	levels: Array[LevelConfig],
	columns: int = 5,
	col_spacing: float = 100.0,
	row_spacing: float = 100.0,
	hub_gap: float = 160.0,
	group_gap: float = 56.0,
	header_clearance: float = 48.0
) -> Dictionary:
	var positions: Array[Vector2] = []
	var headers: Array = []
	var cols := maxi(columns, 1)
	var col := 0
	var row_y := hub_gap
	var prev_group := ""
	var first := true
	var clearance := maxf(header_clearance, 1.0)

	for level in levels:
		var group := level.group_title_key.strip_edges() if level != null else ""
		if first or group != prev_group:
			if not first:
				if col != 0:
					col = 0
					row_y += row_spacing
				row_y += group_gap
			if not group.is_empty():
				headers.append({
					"title_key": group,
					"position": Vector2(0.0, row_y - clearance),
				})
			prev_group = group
			first = false

		var x := (float(col) - float(cols - 1) * 0.5) * col_spacing
		positions.append(Vector2(x, row_y))
		col += 1
		if col >= cols:
			col = 0
			row_y += row_spacing

	return {"positions": positions, "headers": headers}