class_name Arena
extends Node3D
## The hazelled field by the fjord. Everything that can block the camera stays outside its reach.

const TORCHES := 6
const SUN := Vector3(0.80, 0.27, -0.54)

var _noise := FastNoiseLite.new()
var _sun := DirectionalLight3D.new()
var _env := Environment.new()
var _lights: Array[OmniLight3D] = []
var _grass: Array[MultiMeshInstance3D] = []
var _crowd: Array[Node3D] = []
var _embers: CPUParticles3D
var _snow: CPUParticles3D
var _props: Node3D
var _time := 0.0
var _materials := {}


## x, z, radius, height. Must match kPlatforms in the simulation.
const ROCKS := [[7.0, 3.6, 1.7, 1.4], [-7.0, -3.6, 1.7, 1.4], [-6.6, 4.4, 1.4, 2.3], [6.6, -4.4, 1.4, 2.3]]


func _ready() -> void:
	_noise.seed = 793
	_noise.frequency = 0.012
	_noise.fractal_octaves = 4
	_props = load("res://assets/props.glb").instantiate()
	_sky()
	_ground()
	_water()
	_build()
	_platforms()
	_plants()
	_weather()
	_props.free()
	apply_quality()
	Settings.changed.connect(apply_quality)


func _tex(name: String) -> Texture2D:
	return load("res://assets/tex/%s.png" % name)


func height(x: float, z: float) -> float:
	var r := Vector2(x, z).length()
	var out := smoothstep(20.0, 60.0, r)
	var n := _noise.get_noise_2d(x, z)
	var h := (n * 5.0 + 1.6) * out
	# The fjord opens toward the sun; ridges close in behind it and around the field.
	var toward := (x * SUN.x + z * SUN.z) / 0.965
	var across := absf(x * SUN.z - z * SUN.x) / 0.965
	var shore := smoothstep(30.0, 48.0, toward) * (1.0 - smoothstep(55.0, 120.0, across - toward * 0.22))
	var ridge := smoothstep(95.0, 330.0, r)
	var peaks := absf(_noise.get_noise_2d(x * 0.55 + 900.0, z * 0.55))
	h += ridge * (26.0 + 150.0 * pow(1.0 - peaks, 3.0)) * (0.7 + 0.6 * _noise.get_noise_2d(x * 0.3, z * 0.3 + 400.0))
	return lerpf(h, -5.0, shore)


func _sky() -> void:
	var m := ShaderMaterial.new()
	m.shader = load("res://shaders/sky.gdshader")
	m.set_shader_parameter("noise", _tex("splat"))
	m.set_shader_parameter("sun_dir", SUN)
	var sky := Sky.new()
	sky.sky_material = m
	sky.radiance_size = Sky.RADIANCE_SIZE_128
	_env.background_mode = Environment.BG_SKY
	_env.sky = sky
	_env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	_env.ambient_light_energy = 1.7
	_env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	_env.tonemap_mode = Environment.TONE_MAPPER_ACES
	_env.tonemap_exposure = 1.15
	_env.tonemap_white = 5.0
	_env.fog_enabled = true
	_env.fog_light_color = Color(0.36, 0.42, 0.50)
	_env.fog_sun_scatter = 0.35
	_env.fog_density = 0.0042
	_env.fog_sky_affect = 0.0
	_env.glow_enabled = true
	_env.glow_intensity = 0.5
	_env.glow_bloom = 0.04
	_env.glow_hdr_threshold = 1.05
	var we := WorldEnvironment.new()
	we.environment = _env
	add_child(we)
	add_child(_sun)
	_sun.look_at_from_position(SUN * 10.0, Vector3.ZERO)
	_sun.light_color = Color(1.0, 0.74, 0.50)
	_sun.light_energy = 2.1
	_sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	_sun.directional_shadow_max_distance = 45.0
	_sun.directional_shadow_split_1 = 0.28
	_sun.shadow_bias = 0.03
	_sun.shadow_normal_bias = 1.2
	# A cool light from the shaded side keeps silhouettes readable.
	var rim := DirectionalLight3D.new()
	add_child(rim)
	rim.look_at_from_position(Vector3(-0.6, 0.7, 0.8) * 10.0, Vector3.ZERO)
	rim.light_color = Color(0.55, 0.70, 1.0)
	rim.light_energy = 0.55
	rim.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY


