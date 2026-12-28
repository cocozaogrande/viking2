extends Node
## Plays full matches between bots through the whole game layer and watches for leaks and stalls.
## usage: godot --headless --path game --fixed-fps 60 tests/soak_test.tscn -- <seed> <minutes of game time>

func _ready() -> void:
	var a := OS.get_cmdline_user_args()
	seed(int(a[0]) if a else 1)
	var total := int(float(a[1]) * 3600.0) if a.size() > 1 else 36000
	var game: Node3D = load("res://scenes/main.tscn").instantiate()
	game.auto_play = true
	add_child(game)
	while not game.loaded:
		await get_tree().process_frame
	Settings.values.difficulty = 2
	var matches := 0
	var frame := 0
	var since := 0
	var nodes := 0
	var memory := 0.0
	var stalled := false
	while frame < total and not stalled:
		game.begin("duel", "eirik" if matches % 2 == 0 else "torvald")
		since = 0
		while game.phase != game.Phase.RESULT:
			await get_tree().process_frame
			frame += 1
			since += 1
			if since > 60 * 600:
				stalled = true
				break
		matches += 1
		if matches == 5:
			nodes = int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
			memory = Performance.get_monitor(Performance.MEMORY_STATIC)
	var more := int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)) - nodes
	var grown := (Performance.get_monitor(Performance.MEMORY_STATIC) - memory) / 1048576.0
	print("soak: %d matches, %.1f min of game time, nodes %+d, memory %+.1f MB%s" % [matches, frame / 3600.0, more, grown, ", STALLED" if stalled else ""])
	get_tree().quit(1 if stalled or more > 50 or grown > 20.0 else 0)
