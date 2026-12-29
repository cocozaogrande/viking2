class_name Hud
extends Control
## Everything drawn over the fight: bars, callouts, prompts and round marks.

var names: Array[String] = ["kari", "eirik"]
var wins := [0, 0]
var goal := 2
var fighters: Array = []
var shown := 0.0
var want := 0.0
var danger := [0.0, 0.0]
var danger_at := [Vector2.ZERO, Vector2.ZERO]
var prompt := ""
var help := ""
var debug_text := ""
var speed_text := ""  # shown when the game runs slowly, or with F8
var _since_draw := 0.0
var _points := PackedVector2Array()
var _colors := PackedColorArray()
var _indices := PackedInt32Array()
var _words: Array[Array] = []
var _ghost := [100.0, 100.0]
var _ghost_wait := [0.0, 0.0]
var _hp := [100.0, 100.0]
var _calls: Array[Dictionary] = []
var _banner := ""
var _banner_sub := ""
var _banner_time := 0.0
var _banner_total := 1.0
var _combo := [0, 0]
var _combo_time := [0.0, 0.0]
var _combo_damage := [0.0, 0.0]
var _time := 0.0


func _ready() -> void:
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	mouse_filter = MOUSE_FILTER_IGNORE


func reset() -> void:
	_ghost = [100.0, 100.0]
	_hp = [100.0, 100.0]
	_calls.clear()
	danger = [0.0, 0.0]
	_combo = [0, 0]


func call_out(key: String, side: int, color := Look.BONE) -> void:
	_calls = _calls.filter(func(c: Dictionary) -> bool: return c.side != side)
	_calls.append({"text": tr(key), "side": side, "time": 1.0, "color": color})


func banner(text: String, sub := "", sec := 1.6) -> void:
	_banner = text
	_banner_sub = sub
	_banner_time = sec
	_banner_total = sec


func combo(side: int, n: int, damage: float) -> void:
	_combo_damage[side] = damage + (_combo_damage[side] if n > 1 else 0.0)
	_combo[side] = n
	_combo_time[side] = 1.1


func update_hud(dt: float) -> void:
	_time += dt
	shown = move_toward(shown, want, dt * 3.0)
	_banner_time -= dt
	for c in _calls:
		c.time -= dt
	_calls = _calls.filter(func(c: Dictionary) -> bool: return c.time > 0.0)
	for i in fighters.size():
		danger[i] = maxf(0.0, danger[i] - dt)
		_combo_time[i] = maxf(0.0, _combo_time[i] - dt)
		var hp: float = fighters[i].hp
		if hp < _hp[i] - 0.01:
			_ghost_wait[i] = 0.55
		_hp[i] = hp
		_ghost_wait[i] -= dt
		if _ghost_wait[i] <= 0.0 or _ghost[i] < hp:
			_ghost[i] = move_toward(_ghost[i], hp, dt * 55.0)
	# Thirty redraws a second are enough for bars, and each one uploads every shape again.
	_since_draw += dt
	if _since_draw >= 1.0 / 31.0 or dt == 0.0:
		_since_draw = 0.0
		queue_redraw()


func _text(font: Font, at: Vector2, s: String, size_: int, color: Color, align := HORIZONTAL_ALIGNMENT_LEFT) -> void:
	var w := font.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, size_).x
	if align == HORIZONTAL_ALIGNMENT_CENTER:
		at.x -= w / 2.0
	elif align == HORIZONTAL_ALIGNMENT_RIGHT:
		at.x -= w
	_words.append([font, size_, at, s, color])


# Shapes and words are collected and drawn in as few batches as possible. One draw per bar made the browser's calls for the
# interface outnumber those for the whole arena.

func _poly(points: PackedVector2Array, color: Color) -> void:
	var first := _points.size()
	for p in points:
		_points.append(p)
		_colors.append(color)
	for i in range(1, points.size() - 1):
		_indices.append_array([first, first + i, first + i + 1])


func _disc(at: Vector2, r: float, color: Color) -> void:
	var ring := PackedVector2Array()
	for i in 20:
		ring.append(at + Vector2.from_angle(TAU * i / 20) * r)
	_poly(ring, color)


func _flush() -> void:
	if _indices:
		RenderingServer.canvas_item_add_triangle_array(get_canvas_item(), _indices, _points, _colors)
	_points.clear()
	_colors.clear()
	_indices.clear()
	_words.sort_custom(func(a: Array, b: Array) -> bool: return a[1] < b[1])
	for t in _words:
		draw_string_outline(t[0], t[2], t[3], HORIZONTAL_ALIGNMENT_LEFT, -1, t[1], 6, Color(Look.NIGHT, t[4].a * 0.75))
	for t in _words:
		draw_string(t[0], t[2], t[3], HORIZONTAL_ALIGNMENT_LEFT, -1, t[1], t[4])
	_words.clear()


