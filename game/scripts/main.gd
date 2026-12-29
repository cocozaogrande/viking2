extends Node3D
## Runs the game: owns the duel, turns its events into sound and light, and moves between screens.

enum Phase {ATTRACT, INTRO, FIGHT, ROUND_END, RESULT}

const KILL_SLOW := 0.35
const HUMAN := SkjaldDuel.HUMAN
const BOT := SkjaldDuel.BOT
const DUMMY := SkjaldDuel.DUMMY

var duel := SkjaldDuel.new()
var phase := Phase.ATTRACT
var mode := "duel"
var warrior := "kari"
var views: Array[FighterView] = []
var camera := Camera3D.new()
var arena := Arena.new()
var _crowd_poses: Array[Dictionary] = []
var _foot_down: Array[bool] = [false, false, false, false]
var _applied_quality := -1
var vfx := Vfx.new()
var hud := Hud.new()
var menus := Menus.new()
var touch := TouchControls.new()
var inputs: Array[PlayerInput] = [PlayerInput.new(), PlayerInput.new()]
var loaded := false
var auto_play := false  ## lets a test drive the player's side with the AI

var _names: Array[String] = ["kari", "eirik"]
var _cast := {}
var _foe := "torvald"
var _flying: Array[Node3D] = []
var _stuck: Array[Node3D] = []
var _stuck_next := 0
var _screen := ColorRect.new()
var _state: Array = []
var _wins := [0, 0]
var _round := 1
var _phase_time := 0.0
var _slow := 1.0
var _slow_left := 0.0
var _stats: Array[Dictionary] = []
var _clock := 0.0
var _paused := false
var _exec := {}
var _ender := 0.0
var _ender_side := 1.0
var _shot_blend := 0.0
var _orbit := 0.0
var _speed := 0.0
var _flash := Color(1, 1, 1, 0)
var _heart := 0.0
var _breath := [0.0, 0.0]
var _dummy_mode := 0
var _debug := {"boxes": false, "slow": false, "states": false, "step": false}
var _debug_mesh := ImmediateMesh.new()
var _frame_time := 0.0
var _frames := 0
var _auto_step := 0
var _auto_share := 0
var _gpu := RenderingServer.get_video_adapter_name()
var _show_speed := false
var _share_helps := true  # false once fewer pixels turned out not to help: then the processor is the limit
var _mean_before := 0.0
var _share_before := 0
var _last_frame := 0
var _tip := 0


func _ready() -> void:
	# The engine binds only the keyboard to these.
	for pair: Array in [["ui_accept", JOY_BUTTON_A], ["ui_cancel", JOY_BUTTON_B]]:
		var press := InputEventJoypadButton.new()
		press.button_index = pair[1]
		press.device = -1
		InputMap.action_add_event(pair[0], press)
	process_mode = Node.PROCESS_MODE_ALWAYS
	var error := duel.load_data("res://data")
	if error:
		push_error(error)
		OS.alert(error, "SKJALDBORG")
		return
	var curtain := CanvasLayer.new()
	var black := ColorRect.new()
	black.color = Look.NIGHT
	black.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	curtain.layer = 10
	curtain.add_child(black)
	add_child(curtain)
	add_child(arena)
	add_child(vfx)
	camera.keep_aspect = Camera3D.KEEP_WIDTH
	camera.near = 0.08
	camera.far = 700.0
	add_child(camera)
	camera.make_current()
	for id: String in FighterView.WEAPON:
		var v := FighterView.new()
		add_child(v)
		v.setup(duel, id)
		_cast[id] = v
	_choose_views()
	_make_spears()
	await _seat_crowd()
	var lines := MeshInstance3D.new()
	lines.mesh = _debug_mesh
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.vertex_color_use_as_albedo = true
	m.no_depth_test = true
	lines.material_override = m
	add_child(lines)

	var layer := CanvasLayer.new()
	add_child(layer)
	_screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_screen.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sm := ShaderMaterial.new()
	sm.shader = load("res://shaders/screen.gdshader")
	_screen.material = sm
	for c: Control in [_screen, hud, touch, menus]:
		layer.add_child(c)
	touch.input = inputs[0]
	touch.pause_pressed.connect(pause)
	menus.duel = duel
	menus.play.connect(begin)
	menus.resume.connect(unpause)
	menus.restart.connect(func() -> void: begin(mode, warrior))
	menus.rematch.connect(func() -> void: begin(mode, warrior))
	menus.leave.connect(attract)
	Settings.changed.connect(_apply_settings)
	get_window().size_changed.connect(_fit_window)
	_apply_settings()
	attract()
	menus.close()
	menus.open("title")
	loaded = true
	curtain.queue_free()
	if OS.has_feature("web"):
		JavaScriptBridge.eval("window.gameReady && window.gameReady()")
		_ask_gpu()


func _seat_crowd() -> void:
	if DisplayServer.get_name() == "headless":
		return  # baking needs a renderer
	# Two calm poses per warrior are enough once size, place and angle vary.
	var poses: Array[Dictionary] = []
	duel.start(_names[0], _names[1], BOT, BOT, 0, 1)
	var plain := {}  # the crowd goes without the outline pass
	for cheer in [false, true]:
		for i in 2:
			var v := views[i]
			v.reset()
			_pose_fighter(v, i, cheer)
			# Baking reads the pose from the renderer, which receives it at the end of the frame.
			await get_tree().process_frame
			await get_tree().process_frame
			var parts: Array[Dictionary] = []
			var home := v.global_transform.affine_inverse()
			for n: MeshInstance3D in v.find_children("*", "MeshInstance3D", true, false):
				if not n.visible or n.mesh == null:
					continue
				var mesh: Mesh = n.mesh
				if n.skin:
					mesh = n.bake_mesh_from_current_skeleton_pose()
				var keep := ArrayMesh.new()
				var materials: Array[Material] = []
				for s in mesh.get_surface_count():
					var mat := n.get_surface_override_material(s)
					if not plain.has(mat):
						plain[mat] = mat.duplicate()
						plain[mat].next_pass = null
					var arrays := mesh.surface_get_arrays(s)
					arrays[Mesh.ARRAY_BONES] = null
					arrays[Mesh.ARRAY_WEIGHTS] = null
					_thin(arrays)
					keep.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
					materials.append(plain[mat])
				parts.append({"mesh": keep, "at": home * n.global_transform, "materials": materials})
			poses.append({"parts": parts})
	_crowd_poses = poses
	arena.seat_crowd(poses)
	arena.apply_quality()


