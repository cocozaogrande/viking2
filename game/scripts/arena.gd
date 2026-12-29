class_name Arena
extends Node3D
## The hazelled field and the land around it, in one of the looks of ArenaThemes. Everything that can block the camera stays outside its reach.

const TORCHES := 6
const LAND_SPAN := 880.0
const SECTORS := 8
## Everything beyond this distance is one painted backdrop, see scenes/bake.gd.
var near := 60.0
var sun := Vector3.UP
var kind := ""
var theme := {}

var _noise := FastNoiseLite.new()
var _sun := DirectionalLight3D.new()
var _env := Environment.new()
var _lights: Array[OmniLight3D] = []
var _grass: Array[Array] = [[], []]
var _land := PackedByteArray()
var _crowd: Array[Node3D] = []
var _stones: Array[MultiMeshInstance3D] = []
var _live: Array[Node3D] = []  # moving extras, kept out of the baked pictures
var _placed: Array[MeshInstance3D] = []
var _afloat: Array[MeshInstance3D] = []
var _prints: MultiMesh
var _print_next := 0
var _shown_quality := -1
var _props: Node3D
var _time := 0.0
var _banks: Array[MeshInstance3D] = []
var _materials := {}

## Set by the bake tool: "far" builds the whole land for the backdrop, "ground" lights the field for its texture.
static var stage := ""


## x, z, radius, height. Must match kPlatforms in the simulation.
const ROCKS := [[7.0, 3.6, 1.7, 1.4], [-7.0, -3.6, 1.7, 1.4], [-6.6, 4.4, 1.4, 2.3], [6.6, -4.4, 1.4, 2.3]]


func _ready() -> void:
	kind = ArenaThemes.current()
	theme = ArenaThemes.ALL[kind]
	near = theme.near
	sun = theme.sun
	FighterMaterials.shadow(sun, theme.shade, theme.shade_alpha)
	_land = FileAccess.get_file_as_bytes("res://assets/landscape.bin")
	_noise.seed = 793
	_noise.frequency = 0.012
	_noise.fractal_octaves = 4
	_props = load("res://assets/props.glb").instantiate()
	_sky()
	_ground()
	if theme.water:
		_water()
	_build()
	_platforms()
	_plants()
	_pebbles()
	_mist()
	_weather()
	_props.free()
	if stage == "":
		_merge_props()
	apply_quality()
	Settings.changed.connect(func() -> void:
		if Settings.values.quality != _shown_quality:
			apply_quality())


func _tex(name: String) -> Texture2D:
	return load("res://assets/tex/%s.png" % name)


func height(x: float, z: float) -> float:
	if x * x + z * z < 17.0 * 17.0:
		return 0.0
	if stage == "far" and kind == "shore" and x * x + z * z < near * near:
		return -8.0  # or the backdrop would show this shore again behind the real one
	if kind != "fjord":
		return ArenaThemes.height(kind, _noise, x, z)
	# Bilinear lookup in the carved land, see tools/assets/build_landscape.py.
	var u := clampf((x / LAND_SPAN + 0.5) * 511.0, 0.0, 510.99)
	var v := clampf((z / LAND_SPAN + 0.5) * 511.0, 0.0, 510.99)
	var i := int(u)
	var at := (int(v) * 512 + i) * 2
	var fx := u - i
	var a := lerpf(_land.decode_u16(at), _land.decode_u16(at + 2), fx)
	var b := lerpf(_land.decode_u16(at + 1024), _land.decode_u16(at + 1026), fx)
	return lerpf(a, b, v - int(v)) * (240.0 / 65535.0) - 8.0


func _sky() -> void:
	var m := ShaderMaterial.new()
	m.shader = load("res://shaders/sky.gdshader")
	m.set_shader_parameter("noise", _tex("splat"))
	m.set_shader_parameter("sun_dir", sun)
	m.set_shader_parameter("gain", theme.get("gain", 2.0))
	for k: String in theme.sky:
		m.set_shader_parameter(k, theme.sky[k])
	if stage == "":
		m.set_shader_parameter("painted", true)
		m.set_shader_parameter("west", _tex(kind + "_backdrop_0"))
		m.set_shader_parameter("east", _tex(kind + "_backdrop_1"))
	var sky := Sky.new()
	sky.sky_material = m
	sky.radiance_size = Sky.RADIANCE_SIZE_128
	_env.background_mode = Environment.BG_SKY
	_env.sky = sky
	_env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	_env.ambient_light_energy = theme.ambient
	_env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	_env.tonemap_mode = Environment.TONE_MAPPER_ACES
	_env.tonemap_exposure = 1.15
	_env.tonemap_white = 5.0
	_env.fog_enabled = true
	_env.fog_light_color = theme.fog
	_env.fog_sun_scatter = 0.12
	_env.fog_density = theme.fog_density
	_env.fog_aerial_perspective = 0.35
	_env.fog_sky_affect = 0.0
	_env.glow_enabled = true
	_env.glow_intensity = 0.5
	_env.glow_bloom = 0.04
	_env.glow_hdr_threshold = 1.05
	var we := WorldEnvironment.new()
	we.environment = _env
	add_child(we)
	add_child(_sun)
	_sun.look_at_from_position(sun * 10.0, Vector3.ZERO)
	_sun.light_color = theme.sun_color
	_sun.light_energy = theme.sun_energy
	_sun.shadow_opacity = 0.88
	_sun.shadow_blur = 1.6
	_sun.shadow_bias = 0.03
	_sun.shadow_normal_bias = 1.2
	# A cool light from the shaded side keeps silhouettes readable.
	var rim := DirectionalLight3D.new()
	add_child(rim)
	rim.look_at_from_position(Vector3(-0.6, 0.7, 0.8) * 10.0, Vector3.ZERO)
	rim.light_color = theme.rim
	rim.light_energy = theme.get("rim_energy", 0.55)
	rim.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY


