extends RefCounted
class_name FaVector

## HUD + map icons: Font Awesome 4.7 webfont via draw_string.
## Map award stars stay custom polygons.

const LOCK_STEEL := Color(0.46, 0.50, 0.56, 1.0)

const FA_FONT: Font = preload("res://assets/fonts/FontAwesome.otf")

const FA_CHARS := {
	"arrow-left": "\uf060",
	"arrow-right": "\uf061",
	"refresh": "\uf021",
	"undo": "\uf0e2",
	"bullseye": "\uf140",
	"play": "\uf04b",
	"floppy-disk": "\uf0c7",
	"save": "\uf0c7",
	"xmark": "\uf00d",
	"gear": "\uf013",
	"angles-right": "\uf101",
	"chevron-right": "\uf054",
	"chevron-down": "\uf078",
	"lock": "\uf023",
	"check": "\uf00c",
	"star": "\uf005",
	"fire": "\uf06d",
	"heart": "\uf004",
	"question-circle": "\uf059",
	"pencil": "\uf040",
	"th": "\uf00a",
	"plus": "\uf067",
	"trash": "\uf1f8",
	"bars": "\uf0c9",
}


static func draw_lock(item: CanvasItem, center: Vector2, height: float, fill: Color = LOCK_STEEL) -> void:
	_draw_fa_char(item, "lock", center, height, fill, 2.0, 1.0)


## Animated padlock for the dimension-unlock ceremony. open_t 0 = closed (looks
## like draw_lock), 1 = shackle lifted and swung clear of the body. alpha fades it.
static func draw_lock_opening(
	item: CanvasItem,
	center: Vector2,
	height: float,
	open_t: float,
	alpha: float = 1.0,
	fill: Color = LOCK_STEEL
) -> void:
	if alpha <= 0.0:
		return
	var h := height
	var body_w := h * 0.84
	var body_h := h * 0.52
	var body_top := center.y + h * 0.5 - body_h
	var body_rect := Rect2(center.x - body_w * 0.5, body_top, body_w, body_h)
	var arch_r := h * 0.235
	var leg_len := h * 0.17
	var stroke := maxf(h * 0.13, 2.5)
	# Shackle outline, closed pose: left leg base -> up -> arch -> right leg base.
	var base_y := body_top + stroke * 0.5
	var arch_cy := body_top - leg_len
	var pts := PackedVector2Array()
	pts.append(Vector2(center.x - arch_r, base_y))
	pts.append(Vector2(center.x - arch_r, arch_cy))
	var steps := 12
	for i in range(1, steps):
		var a := PI + PI * float(i) / float(steps)
		pts.append(Vector2(center.x + cos(a) * arch_r, arch_cy + sin(a) * arch_r))
	pts.append(Vector2(center.x + arch_r, arch_cy))
	pts.append(Vector2(center.x + arch_r, base_y))
	var ease_t := clampf(open_t, 0.0, 1.0)
	var lift := h * 0.2 * ease_t
	var swing := 0.42 * ease_t
	var pivot := Vector2(center.x + arch_r, base_y)
	var moved := PackedVector2Array()
	for p in pts:
		var q := (p - pivot).rotated(swing) + pivot
		q.y -= lift
		moved.append(q)
	var dark := Color(0.15, 0.12, 0.08, 0.9 * alpha)
	var white := Color(1, 1, 1, 0.95 * alpha)
	var steel := Color(fill.r, fill.g, fill.b, fill.a * alpha)
	# Three passes (dark rim, white rim, steel) so the round end caps merge cleanly.
	var passes := [[stroke + 3.0, dark], [stroke + 1.0, white], [stroke, steel]]
	for pass_def in passes:
		var w: float = pass_def[0]
		var col: Color = pass_def[1]
		item.draw_polyline(moved, col, w, true)
		item.draw_circle(moved[0], w * 0.5, col)
		item.draw_circle(moved[moved.size() - 1], w * 0.5, col)
	# Body (drawn after the shackle so the legs tuck into it).
	item.draw_rect(body_rect.grow(1.5), dark, true)
	item.draw_rect(body_rect.grow(0.5), white, true)
	item.draw_rect(body_rect, steel, true)
	var hole := Color(0.15, 0.12, 0.08, 0.85 * alpha)
	var hc := body_rect.get_center() + Vector2(0.0, -h * 0.02)
	item.draw_circle(hc, h * 0.07, hole)
	item.draw_rect(Rect2(hc.x - h * 0.028, hc.y, h * 0.056, h * 0.15), hole, true)


