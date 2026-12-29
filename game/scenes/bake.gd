extends Node
## Renders the distant land ("far", six cube faces) or the lit field ("ground", two top views) to PNG.
## Run through tools/assets/bake_scenery.sh, which also packs the pictures into game/assets/tex.
## usage: godot --path game --fixed-fps 60 scenes/bake.tscn -- <out dir> <far|ground> <arena>


func _ready() -> void:
	var a := OS.get_cmdline_user_args()
	Arena.stage = a[1]
	Settings.values.quality = 2
	Settings.values.arena = ArenaThemes.ORDER.find(a[2])
	var game: Node3D = load("res://scenes/main.tscn").instantiate()
	add_child(game)
	while not game.loaded:
		await get_tree().process_frame
	RenderingServer.render_loop_enabled = false  # needs --fixed-fps
	game.set_process(false)
	for n: Node in game.get_children():
		if n is CanvasLayer or n is FighterView or n is Vfx:
			n.visible = false
	var arena: Arena = game.arena
	for n in arena._live:
		n.visible = false
	var view := SubViewport.new()
	view.msaa_3d = Viewport.MSAA_4X
	view.positional_shadow_atlas_size = 0
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(view)
	var cam := Camera3D.new()
	# Half exposure and no tone curve: the game brightens it again and applies its own.
	var env: Environment = arena._env.duplicate()
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	env.tonemap_exposure = 0.5
	env.glow_enabled = false
	cam.environment = env
	view.add_child(cam)
	cam.current = true
	if a[1] == "far":
		arena._sun.shadow_enabled = false
		view.size = Vector2i(2048, 2048)
		cam.fov = 90
		cam.far = 900
		cam.near = 0.5
		cam.position = Vector3(0, 1.8, 0)
		for n in arena.get_children():
			if n is MeshInstance3D and n.mesh is ArrayMesh and Vector2(n.position.x, n.position.z).length() < arena.near and n.material_override == null:
				n.visible = false
			if n is MultiMeshInstance3D:
				var mm: MultiMesh = n.multimesh
				for i in mm.instance_count:
					var t := mm.get_instance_transform(i)
					if Vector2(t.origin.x, t.origin.z).length() < arena.near:
						mm.set_instance_transform(i, t.scaled_local(Vector3.ONE * 0.0001))
		for n in arena._crowd:
			n.visible = false
		for n in arena.find_children("*", "MeshInstance3D", true, false):
			if n.material_override is ShaderMaterial and not n.material_override.shader.resource_path.get_file() in ["terrain.gdshader", "land.gdshader", "water.gdshader"]:
				n.visible = false
		for f: Array in [["px", Vector3.RIGHT, Vector3.UP], ["nx", Vector3.LEFT, Vector3.UP], ["pz", Vector3.BACK, Vector3.UP], ["nz", Vector3.FORWARD, Vector3.UP], ["py", Vector3.UP, Vector3.BACK], ["ny", Vector3.DOWN, Vector3.FORWARD]]:
			cam.look_at(cam.position + f[1], f[2])
			await _shoot(view, "%s/%s.png" % [a[0], f[0]])
	else:
		env.fog_enabled = false
		RenderingServer.directional_shadow_atlas_set_size(8192, false)
		arena._sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
		arena._sun.directional_shadow_max_distance = 170
		view.size = Vector2i(4096, 4096)
		cam.projection = Camera3D.PROJECTION_ORTHOGONAL
		cam.near = 0.5
		cam.far = 160
		cam.position = Vector3(0, 80, 0)
		cam.rotation = Vector3(-PI / 2, 0, 0)
		# Things on the field leave their shadow in the picture, not themselves.
		for n in arena.find_children("*", "GeometryInstance3D", true, false):
			if n.material_override is ShaderMaterial and n.material_override.shader.resource_path.get_file() in ["terrain.gdshader", "land.gdshader"]:
				continue
			var soft: bool = n is MultiMeshInstance3D and n in arena._grass[0] + arena._grass[1]
			if soft or n.material_override is ShaderMaterial and not n.material_override.shader.resource_path.ends_with("rock.gdshader"):
				n.visible = false
			else:
				n.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
		for f: Array in [["near", 34.0], ["wide", 128.0]]:
			cam.size = f[1]
			await _shoot(view, "%s/%s.png" % [a[0], f[0]])
	get_tree().quit()


func _shoot(view: SubViewport, path: String) -> void:
	RenderingServer.render_loop_enabled = true
	for i in 3:
		await RenderingServer.frame_post_draw
	view.get_texture().get_image().save_png(path)
	RenderingServer.render_loop_enabled = false
