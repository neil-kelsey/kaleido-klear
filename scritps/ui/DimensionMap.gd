extends Node2D

## Dimension progression map over a baked planisphere strip background.

const MAIN_MENU_SCENE := "res://scenes/ui/main_menu.tscn"
const DIMENSION_LEVELS_SCENE := "res://scenes/ui/dimension_levels.tscn"
const STAR_CHART_PATH := "res://assets/backgrounds/dimension_star_chart.jpg"
## Must match StarChartBaker.STRIP_WORLD (bake crop alignment).
const STRIP_WORLD := Rect2(-560, -3600, 1120, 4300)

const ZOOM_MIN := 0.75
const ZOOM_MAX := 5.5
const WHEEL_ZOOM_STEP := 0.15
const PINCH_ZOOM_SENSITIVITY := 1.0
const INTRO_ZOOM_START := 1.15
const INTRO_ZOOM_END := 2.35
const INTRO_ZOOM_DURATION := 1.15

const DIAMOND_SIZE := 108.0
const PATH_DIAMOND_SIZE := 48.0
const PATH_MARKER_HIT := 36.0
const TITLE_FONT_FOCUSED := 18
## Focused diamond sits slightly below centre so its title fits and a neighbour marker shows above and below.
const FRAME_Y_BIAS := 52.0
const LINE_WIDTH := 1.8
const DASH_LEN := 14.0
const GAP_LEN := 10.0

const CHART_BG := Color(0.97, 0.97, 0.985, 1.0)
const STAR_COLOR := Color(0.18, 0.28, 0.48, 0.85)
const MAP_FONT := preload("res://assets/fonts/Quicksand-Medium.ttf")

## Pan coast: higher friction = snappier stop; stop speed is world-units/sec.
const PAN_FRICTION := 7.5
const PAN_STOP_SPEED := 12.0
const PAN_MAX_SPEED := 4200.0
const FOCUS_DURATION := 0.45
const DIVE_DURATION := 1.05
const DIVE_ZOOM_MULT := 5.5
const DIVE_WHITE_HOLD := 0.14
## Ignore a second click that arrives in the same press (mouse + emulated touch).
const CLICK_DEBOUNCE_MS := 120

const NEBULA_BRIGHT_SELECTED := 1.0
const NEBULA_BRIGHT_WASHED := 1.22
const NEBULA_WASH_OUT := 0.82
const NEBULA_WASHED_MODULATE := Color(1.0, 1.0, 1.02, 0.68)
const WASHED_RIM := Color(0.82, 0.84, 0.88, 0.38)
const ENABLED_RIM := Color(1, 1, 1, 0.45)

const ConfettiBurst := preload("res://scritps/ui/ConfettiBurst.gd")

## New-dimension unlock ceremony (total ~3.3 s): hold on the previous dimension,
## ease up the path to the new one, open its lock, then fade it from the
## disabled to the enabled look under a confetti burst.
const CEREMONY_HOLD := 0.35
const CEREMONY_SCROLL := 1.2
const CEREMONY_SWAP := 0.35
const CEREMONY_BEAT := 0.15
const CEREMONY_LOCK_OPEN := 0.55
const CEREMONY_STYLE := 0.6
const CEREMONY_SETTLE := 0.35
const CEREMONY_POP := 0.12
const CEREMONY_CONFETTI_BURST := 70
const CEREMONY_CONFETTI_SPARKLES := 24

signal ceremony_finished(dimension: int)

@onready var camera: Camera2D = $Camera2D
@onready var back_button: CircleBackButton = %BackButton

var _positions: Array[Vector2] = []
var _star_chart_tex: Texture2D
var _map_font: Font
var _intro_tween: Tween
var _focus_tween: Tween
var _intro_playing := false
var _panning := false
var _pan_pointer_id := -1
var _edge_back := EdgeBack.new()
var _pan_velocity := Vector2.ZERO
var _selected_index: int = 0
var _pinch_active := false
var _pinch_touches: Dictionary = {} # index -> screen position
var _pinch_start_distance := 0.0
var _pinch_start_zoom := 1.0
var _pinch_last_midpoint := Vector2.ZERO
var _intro_focus_index: int = 0
var _navigating := false
var _nebula_effects: Array[NebulaEffect] = []
var _chart_sprite: Sprite2D
var _map_order: Array[int] = []
var _dive_tween: Tween
var _dive_progress := 0.0
var _dive_index := -1
var _white_fade: ColorRect
var _path_hint: Label
var _last_select_msec := 0

var _ceremony_active := false
var _ceremony_from := -1
var _ceremony_to := -1
var _ceremony_revealed := false
var _ceremony_lock_t := 0.0
var _ceremony_style_t := 0.0
var _ceremony_swap_t := 0.0
var _ceremony_tween: Tween
var _confetti_canvas: _ConfettiCanvas


