extends Node2D

const GAME_SCENE := "res://scenes/main.tscn"
const LEVEL_SELECT_SCENE := "res://scenes/ui/dimension_map.tscn"
const LEVEL_CREATOR_SCENE := "res://scenes/editor/level_creator.tscn"
const LevelKlearedOverlay := preload("res://scritps/ui/LevelKlearedOverlay.gd")
const DifficultyBannerScript := preload("res://scritps/ui/DifficultyBanner.gd")
const GameTipToastScript := preload("res://scritps/ui/GameTipToast.gd")
const LevelDifficultyScript := preload("res://scritps/tools/LevelDifficulty.gd")

const ZOOM_MIN := 0.55
const ZOOM_MAX := 2.75
const WHEEL_ZOOM_STEP := 0.12
const PINCH_ZOOM_SENSITIVITY := 1.0
const PLAY_ZOOM := 0.96
const INTRO_ZOOM_START := 0.70
const INTRO_ZOOM_DURATION := 0.9

@onready var board: Board = $Board
@onready var camera: Camera2D = $Camera2D
@onready var back_button: CircleBackButton = %BackButton
@onready var next_level_hud_button: CircleBackButton = %NextLevelHudButton
@onready var undo_button: CircleIconButton = %UndoButton
@onready var restart_button: CircleIconButton = %RestartButton
@onready var goals_button: CircleIconButton = %GoalsButton
@onready var tutorial_help_button: CircleIconButton = %TutorialHelpButton
@onready var lives_hud: LivesHearts = %LivesHearts
@onready var difficulty_banner: DifficultyBannerScript = %DifficultyBanner
@onready var goal_border_left: GoalBorder = $UI/GoalBorderLeft
@onready var goal_border_top: GoalBorder = $UI/GoalBorderTop
@onready var goal_border_right: GoalBorder = $UI/GoalBorderRight
@onready var goal_border_bottom: GoalBorder = $UI/GoalBorderBottom
@onready var kleared_overlay: LevelKlearedOverlay = %LevelKlearedOverlay
@onready var game_over_modal: Control = $UI/GameOverModal
@onready var goals_info_modal: GoalsInfoModal = %GoalsInfoModal

var _current_level: LevelConfig = null
var _section_backdrop: SectionBackdrop = null
var _tutorial: TutorialWalkthrough = null
var _heart_tip: GameTipToastScript = null
var _zoom: float = 1.0
var _pinch_active := false
var _pinch_touches: Dictionary = {} # index -> screen position
var _pinch_start_distance := 0.0
var _pinch_start_zoom := 1.0
var _pinch_last_midpoint := Vector2.ZERO
var _pan_active := false
var _pan_pointer_id: int = -1
var _pan_last_screen := Vector2.ZERO
var _edge_back := EdgeBack.new()
## Pointers claimed for tile swipes — never pan while these are held.
var _tile_pointer_ids: Dictionary = {}
var _intro_playing := false
var _won_level := false
## An interstitial is on screen; ignore further navigation taps until it closes.
var _ad_pending := false
var _daily_recorded := false
var _intro_tween: Tween = null
var _run_started_msec: int = 0


func _ready() -> void:
	Ads.ads_removed_changed.connect(_sync_remove_ads_button)
	var viewport_size := get_viewport_rect().size
	camera.position = viewport_size * 0.5
	camera.make_current()
	_apply_zoom(PLAY_ZOOM, camera.position)
	get_viewport().size_changed.connect(_on_viewport_size_changed)

	_ensure_section_backdrop()

	var selected_level := GameSession.consume_level()
	if selected_level != null:
		board.load_level(selected_level)

	_current_level = board.level_config
	if _current_level == null:
		## Never show an empty board: with no level to play, go back to dimensions.
		push_warning("Main: no level to load; returning to dimensions.")
		_go_to_dimension_map.call_deferred()
		return
	GameSession.focus_dimension_level(_current_level)
	_apply_section_theme()
	_apply_goal_borders(_current_level)
	_sync_safe_hud()
	board.relayout_for_viewport()
	_sync_level_backdrop()
	board.goal_state_changed.connect(_on_goal_state_changed)
	board.level_cleared.connect(_on_level_cleared)
	board.life_lost.connect(_on_life_lost)
	board.game_over.connect(_on_game_over)
	board.undo_available_changed.connect(_on_undo_available_changed)
	board.undo_applied.connect(_on_undo_applied)
	if kleared_overlay != null:
		kleared_overlay.next_level_pressed.connect(_on_next_level_pressed)
		kleared_overlay.remove_ads_pressed.connect(_on_remove_ads_pressed)
		kleared_overlay.share_pressed.connect(_on_share_pressed)
		kleared_overlay.closed.connect(_on_level_complete_closed)
	game_over_modal.replay_level_pressed.connect(_on_replay_level_pressed)
	game_over_modal.level_select_pressed.connect(_on_game_over_level_select_pressed)
	if goals_info_modal.has_signal("closed"):
		goals_info_modal.closed.connect(_update_undo_button)
	_apply_translations()
	_update_lives_hud(board.get_lives())
	_layout_hud_circle_buttons()
	get_viewport().size_changed.connect(_layout_hud_circle_buttons)
	_sync_tutorial_help_button()
	_update_undo_button()
	_ensure_heart_tip()
	_play_level_intro()
	_show_difficulty_banner()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED:
		if not is_node_ready():
			return
		_apply_translations()
		_update_lives_hud(board.get_lives() if board else 0)