## Onlookers stand far away: weld their vertices to a coarse grid and drop the faces that vanish.
func _thin(arrays: Array) -> void:
	var pos: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var cells := {}
	var to := PackedInt32Array()
	to.resize(pos.size())
	for i in pos.size():
		var key := Vector3i((pos[i] / 0.045).round())
		if not cells.has(key):
			cells[key] = i
		to[i] = cells[key]
	var out := PackedInt32Array()
	for i in range(0, idx.size(), 3):
		var a := to[idx[i]]
		var b := to[idx[i + 1]]
		var c := to[idx[i + 2]]
		if a != b and b != c and a != c:
			out.append_array([a, b, c])
	if out.size() >= 3:
		arrays[Mesh.ARRAY_INDEX] = out


func _pose_fighter(v: FighterView, i: int, cheer: bool) -> void:
	for t in 90:
		v.update_view(_fill(duel.fighter(i), i), duel.fighter(1 - i), 1.0 / 30, cheer)


func _apply_settings() -> void:
	duel.camera_options(Settings.values.shake)
	if loaded and phase == Phase.ATTRACT and arena.kind != ArenaThemes.current():
		_change_arena.call_deferred()  # seen right away behind the menu
	if Settings.values.quality == _applied_quality:
		return
	_applied_quality = Settings.values.quality
	_auto_step = 0
	_auto_share = 0
	_share_helps = true
	_fit_window.call_deferred()


## Puts the chosen arena in place of the one that stands.
func _change_arena() -> void:
	vfx.ground = arena.theme.dust
	(_screen.material as ShaderMaterial).set_shader_parameter("fade", arena.theme.get("fade", 0.0))
	(_screen.material as ShaderMaterial).set_shader_parameter("warmth", arena.theme.get("warmth", 1.0))
	if arena.kind == ArenaThemes.current():
		return
	var old := arena
	arena = Arena.new()
	remove_child(old)
	old.queue_free()
	add_child(arena)
	move_child(arena, 0)
	if _crowd_poses:
		arena.seat_crowd(_crowd_poses)
	arena.apply_quality()
	for i in _auto_step:
		arena.lighten(i + 1)
	_fit_window()
	_change_arena()


# ---- flow

func attract() -> void:
	_change_arena()
	phase = Phase.ATTRACT
	get_tree().paused = false
	_paused = false
	menus.close()
	menus.open("main")
	hud.want = 0.0
	hud.help = ""
	hud.debug_text = ""
	_debug_mesh.clear_surfaces()
	_start(BOT, BOT, 2)
	Sfx.set_heat(0.0)


func begin(new_mode: String, who: String) -> void:
	mode = new_mode
	warrior = who
	_change_arena()
	get_tree().paused = false
	_paused = false
	menus.close()
	_wins = [0, 0]
	_round = 1
	_clock = 0.0
	_stats = [{"hits": 0, "parries": 0, "damage": 0.0, "combo": 0}, {"hits": 0, "parries": 0, "damage": 0.0, "combo": 0}]
	for d: String in _debug:
		_debug[d] = false
	_debug_mesh.clear_surfaces()
	_dummy_mode = 0
	# Each new match brings the next of the other two.
	var others: Array = _cast.keys().filter(func(id: String) -> bool: return id != who)
	_foe = others[(others.find(_foe) + 1) % others.size()]
	_next_round()


func _next_round() -> void:
	_names = [warrior, _foe]
	_choose_views()
	var a := BOT if mode == "watch" or auto_play else HUMAN
	var b := HUMAN if mode == "versus" else (DUMMY if mode == "training" and _dummy_mode != 3 else BOT)
	_start(a, b, Settings.values.difficulty)
	inputs[0].release_all()
	inputs[1].release_all()
	touch.release()
	var pads := Input.get_connected_joypads()
	inputs[0].pad = -1
	inputs[1].keyboard = false
	inputs[1].pad = -2
	if mode == "versus":
		inputs[0].pad = pads[0] if pads.size() > 1 else -2
		inputs[1].pad = pads[-1] if pads else -2
	phase = Phase.INTRO
	_phase_time = 0.0
	hud.names = _names
	hud.wins = _wins
	hud.goal = 0 if mode == "training" else int(Settings.values.rounds)
	hud.want = 0.0
	_tip = randi() % 6
	if mode != "training":
		hud.banner(tr("ROUND").format([_round]), "", 1.5)
	Sfx.ui("horn", -5.0)
	Sfx.set_heat(0.7)


func _choose_views() -> void:
	views = [_cast[_names[0]], _cast[_names[1]]]
	for v: FighterView in _cast.values():
		v.visible = v in views


## Spears in the air and spears left in the ground.
func _make_spears() -> void:
	var streak := CylinderMesh.new()
	streak.top_radius = 0.012
	streak.bottom_radius = 0.0
	streak.height = 2.4
	streak.radial_segments = 5
	streak.rings = 1
	var glow := StandardMaterial3D.new()
	glow.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	glow.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glow.albedo_color = Color(1.0, 0.95, 0.8, 0.35)
	streak.material = glow
	for i in 14:
		var n: Node3D = views[0].javelin.duplicate()
		n.visible = false
		add_child(n)
		if i < 6:
			var tail := MeshInstance3D.new()
			tail.mesh = streak
			tail.position.y = -1.8
			tail.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			n.add_child(tail)
			_flying.append(n)
		else:
			_stuck.append(n)