func _ready() -> void:
	_map_font = MAP_FONT
	_map_order = LevelCatalog.get_dimension_map_order()
	_positions = LevelCatalog.build_dimension_positions(168.0)
	_setup_ceremony_plan()
	_star_chart_tex = load(STAR_CHART_PATH) as Texture2D
	if _star_chart_tex == null:
		push_warning("Missing baked star chart at %s — run bake_star_chart.gd" % STAR_CHART_PATH)
	## Title-screen entry always frames furthest main-path progress, not the last
	## diamond visited (Tutorial only owns CURRENT until Twinkle Drift opens).
	if _ceremony_active:
		## The ceremony frames the dimension we just finished and moves on itself.
		_selected_index = _ceremony_from
	else:
		if not GameSession.pending_map_zoom_out:
			GameSession.set_current_dimension(_focus_dimension_index())
		elif not LevelCatalog.is_dimension_unlocked(GameSession.current_dimension_index):
			GameSession.set_current_dimension(_focus_dimension_index())
		_selected_index = _focus_dimension_index() if not GameSession.pending_map_zoom_out else clampi(
			GameSession.current_dimension_index, 0, maxi(_positions.size() - 1, 0)
		)
	_ensure_chart_sprite()
	_ensure_nebula_effects()
	_sync_nebulas()
	_ensure_path_hint()
	_ensure_white_fade()
	camera.make_current()
	back_button.pressed.connect(_on_back_pressed)
	get_viewport().size_changed.connect(_clamp_camera_to_strip)
	queue_redraw()
	var zoom_out := GameSession.pending_map_zoom_out and not _ceremony_active
	if _ceremony_active:
		camera.zoom = Vector2(INTRO_ZOOM_END, INTRO_ZOOM_END)
		camera.position = _camera_pos_to_frame_dimension(_ceremony_from)
		_clamp_camera_to_strip()
	if zoom_out:
		## Cover the first frame so the map doesn't flash before the reverse dive.
		if _white_fade != null:
			_white_fade.color = Color(1, 1, 1, 1)
		GameSession.set_scene_wipe(Color(1, 1, 1, 1))
		var idx := clampi(GameSession.current_dimension_index, 0, maxi(_positions.size() - 1, 0))
		_selected_index = idx
		var z_close := INTRO_ZOOM_END * DIVE_ZOOM_MULT
		camera.zoom = Vector2(z_close, z_close)
		if idx < _positions.size():
			camera.position = _positions[idx]
	await get_tree().process_frame
	if _ceremony_active:
		## Arriving from the level list's back button leaves a white wipe up.
		GameSession.consume_map_zoom_out()
		GameSession.fade_scene_wipe_out(0.3)
		_play_ceremony()
	elif GameSession.consume_map_zoom_out():
		_play_exit_zoom_out()
	else:
		_clamp_camera_to_strip()
		_play_intro()


func _ensure_path_hint() -> void:
	if _path_hint != null and is_instance_valid(_path_hint):
		_sync_path_hint()
		return
	var root := get_node_or_null("UI/Root") as Control
	if root == null:
		return
	_path_hint = Label.new()
	_path_hint.name = "PathHint"
	_path_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_path_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_path_hint.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	_path_hint.offset_left = -120.0
	_path_hint.offset_right = 120.0
	_path_hint.offset_top = -92.0
	_path_hint.offset_bottom = -58.0
	_path_hint.add_theme_font_override("font", MAP_FONT)
	_path_hint.add_theme_font_size_override("font_size", 18)
	_path_hint.add_theme_color_override("font_color", Color(0.22, 0.28, 0.42, 0.45))
	root.add_child(_path_hint)
	_sync_path_hint()


func _sync_path_hint() -> void:
	if _path_hint == null:
		return
	var slot := _map_order.find(_selected_index)
	var total := _map_order.size()
	if slot < 0 or total <= 0:
		_path_hint.text = ""
		return
	_path_hint.text = "%d / %d" % [slot + 1, total]


func _ensure_white_fade() -> void:
	if _white_fade != null and is_instance_valid(_white_fade):
		return
	var root := get_node_or_null("UI/Root") as Control
	if root == null:
		return
	_white_fade = ColorRect.new()
	_white_fade.name = "WhiteFade"
	_white_fade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_white_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_white_fade.color = Color(1, 1, 1, 0)
	root.add_child(_white_fade)

func _ensure_chart_sprite() -> void:
	## Chart sits behind nebula fills so diamond centres can use the CTA nebula look.
	if _chart_sprite != null and is_instance_valid(_chart_sprite):
		return
	_chart_sprite = Sprite2D.new()
	_chart_sprite.z_index = -10
	_chart_sprite.centered = true
	_chart_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	_chart_sprite.position = STRIP_WORLD.get_center()
	if _star_chart_tex != null:
		_chart_sprite.texture = _star_chart_tex
		var tex_size := _star_chart_tex.get_size()
		if tex_size.x > 0.0 and tex_size.y > 0.0:
			_chart_sprite.scale = Vector2(
				STRIP_WORLD.size.x / tex_size.x,
				STRIP_WORLD.size.y / tex_size.y
			)
	add_child(_chart_sprite)


func _ensure_nebula_effects() -> void:
	while _nebula_effects.size() < _positions.size():
		_nebula_effects.append(NebulaEffect.attach_diamond(self))
	while _nebula_effects.size() > _positions.size():
		var extra: NebulaEffect = _nebula_effects.pop_back()
		extra.queue_free()


func _sync_nebulas() -> void:
	_ensure_nebula_effects()
	_sync_back_accent()
	for i in _nebula_effects.size():
		var fx := _nebula_effects[i]
		if i >= _positions.size():
			fx.visible = false
			continue
		var enabled := _nebula_blend(i)
		fx.visible = true
		var dsize := _tile_size(i)
		if enabled > 0.0:
			fx.configure_diamond(
				_positions[i],
				dsize,
				lerpf(NEBULA_BRIGHT_WASHED, NEBULA_BRIGHT_SELECTED, enabled),
				true,
				NEBULA_WASHED_MODULATE.lerp(Color.WHITE, enabled),
				lerpf(NEBULA_WASH_OUT, 0.0, enabled)
			)
		else:
			fx.configure_diamond(
				_positions[i],
				dsize,
				NEBULA_BRIGHT_WASHED,
				false,
				NEBULA_WASHED_MODULATE,
				NEBULA_WASH_OUT
			)


func _sync_back_accent() -> void:
	if back_button == null:
		return
	var idx := clampi(_selected_index, 0, LevelCatalog.get_dimension_count() - 1)
	back_button.accent_color = LevelCatalog.get_dimension_color(idx)


