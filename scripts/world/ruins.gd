class_name Ruins
extends RefCounted
## Where the island's ruins are: old overgrown temples on level ground and watchtowers on rises, each one laid out
## and weathered differently (see RuinModels), with a cache of supplies to find in it. (Cave vaults are planned
## with the caves: see Caves._plan_vaults.)
##
## A ruin is a Dictionary: {kind: "temple"|"tower", pos (on the ground), yaw, seed, r (its ground: no trees or
## rocks on it), size: Vector2 (a temple's plinth; a tower's radius and height)}.
## Only worlds made since ruins came (Game.world_v >= 2) have them: an older save's island stays as it was.

const MAX := {"temple": 4, "tower": 5}   ## per 2 km of island (more on a bigger one, the same share of its ground)
const APART := 260.0                      ## between ruins
const CLEAR_OF_LANDMARKS := 120.0


static func plan(gen: WorldGen) -> Array:
	if Game.world_v < 2:
		return []
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([Game.world_seed, "ruins"])
	var size := gen.size
	var area := pow(size / 2048.0, 2.0)
	var most := {}
	var wanted := 0
	for k: String in MAX:
		most[k] = roundi(float(MAX[k]) * area)
		wanted += int(most[k])
	var counts := {}
	var out: Array = []
	var tries := 0
	while tries < roundi(9000 * area) and out.size() < wanted:
		tries += 1
		var x := rng.randf_range(100.0, size - 100.0)
		var z := rng.randf_range(100.0, size - 100.0)
		var kind := "temple" if rng.randf() < 0.45 else "tower"
		var yaw := rng.randf() * TAU
		var seed_value := rng.randi()
		if int(counts.get(kind, 0)) >= int(most[kind]):
			continue
		var h := gen.get_height(x, z)
		if h < 4.0 or h > 70.0 or gen.near_river(x, z, 16.0):
			continue
		var des := design(kind, seed_value)
		var dims: Vector2 = des.dims
		var reach: float = des.reach
		if not _clear(out, gen.landmarks, x, z):
			continue
		if Caves.void_distance(gen.caves, Vector3(x, h, z)) < 14.0:
			continue
		var biome := gen.get_biome(x, z)
		if kind == "temple":
			if biome in [WorldGen.Biome.TUNDRA, WorldGen.Biome.MARSH] or h > 45.0 or gen.get_normal(x, z).y < 0.9:
				continue
			if _rise(gen, x, z, yaw, dims.x * 0.5 + 1.0, dims.y * 0.5 + 1.0) > 3.6:
				continue   # too steep for a plinth
		else:
			if h < 12.0 or gen.get_normal(x, z).y < 0.8 or biome == WorldGen.Biome.MARSH:
				continue
			if des.fort:
				# A fort wants a broad, level-ish top for its walls.
				if _rise(gen, x, z, yaw, float(des.span) + 2.0, float(des.span) + 2.0) > 3.8:
					continue
			else:
				if _rise(gen, x, z, 0.0, dims.x + 1.6, dims.x + 1.6) > 3.0:
					continue
				# On a rise: the land falls away round it (a view, and seen from afar).
				var ring := 0.0
				for k in 8:
					var a := TAU * k / 8.0
					ring += gen.get_height(x + cos(a) * 30.0, z + sin(a) * 30.0)
				if ring / 8.0 > h - 2.0:
					continue
		counts[kind] = int(counts.get(kind, 0)) + 1
		out.append({"kind": kind, "pos": Vector3(x, h, z), "yaw": yaw, "seed": seed_value, "r": reach, "size": dims, "fort": bool(des.get("fort", false))})
	return out