func _ground() -> void:
	var radii: Array[float] = []
	var r := 0.0
	while r < (near + 3.0 if stage == "" else 432.0):
		radii.append(r)
		r += 1.8 if r < 26.0 else r * 0.031
	var m := ShaderMaterial.new()
	if stage == "":
		m.shader = load("res://shaders/field.gdshader")
		for t: String in ["field_near", "field_wide"]:
			m.set_shader_parameter(t, _tex(kind + "_" + t))
		m.set_shader_parameter("mud_a", _tex("mud_a"))
		m.set_shader_parameter("splat", _tex("splat"))
		m.set_shader_parameter("tone", theme.field)
		m.set_shader_parameter("wisps", theme.wisps)
		_ring([0.0, 8.0, 16.2], 0, 48, 48, m)
		for k in SECTORS:
			_ring(radii.slice(9), k * 96 / SECTORS, 96 / SECTORS, 96, m)
		return
	m.shader = load("res://shaders/%s.gdshader" % ("land" if theme.look else "terrain"))
	m.set_shader_parameter("look", theme.look)
	for t: String in ["mud_a", "mud_n", "grass_a", "rock_a", "rock_n", "splat"] + (["litter"] if theme.look else ["grass_n", "land_n"]):
		m.set_shader_parameter(t, _tex(t))
	# The inner disc is one piece, the rest is split so that what is behind the camera costs nothing.
	_ring(radii.slice(0, 16), 0, 96, 96, m)
	var sides := 256
	for k in SECTORS:
		_ring(radii.slice(15), k * sides / SECTORS, sides / SECTORS, sides, m)


func _ring(radii: Array, first: int, count: int, sides: int, m: Material) -> void:
	var pos := PackedVector3Array()
	var nrm := PackedVector3Array()
	var idx := PackedInt32Array()
	for a: float in radii:
		for i in count + 1:
			var t := TAU * (first + i) / sides
			pos.append(Vector3(a * sin(t), height(a * sin(t), a * cos(t)), a * cos(t)))
			if theme.look and stage != "" and a > 17.0:
				var e := maxf(0.4, a * 0.012)
				var p := pos[-1]
				nrm.append(Vector3(height(p.x - e, p.z) - height(p.x + e, p.z), 2.0 * e, height(p.x, p.z - e) - height(p.x, p.z + e)).normalized())
			else:
				nrm.append(Vector3.UP)  # the fjord's shader reads the real one from the baked map
	var row := count + 1
	for i in radii.size() - 1:
		for j in count:
			var p := i * row + j
			idx.append_array([p, p + 1, p + row, p + 1, p + row + 1, p + row])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = pos
	arrays[Mesh.ARRAY_NORMAL] = nrm
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.material_override = m
	add_child(node)


func _water() -> void:
	var node := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(900, 900)
	node.mesh = plane
	node.position = Vector3(sun.x, 0, sun.z) * 420.0 + Vector3(0, -1.7, 0)
	if stage == "":
		var disc := CylinderMesh.new()
		disc.top_radius = near + 2.0
		disc.bottom_radius = near + 2.0
		disc.height = 0.01
		disc.radial_segments = 48
		disc.cap_bottom = false
		node.mesh = disc
		node.position = Vector3(0, -1.7, 0)
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var m := ShaderMaterial.new()
	m.shader = load("res://shaders/water.gdshader")
	m.set_shader_parameter("waves", _tex("water_n"))
	m.set_shader_parameter("splat", _tex("splat"))
	m.set_shader_parameter("rough_sea", 1.0 if kind == "shore" else 0.0)
	node.material_override = m
	add_child(node)


func _material(name: String) -> Material:
	if _materials.has(name):
		return _materials[name]
	if name == "rock":
		var stone := ShaderMaterial.new()
		stone.shader = load("res://shaders/rock.gdshader")
		stone.set_shader_parameter("rock_a", _tex("stone_a"))
		stone.set_shader_parameter("rock_n", _tex("stone_n"))
		stone.set_shader_parameter("splat", _tex("splat"))
		stone.set_shader_parameter("cap", theme.cap)
		stone.set_shader_parameter("cap_low", theme.cap_low)
		stone.set_shader_parameter("bright", theme.stone)
		stone.set_shader_parameter("foot", theme.foot)
		_materials[name] = stone
		return stone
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
	n.visible = stage != "" or Vector2(at.x, at.z).length() < near
	add_child(n)
	_placed.append(n)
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
	var hall := atan2(-sun.x, -sun.z)
	var sea := atan2(sun.x, sun.z)
	match kind:
		"fjord":
			_put("longhall", _on_ground(hall - 0.28, 40.0, 0.2), hall - 0.75 + PI)
			_put("longhall", _on_ground(hall + 0.62, 52.0, 0.3), hall + 1.25 + PI, 0.8)
			var ship := _put("longship", Vector3(sin(sea - 0.42), 0, cos(sea - 0.42)) * 43.0 + Vector3(0, -2.1, 0), sea + 0.55)
			ship.rotation.z = 0.06
			var ship2 := _put("longship", Vector3(sin(sea + 0.33), 0, cos(sea + 0.33)) * 74.0 + Vector3(0, -2.3, 0), sea + 1.9)
			ship2.rotation.z = -0.03
		"shore":
			# One under sail in front of the cliffs, where the first camera looks, and others toward the open sea.
			_sail(_put("longship", Vector3(sin(hall + 0.45), 0, cos(hall + 0.45)) * 49.0 + Vector3(0, -2.4, 0), hall + 2.1, 1.35))
			_sail(_put("longship", Vector3(sin(sea - 0.35), 0, cos(sea - 0.35)) * 52.0 + Vector3(0, -2.3, 0), sea + 0.9, 1.15))
			_sail(_put("longship", Vector3(sin(sea + 0.55), 0, cos(sea + 0.55)) * 96.0 + Vector3(0, -2.3, 0), sea + 1.9, 1.2))
	var random := RandomNumberGenerator.new()
	random.seed = 1013
	for i in 5:
		var a := hall + (i - 2) * 0.62 + 0.2
		_put("runestone", _on_ground(a, 21.5 + (i % 2) * 2.0, 0.05), a + PI + random.randf_range(-0.2, 0.2), random.randf_range(0.9, 1.25))
	for i in 46:
		var a := random.randf() * TAU
		var r := random.randf_range(23.0, 75.0 if kind != "shore" else 38.0)
		var at := _on_ground(a, r, 0.3)
		if at.y > (-3.5 if kind != "shore" else -5.0):
			var n := _put(["rock_a", "rock_b", "rock_c"][i % 3], at, random.randf() * TAU, random.randf_range(0.5, 2.4) * (1.0 if kind != "shore" else 1.5))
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


