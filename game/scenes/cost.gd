extends Node
## Hides one part of the picture at a time and prints what a frame costs without it. usage: -- <quality> [light]   (light: as on a machine that cannot keep up)
## Drawing stays off between measurements. That needs --fixed-fps.
var game: Node3D


func _ready() -> void:
	Settings.values.quality = int(OS.get_cmdline_user_args()[0])
	game = load("res://scenes/main.tscn").instantiate()
	game.auto_play = true
	add_child(game)
	while not game.loaded:
		await get_tree().process_frame
	RenderingServer.render_loop_enabled = false
	game.begin("duel", "eirik")
	var worst := 0
	var total := 0
	for i in 200:
		await get_tree().process_frame
	for i in 120:
		var t := Time.get_ticks_usec()
		game._process(1.0 / 60.0)
		t = Time.get_ticks_usec() - t
		total += t
		worst = maxi(worst, t)
	print("scripts: mean %.2f ms, worst %.2f ms" % [total / 120000.0, worst / 1000.0])
	game.set_process(false)
	var a: Arena = game.arena
	if OS.get_cmdline_user_args().size() > 1:
		for i in 3:
			a.lighten(i + 1)
		game._auto_share = 4
		game._fit_window()
		game._process(0.001)
	var groups := {"all": [], "screen pass": [game._screen], "hud": [game.hud], "fighters": game.views, "crowd": a._crowd, "mist": a._banks, "lights": a._lights, "grass": a._grass[0] + a._grass[1], "snow": [a._snow, a._embers]}
	for n in a.get_children():
		var key := ""
		if n is MultiMeshInstance3D and not n in groups["grass"]:
			key = "trees and stones"
		elif n is MeshInstance3D and n.material_override is ShaderMaterial:
			key = n.material_override.shader.resource_path.get_file()
		elif n is MeshInstance3D and not n in a._banks:
			key = "props"
		if key:
			groups.get_or_add(key, []).append(n)
	for key: String in groups:
		var shown: Array = groups[key].filter(func(n: Node) -> bool: return n.visible)
		for n in shown:
			n.visible = false
		await measure("without " + key if key != "all" else "everything")
		for n in shown:
			n.visible = true
	get_viewport().disable_3d = true
	await measure("no 3D at all")
	game._screen.visible = false
	await measure("no 3D, no screen pass")
	game._screen.visible = true
	get_viewport().disable_3d = false
	a._env.glow_enabled = false
	await measure("without glow")
	a._env.background_mode = Environment.BG_COLOR
	await measure("without glow and sky")
	FighterMaterials.outline(false)
	await measure("... and outline")
	get_viewport().msaa_3d = Viewport.MSAA_DISABLED
	await measure("... and MSAA")
	get_tree().quit()


func measure(what: String) -> void:
	RenderingServer.render_loop_enabled = true
	for i in 3:
		await RenderingServer.frame_post_draw
	var t := Time.get_ticks_usec()
	for i in 3:
		await RenderingServer.frame_post_draw
	print("%-28s %4d ms %7d prims %4d draws" % [what, (Time.get_ticks_usec() - t) / 3000,
		RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME),
		RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)])
	RenderingServer.render_loop_enabled = false
