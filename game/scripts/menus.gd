class_name Menus
extends Control
## Every screen outside the fight. Screens form a stack; Back always returns to the previous one.

signal play(mode: String, warrior: String)
signal resume
signal restart
signal leave
signal rematch

var duel: SkjaldDuel
var in_fight := false
var _stack: Array[String] = []
var _body: Control
var _mode := "duel"
var _result := {}


func _ready() -> void:
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	theme = Look.theme()
	process_mode = Node.PROCESS_MODE_ALWAYS
	mouse_filter = MOUSE_FILTER_IGNORE


func open(screen: String) -> void:
	_stack.append(screen)
	_show()


func close() -> void:
	_stack.clear()
	if _body:
		_body.queue_free()
		_body = null


func is_open() -> bool:
	return not _stack.is_empty()


func current() -> String:
	return _stack.back() if _stack else ""


func show_result(r: Dictionary) -> void:
	_result = r
	_stack.clear()
	open("result")


func back() -> void:
	match current():
		"title": return
		"main":
			Sfx.ui("ui_back")
			_stack.clear()
			open("title")
		"pause":
			Sfx.ui("ui_back")
			resume.emit()
		"result":
			Sfx.ui("ui_back")
			leave.emit()
		"":
			return
		_:
			Sfx.ui("ui_back")
			_stack.pop_back()
			_show()


func _unhandled_input(event: InputEvent) -> void:
	if not is_open():
		return
	if current() == "title":
		var go: bool = (event is InputEventKey or event is InputEventMouseButton or event is InputEventJoypadButton or event is InputEventScreenTouch) and event.is_pressed()
		if go:
			get_viewport().set_input_as_handled()
			Sfx.start_music()
			Sfx.ui("ui_ok")
			_stack.clear()
			open("main")
		return
	if event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		back()


# ---- building blocks

func _show() -> void:
	if _body:
		_body.queue_free()
	_body = Control.new()
	_body.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	_body.mouse_filter = MOUSE_FILTER_IGNORE
	add_child(_body)
	call("_screen_" + current())
	_body.modulate.a = 0.0
	create_tween().tween_property(_body, "modulate:a", 1.0, 0.16)


func _focus(first: Control) -> void:
	if first:
		_grab.call_deferred(first)


func _grab(c: Variant) -> void:
	if is_instance_valid(c) and c.is_inside_tree() and not c.is_queued_for_deletion():
		c.grab_focus()


func _shade(left: bool) -> void:
	var g := Gradient.new()
	g.set_color(0, Color(Look.NIGHT, 0.92))
	g.set_color(1, Color(Look.NIGHT, 0.0 if left else 0.80))
	var t := GradientTexture2D.new()
	t.gradient = g
	t.width = 256
	t.height = 4
	var r := TextureRect.new()
	r.texture = t
	r.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	if left:
		r.anchor_right = 0.72
	r.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	r.stretch_mode = TextureRect.STRETCH_SCALE
	r.mouse_filter = MOUSE_FILTER_STOP if not left else MOUSE_FILTER_IGNORE
	_body.add_child(r)


func _column(x: float, width: float, title_key := "", centre := false) -> VBoxContainer:
	var v := VBoxContainer.new()
	v.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	if centre:
		v.anchor_left = 0.5
		v.anchor_right = 0.5
		v.offset_left = -width / 2
		v.offset_right = width / 2
	else:
		v.anchor_right = 0.0
		v.offset_left = x
		v.offset_right = x + width
	v.offset_top = 24
	v.offset_bottom = -24
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_theme_constant_override("separation", 5)
	v.mouse_filter = MOUSE_FILTER_IGNORE
	_body.add_child(v)
	if title_key:
		v.add_child(_label(tr(title_key), 42, Look.BONE, Look.title))
		v.add_child(_gap(8))
	return v


func _label(s: String, size_: int, color := Look.BONE, font: Font = null, align := HORIZONTAL_ALIGNMENT_LEFT) -> Label:
	var l := Label.new()
	l.text = s
	l.add_theme_font_size_override("font_size", size_)
	l.add_theme_color_override("font_color", color)
	if font:
		l.add_theme_font_override("font", font)
	l.horizontal_alignment = align
	return l


func _gap(h: float) -> Control:
	var c := Control.new()
	c.custom_minimum_size.y = h
	c.mouse_filter = MOUSE_FILTER_IGNORE  # an empty gap must not swallow a touch
	return c


