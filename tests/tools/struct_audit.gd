extends "res://tests/tools/tri_check.gd"
## Structure audit (diagnostic): godot --headless --path . -s tests/tools/struct_audit.gd
## Every generated structure of a new world (each ruin, built on its own; each landmark; each cave vault) and every
## placeable station as it's placed: how long it takes to build, how much it draws (triangles, meshes, lights) and
## how many collision shapes it adds, and its mesh checked like tri_check's (inverted, degenerate, z-fighting).
## Then a big player base (BASE=n: an n x n grid of rooms, default 6): how long the structures take to show, and
## what they cost (meshes, shapes, lights). Lines marked "!" are over budget.

const TRIS_BUDGET := 60000      ## per structure
const SHAPES_BUDGET := 900
const BUILD_MS_BUDGET := 250.0


func _run() -> void:
	var g := root.get_node("Game")
	var gen = g.world_gen
	var mat: Material = ArtStyle.painted({"brush_strength": 0.1, "rim_amount": 0.3})
	var total_bad := 0
	print("--- ruins (%d)" % gen.ruins.size())
	var only := OS.get_environment("ONLY").split(",") if OS.get_environment("ONLY") != "" else PackedStringArray()
	for i in gen.ruins.size():
		if not only.is_empty() and not str(i) in only:
			continue
		var ru: Dictionary = gen.ruins[i]
		var node = RuinModels.new()
		root.add_child(node)
		var t := Time.get_ticks_usec()
		node.build([ru])
		var ms := (Time.get_ticks_usec() - t) / 1000.0
		var name := "%s%s" % ["fort" if ru.get("fort", false) else (String(ru.get("style", "temple")) if ru.kind == "temple" else "tower"), "+cellar" if ru.has("basement") else ""]
		total_bad += _report("ruin %d %s" % [i, name], node, ms)
		node.queue_free()
	print("--- vaults")
	var vaults: Array = gen.caves.get("vaults", [])
	for i in vaults.size():
		var node = RuinModels.new()
		root.add_child(node)
		var t := Time.get_ticks_usec()
		node.build_vaults([vaults[i]])
		total_bad += _report("vault %d" % i, node, (Time.get_ticks_usec() - t) / 1000.0)
		node.queue_free()
	print("--- landmarks (%d)" % gen.landmarks.size())
	for i in gen.landmarks.size():
		var lm: Dictionary = gen.landmarks[i]
		var node = LandmarkModels.new()
		root.add_child(node)
		var t := Time.get_ticks_usec()
		node.build([lm])
		total_bad += _report("landmark %d %s" % [i, lm.kind], node, (Time.get_ticks_usec() - t) / 1000.0)
		node.queue_free()
	print("--- ruin props")
	var rm = RuinModels.new()
	root.add_child(rm)
	for kind: String in ["rack", "shield", "bedroll", "sack", "hearth", "beacon", "dice", "firewood", "cell", "chains", "wine_rack", "table", "chair", "crate", "barrel", "shelf", "wall_torch"]:
		var pf: Array = rm._prefab(kind)
		var copy := MeshKit.new(0)
		copy.append_kit(pf[0], Transform3D.IDENTITY)
		var mesh := copy.commit(mat)
		var rep := _check(mesh, OS.get_environment("VERBOSE") != "", kind)
		var z := _zfight(mesh, OS.get_environment("VERBOSE") != "")
		var bad: int = rep.inverted + rep.degenerate + rep.nan + z
		total_bad += bad
		print("%-34s tris %6d  inverted %3d  degenerate %3d  zfight %3d %s" % [kind, rep.tris, rep.inverted, rep.degenerate, z, "" if bad == 0 else "  !"])
	rm.queue_free()
	print("--- stations, as placed")
	for kind: String in ["campfire", "workbench", "forge"]:
		var model: Dictionary = StructureModels.get_model(kind, mat, mat)
		var mesh: ArrayMesh = model.body
		var rep := _check(mesh, false, kind)
		var z := _zfight(mesh, false)
		var bad: int = rep.inverted + rep.degenerate + rep.nan + z
		total_bad += bad
		print("%-34s tris %6d  inverted %3d  degenerate %3d  zfight %3d %s" % [kind, rep.tris, rep.inverted, rep.degenerate, z, "" if bad == 0 else "  !"])
	_base(g)
	print("RESULT: ", "PASS" if total_bad == 0 else "FAIL", " (%d problems)" % total_bad)
	quit()


