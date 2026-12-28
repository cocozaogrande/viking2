class_name Look
extends RefCounted
## Colours, fonts and the interface theme.

const BONE := Color(0.93, 0.88, 0.77)
const OCHRE := Color(0.87, 0.64, 0.29)
const BLOOD := Color(0.72, 0.16, 0.10)
const STEEL := Color(0.62, 0.70, 0.78)
const NIGHT := Color(0.035, 0.042, 0.055)
const TEAM := {"kari": Color(0.16, 0.56, 0.62), "eirik": Color(0.30, 0.50, 0.78), "torvald": Color(0.80, 0.25, 0.16)}

static var title: Font = load("res://assets/fonts/title.woff2")
static var text: Font = load("res://assets/fonts/text_500.woff2")
static var bold: Font = load("res://assets/fonts/text_700.woff2")


static func box(color: Color, border := Color.TRANSPARENT, width := 0, pad := 12) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = color
	s.border_color = border
	s.set_border_width_all(width)
	s.set_content_margin_all(pad)
	return s


static func theme() -> Theme:
	var t := Theme.new()
	t.default_font = text
	t.default_font_size = 22
	t.set_color("font_color", "Label", BONE)
	for type: String in ["Button", "OptionButton"]:
		t.set_font("font", type, bold)
		t.set_font_size("font_size", type, 26)
		t.set_color("font_color", type, Color(BONE, 0.78))
		t.set_color("font_hover_color", type, BONE)
		t.set_color("font_focus_color", type, Color.WHITE)
		t.set_color("font_pressed_color", type, OCHRE)
		t.set_color("font_hover_pressed_color", type, OCHRE)
		var normal := box(Color(NIGHT, 0.0), Color.TRANSPARENT, 0, 8)
		normal.content_margin_left = 20
		normal.content_margin_right = 20
		var focus := box(Color(OCHRE, 0.16), OCHRE, 0, 8)
		focus.border_width_left = 4
		focus.content_margin_left = 20
		t.set_stylebox("normal", type, normal)
		t.set_stylebox("hover", type, focus)
		t.set_stylebox("pressed", type, focus)
		t.set_stylebox("focus", type, focus)
	t.set_stylebox("panel", "PanelContainer", box(Color(NIGHT, 0.86), Color(OCHRE, 0.35), 1, 22))
	var bar := box(Color(1, 1, 1, 0.14), Color.TRANSPARENT, 0, 3)
	var fill := box(OCHRE, Color.TRANSPARENT, 0, 3)
	t.set_stylebox("slider", "HSlider", bar)
	t.set_stylebox("grabber_area", "HSlider", fill)
	t.set_stylebox("grabber_area_highlight", "HSlider", fill)
	return t