static func draw_check(item: CanvasItem, center: Vector2, height: float, fill: Color = Color(0.95, 0.78, 0.2, 1.0)) -> void:
	_draw_fa_char(item, "check", center, height, fill, 2.0, 1.0)


static func draw_star(
	item: CanvasItem,
	center: Vector2,
	height: float,
	fill: Color = Color(0.95, 0.78, 0.2, 1.0),
	black_w: float = 0.0,
	white_w: float = 0.0
) -> void:
	_draw_fa_char(item, "star", center, height, fill, black_w, white_w)


static func award_star_points(center: Vector2, radius: float) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for i in 5:
		var outer_a := -PI * 0.5 + float(i) * TAU / 5.0
		pts.append(center + Vector2(cos(outer_a), sin(outer_a)) * radius)
		var inner_a := outer_a + TAU / 10.0
		pts.append(center + Vector2(cos(inner_a), sin(inner_a)) * radius * 0.42)
	return pts


static func draw_award_star(
	item: CanvasItem,
	center: Vector2,
	radius: float,
	black_w: float = 2.0,
	white_w: float = 1.0
) -> void:
	## Map camera-zoom path: hairline rims (looks sharp when zoomed ~2.35×).
	var pts := award_star_points(center, radius)
	item.draw_colored_polygon(pts, Color(0.95, 0.78, 0.2, 1.0))
	item.draw_polyline(pts + PackedVector2Array([pts[0]]), Color(0.15, 0.12, 0.08, 0.85), black_w, true)
	item.draw_polyline(pts + PackedVector2Array([pts[0]]), Color(1, 1, 1, 0.9), white_w, true)


static func draw_award_star_hud(item: CanvasItem, center: Vector2, radius: float) -> void:
	## Same star as the map, but rims are filled offsets so 1:1 UI pixels stay sharp.
	var gold := award_star_points(center, radius)
	var black_out := Geometry2D.offset_polygon(gold, maxf(radius * 0.18, 2.4))
	var white_out := Geometry2D.offset_polygon(gold, maxf(radius * 0.09, 1.2))
	if not black_out.is_empty():
		item.draw_colored_polygon(black_out[0], Color(0.15, 0.12, 0.08, 0.9))
	if not white_out.is_empty():
		item.draw_colored_polygon(white_out[0], Color(1, 1, 1, 0.95))
	item.draw_colored_polygon(gold, Color(0.95, 0.78, 0.2, 1.0))


static func draw_named(item: CanvasItem, name: String, center: Vector2, height: float, fill: Color) -> void:
	if name == "lock" or name == "check":
		_draw_fa_char(item, name, center, height, fill, 2.0, 1.0)
		return
	_draw_fa_char(item, name, center, height, fill)


static func _draw_fa_char(
	item: CanvasItem,
	name: String,
	center: Vector2,
	height: float,
	fill: Color,
	black_w: float = 0.0,
	white_w: float = 0.0
) -> void:
	if not FA_CHARS.has(name):
		push_warning("FaVector: unknown icon '%s'" % name)
		return
	var ch: String = FA_CHARS[name]
	var fs := maxi(12, int(round(height)))
	var sz := FA_FONT.get_string_size(ch, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
	var pos := Vector2(center.x - sz.x * 0.5, center.y - sz.y * 0.5 + FA_FONT.get_ascent(fs))
	if black_w > 0.0:
		item.draw_string_outline(
			FA_FONT, pos, ch, HORIZONTAL_ALIGNMENT_LEFT, -1, fs,
			maxi(1, int(round(black_w + white_w))),
			Color(0.15, 0.12, 0.08, 0.9)
		)
	if white_w > 0.0:
		item.draw_string_outline(
			FA_FONT, pos, ch, HORIZONTAL_ALIGNMENT_LEFT, -1, fs,
			maxi(1, int(round(white_w))),
			Color(1, 1, 1, 0.95)
		)
	item.draw_string(FA_FONT, pos, ch, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, fill)