## A ruin's design, from its seed alone (so the planner and the models agree without passing anything round):
##   temple: {dims (its footprint, metres), reach, plan (see _floor_plan)}
##   tower:  {dims (radius, height), reach, fort: false}, or a fort: {fort: true, span (its half width), towers:
##           [[centre Vector2, radius, height, round?]] (the first the keep), dims, reach}
static func design(kind: String, seed_value: int) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	if kind == "temple":
		var plan := _floor_plan(rng)
		var dims := Vector2(plan.nx * plan.cell + 2.0, plan.nz * plan.cell + 2.0)
		return {"dims": dims, "reach": dims.length() * 0.5 + 7.0, "plan": plan}
	if rng.randf() < 0.45:
		# A fort: towers round a courtyard, curtain walls between them.
		var n := rng.randi_range(3, 5)
		var span := rng.randf_range(8.0, 13.0)
		var towers: Array = []
		var turn := rng.randf() * TAU
		for k in n:
			var a := turn + TAU * k / n + rng.randf_range(-0.25, 0.25) / n * TAU
			var d := span * rng.randf_range(0.85, 1.05)
			var keep := k == 0
			towers.append([Vector2(cos(a), sin(a)) * d, rng.randf_range(2.5, 3.2) if keep else rng.randf_range(1.6, 2.3),
				rng.randf_range(11.0, 16.0) if keep else rng.randf_range(6.0, 9.5), rng.randf() < 0.65])
		return {"fort": true, "span": span, "towers": towers, "dims": Vector2(span, 6.0), "reach": span + 9.0}
	var dims := Vector2(rng.randf_range(2.0, 3.4), rng.randf_range(7.0, 18.0))
	return {"fort": false, "dims": dims, "reach": dims.x + 6.0}


