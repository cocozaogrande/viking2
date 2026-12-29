extends Node3D
## Renders chosen moments of a move to PNG files, for looking at the animation frame by frame.
## usage: godot --path game scenes/pose_check.tscn -- <out dir> <spec> ...
## spec: seat:buttons:stick_z:ticks[:hold] e.g. 0:1:0:6,10,14

var duel := SkjaldDuel.new()
var views: Array[FighterView] = []
var cam := Camera3D.new()

func _ready() -> void:
	FighterMaterials.outline.call_deferred(true)  # as in the game
	var err := duel.load_data("res://data")
	if err: push_error(err)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_SKY
	env.environment.sky = Sky.new()
	env.environment.sky.sky_material = ProceduralSkyMaterial.new()
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.environment.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-42, 130, 0)
	sun.shadow_enabled = true
	sun.light_energy = 1.4
	add_child(sun)
	var floor := MeshInstance3D.new()
	floor.mesh = PlaneMesh.new()
	floor.mesh.size = Vector2(30, 30)
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.35, 0.33, 0.3)
	floor.material_override = m
	add_child(floor)
	cam.fov = 38
	add_child(cam)
	for id in _pair():
		var v := FighterView.new()
		add_child(v)
		v.setup(duel, id)
		views.append(v)
	_run.call_deferred()

func _run() -> void:
	RenderingServer.render_loop_enabled = false
	var args := OS.get_cmdline_user_args()
	var out := args[0]
	for k in range(1, args.size()):
		var part := args[k].split(":")
		var seat := int(part[0])
		var buttons := int(part[1])
		var z := float(part[2])
		var stops := Array(part[3].split(",")).map(func(x): return int(x))
		var gap := float(part[4]) if part.size() > 4 else 1.6
		var view := part[5] if part.size() > 5 else "side"
		duel.start(_pair()[0], _pair()[1], 0, 0, 1, 1)
		for v in views: v.reset()
		var a := duel.fighter(0).pos as Vector3
		for t in 200:
			var d: float = (duel.fighter(1).pos - duel.fighter(0).pos).length()
			if d <= gap: break
			duel.set_input(0, Vector2(0, 1), 0, false)
			duel.set_input(1, Vector2(0, -1), 0, false)
			duel.step_once()
			_draw_views(1.0 / 60)
		for t in 30:
			duel.set_input(0, Vector2.ZERO, 0, false)
			duel.set_input(1, Vector2.ZERO, 0, false)
			duel.step_once()
			_draw_views(1.0 / 60)
		for t in range(0, int(stops.back()) + 1):
			duel.set_input(seat, Vector2(0, z if seat == 0 else -z) if t < 3 else Vector2.ZERO, buttons if t < 2 or part.size() > 6 else 0, false)
			duel.step_once()
			_draw_views(1.0 / 60)
			if t in stops:
				_aim(view)
				# Drawing is off except for captures: software rendering is slow. Needs --fixed-fps.
				if view.begins_with("face") or view.begins_with("port") or view.begins_with("three"):
					for v in views:
						for n: Node3D in [v.weapon, v.shield]:
							if n: n.visible = false
				if OS.get_environment("MOOD"):  # four numbers: blink, anger, pain, shout
					var mood := OS.get_environment("MOOD").split_floats(",")
					for v in views:
						for i in 4: v._face.set_blend_shape_value(i, mood[i])
				RenderingServer.render_loop_enabled = true
				for n in 3:
					await RenderingServer.frame_post_draw
				RenderingServer.render_loop_enabled = false
				get_viewport().get_texture().get_image().save_png("%s/%02d_%03d.png" % [out, k, t])
	get_tree().quit()

func _draw_views(dt: float) -> void:
	var s := [duel.fighter(0), duel.fighter(1)]
	for i in 2:
		s[i]["kneel"] = i == 0
		views[i].update_view(s[i], s[1 - i], dt, false)

func _aim(view: String) -> void:
	var mid := (views[0].position + views[1].position) * 0.5 + Vector3(0, 1.0, 0)
	match view:
		"side": cam.position = mid + Vector3(-4.2, 0.4, 0.0)
		"left": cam.position = mid + Vector3(4.2, 0.4, 0.0)
		"front": cam.position = mid + Vector3(0.9, 0.35, -3.4) ; mid = views[0].position + Vector3(0, 1.0, 0); cam.position = mid + Vector3(1.0, 0.3, 3.6)
		"faceA": mid = views[0].head_position; cam.position = mid + Vector3(0.28, 0.04, 0.72)
		"faceB": mid = views[1].head_position; cam.position = mid + Vector3(-0.28, 0.04, -0.72)
		"portA": mid = views[0].head_position + Vector3(0, 0.01, 0); cam.position = mid + views[0].facing() * 0.62
		"threeA": mid = views[0].head_position + Vector3(0, 0.01, 0); cam.position = mid + views[0].facing().rotated(Vector3.UP, 0.7) * 0.62
		"bodyA": mid = views[0].position + Vector3(0, 0.95, 0); cam.position = mid + Vector3(1.2, 0.3, 2.9)
		"bodyB": mid = views[1].position + Vector3(0, 0.98, 0); cam.position = mid + Vector3(-1.2, 0.3, -2.9)
	cam.look_at(mid)

## PAIR=kari,torvald in the environment picks the two fighters.
func _pair() -> PackedStringArray:
	return (OS.get_environment("PAIR") if OS.get_environment("PAIR") else "eirik,torvald").split(",")
