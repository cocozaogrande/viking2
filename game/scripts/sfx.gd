extends Node
## Sound playback: pooled 3D voices, interface sounds and two music layers that cross-fade.

const POOL := 20

var _pool: Array[AudioStreamPlayer3D] = []
var _flat: Array[AudioStreamPlayer] = []
var _next := 0
var _next_flat := 0
var _streams := {}
var _calm := AudioStreamPlayer.new()
var _war := AudioStreamPlayer.new()
var _wind := AudioStreamPlayer.new()
var _heat := 0.0
var _heat_target := 0.0
var _duck := 0.0
var _last_step := 0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	for bus: String in ["Music", "Sfx"]:
		AudioServer.add_bus()
		AudioServer.set_bus_name(AudioServer.bus_count - 1, bus)
	for i in POOL:
		var p := AudioStreamPlayer3D.new()
		p.bus = "Sfx"
		p.unit_size = 7.0
		p.max_distance = 60.0
		p.attenuation_filter_cutoff_hz = 20500
		add_child(p)
		_pool.append(p)
	for i in 8:
		var p := AudioStreamPlayer.new()
		p.bus = "Sfx"
		add_child(p)
		_flat.append(p)
	for pair: Array in [[_calm, "music_calm", "Music"], [_war, "music_war", "Music"], [_wind, "wind", "Sfx"]]:
		var s: AudioStreamOggVorbis = _stream(pair[1])
		s.loop = true
		pair[0].stream = s
		pair[0].bus = pair[2]
		pair[0].volume_db = -80
		add_child(pair[0])
	_wind.volume_db = -14
	Settings.changed.connect(_volumes)
	_volumes()


func _volumes() -> void:
	AudioServer.set_bus_volume_db(0, linear_to_db(maxf(0.0001, Settings.values.master)))
	AudioServer.set_bus_volume_db(AudioServer.get_bus_index("Music"), linear_to_db(maxf(0.0001, Settings.values.music)))
	AudioServer.set_bus_volume_db(AudioServer.get_bus_index("Sfx"), linear_to_db(maxf(0.0001, Settings.values.sfx)))


## Browsers only allow sound after the first input, so this is called from there.
func start_music() -> void:
	if not _calm.playing:
		_calm.play()
		_war.play()
		_wind.play()


## 0 is calm, 1 is battle.
func set_heat(v: float) -> void:
	_heat_target = clampf(v, 0.0, 1.0)


func duck(sec: float) -> void:
	_duck = maxf(_duck, sec)


func _process(dt: float) -> void:
	_duck = maxf(0.0, _duck - dt)
	_heat = move_toward(_heat, _heat_target, dt * 0.6)
	var low := 0.35 if _duck > 0.0 else 1.0
	_calm.volume_db = linear_to_db(maxf(0.0001, cos(_heat * PI / 2) * 0.8 * low))
	_war.volume_db = linear_to_db(maxf(0.0001, sin(_heat * PI / 2) * 0.8 * low))


func _stream(name: String) -> AudioStream:
	if not _streams.has(name):
		_streams[name] = load("res://assets/snd/%s.ogg" % name)
	return _streams[name]


func at(name: String, pos: Vector3, volume := 0.0, pitch := 1.0, variants := 0) -> void:
	var p := _pool[_next]
	_next = (_next + 1) % POOL
	p.stream = _stream(name + ("_%d" % (randi() % variants) if variants else ""))
	p.position = pos
	p.volume_db = volume
	p.pitch_scale = maxf(0.05, pitch * randf_range(0.95, 1.05))
	p.play()


func ui(name: String, volume := 0.0, pitch := 1.0) -> void:
	var p := _flat[_next_flat]
	_next_flat = (_next_flat + 1) % _flat.size()
	p.stream = _stream(name)
	p.volume_db = volume
	p.pitch_scale = pitch
	p.play()


func step(pos: Vector3, speed: float) -> void:
	var now := Time.get_ticks_msec()
	if now - _last_step > 50:
		_last_step = now
		at("step", pos, lerpf(-14.0, -5.0, clampf(speed / 6.0, 0, 1)), 1.0, 4)