## Onlookers are frozen copies of the fighters, so they cost no animation. Whole groups of them are one mesh:
## the browser's price is per draw, not per triangle.
func seat_crowd(poses: Array[Dictionary]) -> void:
	var random := RandomNumberGenerator.new()
	random.seed = 865
	var parts: Array[Array] = [[], []]
	for i in 14:
		var a := TAU * (i + random.randf_range(-0.28, 0.28)) / 14.0
		var source: Dictionary = poses[i % poses.size()]
		var stand := Transform3D(Basis(Vector3.UP, a + PI + random.randf_range(-0.3, 0.3)).scaled(Vector3.ONE * random.randf_range(0.93, 1.03)), _on_ground(a, random.randf_range(17.9, 19.0)))
		for part: Dictionary in source.parts:
			for s: int in part.materials.size():
				parts[i % 2].append([part.mesh, s, stand * (part.at as Transform3D), part.materials[s]])
	for half in 2:
		var group := Node3D.new()
		add_child(group)
		_merge(parts[half], group)
		_crowd.append(group)


## Joins still meshes by material and direction. Each part is [mesh, surface, place, material].
func _merge(parts: Array, to: Node3D) -> void:
	var tools := {}
	for p: Array in parts:
		var at: Vector3 = p[2].origin
		var mat: Material = p[3]
		var key := [mat, int((atan2(at.x, at.z) / TAU + 0.5) * 4.0) % 4]
		if not tools.has(key):
			tools[key] = SurfaceTool.new()
		tools[key].append_from(p[0], p[1], p[2])
	for key: Array in tools:
		var n := MeshInstance3D.new()
		n.mesh = tools[key].commit()
		n.material_override = key[0]
		n.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		to.add_child(n)


func _merge_props() -> void:
	var parts := []
	for n in _placed:
		if n in _afloat:
			continue
		if n.visible:
			for s in n.mesh.get_surface_count():
				parts.append([n.mesh, s, n.transform, n.get_surface_override_material(s)])
		n.queue_free()
		remove_child(n)
	_placed.clear()
	_merge(parts, self)


## A bellied, weathered sail under the yard.
func _sail(ship: MeshInstance3D) -> void:
	_afloat.append(ship)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	const N := 10
	for j in N + 1:
		for i in N + 1:
			var u := i / float(N)
			var v := j / float(N)
			var ragged := 0.35 * sin(i * 2.7) * v * v
			st.set_uv(Vector2(u * 3.0, v * 3.0))
			st.set_color(Color.WHITE * ((0.13 if i % 4 < 2 else 0.20) * (0.8 + 0.4 * sin(v * PI))))
			st.add_vertex(Vector3((u - 0.5) * 7.3 * (1.0 - 0.06 * v), 7.55 - 5.4 * v - ragged, 0.45 + 1.7 * sin(PI * minf(1.0, v * 0.85)) * (0.55 + 0.45 * sin(PI * u))))
	for j in N:
		for i in N:
			var p := j * (N + 1) + i
			for k: int in [p, p + 1, p + N + 1, p + 1, p + N + 2, p + N + 1]:
				st.add_index(k)
	st.generate_normals()
	var n := MeshInstance3D.new()
	n.mesh = st.commit()
	var m := StandardMaterial3D.new()
	m.albedo_texture = _tex("wool_a")
	m.vertex_color_use_as_albedo = true
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.roughness = 1.0
	n.mesh.surface_set_material(0, m)
	ship.add_child(n)


func _foliage(texture: String, values: Dictionary) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load("res://shaders/plant.gdshader")
	m.set_shader_parameter("tex", _tex(texture))
	for k: String in values:
		m.set_shader_parameter(k, values[k])
	return m


## Instances are grouped by direction, so that the groups out of view are skipped.
func _scatter(mesh: Mesh, spots: Array[Transform3D], tints: Array[Color], fade := 0.0) -> Array[MultiMeshInstance3D]:
	var groups: Array[Array] = []
	groups.resize(SECTORS)
	for i in spots.size():
		var at := spots[i].origin
		groups[int((atan2(at.x, at.z) / TAU + 0.5) * SECTORS) % SECTORS].append(i)
	var out: Array[MultiMeshInstance3D] = []
	for g in groups:
		if g.is_empty():
			continue
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.mesh = mesh
		mm.instance_count = g.size()
		for k in g.size():
			mm.set_instance_transform(k, spots[g[k]])
			mm.set_instance_color(k, tints[g[k]])
		var node := MultiMeshInstance3D.new()
		node.multimesh = mm
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.visibility_range_end = fade
		add_child(node)
		out.append(node)
	return out