static func _along(dir: Vector3) -> Basis:
	return Basis(Quaternion(Vector3.UP, dir.normalized())) if dir.normalized().dot(Vector3.UP) > -0.999 else Basis(Vector3.RIGHT, PI)


func _draw_spears() -> void:
	var shots: Array = duel.shots()
	for i in _flying.size():
		_flying[i].visible = i < shots.size()
		if i < shots.size():
			_flying[i].transform = Transform3D(_along(shots[i].vel), shots[i].pos)


func _start(a: int, b: int, level: int) -> void:
	duel.start(_names[0], _names[1], a, b, level, randi())
	for v in views:
		v.reset()
	hud.reset()
	vfx.clear()
	for n in _flying + _stuck:
		n.visible = false
	_exec = {}
	_slow_left = 0.0
	_slow = 1.0
	_ender = 0.0
	_read_state()
	hud.fighters = _state


func pause() -> void:
	if phase == Phase.ATTRACT or phase == Phase.RESULT or menus.is_open():
		return
	_paused = true
	get_tree().paused = true
	inputs[0].release_all()
	touch.release()
	menus.open("pause")


func unpause() -> void:
	_paused = false
	get_tree().paused = false
	menus.close()
	inputs[0].release_all()


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT and is_inside_tree() and phase in [Phase.INTRO, Phase.FIGHT] and not auto_play:
		pause()


func _input(event: InputEvent) -> void:
	if not loaded:
		return
	Device.feed(event)
	if menus.is_open():
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if event.physical_keycode in [KEY_ESCAPE, KEY_P]:
			get_viewport().set_input_as_handled()
			pause()
			return
		if event.physical_keycode == KEY_F8:
			_show_speed = not _show_speed
		if mode == "training":
			_training_key(event.physical_keycode)
	elif event is InputEventJoypadButton and event.pressed and event.button_index == JOY_BUTTON_START:
		get_viewport().set_input_as_handled()
		pause()
		return
	if touch.active() and (event is InputEventScreenTouch or event is InputEventScreenDrag):
		touch.handle(event)
	for i in 2:
		inputs[i].feed(event)


func _training_key(key: int) -> void:
	match key:
		KEY_F1: _debug.boxes = not _debug.boxes
		KEY_F2: _debug.slow = not _debug.slow
		KEY_F3:
			if _debug.step:
				_debug.advance = true
			_debug.step = true
		KEY_F4: _debug.states = not _debug.states
		KEY_F5: _debug.step = false
		KEY_TAB: _dummy_mode = (_dummy_mode + 1) % 4
	if key == KEY_TAB:
		# The last mode fights back, which needs a real opponent.
		duel.start(_names[0], _names[1], HUMAN, BOT if _dummy_mode == 3 else DUMMY, Settings.values.difficulty, randi())
		for v in views:
			v.reset()
		hud.reset()


# ---- frame

func _fill(s: Dictionary, i: int) -> Dictionary:
	# The one struck by a sword sinks to the knees; the axe fells its victim standing.
	s["kneel"] = views[1 - i].weapon_name != "sword"
	return s


func _read_state() -> void:
	_state = [_fill(duel.fighter(0), 0), _fill(duel.fighter(1), 1)]


func _process(real_dt: float) -> void:
	if not loaded:
		return
	var dt := minf(real_dt, 0.1)
	_watch_performance()
	if _paused:
		hud.update_hud(0.0)
		return
	_phase_time += dt
	if _slow_left > 0.0:
		_slow_left -= dt
		if _slow_left <= 0.0:
			_slow = 1.0
	var speed := _slow
	if mode == "training" and phase == Phase.FIGHT:
		speed *= 0.25 if _debug.slow else 1.0
		_training()

	var ticks := 0
	if phase != Phase.INTRO:
		if phase == Phase.FIGHT:
			_send_input()
			_clock += dt
		if _debug.step and phase == Phase.FIGHT:
			if _debug.get("advance", false):
				_debug.advance = false
				duel.step_once()
				ticks = 1
		else:
			ticks = duel.advance(dt, speed)
	_read_state()
	hud.fighters = _state
	for e: Dictionary in duel.take_events():
		_event(e)
	var status := duel.status()
	var frozen: bool = status.hit_stop > 0
	var view_dt := 0.0 if frozen else dt * speed
	if _debug.step and phase == Phase.FIGHT:
		view_dt = ticks / 60.0
	for i in 2:
		views[i].update_view(_state[i], _state[1 - i], view_dt, status.over)
		_dress_fighter(i, view_dt)
	_draw_spears()
	_camera(dt, speed, frozen, status)
	_phases(status)
	_feedback(dt)
	hud.debug_text = _debug_report(status) if _debug.states and phase == Phase.FIGHT else ""
	if _debug.boxes:
		_draw_boxes()
	hud.update_hud(dt)


func _send_input() -> void:
	var simple: bool = Settings.values.simple
	for i in 2:
		var r := inputs[i].read()
		duel.set_input(i, r[0], r[1], simple and i == 0)


func _phases(status: Dictionary) -> void:
	match phase:
		Phase.INTRO:
			if _phase_time > (1.0 if mode == "training" else 2.3) or (inputs[0].read()[1] != 0 and _phase_time > 0.5):
				phase = Phase.FIGHT
				hud.want = 1.0
				duel.camera_reset()
				if mode != "training":
					hud.banner(tr("BEGIN"), "", 0.8)
					Sfx.ui("posture_break", -8.0, 0.7)
		Phase.FIGHT:
			if status.over:
				phase = Phase.ROUND_END
				_phase_time = 0.0
				if status.winner in [0, 1]:
					_wins[status.winner] += 1
				Sfx.duck(2.2)
				Sfx.set_heat(0.1)
		Phase.ROUND_END:
			if _phase_time > 1.0:
				hud.want = 0.0
			if _phase_time > 3.4:
				if mode == "training" or _wins.max() < Settings.values.rounds:
					_round += 1
					_next_round()
				else:
					_finish(status.winner)
		Phase.ATTRACT:
			if status.over and _phase_time > 4.0:
				_phase_time = 0.0
				_start(BOT, BOT, 2)
			elif not status.over:
				_phase_time = 0.0


