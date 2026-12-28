class_name TouchControls
extends Control
## On-screen stick and buttons for phones and tablets.

const REACH := 82.0
## Position from the bottom right corner, radius, bit, label.
const BUTTONS := [
	[Vector2(-118, -108), 58.0, PlayerInput.LIGHT, "T_LIGHT"], [Vector2(-250, -76), 48.0, PlayerInput.HEAVY, "T_HEAVY"],
	[Vector2(-92, -238), 48.0, PlayerInput.BLOCK, "T_BLOCK"], [Vector2(-218, -196), 48.0, PlayerInput.JUMP, "T_JUMP"],
	[Vector2(-362, -70), 46.0, PlayerInput.DODGE, "T_DODGE"], [Vector2(-326, -170), 36.0, PlayerInput.KICK, "T_KICK"],
	[Vector2(-300, -252), 36.0, PlayerInput.GRAB, "T_GRAB"], [Vector2(-196, -300), 36.0, PlayerInput.CHARGE, "T_CHARGE"],
	[Vector2(-72, -350), 40.0, PlayerInput.EXEC, "T_EXEC"], [Vector2(-416, -170), 32.0, PlayerInput.BREATH, "T_BREATH"],
	[Vector2(-474, -74), 40.0, PlayerInput.THROW, "T_THROW"],
]

signal pause_pressed

var input: PlayerInput
var fury_ready := false
var _stick_finger := -1
var _stick_at := Vector2.ZERO
var _stick := Vector2.ZERO
var _fingers := {}


func _ready() -> void:
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	mouse_filter = MOUSE_FILTER_IGNORE


func active() -> bool:
	var mode: int = Settings.values.touch
	return mode == 1 or (mode == 0 and Device.last == Device.TOUCH)


func release() -> void:
	_fingers.clear()
	_stick_finger = -1
	_stick = Vector2.ZERO
	_apply()


func handle(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		if event.pressed:
			if event.position.distance_to(Vector2(size.x / 2, 34)) < 46:
				pause_pressed.emit()
				return
			var bit := _hit(event.position)
			if bit:
				_fingers[event.index] = bit
				input._tapped |= bit
			elif event.position.x < size.x * 0.45 and _stick_finger < 0:
				_stick_finger = event.index
				_stick_at = event.position
				_stick = Vector2.ZERO
		else:
			_fingers.erase(event.index)
			if event.index == _stick_finger:
				_stick_finger = -1
				_stick = Vector2.ZERO
		_apply()
	elif event is InputEventScreenDrag:
		if event.index == _stick_finger:
			var d: Vector2 = event.position - _stick_at
			if d.length() > REACH:
				_stick_at = event.position - d.normalized() * REACH
				d = event.position - _stick_at
			_stick = Vector2(d.x, -d.y) / REACH
		elif _fingers.has(event.index):
			var bit := _hit(event.position)
			if bit and bit != _fingers[event.index]:
				_fingers[event.index] = bit
				input._tapped |= bit
		_apply()


func _hit(p: Vector2) -> int:
	var best := 0
	var near := 1.18
	for b: Array in BUTTONS:
		var d: float = p.distance_to(size + b[0]) / b[1]
		if d < near:
			near = d
			best = b[2]
	return best


func _apply() -> void:
	if input:
		input.touch_stick = _stick if _stick.length() > 0.15 else Vector2.ZERO
		var bits := 0
		for f: int in _fingers:
			bits |= _fingers[f]
		# Pushing the stick to its edge for a while means running.
		input.touch_buttons = bits


func _process(_dt: float) -> void:
	queue_redraw()


func _draw() -> void:
	if not active():
		return
	var home := Vector2(150, size.y - 140)
	var at := _stick_at if _stick_finger >= 0 else home
	draw_circle(at, REACH, Color(Look.NIGHT, 0.32))
	draw_arc(at, REACH, 0, TAU, 48, Color(Look.BONE, 0.35), 2.0, true)
	draw_circle(at + Vector2(_stick.x, -_stick.y) * REACH, 34, Color(Look.BONE, 0.42))
	for b: Array in BUTTONS:
		var c: Vector2 = size + b[0]
		var on: bool = _fingers.values().has(b[2])
		var tint := Look.OCHRE if on or (b[2] == PlayerInput.EXEC and fury_ready) else Look.BONE
		draw_circle(c, b[1], Color(Look.OCHRE if on else Look.NIGHT, 0.45))
		draw_arc(c, b[1], 0, TAU, 40, Color(tint, 0.75), 2.0, true)
		var label := tr(b[3])
		var fs := int(b[1] * 0.36)
		while Look.bold.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > b[1] * 1.8 and fs > 8:
			fs -= 1
		var w := Look.bold.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		draw_string(Look.bold, c + Vector2(-w / 2, fs * 0.36), label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(tint, 0.95))
	var p := Vector2(size.x / 2, 34)
	draw_circle(p, 24, Color(Look.NIGHT, 0.5))
	draw_rect(Rect2(p.x - 9, p.y - 10, 6, 20), Color(Look.BONE, 0.85))
	draw_rect(Rect2(p.x + 3, p.y - 10, 6, 20), Color(Look.BONE, 0.85))
