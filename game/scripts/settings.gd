extends Node
## Player options, saved to user://settings.cfg, and the text tables.

signal changed

const PATH := "user://settings.cfg"
const DEFAULTS := {
	"language": "pt_BR", "quality": 2, "simple": false, "shake": 1.0, "blur": true, "cinematic": true,
	"fov": 0.0, "blood": true, "master": 0.9, "music": 0.6, "sfx": 0.9, "touch": 0, "difficulty": 1, "rounds": 2,
}

var values := DEFAULTS.duplicate()


func _enter_tree() -> void:
	_load_strings()
	var file := ConfigFile.new()
	var known := file.load(PATH) == OK
	if known:
		for key: String in DEFAULTS:
			var v: Variant = file.get_value("options", key, DEFAULTS[key])
			# A damaged or old file falls back to the default, value by value.
			if typeof(v) == typeof(DEFAULTS[key]):
				values[key] = v
	else:
		if not OS.get_locale().begins_with("pt"):
			values.language = "en_US" if OS.get_locale().begins_with("en") else "pt_BR"
		if OS.has_feature("web_android") or OS.has_feature("web_ios"):
			values.quality = 0
			values.simple = true
		elif OS.has_feature("web"):
			values.quality = 1
	values.quality = clampi(values.quality, 0, 3)
	values.difficulty = clampi(values.difficulty, 0, 3)
	values.rounds = clampi(values.rounds, 1, 3)
	TranslationServer.set_locale(values.language)


func put(key: String, value: Variant) -> void:
	values[key] = value
	if key == "language":
		TranslationServer.set_locale(value)
	var file := ConfigFile.new()
	for k: String in values:
		file.set_value("options", k, values[k])
	file.save(PATH)
	changed.emit()


func _load_strings() -> void:
	var file := FileAccess.open("res://data/strings.csv", FileAccess.READ)
	var head := file.get_csv_line()
	var tables: Array[Translation] = []
	for i in range(1, head.size()):
		var t := Translation.new()
		t.locale = head[i]
		tables.append(t)
	while not file.eof_reached():
		var row := file.get_csv_line()
		if row.size() == head.size():
			for i in tables.size():
				tables[i].add_message(row[0], row[i + 1])
	for t in tables:
		TranslationServer.add_translation(t)