func _finish(winner: int) -> void:
	phase = Phase.RESULT
	hud.want = 0.0
	var s: Dictionary = _stats[0]
	var title := tr("VICTORY") if winner == 0 else tr("DEFEAT")
	if mode in ["versus", "watch"]:
		title = tr("WINS").format([tr(_names[winner])])
	var color := Look.OCHRE if winner == 0 or mode in ["versus", "watch"] else Look.BLOOD.lightened(0.15)
	menus.show_result({"title": title, "color": color, "rows": [
		["R_TIME", "%d:%02d" % [int(_clock) / 60, int(_clock) % 60]], ["R_HITS", int(s.hits)], ["R_PARRIES", int(s.parries)],
		["R_DAMAGE", roundi(s.damage)], ["R_COMBO", int(s.combo)]]})


# ---- events

func _event(e: Dictionary) -> void:
	var a: int = e.actor
	var foe := 1 - a
	var quiet := -14.0 if phase == Phase.ATTRACT else 0.0
	var pos: Vector3 = e.pos
	var dir: Vector3 = e.dir
	var info: Dictionary = duel.move_info(e.move) if e.move >= 0 else {}
	var heavy: bool = info.get("class", "") in ["heavy", "riposte", "counter"]
	var who := views[a].fighter_id
	match e.type:
		"hurl":
			Sfx.at("whoosh_heavy", pos, quiet, 1.35, 3)
			Sfx.at("effort_" + who, views[a].head_position, quiet - 3.0, 1.1, 3)
		"stick":
			var spear := _stuck[_stuck_next]
			_stuck_next = (_stuck_next + 1) % _stuck.size()
			spear.transform = Transform3D(_along(dir), pos - dir.normalized() * 0.62)
			spear.visible = true
			Sfx.at("block_haft", pos, quiet - 4.0, 0.8, 3)
			vfx.dust(pos, 0.7)
		"swing":
			Sfx.at("whoosh_heavy" if heavy else "whoosh_light", views[a].weapon_tip, quiet - 5.0, 0.85 if who == "torvald" else 1.05, 3)
			if heavy or randf() < 0.35:
				Sfx.at("effort_" + who, views[a].head_position, quiet - 7.0, 1.0, 3)
		"hit":
			_on_hit(e, info, heavy, quiet)
		"block":
			var wood: bool = views[foe].weapon_name == "sword" and _state[foe].shield > 0.0
			Sfx.at("block_shield" if wood else "block_haft", pos, quiet - (0.0 if heavy else 4.0), 0.85 if heavy else 1.0, 3)
			if wood:
				vfx.chips(pos, -dir, 1.2 if heavy else 0.7)
			vfx.sparks(pos, -dir, 0.9 if heavy else 0.5)
			views[foe].recoil(1.0 if heavy else 0.55)
			_shake(dir, 0.22 if heavy else 0.08)
		"parry":
			Sfx.at("parry", pos, quiet + 2.0, 1.0, 3)
			vfx.ring(pos, Color(1.0, 0.92, 0.72), 2.0)
			vfx.sparks(pos, Vector3.UP, 1.4)
			_flash = Color(1, 0.97, 0.88, 0.16)
			_shake(dir, 0.25)
			_call("MSG_PARRY", a, Look.OCHRE)
			_count(a, "parries", 1)
		"counter":
			vfx.ring(pos, Look.STEEL, 1.6)
			_call("MSG_COUNTER", a, Look.STEEL)
		"perfect_dodge":
			vfx.ring(views[a].chest_position, Color(0.6, 0.8, 1.0), 1.8, 0.35)
			Sfx.at("whoosh_heavy", pos, quiet - 2.0, 1.5, 3)
			_slow_to(0.45, 0.28)
			_call("MSG_DODGE", a, Look.STEEL)
		"posture_break":
			Sfx.at("posture_break", pos, quiet + 3.0)
			vfx.ring(views[a].chest_position, Color(1.0, 0.35, 0.15), 2.8, 0.4)
			vfx.sparks(views[a].chest_position, Vector3.UP, 1.3)
			_shake(Vector3.UP, 0.45)
			duel.camera_kick(-7.0)
			_call("MSG_BREAK", a, Color(1.0, 0.45, 0.2))
		"shield_break":
			Sfx.at("shield_break", pos, quiet + 3.0)
			vfx.chips(pos, dir, 2.2)
			vfx.chips(pos, -dir, 1.8)
			views[a].lose_shield()
			_call("MSG_SHIELD", a, Look.BLOOD.lightened(0.3))
		"wall_bounce", "wall_splat":
			Sfx.at("body_fall", pos, quiet)
			vfx.dust(Vector3(pos.x, 0, pos.z), 1.6)
			_shake(dir, 0.35)
			if e.type == "wall_splat":
				_call("MSG_SPLAT", a, Look.OCHRE)
		"charge":
			Sfx.at("roar_" + who, views[a].head_position, quiet - 6.0, 1.25)
			vfx.dust(pos, 1.5)
			if a == 0 and phase == Phase.FIGHT:
				duel.camera_kick(8.0)
				_speed = 1.0
		"dodge":
			Sfx.at("whoosh_light", pos, quiet - 8.0, 0.7, 3)
			vfx.dust(pos, 1.5)
			vfx.ring(views[a].chest_position, Color(0.75, 0.88, 1.0, 0.5), 1.5, 0.22)
			if a == 0 and phase == Phase.FIGHT:
				duel.camera_kick(5.0)
		"feint":
			_call("MSG_FEINT", a, Look.STEEL)
		"jump":
			vfx.dust(pos, 1.2)
			if e.amount > 1.5:
				vfx.ring(pos, Color(0.8, 0.9, 1.0, 0.7), 2.2, 0.28)
				Sfx.at("whoosh_heavy", pos, quiet - 8.0, 1.3, 3)
			Sfx.at("effort_" + who, views[a].head_position, quiet - 10.0, 1.1, 3)
		"land":
			vfx.dust(pos, 1.6)
			Sfx.at("step", pos, quiet, 0.75, 4)
		"launch":
			vfx.dust(Vector3(pos.x, duel.fighter(foe).floor, pos.z), 2.0)
			vfx.ring(pos + Vector3(0, 0.6, 0), Color(1.0, 0.85, 0.6), 2.4, 0.3)
			Sfx.at("whoosh_heavy", pos, quiet, 1.25, 3)
			_shake(Vector3.UP, 0.4)
			_call("MSG_LAUNCH", a, Look.OCHRE)
		"slam":
			vfx.dust(pos, 3.0)
			vfx.ring(pos + Vector3(0, 0.1, 0), Color(1.0, 0.8, 0.55), 3.4, 0.35)
			Sfx.at("body_fall", pos, quiet + 4.0, 0.8)
			_shake(Vector3.DOWN, 0.7)
			if e.amount == 0.0:
				_call("MSG_SLAM", foe, Color(1.0, 0.45, 0.2))
		"air_tech":
			vfx.ring(views[a].chest_position, Look.STEEL, 1.8, 0.3)
			_call("MSG_AIRTECH", a, Look.STEEL)
		"grab_start":
			Sfx.at("hit_mail", pos, quiet - 6.0, 0.8, 3)
		"grab_break":
			Sfx.at("block_haft", pos, quiet, 1.1, 3)
			vfx.sparks(pos, Vector3.UP, 1.0)
		"throw":
			Sfx.at("body_fall", pos, quiet + 1.0)
			vfx.dust(Vector3(pos.x, 0, pos.z), 1.8)
			_shake(Vector3.DOWN, 0.4)
			_count(a, "damage", e.amount)
		"execution":
			_exec = {"actor": a, "shot": randi() % 3, "side": 1.0 if randf() < 0.5 else -1.0}
			Sfx.at("roar_" + who, views[a].head_position, quiet, 1.0)
			Sfx.duck(2.6)
		"execution_contact":
			Sfx.at("execution", pos, quiet + 4.0)
			Sfx.at("death_" + views[a].fighter_id, views[foe].head_position, quiet)
			vfx.blood(pos, dir, 1.7)
			vfx.blood(pos, Vector3.UP, 1.2)
			_shake(dir, 0.6)
			_slow_to(0.3, 0.45)
			_count(a, "damage", e.amount)
		"berserk":
			Sfx.at("roar_" + who, views[a].head_position, quiet + 4.0, 0.9)
			Sfx.ui("posture_break", quiet - 4.0, 0.6)
			vfx.ring(views[a].chest_position, Color(1.0, 0.3, 0.1), 3.4, 0.5)
			vfx.dust(pos, 2.0)
			_shake(Vector3.UP, 0.4)
			_call("MSG_BERSERK", a, Color(1.0, 0.4, 0.15))
		"exhausted":
			_call("MSG_EXHAUST", a, Look.STEEL)
		"winded":
			Sfx.at("breath", views[a].head_position, quiet + 2.0, 0.9)
			_call("MSG_WINDED", a, Look.STEEL)
		"unblockable":
			Sfx.at("bark", views[a].head_position, quiet + 2.0, 0.9 if who == "torvald" else 1.15)
			vfx.flash(views[a].weapon_tip, Color(1, 0.15, 0.05), 3.0)
			hud.danger[a] = 0.55
			if a == 1 and phase == Phase.FIGHT:
				_call("MSG_UNBLOCKABLE", 0, Color(1.0, 0.3, 0.18))
		"death":
			Sfx.at("death_" + views[foe].fighter_id, pos + Vector3(0, 1.4, 0), quiet + 1.0)
			if _exec.is_empty():
				_slow_to(KILL_SLOW, 0.5)
		"step":
			Sfx.at("hit_mail", pos, quiet - 20.0, 1.5, 3)