func _crossed(cards: int, width: float) -> SurfaceTool:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for k in cards:
		var b := Basis(Vector3.UP, PI * k / cards + 0.3)
		var c := [Vector3(-width, 0, 0), Vector3(width, 0, 0), Vector3(width, 1, 0), Vector3(-width, 1, 0)]
		var uv := [Vector2(0, 1), Vector2(1, 1), Vector2(1, 0), Vector2(0, 0)]
		for i: int in [0, 1, 2, 0, 2, 3]:
			st.set_uv(uv[i])
			st.set_color(Color.WHITE)
			st.set_normal((b * Vector3(signf(c[i].x) * 0.8, 0, 0.35) + Vector3(0, 0.55, 0)).normalized())
			st.add_vertex(b * c[i])
	return st


## A spruce of real boughs, one unit tall: whorls of bent cards around a trunk.
func _spruce(random: RandomNumberGenerator) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	const TIERS := 19
	for tier in TIERS:
		var t := pow((tier + 0.5) / TIERS, 0.92)
		var y := 0.07 + 0.90 * t
		var reach := 0.215 * pow(1.0 - t, 0.80) + 0.020
		var boughs := 6 if tier < 11 else 4
		for k in boughs:
			var a := TAU * (k + 0.5 * (tier % 2) + random.randf_range(-0.16, 0.16)) / boughs
			var b := Basis(Vector3.UP, a)
			var l := reach * random.randf_range(0.8, 1.2)
			var w := l * 0.46 + 0.014
			var sag := lerpf(0.55, -0.10, t) * random.randf_range(0.7, 1.3)
			var spine := [Vector3(0, y, 0), Vector3(0, y - l * sag * 0.35, l * 0.55), Vector3(0, y - l * sag * 1.05, l)]
			for s in 2:
				var p: Vector3 = spine[s]
				var q: Vector3 = spine[s + 1]
				for half: float in [-1.0]:
					p.x = w
					q.x = w
					var e0 := p + Vector3(half * w * 2.0, -w * 0.5, 0)
					var e1 := q + Vector3(half * w * 2.0, -w * 0.5, 0)
					var u0 := s * 0.55
					var u1 := 0.55 + s * 0.45
					var quad := [[p, u0, 1.0], [q, u1, 1.0], [e1, u1, 0.0], [e0, u0, 0.0]]
					for i: int in [0, 1, 2, 0, 2, 3]:
						var v: Vector3 = quad[i][0]
						st.set_uv(Vector2(quad[i][1], quad[i][2]))
						var out := clampf(v.z / reach, 0.0, 1.0)
						st.set_color(Color.WHITE * (0.32 + 0.68 * out) * (0.75 + 0.25 * t))
						st.set_normal((b * Vector3(half * 0.35, 0.65, 0.35 + 0.5 * out)).normalized())
						st.add_vertex(b * v)
	var mesh := st.commit()
	mesh.surface_set_material(0, _foliage("bough", {"sway": 0.012, "tint": Color(0.86, 0.90, 0.84)}))
	var trunk := CylinderMesh.new()
	trunk.height = 0.97
	trunk.bottom_radius = 0.017
	trunk.top_radius = 0.001
	trunk.radial_segments = 6
	trunk.rings = 1
	var wood := SurfaceTool.new()
	wood.append_from(trunk, 0, Transform3D(Basis.IDENTITY, Vector3(0, 0.47, 0)))
	wood.commit(mesh)
	mesh.surface_set_material(1, _material("bark"))
	return mesh


func _plants() -> void:
	var random := RandomNumberGenerator.new()
	random.seed = 1066
	if kind == "fjord":
		var kinds: Array[ArrayMesh] = [_spruce(random), _spruce(random)]
		var stands: Array[Array] = [[], []]
		var stand_tints: Array[Array] = [[], []]
		for i in 6600:
			var a := random.randf() * TAU
			var r := 31.0 + pow(random.randf(), 0.8) * 270.0
			var at := _on_ground(a, r, 0.25)
			var steep := absf(height(at.x + 2.0, at.z) - height(at.x - 2.0, at.z)) + absf(height(at.x, at.z + 2.0) - height(at.x, at.z - 2.0))
			# Trees keep to groves near the field, close up into forest on the slopes and stop at the tree line.
			var grove := _noise.get_noise_2d(at.x * 2.0 + 50.0, at.z * 2.0)
			if at.y < 0.5 or at.y > 62.0 + 26.0 * grove or steep > 5.2 or grove < lerpf(0.16, -0.32, smoothstep(34.0, 95.0, r)):
				continue
			var h := random.randf_range(8.0, 16.5) * lerpf(1.0, 0.62, smoothstep(30.0, 80.0, at.y))
			var stand := Transform3D(Basis(Vector3.UP, random.randf() * TAU).scaled(Vector3(h, h, h) * Vector3(random.randf_range(0.9, 1.25), 1, random.randf_range(0.9, 1.25))), at)
			var tint := Color(1.0, 1.0, 1.0).lerp(Color(1.15, 1.0, 0.72), random.randf()) * random.randf_range(0.65, 1.15)
			if r >= near and stage == "":
				continue
			if r < near or stage == "far":
				stands[i % 2].append(stand)
				stand_tints[i % 2].append(tint)
		for k in 2:
			var spots: Array[Transform3D] = []
			var tints: Array[Color] = []
			spots.assign(stands[k])
			tints.assign(stand_tints[k])
			_scatter(kinds[k], spots, tints)
	elif kind == "forest":
		_wood(random)

	var tuft := _crossed(2, 1.0).commit()
	tuft.surface_set_material(0, _foliage("tuft", {"sway": 0.20, "gust": 0.30, "root": 0.40}))
	for layer in 2:
		var spots: Array[Transform3D] = []
		var tints: Array[Color] = []
		for i in 5200:
			var a := random.randf() * TAU
			var r := 12.2 + pow(random.randf(), 1.35) * 27.0
			var at := _on_ground(a, r, 0.03)
			var patch := _noise.get_noise_2d(at.x * 9.0, at.z * 9.0 + 300.0)
			if random.randf() > theme.grass or at.y < -0.7 or patch < -0.12 or (r < 14.5 and random.randf() < 0.55):
				continue
			var h := random.randf_range(0.20, 0.42) * (0.55 if r < 14.5 else 1.0) * (1.0 + patch)
			spots.append(Transform3D(Basis(Vector3.UP, random.randf() * TAU).scaled(Vector3(h * 1.5, h, h * 1.5)), at))
			tints.append((theme.grass_a as Color).lerp(theme.grass_b, clampf(random.randf() * 0.7 + patch, 0.0, 1.0)) * random.randf_range(0.6, 1.05))
		_grass[layer] = _scatter(tuft, spots, tints, 46.0)


