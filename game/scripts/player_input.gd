class_name PlayerInput
extends RefCounted
## Collects the devices of one player into a stick and a button mask. Presses between two frames are kept.

const LIGHT := 1
const HEAVY := 2
const DODGE := 4
const BLOCK := 8
const CHARGE := 16
const GRAB := 32
const KICK := 64
const EXEC := 128
const JUMP := 256
const BREATH := 512
const SPRINT := 1024
const THROW := 2048

const KEYS := {
	KEY_J: LIGHT, KEY_K: HEAVY, KEY_L: BLOCK, KEY_SPACE: JUMP, KEY_I: CHARGE, KEY_U: KICK, KEY_O: GRAB, KEY_H: EXEC,
	KEY_E: HEAVY, KEY_R: CHARGE, KEY_F: KICK, KEY_G: GRAB, KEY_Q: EXEC, KEY_C: BREATH, KEY_V: DODGE, KEY_SHIFT: DODGE | SPRINT,
	KEY_T: THROW, KEY_Y: THROW,
}
const MOUSE := {MOUSE_BUTTON_LEFT: LIGHT, MOUSE_BUTTON_RIGHT: BLOCK, MOUSE_BUTTON_MIDDLE: HEAVY}

## Shown in the interface: [action key, keyboard, gamepad].
const LABELS := [
	["A_MOVE", "WASD", "LS"], ["A_LIGHT", "Mouse 1 / J", "X"], ["A_HEAVY", "E / K", "Y"], ["A_BLOCK", "Mouse 2 / L", "LB"],
	["A_JUMP", "Espaço|Space", "A"], ["A_DODGE", "Shift / V", "B"], ["A_CHARGE", "R / I", "RB"], ["A_KICK", "F / U", "Y + B"],
	["A_GRAB", "G / O", "X + A"], ["A_THROW", "T / Y", "D-pad ↑"], ["A_EXEC", "Q / H", "LT + Y"], ["A_BREATH", "C", "LT + A"], ["A_SPRINT", "Shift", "L3"],
]

var keyboard := true
var pad := -1  # -1 any, -2 none
var touch_stick := Vector2.ZERO
var touch_buttons := 0
var _held := {}
var _tapped := 0


func label(action: String) -> String:
	for row: Array in LABELS:
		if row[0] == action:
			if Device.last == Device.PAD:
				return row[2]
			var parts: PackedStringArray = row[1].split("|")
			return parts[-1] if TranslationServer.get_locale().begins_with("en") else parts[0]
	return ""


func feed(event: InputEvent) -> void:
	var bit := 0
	if keyboard and event is InputEventKey and not event.echo:
		bit = KEYS.get(event.physical_keycode, 0)
	elif keyboard and event is InputEventMouseButton and event.device != InputEvent.DEVICE_ID_EMULATION:
		bit = MOUSE.get(event.button_index, 0)
	if bit:
		if event.pressed:
			_held[_id(event)] = bit
			_tapped |= bit
		else:
			_held.erase(_id(event))
	if pad != -2 and event is InputEventJoypadButton and event.pressed and (pad == -1 or event.device == pad):
		_tapped |= _pad_button(event.device, event.button_index)


func _id(event: InputEvent) -> int:
	return event.physical_keycode if event is InputEventKey else -event.button_index


func release_all() -> void:
	_held.clear()
	_tapped = 0
	touch_buttons = 0
	touch_stick = Vector2.ZERO


func _pads() -> Array:
	if pad == -2:
		return []
	return Input.get_connected_joypads() if pad == -1 else [pad]


func _pad_button(d: int, b: int) -> int:
	var mod := Input.get_joy_axis(d, JOY_AXIS_TRIGGER_LEFT) > 0.4
	match b:
		JOY_BUTTON_X: return GRAB if Input.is_joy_button_pressed(d, JOY_BUTTON_A) else LIGHT
		JOY_BUTTON_Y: return EXEC if mod else (KICK if Input.is_joy_button_pressed(d, JOY_BUTTON_B) else HEAVY)
		JOY_BUTTON_A: return BREATH if mod else (GRAB if Input.is_joy_button_pressed(d, JOY_BUTTON_X) else JUMP)
		JOY_BUTTON_B: return KICK if Input.is_joy_button_pressed(d, JOY_BUTTON_Y) else DODGE
		JOY_BUTTON_LEFT_SHOULDER: return BLOCK
		JOY_BUTTON_RIGHT_SHOULDER: return CHARGE
		JOY_BUTTON_LEFT_STICK: return SPRINT
		JOY_BUTTON_DPAD_LEFT: return KICK
		JOY_BUTTON_DPAD_RIGHT: return GRAB
		JOY_BUTTON_DPAD_UP: return THROW
	return 0


## Returns [stick, buttons] with the stick pointing up on screen as +y.
func read() -> Array:
	var stick := touch_stick
	var buttons := touch_buttons
	if keyboard:
		for id: int in _held:
			buttons |= _held[id]
		var k := func(a: Key, b: Key) -> float: return 1.0 if Input.is_physical_key_pressed(a) or Input.is_physical_key_pressed(b) else 0.0
		stick += Vector2(k.call(KEY_D, KEY_RIGHT) - k.call(KEY_A, KEY_LEFT), k.call(KEY_W, KEY_UP) - k.call(KEY_S, KEY_DOWN))
	for d: int in _pads():
		var v := Vector2(Input.get_joy_axis(d, JOY_AXIS_LEFT_X), -Input.get_joy_axis(d, JOY_AXIS_LEFT_Y))
		if v.length() > 0.18:
			stick += v
		for b: int in [JOY_BUTTON_X, JOY_BUTTON_Y, JOY_BUTTON_A, JOY_BUTTON_LEFT_SHOULDER, JOY_BUTTON_LEFT_STICK]:
			if Input.is_joy_button_pressed(d, b):
				buttons |= _pad_button(d, b)
	buttons |= _tapped
	_tapped = 0
	return [stick.limit_length(1.0), buttons]
