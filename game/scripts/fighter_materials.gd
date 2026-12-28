class_name FighterMaterials
extends RefCounted
## Materials shared by both fighters, looked up by the names the asset builder writes.

static var _cache := {}


static func get_material(name: String, fighter: String) -> Material:
	var key := name + ("/" + fighter if name == "shield_paint" else "")
	if not _cache.has(key):
		_cache[key] = _build(name, fighter)
	return _cache[key]


static func _tex(name: String) -> Texture2D:
	return load("res://assets/tex/%s.png" % name)


static func _build(name: String, fighter: String) -> Material:
	if name in ["hair", "fur"]:
		var fur := ShaderMaterial.new()
		fur.shader = load("res://shaders/fur.gdshader")
		fur.set_shader_parameter("strands", _tex("strands"))
		fur.set_shader_parameter("scale", 9.0 if name == "hair" else 5.0)
		fur.set_shader_parameter("stretch", 0.4 if name == "hair" else 0.6)
		return fur
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.vertex_color_is_srgb = true
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	match name:
		"skin":
			_maps(m, "", "skin_n", 1.0, 0.5)
			m.roughness = 0.68
			m.metallic_specular = 0.3
			m.rim_enabled = true
			m.rim = 0.25
			m.rim_tint = 0.7
		"eye":
			m.albedo_texture = _tex("eye")
			m.roughness = 0.06
			m.metallic_specular = 0.7
		"wool":
			_maps(m, "wool_a", "wool_n", 3.2, 1.0)
			m.roughness = 0.95
		"wraps":
			_maps(m, "wraps_a", "wraps_n", 3.4, 1.0)
			m.roughness = 0.95
		"mail":
			_maps(m, "mail_a", "mail_n", 10.0, 1.3)
			m.metallic = 0.75
			m.roughness = 0.42
			m.cull_mode = BaseMaterial3D.CULL_DISABLED
		"cloak":
			_maps(m, "wool_a", "wool_n", 1.0, 1.0)
			m.roughness = 0.95
		"lock":
			_maps(m, "", "strands", 1.0, 0.0)
			m.normal_enabled = false
			m.roughness = 0.72
			m.metallic_specular = 0.25
		"leather":
			_maps(m, "leather_a", "leather_n", 3.0, 0.9)
			m.roughness = 0.62
		"wood":
			_maps(m, "wood_a", "wood_n", 1.0, 0.8)
			m.roughness = 0.75
		"iron":
			_maps(m, "iron_a", "iron_n", 1.0, 0.8)
			m.metallic = 0.85
			m.roughness = 0.36
		"steel":
			_maps(m, "steel_a", "steel_n", 1.0, 0.6)
			m.metallic = 0.92
			m.roughness = 0.22
		"shield_paint":
			_maps(m, "shield_" + fighter, "shield_n", 1.0, 1.0)
			m.roughness = 0.7
	return m


static func _maps(m: StandardMaterial3D, albedo: String, normal: String, scale: float, depth: float) -> void:
	if albedo:
		m.albedo_texture = _tex(albedo)
	m.normal_enabled = true
	m.normal_texture = _tex(normal)
	m.normal_scale = depth
	m.uv1_scale = Vector3(scale, scale, 1)