## Tall trunks with autumn crowns, closer together the farther out, and brush between them.
func _wood(random: RandomNumberGenerator) -> void:
	var kinds: Array[ArrayMesh] = [_beech(random), _beech(random), _beech(random)]
	var spots: Array[Array] = [[], [], []]
	var tints: Array[Array] = [[], [], []]
	for i in 1500:
		var a := random.randf() * TAU
		var r := 23.5 + pow(random.randf(), 0.75) * 135.0
		var at := _on_ground(a, r, 0.15)
		var h := random.randf_range(15.0, 24.0)
		if stage == "" and r >= near:
			continue
		var free := true
		for s in spots:
			for t: Transform3D in s:
				if t.origin.distance_squared_to(at) < (14.0 if r < 60.0 else 7.0):
					free = false
		if not free:
			continue
		spots[i % 3].append(Transform3D(Basis(Vector3.UP, random.randf() * TAU).scaled(Vector3(h, h, h)), at))
		tints[i % 3].append(Color.WHITE * random.randf_range(0.75, 1.1))
	for k in 3:
		var at: Array[Transform3D] = []
		var tint: Array[Color] = []
		at.assign(spots[k])
		tint.assign(tints[k])
		_scatter(kinds[k], at, tint)
	var bush := _crossed(3, 0.62).commit()
	bush.surface_set_material(0, _foliage("bush", {"sway": 0.05, "root": 0.45}))
	var at: Array[Transform3D] = []
	var tint: Array[Color] = []
	for i in 520:
		var r := 21.5 + pow(random.randf(), 0.8) * 100.0
		var p := _on_ground(random.randf() * TAU, r, 0.25)
		var h := random.randf_range(0.9, 2.3)
		if stage == "" and r >= near:
			continue
		at.append(Transform3D(Basis(Vector3.UP, random.randf() * TAU).scaled(Vector3(h * 1.3, h, h * 1.3)), p))
		tint.append(Color(0.85, 0.95, 0.7).lerp(Color(1.5, 0.95, 0.45), random.randf() * 0.8) * random.randf_range(0.6, 1.0))
	_scatter(bush, at, tint)