func _apply_translations() -> void:
	pass


func _layout_hud_circle_buttons() -> void:
	## Bottom bar: Back (left) · Restart | Goals | Undo (centered cluster).
	## Sizes come only from UiTheme so Back stays consistent everywhere.
	var s := float(UiTheme.CIRCLE_BUTTON_SIZE)
	var g := float(UiTheme.CIRCLE_BUTTON_EMPHASIS_SIZE)
	var insets := UiTheme.viewport_safe_insets(get_viewport())
	## Sit above the bottom goal bar + centred quota chip.
	var inset := (
		insets.w
		+ float(GoalBorder.BAR_WIDTH)
		+ GoalBorder.BADGE_H
		+ 12.0
	)
	var gap := float(UiTheme.CIRCLE_BUTTON_CLUSTER_GAP)

	restart_button.button_size = UiTheme.CIRCLE_BUTTON_SIZE
	undo_button.button_size = UiTheme.CIRCLE_BUTTON_SIZE
	goals_button.button_size = UiTheme.CIRCLE_BUTTON_EMPHASIS_SIZE

	## Goals sits on the vertical center line; restart/undo flank it.
	goals_button.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	goals_button.offset_left = -g * 0.5
	goals_button.offset_right = g * 0.5
	goals_button.offset_bottom = -inset
	goals_button.offset_top = -inset - g

	restart_button.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	restart_button.offset_left = -g * 0.5 - gap - s
	restart_button.offset_right = -g * 0.5 - gap
	restart_button.offset_bottom = -inset
	restart_button.offset_top = -inset - s

	undo_button.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	undo_button.offset_left = g * 0.5 + gap
	undo_button.offset_right = g * 0.5 + gap + s
	undo_button.offset_bottom = -inset
	undo_button.offset_top = -inset - s
	_layout_tutorial_help_button()


func _layout_tutorial_help_button() -> void:
	if tutorial_help_button == null:
		return
	var s := float(UiTheme.CIRCLE_BUTTON_SIZE)
	var insets := UiTheme.viewport_safe_insets(get_viewport())
	var inset := maxf(
		float(UiTheme.CIRCLE_BUTTON_EDGE_INSET),
		maxf(insets.z, insets.y) + 12.0
	)
	tutorial_help_button.button_size = UiTheme.CIRCLE_BUTTON_SIZE
	tutorial_help_button.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	tutorial_help_button.offset_right = -inset
	tutorial_help_button.offset_left = -inset - s
	tutorial_help_button.offset_top = inset
	tutorial_help_button.offset_bottom = inset + s



func _on_viewport_size_changed() -> void:
	_kill_intro_tween()
	var viewport_size := get_viewport_rect().size
	camera.position = viewport_size * 0.5
	_apply_zoom(PLAY_ZOOM, camera.position)
	_pan_active = false
	_pinch_active = false
	_pinch_touches.clear()
	_tile_pointer_ids.clear()
	_apply_goal_borders(_current_level)
	_sync_safe_hud()
	board.relayout_for_viewport()
	_sync_level_backdrop()
	_layout_hud_circle_buttons()
	if _intro_playing:
		_finish_level_intro()
	elif _is_tutorial_open():
		_tutorial.relayout()


func _ensure_section_backdrop() -> void:
	if _section_backdrop != null and is_instance_valid(_section_backdrop):
		return
	_section_backdrop = SectionBackdrop.new()
	_section_backdrop.name = "SectionBackdrop"
	add_child(_section_backdrop)
	move_child(_section_backdrop, 0)


func _sync_safe_hud() -> void:
	_apply_safe_hud(UiTheme.viewport_safe_insets(get_viewport()))