func _button(parent: Control, text: String, action: Callable, align := HORIZONTAL_ALIGNMENT_LEFT) -> Button:
	var b := Button.new()
	b.text = text
	b.alignment = align
	b.custom_minimum_size.y = 46
	b.pressed.connect(func() -> void:
		Sfx.start_music()
		Sfx.ui("ui_ok")
		action.call())
	b.focus_entered.connect(func() -> void: Sfx.ui("ui_move"))
	b.mouse_entered.connect(func() -> void:
		if not b.disabled:
			b.grab_focus())
	parent.add_child(b)
	return b


func _choice(parent: Control, name: String, options: Array, index: int, changed: Callable) -> Button:
	# One button that steps through its options with left, right or confirm.
	var row := Button.new()
	row.custom_minimum_size.y = 42
	row.add_theme_font_size_override("font_size", 22)
	row.alignment = HORIZONTAL_ALIGNMENT_LEFT
	row.text = name
	var value := _label("", 22, Look.OCHRE, Look.bold, HORIZONTAL_ALIGNMENT_RIGHT)
	value.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	value.offset_right = -18
	value.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	value.mouse_filter = MOUSE_FILTER_IGNORE
	row.add_child(value)
	var state := [index]
	var show := func() -> void: value.text = "‹  %s  ›" % options[state[0]]
	var go := func(d: int) -> void:
		state[0] = wrapi(state[0] + d, 0, options.size())
		show.call()
		Sfx.ui("ui_move")
		changed.call(state[0])
	show.call()
	row.pressed.connect(func() -> void: go.call(1))
	row.gui_input.connect(func(e: InputEvent) -> void:
		if e.is_action_pressed("ui_left"):
			row.accept_event()
			go.call(-1)
		elif e.is_action_pressed("ui_right"):
			row.accept_event()
			go.call(1))
	row.mouse_entered.connect(func() -> void: row.grab_focus())
	parent.add_child(row)
	return row


func _toggle(parent: Control, key: String, setting: String) -> void:
	_choice(parent, tr(key), [tr("OFF"), tr("ON")], int(Settings.values[setting]), func(i: int) -> void: Settings.put(setting, i == 1))


func _level(parent: Control, key: String, setting: String, top := 1.0) -> void:
	var steps := []
	for i in 11:
		steps.append("%d%%" % (i * 10))
	_choice(parent, tr(key), steps, roundi(Settings.values[setting] / top * 10.0), func(i: int) -> void: Settings.put(setting, i / 10.0 * top))


# ---- screens

func _screen_title() -> void:
	var v := _column(0, 1000, "", true)
	v.add_child(_label(tr("TITLE"), 104, Look.BONE, Look.title, HORIZONTAL_ALIGNMENT_CENTER))
	v.add_child(_label(tr("SUBTITLE"), 26, Look.OCHRE, Look.bold, HORIZONTAL_ALIGNMENT_CENTER))
	v.add_child(_gap(170))
	var press := _label(tr("PRESS"), 26, Look.BONE, null, HORIZONTAL_ALIGNMENT_CENTER)
	v.add_child(press)
	var t := press.create_tween().set_loops()
	t.tween_property(press, "modulate:a", 0.35, 0.9)
	t.tween_property(press, "modulate:a", 1.0, 0.9)


func _screen_main() -> void:
	_shade(true)
	var v := _column(90, 420)
	v.add_child(_label(tr("TITLE"), 50, Look.BONE, Look.title))
	v.add_child(_gap(14))
	var first := _button(v, tr("MENU_DUEL"), func() -> void: _pick("duel"))
	_button(v, tr("MENU_TRAINING"), func() -> void: _pick("training"))
	var versus := _button(v, tr("MENU_VERSUS"), func() -> void: _pick("versus"))
	if Input.get_connected_joypads().is_empty():
		versus.disabled = true
		versus.focus_mode = FOCUS_NONE
		versus.tooltip_text = tr("NEED_PAD")
	_button(v, tr("MENU_WATCH"), func() -> void: _pick("watch"))
	_button(v, tr("MENU_MOVES"), func() -> void: open("moves"))
	_button(v, tr("MENU_OPTIONS"), func() -> void: open("options"))
	_button(v, tr("MENU_CREDITS"), func() -> void: open("credits"))
	if not OS.has_feature("web"):
		_button(v, tr("MENU_QUIT"), func() -> void: get_tree().quit())
	_focus(first)


func _pick(mode: String) -> void:
	_mode = mode
	open("select")