func _play_intro() -> void:
	_intro_playing = true
	_intro_focus_index = _focus_dimension_index()
	camera.zoom = Vector2(INTRO_ZOOM_START, INTRO_ZOOM_START)
	camera.position = _camera_pos_to_frame_dimension(_intro_focus_index)
	_clamp_camera_to_strip()
	if _intro_tween:
		_intro_tween.kill()
	_intro_tween = create_tween()
	_intro_tween.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_intro_tween.tween_method(_set_intro_zoom, INTRO_ZOOM_START, INTRO_ZOOM_END, INTRO_ZOOM_DURATION)
	_intro_tween.tween_callback(func(): _intro_playing = false)


func _interrupt_intro() -> void:
	## Entry zoom is cosmetic — don't eat taps while it finishes.
	if not _intro_playing or _navigating:
		return
	_intro_playing = false
	if _intro_tween:
		_intro_tween.kill()
		_intro_tween = null


func _play_exit_zoom_out() -> void:
	## Reverse of the enter dive: start inside the diamond, fade from white, zoom out.
	_intro_playing = true
	_navigating = true
	var index := clampi(GameSession.current_dimension_index, 0, maxi(_positions.size() - 1, 0))
	_selected_index = index
	_sync_nebulas()
	_sync_path_hint()
	queue_redraw()

	var z_close := INTRO_ZOOM_END * DIVE_ZOOM_MULT
	var z_open := INTRO_ZOOM_END
	var target: Vector2 = _positions[index]
	camera.zoom = Vector2(z_close, z_close)
	camera.position = target
	if _white_fade != null:
		_white_fade.color = Color(1, 1, 1, 1)
	GameSession.set_scene_wipe(Color(1, 1, 1, 1))

	if _intro_tween:
		_intro_tween.kill()
	if _dive_tween:
		_dive_tween.kill()
	_dive_tween = create_tween()
	_dive_tween.set_trans(Tween.TRANS_QUART).set_ease(Tween.EASE_OUT)
	_dive_tween.tween_method(
		func(t: float) -> void: _update_zoom_out(t, z_close, z_open, index, target),
		0.0,
		1.0,
		DIVE_DURATION
	)
	_dive_tween.tween_callback(func() -> void:
		_intro_playing = false
		_navigating = false
		_dive_progress = 0.0
		if _white_fade != null:
			_white_fade.color = Color(1, 1, 1, 0)
		GameSession.set_scene_wipe(Color(1, 1, 1, 0))
		camera.zoom = Vector2(z_open, z_open)
		camera.position = _camera_pos_to_frame_dimension(index)
		_clamp_camera_to_strip()
	)


func _update_zoom_out(t: float, z_close: float, z_open: float, index: int, target: Vector2) -> void:
	## Ease-out already from tween; square-root so the first frames peel away from white.
	var ease_t := sqrt(t)
	_dive_progress = 1.0 - t
	var z := lerpf(z_close, z_open, ease_t)
	camera.zoom = Vector2(z, z)
	var framed := _camera_pos_to_frame_dimension(index)
	## Start centred on the diamond; stay centred while zooming out to map scale.
	camera.position = target.lerp(framed, ease_t)
	if _white_fade != null:
		var fade := 1.0 - smoothstep(0.0, 0.45, t)
		_white_fade.color = Color(1, 1, 1, fade)
		GameSession.sync_scene_wipe(Color(1, 1, 1, fade))



func _focus_dimension_index() -> int:
	## CURRENT = furthest unlocked main-path dimension. Side branches never win.
	return _furthest_unlocked_dimension()


func _set_intro_zoom(z: float) -> void:
	camera.zoom = Vector2(z, z)
	## Re-frame while zooming so the diamond stays centred.
	camera.position = _camera_pos_to_frame_dimension(_intro_focus_index)
	_clamp_camera_to_strip()


func _camera_pos_to_frame_dimension(index: int) -> Vector2:
	## Centre the diamond, with a slight downward bias so the title above
	## the neighbour above still fits on screen.
	if index < 0 or index >= _positions.size():
		return Vector2.ZERO
	return _positions[index] + Vector2(0.0, FRAME_Y_BIAS)


func _world_mouse() -> Vector2:
	return _screen_to_world(get_viewport().get_mouse_position())


func _screen_to_world(screen_pos: Vector2) -> Vector2:
	return get_viewport().get_canvas_transform().affine_inverse() * screen_pos


func _min_zoom_to_cover_strip() -> float:
	## Zoom out no further than the star chart filling the viewport.
	var vp := get_viewport_rect().size
	if STRIP_WORLD.size.x <= 0.0 or STRIP_WORLD.size.y <= 0.0:
		return ZOOM_MIN
	return maxf(vp.x / STRIP_WORLD.size.x, vp.y / STRIP_WORLD.size.y)


func _clamp_camera_to_strip() -> void:
	## Keep the view inside STRIP_WORLD so the plain fill outside never shows.
	var vp := get_viewport_rect().size
	var z := maxf(camera.zoom.x, 0.001)
	var cover := _min_zoom_to_cover_strip()
	if z < cover:
		z = cover
		camera.zoom = Vector2(z, z)
	var half := vp / (2.0 * z)
	var b := STRIP_WORLD
	var min_pos := b.position + half
	var max_pos := b.end - half
	var pos := camera.position
	if min_pos.x > max_pos.x:
		pos.x = b.get_center().x
	else:
		pos.x = clampf(pos.x, min_pos.x, max_pos.x)
	if min_pos.y > max_pos.y:
		pos.y = b.get_center().y
	else:
		pos.y = clampf(pos.y, min_pos.y, max_pos.y)
	camera.position = pos


