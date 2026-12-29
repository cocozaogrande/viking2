class_name Vfx
extends Node3D
## Pooled one-shot effects and the weapon trails.

const TRAIL := 14

var ground := Color(0.42, 0.36, 0.30, 0.34)  # what feet and falls throw up
var _pools := {}
var _rings: Array[MeshInstance3D] = []
var _ring_next := 0
var _light := OmniLight3D.new()
var _trail_mesh: Array[ImmediateMesh] = []
var _trail: Array[Array] = [[], [], [], []]


func _ready() -> void:
	_pools["spark"] = _pool(5, 26, 0.42, "spark", Vector2(0.03, 0.16), true)
	_pools["blood"] = _pool(4, 22, 0.55, "glow", Vector2(0.075, 0.075), false)
	_pools["chip"] = _pool(4, 14, 0.8, "chip", Vector2(0.05, 0.09), false)
	_pools["dust"] = _pool(8, 9, 0.9, "smoke", Vector2(0.55, 0.55), false)
	_pools["breath"] = _pool(4, 5, 0.9, "smoke", Vector2(0.22, 0.22), false)
	for p: CPUParticles3D in _pools["spark"].items:
		p.particle_flag_align_y = true
		p.gravity = Vector3(0, -7, 0)
	for p: CPUParticles3D in _pools["dust"].items + _pools["breath"].items:
		p.gravity = Vector3(0, 0.25, 0)
		p.damping_min = 1.5
		p.damping_max = 3.0
	for i in 6:
		var m := MeshInstance3D.new()
		var quad := QuadMesh.new()
		quad.size = Vector2(1, 1)
		m.mesh = quad
		var mat := _material("ring", true)
		mat.no_depth_test = true
		m.material_override = mat
		m.visible = false
		m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(m)
		_rings.append(m)
	_light.omni_range = 6.0
	_light.light_energy = 0.0
	add_child(_light)
	for i in 4:
		var im := ImmediateMesh.new()
		var node := MeshInstance3D.new()
		node.mesh = im
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.custom_aabb = AABB(Vector3(-20, -2, -20), Vector3(40, 10, 40))
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		mat.vertex_color_use_as_albedo = true
		node.material_override = mat
		add_child(node)
		_trail_mesh.append(im)


func _material(texture: String, add: bool) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	if texture == "ring":
		var g := Gradient.new()
		g.offsets = PackedFloat32Array([0.0, 0.72, 0.86, 0.93, 1.0])
		g.colors = PackedColorArray([Color(1, 1, 1, 0.0), Color(1, 1, 1, 0.05), Color.WHITE, Color(1, 1, 1, 0.25), Color(1, 1, 1, 0)])
		var t := GradientTexture2D.new()
		t.gradient = g
		t.fill = GradientTexture2D.FILL_RADIAL
		t.fill_from = Vector2(0.5, 0.5)
		t.fill_to = Vector2(1.0, 0.5)
		t.width = 256
		t.height = 256
		m.albedo_texture = t
	else:
		m.albedo_texture = load("res://assets/tex/%s.png" % texture)
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	m.billboard_keep_scale = true
	m.vertex_color_use_as_albedo = true
	if add:
		m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	return m


func _pool(count: int, amount: int, life: float, texture: String, size: Vector2, add: bool) -> Dictionary:
	var items: Array[CPUParticles3D] = []
	for i in count:
		var p := CPUParticles3D.new()
		p.emitting = false
		p.one_shot = true
		p.explosiveness = 0.96
		p.amount = amount
		p.lifetime = life
		p.lifetime_randomness = 0.5
		var quad := QuadMesh.new()
		quad.size = size
		var m := _material(texture, add)
		if texture == "spark":
			m.billboard_mode = BaseMaterial3D.BILLBOARD_DISABLED
			m.cull_mode = BaseMaterial3D.CULL_DISABLED
		quad.material = m
		p.mesh = quad
		p.gravity = Vector3(0, -9.8, 0)
		p.scale_amount_min = 0.5
		p.scale_amount_max = 1.3
		var fade := Gradient.new()
		fade.offsets = PackedFloat32Array([0.0, 0.6, 1.0])
		fade.colors = PackedColorArray([Color.WHITE, Color(1, 1, 1, 0.8), Color(1, 1, 1, 0)])
		p.color_ramp = fade
		p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(p)
		items.append(p)
	return {"items": items, "next": 0}