func _ground() -> void:
	var radii: Array[float] = []
	var r := 0.0
	while r < 420.0:
		radii.append(r)
		r += 1.6 if r < 26.0 else r * 0.04
	var sides := 192
	var pos := PackedVector3Array()
	var nrm := PackedVector3Array()
	for a in radii:
		for i in sides:
			var t := TAU * i / sides
			var x := a * sin(t)
			var z := a * cos(t)
			pos.append(Vector3(x, height(x, z), z))
			var e := maxf(0.5, a * 0.02)
			nrm.append(Vector3(height(x - e, z) - height(x + e, z), 2.0 * e, height(x, z - e) - height(x, z + e)).normalized())
	# Split in rings so that each part only takes the torches near it.
	var cuts := [0, 9, radii.size() - 1]
	for c in 2:
		var idx := PackedInt32Array()
		for i in range(cuts[c], cuts[c + 1]):
			for j in sides:
				var k := (j + 1) % sides
				var p := i * sides + j
				var q := i * sides + k
				idx.append_array([p, q, p + sides, q, q + sides, p + sides])
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = pos
		arrays[Mesh.ARRAY_NORMAL] = nrm
		var uv := PackedVector2Array()
		var tan := PackedFloat32Array()
		for p in pos:
			uv.append(Vector2(p.x, p.z))
			tan.append_array([1.0, 0.0, 0.0, -1.0])
		arrays[Mesh.ARRAY_TEX_UV] = uv
		arrays[Mesh.ARRAY_TANGENT] = tan
		arrays[Mesh.ARRAY_INDEX] = idx
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		var node := MeshInstance3D.new()
		node.mesh = mesh
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var m := ShaderMaterial.new()
		m.shader = load("res://shaders/terrain.gdshader")
		for t: String in ["mud_a", "mud_n", "grass_a", "grass_n", "rock_a", "splat"]:
			m.set_shader_parameter(t, _tex(t))
		node.material_override = m
		add_child(node)


func _water() -> void:
	var node := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(900, 900)
	node.mesh = plane
	node.position = Vector3(SUN.x, 0, SUN.z) * 420.0 + Vector3(0, -1.7, 0)
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var m := ShaderMaterial.new()
	m.shader = load("res://shaders/water.gdshader")
	m.set_shader_parameter("waves", _tex("water_n"))
	node.material_override = m
	add_child(node)


func _material(name: String) -> Material:
	if _materials.has(name):
		return _materials[name]
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.vertex_color_is_srgb = true
	var maps := {"planks": ["planks", 1.0], "wood": ["wood", 1.0], "bark": ["bark", 1.0], "thatch": ["thatch", 1.0], "rock": ["rock", 1.0], "iron": ["iron", 1.0], "rope": ["leather", 2.0], "cloth": ["wool", 2.0]}
	if name == "glow":
		m.emission_enabled = true
		m.emission = Color(1.0, 0.5, 0.16)
		m.emission_energy_multiplier = 3.0
	else:
		m.albedo_texture = _tex(maps[name][0] + "_a")
		m.normal_enabled = true
		m.normal_texture = _tex(maps[name][0] + "_n")
		m.uv1_scale = Vector3.ONE * maps[name][1]
		m.roughness = 0.9
	if name == "iron":
		m.metallic = 0.7
		m.roughness = 0.5
	if name == "rock":
		m.albedo_color = Color(1.5, 1.5, 1.5)
	_materials[name] = m
	return m


func _put(name: String, at: Vector3, yaw := 0.0, size := 1.0) -> MeshInstance3D:
	var n: MeshInstance3D = _props.find_child(name).duplicate()
	n.owner = null
	for i in n.mesh.get_surface_count():
		n.set_surface_override_material(i, _material(n.mesh.surface_get_material(i).resource_name))
	n.position = at
	n.rotation.y = yaw
	n.scale = Vector3.ONE * size
	add_child(n)
	return n


func _on_ground(angle: float, radius: float, sink := 0.0) -> Vector3:
	var x := radius * sin(angle)
	var z := radius * cos(angle)
	return Vector3(x, height(x, z) - sink, z)


func _flame(at: Vector3, size: float, seed: float) -> void:
	var f := MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = Vector2(0.62, 1.0)
	quad.center_offset = Vector3(0, 0.42, 0)
	f.mesh = quad
	f.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var m := ShaderMaterial.new()
	m.shader = load("res://shaders/flame.gdshader")
	m.set_shader_parameter("noise", _tex("splat"))
	m.set_shader_parameter("seed", seed)
	f.material_override = m
	f.position = at
	f.scale = Vector3.ONE * size
	add_child(f)