func _bar(x: float, y: float, w: float, h: float, value: float, color: Color, flip: bool, alpha: float, ghost := -1.0) -> void:
	var slant := h * 0.7
	var part := func(v: float, c: Color) -> void:
		var ww := w * clampf(v, 0.0, 1.0)
		if ww < 1.0:
			return
		var x0 := x if not flip else x + w - ww
		var s := slant if not flip else -slant
		_poly(PackedVector2Array([Vector2(x0, y), Vector2(x0 + ww, y), Vector2(x0 + ww - s, y + h), Vector2(x0 - s, y + h)]), c)
	part.call(1.0, Color(Look.NIGHT, 0.72 * alpha))
	if ghost >= 0.0:
		part.call(ghost, Color(0.95, 0.85, 0.65, 0.8 * alpha))
	part.call(value, Color(color, alpha))


func _draw() -> void:
	var w := size.x
	var h := size.y
	if speed_text:
		_text(Look.text, Vector2(w / 2.0, 20.0), speed_text, 14, Color(1, 1, 1, 0.8), HORIZONTAL_ALIGNMENT_CENTER)
	if fighters.size() == 2 and shown > 0.01:
		_draw_fighter(0, 34.0, false)
		_draw_fighter(1, w - 34.0, true)
		if prompt:
			var pulse := 0.75 + 0.25 * sin(_time * 9.0)
			_text(Look.bold, Vector2(w / 2, h - 92), prompt, 26, Color(Look.OCHRE, shown * pulse), HORIZONTAL_ALIGNMENT_CENTER)
		if help:
			_text(Look.text, Vector2(w / 2, h - 26), help, 18, Color(Look.BONE, shown * 0.75), HORIZONTAL_ALIGNMENT_CENTER)
	for i in 2:
		if danger[i] > 0.0:
			var k: float = clampf(danger[i] / 0.25, 0.0, 1.0)
			var c := Color(1.0, 0.16, 0.08, k)
			var p: Vector2 = danger_at[i]
			for a in 4:
				var d := Vector2.from_angle(a * PI / 2 + 0.785)
				var n := Vector2(-d.y, d.x)
				_poly(PackedVector2Array([p + d * 64, p + n * 5, p - n * 5]), c)
			_disc(p, 9, Color(1, 0.85, 0.7, k))
	if _banner_time > 0.0:
		var t := _banner_total - _banner_time
		var a := clampf(t / 0.18, 0, 1) * clampf(_banner_time / 0.35, 0, 1)
		var y := h * 0.36
		_poly(PackedVector2Array([Vector2(0, y - 66), Vector2(w, y - 66), Vector2(w, y + (38 if _banner_sub.is_empty() else 68)), Vector2(0, y + (38 if _banner_sub.is_empty() else 68))]), Color(Look.NIGHT, 0.5 * a))
		_text(Look.title, Vector2(w / 2, y + 12), _banner, 68, Color(Look.BONE, a), HORIZONTAL_ALIGNMENT_CENTER)
		if _banner_sub:
			_text(Look.text, Vector2(w / 2, y + 50), _banner_sub, 26, Color(Look.OCHRE, a), HORIZONTAL_ALIGNMENT_CENTER)
	if debug_text:
		var y := 150.0
		for line in debug_text.split("\n"):
			_text(Look.text, Vector2(30, y), line, 17, Look.BONE)
			y += 21
	_flush()