## One unit tall: a slightly crooked trunk with a root flare, boughs and clumps of leaves.
func _beech(random: RandomNumberGenerator) -> ArrayMesh:
	var lean := Vector3(random.randf_range(-0.02, 0.02), 0, random.randf_range(-0.02, 0.02))
	var line := func(t: float) -> Vector3: return Vector3(0, t, 0) + lean * sin(t * 5.0)
	var wood := SurfaceTool.new()
	wood.begin(Mesh.PRIMITIVE_TRIANGLES)
	var limbs := [[line, 0.021, 0.004, 0.95, 9, 7]]
	for k in 5:
		var from: Vector3 = line.call(0.42 + 0.10 * k)
		var way := Vector3(0, 0.55, 0) + Basis(Vector3.UP, k * 2.4 + random.randf()) * Vector3(1, 0, 0)
		limbs.append([func(t: float) -> Vector3: return from + way * t * 0.13, 0.008, 0.002, 1.0, 5, 2])
	var base := 0
	for limb: Array in limbs:
		var sides: int = limb[4]
		var steps: int = limb[5]
		for j in steps + 1:
			var t := pow(j / float(steps), 1.7 if steps > 3 else 1.0) * float(limb[3])
			var c: Vector3 = limb[0].call(t)
			var w := lerpf(limb[1], limb[2], t) * (1.0 + (0.9 * exp(-t * 45.0) if steps > 3 else 0.0))
			for i in sides + 1:
				var a := TAU * i / sides
				var out := Vector3(sin(a), 0, cos(a))
				var flare := 1.0 + (0.35 * sin(a * 3.0) * exp(-t * 40.0) if steps > 3 else 0.0)
				wood.set_normal(out)
				wood.set_uv(Vector2(i / float(sides) * 2.0, t * 9.0))
				# Moss climbs the foot of the trunk.
				wood.set_color(Color(0.62, 0.50, 0.40).lerp(Color(0.45, 0.62, 0.22), exp(-t * 14.0) * (0.55 + 0.45 * sin(a + 1.0))) * 1.25)
				wood.add_vertex(c + out * w * flare)
		for j in steps:
			for i in sides:
				var p := base + j * (sides + 1) + i
				for q: int in [p, p + sides + 1, p + 1, p + 1, p + sides + 1, p + sides + 2]:
					wood.add_index(q)
		base += (steps + 1) * (sides + 1)
	wood.generate_tangents()
	var mesh := wood.commit()
	mesh.surface_set_material(0, _material("bark"))
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for k in 30:
		var t := random.randf()
		var y := lerpf(0.46, 0.98, t)
		var reach := 0.24 * sqrt(sin(PI * clampf(t * 0.85 + 0.12, 0.0, 1.0))) * random.randf_range(0.35, 1.0)
		var way := Basis(Vector3.UP, random.randf() * TAU) * Vector3(1, 0, 0)
		var b := Basis.from_euler(Vector3(random.randf_range(-1.2, 1.2), random.randf() * TAU, random.randf() * TAU)) * random.randf_range(0.085, 0.14)
		for i: int in [0, 1, 2, 0, 2, 3]:
			var c := Vector2([-1, 1, 1, -1][i], [-1, -1, 1, 1][i])
			st.set_uv(c * 0.5 + Vector2(0.5, 0.5))
			st.set_color(Color.WHITE * (0.55 + 0.6 * t) * random.randf_range(0.97, 1.0))
			st.set_normal((way * 0.6 + Vector3.UP * 0.8).normalized())
			st.add_vertex(Vector3(0, y, 0) + way * reach + b * Vector3(c.x, c.y, 0))
	st.commit(mesh)
	mesh.surface_set_material(1, _foliage("leaves", {"sway": 0.010, "tint": Color(1.0, 0.93, 0.62)}))
	return mesh


## Small stones trodden out of the ring and lying around the big rocks.
func _pebbles() -> void:
	var ball := SphereMesh.new()
	ball.radial_segments = 7
	ball.rings = 3
	ball.radius = 0.5
	ball.height = 0.62
	var arrays := ball.get_mesh_arrays()
	var pos: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var col := PackedColorArray()
	for i in pos.size():
		pos[i] *= 1.0 + 0.5 * _noise.get_noise_3dv(pos[i] * 160.0)
		col.append(Color(0.9, 0.9, 0.9))
	arrays[Mesh.ARRAY_VERTEX] = pos
	arrays[Mesh.ARRAY_COLOR] = col
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, _material("rock"))
	var random := RandomNumberGenerator.new()
	random.seed = 866
	var spots: Array[Transform3D] = []
	var tints: Array[Color] = []
	for i in roundi(260 * theme.stones):
		var at: Vector3
		if i < 150:
			at = _on_ground(random.randf() * TAU, random.randf_range(10.5, 19.0), 0.01)
		else:
			var rock: Array = ROCKS[i % 4]
			var a := random.randf() * TAU
			var r: float = rock[2] * 1.08 + absf(random.randfn(0.0, 0.35))
			at = Vector3(rock[0] + sin(a) * r, -0.01, rock[1] + cos(a) * r)
		var size := 0.05 + 0.20 * pow(random.randf(), 3.0)
		spots.append(Transform3D(Basis.from_euler(Vector3(random.randf() * 0.6, random.randf() * TAU, 0)).scaled(Vector3(size * 1.3, size, size)), at))
		tints.append(Color.WHITE * random.randf_range(0.6, 1.0))
	_stones = _scatter(mesh, spots, tints, 40.0)


## Low banks of haze between the field and the slopes. They split the distance into planes.
func _mist() -> void:
	if stage != "far":
		return
	var quad := QuadMesh.new()
	quad.size = Vector2(1, 1)
	var m := StandardMaterial3D.new()
	m.albedo_texture = _tex("smoke")
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.billboard_mode = BaseMaterial3D.BILLBOARD_FIXED_Y
	m.billboard_keep_scale = true
	m.disable_fog = true
	for i in 18:
		var a := TAU * i / 18.0
		var r := 62.0 + 46.0 * (i % 3)
		var warm := clampf(sin(a) * sun.x + cos(a) * sun.z, 0.0, 1.0)
		var n := MeshInstance3D.new()
		n.mesh = quad
		var mine := m.duplicate() as StandardMaterial3D
		mine.albedo_color = (theme.mist as Color).lerp(Color(0.95, 0.62, 0.42, 0.10), warm * warm if kind == "fjord" else 0.0)
		n.material_override = mine
		n.scale = Vector3(52.0 + 30.0 * (i % 3), 11.0 + 5.0 * (i % 3), 1)
		n.position = _on_ground(a, r) + Vector3(0, 2.5, 0)
		n.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(n)
		_banks.append(n)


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
	match kind:
		"snow":
			_drift(1500, "glow", Color(1.0, 1.0, 1.0, 1.0), {"disc": true, "size": 0.060, "box": Vector3(22, 8, 22), "wind": Vector3(1.3, -1.25, 0.6), "flutter": 0.45})
			# A few big soft ones close to the eye.
			_drift(260, "glow", Color(1.0, 1.0, 1.0, 0.9), {"disc": true, "size": 0.075, "wind": Vector3(1.9, -1.5, 0.9), "flutter": 0.6, "box": Vector3(14, 7, 14)})
			_footprints()
		"forest":
			_drift(110, "leaf", Color.WHITE, {"size": 0.13, "wind": Vector3(0.55, -0.75, 0.25), "flutter": 0.7, "tumble": true})
			_drift(120, "glow", Color(1.0, 0.86, 0.50, 0.65), {"size": 0.030, "wind": Vector3(0.10, 0.05, 0.06), "flutter": 0.9})  # motes in the light
			_beams()
		"shore":
			_drift(420, "glow", Color(0.82, 0.86, 0.90, 0.30), {"size": 0.022, "wind": Vector3(3.2, -7.5, 1.5), "flutter": 0.05, "stretch": Vector3(0.55, 7.0, 1.0)})
			_birds()
		_:
			_drift(260, "glow", Color(0.85, 0.9, 1.0, 0.75), {"disc": true, "size": 0.022, "wind": Vector3(0.5, -1.0, 0.2)})
	if kind != "fjord":
		return
	var embers := _particles(70, 5.0, "glow", 0.045, Color(1.0, 0.45, 0.12), true)
	embers.emission_shape = CPUParticles3D.EMISSION_SHAPE_RING
	embers.emission_ring_axis = Vector3.UP
	embers.emission_ring_radius = 13.6
	embers.emission_ring_inner_radius = 12.8
	embers.emission_ring_height = 0.6
	embers.position.y = 2.2
	embers.direction = Vector3(0.5, 1, 0.2)
	embers.spread = 35.0
	embers.gravity = Vector3(0.25, 0.35, 0.1)
	embers.initial_velocity_min = 0.3
	embers.initial_velocity_max = 1.1
	_live.append(embers)