func _apply_safe_hud(insets: Vector4) -> void:
	## Goal bars always sit flush on the literal screen edges (top, bottom,
	## left, right) — never inset by the status bar / camera cutout. Board
	## scoring already aims at the true viewport edge, so an inset bar made
	## blocks look like they passed through it. Only the HUD (lives, help,
	## bottom buttons) and the playfield respect the safe-area insets.
	var bar := float(GoalBorder.BAR_WIDTH)
	if goal_border_top != null:
		goal_border_top.offset_top = 0.0
		goal_border_top.offset_bottom = bar
	if goal_border_bottom != null:
		goal_border_bottom.offset_top = -bar
		goal_border_bottom.offset_bottom = 0.0
	if goal_border_left != null:
		goal_border_left.offset_left = 0.0
		goal_border_left.offset_right = bar
		goal_border_left.offset_top = 0.0
		goal_border_left.offset_bottom = 0.0
	if goal_border_right != null:
		goal_border_right.offset_left = -bar
		goal_border_right.offset_right = 0.0
		goal_border_right.offset_top = 0.0
		goal_border_right.offset_bottom = 0.0

	if lives_hud != null:
		lives_hud.set_top_chrome(insets.y)

	if board != null:
		board.extra_left_margin = insets.x
		board.extra_right_margin = insets.z
		board.extra_bottom_margin = insets.w + GoalBorder.BADGE_H + 48.0
		board.extra_top_margin = insets.y + GoalBorder.BADGE_H + 28.0


func _sync_level_backdrop() -> void:
	if _section_backdrop == null or not is_instance_valid(_section_backdrop):
		return
	if board != null:
		_section_backdrop.focus_on(board.get_playfield_center())
	else:
		_section_backdrop.relayout()


func _apply_section_theme() -> void:
	_ensure_section_backdrop()
	var section_index := _resolve_section_index(_current_level)
	_section_backdrop.apply_section(section_index)
	_sync_level_backdrop()
	var theme := LevelCatalog.get_dimension_color(section_index)
	if back_button != null:
		back_button.accent_color = theme
	if undo_button != null:
		undo_button.accent_color = theme
	if restart_button != null:
		restart_button.accent_color = theme
	if goals_button != null:
		goals_button.accent_color = theme
	if tutorial_help_button != null:
		tutorial_help_button.accent_color = theme
	if next_level_hud_button != null:
		next_level_hud_button.accent_color = theme


func _resolve_section_index(level: LevelConfig) -> int:
	if level == null:
		return 0
	var context := LevelCatalog.find_level_context(level.level_id)
	if not context.is_empty():
		return int(context.section_index)
	return clampi(level.section_index, 0, maxi(LevelCatalog.SECTIONS.size() - 1, 0))


func _play_level_intro() -> void:
	_kill_intro_tween()
	_intro_playing = true
	_set_play_controls_enabled(false)
	_pan_active = false
	_pinch_active = false
	_pinch_touches.clear()
	_tile_pointer_ids.clear()

	var center := get_viewport_rect().size * 0.5
	camera.position = center
	_apply_zoom(INTRO_ZOOM_START, center)

	_intro_tween = create_tween()
	_intro_tween.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_intro_tween.tween_method(_set_intro_zoom, INTRO_ZOOM_START, PLAY_ZOOM, INTRO_ZOOM_DURATION)
	_intro_tween.tween_callback(_finish_level_intro)


func _set_intro_zoom(zoom_value: float) -> void:
	_apply_zoom(zoom_value, get_viewport_rect().size * 0.5)


func _finish_level_intro() -> void:
	_kill_intro_tween()
	_intro_playing = false
	_apply_zoom(PLAY_ZOOM, get_viewport_rect().size * 0.5)
	if _try_start_tutorial():
		_set_play_controls_enabled(false)
	else:
		_set_play_controls_enabled(true)
		_update_undo_button()
		_mark_run_start()


func _kill_intro_tween() -> void:
	if _intro_tween != null and is_instance_valid(_intro_tween):
		_intro_tween.kill()
	_intro_tween = null


func _show_difficulty_banner() -> void:
	if difficulty_banner == null or _current_level == null:
		return
	if GameSession.playtest_mode:
		return
	if LevelCatalog.is_tutorial_dimension(_resolve_section_index(_current_level)):
		return
	difficulty_banner.present(
		LevelCatalog.get_level_label(_current_level),
		LevelDifficultyScript.label_for(_current_level),
		LevelDifficultyScript.banner_color(LevelDifficultyScript.resolved_tier(_current_level))
	)
	difficulty_banner.pin_below(lives_hud)


func _mark_run_start() -> void:
	_run_started_msec = Time.get_ticks_msec()


func _run_elapsed_ms() -> int:
	if _run_started_msec <= 0:
		return 0
	return Time.get_ticks_msec() - _run_started_msec


func _set_play_controls_enabled(enabled: bool) -> void:
	back_button.disabled = not enabled
	restart_button.disabled = not enabled
	if next_level_hud_button != null:
		next_level_hud_button.disabled = not enabled
	if goals_button != null:
		goals_button.disabled = not enabled
	if tutorial_help_button != null:
		tutorial_help_button.disabled = not enabled
	if enabled:
		_update_undo_button()
	else:
		undo_button.disabled = true

