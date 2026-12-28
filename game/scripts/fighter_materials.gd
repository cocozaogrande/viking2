class_name FighterMaterials
extends RefCounted
## The drawn-look materials shared by all fighters, looked up by the names the asset builder writes.

static var _cache := {}


static func get_material(name: String, fighter: String) -> Material:
	var key := name + ("/" + fighter if name == "shield_paint" else "")
	if not _cache.has(key):
		var m := ShaderMaterial.new()
		m.shader = load("res://shaders/toon.gdshader")
		if name == "shield_paint":
			m.set_shader_parameter("paint", load("res://assets/tex/shield_%s.png" % fighter))
		_cache[key] = m
	return _cache[key]


## The dark outline, drawn as a second pass. Left out on the lowest quality.
static func outline(on: bool) -> void:
	if not _cache.has("ink"):
		var ink := ShaderMaterial.new()
		ink.shader = load("res://shaders/ink.gdshader")
		_cache["ink"] = ink
	for key: String in _cache:
		if key != "ink":
			_cache[key].next_pass = _cache["ink"] if on else null