## A walk-in temple's floor plan on a grid of cells: rooms of different sizes, a tree of corridors joining them (a
## loop or two, a dead end or two), sometimes a courtyard open to the sky, sometimes a room with a stair up to a
## roof terrace. The way in is at the front (the -z edge).
##   {cell (metres), nx, nz, grid: cell -> 0 nothing, 1 corridor, 2+ room (index + 2), rooms: [Rect2i],
##    open: {Vector3i(x, z, axis): true} (a way through that edge: axis 0 the +x side, 1 the +z side),
##    entrance: Vector2i (a front-row cell, entered through its -z side), court, deep, stair (room indices or -1)}
static func _floor_plan(rng: RandomNumberGenerator) -> Dictionary:
	var cell := snappedf(rng.randf_range(2.8, 3.8), 0.1)
	var nx := rng.randi_range(3, 7)
	var nz := rng.randi_range(3, 7)
	var grid: Array = []   # (an Array, not a packed one: the carving below changes it from inside a lambda)
	grid.resize(nx * nz)
	grid.fill(0)
	var rooms: Array = []
	var want := 1 + (nx * nz) / 7
	for t in 60:
		if rooms.size() >= want:
			break
		var w := rng.randi_range(1, mini(3, nx))
		var d := rng.randi_range(1, mini(3, nz))
		var r := Rect2i(rng.randi_range(0, nx - w), rng.randi_range(0, nz - d), w, d)
		var ok := true
		for o: Rect2i in rooms:   # a cell apart at least, for corridors between
			if r.position.x < o.end.x + 1 and r.end.x + 1 > o.position.x and r.position.y < o.end.y + 1 and r.end.y + 1 > o.position.y:
				ok = false
				break
		if not ok:
			continue
		rooms.append(r)
		for x in range(r.position.x, r.end.x):
			for z in range(r.position.y, r.end.y):
				grid[z * nx + x] = rooms.size() + 1
	if rooms.is_empty():
		rooms.append(Rect2i(0, 0, nx, nz))
		grid.fill(2)
	var open := {}
	var carve := func(a: Vector2i, b: Vector2i) -> void:
		var c := a
		var x_first := rng.randf() < 0.5
		while c != b:
			var step := Vector2i(signi(b.x - c.x), 0) if (x_first and c.x != b.x) or c.y == b.y else Vector2i(0, signi(b.y - c.y))
			var n := c + step
			if grid[n.y * nx + n.x] == 0:
				grid[n.y * nx + n.x] = 1
			open[_edge(c, n)] = true
			c = n
	var centre := func(r: Rect2i) -> Vector2i: return r.position + Vector2i(r.size.x / 2, r.size.y / 2)
	# Join the rooms: a tree (each new room to the nearest already joined), then a loop or two.
	var joined := [0]
	while joined.size() < rooms.size():
		var best := Vector2i(-1, -1)
		var best_d := 1e9
		for i in rooms.size():
			if joined.has(i):
				continue
			for j: int in joined:
				var dd := float((centre.call(rooms[i]) - centre.call(rooms[j])).length_squared())
				if dd < best_d:
					best_d = dd
					best = Vector2i(i, j)
		carve.call(centre.call(rooms[best.x]), centre.call(rooms[best.y]))
		joined.append(best.x)
	if rooms.size() >= 3:
		for k in rng.randi_range(0, 2):
			carve.call(centre.call(rooms[rng.randi() % rooms.size()]), centre.call(rooms[rng.randi() % rooms.size()]))
	# The way in: from the front edge, straight back to the first room it meets (or the nearest room).
	var front: Rect2i = rooms[0]
	for r: Rect2i in rooms:
		if r.position.y < front.position.y:
			front = r
	var ex := clampi(front.position.x + rng.randi_range(0, front.size.x - 1), 0, nx - 1)
	var entrance := Vector2i(ex, 0)
	if grid[ex] == 0:
		grid[ex] = 1
	carve.call(entrance, Vector2i(ex, front.position.y))
	# A dead end or two off the corridors.
	for k in rng.randi_range(0, 2):
		var halls: Array = []
		for i in grid.size():
			if grid[i] == 1:
				halls.append(Vector2i(i % nx, i / nx))
		if halls.is_empty():
			break
		var c: Vector2i = halls[rng.randi() % halls.size()]
		var dirs := [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
		for step in rng.randi_range(1, 2):
			var dir: Vector2i = dirs[rng.randi() % 4]
			var n := c + dir
			if n.x < 0 or n.y < 0 or n.x >= nx or n.y >= nz or grid[n.y * nx + n.x] != 0:
				break
			grid[n.y * nx + n.x] = 1
			open[_edge(c, n)] = true
			c = n
	# The deepest room from the way in (where the chest is), a courtyard, a room with a stair up.
	var dist := {entrance: 0}
	var queue := [entrance]
	while not queue.is_empty():
		var c: Vector2i = queue.pop_front()
		for dir: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var n := c + dir
			if n.x < 0 or n.y < 0 or n.x >= nx or n.y >= nz or dist.has(n) or grid[n.y * nx + n.x] == 0:
				continue
			var gc: int = grid[c.y * nx + c.x]
			var gn: int = grid[n.y * nx + n.x]
			if (gc >= 2 and gc == gn) or open.has(_edge(c, n)):
				dist[n] = int(dist[c]) + 1
				queue.append(n)
	var deep := 0
	var far := -1
	for i in rooms.size():
		var c: Vector2i = centre.call(rooms[i])
		if int(dist.get(c, -1)) > far:
			far = int(dist.get(c, -1))
			deep = i
	var court := -1
	var stair := -1
	var order: Array = range(rooms.size())
	for i: int in order:
		var r: Rect2i = rooms[i]
		if court < 0 and i != deep and r.size.x * r.size.y >= 4 and rng.randf() < 0.5:
			court = i
		elif stair < 0 and i != court and maxi(r.size.x, r.size.y) >= 2 and rng.randf() < 0.45:
			stair = i
	return {"cell": cell, "nx": nx, "nz": nz, "grid": grid, "rooms": rooms, "open": open, "entrance": entrance,
		"court": court, "deep": deep, "stair": stair}


## The key of the edge between two neighbouring cells.
static func _edge(a: Vector2i, b: Vector2i) -> Vector3i:
	var lo := Vector2i(mini(a.x, b.x), mini(a.y, b.y))
	return Vector3i(lo.x, lo.y, 0 if a.x != b.x else 1)


## The ruin whose ground (x, z) is on, or {}.
static func at(list: Array, x: float, z: float) -> Dictionary:
	for ru: Dictionary in list:
		var p: Vector3 = ru.pos
		if Vector2(p.x - x, p.z - z).length() < float(ru.r):
			return ru
	return {}


## The ground's rise (highest - lowest) over a rectangle half w by half d, turned by yaw.
static func _rise(gen: WorldGen, x: float, z: float, yaw: float, hw: float, hd: float) -> float:
	var lo := 1e9
	var hi := -1e9
	var b := Basis(Vector3.UP, yaw)
	for i in 5:
		for j in 5:
			var p := b * Vector3(lerpf(-hw, hw, i / 4.0), 0, lerpf(-hd, hd, j / 4.0))
			var h := gen.get_height(x + p.x, z + p.z)
			lo = minf(lo, h)
			hi = maxf(hi, h)
	return hi - lo


static func _clear(out: Array, landmarks: Array, x: float, z: float) -> bool:
	for o: Dictionary in out:
		if Vector2(o.pos.x - x, o.pos.z - z).length() < APART:
			return false
	for lm: Dictionary in landmarks:
		if Vector2(lm.pos.x - x, lm.pos.z - z).length() < CLEAR_OF_LANDMARKS:
			return false
	return true


# --- Basements -----------------------------------------------------------------------------------
# Under some ruins (forts, temples: never a lone tower) a cellar dug into the ground, a stair down to it. Only worlds
# made since basements came (Game.world_v >= BASEMENT_V) have them: they're carved out of the ground like the caves
# (pieces added to the cave plan, see VoxelTerrain), and an older save's ground stays as it was.
#
# A basement, in the ruin's own frame (see RuinModels): {centre: Vector2, half: Vector2 (x across, z deep), floor,
# ceil (heights), flight: {top: Vector2, dir: Vector2 (the way down), top_y, steps, inside (the stair runs down inside
# the room, along a wall: else it comes in from outside, through a doorway)}, kinds: [what's in it: "store", "cells",
# "cavein"], tunnel: [from, to] (a rough passage on from a cave-in), or none}.

const BASEMENT_V := 3
const RISE := 0.25
const RUN := 0.28
const ROOM_H := 2.7     ## floor to ceiling
const UNDER := 1.9      ## the ceiling's this far under the lowest ground over the room (a skin of rock over it)
const SHAFT_R := 1.45   ## the stair shaft's carve (its walls are this far out from the flight's middle)


static func dig(gen: WorldGen, ruins: Array) -> void:
	if Game.world_v < BASEMENT_V or gen.caves.is_empty() or not gen.caves.has("segs"):
		return
	if not gen.caves.has("hatches"):
		gen.caves.hatches = []
	for ru: Dictionary in ruins:
		var rng := RandomNumberGenerator.new()
		rng.seed = hash([int(ru.seed), "basement"])
		var style := "fort" if bool(ru.get("fort", false)) else ("tower" if ru.kind == "tower" else RuinModels.temple_style(int(ru.seed)))
		if ru.kind == "temple":
			ru.style = style   # (the builder builds this kind, so the basement fits it)
		if style == "tower" or rng.randf() > 0.8:
			continue
		var frame := Transform3D(Basis(Vector3.UP, float(ru.yaw)), ru.pos)
		var b := _layout(gen, ru, style, frame, rng)
		if b.is_empty():
			continue
		# Clear of the caves (a cellar breaking into a cave would look odd from both sides).
		var clash := false
		var half: Vector2 = b.half
		for i in 3:
			for j in 3:
				var p: Vector2 = (b.centre as Vector2) + Vector2((i - 1) * half.x, (j - 1) * half.y)
				if Caves.void_distance(gen.caves, frame * Vector3(p.x, float(b.floor) + 1.3, p.y)) < 4.0:
					clash = true
		if clash:
			continue
		var kinds: Array = []
		var pick := rng.randf()
		if pick < 0.3:
			kinds = ["store"]
		elif pick < 0.5:
			kinds = ["cells"]
		elif pick < 0.75:
			kinds = ["store", "cells"]
		elif pick < 0.9:
			kinds = ["store", "cavein"]
		else:
			kinds = ["cells", "cavein"]
		b.kinds = kinds
		var pieces := _pieces(b, frame)
		if "cavein" in kinds and rng.randf() < 0.6:
			# A rough passage on through the fallen end, a few metres into the rock.
			var fl: Dictionary = b.flight
			var away: Vector2 = fl.dir if bool(fl.inside) else -(fl.dir as Vector2)
			var c: Vector2 = b.centre
			var from := c + away * (absf(away.x) * half.x + absf(away.y) * half.y)
			var to := from + away.rotated(rng.randf_range(-0.5, 0.5)) * rng.randf_range(4.0, 7.0)
			b.tunnel = [from, to]
			var y := float(b.floor)
			pieces.append([frame * Vector3(from.x, y + 1.0, from.y), frame * Vector3(to.x, y + 1.0, to.y), 1.5, 1.2, 24.0, 28.0,
				frame.origin.y + y - 0.15, frame.origin.y + y - 0.1, Caves.NO_CEILING, Caves.Rock.STONE, Caves.Rock.STONE])
		Caves._add_pieces(gen.caves, pieces)
		var fl: Dictionary = b.flight
		var t2: Vector2 = fl.top
		var b2: Vector2 = (fl.top as Vector2) + (fl.dir as Vector2) * int(fl.steps) * RUN
		var wa := frame * Vector3(t2.x, 0, t2.y)
		var wb := frame * Vector3(b2.x, 0, b2.y)
		gen.caves.hatches.append([Vector2(wa.x, wa.z), Vector2(wb.x, wb.z), SHAFT_R + 0.2])
		ru.basement = b


## Lowest and highest drawn ground over a rectangle of the frame (as RuinModels._ground_span sees it).
static func _span(gen: WorldGen, frame: Transform3D, c: Vector2, hw: float, hd: float) -> Vector2:
	var lo := 1e9
	var hi := -1e9
	var cache := {}
	for i in 7:
		for j in 7:
			var w := frame * Vector3(c.x + lerpf(-hw, hw, i / 6.0), 0, c.y + lerpf(-hd, hd, j / 6.0))
			var h := ChunkGenerator.surface_height(gen, w.x, w.z, cache) - frame.origin.y
			lo = minf(lo, h)
			hi = maxf(hi, h)
	return Vector2(lo, hi)


static func _ground(gen: WorldGen, frame: Transform3D, p: Vector2) -> float:
	var w := frame * Vector3(p.x, 0, p.y)
	return ChunkGenerator.surface_height(gen, w.x, w.z) - frame.origin.y


## Where the room and its stair go, for each kind of ruin (an empty Dictionary: none fits).
static func _layout(gen: WorldGen, ru: Dictionary, style: String, frame: Transform3D, rng: RandomNumberGenerator) -> Dictionary:
	match style:
		"fort":
			# Under the courtyard; the stair down inside it, along one long wall, opening in the yard.
			var span := float(design("tower", int(ru.seed)).span)
			var half := Vector2(clampf(span * 0.42, 3.4, 4.6), clampf(span * 0.3, 2.6, 3.4))
			var sx := 1.0 if rng.randf() < 0.5 else -1.0
			var sz := 1.0 if rng.randf() < 0.5 else -1.0
			return _inside(gen, frame, Vector2.ZERO, half, Vector2(sx, 0), sz, NAN)
		"hall":
			# Under the temple's crypt; the stair down from the crypt's floor, along a side wall.
			var plan: Dictionary = design("temple", int(ru.seed)).plan
			if not RuinModels.hall_has_crypt(plan):
				return {}   # (no crypt to go down from)
			var wide := float(plan.nx) * float(plan.cell)
			var deep := float(plan.nz) * float(plan.cell)
			var crypt_floor := _span(gen, frame, Vector2.ZERO, wide * 0.5 + 1.0, deep * 0.5 + 1.0).y + 0.2
			var half := Vector2(minf(wide * 0.5 - 0.3, 6.0), minf(deep * 0.5 - 0.3, 6.0))
			var sx := 1.0 if rng.randf() < 0.5 else -1.0
			# Down its length, front to back (the stair's middle 1.3 in from the crypt's side wall).
			var b := _inside(gen, frame, Vector2.ZERO, half, Vector2(0, 1), sx, crypt_floor, wide * 0.5 - 1.3)
			if b.is_empty():   # (too short that way: across instead)
				b = _inside(gen, frame, Vector2.ZERO, half, Vector2(sx, 0), -1.0, crypt_floor, deep * 0.5 - 1.3)
			return b
		_:   # an open ruin ("plinth", "complex"): under its platform, the stair coming in from outside at a side
			var dims: Vector2 = ru.size
			var sides := [Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1)]
			var out: Vector2 = sides[rng.randi() % sides.size()]
			var across := Vector2(-out.y, out.x)
			var edge := absf(out.x) * dims.x * 0.5 + absf(out.y) * dims.y * 0.5 + 0.7   # the platform's edge, that way
			var h_out := rng.randf_range(2.8, 3.6)                                       # the room's half depth that way
			var h_across := minf(rng.randf_range(2.6, 3.4), (absf(across.x) * dims.x + absf(across.y) * dims.y) * 0.5)
			var wall := edge - 1.6                                                       # its outer wall, under the platform
			var centre := out * (wall - h_out)
			var half := Vector2(absf(out.x) * h_out + absf(across.x) * h_across, absf(out.y) * h_out + absf(across.y) * h_across)
			var ground := _span(gen, frame, centre, half.x, half.y)
			var ceil_y := ground.x - UNDER
			var floor_y := ceil_y - ROOM_H
			var top := out * (wall + 4.0)
			var steps := 0
			for k in 4:   # (the flight's length and where it starts settle together)
				steps = ceili((_ground(gen, frame, top) - floor_y) / RISE)
				top = out * (wall + steps * RUN)
			if top.length() < edge + 0.6:
				return {}
			return {"centre": centre, "half": half, "floor": floor_y, "ceil": ceil_y,
				"flight": {"top": top, "dir": -out, "top_y": _ground(gen, frame, top), "steps": steps, "inside": false}}