func _apply_goal_borders(config: LevelConfig) -> void:
	if config.multi_goal_mode:
		_refresh_goal_border(Board.GoalEdge.LEFT, goal_border_left)
		_refresh_goal_border(Board.GoalEdge.TOP, goal_border_top)
		_refresh_goal_border(Board.GoalEdge.RIGHT, goal_border_right)
		_refresh_goal_border(Board.GoalEdge.BOTTOM, goal_border_bottom)
	else:
		var left_state := board.get_goal_display_state(Board.GoalEdge.LEFT)
		left_state["base_color"] = Block.get_color(config.goal_left_color)
		goal_border_left.apply_state(left_state)

		var top_state := board.get_goal_display_state(Board.GoalEdge.TOP)
		top_state["base_color"] = Block.get_color(config.goal_top_color)
		goal_border_top.apply_state(top_state)

		var right_state := board.get_goal_display_state(Board.GoalEdge.RIGHT)
		right_state["base_color"] = Block.get_color(config.goal_right_color)
		goal_border_right.apply_state(right_state)

		var bottom_state := board.get_goal_display_state(Board.GoalEdge.BOTTOM)
		bottom_state["base_color"] = Block.get_color(config.goal_bottom_color)
		goal_border_bottom.apply_state(bottom_state)
	_sync_goal_miters()
	_sync_safe_hud()


func _refresh_goal_border(goal_edge: int, border: GoalBorder) -> void:
	border.apply_state(board.get_goal_display_state(goal_edge))


func _sync_goal_miters() -> void:
	## Adjacent live bars share a 45° corner; a lone bar keeps the full square.
	if goal_border_left == null or goal_border_top == null:
		return
	if goal_border_right == null or goal_border_bottom == null:
		return
	var left_on := goal_border_left.visible
	var top_on := goal_border_top.visible
	var right_on := goal_border_right.visible
	var bottom_on := goal_border_bottom.visible
	goal_border_left.set_miters(top_on, bottom_on)
	goal_border_right.set_miters(top_on, bottom_on)
	goal_border_top.set_miters(left_on, right_on)
	goal_border_bottom.set_miters(left_on, right_on)


func _on_goal_state_changed(goal_edge: int, state: Dictionary) -> void:
	match goal_edge:
		Board.GoalEdge.LEFT:
			goal_border_left.apply_state(state)
		Board.GoalEdge.TOP:
			goal_border_top.apply_state(state)
		Board.GoalEdge.RIGHT:
			goal_border_right.apply_state(state)
		Board.GoalEdge.BOTTOM:
			goal_border_bottom.apply_state(state)
	_sync_goal_miters()
	if goals_info_modal != null and goals_info_modal.visible:
		goals_info_modal.refresh_overview(board.get_goals_overview())
	if goal_edge == Board.GoalEdge.TOP:
		_sync_safe_hud()


func _input(event: InputEvent) -> void:
	if _intro_playing:
		return
	if _is_tutorial_open():
		if event.is_action_pressed("ui_cancel"):
			_tutorial.dismiss()
			_mark_input_handled()
		return
	if goals_info_modal != null and goals_info_modal.visible:
		if event.is_action_pressed("ui_cancel"):
			goals_info_modal.hide_modal()
			_mark_input_handled()
		return
	if kleared_overlay != null and kleared_overlay.is_blocking():
		if event.is_action_pressed("ui_cancel"):
			kleared_overlay.handle_back()
			_mark_input_handled()
		return
	if _is_modal_open():
		return
	if event.is_action_pressed("ui_cancel"):
		handle_back()
		_mark_input_handled()
		return

	# Never pan the map while a tile swipe is in progress.
	if board.is_dragging:
		_end_pan()

	if _handle_camera_input(event):
		return

	# Android synthesizes mouse events for finger 0. If those reach the board
	# first, cells unregister and the following touch is treated as empty-space
	# pan. Route play input through ScreenTouch/ScreenDrag only.
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		return
	if event is InputEventMouseMotion:
		return

	board.handle_input_event(event)


func _mark_input_handled() -> void:
	## Back can change scene while this event is being handled, which removes
	## this node from the tree, so the viewport may already be gone.
	var viewport := get_viewport()
	if viewport:
		viewport.set_input_as_handled()


