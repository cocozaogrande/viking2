class_name Device
extends RefCounted
## Remembers which kind of device was used last, for prompts and on-screen controls.

enum {KEYS, PAD, TOUCH}
static var last := KEYS


static func feed(event: InputEvent) -> void:
	if event is InputEventScreenTouch or event is InputEventScreenDrag:
		last = TOUCH
	elif event is InputEventJoypadButton or (event is InputEventJoypadMotion and absf(event.axis_value) > 0.5):
		last = PAD
	elif event is InputEventKey or (event is InputEventMouseButton and event.device != InputEvent.DEVICE_ID_EMULATION):
		last = KEYS