func _process(delta: float) -> void:
	if _intro_playing or _panning or _ceremony_active:
		return
	if _pan_velocity.length_squared() < PAN_STOP_SPEED * PAN_STOP_SPEED:
		_pan_velocity = Vector2.ZERO
		set_process(false)
		return
	var intended := camera.position + _pan_velocity * delta
	camera.position = intended
	_clamp_camera_to_strip()
	if absf(camera.position.x - intended.x) > 0.01:
		_pan_velocity.x = 0.0
	if absf(camera.position.y - intended.y) > 0.01:
		_pan_velocity.y = 0.0
	_pan_velocity *= exp(-PAN_FRICTION * delta)


func _apply_pan_delta(screen_delta: Vector2, record_velocity: bool = true) -> void:
	var world_delta := -screen_delta / camera.zoom.x
	camera.position += world_delta
	_clamp_camera_to_strip()
	if not record_velocity:
		_pan_velocity = Vector2.ZERO
		return
	var dt := maxf(get_process_delta_time(), 0.0001)
	var sample := (world_delta / dt).limit_length(PAN_MAX_SPEED)
	_pan_velocity = _pan_velocity.lerp(sample, 0.55)
	set_process(true)


func _draw() -> void:
	## Background chart is a Sprite2D behind nebula fills.
	if _star_chart_tex == null:
		draw_rect(STRIP_WORLD, CHART_BG, true)
	## Connect consecutive diamonds on the vertical path (bottom → top).
	for slot in range(1, _map_order.size()):
		var from_i: int = _map_order[slot - 1]
		var to_i: int = _map_order[slot]
		var from_c: Vector2 = _positions[from_i]
		var to_c: Vector2 = _positions[to_i]
		var from_p := _path_edge_point(from_c, to_c, from_i)
		var to_p := _path_edge_point(to_c, from_c, to_i)
		var col := LevelCatalog.get_dimension_color(to_i)
		if _dim_open_visual(to_i):
			draw_line(from_p, to_p, col, LINE_WIDTH, true)
		else:
			_draw_dashed_line(from_p, to_p, col.lightened(0.15), LINE_WIDTH)

	var progress := _furthest_unlocked_dimension()
	_sync_nebulas()
	for i in _positions.size():
		var pos: Vector2 = _positions[i]
		var theme := LevelCatalog.get_dimension_color(i)
		var enabled := _enabled_blend(i)
		var is_progress := i == progress
		var is_big := _is_big(i)
		if is_big:
			_draw_diamond(pos, _tile_size(i), theme, is_progress, true, enabled)
			_draw_dimension_label(pos, i, theme)
			if LevelCatalog.is_dimension_complete(i):
				if LevelCatalog.is_dimension_perfect(i):
					FaVector.draw_award_star(self, pos, DIAMOND_SIZE * 0.18)
				else:
					FaVector.draw_check(self, pos, DIAMOND_SIZE * 0.30)
			if is_progress:
				_draw_current_badge(pos, DIAMOND_SIZE, theme)
		else:
			_draw_path_diamond(pos, i, theme, enabled)
		if _ceremony_active and i == _ceremony_to:
			_draw_ceremony_lock(pos, _tile_size(i))


func _furthest_unlocked_dimension() -> int:
	## Highest unlocked dimension on the main path (excludes Tutorial / side branches).
	## Before Twinkle Drift opens (fresh install, or after Reset progress, until
	## the Tutorial dimension is finished) CURRENT is the Tutorial.
	var best := -1
	for i in _positions.size():
		if LevelCatalog.is_dimension_side_branch(i):
			continue
		if _dim_open_visual(i):
			best = i
	if best < 0:
		var tutorial := LevelCatalog.get_tutorial_section_index()
		return tutorial if tutorial >= 0 else 0
	return best


func _path_marker_radius(index: int) -> float:
	return _tile_size(index) * 0.5


func _path_edge_point(center: Vector2, toward: Vector2, index: int) -> Vector2:
	return _diamond_edge_point(center, toward, _path_marker_radius(index) * 2.0)


func _diamond_edge_point(center: Vector2, toward: Vector2, size: float) -> Vector2:
	var dir := toward - center
	if dir.length_squared() < 0.0001:
		return center
	dir = dir.normalized()
	var half := size * 0.5 + LINE_WIDTH * 0.5 + 1.0
	var t := half / (absf(dir.x) + absf(dir.y))
	return center + dir * t


func _diamond_points(center: Vector2, size: float) -> PackedVector2Array:
	var half := size * 0.5
	return PackedVector2Array([
		center + Vector2(0, -half),
		center + Vector2(half, 0),
		center + Vector2(0, half),
		center + Vector2(-half, 0),
	])


func _draw_diamond(
	center: Vector2,
	size: float,
	theme: Color,
	_is_progress: bool,
	is_selected: bool,
	enabled: float
) -> void:
	if is_selected:
		NebulaEffect.draw_selection_glow(self, center, size, theme)

	var pts := _diamond_points(center, size)
	var rim := WASHED_RIM.lerp(ENABLED_RIM, enabled)
	draw_polyline(pts + PackedVector2Array([pts[0]]), rim, 1.5, true)

	if enabled <= 0.0 and not _is_ceremony_tile_at(center):
		FaVector.draw_lock(self, center, size * 0.34)