func _handle_camera_input(event: InputEvent) -> bool:
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP and event.pressed:
			_zoom_at_screen_point(event.position, _zoom * (1.0 + WHEEL_ZOOM_STEP))
			return true
		if event.button_index == MOUSE_BUTTON_WHEEL_DOWN and event.pressed:
			_zoom_at_screen_point(event.position, _zoom * (1.0 - WHEEL_ZOOM_STEP))
			return true

	if event is InputEventScreenTouch:
		if _handle_pinch_touch(event):
			return true
		if event.pressed:
			return _claim_pointer_on_press(event.index, event.position)
		return _release_pointer(event.index)

	if event is InputEventScreenDrag:
		if board.is_dragging or _tile_pointer_ids.has(event.index):
			_end_pan()
			_edge_back.cancel()
			return false
		if _handle_pinch_drag(event):
			return true
		if _edge_back.watching(event.index):
			if _edge_back.drag(event.index, event.position):
				_pan_active = true
				_pan_pointer_id = event.index
				_pan_last_screen = event.position
			return true
		if _pan_active and _pan_pointer_id == event.index:
			_update_pan(event.position)
			return true

	return false


func _claim_pointer_on_press(pointer_id: int, screen_pos: Vector2) -> bool:
	if _pinch_active or _pinch_touches.size() >= 2:
		return true

	# Already swiping a tile, or pressing on a playable block → tile owns this pointer.
	if board.is_dragging or board.is_swipable_at_screen(screen_pos):
		_tile_pointer_ids[pointer_id] = true
		_end_pan()
		_edge_back.cancel()
		return false

	# Empty / wall / background. An inward edge swipe is back; anything else pans.
	_tile_pointer_ids.erase(pointer_id)
	if _edge_back.try_begin(pointer_id, screen_pos, get_viewport_rect().size.x):
		_end_pan()
		return true
	_pan_active = true
	_pan_pointer_id = pointer_id
	_pan_last_screen = screen_pos
	return true


func _release_pointer(pointer_id: int) -> bool:
	_tile_pointer_ids.erase(pointer_id)
	if _edge_back.owns(pointer_id):
		var go_back := _edge_back.release(pointer_id)
		if go_back:
			BackRouter.request_back()
		if _pan_active and _pan_pointer_id == pointer_id:
			_end_pan()
		return true
	if _pan_active and _pan_pointer_id == pointer_id:
		_end_pan()
		return true
	return false


func _update_pan(screen_pos: Vector2) -> void:
	if board.is_dragging:
		_end_pan()
		return
	var delta := screen_pos - _pan_last_screen
	_pan_last_screen = screen_pos
	if delta.length_squared() <= 0.01:
		return
	camera.position -= delta / _zoom
	_clamp_camera()
	_sync_level_backdrop()


func _end_pan() -> void:
	_pan_active = false
	_pan_pointer_id = -1


func _handle_pinch_touch(event: InputEventScreenTouch) -> bool:
	if event.pressed:
		_pinch_touches[event.index] = event.position
		if _pinch_touches.size() >= 2:
			board.cancel_active_pointer()
			_tile_pointer_ids.clear()
			_end_pan()
			_edge_back.cancel()
			_begin_pinch()
			return true
		return false

	_pinch_touches.erase(event.index)
	if _pinch_touches.size() < 2:
		_pinch_active = false
	return false


func _handle_pinch_drag(event: InputEventScreenDrag) -> bool:
	if not _pinch_touches.has(event.index):
		return false
	_pinch_touches[event.index] = event.position
	if _pinch_touches.size() < 2:
		return false
	if not _pinch_active:
		board.cancel_active_pointer()
		_tile_pointer_ids.clear()
		_end_pan()
		_edge_back.cancel()
		_begin_pinch()
	_update_pinch()
	return true
func _begin_pinch() -> void:
	var points := _pinch_points()
	if points.size() < 2:
		return
	_pinch_active = true
	_pinch_start_distance = points[0].distance_to(points[1])
	_pinch_start_zoom = _zoom
	_pinch_last_midpoint = (points[0] + points[1]) * 0.5


func _update_pinch() -> void:
	var points := _pinch_points()
	if points.size() < 2 or _pinch_start_distance <= 0.001:
		return
	var midpoint := (points[0] + points[1]) * 0.5
	var distance := points[0].distance_to(points[1])
	var target_zoom := _pinch_start_zoom * (distance / _pinch_start_distance) * PINCH_ZOOM_SENSITIVITY
	_zoom_at_screen_point(midpoint, target_zoom)

	# Two-finger pan: move camera opposite to midpoint movement.
	var mid_delta := midpoint - _pinch_last_midpoint
	if mid_delta.length_squared() > 0.01:
		camera.position -= mid_delta / _zoom
		_clamp_camera()
	_pinch_last_midpoint = midpoint


func _pinch_points() -> Array[Vector2]:
	var points: Array[Vector2] = []
	for key in _pinch_touches.keys():
		points.append(_pinch_touches[key])
		if points.size() >= 2:
			break
	return points


