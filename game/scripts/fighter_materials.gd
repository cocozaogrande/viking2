class_name FighterMaterials
extends RefCounted
## The drawn-look materials shared by all fighters, looked up by the names the asset builder writes.

static var _cache := {}


static func get_material(name: String, fighter: String) -> Material:
	var key := name + ("/" + fighter if name == "shield_paint" else "")
	if not _cache.has(key):
		var m := ShaderMaterial.new()
		m.shader = load("res://shaders/toon.gdshader")
		m.set_shader_parameter("noise", load("res://assets/tex/splat.png"))
		if name == "shield_paint":
			m.set_shader_parameter("paint", load("res://assets/tex/shield_%s.png" % fighter))
		_cache[key] = m
	return _cache[key]


## The passes drawn after the colours: the dark outline, left out on the lowest quality, and the shadow on the ground.
static func outline(on: bool) -> void:
	if not _cache.has("ink"):
		for pass_: Array in [["ink", "ink"], ["shade", "ground_shadow"]]:
			var m := ShaderMaterial.new()
			m.shader = load("res://shaders/%s.gdshader" % pass_[1])
			_cache[pass_[0]] = m
	_cache["ink"].next_pass = _cache["shade"]
	for key: String in _cache:
		if not key in ["ink", "shade"]:
			_cache[key].next_pass = _cache["ink" if on else "shade"]