func _build() -> void:
	_put("fence", Vector3.ZERO).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	for i in TORCHES:
		var a := TAU * (i + 0.5) / TORCHES + 0.12
		var at := _on_ground(a, 13.3)
		_put("torch", at, a)
		_flame(at + Vector3(0, 1.95, 0), 0.85, i * 1.7)
		var l := OmniLight3D.new()
		l.position = at + Vector3(0, 2.35, 0) - Vector3(at.x, 0, at.z).normalized() * 0.3
		l.light_color = Color(1.0, 0.53, 0.20)
		l.omni_range = 9.5
		l.omni_attenuation = 1.3
		l.light_specular = 0.6
		add_child(l)
		_lights.append(l)
	var hall := atan2(-SUN.x, -SUN.z)
	_put("longhall", _on_ground(hall - 0.28, 40.0, 0.2), hall - 0.75 + PI)
	_put("longhall", _on_ground(hall + 0.62, 52.0, 0.3), hall + 1.25 + PI, 0.8)
	var sea := atan2(SUN.x, SUN.z)
	var ship := _put("longship", Vector3(sin(sea - 0.42), 0, cos(sea - 0.42)) * 43.0 + Vector3(0, -2.1, 0), sea + 0.55)
	ship.rotation.z = 0.06
	var ship2 := _put("longship", Vector3(sin(sea + 0.33), 0, cos(sea + 0.33)) * 74.0 + Vector3(0, -2.3, 0), sea + 1.9)
	ship2.rotation.z = -0.03
	var random := RandomNumberGenerator.new()
	random.seed = 1013
	for i in 5:
		var a := hall + (i - 2) * 0.62 + 0.2
		_put("runestone", _on_ground(a, 21.5 + (i % 2) * 2.0, 0.05), a + PI + random.randf_range(-0.2, 0.2), random.randf_range(0.9, 1.25))
	for i in 46:
		var a := random.randf() * TAU
		var r := random.randf_range(23.0, 75.0)
		var at := _on_ground(a, r, 0.3)
		if at.y > -3.5:
			var n := _put(["rock_a", "rock_b", "rock_c"][i % 3], at, random.randf() * TAU, random.randf_range(0.5, 2.4))
			n.rotation.x = random.randf_range(-0.25, 0.25)
	for i in 4:
		var a := TAU * i / 4 + 0.6
		_put("spear_rack", _on_ground(a, 20.5), a + PI)
		_put("barrel", _on_ground(a + 0.16, 20.8), 0.0)
		_put("barrel", _on_ground(a + 0.2, 21.4), 1.0)
	for i in 6:
		var a := TAU * i / 6 + 0.25
		var at := _on_ground(a, 19.6)
		_put("banner_pole", at, a)
		var b := MeshInstance3D.new()
		var plane := PlaneMesh.new()
		plane.orientation = PlaneMesh.FACE_Z
		plane.size = Vector2(1.15, 2.6)
		plane.subdivide_width = 6
		plane.subdivide_depth = 12
		b.mesh = plane
		var m := ShaderMaterial.new()
		m.shader = load("res://shaders/banner.gdshader")
		m.set_shader_parameter("color_a", Color(0.12, 0.2, 0.33) if i % 2 else Color(0.42, 0.09, 0.07))
		m.set_shader_parameter("color_b", Color(0.8, 0.72, 0.55))
		m.set_shader_parameter("weave", _tex("wool_a"))
		b.material_override = m
		b.transform = Transform3D(Basis(Vector3.UP, a), at) * Transform3D(Basis.IDENTITY, Vector3(0.68, 3.55, 0))
		add_child(b)


## Onlookers are frozen copies of the fighters, so they cost no animation.
func seat_crowd(poses: Array[Dictionary]) -> void:
	var random := RandomNumberGenerator.new()
	random.seed = 865
	for i in 14:
		var a := TAU * (i + random.randf_range(-0.28, 0.28)) / 14.0
		var source: Dictionary = poses[i % poses.size()]
		var group := Node3D.new()
		for part: Dictionary in source.parts:
			var n := MeshInstance3D.new()
			n.mesh = part.mesh
			n.transform = part.at
			n.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			for s: int in part.materials.size():
				n.set_surface_override_material(s, part.materials[s])
			group.add_child(n)
		group.position = _on_ground(a, random.randf_range(17.9, 19.0))
		group.rotation.y = a + PI + random.randf_range(-0.3, 0.3)
		group.scale = Vector3.ONE * random.randf_range(0.93, 1.03)
		add_child(group)
		_crowd.append(group)