func _draw_path_diamond(center: Vector2, index: int, theme: Color, enabled: float) -> void:
	var size := _tile_size(index)
	var pts := _diamond_points(center, size)
	var outline := pts + PackedVector2Array([pts[0]])
	var rim := Color(theme.r, theme.g, theme.b, lerpf(0.75, 0.92, enabled))
	draw_polyline(outline, rim, lerpf(1.6, 1.8, enabled), true)
	if enabled <= 0.0:
		if not (_ceremony_active and index == _ceremony_to):
			FaVector.draw_lock(self, center, size * 0.34)
	elif LevelCatalog.is_dimension_perfect(index):
		FaVector.draw_award_star(self, center, size * 0.18)
	elif LevelCatalog.is_dimension_complete(index):
		FaVector.draw_check(self, center, size * 0.30)


func _draw_current_badge(diamond_center: Vector2, diamond_size: float, theme: Color) -> void:
	var label := tr("UI_CURRENT").to_upper()
	var font := _map_font
	## Badge size stays as before (font 10 + padding); type is smaller and centered.
	var layout_size := 10
	var text_layout := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, layout_size)
	var pad_x := 7.0
	var pad_y := 2.5
	var badge_size := Vector2(text_layout.x + pad_x * 2.0, text_layout.y + pad_y * 2.0)
	var font_size := 7
	var badge_pos := diamond_center + Vector2(-badge_size.x * 0.5, diamond_size * 0.5 + 12.0)
	var radius := badge_size.y * 0.5
	var col := theme
	## Pill: flat middle + round end caps (full rect would leave square corners).
	if badge_size.x > radius * 2.0:
		draw_rect(Rect2(badge_pos.x + radius, badge_pos.y, badge_size.x - radius * 2.0, badge_size.y), col, true)
	draw_circle(badge_pos + Vector2(radius, radius), radius, col)
	draw_circle(badge_pos + Vector2(badge_size.x - radius, radius), radius, col)
	var text_size := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
	var text_pos := Vector2(
		badge_pos.x + (badge_size.x - text_size.x) * 0.5,
		badge_pos.y + (badge_size.y + font.get_ascent(font_size) - font.get_descent(font_size)) * 0.5
	)
	draw_string(font, text_pos, label, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, Color.WHITE)


func _draw_dimension_label(center: Vector2, index: int, theme: Color) -> void:
	var title := LevelCatalog.get_dimension_title(index)
	var metrics := DiamondTitleBadge.measure(title, TITLE_FONT_FOCUSED)
	var badge_c := center + Vector2(0.0, -DIAMOND_SIZE * 0.5 - 10.0 - metrics.h * 0.5)
	DiamondTitleBadge.draw_on(self, badge_c, title, theme, TITLE_FONT_FOCUSED, false, true)


func _draw_dashed_line(from_p: Vector2, to_p: Vector2, color: Color, width: float) -> void:
	var delta := to_p - from_p
	var length := delta.length()
	if length < 1.0:
		return
	var dir := delta / length
	var drawn := 0.0
	var draw_on := true
	while drawn < length:
		var seg := DASH_LEN if draw_on else GAP_LEN
		var a := from_p + dir * drawn
		var b := from_p + dir * minf(drawn + seg, length)
		if draw_on:
			draw_line(a, b, color, width, true)
		drawn += seg
		draw_on = not draw_on


func _unhandled_input(event: InputEvent) -> void:
	if _ceremony_active:
		## Input is locked while the unlock ceremony plays; a tap fast-forwards it
		## to the end state and never reaches a tile.
		if _is_press_event(event):
			_skip_ceremony()
		_mark_input_handled()
		return
	if _navigating or _dive_progress > 0.0:
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			_interrupt_intro()
			_zoom_at_screen_point(mb.position, camera.zoom.x + WHEEL_ZOOM_STEP)
			_mark_input_handled()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_interrupt_intro()
			_zoom_at_screen_point(mb.position, camera.zoom.x - WHEEL_ZOOM_STEP)
			_mark_input_handled()
		elif mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				_pan_velocity = Vector2.ZERO
				var hit := _hit_dimension(_world_mouse())
				if hit >= 0:
					_mark_input_handled()
					_on_dimension_clicked(hit)
				else:
					_begin_pan(-1)
			else:
				_end_pan()
	elif event is InputEventMouseMotion and _panning and not _pinch_active:
		var motion := event as InputEventMouseMotion
		_apply_pan_delta(motion.relative)
		_mark_input_handled()
	elif event is InputEventScreenTouch:
		if _handle_pinch_touch(event as InputEventScreenTouch):
			_mark_input_handled()
	elif event is InputEventScreenDrag:
		if _handle_pinch_drag(event as InputEventScreenDrag):
			_mark_input_handled()


func _mark_input_handled() -> void:
	var viewport := get_viewport()
	if viewport:
		viewport.set_input_as_handled()


func _handle_pinch_touch(event: InputEventScreenTouch) -> bool:
	if event.pressed:
		_pinch_touches[event.index] = event.position
		_pan_velocity = Vector2.ZERO
		if _pinch_touches.size() >= 2:
			_end_pan()
			_edge_back.cancel()
			_begin_pinch()
			return true
		var hit := _hit_dimension(_screen_to_world(event.position))
		if hit >= 0:
			_on_dimension_clicked(hit)
			return true
		if _edge_back.try_begin(event.index, event.position, get_viewport_rect().size.x):
			return true
		_begin_pan(event.index)
		return true

	_pinch_touches.erase(event.index)
	if _pinch_touches.size() < 2:
		_pinch_active = false
	if _edge_back.owns(event.index):
		var go_back := _edge_back.release(event.index)
		if go_back:
			BackRouter.request_back()
	if _pan_pointer_id == event.index:
		_end_pan()
	return false