## A cloud of flakes that costs the processor nothing, see flakes.gdshader. One draw.
func _drift(amount: int, texture: String, color: Color, values: Dictionary) -> void:
	var m := ShaderMaterial.new()
	m.shader = load("res://shaders/flakes.gdshader")
	m.set_shader_parameter("tex", _tex(texture))
	for k: String in values:
		m.set_shader_parameter(k, values[k])
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	var random := RandomNumberGenerator.new()
	random.seed = amount
	_swarm(quad, m, amount, func(_i: int) -> Transform3D: return Transform3D(Basis.IDENTITY, Vector3(random.randf(), random.randf(), random.randf())),
		func(_i: int) -> Color: return color * Color(1, random.randf_range(0.75, 1.0) if texture == "leaf" else 1.0, 1, random.randf_range(0.5, 1.0) if texture != "leaf" else 1.0))


func _swarm(mesh: Mesh, m: Material, amount: int, place: Callable, tint: Callable) -> MultiMesh:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = amount
	for i in amount:
		mm.set_instance_transform(i, place.call(i))
		mm.set_instance_color(i, tint.call(i))
	var node := MultiMeshInstance3D.new()
	node.multimesh = mm
	node.material_override = m
	node.custom_aabb = AABB(Vector3(-70, -5, -70), Vector3(140, 60, 140))
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)
	_live.append(node)
	return mm


func _beams() -> void:
	var m := ShaderMaterial.new()
	m.shader = load("res://shaders/beam.gdshader")
	m.set_shader_parameter("sun", sun)
	var random := RandomNumberGenerator.new()
	random.seed = 12
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	_swarm(quad, m, 13, func(i: int) -> Transform3D:
		var at := _on_ground(TAU * (i + random.randf_range(-0.3, 0.3)) / 13.0, random.randf_range(11.0, 27.0), 0.4)
		return Transform3D(Basis.from_scale(Vector3(random.randf_range(1.0, 3.2), random.randf_range(17.0, 24.0), 1.0)), at),
		func(_i: int) -> Color: return Color.WHITE)


func _birds() -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for v: Vector3 in [Vector3(0, 0, 0.16), Vector3(-0.62, 0, -0.10), Vector3(0, 0, -0.10), Vector3(0, 0, 0.16), Vector3(0, 0, -0.10), Vector3(0.62, 0, -0.10), Vector3(0, 0, 0.30), Vector3(-0.05, 0, -0.32), Vector3(0.05, 0, -0.32)]:
		st.add_vertex(v)
	var m := ShaderMaterial.new()
	m.shader = load("res://shaders/birds.gdshader")
	var random := RandomNumberGenerator.new()
	random.seed = 77
	_swarm(st.commit(), m, 34, func(_i: int) -> Transform3D: return Transform3D(Basis.IDENTITY, Vector3(random.randf(), random.randf(), random.randf())), func(_i: int) -> Color: return Color.WHITE)


func _footprints() -> void:
	var m := ShaderMaterial.new()
	m.shader = load("res://shaders/footprint.gdshader")
	var plane := PlaneMesh.new()
	plane.size = Vector2(0.15, 0.31)
	_prints = _swarm(plane, m, 110, func(_i: int) -> Transform3D: return Transform3D(Basis.IDENTITY, Vector3(0, -50, 0)), func(_i: int) -> Color: return Color.WHITE)


## Leaves a print in the snow. The oldest one goes when there are too many.
func step(at: Vector3, yaw: float) -> void:
	if _prints == null or at.y > 0.25 or Vector2(at.x, at.z).length() > 16.0:
		return
	for i in _prints.instance_count:
		if _prints.get_instance_transform(i).origin.distance_squared_to(at) < 0.07:
			return  # shuffling on the spot does not pile prints up
	_prints.set_instance_transform(_print_next, Transform3D(Basis(Vector3.UP, yaw), Vector3(at.x, 0.006 + 0.00005 * _print_next, at.z)))
	_print_next = (_print_next + 1) % _prints.instance_count