func _emit(kind: String, pos: Vector3, dir: Vector3, spread: float, speed: float, color: Color, scale := 1.0) -> void:
	var pool: Dictionary = _pools[kind]
	var p: CPUParticles3D = pool.items[pool.next]
	pool.next = (pool.next + 1) % pool.items.size()
	p.position = pos
	p.direction = dir if dir.length() > 0.01 else Vector3.UP
	p.spread = spread
	p.initial_velocity_min = speed * 0.35
	p.initial_velocity_max = speed
	p.color = color
	p.scale_amount_min = 0.5 * scale
	p.scale_amount_max = 1.3 * scale
	p.restart()


func sparks(pos: Vector3, dir: Vector3, power := 1.0) -> void:
	_emit("spark", pos, (dir + Vector3.UP * 0.6).normalized(), 55.0, 5.5 * power, Color(1.0, 0.72, 0.36), power)
	flash(pos, Color(1.0, 0.72, 0.42), 2.5 * power)


func blood(pos: Vector3, dir: Vector3, power := 1.0) -> void:
	if Settings.values.blood:
		_emit("blood", pos, (dir + Vector3.UP * 0.35).normalized(), 32.0, 3.6 * power, Color(0.30, 0.015, 0.01), power)


func chips(pos: Vector3, dir: Vector3, power := 1.0) -> void:
	_emit("chip", pos, (dir + Vector3.UP * 0.7).normalized(), 50.0, 4.0 * power, Color(0.62, 0.46, 0.30), power)


func dust(pos: Vector3, power := 1.0) -> void:
	_emit("dust", pos + Vector3(0, 0.08, 0), Vector3.UP, 80.0, 1.3 * power, ground, power)


func breath(pos: Vector3, dir: Vector3) -> void:
	_emit("breath", pos, dir, 16.0, 0.9, Color(0.8, 0.86, 0.95, 0.09))


func ring(pos: Vector3, color: Color, size := 1.6, sec := 0.24) -> void:
	var r := _rings[_ring_next]
	_ring_next = (_ring_next + 1) % _rings.size()
	r.position = pos
	r.visible = true
	r.scale = Vector3.ONE * 0.15
	var m: StandardMaterial3D = r.material_override
	m.albedo_color = color
	var t := create_tween().set_parallel()
	t.tween_property(r, "scale", Vector3.ONE * size, sec).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_QUART)
	t.tween_property(m, "albedo_color:a", 0.0, sec).set_ease(Tween.EASE_IN)
	t.chain().tween_callback(func() -> void: r.visible = false)


func flash(pos: Vector3, color: Color, energy: float) -> void:
	_light.position = pos
	_light.light_color = color
	_light.light_energy = energy


func _process(dt: float) -> void:
	_light.light_energy = maxf(0.0, _light.light_energy - dt * 22.0)


func clear() -> void:
	for t in _trail:
		t.clear()
	for m in _trail_mesh:
		m.clear_surfaces()


## Called once per frame and fighter. Hit stop keeps the smear on screen because no time passes.
func trail(i: int, live: bool, tip: Vector3, base: Vector3, color: Color, dt: float) -> void:
	var t: Array = _trail[i]
	if dt > 0.0:
		for p: Array in t:
			p[2] -= dt * 6.5
		while t and t[0][2] <= 0.0:
			t.pop_front()
		if live:
			t.append([tip, base, 1.0])
			if t.size() > TRAIL:
				t.pop_front()
	var mesh := _trail_mesh[i]
	mesh.clear_surfaces()
	if t.size() < 3:
		return
	mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
	for k in range(0, t.size() - 1):
		var a: Array = t[maxi(k - 1, 0)]
		var b: Array = t[k]
		var c: Array = t[k + 1]
		var d: Array = t[mini(k + 2, t.size() - 1)]
		for s in 4:
			var u := s / 4.0
			var w: float = lerpf(b[2], c[2], u) * smoothstep(0.0, 2.0, k + u)
			mesh.surface_set_color(Color(color, color.a * w * w))
			mesh.surface_add_vertex((b[0] as Vector3).cubic_interpolate(c[0], a[0], d[0], u))
			mesh.surface_set_color(Color(color, 0.0))
			mesh.surface_add_vertex((b[1] as Vector3).cubic_interpolate(c[1], a[1], d[1], u))
	mesh.surface_end()