func _on_hit(e: Dictionary, info: Dictionary, heavy: bool, quiet: float) -> void:
	var a: int = e.actor
	var foe := 1 - a
	var pos: Vector3 = e.pos
	var dir: Vector3 = e.dir
	var blunt: bool = info.get("type", "") == "blunt"
	Sfx.at("hit_flesh" if e.zone == 0 else "hit_mail", pos, quiet + (2.0 if heavy else -2.0), 0.85 if heavy or blunt else 1.0, 3)
	Sfx.at("pain_" + views[foe].fighter_id, views[foe].head_position, quiet - 4.0, 1.0, 3)
	vfx.sparks(pos, dir, 0.8 if heavy else 0.45)
	if not blunt:
		vfx.blood(pos, dir, 1.3 if heavy else 0.7)
	views[foe].flinch(dir, 7.0 if heavy else 4.0)
	_shake(dir, 0.45 if heavy else 0.15)
	var n: int = duel.fighter(foe).combo
	if n == 1:
		hud.combo(a, 1, e.amount)
	else:
		hud.combo(a, n, e.amount)
	_count(a, "hits", 1)
	_count(a, "damage", e.amount)
	if _stats:
		_stats[a].combo = maxi(_stats[a].combo, n)
	if n >= 3 and heavy and info.get("slot", "") != "LAUNCH" and phase == Phase.FIGHT and Settings.values.cinematic:
		_ender = 0.6
		_ender_side = 1.0 if randf() < 0.5 else -1.0


func _count(i: int, key: String, n: float) -> void:
	if _stats and phase == Phase.FIGHT:
		_stats[i][key] += n


func _call(key: String, side: int, color: Color) -> void:
	if phase == Phase.FIGHT:
		hud.call_out(key, side, color)


func _shake(dir: Vector3, amount: float) -> void:
	duel.camera_shake(dir.normalized() if dir.length() > 0.01 else Vector3.UP, amount)