func _handle_pinch_drag(event: InputEventScreenDrag) -> bool:
	if _pinch_touches.has(event.index):
		_pinch_touches[event.index] = event.position
	if _pinch_touches.size() >= 2:
		if not _pinch_active:
			_end_pan()
			_edge_back.cancel()
			_begin_pinch()
		_update_pinch()
		return true
	if _edge_back.watching(event.index):
		if _edge_back.drag(event.index, event.position):
			_begin_pan(event.index)
		return true
	if _pinch_touches.has(event.index) or _panning:
		if not _panning:
			_begin_pan(event.index)
		_apply_pan_delta(event.relative)
		return true
	return false


func _begin_pan(pointer_id: int) -> void:
	_interrupt_intro()
	_panning = true
	_pan_pointer_id = pointer_id
	_pan_velocity = Vector2.ZERO
	set_process(false)


func _end_pan() -> void:
	_panning = false
	_pan_pointer_id = -1


func _begin_pinch() -> void:
	var points := _pinch_points()
	if points.size() < 2:
		return
	if _focus_tween:
		_focus_tween.kill()
	_interrupt_intro()
	_pinch_active = true
	_pan_velocity = Vector2.ZERO
	set_process(false)
	_pinch_start_distance = points[0].distance_to(points[1])
	_pinch_start_zoom = camera.zoom.x
	_pinch_last_midpoint = (points[0] + points[1]) * 0.5


func _update_pinch() -> void:
	var points := _pinch_points()
	if points.size() < 2 or _pinch_start_distance <= 0.001:
		return
	var midpoint := (points[0] + points[1]) * 0.5
	var distance := points[0].distance_to(points[1])
	var target_zoom := _pinch_start_zoom * (distance / _pinch_start_distance) * PINCH_ZOOM_SENSITIVITY
	_zoom_at_screen_point(midpoint, target_zoom)

	var mid_delta := midpoint - _pinch_last_midpoint
	if mid_delta.length_squared() > 0.01:
		_apply_pan_delta(mid_delta, false)
	_pinch_last_midpoint = midpoint


func _pinch_points() -> Array[Vector2]:
	var points: Array[Vector2] = []
	for key in _pinch_touches.keys():
		points.append(_pinch_touches[key])
		if points.size() >= 2:
			break
	return points


func _zoom_at_screen_point(screen_point: Vector2, target_zoom: float) -> void:
	var old_zoom := camera.zoom.x
	var new_zoom := clampf(target_zoom, maxf(ZOOM_MIN, _min_zoom_to_cover_strip()), ZOOM_MAX)
	if is_equal_approx(old_zoom, new_zoom):
		_clamp_camera_to_strip()
		return
	var world_before := _screen_to_world(screen_point)
	camera.zoom = Vector2(new_zoom, new_zoom)
	var world_after := _screen_to_world(screen_point)
	camera.position += world_before - world_after
	_clamp_camera_to_strip()


func _set_zoom(z: float) -> void:
	_zoom_at_screen_point(get_viewport_rect().size * 0.5, z)


func _hit_dimension(world_pos: Vector2) -> int:
	var best := -1
	var best_d := INF
	for i in _positions.size():
		var local := world_pos - _positions[i]
		if i == _selected_index:
			var manhattan := absf(local.x) + absf(local.y)
			if manhattan <= DIAMOND_SIZE * 0.55 and manhattan < best_d:
				best_d = manhattan
				best = i
		else:
			var d := local.length()
			if d <= PATH_MARKER_HIT and d < best_d:
				best_d = d
				best = i
	return best


func _on_dimension_clicked(index: int) -> void:
	## First tap focuses a different dimension (centres it, shows the name).
	## Second tap on that focused diamond dives in — even while it is still sliding.
	if _navigating or _dive_progress > 0.0:
		return
	_interrupt_intro()
	if index == _selected_index:
		if _is_duplicate_click():
			return
		if LevelCatalog.is_dimension_unlocked(index) and _can_enter_focused(index):
			_play_enter_dive(index)
			return
		_center_on_dimension(index)
		return
	_selected_index = index
	_last_select_msec = Time.get_ticks_msec()
	_sync_nebulas()
	_sync_path_hint()
	queue_redraw()
	_center_on_dimension(index)


func _is_duplicate_click() -> bool:
	return Time.get_ticks_msec() - _last_select_msec < CLICK_DEBOUNCE_MS


func _can_enter_focused(index: int) -> bool:
	## Don't wait for the centre animation to finish — a second tap means enter.
	if _focus_tween != null and _focus_tween.is_running():
		return true
	return _is_dimension_centered(index)


func _is_dimension_centered(index: int) -> bool:
	if index < 0 or index >= _positions.size():
		return false
	return camera.position.distance_to(_camera_pos_to_frame_dimension(index)) <= 18.0


func _world_to_screen(world_pos: Vector2, cam_pos: Vector2, zoom: float) -> Vector2:
	var vp := get_viewport_rect().size
	return (world_pos - cam_pos) * zoom + vp * 0.5


func _play_enter_dive(index: int) -> void:
	_navigating = true
	_dive_index = index
	GameSession.set_current_dimension(index)
	_pan_velocity = Vector2.ZERO
	set_process(false)
	if _focus_tween:
		_focus_tween.kill()
	if _dive_tween:
		_dive_tween.kill()
	_intro_playing = false
	if _intro_tween:
		_intro_tween.kill()

	_dive_progress = 0.0
	if _white_fade != null:
		_white_fade.color = Color(0, 0, 0, 0)

	var z0 := camera.zoom.x
	var z1 := z0 * DIVE_ZOOM_MULT
	var p0 := camera.position
	var target := _positions[index]
	## Keep diving into the diamond's current screen position, then pull it to centre.
	var start_focus := _world_to_screen(target, p0, z0)

	_dive_tween = create_tween()
	_dive_tween.set_trans(Tween.TRANS_QUART).set_ease(Tween.EASE_IN)
	_dive_tween.tween_method(
		func(t: float) -> void: _update_dive(t, z0, z1, target, start_focus),
		0.0,
		1.0,
		DIVE_DURATION
	)
	## Brief full-black hold so the dark level map doesn't pop in harshly.
	_dive_tween.tween_callback(func() -> void:
		if _white_fade != null:
			_white_fade.color = Color(0, 0, 0, 1)
	)
	_dive_tween.tween_interval(DIVE_WHITE_HOLD)
	_dive_tween.tween_callback(_finish_enter_dive)


