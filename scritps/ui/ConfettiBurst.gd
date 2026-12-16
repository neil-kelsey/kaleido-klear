extends RefCounted

## Diamond confetti burst shared by the level-cleared sting (LevelKlearedOverlay)
## and the new-dimension unlock ceremony (DimensionMap). Pure data + drawing:
## the owner calls spawn(), then step() each frame, and draw_on() from a
## CanvasItem's _draw().

const BURST_COUNT := 58
const SPARKLE_COUNT := 18

const DIAMOND_COLORS := [
	Color(0.00, 0.72, 0.92),
	Color(0.22, 0.42, 0.95),
	Color(0.68, 0.24, 0.95),
	Color(0.95, 0.18, 0.62),
	Color(0.95, 0.45, 0.12),
	Color(0.92, 0.72, 0.08),
	Color(0.12, 0.78, 0.38),
	Color(0.42, 0.92, 0.22),
]

var bits: Array[Dictionary] = []
var gravity := 2100.0


func is_empty() -> bool:
	return bits.is_empty()


func clear() -> void:
	bits.clear()


func spawn(
	origin: Vector2,
	viewport_size: Vector2,
	burst_count: int = BURST_COUNT,
	sparkle_count: int = SPARKLE_COUNT
) -> void:
	bits.clear()
	gravity = maxf(viewport_size.y * 0.55, 420.0)
	var scale := maxf(viewport_size.y / 915.0, 0.85)
	for i in burst_count:
		bits.append(_make_bit(origin, scale, false))
	for i in sparkle_count:
		bits.append(_make_bit(origin, scale, true))


func step(delta: float, viewport_size: Vector2) -> void:
	var pad := 90.0
	var next: Array[Dictionary] = []
	for bit in bits:
		var vel: Vector2 = bit.vel
		vel.y += gravity * delta
		vel *= exp(-0.55 * delta)
		bit.vel = vel
		bit.pos = bit.pos + vel * delta
		if vel.length() > 28.0:
			var align := vel.angle() + PI * 0.5
			bit.rot = lerp_angle(bit.rot, align, 1.0 - exp(-14.0 * delta))
		var pos: Vector2 = bit.pos
		if pos.y < viewport_size.y + pad and pos.x > -pad and pos.x < viewport_size.x + pad:
			next.append(bit)
	bits = next


func draw_on(item: CanvasItem) -> void:
	for bit in bits:
		_draw_diamond(item, bit)


func _make_bit(origin: Vector2, scale: float, sparkle: bool) -> Dictionary:
	var angle := randf() * TAU
	if randf() < 0.62:
		angle = lerp_angle(angle, -PI * 0.5, randf_range(0.35, 0.88))
	var speed := randf_range(280.0, 680.0) * scale
	if sparkle:
		speed *= randf_range(0.55, 0.9)
	var vel := Vector2.from_angle(angle) * speed
	vel.y -= randf_range(80.0, 280.0) * scale
	var length := randf_range(22.0, 46.0) * scale
	if sparkle:
		length *= randf_range(0.38, 0.58)
	var width := length * randf_range(0.18, 0.30)
	if sparkle:
		width = length * randf_range(0.32, 0.46)
	var color: Color = DIAMOND_COLORS[randi() % DIAMOND_COLORS.size()]
	if sparkle:
		color = Color(1.0, 1.0, 1.0, 0.96)
	return {
		"pos": origin + vel.normalized() * randf_range(4.0, 18.0),
		"vel": vel,
		"rot": vel.angle() + PI * 0.5,
		"length": length,
		"width": width,
		"color": color,
		"sparkle": sparkle,
	}


func _draw_diamond(item: CanvasItem, bit: Dictionary) -> void:
	var pos: Vector2 = bit.pos
	var rot: float = bit.rot
	var half_l: float = bit.length * 0.5
	var half_w: float = bit.width * 0.5
	var local := PackedVector2Array([
		Vector2(0.0, -half_l),
		Vector2(half_w, 0.0),
		Vector2(0.0, half_l),
		Vector2(-half_w, 0.0),
	])
	var pts := PackedVector2Array()
	var cs := cos(rot)
	var sn := sin(rot)
	for p in local:
		pts.append(pos + Vector2(p.x * cs - p.y * sn, p.x * sn + p.y * cs))
	var color: Color = bit.color
	var shadow := Color(0.05, 0.06, 0.1, 0.28)
	var shadow_pts := PackedVector2Array()
	var shadow_off := Vector2(0.0, bit.length * 0.08)
	for p in pts:
		shadow_pts.append(p + shadow_off)
	item.draw_colored_polygon(shadow_pts, shadow)
	if bit.sparkle:
		var glow := color
		glow.a = 0.22
		var glow_pts := PackedVector2Array()
		for p in local:
			var q := p * 1.55
			glow_pts.append(pos + Vector2(q.x * cs - q.y * sn, q.x * sn + q.y * cs))
		item.draw_colored_polygon(glow_pts, glow)
	item.draw_colored_polygon(pts, color)
