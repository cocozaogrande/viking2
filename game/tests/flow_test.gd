extends Node
## Drives the real game with synthetic device events and checks every screen and rule of the flow.
## usage: godot --headless --path game --fixed-fps 60 tests/flow_test.tscn

var game: Node3D
var failures := 0
var checks := 0


func check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL ", what)


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func key(code: Key, down: bool) -> void:
	var e := InputEventKey.new()
	e.keycode = code
	e.physical_keycode = code
	e.pressed = down
	Input.parse_input_event(e)


func press(code: Key, hold := 3) -> void:
	key(code, true)
	await frames(hold)
	key(code, false)
	await frames(3)


func finger(at: Vector2, index: int, down: bool) -> void:
	var e := InputEventScreenTouch.new()
	e.position = get_viewport().get_final_transform() * at
	e.index = index
	e.pressed = down
	Input.parse_input_event(e)


func pad(button: JoyButton, down: bool) -> void:
	var e := InputEventJoypadButton.new()
	e.device = 0
	e.button_index = button
	e.pressed = down
	Input.parse_input_event(e)


func _ready() -> void:
	seed(7)
	_settings_recover()
	game = load("res://scenes/main.tscn").instantiate()
	add_child(game)
	while not game.loaded:
		await get_tree().process_frame
	await _menus()
	await _duel()
	await _latency()
	await _slow_frames()
	await _touch()
	await _training()
	await _air_combo()
	await _spear_kick_grab()
	await _matches()
	print("%d checks, %d failed" % [checks, failures])
	get_tree().quit(1 if failures else 0)


func _settings_recover() -> void:
	var before := FileAccess.get_file_as_bytes(Settings.PATH)
	var had := FileAccess.file_exists(Settings.PATH)
	for text in ["\u0001\u0002 not a config [[[", "[options]\nfov=\"wide\"\nquality=99\nrounds=2\n", ""]:
		var f := FileAccess.open(Settings.PATH, FileAccess.WRITE)
		f.store_string(text)
		f.close()
		Settings.values = Settings.DEFAULTS.duplicate()
		Settings._enter_tree()
		check(Settings.values.fov == 0.0 and Settings.values.quality <= 3 and Settings.values.rounds == 2, "damaged settings fall back")
	Settings.put("shake", 0.4)
	Settings.values = Settings.DEFAULTS.duplicate()
	Settings._enter_tree()
	check(is_equal_approx(Settings.values.shake, 0.4), "settings are kept")
	if had:
		var f := FileAccess.open(Settings.PATH, FileAccess.WRITE)
		f.store_buffer(before)
	else:
		DirAccess.remove_absolute(Settings.PATH)
	Settings.values = Settings.DEFAULTS.duplicate()


func _menus() -> void:
	check(game.menus.current() == "title", "starts on the title")
	await press(KEY_ENTER)
	check(game.menus.current() == "main", "any key opens the main menu")
	for y in range(40, 700, 30):
		game.menus.close()
		game.menus.open("title")
		await frames(2)
		finger(Vector2(640, y), 0, true)
		await frames(2)
		finger(Vector2(640, y), 0, false)
		await frames(2)
		check(game.menus.current() == "main", "a touch at height %d opens the main menu" % y)
	for screen in ["select", "moves", "options", "credits"]:
		game.menus.open(screen)
		await frames(4)
		check(get_viewport().gui_get_focus_owner() != null, screen + " can be used without a mouse")
		await press(KEY_ESCAPE)
		check(game.menus.current() == "main", "back from " + screen)
	for table in ["pt_BR", "en_US"]:
		TranslationServer.set_locale(table)
		for k in ["TIP_1", "TIP_5", "P_EXECUTE", "MSG_PARRY", "TR_HELP"]:
			check(tr(k) != k, "%s has %s" % [table, k])
	TranslationServer.set_locale("pt_BR")


func _fight() -> void:
	game.begin("duel", "eirik")
	for i in 400:
		await get_tree().process_frame
		if game.phase == game.Phase.FIGHT:
			break
	check(game.phase == game.Phase.FIGHT, "the intro ends")


func _duel() -> void:
	await _fight()
	var from: Vector3 = game.duel.fighter(0).pos
	key(KEY_W, true)
	await frames(30)
	key(KEY_W, false)
	check(from.distance_to(game.duel.fighter(0).pos) > 0.6, "W walks forward")
	await press(KEY_ESCAPE)
	check(game.menus.current() == "pause" and get_tree().paused, "Esc pauses")
	var held: String = str(game.duel.status().tick)
	await frames(30)
	check(held == str(game.duel.status().tick), "nothing moves while paused")
	await press(KEY_ESCAPE)
	check(not game.menus.is_open() and not get_tree().paused, "Esc resumes")
	await frames(5)
	check(held != str(game.duel.status().tick), "the fight goes on")