func _screen_select() -> void:
	_shade(false)
	var v := _column(0, 1180, "", true)
	v.add_child(_label(tr("CHOOSE"), 40, Look.BONE, Look.title, HORIZONTAL_ALIGNMENT_CENTER))
	v.add_child(_gap(10))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 26)
	v.add_child(row)
	var first: Button
	for id: String in ["kari", "eirik", "torvald"]:
		var b := Button.new()
		b.custom_minimum_size = Vector2(376, 268)
		var off := Look.box(Color(Look.NIGHT, 0.75), Color(Look.TEAM[id], 0.5), 2, 20)
		var on := Look.box(Color((Look.TEAM[id] as Color).darkened(0.62), 0.92), Look.OCHRE, 3, 20)
		for s: String in ["normal", "disabled"]:
			b.add_theme_stylebox_override(s, off)
		for s: String in ["hover", "focus", "pressed"]:
			b.add_theme_stylebox_override(s, on)
		var inside := VBoxContainer.new()
		inside.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
		inside.offset_left = 24
		inside.offset_right = -24
		inside.offset_top = 18
		inside.offset_bottom = -16
		inside.mouse_filter = MOUSE_FILTER_IGNORE
		inside.add_child(_label(tr(id), 46, Look.BONE, Look.title))
		inside.add_child(_label(tr(id + "_title"), 22, Look.OCHRE, Look.bold))
		inside.add_child(_gap(8))
		var text := _label(tr(id + "_text"), 21)
		text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		inside.add_child(text)
		b.add_child(inside)
		b.mouse_entered.connect(func() -> void: b.grab_focus())
		b.focus_entered.connect(func() -> void: Sfx.ui("ui_move"))
		b.pressed.connect(func() -> void:
			Sfx.start_music()
			Sfx.ui("ui_ok")
			play.emit(_mode, id))
		row.add_child(b)
		if first == null:
			first = b
	v.add_child(_gap(8))
	var places := []
	for place in ArenaThemes.ORDER:
		places.append(tr("arena_" + place))
	_choice(v, tr("ARENA"), places, Settings.values.arena, func(i: int) -> void: Settings.put("arena", i))
	if _mode in ["duel", "watch"]:
		var names := []
		for d in duel.difficulties():
			names.append(tr(d))
		_choice(v, tr("DIFFICULTY"), names, Settings.values.difficulty, func(i: int) -> void: Settings.put("difficulty", i))
	if _mode != "training":
		_choice(v, tr("ROUNDS"), ["1", "2", "3"], Settings.values.rounds - 1, func(i: int) -> void: Settings.put("rounds", i + 1))
	_choice(v, tr("O_CONTROLS"), [tr("C_NORMAL"), tr("C_SIMPLE")], int(Settings.values.simple), func(i: int) -> void: Settings.put("simple", i == 1))
	_button(v, tr("BACK"), back)
	_focus(first)


func _screen_options() -> void:
	_shade(false)
	var v := _column(0, 1060, "", true)
	v.add_child(_label(tr("MENU_OPTIONS"), 40, Look.BONE, Look.title))
	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", 40)
	v.add_child(cols)
	var a := VBoxContainer.new()
	var b := VBoxContainer.new()
	for c: VBoxContainer in [a, b]:
		c.size_flags_horizontal = SIZE_EXPAND_FILL
		cols.add_child(c)
	var first := _choice(a, tr("O_LANGUAGE"), ["Português", "English"], 0 if Settings.values.language == "pt_BR" else 1, func(i: int) -> void:
		Settings.put("language", ["pt_BR", "en_US"][i])
		_show())
	_choice(a, tr("O_QUALITY"), [tr("Q_LOW"), tr("Q_MEDIUM"), tr("Q_HIGH"), tr("Q_ULTRA")], Settings.values.quality, func(i: int) -> void: Settings.put("quality", i))
	_choice(a, tr("O_CONTROLS"), [tr("C_NORMAL"), tr("C_SIMPLE")], int(Settings.values.simple), func(i: int) -> void: Settings.put("simple", i == 1))
	_choice(a, tr("O_TOUCH"), [tr("AUTO"), tr("ON"), tr("OFF")], Settings.values.touch, func(i: int) -> void: Settings.put("touch", i))
	_level(a, "O_MASTER", "master")
	_level(a, "O_MUSIC", "music")
	_level(a, "O_SFX", "sfx")
	_level(b, "O_SHAKE", "shake")
	var fov := ["-10°", "-5°", "0°", "+5°", "+10°"]
	_choice(b, tr("O_FOV"), fov, clampi(roundi(Settings.values.fov / 5.0) + 2, 0, 4), func(i: int) -> void: Settings.put("fov", (i - 2) * 5.0))
	_toggle(b, "O_BLUR", "blur")
	_toggle(b, "O_CINE", "cinematic")
	_toggle(b, "O_BLOOD", "blood")
	v.add_child(_gap(6))
	_button(v, tr("BACK"), back)
	_focus(first)