## A room whose stair runs down inside it, along the wall on side `side` (+1/-1) across from `dir` (the way down),
## starting near the room's end. `top_y`: the floor the stair starts from (NAN: the ground there). `line`: how far
## from the room's middle the flight's middle runs (NAN: just inside the wall). Empty if the flight won't fit.
static func _inside(gen: WorldGen, frame: Transform3D, centre: Vector2, half: Vector2, dir: Vector2, side: float, top_y: float, line := NAN) -> Dictionary:
	var across := Vector2(-dir.y, dir.x) * side
	var length := absf(dir.x) * half.x + absf(dir.y) * half.y
	var width := absf(across.x) * half.x + absf(across.y) * half.y
	var off: float = line if not is_nan(line) else width - 0.95
	if off > width - 0.75:
		return {}
	var ground := _span(gen, frame, centre, half.x, half.y)
	var ceil_y := ground.x - UNDER
	var floor_y := ceil_y - ROOM_H
	var top := centre - dir * (length - 0.35) + across * off
	var start_y: float = top_y if not is_nan(top_y) else _ground(gen, frame, top)
	var steps := ceili((start_y - floor_y) / RISE)
	if steps * RUN > length * 2.0 - 1.0:
		return {}
	return {"centre": centre, "half": half, "floor": floor_y, "ceil": ceil_y,
		"flight": {"top": top, "dir": dir, "top_y": start_y, "steps": steps, "inside": true}}