func _zoom_at_screen_point(screen_point: Vector2, target_zoom: float) -> void:
	var old_zoom := _zoom
	var new_zoom := clampf(target_zoom, ZOOM_MIN, ZOOM_MAX)
	if is_equal_approx(old_zoom, new_zoom):
		return

	# Keep the world point under the cursor/pinch stable while zooming.
	var canvas := get_viewport().get_canvas_transform()
	var world_before: Vector2 = canvas.affine_inverse() * screen_point
	_apply_zoom(new_zoom, camera.position)
	canvas = get_viewport().get_canvas_transform()
	var world_after: Vector2 = canvas.affine_inverse() * screen_point
	camera.position += world_before - world_after
	_clamp_camera()


func _apply_zoom(zoom_value: float, keep_position: Vector2) -> void:
	_zoom = clampf(zoom_value, ZOOM_MIN, ZOOM_MAX)
	camera.zoom = Vector2(_zoom, _zoom)
	camera.position = keep_position
	_sync_level_backdrop()


func _clamp_camera() -> void:
	# Soft clamp: keep camera near the design viewport so UI gutters stay usable.
	var viewport_size := get_viewport_rect().size
	var margin := viewport_size * 0.35
	camera.position.x = clampf(camera.position.x, -margin.x, viewport_size.x + margin.x)
	camera.position.y = clampf(camera.position.y, -margin.y, viewport_size.y + margin.y)


func _is_modal_open() -> bool:
	return (
		game_over_modal.visible
		or (goals_info_modal != null and goals_info_modal.visible)
		or (kleared_overlay != null and kleared_overlay.is_blocking())
		or _is_tutorial_open()
	)


func _is_tutorial_open() -> bool:
	return _tutorial != null and is_instance_valid(_tutorial) and _tutorial.visible


func _try_start_tutorial() -> bool:
	return _open_tutorial(false)


func _open_tutorial(replay: bool) -> bool:
	var script := TutorialWalkthrough.script_for(_current_level, replay)
	if script.is_empty():
		return false
	if _tutorial == null or not is_instance_valid(_tutorial):
		_tutorial = TutorialWalkthrough.new()
		_tutorial.name = "TutorialWalkthrough"
		$UI.add_child(_tutorial)
	if not _tutorial.finished.is_connected(_on_tutorial_finished):
		_tutorial.finished.connect(_on_tutorial_finished)
	_tutorial.begin(script, self)
	return true


func _sync_tutorial_help_button() -> void:
	if tutorial_help_button == null:
		return
	tutorial_help_button.visible = not TutorialWalkthrough.script_for_group(_current_level).is_empty()


func _on_tutorial_finished() -> void:
	_set_play_controls_enabled(true)
	_update_undo_button()
	_mark_run_start()


func get_tutorial_spotlight_rect(spotlight_id: String) -> Rect2:
	match spotlight_id:
		"board":
			return board.get_playfield_screen_rect()
		"lives":
			return lives_hud.get_global_rect() if lives_hud != null else Rect2()
		"goals_button":
			return goals_button.get_global_rect() if goals_button != null else Rect2()
		"goal_edges":
			return _goal_spotlight_rect()
		_:
			return Rect2()


func _goal_spotlight_rect() -> Rect2:
	var borders: Array[GoalBorder] = [
		goal_border_top, goal_border_left, goal_border_right, goal_border_bottom
	]
	var fallback := Rect2()
	for border in borders:
		if border == null or not border.visible:
			continue
		var rect := border.get_global_rect()
		if fallback.size == Vector2.ZERO:
			fallback = rect
		if bool(border.get_meta("has_next_preview", false)):
			return rect
	return fallback


func _go_to_level_select() -> void:
	## Returning to the menu after a win is a natural break for an interstitial.
	if _won_level and _try_interstitial(_change_to_return_scene):
		return
	_change_to_return_scene()


func _change_to_return_scene() -> void:
	GameSession.change_scene(GameSession.get_return_scene())


## Ad gate context for Ads.try_show_interstitial (tutorial / daily never show ads).
func _ad_context() -> Dictionary:
	return {
		"tutorial": LevelCatalog.is_tutorial_dimension(_resolve_section_index(_current_level)),
		"daily": GameSession.is_daily_play(_current_level),
		"in_play": not _won_level,
	}


## Returns true if an ad is now showing; `then` runs after it closes.
func _try_interstitial(then: Callable) -> bool:
	if _ad_pending:
		return true
	if GameSession.playtest_mode or GameSession.audit_play or _current_level == null:
		return false
	if Ads.try_show_interstitial(_ad_context(), func() -> void:
		_ad_pending = false
		then.call()
	):
		_ad_pending = true
		return true
	return false


func _sync_remove_ads_button(_removed: bool = false) -> void:
	if kleared_overlay != null and kleared_overlay.remove_ads_button != null and Ads.ads_removed:
		kleared_overlay.remove_ads_button.visible = false