func apply_quality() -> void:
	var q: int = Settings.values.quality
	_shown_quality = q
	var view := get_viewport()
	view.msaa_3d = [Viewport.MSAA_DISABLED, Viewport.MSAA_2X, Viewport.MSAA_4X, Viewport.MSAA_4X][q]
	view.scaling_3d_scale = full_scale()
	# Shadows are part of the field texture; fighters draw their own, see ground_shadow.gdshader.
	_sun.shadow_enabled = stage != ""
	FighterMaterials.outline(q > 0)
	_env.glow_enabled = q > 1
	_show_grass(0, true)
	for n in _stones:
		n.visible = true
	_show_grass(1, q > 1)
	for i in _lights.size():
		_lights[i].visible = q > 0 or i % 2 == 0
	for i in _crowd.size():
		_crowd[i].visible = q > 0 or i == 0


## The share of the window's pixels the 3D picture gets. Large windows are capped, or a 4K screen would cost nine times 720p.
func full_scale() -> float:
	var q: int = Settings.values.quality
	var size := Vector2(get_window().size)
	var budget: float = [0.6e6, 1.3e6, 2.4e6, 9.0e6][q]
	return clampf(sqrt(budget / maxf(1.0, size.x * size.y)), 0.35, [0.75, 1.0, 1.0, 1.0][q])


## Called when the frame rate is too low. The screen pass smooths edges once multisampling goes: without that the fighters look jagged.
func lighten(step: int) -> void:
	match step:
		1:
			_env.glow_enabled = false
			_show_grass(1, false)
		2:
			for i in _lights.size():
				_lights[i].visible = i % 2 == 0
			for i in _crowd.size():
				_crowd[i].visible = i == 0
		3:
			_show_grass(0, false)
			for n in _stones:
				n.visible = false
			get_viewport().msaa_3d = Viewport.MSAA_DISABLED
			# Without multisampling a line thinner than a pixel breaks into black dots.
			FighterMaterials.outline(false)


func _show_grass(layer: int, on: bool) -> void:
	for n: MultiMeshInstance3D in _grass[layer]:
		n.visible = on


## Flat-topped rocks to jump on.
func _platforms() -> void:
	const SIDES := 44
	const RINGS := [-0.12, 0.06, 0.18, 0.30, 0.42, 0.54, 0.66, 0.77, 0.86, 0.93, 0.98, 1.0, 1.0, 1.0]
	for p: Array in ROCKS:
		var pos := PackedVector3Array()
		var col := PackedColorArray()
		var idx := PackedInt32Array()
		for j in RINGS.size():
			for i in SIDES:
				var t := TAU * i / SIDES
				var k: float = RINGS[j]
				var around := Vector3(sin(t) * p[2] * 30.0 + p[0] * 50.0, k * p[3] * 12.0, cos(t) * p[2] * 30.0)
				# Split faces first, broad bulges, then ledges where softer layers have worn back.
				var bulge := _noise.get_noise_3dv(around)
				var ledge := absf(fposmod(k * p[3] * 2.3 + bulge * 0.9, 1.0) - 0.5) * 2.0
				var out := 1.10 + 0.24 * (1.0 - k) * (1.0 - k) + bulge * 0.26 + (smoothstep(0.25, 0.75, ledge) - 0.5) * 0.045
				for f in 7:
					var way := TAU * (f + 0.35 * sin(f * 5.1 + p[0])) / 7.0
					var face := 0.90 + 0.11 * (0.5 + 0.5 * sin(f * 12.9 + p[1] * 3.0)) + 0.34 * (1.0 - k) * (0.5 + 0.5 * sin(f * 4.7 + p[0]))
					out = minf(out, face / maxf(0.2, cos(wrapf(t - way, -PI, PI))) if absf(wrapf(t - way, -PI, PI)) < 1.2 else out)
				out = maxf(out, 0.90)
				if j >= 10:
					out = lerpf(1.0, 0.96, (j - 10) / 1.0) if j < 12 else (0.55 if j == 12 else 0.0)
				var lump := 0.025 * _noise.get_noise_2d(sin(t) * out * 160.0 + p[0] * 90.0, cos(t) * out * 160.0)
				pos.append(Vector3(sin(t) * p[2] * out, k * p[3] + (lump if j >= 10 else 0.0), cos(t) * p[2] * out))
				col.append(Color.WHITE * (0.45 + 0.55 * smoothstep(-0.05, 0.5, k * p[3])) * (0.8 + 0.2 * smoothstep(0.2, 0.8, ledge) if j < 10 else 1.0))
		for j in RINGS.size() - 1:
			for i in SIDES:
				var a := j * SIDES + i
				var b := j * SIDES + (i + 1) % SIDES
				idx.append_array([a, a + SIDES, b, b, a + SIDES, b + SIDES])
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		for k in pos.size():
			st.set_color(col[k])
			st.set_smooth_group(0)
			st.add_vertex(pos[k])
		for k in idx:
			st.add_index(k)
		st.generate_normals()
		var n := MeshInstance3D.new()
		n.mesh = st.commit()
		n.material_override = _material("rock")
		n.position = Vector3(p[0], 0, p[1])
		add_child(n)


func _process(dt: float) -> void:
	_time += dt
	for i in _afloat.size():
		var n := _afloat[i]
		n.rotation.z = 0.05 * sin(_time * 0.7 + i * 2.0)
		n.rotation.x = 0.03 * sin(_time * 0.53 + i)
		n.position.y = -2.35 + 0.22 * sin(_time * 0.61 + i * 1.3)
	for i in _lights.size():
		_lights[i].light_energy = 2.4 + 0.5 * sin(_time * 9.0 + i * 2.1) * sin(_time * 5.3 + i) + 0.3 * sin(_time * 17.0 + i * 0.7)