func _update_dive(
	t: float,
	z0: float,
	z1: float,
	target_world: Vector2,
	start_focus_screen: Vector2
) -> void:
	## Ease-in already from tween; square again so late frames feel like a rush.
	var rush := t * t
	_dive_progress = t
	var vp := get_viewport_rect().size
	var z := lerpf(z0, z1, rush)
	## Focal screen point: diamond stays under the zoom while sliding toward centre.
	var focus_screen := start_focus_screen.lerp(vp * 0.5, rush)
	camera.zoom = Vector2(z, z)
	## Camera so target_world projects exactly onto focus_screen.
	camera.position = target_world - (focus_screen - vp * 0.5) / maxf(z, 0.001)

	if _white_fade != null:
		var fade := smoothstep(0.58, 0.98, t)
		_white_fade.color = Color(0, 0, 0, fade)


func _finish_enter_dive() -> void:
	_dive_progress = 1.0
	if _white_fade != null:
		_white_fade.color = Color(0, 0, 0, 1)
	GameSession.set_scene_wipe(Color(0, 0, 0, 1))
	GameSession.change_scene(DIMENSION_LEVELS_SCENE)


func _center_on_dimension(index: int) -> void:
	if index < 0 or index >= _positions.size():
		return
	_pan_velocity = Vector2.ZERO
	set_process(false)
	var target := _camera_pos_to_frame_dimension(index)
	if _focus_tween:
		_focus_tween.kill()
	_focus_tween = create_tween()
	_focus_tween.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_focus_tween.tween_method(_set_camera_position_clamped, camera.position, target, FOCUS_DURATION)


func _set_camera_position_clamped(pos: Vector2) -> void:
	camera.position = pos
	_clamp_camera_to_strip()


func _on_back_pressed() -> void:
	if _ceremony_active:
		_skip_ceremony()
		return
	if _navigating:
		return
	_navigating = true
	GameSession.change_scene(MAIN_MENU_SCENE)


func handle_back() -> void:
	_on_back_pressed()


# ---------------------------------------------------------------------------
# New-dimension unlock ceremony
# ---------------------------------------------------------------------------

## Reads the persisted pending unlock (if any) and arms the ceremony state
## before the first draw, so the new tile already looks locked.
func _setup_ceremony_plan() -> void:
	_ceremony_active = false
	_ceremony_revealed = false
	_ceremony_lock_t = 0.0
	_ceremony_style_t = 0.0
	_ceremony_swap_t = 0.0
	var entry := GameSession.peek_dimension_unlock()
	if entry.is_empty():
		return
	_map_order = LevelCatalog.get_dimension_map_order()
	var to := int(entry.get("dimension", -1))
	if to < 0 or to >= _positions.size():
		GameSession.consume_dimension_unlock(to)
		return
	var from := int(entry.get("from", -1))
	if from < 0 or from >= _positions.size() or from == to:
		var slot := _map_order.find(to)
		from = _map_order[slot - 1] if slot > 0 else to
	_ceremony_from = from
	_ceremony_to = to
	_ceremony_active = true


func is_ceremony_active() -> bool:
	return _ceremony_active


func _is_press_event(event: InputEvent) -> bool:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		return mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT
	if event is InputEventScreenTouch:
		return (event as InputEventScreenTouch).pressed
	return false


func _is_ceremony_tile_at(center: Vector2) -> bool:
	return _ceremony_active and _ceremony_to >= 0 and _ceremony_to < _positions.size() \
		and center.is_equal_approx(_positions[_ceremony_to])


## True while the diamond should be drawn at the big "focused" size. Mid-swap
## neither the old nor the new tile is, because both are resizing.
func _is_big(index: int) -> bool:
	if index != _selected_index:
		return false
	return not (_ceremony_active and _ceremony_swap_t > 0.0 and _ceremony_swap_t < 1.0)


func _tile_size(index: int) -> float:
	var size := PATH_DIAMOND_SIZE
	if _ceremony_active and _ceremony_swap_t > 0.0 and _ceremony_swap_t < 1.0:
		if index == _ceremony_from:
			size = lerpf(DIAMOND_SIZE, PATH_DIAMOND_SIZE, _ceremony_swap_t)
		elif index == _ceremony_to:
			size = lerpf(PATH_DIAMOND_SIZE, DIAMOND_SIZE, _ceremony_swap_t)
	elif index == _selected_index:
		size = DIAMOND_SIZE
	if _ceremony_active and index == _ceremony_to and _ceremony_revealed:
		size *= 1.0 + CEREMONY_POP * sin(PI * clampf(_ceremony_style_t, 0.0, 1.0))
	return size


## Open/closed for drawing: the ceremony tile counts as locked until the reveal.
func _dim_open_visual(index: int) -> bool:
	if _ceremony_active and index == _ceremony_to and not _ceremony_revealed:
		return false
	return LevelCatalog.is_dimension_unlocked(index)


## Strength of the rich "focused + enabled" nebula look. The tile being left
## fades out of it while it shrinks, instead of snapping to the washed look.
func _nebula_blend(index: int) -> float:
	if _ceremony_active and _ceremony_swap_t > 0.0 and _ceremony_swap_t < 1.0:
		if index == _ceremony_from:
			return 1.0 - _ceremony_swap_t
		return 0.0
	return _enabled_blend(index) if _is_big(index) else 0.0