func _slow_to(scale_: float, sec: float) -> void:
	_slow = scale_
	_slow_left = sec


# ---- per-frame dressing

func _dress_fighter(i: int, dt: float) -> void:
	var s: Dictionary = _state[i]
	var v := views[i]
	var live := false
	var color := Color(0.80, 0.86, 1.0, 0.34)
	if s.move >= 0 and s.state in ["Startup", "Active", "Recovery"]:
		var info := duel.move_info(s.move)
		if info.slot not in ["KICK", "GRAB"]:
			live = s.state == "Active" or (s.state == "Startup" and s.frame > s.startup - 3) or (s.state == "Recovery" and s.frame < 5)
		if info["class"] in ["heavy", "riposte"]:
			color = Color(1.0, 0.86, 0.66, 0.5)
	if s.berserk > 0:
		color = Color(1.0, 0.42, 0.18, 0.55)
	if s.state == "Execution" and s.performer:
		live = s.frame > 84 and s.frame < 102
	vfx.trail(i, live, v.weapon_tip, v.weapon_base, color, dt)
	var streak: bool = s.state in ["Dodge", "Charge"] or (s.state == "Jump" and s.jumps == 2 and s.frame < 16)
	vfx.trail(i + 2, streak, v.chest_position + Vector3(0, 0.25, 0), v.chest_position - Vector3(0, 0.75, 0), Color(0.7, 0.85, 1.0, 0.22), dt)
	hud.danger_at[i] = camera.unproject_position(v.weapon_tip) if not camera.is_position_behind(v.weapon_tip) else Vector2(-200, -200)
	for k in 2:
		var down := v.foot_planted(k)
		if down and not _foot_down[i * 2 + k] and arena.kind == "snow":
			var at := v.foot_world(k)
			arena.step(at + v.basis.z * 0.06, v.rotation.y)
			vfx.dust(at - Vector3(0, 0.1, 0), 0.4)
		_foot_down[i * 2 + k] = down
	# Breath shows in the cold, faster when tired.
	_breath[i] -= dt * (1.0 + 1.8 * (1.0 - s.stamina / 100.0) + (1.5 if s.berserk > 0 else 0.0))
	if _breath[i] <= 0.0 and s.state != "Dead":
		_breath[i] = 2.4
		vfx.breath(v.head_position + v.basis.z * 0.14 - Vector3(0, 0.04, 0), v.basis.z + Vector3.DOWN * 0.2)
		if (s.posture > 75.0 or s.stamina < 25.0) and phase == Phase.FIGHT:
			Sfx.at("breath", v.head_position, -6.0, 1.0)


func _feedback(dt: float) -> void:
	var me: Dictionary = _state[0]
	_speed = move_toward(_speed, 0.0, dt * 2.6)
	_flash.a = move_toward(_flash.a, 0.0, dt * 1.6)
	var hurt := 0.0
	if phase == Phase.FIGHT and mode != "watch" and me.hp < 25.0:
		hurt = 1.0
		_heart -= dt
		if _heart <= 0.0:
			_heart = 0.85
			Sfx.ui("heartbeat", -4.0)
	var m: ShaderMaterial = _screen.material
	m.set_shader_parameter("speed", _speed if Settings.values.blur else 0.0)
	m.set_shader_parameter("wounded", hurt)
	var glare := arena.sun.normalized().dot(-camera.global_basis.z)
	m.set_shader_parameter("rays", smoothstep(0.35, 0.8, glare) if Settings.values.quality > 1 and _auto_step == 0 else 0.0)
	if glare > 0.3:
		m.set_shader_parameter("sun_at", camera.unproject_position(camera.global_position + arena.sun * 100.0) / get_viewport().get_visible_rect().size)
	m.set_shader_parameter("flash", _flash)
	var plain := get_viewport().msaa_3d == Viewport.MSAA_DISABLED
	m.set_shader_parameter("smooth_edges", plain)
	_screen.visible = plain or Settings.values.quality > 0 or hurt > 0.0 or _flash.a > 0.0
	if phase == Phase.FIGHT:
		Sfx.set_heat(1.0 if me.hp < 35.0 or _state[1].hp < 35.0 or me.berserk > 0 or _state[1].berserk > 0 else 0.78)
	hud.prompt = ""
	touch.fury_ready = me.fury >= 100.0
	touch.visible = touch.active() and phase in [Phase.INTRO, Phase.FIGHT] and mode != "watch"
	if phase != Phase.FIGHT or mode == "watch" or auto_play:
		hud.help = ""
		return
	var foe: Dictionary = _state[1]
	if me.state == "Execution":
		hud.prompt = "%s  [%s]" % [tr("P_SKIP"), inputs[0].label("A_JUMP")]
	elif me.fury >= 100.0 and me.berserk <= 0:
		var near: bool = (me.pos as Vector3).distance_to(foe.pos) < 1.9
		var open: bool = (foe.broken or foe.hp < 25.0) and near
		hud.prompt = "%s  [%s]" % [tr("P_EXECUTE" if open else "P_BERSERK"), inputs[0].label("A_EXEC")]
	if mode == "training":
		hud.help = "%s [Tab]: %s     %s" % [tr("TR_DUMMY"), tr(["TR_STAND", "TR_BLOCK", "TR_ATTACK", "TR_AI"][_dummy_mode]), tr("TR_HELP")]
	elif _phase_time < 11.0 and _round == 1:
		var keys := ["A_JUMP", "A_DODGE", "A_LIGHT", "A_HEAVY", "A_BLOCK", "A_CHARGE"]
		if Device.last == Device.TOUCH:
			hud.help = tr("TIP_%d" % (_tip + 1))
		else:
			hud.help = "     ".join(keys.map(func(k: String) -> String: return "%s  %s" % [inputs[0].label(k).get_slice(" /", 0), tr(k)]))
	else:
		hud.help = tr("TIP_%d" % (_tip + 1)) if _phase_time < 20.0 else ""


