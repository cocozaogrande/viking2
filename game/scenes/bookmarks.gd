extends Node
## Photographs the scenery from fixed places, for before and after comparisons, and prints the render load.
## usage: godot --path game --fixed-fps 60 scenes/bookmarks.tscn -- <out dir> <quality> [arena]
## Drawing stays off between captures. That needs --fixed-fps.

const SHOTS := [
	[Vector3(-7, 1.7, -9), Vector3(6, 1.6, 8), 62.0], [Vector3(9.5, 1.6, -1.0), Vector3(-10, 2.6, -12), 62.0],
	[Vector3(0, 2.2, 10), Vector3(-4, 3.0, -20), 66.0], [Vector3(-10, 5.0, 6), Vector3(14, 1.0, -4), 66.0],
	[Vector3(2, 1.2, 3), Vector3(9, 0.6, 7), 50.0], [Vector3(-3, 1.5, -2), Vector3(-20, 5.0, 4), 60.0],
]


func _ready() -> void:
	var a := OS.get_cmdline_user_args()
	seed(5)
	Settings.values.quality = int(a[1])
	if a.size() > 2:
		Settings.values.arena = ArenaThemes.ORDER.find(a[2])
	var game: Node3D = load("res://scenes/main.tscn").instantiate()
	game.auto_play = true
	add_child(game)
	while not game.loaded:
		await get_tree().process_frame
	RenderingServer.render_loop_enabled = false
	game.begin("duel", "kari")
	for i in 200:
		await get_tree().process_frame
	game.set_process(false)
	game.hud.visible = false
	var cam := Camera3D.new()
	cam.far = 900.0
	add_child(cam)
	cam.make_current()
	for i in SHOTS.size():
		cam.position = SHOTS[i][0]
		cam.look_at(SHOTS[i][1])
		cam.fov = SHOTS[i][2]
		await get_tree().process_frame
		RenderingServer.render_loop_enabled = true
		for n in 3:
			await RenderingServer.frame_post_draw
		var t := Time.get_ticks_usec()
		for n in 2:
			await RenderingServer.frame_post_draw
		print("shot %d: %d ms, %d primitives, %d draws" % [i, (Time.get_ticks_usec() - t) / 2000,
			RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME),
			RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)])
		get_viewport().get_texture().get_image().save_png("%s/%d.png" % [a[0], i])
		RenderingServer.render_loop_enabled = false
	get_tree().quit()