func _screen_credits() -> void:
	_shade(false)
	var v := _column(0, 800, "", true)
	v.add_child(_label(tr("CR_TEXT"), 24, Look.BONE, null, HORIZONTAL_ALIGNMENT_CENTER))
	v.add_child(_gap(18))
	_focus(_button(v, tr("BACK"), back, HORIZONTAL_ALIGNMENT_CENTER))


func _screen_moves() -> void:
	_shade(false)
	var v := _column(0, 1120, "", true)
	v.add_child(_label(tr("MENU_MOVES"), 38, Look.BONE, Look.title))
	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", 46)
	v.add_child(cols)
	var reader := PlayerInput.new()
	var left := VBoxContainer.new()
	var right := VBoxContainer.new()
	for c: VBoxContainer in [left, right]:
		c.size_flags_horizontal = SIZE_EXPAND_FILL
		c.add_theme_constant_override("separation", 2)
		cols.add_child(c)
	var line := func(parent: Control, a: String, b: String) -> void:
		var h := HBoxContainer.new()
		var l := _label(a, 20)
		l.size_flags_horizontal = SIZE_EXPAND_FILL
		h.add_child(l)
		h.add_child(_label(b, 20, Look.OCHRE, Look.bold))
		parent.add_child(h)
	for row: Array in PlayerInput.LABELS:
		line.call(left, tr(row[0]), reader.label(row[0]))
	var light := reader.label("A_LIGHT").get_slice(" /", 0)
	var heavy := reader.label("A_HEAVY").get_slice(" /", 0)
	for row: Array in [["ML_CHAIN", "%s ×4" % light], ["ML_LAUNCH", "%s  %s  %s" % [light, light, heavy]], ["ML_LAUNCH2", reader.label("A_BLOCK") + " + " + heavy], ["ML_AIR", "%s  %s ×3  %s" % [reader.label("A_JUMP"), light, heavy]], ["ML_ESCAPE", reader.label("A_DODGE")], ["ML_FORWARD", "↑ + " + light], ["ML_BACK", "↓ + " + light], ["ML_SIDE", "← → + " + light],
			["ML_HEAVY", heavy], ["ML_HOLD", heavy + " ..."], ["ML_FHEAVY", "↑ + " + heavy], ["ML_BHEAVY", "↓ + " + heavy], ["ML_RUN", reader.label("A_SPRINT") + " + " + light],
			["ML_JUMP", reader.label("A_JUMP") + "  " + light], ["ML_RIPOSTE", light], ["ML_KICK", reader.label("A_KICK")], ["ML_GRAB", reader.label("A_GRAB")], ["ML_HURL", reader.label("A_GRAB") + "  ↑ ↓ ← →"], ["ML_THROW", reader.label("A_THROW")]]:
		line.call(right, tr(row[0]), row[1])
	v.add_child(_gap(6))
	v.add_child(_label(tr("ML_FEINT"), 20, Look.STEEL))
	_focus(_button(v, tr("BACK"), back))


func _screen_pause() -> void:
	_shade(true)
	var v := _column(90, 420, "PAUSE")
	var first := _button(v, tr("RESUME"), func() -> void: resume.emit())
	_button(v, tr("RESTART"), func() -> void: restart.emit())
	_button(v, tr("MENU_MOVES"), func() -> void: open("moves"))
	_button(v, tr("MENU_OPTIONS"), func() -> void: open("options"))
	_button(v, tr("TO_MENU"), func() -> void: leave.emit())
	_focus(first)


func _screen_result() -> void:
	_shade(true)
	var v := _column(90, 470)
	v.add_child(_label(_result.title, 58, _result.color, Look.title))
	v.add_child(_gap(6))
	for row: Array in _result.rows:
		var h := HBoxContainer.new()
		var l := _label(tr(row[0]), 22)
		l.size_flags_horizontal = SIZE_EXPAND_FILL
		h.add_child(l)
		h.add_child(_label(str(row[1]), 22, Look.OCHRE, Look.bold))
		v.add_child(h)
	v.add_child(_gap(12))
	var first := _button(v, tr("REMATCH"), func() -> void: rematch.emit())
	_button(v, tr("SWITCH"), func() -> void:
		leave.emit()
		open("select"))
	_button(v, tr("TO_MENU"), func() -> void: leave.emit())
	_focus(first)