# ---- camera

func _camera(dt: float, speed: float, frozen: bool, status: Dictionary) -> void:
	var size := get_viewport().get_visible_rect().size
	var aspect := size.x / maxf(1.0, size.y)
	var pose := duel.camera(0, dt * speed, aspect)
	var at: Vector3 = pose.pos
	var look: Vector3 = at + pose.look * 4.0
	var fov: float = pose.fov + Settings.values.fov
	var roll: float = pose.roll
	var a := views[0].position
	var b := views[1].position
	var mid := (a + b) * 0.5
	var ahead := (b - a).normalized()
	var side := ahead.cross(Vector3.UP)
	_orbit += dt

	if phase == Phase.ATTRACT:
		var t := _orbit * 0.10
		at = mid + Vector3(sin(t) * 5.4, 1.35 + 0.35 * sin(t * 1.7), cos(t) * 5.4)
		var cam_right := (mid - at).normalized().cross(Vector3.UP)
		look = mid + Vector3(0, 1.02, 0) - cam_right * (1.35 if menus.current() not in ["title", ""] else 0.0)
		fov = 58.0
		roll = 0.0
	elif phase == Phase.INTRO:
		var t := clampf(_phase_time / 2.3, 0.0, 1.0)
		if t < 0.5:
			# One look at each fighter before the fight.
			var v := views[0] if t < 0.25 else views[1]
			var k := fmod(t, 0.25) / 0.25
			at = v.position + v.basis.z * 1.55 - v.basis.x * (1.25 - 0.3 * k) + Vector3(0, 1.72, 0)
			look = v.position + Vector3(0, 1.5, 0)
			fov = 50.0
		else:
			var e := smoothstep(0.5, 1.0, t)
			at = (mid + side * 6.5 + Vector3(0, 1.1, 0)).lerp(at, e * e)
			look = (mid + Vector3(0, 1.1, 0)).lerp(look, e)
	elif phase in [Phase.ROUND_END, Phase.RESULT]:
		var w: FighterView = views[status.winner] if status.winner in [0, 1] else views[0]
		var t := _phase_time * 0.22 if phase == Phase.ROUND_END else 0.75 + (_orbit * 0.08)
		var e := smoothstep(0.5, 1.6, _phase_time) if phase == Phase.ROUND_END else 1.0
		var from := w.position + w.basis * Vector3(sin(t) * 2.9, 0.85, cos(t) * 2.9)
		var cam_right := (w.position - from).normalized().cross(Vector3.UP)
		var to := w.position + Vector3(0, 1.35, 0) - cam_right * (0.75 if phase == Phase.RESULT else 0.0)
		at = at.lerp(from, e)
		look = look.lerp(to, e)
		fov = lerpf(fov, 56.0, e)
	if not _exec.is_empty() and phase != Phase.ATTRACT:
		var s: Dictionary = _state[_exec.actor]
		if s.state != "Execution":
			_exec = {}
			hud.want = 1.0
		elif Settings.values.cinematic:
			var shot := _execution_shot(s.frame, views[_exec.actor], views[1 - _exec.actor])
			at = shot[0]
			look = shot[1]
			fov = shot[2]
			roll = 0.0
			hud.want = 0.0
	elif _ender > 0.0:
		_ender -= dt
		_shot_blend = minf(1.0, _shot_blend + dt * 7.0)
	if _ender <= 0.0:
		_shot_blend = maxf(0.0, _shot_blend - dt * 4.0)
	if _shot_blend > 0.0 and phase == Phase.FIGHT:
		var e := smoothstep(0.0, 1.0, _shot_blend) * 0.75
		at = at.lerp(mid + side * _ender_side * 3.1 - ahead * 0.6 + Vector3(0, 0.55, 0), e)
		look = look.lerp(mid + Vector3(0, 1.15, 0), e)
	at.y = maxf(at.y, arena.height(at.x, at.z) + 0.25)
	for rock: Array in arena.ROCKS:
		# Rise over a rock instead of cutting into it.
		var near := 1.0 - smoothstep(rock[2] + 0.2, rock[2] + 1.3, Vector2(at.x - rock[0], at.z - rock[1]).length())
		at.y = lerpf(at.y, maxf(at.y, rock[3] + 0.6), near)
	camera.position = at
	if at.distance_to(look) > 0.05:
		camera.look_at(look)
		camera.rotate_object_local(Vector3.BACK, roll)
	camera.fov = clampf(fov, 20.0, 110.0)


## Three authored ways to film an execution. Returns [position, target, field of view].
func _execution_shot(f: float, a: FighterView, v: FighterView) -> Array:
	var ahead := (v.position - a.position).normalized()
	var side: Vector3 = ahead.cross(Vector3.UP) * float(_exec.side)
	var mid := (a.position + v.position) * 0.5
	var t := f / 170.0
	var hit := smoothstep(92.0, 97.0, f)
	match int(_exec.shot):
		0:  # slow arc from the side, closing in
			var ang := lerpf(-0.5, 0.45, t)
			return [mid + (side * cos(ang) + ahead * sin(ang)) * lerpf(3.3, 2.6, hit) + Vector3(0, lerpf(1.25, 0.85, t), 0), mid + Vector3(0, 1.2, 0), 56.0]
		1:  # over the victim's shoulder, then low and wide for the blow
			if f < 80.0:
				return [v.position + ahead * 0.95 + side * 0.55 + Vector3(0, 1.55, 0), a.head_position, lerpf(56.0, 46.0, f / 80.0)]
			return [mid + side * 2.5 - ahead * 0.5 + Vector3(0, 0.45, 0), mid + Vector3(0, 1.2, 0), 60.0]
		_:  # on the attacker's face, then behind the shoulder
			if f < 54.0:
				return [a.head_position + ahead * 0.95 + side * 0.4 - Vector3(0, 0.1, 0), a.head_position, 48.0]
			return [a.position - ahead * 1.2 + side * 1.35 + Vector3(0, lerpf(1.9, 1.3, t), 0), v.chest_position, 58.0]