## One structure's numbers (its node, just built): returns the problems found.
func _report(label: String, node: Node, ms: float) -> int:
	var tris := 0
	var meshes := 0
	var shapes := 0
	var lights := 0
	var inverted := 0
	var degenerate := 0
	var z := 0
	var stack: Array = [node]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		stack.append_array(n.get_children())
		if n is MeshInstance3D and (n as MeshInstance3D).mesh is ArrayMesh:
			var m: ArrayMesh = (n as MeshInstance3D).mesh
			meshes += 1
			var rep := _check(m, OS.get_environment("VERBOSE") != "", label)
			tris += int(rep.tris)
			inverted += int(rep.inverted)
			degenerate += int(rep.degenerate) + int(rep.nan)
			z += _zfight(m, OS.get_environment("VERBOSE") != "")
		elif n is CollisionShape3D:
			shapes += 1
		elif n is Light3D:
			lights += 1
	var over := tris > TRIS_BUDGET or shapes > SHAPES_BUDGET or ms > BUILD_MS_BUDGET
	var bad := inverted + degenerate + z
	print("%-34s %6.1f ms  tris %6d  meshes %2d  shapes %4d  lights %d  inverted %3d  degenerate %3d  zfight %3d%s" % [
		label, ms, tris, meshes, shapes, lights, inverted, degenerate, z, "  !" if over or bad > 0 else ""])
	return bad


## A big base laid out straight into the structures (as if built): rooms of floors, walls with doors and windows,
## roofs, furniture and lights; then how long it takes to show and what it costs.
func _base(g: Node) -> void:
	var n := int(OS.get_environment("BASE")) if OS.get_environment("BASE") != "" else 6
	var spawn: Vector3 = g.world_gen.find_spawn_point()
	var cell := 3.0
	var y := spawn.y + 0.3
	var o := Vector3(snappedf(spawn.x, cell), y, snappedf(spawn.z, cell))
	var count := [0]
	var add := func(kind: String, p: Vector3, yaw: float, level := 0) -> void:
		var id: String = g.new_entity_id("s")
		g.structures[id] = {"id": id, "kind": kind, "pos": [p.x, p.y, p.z], "yaw": yaw, "level": level, "built": 1.0, "hp": 100.0, "max_hp": 100.0, "spent": {}}
		if kind.ends_with("door"):
			g.structures[id]["open"] = false
		count[0] += 1
	var walls := ["wood_wall", "wall", "stone_wall", "wood_window", "window_wall"]
	var decor := ["table", "chair", "bed", "shelf", "barrel", "crate", "chest", "standing_torch", "brazier", "rug"]
	for i in n:
		for j in n:
			var c := o + Vector3(i * cell, 0, j * cell)
			add.call("foundation" if (i + j) % 2 == 0 else "wood_floor", c, 0.0)
			add.call("wood_roof" if (i + j) % 3 else "roof", c + Vector3(0, 3.0, 0), 0.0, 1)
			# Walls on the outer edges, a door in the middle of the front.
			if j == 0:
				add.call("wood_door" if i == n / 2 else walls[i % walls.size()], c + Vector3(0, 0, -cell * 0.5), 0.0)
			if j == n - 1:
				add.call(walls[(i + 2) % walls.size()], c + Vector3(0, 0, cell * 0.5), PI)
			if i == 0:
				add.call(walls[(j + 1) % walls.size()], c + Vector3(-cell * 0.5, 0, 0), PI * 0.5)
			if i == n - 1:
				add.call(walls[(j + 3) % walls.size()], c + Vector3(cell * 0.5, 0, 0), -PI * 0.5)
			add.call(decor[(i * n + j) % decor.size()], c + Vector3(0.6, 0.15, 0.4), float(i + j))
	var structures := _main.get_node("Structures")
	var t := Time.get_ticks_usec()
	g.structures_changed.emit()
	structures._flush_sync()
	var ms := (Time.get_ticks_usec() - t) / 1000.0
	# Their cost.
	var meshes := 0
	var tris := 0
	var shapes := 0
	var lights := 0
	var bodies := 0
	var stack: Array = [structures]
	while not stack.is_empty():
		var nd: Node = stack.pop_back()
		stack.append_array(nd.get_children())
		if nd is MeshInstance3D and (nd as MeshInstance3D).visible and (nd as MeshInstance3D).mesh:
			meshes += 1
			var m: Mesh = (nd as MeshInstance3D).mesh
			for s in m.get_surface_count():
				var idx: int = m.surface_get_array_index_len(s)
				tris += (idx if idx > 0 else m.surface_get_array_len(s)) / 3
		elif nd is CollisionShape3D:
			shapes += 1
		elif nd is CollisionObject3D:
			bodies += 1
		elif nd is Light3D:
			lights += 1
	print("--- base: %d structures (%dx%d rooms)" % [count[0], n, n])
	print("shown in %.1f ms  meshes %d  tris %d  bodies %d  shapes %d  lights %d" % [ms, meshes, tris, bodies, shapes, lights])
