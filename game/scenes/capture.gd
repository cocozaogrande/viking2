extends Node
## Plays the real game with the AI on both sides and saves chosen moments, for review.
## usage: godot --path game --fixed-fps 60 scenes/capture.tscn -- <out dir> <warrior> <quality> <seed> <frame,...|menu:screen,...|exec:shot>
## ARENA=forest in the environment picks the arena.
## Drawing stays off between captures. That needs --fixed-fps.

var game: Node3D


func _ready() -> void:
	var a := OS.get_cmdline_user_args()
	seed(int(a[3]))
	Settings.values.quality = int(a[2])
	Settings.values.arena = maxi(0, ArenaThemes.ORDER.find(OS.get_environment("ARENA")))
	if a.size() > 5:
		Settings.values.language = a[5]
		TranslationServer.set_locale(a[5])
	game = load("res://scenes/main.tscn").instantiate()
	game.auto_play = true
	add_child(game)
	_run.call_deferred(a[0], a[1], a[4])


func _shot(path: String) -> void:
	RenderingServer.render_loop_enabled = true
	for i in 3:
		await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(path)
	RenderingServer.render_loop_enabled = false


func _run(out: String, warrior: String, list: String) -> void:
	while not game.loaded:
		await get_tree().process_frame
	RenderingServer.render_loop_enabled = false
	if list.begins_with("menu:"):
		for screen in list.trim_prefix("menu:").split(","):
			for i in 40:
				await get_tree().process_frame
			game.menus.close()
			game.menus.open(screen)
			for i in 20:
				await get_tree().process_frame
			await _shot("%s/%s.png" % [out, screen])
	elif list.begins_with("exec:"):
		# Waits for an execution, films it with the chosen shot, then the end of the round and the results.
		Settings.values.rounds = 1
		for attempt in 12:
			game.begin("duel", warrior)
			while game._exec.is_empty() and game.phase != game.Phase.RESULT:
				await get_tree().process_frame
			if not game._exec.is_empty():
				break
		game._exec.shot = int(list.trim_prefix("exec:"))
		for f in [30, 60, 90, 100, 130, 160]:
			while not game._exec.is_empty() and game._state[game._exec.actor].frame < f:
				await get_tree().process_frame
			await _shot("%s/%05d.png" % [out, f])
		for i in 170:
			await get_tree().process_frame
		await _shot(out + "/10000.png")
		while game.phase != game.Phase.RESULT:
			await get_tree().process_frame
		for i in 60:
			await get_tree().process_frame
		await _shot(out + "/10001.png")
	else:
		game.begin("duel", warrior)
		var frame := 0
		for stop in list.split(","):
			while frame < int(stop):
				await get_tree().process_frame
				frame += 1
			await _shot("%s/%05d.png" % [out, frame])
			frame += 3
	get_tree().quit()