func _latency() -> void:
	var worst := 0
	for wanted: Array in [[KEY_J, "light"], [KEY_K, "heavy"], [KEY_SPACE, "jump"], [KEY_SHIFT, "dodge"], [KEY_L, "block"], [KEY_F, "kick"]]:
		game.begin("training", "eirik")
		for i in 200:
			await get_tree().process_frame
			if game.phase == game.Phase.FIGHT:
				break
		await frames(20)
		var before: String = game.duel.fighter(0).state
		key(wanted[0], true)
		var n := 0
		while game.duel.fighter(0).state == before and not (wanted[1] == "block" and game.duel.fighter(0).get("blocking", false)) and n < 30:
			await get_tree().process_frame
			n += 1
		key(wanted[0], false)
		worst = maxi(worst, n)
		check(n <= 6, "%s answers within 100 ms (%d frames)" % [wanted[1], n])
	print("slowest answer to a key: %d frames" % worst)


## A slow machine once got a torso that shook and flew apart, because its springs took one step per drawn frame.
func _slow_frames() -> void:
	game.begin("training", "eirik")
	await frames(170)
	var v: FighterView = game.views[1]
	for dt: float in [1.0 / 60, 0.1]:
		v.reset()
		var worst := 0.0
		for i in int(3.0 / dt):
			if i % 4 == 0:
				v.flinch(Vector3(0.6, 0, 0.8), 5.0)
			v.update_view(game._state[1], game._state[0], dt, false)
			var bend := (v._global["hips"] as Transform3D).basis.get_rotation_quaternion().angle_to((v._global["chest"] as Transform3D).basis.get_rotation_quaternion())
			worst = maxf(worst, bend)
		check(worst < 1.2, "the torso stays together at %d FPS (%.2f rad)" % [roundi(1.0 / dt), worst])


func _touch() -> void:
	await _fight()
	var size: Vector2 = game.touch.size
	finger(Vector2(200, size.y - 160), 0, true)
	await frames(2)
	check(game.touch.active() and game.touch.visible, "a touch shows the touch controls")
	var e := InputEventScreenDrag.new()
	e.index = 0
	e.position = get_viewport().get_final_transform() * Vector2(200, size.y - 260)
	var from: Vector3 = game.duel.fighter(0).pos
	Input.parse_input_event(e)
	await frames(30)
	check(from.distance_to(game.duel.fighter(0).pos) > 0.5, "the touch stick moves the fighter")
	finger(e.position, 0, false)
	await frames(40)
	for b: Array in TouchControls.BUTTONS:
		game.touch._fingers.clear()
		finger(size + b[0], 1, true)
		await get_tree().process_frame
		check(game.touch._fingers.get(1, 0) == b[2], "touch button " + b[3])
		finger(size + b[0], 1, false)
		await frames(2)
	finger(Vector2(size.x / 2, 34), 2, true)
	await frames(3)
	check(game.menus.current() == "pause", "the touch pause button pauses")
	finger(Vector2(size.x / 2, 34), 2, false)
	game.unpause()
	pad(JOY_BUTTON_START, true)
	await frames(2)
	pad(JOY_BUTTON_START, false)
	check(game.menus.current() == "pause" and Device.last == Device.PAD, "Start on a gamepad pauses")
	game.unpause()


func _training() -> void:
	game.begin("training", "torvald")
	await frames(90)
	for k in [KEY_F1, KEY_F2, KEY_F4, KEY_TAB, KEY_TAB, KEY_TAB, KEY_TAB, KEY_F3, KEY_F3]:
		await press(k)
		await frames(20)
	check(game.hud.debug_text != "", "debug text shows")
	var tick: int = game.duel.status().tick
	await frames(20)
	check(tick == game.duel.status().tick, "stepping holds the frame")
	await press(KEY_F5)
	check(game.phase == game.Phase.FIGHT, "training goes on")
	game._dummy_mode = 0
	game._debug.slow = false
	await press(KEY_Q)
	await frames(10)
	check(game.duel.fighter(0).berserk > 0, "berserk starts with full fury")