# ---- training and debug

func _training() -> void:
	match _dummy_mode:
		0: duel.set_dummy(0)
		1: duel.set_dummy(PlayerInput.BLOCK)
		2: duel.set_dummy(PlayerInput.LIGHT if fmod(_clock, 1.6) < 0.05 else 0)
	duel.refill()


func _debug_report(status: Dictionary) -> String:
	var out := "FPS %d   %s" % [Engine.get_frames_per_second(), status.hash]
	for i in 2:
		var s: Dictionary = _state[i]
		var m: String = duel.move_info(s.move).get("id", "-") if s.move >= 0 else "-"
		out += "\n%s  %s %d  %s  HP %d  ST %d  PO %d  FU %d  %s" % [_names[i], s.state, s.frame, m, s.hp, s.stamina, s.posture, s.fury, [status.decision_a, status.decision_b][i]]
	return out


func _draw_boxes() -> void:
	_debug_mesh.clear_surfaces()
	_debug_mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	for i in 2:
		var boxes := duel.debug_hurtboxes(i)
		for k in range(0, boxes.size(), 3):
			_wire(boxes[k], boxes[k + 1], boxes[k + 2].x, Color(0.3, 1.0, 0.4))
		var s: Dictionary = _state[i]
		if s.state == "Active" and s.move >= 0:
			for u in 5:
				var blade := duel.blade_path(s.move, u / 4.0)
				var t := Transform3D(Basis(Vector3.UP, s.yaw), s.pos)
				_wire(t * blade[0], t * blade[1], 0.05, Color(1.0, 0.25, 0.2))
	_debug_mesh.surface_end()


func _wire(a: Vector3, b: Vector3, r: float, color: Color) -> void:
	var y := (b - a).normalized() if a.distance_to(b) > 0.001 else Vector3.UP
	var x := y.cross(Vector3(0.31, 0.2, 0.93)).normalized()
	var z := x.cross(y)
	_debug_mesh.surface_set_color(color)
	for k in 10:
		var p := (x * cos(TAU * k / 10) + z * sin(TAU * k / 10)) * r
		var q := (x * cos(TAU * (k + 1) / 10) + z * sin(TAU * (k + 1) / 10)) * r
		for v: Vector3 in [a + p, a + q, b + p, b + q, a + p, b + p]:
			_debug_mesh.surface_add_vertex(v)


## The picture on slow machines: [share of the window's pixels per side, share of that for the 3D part].
## In a browser the whole canvas shrinks, because the interface, the screen pass and the page cost pixels as well.
const SHARES: Array[Vector2] = [Vector2(1, 1), Vector2(0.8, 1), Vector2(0.67, 1), Vector2(0.58, 0.9), Vector2(0.5, 0.85)]


func _fit_window() -> void:
	var share := SHARES[_auto_share]
	if OS.has_feature("web"):
		JavaScriptBridge.eval("window.drawShare = %f" % share.x)
		get_viewport().scaling_3d_scale = arena.full_scale() * share.y
	else:
		get_viewport().scaling_3d_scale = arena.full_scale() * share.x * share.y


func _lighten() -> void:
	while _auto_step < 3:
		_auto_step += 1
		arena.lighten(_auto_step)


## A browser without graphics acceleration draws everything on the processor. No setting of ours makes up for that, so say it.
func _ask_gpu() -> void:
	_gpu = str(JavaScriptBridge.eval("window.gpuName ? window.gpuName() : '?'"))
	var software := RegEx.create_from_string("(?i)swiftshader|llvmpipe|software|basic render")
	if not software.search(_gpu):
		return
	JavaScriptBridge.eval("""(() => {
		const note = document.createElement('div');
		note.textContent = %s;
		note.style.cssText = 'position:fixed;left:0;right:0;bottom:0;padding:12px 16px;background:#5a1d14;color:#fff;font:16px sans-serif;text-align:center;cursor:pointer;z-index:9;opacity:.95';
		note.onclick = () => { note.remove(); document.querySelector('canvas').focus(); };
		document.body.append(note);
	})()""" % JSON.stringify(tr("WARN_SOFTWARE")))
	_lighten()
	_auto_share = SHARES.size() - 1
	_fit_window()


## Did the smaller picture pay off? If not, the sharpness comes back for good.
func _judge(mean: float) -> bool:
	var before := _mean_before
	_mean_before = 0.0
	if before == 0.0 or mean <= before * 0.88:
		return false
	_auto_share = _share_before
	_share_helps = false
	_fit_window()
	return true


## Lowers the picture's cost when the machine cannot keep up. Far behind, it takes several steps at once.
func _watch_performance() -> void:
	# The engine caps the time it reports at 8 ticks, so below 8 FPS its own number is wrong.
	var now := Time.get_ticks_usec()
	var dt := (now - _last_frame) / 1e6
	_last_frame = now
	if dt > 1.0:
		return
	_frame_time += dt
	_frames += 1
	if _frame_time < 1.5:
		return
	var mean := _frame_time / _frames
	_frame_time = 0.0
	_frames = 0
	var size_ := get_window().size
	hud.speed_text = "%d FPS · %d×%d · %s" % [roundi(1.0 / mean), size_.x, size_.y, _gpu] if _show_speed or mean > 1.0 / 25.0 else ""
	if auto_play:
		return
	if _judge(mean):
		return
	if mean < 1.0 / 48.0:
		return
	if _auto_step < 3:
		if mean > 1.0 / 30.0:
			_lighten()
		else:
			_auto_step += 1
			arena.lighten(_auto_step)
	elif _share_helps and _auto_share < SHARES.size() - 1:
		_mean_before = mean
		_share_before = _auto_share
		_auto_share = mini(_auto_share + (2 if mean > 1.0 / 30.0 else 1), SHARES.size() - 1)
	else:
		return
	_fit_window()
