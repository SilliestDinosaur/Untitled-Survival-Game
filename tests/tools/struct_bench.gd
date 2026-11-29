extends SceneTree
## Render cost at structures (diagnostic; run under xvfb-run, it needs a real render):
##   godot --path . --rendering-driver vulkan -s tests/tools/struct_bench.gd
## A camera at representative spots (a fort from outside, a temple from outside and in its hall, a basement, a
## tower's lookout, a big player base outside by day and inside at night, and open country for comparison): draw
## calls, objects and primitives per frame (averaged), and what the ruins and the base add (their share: the same
## spot with them hidden). SEED (default 629946553), BASE=n rooms square (default 6), SHOT=dir to save a picture of
## each spot.

var _main: Node
var _g: Node
var _f := 0
var _phase := 0
var _spots: Array = []   # [name, cam, look, tod]
var _si := 0
var _mode := 0           # 0 all shown, 1 ruins hidden, 2 base hidden
var _acc := Vector3.ZERO
var _n := 0
var _row := []


func _initialize() -> void:
	root.get_node("Settings").view_distance = "Medium"
	_main = load("res://scenes/main.tscn").instantiate()
	root.add_child(_main)
	_g = root.get_node("Game")


func _process(_d: float) -> bool:
	_f += 1
	if _phase == 0:
		if _f == 5:
			_main.create_world("Bench", int(OS.get_environment("SEED")) if OS.get_environment("SEED") != "" else 629946553)
		if _main.state == _main.State.PLAYING:
			_phase = 1
			_setup()
			_f = 0
			_go()
		return false
	# Settle 40 frames at a spot, then average 20.
	if _f > 40:
		_acc += Vector3(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME), Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME),
			Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME))
		_n += 1
	if _f >= 60:
		var avg := _acc / maxf(_n, 1)
		_row.append(avg)
		if _mode == 0 and OS.get_environment("SHOT") != "":
			root.get_viewport().get_texture().get_image().save_png("%s/bench_%s.png" % [OS.get_environment("SHOT"), _spots[_si][0]])
		_acc = Vector3.ZERO
		_n = 0
		_f = 0
		_mode += 1
		if _mode > 2:
			var a: Vector3 = _row[0]
			var r: Vector3 = _row[1]
			var b: Vector3 = _row[2]
			print("%-18s draws %5d  objects %5d  prims %8d   ruins add %4d draws %7d prims   base adds %4d draws %7d prims" % [
				_spots[_si][0], a.x, a.y, a.z, a.x - r.x, a.z - r.z, a.x - b.x, a.z - b.z])
			_row = []
			_mode = 0
			_si += 1
			if _si >= _spots.size():
				print("RESULT: done")
				quit()
				return true
		_go()
	return false


func _go() -> void:
	var sp: Array = _spots[_si]
	var ruins := _main.get_node_or_null("Ruins")
	var structs := _main.get_node_or_null("Structures")
	if ruins:
		ruins.visible = _mode != 1
	if structs:
		structs.visible = _mode != 2
	_g.time_of_day = float(sp[3])
	var p = _main.get_node("Player")
	p.global_position = (sp[1] as Vector3) - Vector3(0, 1.6, 0)
	var cam: Camera3D = p.get_node("Head/Camera3D")
	cam.global_position = sp[1]
	cam.look_at(sp[2], Vector3.UP)


func _frame_of(ru: Dictionary) -> Transform3D:
	return Transform3D(Basis(Vector3.UP, float(ru.yaw)), ru.pos)


func _setup() -> void:
	var p = _main.get_node("Player")
	p.set_physics_process(false)
	_main._hud.hide()
	_g.time_paused = true
	var gen = _g.world_gen
	var spawn: Vector3 = gen.find_spawn_point()
	_spots.append(["open country", spawn + Vector3(0, 2.0, 0), spawn + Vector3(40, 0, 40), 0.5])
	for ru: Dictionary in gen.ruins:
		var fr := _frame_of(ru)
		if ru.get("fort", false) and not _has("fort"):
			_spots.append(["fort outside", fr * Vector3(0, 8, -32), fr * Vector3(0, 2, 0), 0.5])
		elif ru.kind == "temple" and String(ru.get("style", "hall")) == "hall" and not _has("temple outside"):
			_spots.append(["temple outside", fr * Vector3(6, 7, -30), fr * Vector3(0, 3, 0), 0.5])
			_spots.append(["temple hall", fr * Vector3(0, 5.5, 0), fr * Vector3(3, 5, 5), 0.5])
		elif ru.kind == "tower" and not ru.get("fort", false) and not _has("tower lookout"):
			_spots.append(["tower lookout", fr * Vector3(0, float(ru.size.y) + 2.5, 0), fr * Vector3(40, float(ru.size.y) - 10, 0), 0.5])
		if ru.has("basement") and not _has("basement"):
			var b: Dictionary = ru.basement
			var c: Vector2 = b.centre
			var half: Vector2 = b.half
			_spots.append(["basement", fr * Vector3(c.x - half.x + 0.6, float(b.floor) + 1.7, c.y - half.y + 0.6), fr * Vector3(c.x, float(b.floor) + 0.6, c.y), 0.5])
	# The base, beside the spawn.
	var n := int(OS.get_environment("BASE")) if OS.get_environment("BASE") != "" else 6
	var o := Vector3(snappedf(spawn.x + 30.0, 3.0), gen.get_height(spawn.x + 30.0, spawn.z) + 0.3, snappedf(spawn.z, 3.0))
	var walls := ["wood_wall", "wall", "stone_wall", "wood_window", "window_wall"]
	var decor := ["table", "chair", "bed", "shelf", "barrel", "crate", "chest", "standing_torch", "brazier", "rug"]
	var add := func(kind: String, at: Vector3, yaw: float, level := 0) -> void:
		var id: String = _g.new_entity_id("s")
		_g.structures[id] = {"id": id, "kind": kind, "pos": [at.x, at.y, at.z], "yaw": yaw, "level": level, "built": 1.0, "hp": 100.0, "max_hp": 100.0, "spent": {}}
		if kind.ends_with("door"):
			_g.structures[id]["open"] = false
	for i in n:
		for j in n:
			var c := o + Vector3(i * 3.0, 0, j * 3.0)
			add.call("foundation" if (i + j) % 2 == 0 else "wood_floor", c, 0.0)
			add.call("wood_roof" if (i + j) % 3 else "roof", c + Vector3(0, 3.0, 0), 0.0, 1)
			if j == 0:
				add.call("wood_door" if i == n / 2 else walls[i % walls.size()], c + Vector3(0, 0, -1.5), 0.0)
			if j == n - 1:
				add.call(walls[(i + 2) % walls.size()], c + Vector3(0, 0, 1.5), PI)
			if i == 0:
				add.call(walls[(j + 1) % walls.size()], c + Vector3(-1.5, 0, 0), PI * 0.5)
			if i == n - 1:
				add.call(walls[(j + 3) % walls.size()], c + Vector3(1.5, 0, 0), -PI * 0.5)
			add.call(decor[(i * n + j) % decor.size()], c + Vector3(0.6, 0.15, 0.4), float(i + j))
	_g.structures_changed.emit()
	var mid := o + Vector3(n * 1.5, 0, n * 1.5)
	_spots.append(["base outside day", mid + Vector3(-n * 3.0, 6, -n * 4.0), mid, 0.5])
	_spots.append(["base inside night", o + Vector3(1.0, 1.7, 1.0), mid + Vector3(0, 0.5, 0), 0.95])


func _has(name: String) -> bool:
	for s: Array in _spots:
		if String(s[0]).begins_with(name):
			return true
	return false