## Plays launcher, chase, three air cuts and the slam with real keys. With a folder after `--` it also takes pictures.
func _air_combo() -> void:
	var out: String = OS.get_cmdline_user_args()[0] if OS.get_cmdline_user_args() else ""
	for who in ["kari", "eirik", "torvald"]:
		game.begin("training", who)
		for i in 300:
			await get_tree().process_frame
			if game.phase == game.Phase.FIGHT:
				break
		await frames(60)
		game._dummy_mode = 0
		game.duel.set_dummy(0)
		game.duel.set_input(0, Vector2.ZERO, 0, false)
		key(KEY_W, true)
		for i in 200:
			await get_tree().process_frame
			if game.duel.fighter(0).pos.distance_to(game.duel.fighter(1).pos) < 1.9:
				break
			if i % 8 == 7:  # letting go aims the stick by the camera again
				key(KEY_W, false)
				await frames(2)
				key(KEY_W, true)
		key(KEY_W, false)
		await frames(20)
		var seen := {}
		var most := 0
		var highest := 0.0
		var shot := 0
		for i in 420:
			var f: Dictionary = game.duel.fighter(0)
			var foe: Dictionary = game.duel.fighter(1)
			var slot: String = game.duel.move_info(f.move).slot if f.move >= 0 else ""
			most = maxi(most, foe.combo)
			if out:  # needs --fixed-fps; must go if the game gets GPU particles
				RenderingServer.render_loop_enabled = most > 0 and i % 9 in [7, 8, 0]
			highest = maxf(highest, foe.pos.y)
			if slot:
				seen[slot] = true
			if i % 3 == 0:
				var k: Key = KEY_J
				if f.state == "Recovery":
					k = KEY_K if slot in ["L2", "JL3"] else (KEY_SPACE if slot == "LAUNCH" else KEY_J)
				if seen.has("JH") and f.state != "Recovery":
					k = KEY_NONE
				if k != KEY_NONE and f.state in ["Idle", "Jump", "Recovery"]:
					key(k, true)
					await get_tree().process_frame
					key(k, false)
			await get_tree().process_frame
			if out and most > 0 and i % 9 == 0 and shot < 24 and DisplayServer.get_name() != "headless":
				await RenderingServer.frame_post_draw
				get_viewport().get_texture().get_image().save_png("%s/%s_%02d.png" % [out, who, shot])
				shot += 1
			if seen.has("JH") and foe.state in ["Getup", "Idle"]:
				break
		check(most >= 7, "%s lands the whole air combo (%d hits, %s)" % [who, most, " ".join(seen.keys())])
		check(highest > 1.5, "%s launches the opponent (%.1f m)" % [who, highest])


## Throws a spear from afar, kicks, then grabs and hurls, with real keys.
func _spear_kick_grab() -> void:
	for who in ["kari", "eirik", "torvald"]:
		game.begin("training", who)
		for i in 300:
			await get_tree().process_frame
			if game.phase == game.Phase.FIGHT:
				break
		await frames(60)
		var before: int = game.duel.fighter(0).spears
		var hp: float = game.duel.fighter(1).hp
		var flew := false
		var hurt := false
		key(KEY_T, true)
		await frames(2)
		key(KEY_T, false)
		for i in 120:
			await get_tree().process_frame
			flew = flew or game._flying[0].visible
			hurt = hurt or game.duel.fighter(1).hp < hp
		check(flew, who + " puts a spear in the air")
		check(before == 3 and hurt, "%s hits from afar with the spear" % who)
		key(KEY_W, true)
		for i in 200:
			await get_tree().process_frame
			if game.duel.fighter(0).pos.distance_to(game.duel.fighter(1).pos) < 1.35:
				break
			if i % 8 == 7:
				key(KEY_W, false)
				await frames(2)
				key(KEY_W, true)
		key(KEY_W, false)
		await frames(20)
		var foot := 0.0
		key(KEY_F, true)
		await frames(2)
		key(KEY_F, false)
		for i in 40:
			await get_tree().process_frame
			foot = maxf(foot, game.views[0]._global["foot.R"].origin.y)
		check(foot > 0.95, "%s kicks at chest height (%.2f m)" % [who, foot])
		await frames(60)
		key(KEY_W, true)
		for i in 120:
			await get_tree().process_frame
			if game.duel.fighter(0).pos.distance_to(game.duel.fighter(1).pos) < 1.25:
				break
		key(KEY_W, false)
		await frames(12)
		var high := 0.0
		var held := false
		var cry := 0.0
		var ache := 0.0
		key(KEY_G, true)
		await frames(2)
		key(KEY_G, false)
		for i in 140:
			await get_tree().process_frame
			var foe: Dictionary = game.duel.fighter(1)
			held = held or foe.state == "Grabbed"
			if foe.state in ["Grabbed", "Launched"]:
				high = maxf(high, game.views[1].chest_position.y)
			cry = maxf(cry, game.views[0]._face.get_blend_shape_value(3))
			ache = maxf(ache, game.views[1]._face.get_blend_shape_value(2))
		check(cry > 0.6 and ache > 0.3, "%s shouts and the opponent's face shows pain" % who)
		check(held and high > 1.8, "%s lifts the opponent overhead (%.2f m)" % [who, high])