func _go_to_level_creator() -> void:
	GameSession.end_playtest()
	GameSession.change_scene(LEVEL_CREATOR_SCENE)


func _go_back() -> void:
	_hide_heart_tip()
	if GameSession.playtest_mode:
		_go_to_level_creator()
	elif _leave_audit_play():
		return
	else:
		_go_to_level_select()


func _leave_audit_play() -> bool:
	if not GameSession.audit_play:
		return false
	var path := GameSession.get_return_scene()
	GameSession.end_audit_play()
	GameSession.change_scene(path)
	return true


func handle_back() -> void:
	if _is_tutorial_open():
		_tutorial.dismiss()
		return
	if kleared_overlay != null and kleared_overlay.is_blocking():
		kleared_overlay.handle_back()
		return
	if goals_info_modal != null and goals_info_modal.visible:
		goals_info_modal.hide_modal()
		return
	if game_over_modal.visible:
		game_over_modal.hide()
		return
	_go_back()


func _on_back_button_pressed() -> void:
	_go_back()


func _on_restart_button_pressed() -> void:
	_restart_level()


func _on_undo_button_pressed() -> void:
	if board.undo_last_move():
		_update_undo_button()


func _on_goals_button_pressed() -> void:
	if _intro_playing or _is_modal_open():
		return
	goals_info_modal.show_overview(board.get_goals_overview())
	_update_undo_button()


func _on_tutorial_help_pressed() -> void:
	if _intro_playing or _is_modal_open():
		return
	if _open_tutorial(true):
		_set_play_controls_enabled(false)


func _on_undo_available_changed(_available: bool) -> void:
	_update_undo_button()


func _on_undo_applied(remaining_lives: int) -> void:
	_update_lives_hud(remaining_lives)
	if game_over_modal.visible:
		game_over_modal.hide()
	_update_undo_button()


func _update_undo_button() -> void:
	var hard_block := (
		_intro_playing
		or _is_tutorial_open()
		or game_over_modal.visible
		or (kleared_overlay != null and kleared_overlay.is_blocking())
	)
	var goals_open := goals_info_modal != null and goals_info_modal.visible
	undo_button.disabled = hard_block or goals_open or not board.can_undo_move()
	restart_button.disabled = hard_block or goals_open
	if goals_button != null:
		goals_button.disabled = hard_block
	if tutorial_help_button != null:
		tutorial_help_button.disabled = hard_block
	if next_level_hud_button != null and next_level_hud_button.visible:
		next_level_hud_button.disabled = hard_block or goals_open


func _restart_level() -> void:
	_hide_heart_tip()
	if _current_level == null:
		return
	GameSession.restart_level(_current_level)
	get_tree().change_scene_to_file(GAME_SCENE)


func _on_level_cleared(remaining_lives: int) -> void:
	if GameSession.playtest_mode:
		GameSession.mark_playtest_passed()
		_set_next_level_hud_visible(false)
		if lives_hud != null:
			lives_hud.visible = false
		if kleared_overlay != null:
			kleared_overlay.show_playtest_success()
		_update_undo_button()
		return
	_won_level = true
	_set_next_level_hud_visible(false)
	if lives_hud != null:
		lives_hud.visible = false
	if difficulty_banner != null:
		difficulty_banner.visible = false
	var stars := clampi(remaining_lives, 1, 3)
	var perfect := remaining_lives >= board.starting_lives and not board.used_undo()
	GameSession.record_level_stars(_current_level, stars, perfect)
	## One record per win; level_cleared can't re-enter because _won_level gates replays
	## (Replay/Restart reloads the scene, which is a new attempt).
	if not _daily_recorded and GameSession.is_daily_play(_current_level):
		_daily_recorded = true
		GameSession.record_daily_completion(
			GameSession.active_daily_slot, stars, GameSession.active_daily_date
		)
	if not GameSession.playtest_mode:
		GameSession.record_level_stats(
			_current_level.level_id,
			board.get_move_count(),
			_run_elapsed_ms()
		)
	var section_complete := false
	var has_next_section := false
	var end_of_content := false
	if not GameSession.active_level_playlist.is_empty():
		section_complete = GameSession.is_last_in_playlist(_current_level)
	else:
		section_complete = LevelCatalog.is_last_level_in_section(_current_level)
		has_next_section = LevelCatalog.has_next_section(_current_level)
		end_of_content = _is_campaign_end_of_content(_current_level)
	if kleared_overlay != null:
		kleared_overlay.show_result(
			stars,
			section_complete,
			has_next_section,
			end_of_content,
			GameSession.next_routes_to_unlock_ceremony(_current_level)
		)
		_sync_remove_ads_button()
		kleared_overlay.play()
	if not GameSession.audit_play:
		Ads.notify_level_cleared()
	_update_undo_button()