func _cards(texture: String, shader_values: Dictionary, mesh: Mesh, spots: Array[Transform3D], tints: Array[Color], fade: float) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = spots.size()
	for i in spots.size():
		mm.set_instance_transform(i, spots[i])
		mm.set_instance_color(i, tints[i])
	var node := MultiMeshInstance3D.new()
	node.multimesh = mm
	var m := ShaderMaterial.new()
	m.shader = load("res://shaders/plant.gdshader")
	m.set_shader_parameter("tex", _tex(texture))
	for k: String in shader_values:
		m.set_shader_parameter(k, shader_values[k])
	node.material_override = m
	node.visibility_range_end = fade
	add_child(node)
	return node


func _plants() -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for k in 3:  # three crossed cards make a tree
		var b := Basis(Vector3.UP, PI * k / 3.0)
		var c := [Vector3(-0.42, 0, 0), Vector3(0.42, 0, 0), Vector3(0.42, 1, 0), Vector3(-0.42, 1, 0)]
		var uv := [Vector2(0, 1), Vector2(1, 1), Vector2(1, 0), Vector2(0, 0)]
		for i: int in [0, 1, 2, 0, 2, 3]:
			st.set_uv(uv[i])
			st.set_normal(b * Vector3(signf(c[i].x) * 0.7, 0.45, 0.55).normalized())
			st.add_vertex(b * c[i])
	var tree := st.commit()
	var random := RandomNumberGenerator.new()
	random.seed = 1066
	var spots: Array[Transform3D] = []
	var tints: Array[Color] = []
	for i in 1500:
		var a := random.randf() * TAU
		var r := 34.0 + pow(random.randf(), 0.75) * 190.0
		var at := _on_ground(a, r, 0.4)
		if at.y < 0.6 or at.y > 48.0 or _noise.get_noise_2d(at.x * 2.4 + 50.0, at.z * 2.4) < -0.10 + 7.0 / r:
			continue
		var h := random.randf_range(6.5, 13.5)
		spots.append(Transform3D(Basis(Vector3.UP, random.randf() * TAU).scaled(Vector3(h, h, h)), at))
		tints.append(Color.WHITE * random.randf_range(0.65, 1.2))
	_cards("pine", {"sway": 0.010, "up_light": 0.35, "tint": Color(0.62, 0.70, 0.72)}, tree, spots, tints, 0.0).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	st = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for k in 2:
		var b := Basis(Vector3.UP, PI * k / 2.0 + 0.3)
		var c := [Vector3(-0.5, 0, 0), Vector3(0.5, 0, 0), Vector3(0.5, 1, 0), Vector3(-0.5, 1, 0)]
		var uv := [Vector2(0, 1), Vector2(1, 1), Vector2(1, 0), Vector2(0, 0)]
		for i: int in [0, 1, 2, 0, 2, 3]:
			st.set_uv(uv[i])
			st.set_normal(Vector3.UP)
			st.add_vertex(b * c[i])
	var tuft := st.commit()
	for layer in 2:
		spots = []
		tints = []
		for i in 2600:
			var a := random.randf() * TAU
			var r := 11.5 + pow(random.randf(), 0.8) * 24.0
			var at := _on_ground(a, r, 0.04)
			if at.y < -0.8 or (r < 13.5 and random.randf() < 0.7):
				continue
			var h := random.randf_range(0.18, 0.5) * (0.6 if r < 14.0 else 1.0)
			spots.append(Transform3D(Basis(Vector3.UP, random.randf() * TAU).scaled(Vector3(h * 1.3, h, h * 1.3)), at))
			tints.append(Color(0.62, 0.66, 0.6).lerp(Color(0.78, 0.62, 0.42), random.randf()) * random.randf_range(0.5, 0.95))
		var g := _cards("tuft", {"sway": 0.14, "up_light": 1.0}, tuft, spots, tints, 42.0)
		g.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_grass.append(g)


func _particles(amount: int, life: float, texture: String, size: float, color: Color, add: bool) -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.amount = amount
	p.lifetime = life
	p.preprocess = life
	var quad := QuadMesh.new()
	quad.size = Vector2(size, size)
	var m := StandardMaterial3D.new()
	m.albedo_texture = _tex(texture)
	m.albedo_color = color
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	m.vertex_color_use_as_albedo = true
	if add:
		m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	quad.material = m
	p.mesh = quad
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(p)
	return p