## Whole matches between bots: executions, deaths, rounds, results, rematch, leaving. Feet are measured on the way.
func _matches() -> void:
	game.auto_play = true
	Settings.values.rounds = 2
	var executions := 0
	var clipped := 0
	var frames := 0
	var tops := 0.0
	var slides: Array[float] = []
	var was_exec := false
	for m in 6:
		game.begin("duel", ["kari", "eirik", "torvald"][m % 3])
		var held := [Vector3.INF, Vector3.INF, Vector3.INF, Vector3.INF]
		var n := 0
		while game.phase != game.Phase.RESULT and n < 60 * 240:
			await get_tree().process_frame
			n += 1
			if not game._exec.is_empty() and not was_exec:
				executions += 1
			was_exec = not game._exec.is_empty()
			if game.phase == game.Phase.INTRO:
				held.fill(Vector3.INF)
				continue
			for i in 2:
				var v: FighterView = game.views[i]
				frames += 1
				if v.arm_depth() > 0.25:
					clipped += 1
				tops = maxf(tops, v.position.y)
				for k in 2:
					var id := i * 2 + k
					var down: bool = v.foot_planted(k)
					var at := v.foot_world(k)
					if down and held[id] != Vector3.INF:
						slides.append(Vector2(at.x - held[id].x, at.z - held[id].z).length())
					elif down:
						held[id] = at
					if not down:
						held[id] = Vector3.INF
		check(game.phase == game.Phase.RESULT, "match %d ends" % m)
		check(game.menus.current() == "result", "results show")
		check(maxi(game._wins[0], game._wins[1]) == 2, "two rounds win the match")
	print("arms inside the body in %.2f%% of %d poses; highest jump %.1f m" % [100.0 * clipped / maxf(1, frames), frames, tops])
	check(clipped < frames * 0.02, "arms stay out of the body")
	check(tops > 1.5, "the opponent jumps in a match")
	slides.sort()
	var p95: float = slides[int(slides.size() * 0.95)]
	print("executions seen: %d; planted foot drift p50 %.1f cm, p95 %.1f cm, worst %.1f cm" % [
		executions, slides[slides.size() / 2] * 100, p95 * 100, slides[-1] * 100])
	check(p95 < 0.03, "planted feet stay within 3 cm")
	game.menus.rematch.emit()
	await frames(5)
	check(game.phase == game.Phase.INTRO and game._wins == [0, 0], "rematch starts clean")
	game.menus.leave.emit()
	await frames(5)
	check(game.phase == game.Phase.ATTRACT and game.menus.current() == "main", "leaving returns to the menu")
	# Every arena can be chosen, for a duel and for training, and all share the flat ring.
	check(Settings.DEFAULTS.arena != ArenaThemes.ORDER.find("fjord"), "the fjord is not the first arena")
	var kept: int = Settings.values.arena
	for i in ArenaThemes.ORDER.size():
		var t := Time.get_ticks_msec()
		Settings.values.arena = (kept + i + 1) % 4
		Settings.changed.emit()
		await frames(3)
		print("arena %s stands after %d ms" % [game.arena.kind, Time.get_ticks_msec() - t])
		check(game.arena.kind == ArenaThemes.current(), "arena changes behind the menu")
		check(game.arena.height(9, 9) == 0.0 and game.arena.height(-16, 0) == 0.0, "the ring is flat")
		check(tr("arena_" + game.arena.kind) != "arena_" + game.arena.kind, "the arena has a name")
		var here: Arena = game.arena
		game.menus.play.emit(["duel", "training"][i % 2], "kari")
		await frames(30)
		check(game.arena == here and game.phase != game.Phase.ATTRACT, "the fight starts in the chosen arena")
		game.menus.leave.emit()
		await frames(3)
	check(Settings.values.arena == kept, "all four were tried")
	# Fewer pixels are only kept when they buy frames.
	game._auto_step = 3
	game._share_before = 0
	game._auto_share = 1
	game._mean_before = 0.050
	check(game._judge(0.049) and game._auto_share == 0 and not game._share_helps, "a smaller picture that does not help is undone")