func _draw_fighter(i: int, x: float, flip: bool) -> void:
	var f: Dictionary = fighters[i]
	var a := shown
	var w := minf(440.0, size.x * 0.36)
	var x0 := x if not flip else x - w
	var hp: float = f.hp / 100.0
	var low := hp < 0.25
	var color := Look.TEAM[names[i]] as Color
	if low:
		color = color.lerp(Color(1.0, 0.35, 0.25), 0.5 + 0.5 * sin(_time * 8.0))
	var align := HORIZONTAL_ALIGNMENT_RIGHT if flip else HORIZONTAL_ALIGNMENT_LEFT
	_text(Look.title, Vector2(x, 44), tr(names[i]), 27, Color(Look.BONE, a), align)
	_bar(x0, 54, w, 17, hp, color, flip, a, _ghost[i] / 100.0)
	var stamina := Color(0.86, 0.80, 0.58) if not f.winded else Color(0.55, 0.52, 0.48).lerp(Look.BLOOD, 0.5 + 0.5 * sin(_time * 10.0))
	_bar(x0 + (0.0 if not flip else w * 0.3), 75, w * 0.7, 7, f.stamina / 100.0, stamina, flip, a)
	var fury: float = f.fury / 100.0
	var rage := Look.BLOOD if fury < 1.0 else Look.BLOOD.lerp(Color(1.0, 0.5, 0.15), 0.5 + 0.5 * sin(_time * 7.0))
	if f.berserk > 0:
		fury = f.berserk / 600.0
		rage = Color(1.0, 0.42, 0.12)
	_bar(x0 + (0.0 if not flip else w * 0.45), 86, w * 0.55, 6, fury, rage, flip, a)
	for k in 3:  # instinct marks
		var px := (x0 + w * 0.76 + k * 22.0) if not flip else (x0 + w * 0.24 - k * 22.0)
		var p := Vector2(px, 85)
		var pts := PackedVector2Array([p + Vector2(0, -8), p + Vector2(6, 0), p + Vector2(0, 8), p + Vector2(-6, 0)])
		_poly(pts, Color(Look.STEEL if k < f.instinct else Look.NIGHT, a * (1.0 if k < f.instinct else 0.6)))
	if names[i] == "eirik" and f.shield > 0.0:
		_bar(x0 + (0.0 if not flip else w * 0.7), 96, w * 0.3, 4, f.shield / 100.0, Color(0.62, 0.47, 0.30), flip, a)
	for k in 3:  # throwing spears left
		var q := Vector2(x0 + 8.0 + k * 17.0, 98) if not flip else Vector2(x0 + w - 22.0 - k * 17.0, 98)
		var on: bool = k < f.spears
		var c := Color(Look.OCHRE if on else Look.NIGHT, a * (1.0 if on else 0.6))
		_poly(PackedVector2Array([q + Vector2(-0.7, 13.3), q + Vector2(0.7, 14.7), q + Vector2(9.7, 3.7), q + Vector2(8.3, 2.3)]), c)
		_poly(PackedVector2Array([q + Vector2(14, -3), q + Vector2(11.5, 5), q + Vector2(6.5, 1)]), c)
	for k in goal:  # rounds won
		var c := Vector2(x0 + w + 26.0 + k * 24.0, 62) if not flip else Vector2(x0 - 26.0 - k * 24.0, 62)
		_disc(c, 9, Color(Look.NIGHT, 0.75 * a))
		_disc(c, 8.8, Color(Look.OCHRE, a))
		_disc(c, 7.2, Look.NIGHT if a > 0.99 else Color(Look.NIGHT, a))
		if k < wins[i]:
			_disc(c, 5.5, Color(Look.OCHRE, a))
	# Posture grows from the middle, low on the screen, close to where the eyes are.
	var posture: float = f.posture / 100.0
	if posture > 0.02 or f.broken:
		var pw := minf(250.0, size.x * 0.2)
		var px := size.x / 2.0 - 8.0 - pw if not flip else size.x / 2.0 + 8.0
		var hot := Color(0.95, 0.78, 0.32).lerp(Color(1.0, 0.25, 0.1), smoothstep(0.5, 1.0, posture))
		if f.broken:
			posture = 1.0
			hot = Color(1, 0.3, 0.12).lerp(Color.WHITE, 0.5 + 0.5 * sin(_time * 22.0))
		_bar(px, size.y - 64, pw, 8, posture, hot, not flip, a)
	for c in _calls:
		if c.side == i:
			var k: float = c.time
			var at := Vector2(x, 134) + Vector2((1.0 - minf(1.0, (1.0 - k) * 8.0)) * (-40.0 if not flip else 40.0), 0)
			_text(Look.bold, at, c.text, 28, Color(c.color, a * clampf(k * 4.0, 0, 1)), align)
	if _combo_time[i] > 0.0 and _combo[i] > 1:
		var pop := 1.0 + 0.5 * clampf((_combo_time[i] - 0.98) * 8.0, 0.0, 1.0)
		_text(Look.title, Vector2(x, 184), "%d" % _combo[i], roundi(46 * pop), Color(Look.OCHRE, a * minf(1.0, _combo_time[i] * 3.0)), align)
		_text(Look.text, Vector2(x, 208), "%d %s" % [roundi(_combo_damage[i]), tr("DAMAGE")], 18, Color(Look.BONE, 0.8 * a * minf(1.0, _combo_time[i] * 3.0)), align)
		var nx := x + (46.0 if not flip else -46.0)
		_text(Look.text, Vector2(nx, 182), tr("HITS"), 22, Color(Look.BONE, a * minf(1.0, _combo_time[i] * 3.0)), align)