## The cave pieces that carve a basement out of the ground (world space): rows of flat-floored, flat-topped pieces
## filling the room (a little bigger than its walls), and the shaft down the stair.
static func _pieces(b: Dictionary, frame: Transform3D) -> Array:
	var out: Array = []
	var c: Vector2 = b.centre
	var half: Vector2 = b.half
	var y0 := frame.origin.y
	var lo := y0 + float(b.floor) - 0.25
	var hi := y0 + float(b.ceil) + 0.35
	var mid := (lo + hi) * 0.5
	var r := (hi - lo) * 0.5 + 0.6
	var long_x := half.x >= half.y
	var length := half.x if long_x else half.y
	var width := half.y if long_x else half.x
	var rows := maxi(2, ceili(width * 2.0 / 2.3) + 1)
	for i in rows:
		var w := lerpf(-width, width, float(i) / (rows - 1))
		var a2 := Vector2(-length + 0.4, w) if long_x else Vector2(w, -length + 0.4)
		var b2 := Vector2(length - 0.4, w) if long_x else Vector2(w, length - 0.4)
		var a := frame * Vector3(c.x + a2.x, 0, c.y + a2.y)
		var bb := frame * Vector3(c.x + b2.x, 0, c.y + b2.y)
		out.append([Vector3(a.x, mid, a.z), Vector3(bb.x, mid, bb.z), r, r, 20.0, 20.0, lo, lo, hi, Caves.Rock.STONE, Caves.Rock.STONE])
	var fl: Dictionary = b.flight
	var t2: Vector2 = fl.top
	var e2: Vector2 = t2 + (fl.dir as Vector2) * (int(fl.steps) * RUN + 0.3)
	var top_y := y0 + float(fl.top_y)
	var bottom_y := y0 + float(b.floor)
	var ta := frame * Vector3(t2.x, 0, t2.y)
	var tb := frame * Vector3(e2.x, 0, e2.y)
	out.append([Vector3(ta.x, top_y + 1.0, ta.z), Vector3(tb.x, bottom_y + 1.0, tb.z), SHAFT_R, SHAFT_R, 4.0, 16.0,
		top_y - 0.15, bottom_y - 0.25, Caves.NO_CEILING, Caves.Rock.STONE, Caves.Rock.STONE])
	return out