func _on_life_lost(remaining_lives: int) -> void:
	_update_lives_hud(remaining_lives)
	_maybe_show_heart_tip(remaining_lives)


func _ensure_heart_tip() -> void:
	if _heart_tip != null and is_instance_valid(_heart_tip):
		return
	_heart_tip = GameTipToastScript.new()
	_heart_tip.name = "HeartTipToast"
	$UI.add_child(_heart_tip)


func _hide_heart_tip() -> void:
	if _heart_tip != null and is_instance_valid(_heart_tip):
		_heart_tip.hide_tip()


func _maybe_show_heart_tip(remaining_lives: int) -> void:
	if GameSession.has_seen_heart_tip():
		return
	## Don't fight the game-over modal if this was the last heart.
	if remaining_lives <= 0:
		return
	if GameSession.playtest_mode or GameSession.audit_play:
		return
	if GameSession.is_daily_play(_current_level):
		return
	if _intro_playing or _is_tutorial_open():
		return
	if game_over_modal != null and game_over_modal.visible:
		return
	_ensure_heart_tip()
	GameSession.mark_heart_tip_seen()
	_heart_tip.present(tr("UI_HEART_TIP"), lives_hud)


func _on_game_over() -> void:
	_hide_heart_tip()
	Sfx.play_fail()
	game_over_modal.show_modal()


func _on_replay_level_pressed() -> void:
	_restart_level()


func _on_game_over_level_select_pressed() -> void:
	_go_back()


func _on_level_complete_closed() -> void:
	_set_next_level_hud_visible(_won_level and not GameSession.playtest_mode)
	_update_undo_button()


func _set_next_level_hud_visible(show: bool) -> void:
	if next_level_hud_button == null:
		return
	next_level_hud_button.visible = show
	next_level_hud_button.disabled = not show or _intro_playing


func _on_next_level_hud_pressed() -> void:
	_on_next_level_pressed()


func _on_next_level_pressed() -> void:
	if GameSession.playtest_mode:
		_go_to_level_creator()
		return
	if _leave_audit_play():
		return
	if _won_level and _try_interstitial(_advance_to_next_level):
		return
	_advance_to_next_level()


func _advance_to_next_level() -> void:
	## This win opened a new dimension: Next goes to the map, where the unlock
	## ceremony plays, instead of on to another level.
	if _won_level and GameSession.next_routes_to_unlock_ceremony(_current_level):
		get_tree().change_scene_to_file(LEVEL_SELECT_SCENE)
		return
	var next_level := GameSession.get_next_level(_current_level)
	if next_level != null:
		GameSession.set_level(next_level)
		get_tree().change_scene_to_file(GAME_SCENE)
		return
	if GameSession.active_level_playlist.is_empty():
		var first_level := LevelCatalog.get_first_level_of_next_section(_current_level)
		if first_level != null:
			GameSession.set_level(first_level)
			get_tree().change_scene_to_file(GAME_SCENE)
			return
		if _is_campaign_end_of_content(_current_level):
			_go_to_dimension_map()
			return
	## Dailies (one-level playlist) and Tutorial go back where they came from.
	get_tree().change_scene_to_file(GameSession.get_return_scene())


## Last playable campaign level: no next level in this dimension and no
## playable next dimension. Tutorial (side branch) keeps its own Continue flow.
func _is_campaign_end_of_content(level: LevelConfig) -> bool:
	if level == null or not GameSession.active_level_playlist.is_empty():
		return false
	var context: Dictionary = LevelCatalog.find_level_context(level.level_id)
	if context.is_empty():
		return false
	if LevelCatalog.is_tutorial_dimension(int(context.section_index)):
		return false
	if GameSession.get_next_level(level) != null:
		return false
	return LevelCatalog.get_first_level_of_next_section(level) == null


func _go_to_dimension_map() -> void:
	## Same reverse dive the dimension screen's back button plays.
	GameSession.pending_map_zoom_out = true
	get_tree().change_scene_to_file(LEVEL_SELECT_SCENE)


func _on_remove_ads_pressed() -> void:
	Ads.purchase_remove_ads()


func _on_share_pressed() -> void:
	var stars := GameSession.get_level_stars(_current_level.level_id)
	var share_text := tr("UI_SHARE_MESSAGE") % [stars, tr(_current_level.level_name_key)]
	DisplayServer.clipboard_set(share_text)
	if OS.is_debug_build():
		print(share_text)


func _update_lives_hud(remaining_lives: int) -> void:
	if lives_hud == null:
		return
	var max_lives := board.starting_lives if board else 3
	lives_hud.set_lives(remaining_lives, max_lives)
	lives_hud.visible = not _won_level