## 0 = disabled (locked) styling, 1 = enabled styling.
func _enabled_blend(index: int) -> float:
	if _ceremony_active and index == _ceremony_to:
		return _ceremony_style_t if _ceremony_revealed else 0.0
	return 1.0 if LevelCatalog.is_dimension_unlocked(index) else 0.0


func _play_ceremony() -> void:
	_pan_velocity = Vector2.ZERO
	set_process(false)
	if _ceremony_tween:
		_ceremony_tween.kill()
	var from_pos := _camera_pos_to_frame_dimension(_ceremony_from)
	var to_pos := _camera_pos_to_frame_dimension(_ceremony_to)
	var tw := create_tween()
	_ceremony_tween = tw
	tw.tween_interval(CEREMONY_HOLD)
	tw.tween_method(_set_camera_position_clamped, from_pos, to_pos, CEREMONY_SCROLL) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN_OUT)
	tw.parallel().tween_method(_set_ceremony_swap, 0.0, 1.0, CEREMONY_SWAP) \
		.set_delay(CEREMONY_SCROLL - CEREMONY_SWAP).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	tw.tween_interval(CEREMONY_BEAT)
	tw.tween_callback(Haptics.light)
	tw.tween_method(_set_ceremony_lock, 0.0, 1.0, CEREMONY_LOCK_OPEN) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw.tween_callback(_ceremony_reveal)
	tw.tween_method(_set_ceremony_style, 0.0, 1.0, CEREMONY_STYLE) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	tw.tween_interval(CEREMONY_SETTLE)
	tw.tween_callback(_finish_ceremony)


func _set_ceremony_swap(t: float) -> void:
	_ceremony_swap_t = t
	if t >= 1.0 and _selected_index != _ceremony_to:
		_selected_index = _ceremony_to
		_sync_path_hint()
	queue_redraw()


func _set_ceremony_lock(t: float) -> void:
	_ceremony_lock_t = t
	queue_redraw()


func _set_ceremony_style(t: float) -> void:
	_ceremony_style_t = t
	queue_redraw()


## Lock has opened: the dimension now counts as open (CURRENT badge, solid path
## line) and the diamond fades to its enabled look under a confetti burst.
func _ceremony_reveal() -> void:
	_ceremony_revealed = true
	Sfx.play_swoosh()
	Haptics.medium()
	_spawn_ceremony_confetti()
	queue_redraw()


func _spawn_ceremony_confetti() -> void:
	if _confetti_canvas == null or not is_instance_valid(_confetti_canvas):
		var root := get_node_or_null("UI/Root") as Control
		if root == null:
			return
		_confetti_canvas = _ConfettiCanvas.new()
		_confetti_canvas.name = "UnlockConfetti"
		_confetti_canvas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_confetti_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
		root.add_child(_confetti_canvas)
	var screen := get_viewport().get_canvas_transform() * _positions[_ceremony_to]
	_confetti_canvas.burst(
		screen,
		get_viewport_rect().size,
		CEREMONY_CONFETTI_BURST,
		CEREMONY_CONFETTI_SPARKLES
	)


func _skip_ceremony() -> void:
	if not _ceremony_active:
		return
	if _ceremony_tween:
		_ceremony_tween.kill()
		_ceremony_tween = null
	_ceremony_swap_t = 1.0
	_selected_index = _ceremony_to
	_ceremony_lock_t = 1.0
	_ceremony_revealed = true
	_ceremony_style_t = 1.0
	camera.position = _camera_pos_to_frame_dimension(_ceremony_to)
	_clamp_camera_to_strip()
	_finish_ceremony()


func _finish_ceremony() -> void:
	if not _ceremony_active:
		return
	var to := _ceremony_to
	_ceremony_tween = null
	_ceremony_swap_t = 1.0
	_ceremony_style_t = 1.0
	_ceremony_lock_t = 1.0
	_ceremony_revealed = true
	_selected_index = to
	_ceremony_active = false
	_ceremony_from = -1
	_ceremony_to = -1
	## One-shot: persisted as seen, and the new dimension becomes CURRENT.
	GameSession.consume_dimension_unlock(to)
	GameSession.set_current_dimension(to)
	## The tap that fast-forwarded must not also open the tile.
	_last_select_msec = Time.get_ticks_msec()
	_sync_nebulas()
	_sync_path_hint()
	queue_redraw()
	ceremony_finished.emit(to)


## Padlock on the new tile: shackle lifts and swings clear, then the whole lock
## pops (scales up) and fades as the tile takes on its enabled styling.
func _draw_ceremony_lock(center: Vector2, size: float) -> void:
	var fade := 1.0 - smoothstep(0.0, 0.7, _ceremony_style_t) if _ceremony_revealed else 1.0
	var pop := 1.0 + 0.45 * ease(_ceremony_style_t if _ceremony_revealed else 0.0, 0.5)
	FaVector.draw_lock_opening(self, center, size * 0.34 * pop, _ceremony_lock_t, fade)


## Confetti is drawn on the screen-space UI layer so it can fall past the tile.
class _ConfettiCanvas extends Control:
	var _burst := ConfettiBurst.new()

	func burst(origin: Vector2, viewport_size: Vector2, count: int, sparkles: int) -> void:
		_burst.spawn(origin, viewport_size, count, sparkles)
		set_process(true)
		queue_redraw()

	func _process(delta: float) -> void:
		_burst.step(delta, get_viewport_rect().size)
		queue_redraw()
		if _burst.is_empty():
			set_process(false)

	func _draw() -> void:
		_burst.draw_on(self)