func _weather() -> void:
	_embers = _particles(70, 5.0, "glow", 0.045, Color(1.0, 0.45, 0.12), true)
	_embers.emission_shape = CPUParticles3D.EMISSION_SHAPE_RING
	_embers.emission_ring_axis = Vector3.UP
	_embers.emission_ring_radius = 13.6
	_embers.emission_ring_inner_radius = 12.8
	_embers.emission_ring_height = 0.6
	_embers.position.y = 2.2
	_embers.direction = Vector3(0.5, 1, 0.2)
	_embers.spread = 35.0
	_embers.gravity = Vector3(0.25, 0.35, 0.1)
	_embers.initial_velocity_min = 0.3
	_embers.initial_velocity_max = 1.1
	_snow = _particles(260, 9.0, "glow", 0.05, Color(0.85, 0.9, 1.0, 0.75), false)
	_snow.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	_snow.emission_box_extents = Vector3(17, 0.5, 17)
	_snow.position.y = 9.0
	_snow.direction = Vector3(0.5, -1, 0.2)
	_snow.spread = 12.0
	_snow.gravity = Vector3.ZERO
	_snow.initial_velocity_min = 0.8
	_snow.initial_velocity_max = 1.4


func apply_quality() -> void:
	var q: int = Settings.values.quality
	var view := get_viewport()
	view.msaa_3d = [Viewport.MSAA_DISABLED, Viewport.MSAA_DISABLED, Viewport.MSAA_2X, Viewport.MSAA_4X][q]
	view.scaling_3d_scale = [0.6, 0.8, 1.0, 1.0][q]
	_sun.shadow_enabled = true
	RenderingServer.directional_shadow_atlas_set_size([1024, 1536, 2048, 4096][q], true)
	_sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL if q <= 1 else DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	_sun.directional_shadow_max_distance = [18.0, 22.0, 45.0, 60.0][q]
	_env.glow_enabled = q > 0
	_snow.visible = q > 0
	_grass[1].visible = q > 1
	for i in _lights.size():
		_lights[i].visible = q > 0 or i % 2 == 0
	for i in _crowd.size():
		_crowd[i].visible = q > 1 or (q == 1 and i % 2 == 0) or i % 4 == 0


## Called when the frame rate is too low: first glow and half the grass go, then torches, then sun shadows.
func lighten(step: int) -> void:
	match step:
		1:
			_env.glow_enabled = false
			_grass[1].visible = false
		2:
			for i in _lights.size():
				_lights[i].visible = i % 2 == 0
		3:
			_grass[0].visible = false
			RenderingServer.directional_shadow_atlas_set_size(1024, true)


## Flat-topped rocks to jump on.
func _platforms() -> void:
	for p: Array in ROCKS:
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		st.set_smooth_group(-1)
		var sides := 22
		var rings := [[1.12, -0.3], [1.10, 0.12], [1.02, 0.45], [1.05, 0.72], [0.99, 0.94], [0.93, 1.0], [0.0, 1.0]]
		var at := func(i: int, j: int) -> Vector3:
			var t := TAU * (i % sides) / sides
			var h: float = rings[j][1] * p[3]
			var rough := 1.0 + 0.20 * _noise.get_noise_3d(cos(t) * 90.0 + p[0] * 40.0, h * 60.0, sin(t) * 90.0) * (1.0 if j < 5 else 0.4)
			return Vector3(sin(t) * p[2] * rings[j][0] * rough, h, cos(t) * p[2] * rings[j][0] * rough)
		for j in rings.size() - 1:
			for i in sides:
				var c := [at.call(i, j), at.call(i + 1, j), at.call(i + 1, j + 1), at.call(i, j + 1)]
				for k: int in [0, 2, 1, 0, 3, 2]:
					var v: Vector3 = c[k]
					var u := float(i + (1 if k in [1, 2] else 0)) / sides
					st.set_uv(Vector2(u * 5.0, v.y * 0.7) if j < 5 else Vector2(v.x, v.z) * 0.5)
					st.set_color(Color(0.50, 0.50, 0.47).lerp(Color(0.60, 0.62, 0.56), clampf(v.y, 0.0, 1.0)) * (0.55 + 0.45 * clampf(v.y * 1.5, 0.0, 1.0)))
					st.add_vertex(v)
		st.generate_normals()
		st.generate_tangents()
		var n := MeshInstance3D.new()
		n.mesh = st.commit()
		n.material_override = _material("rock")
		n.position = Vector3(p[0], 0, p[1])
		add_child(n)


func _process(dt: float) -> void:
	_time += dt
	for i in _lights.size():
		_lights[i].light_energy = 2.4 + 0.5 * sin(_time * 9.0 + i * 2.1) * sin(_time * 5.3 + i) + 0.3 * sin(_time * 17.0 + i * 0.7)
