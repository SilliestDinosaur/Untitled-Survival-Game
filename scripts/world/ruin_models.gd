class_name RuinModels
extends Node3D
## Builds the island's ruins (see Ruins): overgrown temples you go into (a crypt in the base, rooms under a roof, a
## sanctum on top) and watchtowers you climb (a stair inside, floors, a battlemented lookout), each laid out and worn
## down its own way from its seed, so no two are alike. Real stone blocks in courses (not painted-on lines), moss on what faces the
## sky in damp country, rubble round about. One painted mesh each, box colliders for what you can stand on or bump
## into, and a chest (Interact: see GameActions.open_cache).
##
## Built in each ruin's own frame: x across, z back to front (the stair is at -z), y up from the ground at its middle.

const SEEN := 460.0

var _mat: Material
var _box := BoxMesh.new()   ## one unit box, scaled for every block (its arrays are made once)
var _stone := Color(0.66, 0.64, 0.58)
var _moss := Color(0.36, 0.48, 0.24)
var _mossy := 0.0           ## how much moss grows here (damp country) 0..1
var _frame := Transform3D()
var _ground := {}
var _shapes: StaticBody3D
# How this ruin was built (see _look): its material's courses and block lengths, rough or dressed, arched or
# lintelled doorways, round or square columns.
var _course := 0.5
var _blen := Vector2(0.6, 1.15)
var _rough := false
var _arch := false
var _round_cols := true
var _dim := 1.0   ## how much open sky the stones being laid see (their vertex alpha: the painted shader's sky_seen)


func build(list: Array) -> void:
	_mat = ArtStyle.painted({"brush_strength": 0.3, "rim_amount": 0.2})
	for i in list.size():
		var ru: Dictionary = list[i]
		var rng := RandomNumberGenerator.new()
		rng.seed = int(ru.seed) + 7   # (Ruins.dims_of draws from the seed itself)
		var pos: Vector3 = ru.pos
		_frame = Transform3D(Basis(Vector3.UP, float(ru.yaw)), pos)
		_ground = {}
		_look(pos, rng)
		_shapes = StaticBody3D.new()
		_shapes.collision_layer = TerrainChunk.LAYER_SOLID
		_shapes.collision_mask = 0
		_shapes.transform = _frame
		add_child(_shapes)
		var kit := MeshKit.new(int(ru.seed))
		var chest: Transform3D
		if ru.kind == "temple":
			# Mostly an enclosed temple to go into (rooms, a crypt below, a sanctum on the roof); now and then the
			# open ruin of one (walls round courts, no roof left), or an old temple on its plinth.
			var pick := rng.randf()
			if pick < 0.08:
				chest = _temple(kit, ru.size, rng)
			elif pick < 0.22:
				chest = _complex(kit, ru, rng)
			else:
				chest = _temple_hall(kit, ru, rng)
		elif ru.get("fort", false):
			chest = _fort(kit, ru, rng)
		else:
			chest = _watchtower(kit, ru.size, rng)
		_chest(kit, chest, i)
		var mi := MeshInstance3D.new()
		mi.mesh = kit.commit(_mat)
		mi.transform = _frame
		mi.visibility_range_end = SEEN
		add_child(mi)


## The stone and the moss of the country it stands in.
func _look(pos: Vector3, rng: RandomNumberGenerator) -> void:
	var gen: WorldGen = Game.world_gen
	var pal: WorldPalette = Game.palette
	var b := gen.get_biome(pos.x, pos.z)
	match b:
		WorldGen.Biome.DESERT:
			_stone = Color(0.84, 0.7, 0.52)
		WorldGen.Biome.DRYLANDS:
			_stone = Color(0.78, 0.69, 0.56)
		WorldGen.Biome.BADLANDS:
			_stone = pal.badlands_ochre.lerp(Color(0.82, 0.62, 0.5), 0.45)
		WorldGen.Biome.JUNGLE:
			_stone = Color(0.58, 0.6, 0.52)
		WorldGen.Biome.TAIGA, WorldGen.Biome.TUNDRA, WorldGen.Biome.HIGHLANDS:
			_stone = Color(0.6, 0.61, 0.64)
		_:
			_stone = Color(0.68, 0.65, 0.58)
	_stone = _stone.lerp(pal.rock, 0.2).lightened(rng.randf_range(-0.05, 0.05))
	_mossy = {WorldGen.Biome.JUNGLE: 0.9, WorldGen.Biome.FOREST: 0.65, WorldGen.Biome.AUTUMN: 0.5, WorldGen.Biome.TAIGA: 0.5,
		WorldGen.Biome.MEADOW: 0.35, WorldGen.Biome.FUNGAL: 0.6}.get(b, 0.05)
	_moss = Color(0.34, 0.47, 0.22) if b != WorldGen.Biome.FUNGAL else Color(0.42, 0.34, 0.5)
	# What it was built of, and how.
	var dry := b in [WorldGen.Biome.DESERT, WorldGen.Biome.DRYLANDS, WorldGen.Biome.BADLANDS]
	var kinds := ["big", "big", "brick", "ashlar", "rubble"] if dry else ["ashlar", "ashlar", "rubble", "rubble", "big", "brick"]
	var kind: String = kinds[rng.randi() % kinds.size()]
	_rough = false
	match kind:
		"ashlar":   # dressed blocks
			_course = 0.5
			_blen = Vector2(0.6, 1.15)
		"rubble":   # rough stones, roughly coursed
			_course = 0.4
			_blen = Vector2(0.35, 0.75)
			_rough = true
			_stone = _stone.darkened(0.06)
		"big":      # great blocks
			_course = 0.62
			_blen = Vector2(0.95, 1.6)
		"brick":    # brick (mud brick in dry country)
			_course = 0.3
			_blen = Vector2(0.48, 0.62)
			_stone = Color(0.78, 0.62, 0.44) if dry else Color(0.62, 0.36, 0.27)
	_arch = rng.randf() < (0.7 if kind == "brick" else 0.45)
	_round_cols = rng.randf() < 0.6


# --- Helpers ------------------------------------------------------------------------------------

## The drawn ground's height at a point of the ruin's frame, in that frame.
func _gy(x: float, z: float) -> float:
	var w := _frame * Vector3(x, 0, z)
	return ChunkGenerator.surface_height(Game.world_gen, w.x, w.z, _ground) - _frame.origin.y


## Lowest and highest ground over a rectangle (half w by half d) of the frame.
func _ground_span(hw: float, hd: float, c := Vector2.ZERO) -> Vector2:
	var lo := 1e9
	var hi := -1e9
	for i in 7:
		for j in 7:
			var h := _gy(c.x + lerpf(-hw, hw, i / 6.0), c.y + lerpf(-hd, hd, j / 6.0))
			lo = minf(lo, h)
			hi = maxf(hi, h)
	return Vector2(lo, hi)


## A stone block: size, placed by xf (in the frame), its top mossy by `moss` (fading down its sides).
func _block(kit: MeshKit, size: Vector3, xf: Transform3D, col: Color, moss := 0.0) -> void:
	var c := col
	var top := col.lerp(_moss, clampf(moss, 0.0, 0.85))
	c.a = _dim
	top.a = _dim
	# (The colour is asked for at each corner already placed: its top corners are the ones above the middle.)
	var mid_y := xf.origin.y
	kit.add_primitive(_box, Transform3D(xf.basis.scaled_local(size), xf.origin), c, 0.0, 0.05, null,
		func(p: Vector3) -> Color: return top if p.y > mid_y + 0.01 else c)


## A stone's colour: the stone, a little lighter or darker block by block.
func _shade(rng: RandomNumberGenerator) -> Color:
	return _stone.lightened(rng.randf_range(-0.09, 0.07))


func _solid(size: Vector3, xf: Transform3D) -> void:
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	cs.shape = shape
	cs.transform = xf
	_shapes.add_child(cs)


## Fallen blocks lying about: on the ground (or a deck at `on_y`), half sunk and tipped.
func _rubble(kit: MeshKit, rng: RandomNumberGenerator, center: Vector2, spread: float, count: int, on_y := NAN) -> void:
	for i in count:
		var a := rng.randf() * TAU
		var d := rng.randf_range(0.3, 1.0) * spread
		var p := center + Vector2(cos(a), sin(a)) * d
		var s := Vector3(rng.randf_range(0.35, 0.8), rng.randf_range(0.25, 0.45), rng.randf_range(0.3, 0.6))
		var y: float = on_y if not is_nan(on_y) else _gy(p.x, p.y)
		var b := Basis(Vector3.UP, rng.randf() * TAU) * Basis(Vector3(rng.randf() - 0.5, 0, rng.randf() - 0.5).normalized(), rng.randf_range(0.05, 0.35))
		_block(kit, s, Transform3D(b, Vector3(p.x, y + s.y * 0.3, p.y)), _shade(rng).darkened(0.05), _mossy * 0.6)


## A column standing on `foot` (frame), `height` tall if whole: a base, a slightly swelling shaft in drums, a
## capital. Broken (`left` < 1) it stops at that share with a ragged drum; its fallen drums lie beside it.
func _column(kit: MeshKit, rng: RandomNumberGenerator, foot: Vector3, radius: float, height: float, left: float, fall_on_y: float) -> bool:
	var col := _shade(rng)
	_block(kit, Vector3(radius * 2.5, 0.28, radius * 2.5), Transform3D(Basis(), foot + Vector3(0, 0.14, 0)), col.darkened(0.04), _mossy * 0.5)
	if left <= 0.0:
		return false
	var shaft_h := (height - 0.28 - 0.32) * left
	var drums := maxi(1, roundi(shaft_h / 0.9))
	var y := foot.y + 0.28
	var tilt := Vector3(rng.randf_range(-0.04, 0.04), 0, rng.randf_range(-0.04, 0.04)) * (1.0 - left)
	for d in drums:
		var h := shaft_h / drums
		var t0 := (y - foot.y) / height
		var r0 := radius * (1.0 + 0.06 * sin(t0 * PI))
		var r1 := radius * (1.0 + 0.06 * sin(minf(t0 + h / height, 1.0) * PI))
		var at := foot + Vector3(0, y - foot.y, 0) + tilt * (y - foot.y)
		# (A hair narrower at each drum's ends, so drums read as stacked stones, and no two faces meet flush.)
		if _round_cols:
			kit.add_primitive(MeshKit.cylinder(r1 * 0.97, r0 * 0.97, h - 0.02, 12), Transform3D(Basis(), at + Vector3(0, h * 0.5, 0)),
				col.lightened(rng.randf_range(-0.04, 0.04)), 0.0, 0.05, null,
				func(p: Vector3) -> Color: return col.lerp(_moss, _mossy * 0.5) if p.y > h * 0.3 and d == drums - 1 and left < 1.0 else col)
		else:   # a square pier of stacked blocks
			_block(kit, Vector3(r0 * 1.85, h - 0.02, r0 * 1.85), Transform3D(Basis(Vector3.UP, rng.randf_range(-0.03, 0.03)), at + Vector3(0, h * 0.5, 0)),
				col.lightened(rng.randf_range(-0.04, 0.04)), _mossy * 0.5 if d == drums - 1 and left < 1.0 else 0.0)
		y += h
	var whole := left >= 1.0
	if whole:   # the capital: a square slab on a round collar
		_block(kit, Vector3(radius * 2.7, 0.3, radius * 2.7), Transform3D(Basis(), foot + Vector3(0, height - 0.15, 0)), col.lightened(0.03), _mossy)
	else:
		# Its fallen drums, lying where they rolled.
		for k in rng.randi_range(1, 2):
			var a := rng.randf() * TAU
			var p := foot + Vector3(cos(a), 0, sin(a)) * rng.randf_range(1.2, 2.6)
			var py: float = fall_on_y if not is_nan(fall_on_y) else _gy(p.x, p.z)
			var lie := Transform3D(Basis(Vector3.UP, rng.randf() * TAU) * Basis(Vector3.BACK, PI * 0.5), Vector3(p.x, py + radius * 0.8, p.z))
			if _round_cols:
				kit.add_primitive(MeshKit.cylinder(radius * 0.95, radius * 0.95, 0.85, 12), lie, col.darkened(0.04), 0.0, 0.05)
			else:
				_block(kit, Vector3(radius * 1.8, 0.85, radius * 1.8), lie, col.darkened(0.04))
	_solid(Vector3(radius * 1.8, y - foot.y + (0.3 if whole else 0.0), radius * 1.8), Transform3D(Basis(), foot + Vector3(0, (y - foot.y) * 0.5, 0)))
	return whole


## A wall of coursed blocks from a to b (frame xz), standing on `base_y`, up to `height` but ruined along its top
## (some stretches lower, a few gaps; `wear` 0 keeps it whole), with `openings` ([from, to] metres along it, up to
## `open_h`, or [from, to, height] of their own) left open: a lintel over them, or an arch (see _arch). Returns how
## high it still stands at its lowest (above base_y), for roofs.
func _wall(kit: MeshKit, rng: RandomNumberGenerator, a: Vector2, b: Vector2, base_y: float, height: float, thick: float,
		openings: Array, open_h := 2.2, wear := 1.0) -> float:
	var length := a.distance_to(b)
	if length < 0.2:
		return 0.0
	var dir := (b - a) / length
	var basis := Basis(Vector3.UP, -atan2(dir.y, dir.x))
	var course := _course
	var courses := maxi(1, roundi(height / course))
	# The ruined top: how many courses still stand at each metre along it (smooth dips, the odd deep gap).
	var ph := rng.randf() * TAU
	var keep := func(s: float) -> int:
		var v := lerpf(1.0, 0.72 + 0.28 * sin(s * 0.9 + ph) + 0.15 * sin(s * 2.3 - ph * 1.7), wear)
		return clampi(roundi(courses * clampf(v, 0.15, 1.0)), 1, courses)
	var oh := func(o: Array) -> float: return float(o[2]) if o.size() > 2 else open_h
	for row in courses:
		var y0 := base_y + row * course
		var s := -rng.randf_range(_blen.x * 0.2, _blen.x * 0.7) if row % 2 == 1 else 0.0
		while s < length - 0.05:
			var s0 := maxf(s, 0.0)
			var s1 := minf(s0 + rng.randf_range(_blen.x, _blen.y), length)
			if length - s1 < _blen.x * 0.5:
				s1 = length
			s = s1
			var mid := (s0 + s1) * 0.5
			if row >= keep.call(mid):
				continue
			var open := false
			for o: Array in openings:
				var h_o: float = oh.call(o)
				if s1 > float(o[0]) and s0 < float(o[1]) and y0 < base_y + h_o:
					open = true
				elif _arch and h_o < 50.0:
					# Under the arch's curve: left out too (its voussoirs go there).
					var rr := (float(o[1]) - float(o[0])) * 0.5 + 0.05
					var dx := absf(mid - (float(o[0]) + float(o[1])) * 0.5)
					if dx < rr and y0 < base_y + h_o + sqrt(rr * rr - dx * dx) + 0.2:
						open = true
			if open:
				continue
			var top_row: bool = row == keep.call(mid) - 1
			var lift := rng.randf_range(-0.03, 0.03) if top_row else 0.0   # top stones a touch askew
			var p := a + dir * mid
			var turn := lift * 2.0 + (rng.randf_range(-0.05, 0.05) if _rough else 0.0)
			var depth := thick + (rng.randf_range(-0.06, 0.08) if _rough else 0.0)
			var xf := Transform3D(basis * Basis(Vector3.UP, turn), Vector3(p.x, y0 + course * 0.5 + lift, p.y))
			_block(kit, Vector3(s1 - s0 - 0.03, course - 0.02, depth), xf, _shade(rng), _mossy if top_row else 0.0)
	# Over the openings, if the wall still stands that high there: a lintel, or an arch of wedge stones.
	for o: Array in openings:
		var h_o: float = oh.call(o)
		if h_o > 50.0:
			continue   # a breach: open to the top
		var mid := (float(o[0]) + float(o[1])) * 0.5
		var p := a + dir * mid
		if _arch:
			var rr := (float(o[1]) - float(o[0])) * 0.5 + 0.05
			if keep.call(mid) * course > h_o + rr + 0.3:
				var n := 7
				for k in n:
					var th := PI * (k + 0.5) / n
					var at := p + dir * cos(th) * (rr + 0.17)
					var xf := Transform3D(basis * Basis(Vector3.BACK, th + PI * 0.5), Vector3(at.x, base_y + h_o + sin(th) * (rr + 0.17), at.y))
					_block(kit, Vector3(PI * rr / n * 1.12, 0.34, thick + 0.05), xf, _shade(rng).darkened(0.04), _mossy * 0.3)
		elif keep.call(mid) * course > h_o + course * 0.5:
			_block(kit, Vector3(float(o[1]) - float(o[0]) + 0.6, course * 0.8, thick + 0.04), Transform3D(basis, Vector3(p.x, base_y + h_o + course * 0.4, p.y)), _shade(rng).darkened(0.05), _mossy * 0.4)
	# Colliders: one box a metre along, as high as the wall stands there (none in the openings).
	var s2 := 0.0
	while s2 < length - 0.01:
		var e := minf(s2 + 1.0, length)
		var mid := (s2 + e) * 0.5
		var inside := -1.0
		for o: Array in openings:
			if mid > float(o[0]) and mid < float(o[1]):
				inside = oh.call(o)
		var h: float = keep.call(mid) * course
		var p := a + dir * mid
		if inside >= 0.0:
			if h > inside + course:
				_solid(Vector3(e - s2, h - inside, thick), Transform3D(basis, Vector3(p.x, base_y + inside + (h - inside) * 0.5, p.y)))
		else:
			_solid(Vector3(e - s2, h, thick), Transform3D(basis, Vector3(p.x, base_y + h * 0.5, p.y)))
		s2 = e
	var lowest := float(courses)
	var t := 0.0
	while t <= length:
		lowest = minf(lowest, keep.call(t))
		t += 0.5
	return lowest * course


# --- Temples ------------------------------------------------------------------------------------

## An old temple on a stepped plinth. Returns where its chest stands (frame).
func _temple(kit: MeshKit, dims: Vector2, rng: RandomNumberGenerator) -> Transform3D:
	var gen: WorldGen = Game.world_gen
	var w := _frame.origin
	var biome := gen.get_biome(w.x, w.z)
	var styles := ["colonnade", "colonnade", "hall", "tholos"]
	if biome in [WorldGen.Biome.JUNGLE, WorldGen.Biome.DESERT, WorldGen.Biome.DRYLANDS, WorldGen.Biome.BADLANDS]:
		styles += ["stepped", "stepped", "stepped"]
	var style: String = styles[rng.randi() % styles.size()]
	var hw := dims.x * 0.5
	var hd := dims.y * 0.5
	var span := _ground_span(hw, hd)
	var tiers := rng.randi_range(1, 3) if style != "stepped" else rng.randi_range(3, 5)
	var tier_h := rng.randf_range(0.5, 0.75)
	var inset := rng.randf_range(0.7, 1.1) if style != "stepped" else rng.randf_range(1.1, 1.5)
	tiers = mini(tiers, int((minf(hw, hd) - 3.0) / inset) + 1)   # the top keeps room to stand things on
	var foot := span.x - 0.5
	var top0 := span.y + tier_h
	# The plinth: tier on tier, each a core with a kerb of blocks round its edge, a little worn.
	for t in tiers:
		var tw := hw - t * inset
		var td := hd - t * inset
		var top := top0 + t * tier_h
		var bottom := foot if t == 0 else top - tier_h - 0.1
		var core := _stone.darkened(0.16)
		_block(kit, Vector3(tw * 2.0 - 0.3, top - bottom, td * 2.0 - 0.3), Transform3D(Basis(), Vector3(0, (top + bottom) * 0.5, 0)), core, _mossy * 0.3)
		_solid(Vector3(tw * 2.0, top - bottom, td * 2.0), Transform3D(Basis(), Vector3(0, (top + bottom) * 0.5, 0)))
		for side in 4:
			var along := tw if side % 2 == 0 else td
			var across := td if side % 2 == 0 else tw
			var s := -along
			while s < along - 0.05:
				var e := minf(s + rng.randf_range(0.8, 1.4), along)
				if along - e < 0.4:
					e = along
				var mid := (s + e) * 0.5
				s = e
				if rng.randf() < 0.08:
					continue   # a block gone
				var h := minf(tier_h + (0.5 if t == 0 else 0.0), top - bottom)
				var p := Vector3(mid, top - h * 0.5 + 0.03, -across + 0.2) if side % 2 == 0 else Vector3(-across + 0.2, top - h * 0.5 + 0.03, mid)
				if side >= 2:
					p = Vector3(-p.x, p.y, -p.z)
				var size := Vector3(e - (mid * 2.0 - e) - 0.04, h, 0.46) if side % 2 == 0 else Vector3(0.46, h, e - (mid * 2.0 - e) - 0.04)
				var nudge := Vector3(rng.randf_range(-0.03, 0.03), 0, rng.randf_range(-0.03, 0.03))
				_block(kit, size, Transform3D(Basis(Vector3.UP, rng.randf_range(-0.02, 0.02)), p + nudge), _shade(rng), _mossy)
	var deck_t := tiers - 1
	var dw := hw - deck_t * inset
	var dd := hd - deck_t * inset
	var deck_y := top0 + deck_t * tier_h
	# Paving on the deck, some slabs lifted or gone (the core shows dark between).
	for i in int((dw * 2.0 - 0.8) / 1.1):
		for j in int((dd * 2.0 - 0.8) / 1.1):
			if rng.randf() < 0.15:
				continue
			var p := Vector3(-dw + 0.4 + 0.55 + i * 1.1, deck_y + 0.04, -dd + 0.4 + 0.55 + j * 1.1)
			var heave := rng.randf_range(0.0, 0.06) if rng.randf() < 0.2 else 0.0
			_block(kit, Vector3(1.04, 0.08 + heave, 1.04), Transform3D(Basis(Vector3.UP, rng.randf_range(-0.03, 0.03)), p + Vector3(0, heave * 0.5, 0)), _stone.lightened(rng.randf_range(-0.05, 0.08)), _mossy * rng.randf_range(0.2, 0.8))
	# The stair up the front (-z), from the ground to the deck, in steps you walk up.
	var sw := clampf(dw * 0.7, 2.2, 4.5)
	var front := -hd
	var ground_y := _gy(0.0, front - 1.0)
	var rise := 0.27
	var steps := ceili((deck_y - ground_y) / rise)
	var run := 0.42
	for k in steps:
		# The last step meets the deck's front edge; the ones before it run out over the lower tiers and down onto
		# the ground in front (where they're buried in a tier, they're hidden in it).
		var top_y := minf(ground_y + (k + 1) * rise, deck_y)
		var z := -dd - (steps - 1 - k + 0.5) * run
		var bottom := minf(_gy(-sw * 0.5, z), _gy(sw * 0.5, z)) - 0.3
		var xf := Transform3D(Basis(), Vector3(0, (top_y + bottom) * 0.5, z))
		_block(kit, Vector3(sw - (0.06 if k % 2 == 0 else 0.0), top_y - bottom, run + 0.01), xf, _shade(rng), _mossy * 0.7)
		_solid(Vector3(sw, top_y - bottom, run + 0.01), xf)
	# What stands on the deck.
	var chest := Transform3D(Basis(), Vector3(0, deck_y + 0.08, dd - 3.0))
	match style:
		"colonnade":
			_colonnade(kit, rng, dw - 0.9, dd - 0.9, deck_y + 0.08)
			if rng.randf() < 0.55:   # a shrine within: walls round the back half, a doorway in its front
				var cw := dw * 0.5
				var z0 := -dd * 0.05
				var z1 := dd - 2.4
				var h := rng.randf_range(2.6, 3.6)
				_wall(kit, rng, Vector2(-cw, z0), Vector2(-cw, z1), deck_y + 0.08, h, 0.6, [])
				_wall(kit, rng, Vector2(cw, z1), Vector2(cw, z0), deck_y + 0.08, h, 0.6, [])
				_wall(kit, rng, Vector2(-cw, z1), Vector2(cw, z1), deck_y + 0.08, h, 0.6, [])
				var door := rng.randf_range(1.2, 1.8)
				_wall(kit, rng, Vector2(-cw, z0), Vector2(cw, z0), deck_y + 0.08, h, 0.6, [[cw - door * 0.5, cw + door * 0.5]])
				chest = Transform3D(Basis(), Vector3(0, deck_y + 0.08, (z0 + z1) * 0.5 + 0.6))
		"hall":
			var h := rng.randf_range(3.0, 4.2)
			var wx := dw - 0.6
			# Long walls with windows, a back wall; the front open between two columns.
			var win: Array = []
			var n := int((dd * 2.0 - 2.0) / 3.0)
			for k in n:
				var c := 1.5 + k * 3.0 + 1.0
				win.append([c - 0.4, c + 0.4])
			_wall(kit, rng, Vector2(-wx, -dd + 0.6), Vector2(-wx, dd - 0.6), deck_y + 0.08, h, 0.6, win, 2.0)
			_wall(kit, rng, Vector2(wx, dd - 0.6), Vector2(wx, -dd + 0.6), deck_y + 0.08, h, 0.6, win, 2.0)
			_wall(kit, rng, Vector2(-wx, dd - 0.6), Vector2(wx, dd - 0.6), deck_y + 0.08, h, 0.6, [])
			for sx in [-1.0, 1.0]:
				_column(kit, rng, Vector3(sx * wx * 0.45, deck_y + 0.08, -dd + 1.0), 0.36, h + 0.4, 1.0 if rng.randf() < 0.6 else rng.randf_range(0.3, 0.8), deck_y + 0.08)
			# A row of columns down the middle, most fallen.
			for k in int(dd * 2.0 / 3.5):
				var z := -dd + 2.5 + k * 3.5
				if z > dd - 3.0:
					break
				_column(kit, rng, Vector3(0, deck_y + 0.08, z), 0.3, h + 0.2, rng.randf_range(0.0, 0.7), deck_y + 0.08)
			chest = Transform3D(Basis(), Vector3(wx * 0.5, deck_y + 0.08, dd - 3.0))   # (off the middle row)
		"tholos":
			var ring := minf(dw, dd) - 1.0
			var n := rng.randi_range(8, 12)
			var whole: Array = []
			for k in n:
				var a := TAU * k / n
				var left := 1.0 if rng.randf() < 0.5 else rng.randf_range(0.0, 0.8)
				whole.append(_column(kit, rng, Vector3(cos(a) * ring, deck_y + 0.08, sin(a) * ring), 0.32, 4.2, left, deck_y + 0.08))
			for k in n:   # a curved lintel between two whole neighbours
				if whole[k] and whole[(k + 1) % n] and rng.randf() < 0.7:
					var a := TAU * (k + 0.5) / n
					var len := 2.0 * ring * sin(PI / n) + 0.7
					_block(kit, Vector3(len, 0.45, 0.6), Transform3D(Basis(Vector3.UP, -a + PI * 0.5), Vector3(cos(a) * ring * cos(PI / n), deck_y + 0.08 + 4.2 + 0.22, sin(a) * ring * cos(PI / n))), _shade(rng), _mossy)
			chest = Transform3D(Basis(), Vector3(0, deck_y + 0.08, 0.6))
		"stepped":
			# A small shrine on top: four short piers and the remains of a roof slab.
			var sh := minf(dw, dd) * 0.45
			var ph := rng.randf_range(1.8, 2.4)
			for sx in [-1.0, 1.0]:
				for sz in [-1.0, 1.0]:
					var left := 1.0 if rng.randf() < 0.65 else rng.randf_range(0.3, 0.8)
					_block(kit, Vector3(0.7, ph * left, 0.7), Transform3D(Basis(), Vector3(sx * sh, deck_y + 0.08 + ph * left * 0.5, sz * sh)), _shade(rng), _mossy)
					_solid(Vector3(0.7, ph * left, 0.7), Transform3D(Basis(), Vector3(sx * sh, deck_y + 0.08 + ph * left * 0.5, sz * sh)))
			if rng.randf() < 0.6:
				_block(kit, Vector3(sh * 2.0 + 1.0, 0.4, sh * 1.2), Transform3D(Basis(Vector3.RIGHT, rng.randf_range(0.0, 0.12)), Vector3(0, deck_y + 0.08 + ph + 0.2, sh * 0.4)), _shade(rng), _mossy)
			chest = Transform3D(Basis(), Vector3(0, deck_y + 0.08, 0.0))
	# The altar the chest stands before, and the rubble that's come off it all.
	var altar := chest.origin + Vector3(0, 0, 1.0)
	_block(kit, Vector3(1.8, 0.9, 0.9), Transform3D(Basis(), altar + Vector3(0, 0.45, 0)), _stone.lightened(0.05), _mossy * 0.8)
	_solid(Vector3(1.8, 0.9, 0.9), Transform3D(Basis(), altar + Vector3(0, 0.45, 0)))
	_rubble(kit, rng, Vector2.ZERO, maxf(hw, hd) + 3.0, rng.randi_range(10, 18))
	_rubble(kit, rng, Vector2.ZERO, minf(dw, dd) - 0.5, rng.randi_range(3, 7), deck_y + 0.08)
	return chest


## Columns round the deck's edge (half widths cw, cd), most broken; lintels left where two still stand side by side.
func _colonnade(kit: MeshKit, rng: RandomNumberGenerator, cw: float, cd: float, y: float) -> void:
	var spacing := rng.randf_range(2.3, 3.0)
	var height := rng.randf_range(3.6, 5.2)
	var radius := rng.randf_range(0.28, 0.4)
	var nx := maxi(2, roundi(cw * 2.0 / spacing) + 1)
	var nz := maxi(2, roundi(cd * 2.0 / spacing) + 1)
	var spots: Array = []   # round the rectangle, in order
	for i in nx:
		spots.append(Vector3(lerpf(-cw, cw, float(i) / (nx - 1)), y, -cd))
	for j in range(1, nz):
		spots.append(Vector3(cw, y, lerpf(-cd, cd, float(j) / (nz - 1))))
	for i in range(nx - 2, -1, -1):
		spots.append(Vector3(lerpf(-cw, cw, float(i) / (nx - 1)), y, cd))
	for j in range(nz - 2, 0, -1):
		spots.append(Vector3(-cw, y, lerpf(-cd, cd, float(j) / (nz - 1))))
	var whole: Array = []
	for p: Vector3 in spots:
		var roll := rng.randf()
		var left := 1.0 if roll < 0.45 else (rng.randf_range(0.2, 0.85) if roll < 0.85 else (0.08 if roll < 0.93 else 0.0))
		if absf(p.x) < 1.6 and p.z < 0.0 and left > 0.0 and left < 1.0:
			left = 1.0 if rng.randf() < 0.5 else left   # the entrance tends to stand
		whole.append(_column(kit, rng, p, radius, height, left, y))
	for k in spots.size():
		var k2 := (k + 1) % spots.size()
		if whole[k] and whole[k2] and rng.randf() < 0.65:
			var a: Vector3 = spots[k]
			var b: Vector3 = spots[k2]
			var mid := (a + b) * 0.5
			var d := b - a
			_block(kit, Vector3(d.length() + radius * 2.4, 0.5, radius * 2.4), Transform3D(Basis(Vector3.UP, -atan2(d.z, d.x)), mid + Vector3(0, height + 0.25, 0)), _shade(rng), _mossy)


# --- Walk-in complexes ---------------------------------------------------------------------------

## A ruined complex you walk into (its floor plan: see Ruins._floor_plan): on a low platform, rooms of different
## sizes behind walls with doorways, corridors (some still roofed, dark inside), sometimes a courtyard ringed with
## columns, sometimes a stair up to a roof terrace; columns in the big rooms, rubble everywhere. Returns where its
## chest stands: in the room furthest from the way in, or up on the terrace.
func _complex(kit: MeshKit, ru: Dictionary, rng: RandomNumberGenerator) -> Transform3D:
	var plan: Dictionary = Ruins.design("temple", int(ru.seed)).plan
	var cell: float = plan.cell
	var nx: int = plan.nx
	var nz: int = plan.nz
	var grid: Array = plan.grid
	var rooms: Array = plan.rooms
	var open: Dictionary = plan.open
	var entrance: Vector2i = plan.entrance
	var court: int = plan.court
	var stair_room: int = plan.stair
	var wide := nx * cell
	var deep := nz * cell
	var hw := wide * 0.5 + 1.0
	var hd := deep * 0.5 + 1.0
	var span := _ground_span(hw, hd)
	var floor_y := span.y + rng.randf_range(0.3, 0.8)
	var wall_h := rng.randf_range(2.8, 4.4)
	var thick := rng.randf_range(0.5, 0.75)
	var door_w := rng.randf_range(1.2, 1.7)
	var door_h := minf(wall_h - 0.7, rng.randf_range(2.1, 2.5))
	var wear := rng.randf_range(0.45, 1.0)
	var occ := func(i: int, j: int) -> int:
		return 0 if i < 0 or j < 0 or i >= nx or j >= nz else int(grid[j * nx + i])
	var at := func(i: float, j: float) -> Vector2: return Vector2(-wide * 0.5 + i * cell, -deep * 0.5 + j * cell)   # grid point (corner) i, j
	# The platform it all stands on, and the steps up to its way in.
	_plinth(kit, rng, hw, hd, floor_y, span.x - 0.5)
	var door_x: float = (at.call(entrance.x + 0.5, 0) as Vector2).x
	_steps(kit, rng, Vector2(door_x, -hd), Vector2(0, -1), door_w + 1.0, floor_y)
	# Floors: flagstones in the rooms and corridors (some gone), sparser in the courtyard and out in the open.
	for j in nz:
		for i in nx:
			var g: int = occ.call(i, j)
			var keep := 0.85 if g >= 1 and g != court + 2 else 0.45
			var c: Vector2 = at.call(i + 0.5, j + 0.5)
			for a in 2:
				for b in 2:
					if rng.randf() > keep:
						continue
					var p := c + Vector2((a - 0.5) * cell * 0.5, (b - 0.5) * cell * 0.5)
					_block(kit, Vector3(cell * 0.5 - 0.06, 0.08, cell * 0.5 - 0.06), Transform3D(Basis(Vector3.UP, rng.randf_range(-0.03, 0.03)), Vector3(p.x, floor_y + 0.04, p.y)),
						_stone.lightened(rng.randf_range(-0.04, 0.09)), _mossy * rng.randf_range(0.2, 0.9))
	# The walls, edge by edge of the grid: round the outside of what's built, between rooms and corridors, with
	# doorways where the plan goes through. The stair room's walls stand whole (its terrace rests on them).
	var tops := {}   # edge key -> how high its wall still stands
	var walls_at := {}   # grid point -> walls meeting there (for the piers)
	var stair_rect: Rect2i = rooms[stair_room] if stair_room >= 0 else Rect2i()
	for axis in 2:
		for j in (nz if axis == 0 else nz + 1):
			for i in (nx + 1 if axis == 0 else nx):
				var a := Vector2i(i - 1, j) if axis == 0 else Vector2i(i, j - 1)
				var b := Vector2i(i, j)
				var ga: int = occ.call(a.x, a.y)
				var gb: int = occ.call(b.x, b.y)
				if ga == 0 and gb == 0:
					continue
				if ga == gb and ga >= 2:
					continue   # inside one room
				var key := Vector3i(mini(a.x, b.x), mini(a.y, b.y), axis)
				var court_edge := (ga == court + 2 or gb == court + 2) and (ga == 0 or gb == 0)
				if court_edge:
					continue   # the courtyard's open side: columns instead (below)
				var through := open.has(key)
				if ga == 1 and gb == 1 and through:
					continue   # along a corridor
				var outside := ga == 0 or gb == 0
				var door := through or (axis == 1 and j == 0 and i == entrance.x)
				var p0: Vector2 = at.call(i, j)
				var p1: Vector2 = at.call(i, j + 1) if axis == 0 else at.call(i + 1, j)
				var dir := (p1 - p0).normalized()
				var q0 := p0 + dir * thick * 0.5
				var q1 := p1 - dir * thick * 0.5
				var len := q0.distance_to(q1)
				var ops: Array = [[len * 0.5 - door_w * 0.5, len * 0.5 + door_w * 0.5]] if door else []
				var by_stairs := stair_room >= 0 and (ga == stair_room + 2 or gb == stair_room + 2)
				var h := wall_h if outside or by_stairs else wall_h * rng.randf_range(0.85, 1.0)
				tops[key] = _wall(kit, rng, q0, q1, floor_y + 0.08, h, thick, ops, door_h, 0.0 if by_stairs else wear)
				for v: Vector2i in [Vector2i(i, j), Vector2i(i, j + 1) if axis == 0 else Vector2i(i + 1, j)]:
					walls_at[v] = minf(float(walls_at.get(v, 99.0)), float(tops[key]))
	# Piers where walls meet, hiding the joints.
	for v: Vector2i in walls_at:
		var p: Vector2 = at.call(v.x, v.y)
		var h := minf(float(walls_at[v]) + 0.2, wall_h + 0.2)
		_block(kit, Vector3(thick + 0.16, h, thick + 0.16), Transform3D(Basis(), Vector3(p.x, floor_y + 0.08 + h * 0.5, p.y)), _shade(rng).darkened(0.05), _mossy)
		_solid(Vector3(thick + 0.16, h, thick + 0.16), Transform3D(Basis(), Vector3(p.x, floor_y + 0.08 + h * 0.5, p.y)))
	# Roofs: slabs still lying over some corridor cells, where both walls along them stand high enough.
	for j in nz:
		for i in nx:
			if occ.call(i, j) != 1 or rng.randf() > 0.55:
				continue
			var pair := [Vector3i(i, j, 0), Vector3i(i + 1, j, 0)]
			if not (tops.has(pair[0]) and tops.has(pair[1])):
				pair = [Vector3i(i, j, 1), Vector3i(i, j + 1, 1)]
			if not (tops.has(pair[0]) and tops.has(pair[1])):
				continue
			var top := minf(float(tops[pair[0]]), float(tops[pair[1]]))
			if top < door_h + 0.4:
				continue
			var c: Vector2 = at.call(i + 0.5, j + 0.5)
			var xf := Transform3D(Basis(Vector3.UP, rng.randf_range(-0.02, 0.02)), Vector3(c.x, floor_y + 0.08 + top + 0.15, c.y))
			_block(kit, Vector3(cell + thick * 0.6, 0.3, cell + thick * 0.6), xf, _shade(rng), _mossy)
			_solid(Vector3(cell + thick * 0.6, 0.3, cell + thick * 0.6), xf)
	# Columns: rows down the big rooms; round the courtyard's open side.
	var col_r := rng.randf_range(0.26, 0.36)
	for ri in rooms.size():
		var r: Rect2i = rooms[ri]
		if ri == court:
			for j in range(r.position.y, r.end.y + 1):
				for i in range(r.position.x, r.end.x + 1):
					if i > r.position.x and i < r.end.x and j > r.position.y and j < r.end.y:
						continue   # (its middle stays open)
					var p: Vector2 = at.call(i, j)
					var inset := (Vector2(r.position + r.end) * 0.5 - Vector2(i, j)).sign() * 0.6
					p += inset
					_column(kit, rng, Vector3(p.x, floor_y + 0.08, p.y), col_r, wall_h + 0.3, 1.0 if rng.randf() < 0.45 else rng.randf_range(0.15, 0.85), floor_y + 0.08)
			if rng.randf() < 0.6:   # a basin in the middle
				var c: Vector2 = at.call((r.position.x + r.end.x) * 0.5, (r.position.y + r.end.y) * 0.5)
				for k in 8:
					var a := TAU * k / 8.0
					_block(kit, Vector3(0.45, 0.55, 0.62), Transform3D(Basis(Vector3.UP, -a), Vector3(c.x + cos(a) * 1.0, floor_y + 0.35, c.y + sin(a) * 1.0)), _shade(rng), _mossy)
				_solid(Vector3(2.4, 0.6, 2.4), Transform3D(Basis(), Vector3(c.x, floor_y + 0.35, c.y)))
		elif ri != stair_room and r.size.x >= 2 and r.size.y >= 2:
			for j in range(r.position.y + 1, r.end.y):
				for i in range(r.position.x + 1, r.end.x):
					var p: Vector2 = at.call(i, j)
					_column(kit, rng, Vector3(p.x, floor_y + 0.08, p.y), col_r, wall_h, 1.0 if rng.randf() < 0.5 else rng.randf_range(0.0, 0.8), floor_y + 0.08)
	# The chest: in the room furthest from the way in, before an altar; or up on the terrace.
	var deep_r: Rect2i = rooms[plan.deep]
	var dc: Vector2 = at.call((deep_r.position.x + deep_r.end.x) * 0.5, (deep_r.position.y + deep_r.end.y) * 0.5)
	var chest := Transform3D(Basis(), Vector3(dc.x, floor_y + 0.08, dc.y - 0.5))
	if stair_room >= 0:
		var up := _terrace(kit, rng, stair_rect, at, cell, thick, floor_y + 0.08, roundi(wall_h / _course) * _course)
		if plan.deep == stair_room or rng.randf() < 0.5:
			chest = up
	if chest.origin.y < floor_y + 1.0:
		var altar := chest.origin + Vector3(0, 0, 1.0)
		_block(kit, Vector3(1.6, 0.85, 0.8), Transform3D(Basis(), altar + Vector3(0, 0.42, 0)), _stone.lightened(0.05), _mossy * 0.8)
		_solid(Vector3(1.6, 0.85, 0.8), Transform3D(Basis(), altar + Vector3(0, 0.42, 0)))
	_rubble(kit, rng, Vector2.ZERO, maxf(hw, hd) + 3.0, rng.randi_range(10, 20))
	_rubble(kit, rng, Vector2.ZERO, minf(hw, hd) - 1.0, rng.randi_range(6, 14), floor_y + 0.08)
	return chest


## A stair room's roof terrace: a stair up along one long wall inside it, and slabs over the rest (an opening above
## the stair). Returns where a chest stands on top.
func _terrace(kit: MeshKit, rng: RandomNumberGenerator, r: Rect2i, at: Callable, cell: float, thick: float, floor_y: float, wall_h: float, keep_clear: Variant = null) -> Transform3D:
	var lo: Vector2 = at.call(r.position.x, r.position.y) + Vector2(thick * 0.5, thick * 0.5)
	var hi: Vector2 = at.call(r.end.x, r.end.y) - Vector2(thick * 0.5, thick * 0.5)
	var along_x := hi.x - lo.x >= hi.y - lo.y
	var length := (hi.x - lo.x) if along_x else (hi.y - lo.y)
	var top := wall_h
	var steps := ceili(top / 0.3)
	var run := minf(0.42, (length - 0.6) / steps)
	var width := 1.1
	# Laid out against the low-side wall climbing from the low end, then mirrored (across the room, end for end) as
	# need be to keep it clear of `keep_clear` (a doorway: not a stair straight in front of you as you come in).
	var mid := (lo + hi) * 0.5
	var mx := false
	var mz := false
	if keep_clear != null:
		var kc: Vector2 = keep_clear
		var a0 := Vector2(lo.x + 0.3, lo.y + width * 0.5) if along_x else Vector2(lo.x + width * 0.5, lo.y + 0.3)
		var a1 := a0 + (Vector2(steps * run, 0) if along_x else Vector2(0, steps * run))
		var best := -1.0
		for f in 4:
			var fx := f % 2 == 1
			var fz := f >= 2
			var m := func(v: Vector2) -> Vector2: return Vector2(2.0 * mid.x - v.x if fx else v.x, 2.0 * mid.y - v.y if fz else v.y)
			var d := Geometry2D.get_closest_point_to_segment(kc, m.call(a0), m.call(a1)).distance_to(kc)
			if d > best + 0.01:
				best = d
				mx = fx
				mz = fz
	var mir := func(v: Vector2) -> Vector2: return Vector2(2.0 * mid.x - v.x if mx else v.x, 2.0 * mid.y - v.y if mz else v.y)
	# The stair, against the room's low-side wall, climbing from one end.
	for k in steps:
		var y := minf((k + 1) * top / steps, top)
		var d := 0.3 + (k + 0.5) * run
		var p: Vector2 = mir.call(Vector2(lo.x + d, lo.y + width * 0.5) if along_x else Vector2(lo.x + width * 0.5, lo.y + d))
		var size := Vector3(run + 0.01, y, width) if along_x else Vector3(width, y, run + 0.01)
		var xf := Transform3D(Basis(), Vector3(p.x, floor_y + y * 0.5, p.y))
		_block(kit, size, xf, _shade(rng), _mossy * 0.4)
		_solid(size, xf)
	# The terrace: everything but the strip over the stair (its first part, where you come up through).
	var well := 0.3 + steps * run   # how far along the opening reaches
	var y_top := floor_y + top
	var pieces: Array = []   # [centre, size] in the frame's xz
	if along_x:
		pieces.append([Vector2((lo.x + hi.x) * 0.5, (lo.y + width + hi.y) * 0.5), Vector2(hi.x - lo.x, hi.y - lo.y - width)])
		pieces.append([Vector2((lo.x + well + hi.x) * 0.5, lo.y + width * 0.5), Vector2(hi.x - lo.x - well, width)])
	else:
		pieces.append([Vector2((lo.x + width + hi.x) * 0.5, (lo.y + hi.y) * 0.5), Vector2(hi.x - lo.x - width, hi.y - lo.y)])
		pieces.append([Vector2(lo.x + width * 0.5, (lo.y + well + hi.y) * 0.5), Vector2(width, hi.y - lo.y - well)])
	for pc: Array in pieces:
		var sz: Vector2 = pc[1]
		if sz.x < 0.3 or sz.y < 0.3:
			continue
		var c: Vector2 = mir.call(pc[0])
		var xf := Transform3D(Basis(), Vector3(c.x, y_top + 0.15, c.y))
		_block(kit, Vector3(sz.x + thick * 0.5, 0.3, sz.y + thick * 0.5), xf, _stone.lightened(0.03), _mossy)
		_solid(Vector3(sz.x + thick * 0.5, 0.3, sz.y + thick * 0.5), xf)
	var far: Vector2 = mir.call(Vector2(hi.x - 1.2, (lo.y + hi.y) * 0.5 + 0.4) if along_x else Vector2((lo.x + hi.x) * 0.5 + 0.4, hi.y - 1.2))
	return Transform3D(Basis(), Vector3(far.x, y_top + 0.3, far.y))


## A low platform (half wide hw, half deep hd), its top at `top`, reaching down to `bottom`: a core with a kerb of
## blocks round its edge.
func _plinth(kit: MeshKit, rng: RandomNumberGenerator, hw: float, hd: float, top: float, bottom: float) -> void:
	_block(kit, Vector3(hw * 2.0 - 0.3, top - bottom, hd * 2.0 - 0.3), Transform3D(Basis(), Vector3(0, (top + bottom) * 0.5, 0)), _stone.darkened(0.16), _mossy * 0.3)
	_solid(Vector3(hw * 2.0, top - bottom, hd * 2.0), Transform3D(Basis(), Vector3(0, (top + bottom) * 0.5, 0)))
	for side in 4:
		var along := hw if side % 2 == 0 else hd
		var across := hd if side % 2 == 0 else hw
		var s := -along
		while s < along - 0.05:
			var e := minf(s + rng.randf_range(_blen.x, _blen.y) * 1.2, along)
			if along - e < 0.4:
				e = along
			var mid := (s + e) * 0.5
			var len := e - s
			s = e
			if rng.randf() < 0.08:
				continue   # a block gone
			var h := minf(_course * 2.0, top - bottom)
			var p := Vector3(mid, top - h * 0.5 + 0.03, -across + 0.2) if side % 2 == 0 else Vector3(-across + 0.2, top - h * 0.5 + 0.03, mid)
			if side >= 2:
				p = Vector3(-p.x, p.y, -p.z)
			var size := Vector3(len - 0.04, h, 0.46) if side % 2 == 0 else Vector3(0.46, h, len - 0.04)
			_block(kit, size, Transform3D(Basis(Vector3.UP, rng.randf_range(-0.02, 0.02)), p), _shade(rng), _mossy)


## Steps from the ground up to `top_y`, ending at `edge` (frame xz) and running out along `out`, `width` wide.
func _steps(kit: MeshKit, rng: RandomNumberGenerator, edge: Vector2, out: Vector2, width: float, top_y: float) -> void:
	var ground := _gy(edge.x + out.x * 1.5, edge.y + out.y * 1.5)
	var rise := 0.27
	var steps := ceili((top_y - ground) / rise)
	var side := Vector2(-out.y, out.x)
	for k in steps:
		var y := minf(ground + (k + 1) * rise, top_y)
		var p := edge + out * ((steps - 1 - k + 0.5) * 0.42)
		var a := p + side * width * 0.5
		var b := p - side * width * 0.5
		var bottom := minf(minf(_gy(a.x, a.y), _gy(b.x, b.y)) - 0.3, y - 0.2)   # (never inside out where the ground's high)
		var basis := Basis(Vector3.UP, -atan2(side.y, side.x))
		var xf := Transform3D(basis, Vector3(p.x, (y + bottom) * 0.5, p.y))
		_block(kit, Vector3(width, y - bottom, 0.43), xf, _shade(rng), _mossy * 0.7)
		_solid(Vector3(width, y - bottom, 0.43), xf)


# --- Forts --------------------------------------------------------------------------------------

## A ruined fort: towers round a courtyard (the first, the keep, taller, with its stair and the chest on top),
## curtain walls between them, breached here and there, a gate in the front one; a well in the yard, rubble. Its
## layout comes from Ruins.design. Returns where the chest stands.
func _fort(kit: MeshKit, ru: Dictionary, rng: RandomNumberGenerator) -> Transform3D:
	var des := Ruins.design("tower", int(ru.seed))
	var towers: Array = des.towers
	var n := towers.size()
	var wall_h := rng.randf_range(3.5, 5.5)
	var thick := rng.randf_range(0.9, 1.3)
	var chest := Transform3D()
	# The gate goes in whichever wall faces the front (-z) most.
	var gate := 0
	var best := 1e9
	for k in n:
		var m: Vector2 = ((towers[k][0] as Vector2) + (towers[(k + 1) % n][0] as Vector2)) * 0.5
		if m.y < best:
			best = m.y
			gate = k
	for k in n:
		var ta: Array = towers[k]
		var tb: Array = towers[(k + 1) % n]
		var a: Vector2 = ta[0]
		var b: Vector2 = tb[0]
		var dir := (b - a).normalized()
		var p0 := a + dir * (tower_radius(float(ta[1])) - 0.3)
		var p1 := b - dir * (tower_radius(float(tb[1])) - 0.3)
		var lo := 1e9
		var hi := -1e9
		for t in 9:
			var q := p0.lerp(p1, t / 8.0)
			var g := _gy(q.x, q.y)
			lo = minf(lo, g)
			hi = maxf(hi, g)
		var base := lo - 0.4
		var len := p0.distance_to(p1)
		var ops: Array = []
		if k == gate:
			var gm := len * 0.5
			ops.append([gm - 1.3, gm + 1.3, (_gy(p0.lerp(p1, 0.5).x, p0.lerp(p1, 0.5).y) - base) + 3.0])
		elif rng.randf() < 0.5:
			var at := rng.randf_range(1.0, maxf(len - 3.0, 1.2))
			ops.append([at, at + rng.randf_range(1.5, 3.0), 99.0])   # a breach, open to the top
		_wall(kit, rng, p0, p1, base, (hi - base) + wall_h, thick, ops, 2.4, rng.randf_range(0.4, 0.8))
	for k in n:
		var t: Array = towers[k]
		var res := _watchtower(kit, Vector2(t[1], t[2]), rng, t[0], k == 0 or rng.randf() < 0.3, 1 if t[3] else 0, Vector2.ZERO)
		if k == 0:
			_rubble(kit, rng, Vector2.ZERO, float(des.span) * 0.7, rng.randi_range(8, 16))
			if rng.randf() < 0.6:   # a well in the yard
				var w := Vector2(rng.randf_range(-2.0, 2.0), rng.randf_range(-2.0, 2.0))
				var g := _gy(w.x, w.y)
				for kk in 8:
					var a := TAU * kk / 8.0
					_block(kit, Vector3(0.4, 0.8, 0.55), Transform3D(Basis(Vector3.UP, -a), Vector3(w.x + cos(a) * 0.85, g + 0.3, w.y + sin(a) * 0.85)), _shade(rng), _mossy)
				kit.add_primitive(MeshKit.cylinder(0.7, 0.7, 0.1, 12), Transform3D(Basis(), Vector3(w.x, g + 0.15, w.y)), Color(0.05, 0.05, 0.06), 0.0, 0.0)
				_solid(Vector3(2.1, 0.8, 2.1), Transform3D(Basis(), Vector3(w.x, g + 0.3, w.y)))
			chest = res
	return chest


# --- Watchtowers --------------------------------------------------------------------------------

## A stair tread's place `s` metres round the outside of the tower (round: a circle of radius r; square: a square
## of half-size r), and the way out from the wall there: [Vector2 position, Vector2 outward].
func _tread_at(round_body: bool, s: float, r: float) -> Array:
	if round_body:
		var a := s / r
		return [Vector2(cos(a), sin(a)) * r, Vector2(cos(a), sin(a))]
	var side := 2.0 * r
	var u := fposmod(s, side * 4.0)
	var k := int(u / side)
	var t := u - k * side - r   # -r..r along the side
	# Sides in turn: +x, +z, -x, -z (going round counter-clockwise seen from above, like the angle).
	var outs := [Vector2(1, 0), Vector2(0, 1), Vector2(-1, 0), Vector2(0, -1)]
	var o: Vector2 = outs[k]
	var along := Vector2(-o.y, o.x)
	return [o * r + along * t, o]


# --- Enclosed temples ---------------------------------------------------------------------------

## A temple you go into, like the old stepped temples swallowed by jungle: a raised stone base with a crypt inside
## it, the hall on top (rooms and corridors from the floor plan, every wall standing, roofed over), a stair up to a
## roof terrace behind a parapet and a small sanctum standing on the roof, capped in steps. Inside it's dim (the
## crypt darker still, lit by a brazier); the chest lies in the crypt. Returns where the chest stands.
func _temple_hall(kit: MeshKit, ru: Dictionary, rng: RandomNumberGenerator) -> Transform3D:
	var plan: Dictionary = Ruins.design("temple", int(ru.seed)).plan
	var cell: float = plan.cell
	var nx: int = plan.nx
	var nz: int = plan.nz
	var grid: Array = plan.grid
	var rooms: Array = plan.rooms
	var open: Dictionary = plan.open
	var entrance: Vector2i = plan.entrance
	var court: int = plan.court
	var wide := nx * cell
	var deep := nz * cell
	var hw := wide * 0.5 + 1.0
	var hd := deep * 0.5 + 1.0
	var span := _ground_span(hw, hd)
	var thick := rng.randf_range(0.6, 0.8)
	var low_y := span.y + 0.2                     # the crypt's floor
	var floor_y := low_y + 3.5                    # the hall's (the base's top; flagstones on it)
	var wall_h := snappedf(rng.randf_range(3.4, 4.2), _course)
	var wall_top := floor_y + 0.08 + roundi(wall_h / _course) * _course
	var door_w := rng.randf_range(1.4, 1.8)
	var door_h := minf(wall_top - floor_y - 0.9, 2.6)
	var occ := func(i: int, j: int) -> int:
		return 0 if i < 0 or j < 0 or i >= nx or j >= nz else int(grid[j * nx + i])
	var at := func(i: float, j: float) -> Vector2: return Vector2(-wide * 0.5 + i * cell, -deep * 0.5 + j * cell)
	var linked := func(a: Vector2i, b: Vector2i) -> bool:
		var ga: int = occ.call(a.x, a.y)
		var gb: int = occ.call(b.x, b.y)
		return ga != 0 and gb != 0 and ((ga >= 2 and ga == gb) or open.has(Ruins._edge(a, b)))
	# The room with the stair up (the plan's, else the biggest room that isn't the courtyard).
	var up_room: int = plan.stair
	if up_room < 0 or up_room == court:
		up_room = -1
		var best := 1
		for i in rooms.size():
			var r: Rect2i = rooms[i]
			if i != court and maxi(r.size.x, r.size.y) >= 2 and r.size.x * r.size.y > best:
				best = r.size.x * r.size.y
				up_room = i
	var in_up := func(i: int, j: int) -> bool:
		return up_room >= 0 and occ.call(i, j) == up_room + 2
	# The crypt: under the whole hall (the base's outer metre stays solid round it).
	var crypt := Rect2i(0, 0, nx, nz)
	# The stair down: two cells in a row inside the crypt's span that the hall's floor joins up (not the courtyard,
	# not the room with the stair up), running toward the back if it can.
	var down := []   # [top cell, direction, side (+1/-1)]
	if crypt.has_area():
		var tries: Array = []
		for j in range(crypt.position.y, crypt.end.y):
			for i in range(crypt.position.x, crypt.end.x):
				for d: Vector2i in [Vector2i(0, 1), Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, -1)]:
					var c := Vector2i(i, j)
					var n := c + d
					if not crypt.has_point(n) or not linked.call(c, n):
						continue
					if occ.call(c.x, c.y) == court + 2 or occ.call(n.x, n.y) == court + 2 or in_up.call(c.x, c.y) or in_up.call(n.x, n.y):
						continue
					if c == entrance or n == entrance:
						continue   # (not a hole just inside the door)
					tries.append([c, d, (0 if d.y == 1 else 1) + rng.randf()])
		tries.sort_custom(func(a: Array, b: Array) -> bool: return float(a[2]) < float(b[2]))
		if not tries.is_empty():
			down = [tries[0][0], tries[0][1], 1.0 if rng.randf() < 0.5 else -1.0]
	if down.is_empty():
		crypt = Rect2i()   # nowhere for a stair down: no crypt (the chest stays up in the temple)
	var c_lo := Vector2.ZERO
	var c_hi := Vector2.ZERO
	if crypt.has_area():
		c_lo = at.call(crypt.position.x, crypt.position.y)
		c_hi = at.call(crypt.end.x, crypt.end.y)
	# The stair down's footprint (frame xz), and the well cut in the hall's floor over its top part.
	var rise := 0.25
	var run := 0.28
	var steps := ceili((floor_y - low_y) / rise)
	var well := Rect2()
	var flight := []   # [start (top) point, along, across]
	if crypt.has_area():
		var c: Vector2i = down[0]
		var d: Vector2i = down[1]
		var along := Vector2(d.x, d.y)
		var across := Vector2(-d.y, d.x) * float(down[2])
		var centre: Vector2 = at.call(c.x + 0.5, c.y + 0.5)
		var start := centre - along * (cell * 0.5 - 0.35) + across * (cell * 0.5 - 1.0)
		flight = [start, along, across]
		var reach := minf(steps * run, 2.9) + 0.2
		var p0 := start - across * 0.62
		var p1 := start + along * reach + across * 0.62
		well = Rect2(Vector2(minf(p0.x, p1.x), minf(p0.y, p1.y)), Vector2(absf(p1.x - p0.x), absf(p1.y - p0.y)))
	# --- The base: a stepped platform, hollow where the crypt is.
	_dim = 1.0
	_base(kit, rng, hw, hd, floor_y, span.x - 0.5, Rect2(c_lo, c_hi - c_lo) if crypt.has_area() else Rect2())
	var door_x: float = (at.call(entrance.x + 0.5, 0) as Vector2).x
	_steps(kit, rng, Vector2(door_x, -hd), Vector2(0, -1), door_w + 1.2, floor_y)
	# A second, lower step of the base: a skirt round its foot.
	for side in 4:
		var horiz := side % 2 == 0
		var len := (hw if horiz else hd) * 2.0 + 1.2
		var out := hd + 0.35 if horiz else hw + 0.35
		var sgn := -1.0 if side < 2 else 1.0
		var p := Vector3(0, 0, sgn * out) if horiz else Vector3(sgn * out, 0, 0)
		if horiz and sgn < 0.0:
			# (split round the front stair)
			for half in [-1.0, 1.0]:
				var a: float = door_x + half * (door_w * 0.5 + 0.7)
				var b: float = half * (hw + 0.6)
				var l2 := absf(b - a)
				if l2 < 0.4:
					continue
				var xf := Transform3D(Basis(), Vector3((a + b) * 0.5, span.x + 0.3, p.z))
				_block(kit, Vector3(l2, 1.4, 0.7), xf, _stone.darkened(0.12), _mossy * 0.7)
				_solid(Vector3(l2, 1.4, 0.7), xf)
			continue
		var xf := Transform3D(Basis(), p + Vector3(0, span.x + 0.3, 0))
		var sz := Vector3(len, 1.4, 0.7) if horiz else Vector3(0.7, 1.4, len)
		_block(kit, sz, xf, _stone.darkened(0.12), _mossy * 0.7)
		_solid(sz, xf)
	# --- The crypt.
	var chest := Transform3D()
	var have_chest := false
	if crypt.has_area():
		_dim = 0.32
		var lo := c_lo + Vector2(0.1, 0.1)
		var hi := c_hi - Vector2(0.1, 0.1)
		var size := hi - lo
		# Its floor, lined walls and a ceiling of great slabs (the hall's floor), with columns holding it up.
		for j in range(crypt.position.y, crypt.end.y):
			for i in range(crypt.position.x, crypt.end.x):
				var cc: Vector2 = at.call(i + 0.5, j + 0.5)
				for a in 2:
					for b in 2:
						var p: Vector2 = cc + Vector2((a - 0.5) * cell * 0.5, (b - 0.5) * cell * 0.5)
						_block(kit, Vector3(cell * 0.5 - 0.06, 0.08, cell * 0.5 - 0.06), Transform3D(Basis(Vector3.UP, rng.randf_range(-0.03, 0.03)), Vector3(p.x, low_y + 0.04, p.y)),
							_stone.darkened(rng.randf_range(0.05, 0.2)), 0.0)
				# The ceiling slab over this cell (none over the stair's well).
				var slab := Rect2(cc - Vector2(cell, cell) * 0.5, Vector2(cell, cell))
				if well.intersects(slab):
					var pieces := _rect_minus(slab, well)
					for pc: Rect2 in pieces:
						if pc.size.x < 0.15 or pc.size.y < 0.15:
							continue
						var xf := Transform3D(Basis(), Vector3(pc.get_center().x, floor_y - 0.15, pc.get_center().y))
						_block(kit, Vector3(pc.size.x, 0.3, pc.size.y), xf, _stone.darkened(0.2), 0.0)
						_solid(Vector3(pc.size.x, 0.3, pc.size.y), xf)
				else:
					var xf := Transform3D(Basis(), Vector3(cc.x, floor_y - 0.15, cc.y))
					_block(kit, Vector3(cell + 0.01, 0.3, cell + 0.01), xf, _stone.darkened(0.2), 0.0)
					_solid(Vector3(cell + 0.01, 0.3, cell + 0.01), xf)
		# Collider under its floor.
		_solid(Vector3(size.x, low_y - span.x + 0.5, size.y), Transform3D(Basis(), Vector3((lo.x + hi.x) * 0.5, (low_y + span.x - 0.5) * 0.5, (lo.y + hi.y) * 0.5)))
		# Coursed walls lining it.
		var old_wear_thick := thick
		for e: Array in [[lo, Vector2(hi.x, lo.y)], [Vector2(hi.x, lo.y), hi], [hi, Vector2(lo.x, hi.y)], [Vector2(lo.x, hi.y), lo]]:
			_wall(kit, rng, e[0], e[1], low_y + 0.08, floor_y - 0.3 - low_y - 0.08, 0.3, [], 2.0, 0.0)
		thick = old_wear_thick
		# Columns at the inner grid points, clear of the stair.
		for j in range(crypt.position.y + 1, crypt.end.y):
			for i in range(crypt.position.x + 1, crypt.end.x):
				var p: Vector2 = at.call(i, j)
				if well.grow(0.7).has_point(p) or _near_flight(flight, p, steps * run, 0.9):
					continue
				_crypt_pier(kit, rng, Vector3(p.x, low_y + 0.08, p.y), floor_y - 0.3 - low_y - 0.08)
		# The stair down.
		var start: Vector2 = flight[0]
		var along: Vector2 = flight[1]
		var across: Vector2 = flight[2]
		var basis := Basis(Vector3.UP, -atan2(across.y, across.x))
		_dim = 0.6
		for k in steps:
			var y := floor_y - (k + 1) * rise
			var p: Vector2 = start + along * ((k + 0.5) * run)
			var xf := Transform3D(basis, Vector3(p.x, (y + low_y) * 0.5, p.y))
			_block(kit, Vector3(1.15, y - low_y + 0.02, run + 0.01), xf, _shade(rng).darkened(0.1), 0.0)
			_solid(Vector3(1.15, y - low_y + 0.02, run + 0.01), xf)
		_dim = 0.32
		# Sarcophagi along its sides, urns, and at the back the dais with the chest between two braziers.
		var bottom: Vector2 = start + along * (steps * run)
		var far_side := Vector2(signf(-bottom.x) if absf(bottom.x) > 0.5 else 1.0, 0.0)
		var back := Vector2((lo.x + hi.x) * 0.5, hi.y - 1.0)
		if (back - bottom).length() < 2.5:
			back = Vector2((lo.x + hi.x) * 0.5, lo.y + 1.0)
		var facing := 0.0 if back.y > (lo.y + hi.y) * 0.5 else PI
		var dais := Transform3D(Basis(Vector3.UP, facing), Vector3(back.x, low_y + 0.08, back.y))
		_block(kit, Vector3(2.6, 0.3, 1.6), Transform3D(dais.basis, dais.origin + Vector3(0, 0.15, 0)), _stone.lightened(0.02), 0.0)
		_solid(Vector3(2.6, 0.3, 1.6), Transform3D(dais.basis, dais.origin + Vector3(0, 0.15, 0)))
		chest = Transform3D(Basis(Vector3.UP, facing + PI), dais.origin + Vector3(0, 0.3, 0))
		have_chest = true
		var glow := MeshKit.new(int(ru.seed) + 5)
		for sx in [-1.0, 1.0]:
			var bp: Vector3 = dais.origin + dais.basis * Vector3(sx * 1.6, 0, 0)
			_brazier(kit, glow, bp)
		var gmi := MeshInstance3D.new()
		var gmat := StandardMaterial3D.new()
		gmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		gmat.albedo_color = Color(1.0, 0.62, 0.25)
		gmi.mesh = glow.commit(gmat)
		gmi.transform = _frame
		gmi.visibility_range_end = 90.0
		add_child(gmi)
		var light := OmniLight3D.new()
		light.light_color = Color(1.0, 0.66, 0.36)
		light.light_energy = 1.6
		light.omni_range = maxf(size.x, size.y) * 0.75 + 3.0
		light.shadow_enabled = false
		light.distance_fade_enabled = true
		light.distance_fade_begin = 50.0
		light.distance_fade_length = 15.0
		light.position = _frame * (dais.origin + Vector3(0, 1.6, 0))
		add_child(light)
		var spots: Array = []
		for k in 6:
			var t := (k + 0.5) / 6.0
			spots.append(Vector2(lerpf(lo.x + 1.0, hi.x - 1.0, t), lo.y + 0.75))
			spots.append(Vector2(lerpf(lo.x + 1.0, hi.x - 1.0, t), hi.y - 0.75))
		var placed := 0
		for sp: Vector2 in spots:
			if placed >= 3 or rng.randf() < 0.5 or well.grow(1.0).has_point(sp) or sp.distance_to(back) < 2.4 or _near_flight(flight, sp, steps * run, 1.3):
				continue
			placed += 1
			_sarcophagus(kit, rng, Vector3(sp.x, low_y + 0.08, sp.y), 0.0)
		for k in rng.randi_range(2, 5):
			var p := Vector2(rng.randf_range(lo.x + 0.5, hi.x - 0.5), rng.randf_range(lo.y + 0.5, hi.y - 0.5))
			if well.grow(1.0).has_point(p) or _near_flight(flight, p, steps * run, 1.0) or p.distance_to(back) < 1.8:
				continue
			_urn(kit, rng, Vector3(p.x, low_y + 0.08, p.y))
		_rubble(kit, rng, (lo + hi) * 0.5, minf(size.x, size.y) * 0.4, rng.randi_range(3, 6), low_y + 0.08)
	# --- The hall.
	_dim = 0.8
	for j in nz:
		for i in nx:
			var g: int = occ.call(i, j)
			var cc: Vector2 = at.call(i + 0.5, j + 0.5)
			var inside := g != 0 and g != court + 2
			_dim = 0.8 if inside else 1.0
			for a in 2:
				for b in 2:
					var p: Vector2 = cc + Vector2((a - 0.5) * cell * 0.5, (b - 0.5) * cell * 0.5)
					if well.grow(0.05).has_point(p) or (not inside and rng.randf() < 0.3):
						continue
					_block(kit, Vector3(cell * 0.5 - 0.06, 0.08, cell * 0.5 - 0.06), Transform3D(Basis(Vector3.UP, rng.randf_range(-0.03, 0.03)), Vector3(p.x, floor_y + 0.04, p.y)),
						_stone.lightened(rng.randf_range(-0.04, 0.09)), _mossy * rng.randf_range(0.0, 0.4) if inside else _mossy * rng.randf_range(0.3, 1.0))
	# Walls: every edge between what's built and what isn't, and between rooms and corridors (doorways where the plan
	# goes through), standing whole to carry the roof.
	var walls_at := {}
	var outer_edges: Array = []   # [p0, p1, outward] round the outside of the roofed part, for the parapet and trim
	for axis in 2:
		for j in (nz if axis == 0 else nz + 1):
			for i in (nx + 1 if axis == 0 else nx):
				var a := Vector2i(i - 1, j) if axis == 0 else Vector2i(i, j - 1)
				var b := Vector2i(i, j)
				var ga: int = occ.call(a.x, a.y)
				var gb: int = occ.call(b.x, b.y)
				if ga == 0 and gb == 0:
					continue
				if ga == gb and ga >= 2:
					continue
				var key := Vector3i(mini(a.x, b.x), mini(a.y, b.y), axis)
				var court_edge := (ga == court + 2 or gb == court + 2) and (ga == 0 or gb == 0)
				if court_edge:
					continue
				var through := open.has(key)
				if ga == 1 and gb == 1 and through:
					continue
				var outside := ga == 0 or gb == 0
				var door := through or (axis == 1 and j == 0 and i == entrance.x)
				var p0: Vector2 = at.call(i, j)
				var p1: Vector2 = at.call(i, j + 1) if axis == 0 else at.call(i + 1, j)
				var dir := (p1 - p0).normalized()
				var q0 := p0 + dir * thick * 0.5
				var q1 := p1 - dir * thick * 0.5
				var len := q0.distance_to(q1)
				var ops: Array = [[len * 0.5 - door_w * 0.5, len * 0.5 + door_w * 0.5]] if door else []
				var court_side := ga == court + 2 or gb == court + 2
				_dim = 1.0 if outside or court_side else 0.75
				var top := _wall(kit, rng, q0, q1, floor_y + 0.08, wall_top - floor_y - 0.08, thick, ops, door_h, 0.0)
				if outside:
					var into := Vector2(b - a)
					var outward := -into if gb != 0 else into   # away from the built side
					if ga == court + 2 or gb == court + 2:
						continue
					outer_edges.append([p0, p1, outward])
				for v: Vector2i in [Vector2i(i, j), Vector2i(i, j + 1) if axis == 0 else Vector2i(i + 1, j)]:
					walls_at[v] = minf(float(walls_at.get(v, 99.0)), top)
	_dim = 1.0
	for v: Vector2i in walls_at:
		var p: Vector2 = at.call(v.x, v.y)
		var h := wall_top - floor_y - 0.08 + 0.25
		var xf := Transform3D(Basis(), Vector3(p.x, floor_y + 0.08 + h * 0.5, p.y))
		_block(kit, Vector3(thick + 0.18, h, thick + 0.18), xf, _shade(rng).darkened(0.06), _mossy)
		_solid(Vector3(thick + 0.18, h, thick + 0.18), xf)
	# The courtyard: columns round its open side, a basin in the middle.
	var col_r := rng.randf_range(0.26, 0.36)
	if court >= 0:
		var r: Rect2i = rooms[court]
		for j in range(r.position.y, r.end.y + 1):
			for i in range(r.position.x, r.end.x + 1):
				if i > r.position.x and i < r.end.x and j > r.position.y and j < r.end.y:
					continue
				var p: Vector2 = at.call(i, j)
				p += (Vector2(r.position + r.end) * 0.5 - Vector2(i, j)).sign() * 0.6
				_column(kit, rng, Vector3(p.x, floor_y + 0.08, p.y), col_r, wall_top - floor_y - 0.08, 1.0 if rng.randf() < 0.6 else rng.randf_range(0.3, 0.9), floor_y + 0.08)
		var c: Vector2 = at.call((r.position.x + r.end.x) * 0.5, (r.position.y + r.end.y) * 0.5)
		for k in 8:
			var a := TAU * k / 8.0
			_block(kit, Vector3(0.45, 0.55, 0.62), Transform3D(Basis(Vector3.UP, -a), Vector3(c.x + cos(a) * 1.0, floor_y + 0.35, c.y + sin(a) * 1.0)), _shade(rng), _mossy)
		_solid(Vector3(2.4, 0.6, 2.4), Transform3D(Basis(), Vector3(c.x, floor_y + 0.35, c.y)))
	# Columns down the big rooms (not the one with the stair up, nor over the stair down).
	for ri in rooms.size():
		var r: Rect2i = rooms[ri]
		if ri == court or ri == up_room or r.size.x < 2 or r.size.y < 2:
			continue
		for j in range(r.position.y + 1, r.end.y):
			for i in range(r.position.x + 1, r.end.x):
				var p: Vector2 = at.call(i, j)
				if well.grow(0.8).has_point(p):
					continue
				_dim = 0.8
				_column(kit, rng, Vector3(p.x, floor_y + 0.08, p.y), col_r, wall_top - floor_y - 0.08, 1.0, floor_y + 0.08)
	_dim = 1.0
	# --- The roof: great slabs over every cell but the courtyard's, a few fallen in (rubble below, daylight in);
	# the stair room's own (with its stair up) from _terrace.
	var fallen := {}
	for j in nz:
		for i in nx:
			var g: int = occ.call(i, j)
			if g == 0 or g == court + 2 or in_up.call(i, j):
				continue
			if Vector2i(i, j) != entrance and rng.randf() < 0.08:
				fallen[Vector2i(i, j)] = true
	var sanct := _sanctum_rect(nx, nz, occ, court, in_up, fallen)
	for j in nz:
		for i in nx:
			var g: int = occ.call(i, j)
			if g == 0 or g == court + 2 or in_up.call(i, j):
				continue
			var cc: Vector2 = at.call(i + 0.5, j + 0.5)
			if fallen.has(Vector2i(i, j)) and not sanct.has_point(Vector2i(i, j)):
				_rubble(kit, rng, cc, cell * 0.35, rng.randi_range(3, 6), floor_y + 0.08)
				continue
			var xf := Transform3D(Basis(), Vector3(cc.x, wall_top + 0.17, cc.y))
			_block(kit, Vector3(cell + thick * 0.55, 0.34, cell + thick * 0.55), xf, _stone.darkened(0.04).lightened(rng.randf_range(0.0, 0.05)), _mossy)
			_solid(Vector3(cell + thick * 0.55, 0.34, cell + thick * 0.55), xf)
	var roof_y := wall_top + 0.34
	if up_room >= 0:
		_dim = 0.85
		var door_in: Vector2 = (at.call(entrance.x + 0.5, 0) as Vector2) + Vector2(0, thick * 0.5 + 0.6)
		_terrace(kit, rng, rooms[up_room], at, cell, thick, floor_y + 0.08, wall_top + 0.34 - 0.3 - floor_y - 0.08, door_in)
		_dim = 1.0
	# A cornice round the outside at the roof, and a parapet on it.
	for e: Array in outer_edges:
		var p0: Vector2 = e[0]
		var p1: Vector2 = e[1]
		var outward: Vector2 = e[2]
		var dir := (p1 - p0).normalized()
		var basis := Basis(Vector3.UP, -atan2(dir.y, dir.x))
		var m := (p0 + p1) * 0.5 + outward * (thick * 0.5 + 0.05)
		_block(kit, Vector3(p0.distance_to(p1) + thick + 0.3, 0.26, 0.34), Transform3D(basis, Vector3(m.x, wall_top - 0.05, m.y)), _stone.lightened(0.05), _mossy * 0.6)
		var q0 := p0 + outward * (thick * 0.5 - 0.22) - dir * (thick * 0.5)
		var q1 := p1 + outward * (thick * 0.5 - 0.22) + dir * (thick * 0.5)
		_wall(kit, rng, q0, q1, roof_y, 0.9, 0.42, [], 2.0, 0.55)
		# Vines down the outside, in damp country.
		if _mossy > 0.3:
			for k in rng.randi_range(1, 3):
				var t := rng.randf_range(0.1, 0.9)
				var top_p := p0.lerp(p1, t) + outward * (thick * 0.5 + 0.06)
				_vine(kit, rng, Vector3(top_p.x, roof_y + 0.2, top_p.y), Vector3(outward.x, 0, outward.y), rng.randf_range(1.5, wall_top - floor_y))   # (stopping short of the floor)
	# The entrance: a portal of bigger stones round the door, a step proud of the wall.
	var door_c: Vector2 = at.call(entrance.x + 0.5, 0)
	for sx in [-1.0, 1.0]:
		var xf := Transform3D(Basis(), Vector3(door_c.x + sx * (door_w * 0.5 + 0.28), floor_y + 0.08 + (door_h + 0.4) * 0.5, door_c.y - thick * 0.5 - 0.12))
		_block(kit, Vector3(0.5, door_h + 0.4, 0.3), xf, _stone.lightened(0.06), _mossy * 0.5)
	_block(kit, Vector3(door_w + 1.2, 0.5, 0.36), Transform3D(Basis(), Vector3(door_c.x, floor_y + 0.08 + door_h + 0.45, door_c.y - thick * 0.5 - 0.14)), _stone.lightened(0.08), _mossy)
	# --- The sanctum on the roof.
	if sanct.has_area():
		var s_lo: Vector2 = at.call(sanct.position.x, sanct.position.y) + Vector2(0.4, 0.4)
		var s_hi: Vector2 = at.call(sanct.end.x, sanct.end.y) - Vector2(0.4, 0.4)
		var sh := snappedf(rng.randf_range(2.8, 3.4), _course)
		var sdoor := (s_hi.x - s_lo.x) * 0.5
		var edges := [[Vector2(s_hi.x, s_lo.y), s_lo, true], [s_lo, Vector2(s_lo.x, s_hi.y), false], [Vector2(s_lo.x, s_hi.y), s_hi, false], [s_hi, Vector2(s_hi.x, s_lo.y), false]]
		var s_top := roof_y
		for e: Array in edges:
			var a: Vector2 = e[0]
			var b: Vector2 = e[1]
			var len := a.distance_to(b)
			var ops: Array = [[len * 0.5 - 0.7, len * 0.5 + 0.7]] if e[2] else []
			_dim = 1.0
			s_top = maxf(s_top, roof_y + _wall(kit, rng, a, b, roof_y, sh, 0.5, ops, 2.3, 0.0))
		var mid := (s_lo + s_hi) * 0.5
		var size := s_hi - s_lo
		for k in 3:   # the roof in steps
			var shrink := k * 0.55
			var xf := Transform3D(Basis(), Vector3(mid.x, s_top + 0.15 + k * 0.32, mid.y))
			_block(kit, Vector3(size.x + 0.7 - shrink * 2.0, 0.32, size.y + 0.7 - shrink * 2.0), xf, _stone.lightened(0.03 + k * 0.02), _mossy)
			_solid(Vector3(size.x + 0.7 - shrink * 2.0, 0.32, size.y + 0.7 - shrink * 2.0), xf)
		_block(kit, Vector3(0.5, 0.6, 0.5), Transform3D(Basis(Vector3.UP, PI * 0.25), Vector3(mid.x, s_top + 1.25, mid.y)), _stone.lightened(0.1), _mossy)
		# Inside: an altar at the back.
		_dim = 0.7
		var alt := Transform3D(Basis(), Vector3(mid.x, roof_y + 0.45, s_hi.y - 0.7))
		_block(kit, Vector3(1.4, 0.9, 0.7), alt, _stone.lightened(0.05), 0.0)
		_solid(Vector3(1.4, 0.9, 0.7), alt)
		_dim = 1.0
		if not have_chest:
			chest = Transform3D(Basis(), Vector3(mid.x, roof_y, s_hi.y - 1.6))
			have_chest = true
	if not have_chest:
		var deep_r: Rect2i = rooms[plan.deep]
		var dc: Vector2 = at.call((deep_r.position.x + deep_r.end.x) * 0.5, (deep_r.position.y + deep_r.end.y) * 0.5)
		chest = Transform3D(Basis(), Vector3(dc.x, floor_y + 0.08, dc.y))
	_rubble(kit, rng, Vector2.ZERO, maxf(hw, hd) + 3.0, rng.randi_range(8, 14))
	_dim = 1.0
	return chest


## The biggest block of cells (up to 2 x 2) near the middle of the plan with a whole roof over it (nothing fallen,
## not the courtyard or the stair room): where the sanctum stands on the roof. Empty if none.
func _sanctum_rect(nx: int, nz: int, occ: Callable, court: int, in_up: Callable, fallen: Dictionary) -> Rect2i:
	var best := Rect2i()
	var best_score := -1e9
	for size: Vector2i in [Vector2i(2, 2), Vector2i(2, 1), Vector2i(1, 2), Vector2i(1, 1)]:
		for j in range(0, nz - size.y + 1):
			for i in range(0, nx - size.x + 1):
				var ok := true
				for jj in range(j, j + size.y):
					for ii in range(i, i + size.x):
						var g: int = occ.call(ii, jj)
						if g == 0 or g == court + 2 or in_up.call(ii, jj) or fallen.has(Vector2i(ii, jj)):
							ok = false
				if not ok:
					continue
				var c := Vector2(i + size.x * 0.5, j + size.y * 0.5) - Vector2(nx, nz) * 0.5
				var score := size.x * size.y * 4.0 - c.length()
				if score > best_score:
					best_score = score
					best = Rect2i(i, j, size.x, size.y)
		if best.has_area():
			return best
	return best


## What's left of rectangle `a` with `b` cut out of it (up to four pieces).
func _rect_minus(a: Rect2, b: Rect2) -> Array:
	var c := a.intersection(b)
	if not c.has_area():
		return [a]
	var out: Array = []
	if c.position.y > a.position.y:
		out.append(Rect2(a.position, Vector2(a.size.x, c.position.y - a.position.y)))
	if c.end.y < a.end.y:
		out.append(Rect2(Vector2(a.position.x, c.end.y), Vector2(a.size.x, a.end.y - c.end.y)))
	if c.position.x > a.position.x:
		out.append(Rect2(Vector2(a.position.x, c.position.y), Vector2(c.position.x - a.position.x, c.size.y)))
	if c.end.x < a.end.x:
		out.append(Rect2(Vector2(c.end.x, c.position.y), Vector2(a.end.x - c.end.x, c.size.y)))
	return out


## Whether p (frame xz) is within `clear` of the stair down's footprint.
func _near_flight(flight: Array, p: Vector2, length: float, clear: float) -> bool:
	if flight.is_empty():
		return false
	var start: Vector2 = flight[0]
	var along: Vector2 = flight[1]
	var across: Vector2 = flight[2]
	var d := p - start
	var s := d.dot(along)
	var t := d.dot(across)
	return s > -clear and s < length + clear and absf(t) < 0.6 + clear


## The raised base a temple stands on (half wide hw, half deep hd, its top at `top`, down to `bottom`), hollow where
## `hole` is (the crypt): solid stone round it, faced with a kerb of big blocks at the top edge.
func _base(kit: MeshKit, rng: RandomNumberGenerator, hw: float, hd: float, top: float, bottom: float, hole: Rect2) -> void:
	var parts: Array = []   # Rect2s of the base's footprint that are solid all the way up
	var whole := Rect2(-hw + 0.15, -hd + 0.15, hw * 2.0 - 0.3, hd * 2.0 - 0.3)
	if hole.has_area():
		parts = _rect_minus(whole, hole)
		# Under the crypt: from the bottom up to its floor.
	else:
		parts = [whole]
	for pc: Rect2 in parts:
		if pc.size.x < 0.05 or pc.size.y < 0.05:
			continue
		var xf := Transform3D(Basis(), Vector3(pc.get_center().x, (top + bottom) * 0.5, pc.get_center().y))
		_block(kit, Vector3(pc.size.x, top - bottom, pc.size.y), xf, _stone.darkened(0.16), _mossy * 0.3)
		_solid(Vector3(pc.size.x, top - bottom, pc.size.y), xf)
	# The facing: courses of big blocks all down each side, a band at the top.
	for side in 4:
		var horiz := side % 2 == 0
		var along := hw if horiz else hd
		var across := hd if horiz else hw
		var sgn := -1.0 if side < 2 else 1.0
		var rows := maxi(1, roundi((top - bottom) / (_course * 1.4)))
		var ch := (top - bottom) / rows
		for row in rows:
			var y0 := bottom + row * ch
			var s := -along + (rng.randf_range(0.2, 0.6) if row % 2 == 1 else 0.0)
			while s < along - 0.05:
				var e := minf(s + rng.randf_range(_blen.x, _blen.y) * 1.3, along)
				if along - e < 0.4:
					e = along
				var mid := (s + e) * 0.5
				var len := e - s
				s = e
				if row == rows - 1 and rng.randf() < 0.05:
					continue
				var p := Vector3(mid, y0 + ch * 0.5, sgn * (across - 0.08)) if horiz else Vector3(sgn * (across - 0.08), y0 + ch * 0.5, mid)
				var size := Vector3(len - 0.04, ch - 0.03, 0.3) if horiz else Vector3(0.3, ch - 0.03, len - 0.04)
				_block(kit, size, Transform3D(Basis(), p), _shade(rng).darkened(0.04), _mossy * (0.9 if row == rows - 1 else 0.25))
	# A coping band round the top edge.
	for side in 4:
		var horiz := side % 2 == 0
		var sgn := -1.0 if side < 2 else 1.0
		var p := Vector3(0, top - 0.1, sgn * (hd + 0.04)) if horiz else Vector3(sgn * (hw + 0.04), top - 0.1, 0)
		var size := Vector3(hw * 2.0 + 0.24, 0.24, 0.3) if horiz else Vector3(0.3, 0.24, hd * 2.0 + 0.24)
		_block(kit, size, Transform3D(Basis(), p), _stone.lightened(0.06), _mossy)


## A square pier in the crypt, base and cap wider, carrying the ceiling.
func _crypt_pier(kit: MeshKit, rng: RandomNumberGenerator, foot: Vector3, h: float) -> void:
	var w := 0.5
	_block(kit, Vector3(w + 0.2, 0.25, w + 0.2), Transform3D(Basis(), foot + Vector3(0, 0.125, 0)), _shade(rng), 0.0)
	_block(kit, Vector3(w, h - 0.5, w), Transform3D(Basis(), foot + Vector3(0, h * 0.5, 0)), _shade(rng), 0.0)
	_block(kit, Vector3(w + 0.24, 0.25, w + 0.24), Transform3D(Basis(), foot + Vector3(0, h - 0.125, 0)), _shade(rng), 0.0)
	_solid(Vector3(w + 0.2, h, w + 0.2), Transform3D(Basis(), foot + Vector3(0, h * 0.5, 0)))


## A stone coffin: a plinth, the box, a lid a little wider, slightly askew.
func _sarcophagus(kit: MeshKit, rng: RandomNumberGenerator, foot: Vector3, yaw: float) -> void:
	var b := Basis(Vector3.UP, yaw)
	_block(kit, Vector3(2.0, 0.15, 0.95), Transform3D(b, foot + Vector3(0, 0.075, 0)), _stone.darkened(0.1), 0.0)
	_block(kit, Vector3(1.85, 0.6, 0.8), Transform3D(b, foot + Vector3(0, 0.45, 0)), _shade(rng), 0.0)
	_block(kit, Vector3(1.95, 0.16, 0.9), Transform3D(b * Basis(Vector3.UP, rng.randf_range(-0.12, 0.12)), foot + Vector3(rng.randf_range(-0.05, 0.05), 0.83, 0)), _stone.lightened(0.06), 0.0)
	_solid(Vector3(2.0, 0.9, 0.95), Transform3D(b, foot + Vector3(0, 0.45, 0)))


## A clay urn.
func _urn(kit: MeshKit, rng: RandomNumberGenerator, foot: Vector3) -> void:
	var clay := Color(0.55, 0.36, 0.26).darkened(rng.randf_range(0.0, 0.2))
	clay.a = _dim
	var h := rng.randf_range(0.45, 0.7)
	kit.add_primitive(MeshKit.sphere(h * 0.42, 10, 6), Transform3D(Basis().scaled(Vector3(1, 1.15, 1)), foot + Vector3(0, h * 0.45, 0)), clay, 0.0, 0.05)
	kit.add_primitive(MeshKit.cylinder(h * 0.16, h * 0.2, h * 0.3, 10), Transform3D(Basis(), foot + Vector3(0, h * 0.92, 0)), clay.darkened(0.08), 0.0, 0.04)
	_solid(Vector3(h * 0.8, h, h * 0.8), Transform3D(Basis(), foot + Vector3(0, h * 0.5, 0)))


## A stone brazier on a short pillar, its coals glowing (into `glow`).
func _brazier(kit: MeshKit, glow: MeshKit, foot: Vector3) -> void:
	var c := _stone.darkened(0.1)
	c.a = _dim
	kit.add_primitive(MeshKit.cylinder(0.16, 0.22, 0.8, 10), Transform3D(Basis(), foot + Vector3(0, 0.4, 0)), c, 0.0, 0.04)
	kit.add_primitive(MeshKit.cylinder(0.36, 0.2, 0.24, 12), Transform3D(Basis(), foot + Vector3(0, 0.92, 0)), c.lightened(0.05), 0.0, 0.04)
	_solid(Vector3(0.6, 1.0, 0.6), Transform3D(Basis(), foot + Vector3(0, 0.5, 0)))
	for k in 5:
		var a := TAU * k / 5.0
		glow.add_primitive(MeshKit.sphere(0.09, 6, 4), Transform3D(Basis(), foot + Vector3(cos(a) * 0.14, 1.04, sin(a) * 0.14)), Color(1.0, 0.55, 0.2), 0.0, 0.1)
	glow.add_primitive(MeshKit.sphere(0.12, 6, 4), Transform3D(Basis(), foot + Vector3(0, 1.08, 0)), Color(1.0, 0.75, 0.35), 0.0, 0.1)


## A vine hanging from `top` down a wall facing `out`: a strand with leaves along it.
func _vine(kit: MeshKit, rng: RandomNumberGenerator, top: Vector3, out: Vector3, length: float) -> void:
	var path: Array = []
	var radii: Array = []
	var sway := Vector3(out.z, 0, -out.x) * rng.randf_range(-0.2, 0.2)
	for i in 7:
		var t := i / 6.0
		path.append(top + Vector3(0, -length * t, 0) + sway * sin(t * PI) + out * (0.02 + 0.03 * sin(t * 5.0 + top.x)))
		radii.append(lerpf(0.035, 0.015, t))
	var leaf := Color(0.26, 0.42, 0.18) if _moss.g > _moss.r else _moss
	kit.loft(path, radii, 4, leaf.darkened(0.15))
	for i in range(1, 7):
		if rng.randf() < 0.3:
			continue
		var p: Vector3 = path[i] + out * 0.04
		kit.add_primitive(MeshKit.sphere(rng.randf_range(0.08, 0.14), 5, 3), Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(1.3, 0.8, 0.5)), p), leaf.lightened(rng.randf_range(-0.05, 0.12)), 0.0, 0.05)


# --- Watchtowers (enterable) --------------------------------------------------------------------

## How wide a tower of design radius r is built (hollow, it needs the room inside for its stair).
static func tower_radius(r: float) -> float:
	return clampf(r * 1.15, 1.9, 3.9)


## A watchtower you can go into, round or square: a battered foot, a doorway with steps up to it, arrow slits that
## are real openings, a band of stones at each floor, and a stair winding up inside the wall past timber-and-stone
## floors (each with its opening where the stair comes up through) to a lookout on top, behind a parapet carried
## out on corbels with merlons along it (some fallen). Small fort towers are hollow shells with a doorway and no
## stair. `door_toward`: a point (frame xz) the door faces, if any. Returns where its chest would stand (on top).
func _watchtower(kit: MeshKit, dims: Vector2, rng: RandomNumberGenerator, c := Vector2.ZERO, with_stair := true, shape := -1, door_toward: Variant = null) -> Transform3D:
	var R := tower_radius(dims.x)
	if door_toward == null and with_stair:
		R = maxf(R, 2.75)   # a lone tower always has its stair (a fort's small ones may be shells)
	if R < 2.6:
		with_stair = false
	var height := dims.y
	var round_body := rng.randf() < 0.6 if shape < 0 else shape == 1
	var o3 := Vector3(c.x, 0, c.y)
	var span := _ground_span(R + 1.6, R + 1.6, c)
	var foot := span.x - 0.6
	var base := span.y + 0.3                       # the floor inside
	var course := _course
	var courses := maxi(4, roundi(height / course))
	var top := base + courses * course             # the walk on top
	var thick := 0.62 if with_stair else 0.5
	var Ri := R - thick
	var door_a: float = rng.randf() * TAU
	if door_toward != null:
		var dt: Vector2 = (door_toward as Vector2) - c
		if dt.length() > 0.1:
			door_a = atan2(dt.y, dt.x)
	var door_half := 0.62 / (R - thick * 0.5)       # half the doorway's width, as an angle
	var door_rows := ceili(2.3 / course)
	var bite_a := rng.randf() * TAU
	var bite_w := rng.randf_range(0.4, 0.9)
	var bite_rows := rng.randi_range(2, 4) if with_stair else rng.randi_range(3, 7)
	var slits: Array = []
	for k in rng.randi_range(3, 6):
		var a := rng.randf() * TAU
		if absf(angle_difference(a, door_a)) < 0.6:
			continue
		slits.append([a, rng.randi_range(door_rows + 1, maxi(courses - 4, door_rows + 2))])
	var ang_of := func(p: Vector2) -> float: return atan2(p.y, p.x)
	var gap := func(a: float, row: int) -> bool:
		if row < door_rows and absf(angle_difference(a, door_a)) < door_half:
			return true
		for sl: Array in slits:
			if absf(angle_difference(a, float(sl[0]))) < 0.1 and (row == int(sl[1]) or row == int(sl[1]) + 1):
				return true
		var d := absf(angle_difference(a, bite_a))
		return d < bite_w and courses - row <= roundi(bite_rows * (1.0 - d / bite_w)) + (0 if with_stair else 1)
	# The battered foot: a wider skirt from below the ground up to the floor, open at the doorway.
	if round_body:
		var n := maxi(12, roundi(TAU * (R + 0.25) / 1.0))
		for i in n:
			var a := TAU * (i + 0.5) / n
			if absf(angle_difference(a, door_a)) < door_half + 0.08:
				continue
			var p := Vector3(cos(a), 0, sin(a)) * (R + 0.12)
			var xf := Transform3D(Basis(Vector3.UP, -a) * Basis(Vector3.BACK, 0.0), o3 + p + Vector3(0, (base + foot) * 0.5, 0))
			_block(kit, Vector3(0.62, base - foot + 0.25, TAU * (R + 0.25) / n * 1.06), xf, _stone.darkened(0.1), _mossy * 0.6)
	else:
		for side in 4:
			var out := Vector2(1, 0).rotated(side * PI * 0.5)
			var along := Vector2(-out.y, out.x)
			for half in [-1.0, 1.0]:
				# (each side in two halves, so the one with the door can leave it open)
				var mid: Vector2 = out * (R + 0.12) + along * half * (R + 0.4) * 0.5
				if absf(angle_difference(ang_of.call(mid), door_a)) < door_half + 0.35 and absf(angle_difference(ang_of.call(out), door_a)) < PI * 0.25:
					continue
				var xf := Transform3D(Basis(Vector3.UP, -side * PI * 0.5), o3 + Vector3(mid.x, (base + foot) * 0.5, mid.y))
				_block(kit, Vector3(0.62, base - foot + 0.25, R + 0.4), xf, _stone.darkened(0.1), _mossy * 0.6)
	# The floor inside, and the steps up to the door.
	_dim = 0.8
	if round_body:
		kit.add_primitive(MeshKit.cylinder(Ri + 0.05, Ri + 0.05, 0.1, 20), Transform3D(Basis(), o3 + Vector3(0, base - 0.05, 0)), Color(_stone.darkened(0.15), _dim), 0.0, 0.05)
	else:
		_block(kit, Vector3(Ri * 2.0 + 0.1, 0.1, Ri * 2.0 + 0.1), Transform3D(Basis(), o3 + Vector3(0, base - 0.05, 0)), _stone.darkened(0.15))
	_solid(Vector3(Ri * 2.0, base - foot, Ri * 2.0), Transform3D(Basis(), o3 + Vector3(0, (base + foot) * 0.5, 0)))
	_dim = 1.0
	var door_dir := Vector2(cos(door_a), sin(door_a))
	var door_edge := c + door_dir * (R + 0.35)
	if base - _gy(door_edge.x + door_dir.x, door_edge.y + door_dir.y) > 0.25:
		_steps(kit, rng, door_edge, door_dir, 1.5, base)
	# The wall, course by course: blocks the wall's thickness deep, left out at the doorway, the slits, and where the
	# top has crumbled.
	for row in courses:
		var y0 := base + row * course
		if round_body:
			var rm := R - thick * 0.5
			var n := maxi(8, roundi(TAU * rm / ((_blen.x + _blen.y) * 0.5)))
			var off := (0.5 if row % 2 == 1 else 0.0) * TAU / n
			for i in n:
				var a := off + TAU * i / n
				if gap.call(a, row):
					continue
				var p := Vector3(cos(a), 0, sin(a)) * rm
				_block(kit, Vector3(thick, course - 0.02, TAU * R / n * 1.02), Transform3D(Basis(Vector3.UP, -a), o3 + p + Vector3(0, y0 + course * 0.5, 0)), _shade(rng), _mossy * 0.35 if row == courses - 1 else 0.0)
		else:
			for side in 4:
				var out := Vector2(1, 0).rotated(side * PI * 0.5)
				var along := Vector2(-out.y, out.x)
				# Each side runs from one corner to the next: on even courses it takes the corner it starts at, on odd
				# ones the corner it ends at (so the corners interlock, course by course).
				var s := -R if row % 2 == 0 else -R + thick
				var end := R - thick if row % 2 == 0 else R
				var first := true
				while s < end - 0.05:
					var e := minf(s + rng.randf_range(_blen.x, _blen.y), end)
					if end - e < 0.3:
						e = end
					var mid := (s + e) * 0.5
					var p2 := out * (R - thick * 0.5) + along * mid
					s = e
					if gap.call(ang_of.call(p2), row):
						continue
					var quoin := (first and row % 2 == 0) or (e >= R - 0.01 and row % 2 == 1)
					first = false
					var col := _shade(rng).lightened(0.06) if quoin else _shade(rng)
					_block(kit, Vector3(thick, course - 0.02, e - (mid * 2.0 - e) - 0.03), Transform3D(Basis(Vector3.UP, -side * PI * 0.5), o3 + Vector3(p2.x, y0 + course * 0.5, p2.y)), col, _mossy * 0.35 if row == courses - 1 else 0.0)
	# Over the doorway: a lintel stone.
	var lin := c + door_dir * (R - thick * 0.5)
	_block(kit, Vector3(thick + 0.08, course * 0.9, 1.7), Transform3D(Basis(Vector3.UP, -door_a), Vector3(lin.x, base + door_rows * course + course * 0.45, lin.y)), _stone.lightened(0.07), _mossy * 0.4)
	# Bands of stones a little proud at each floor, outside.
	var storey := 3.3
	var floors: Array = []
	var fy := base + storey
	while fy < top - 2.4:
		floors.append(snappedf(fy - base, course) + base)
		fy += storey
	for y: float in floors:
		if round_body:
			var n := maxi(12, roundi(TAU * R / 0.9))
			for i in n:
				var a := TAU * (i + 0.5) / n
				if absf(angle_difference(a, bite_a)) < bite_w * 0.8 and y > top - bite_rows * course - 0.5:
					continue
				_block(kit, Vector3(0.24, 0.2, TAU * (R + 0.06) / n * 1.05), Transform3D(Basis(Vector3.UP, -a), o3 + Vector3(cos(a), 0, sin(a)) * (R + 0.06) + Vector3(0, y - 0.1, 0)), _stone.lightened(0.04), _mossy * 0.5)
		else:
			for side in 4:
				var out := Vector2(1, 0).rotated(side * PI * 0.5)
				var p := out * (R + 0.06)
				_block(kit, Vector3(0.24, 0.2, R * 2.0 + 0.24 + (0.24 if side % 2 == 0 else 0.0)), Transform3D(Basis(Vector3.UP, -side * PI * 0.5), o3 + Vector3(p.x, y - 0.1, p.y)), _stone.lightened(0.04), _mossy * 0.5)
	# The body you bump into: a ring of boxes round the wall (the doorway left open below its lintel).
	var segs := 20 if round_body else 16
	for i in segs:
		var a := TAU * (i + 0.5) / segs
		var p: Vector2
		var b: Basis
		var w: float
		if round_body:
			p = Vector2(cos(a), sin(a)) * (R - thick * 0.5)
			b = Basis(Vector3.UP, -a)
			w = TAU * R / segs + 0.05
		else:
			var side := i / 4
			var out := Vector2(1, 0).rotated(side * PI * 0.5)
			var along := Vector2(-out.y, out.x)
			var k := i % 4
			p = out * (R - thick * 0.5) + along * (-R + R * 0.5 * (k + 0.5))
			b = Basis(Vector3.UP, -side * PI * 0.5)
			w = R * 0.5 + 0.02
			a = ang_of.call(p)
		var lo := foot
		if absf(angle_difference(a, door_a)) < door_half + (0.5 / R):
			lo = base + door_rows * course
		_solid(Vector3(thick, top - lo, w), Transform3D(b, o3 + Vector3(p.x, (top + lo) * 0.5, p.y)))
	# --- Inside: the stair, round the inside of the wall, and the floors it passes up through.
	var end_s := 0.0
	var rs := Ri - 0.5                       # the stair's middle line: a circle, in a square tower too (a square
	var perim := TAU * rs                    # one's steps would pile into each other at its corners)
	var rise := 0.25
	var run := 0.42
	var turn := 1.0 if rng.randf() < 0.5 else -1.0
	var s0 := (door_a + turn * 0.9) * rs
	var steps := ceili((top - base) / rise) if with_stair else 0
	var tread_y := func(s: float) -> Array:   # the heights of the treads near ring position s
		var out: Array = []
		for k in steps:
			var sk := s0 + turn * k * run
			var d := absf(fposmod(sk - s + perim * 0.5, perim) - perim * 0.5)
			if d < run * 1.7:
				out.append(base + (k + 1) * rise)
		return out
	if with_stair:
		_dim = 0.85
		for k in steps:
			var sk := s0 + turn * k * run
			var at: Array = _tread_at(true, sk, rs)
			var p2: Vector2 = at[0]
			var out: Vector2 = at[1]
			var y := minf(base + (k + 1) * rise, top)
			var bottom := maxf(y - 0.45, base)
			# The flight's first steps up from each floor stand solid on it (no gap under them to bump into).
			for fl: float in [base] + floors:
				if y > fl and y - fl < 2.6:
					bottom = minf(bottom, fl)
			var xf := Transform3D(Basis(Vector3.UP, -atan2(out.y, out.x)), o3 + Vector3(p2.x, (y + bottom) * 0.5, p2.y))
			_block(kit, Vector3(1.0, y - bottom, run + 0.04), xf, _shade(rng), 0.0)
			_solid(Vector3(1.0, y - bottom, run + 0.04), xf)
			end_s = sk
		# The floors: a middle part inside the stair's ring, and boards over the ring itself except where the stair
		# comes up through (or would bump your head).
		var r_in := Ri - 1.0
		var wood := Color(0.42, 0.3, 0.2)
		var slots := maxi(12, roundi(perim / 0.5))
		var layers: Array = floors.duplicate()
		layers.append(top)
		for y: float in layers:
			var is_top: bool = y == top
			_dim = 1.0 if is_top else 0.8
			var mat := _stone.lightened(0.02) if is_top else wood
			kit.add_primitive(MeshKit.cylinder(r_in + 0.02, r_in + 0.02, 0.2, 18), Transform3D(Basis(), o3 + Vector3(0, y - 0.1, 0)), Color(mat, _dim), 0.0, 0.05)
			var disc := CollisionShape3D.new()
			var cyl := CylinderShape3D.new()
			cyl.radius = r_in
			cyl.height = 0.2
			disc.shape = cyl
			disc.position = o3 + Vector3(0, y - 0.1, 0)
			_shapes.add_child(disc)
			if not round_body:   # the square room's corners, outside the stair's ring
				for cx in [-1.0, 1.0]:
					for cz in [-1.0, 1.0]:
						var cxf := Transform3D(Basis(), o3 + Vector3(cx * (Ri - 0.25), y - 0.1, cz * (Ri - 0.25)))
						_block(kit, Vector3(0.5, 0.2, 0.5), cxf, mat)
						_solid(Vector3(0.5, 0.2, 0.5), cxf)
			for i in slots:
				var s := perim * (i + 0.5) / slots
				var clash := false
				for ty: float in tread_y.call(s):
					if ty > y - 2.45 and ty < y + 0.05:   # (head room going up past it: the floor's 0.2 thick)
						clash = true
				if clash:
					continue
				var at: Array = _tread_at(true, s, rs)
				var p2: Vector2 = at[0]
				var out: Vector2 = at[1]
				var xf := Transform3D(Basis(Vector3.UP, -atan2(out.y, out.x)), o3 + Vector3(p2.x, y - 0.1, p2.y))
				_block(kit, Vector3(1.04, 0.2, perim / slots + 0.05), xf, mat.darkened(rng.randf_range(0.0, 0.08)), _mossy * 0.5 if is_top else 0.0)
				_solid(Vector3(1.04, 0.2, perim / slots + 0.05), xf)
		_dim = 1.0
	# --- The top: corbels round the outside carrying a parapet a little wider than the tower, merlons along it.
	var bite_hit := func(a: float) -> bool: return absf(angle_difference(a, bite_a)) < bite_w * 0.9
	var pr := R + 0.16
	var n3 := maxi(10, roundi(TAU * pr / 0.75)) if round_body else 16
	for i in n3:
		var a := TAU * (i + 0.5) / n3
		var p: Vector2
		var b: Basis
		var w: float
		var outv := Vector2(cos(a), sin(a))
		if round_body:
			p = Vector2(cos(a), sin(a)) * pr
			b = Basis(Vector3.UP, -a)
			w = TAU * pr / n3 * 1.04
		else:
			var side := i / 4
			var k := i % 4
			var out := Vector2(1, 0).rotated(side * PI * 0.5)
			var along := Vector2(-out.y, out.x)
			p = out * pr + along * (-pr + pr * 0.5 * (k + 0.5))
			b = Basis(Vector3.UP, -side * PI * 0.5)
			w = pr * 0.5 + 0.02
			a = ang_of.call(p)
			outv = out
		if bite_hit.call(a) or (not with_stair and rng.randf() < 0.3):
			continue
		# The corbel under it.
		var cp := p - outv * 0.12
		_block(kit, Vector3(0.36, 0.34, 0.3), Transform3D(b, o3 + Vector3(cp.x, top - 0.42, cp.y)), _shade(rng).darkened(0.05), 0.0)
		# The parapet course, and a merlon on every other one.
		_block(kit, Vector3(0.42, 0.6, w), Transform3D(b, o3 + Vector3(p.x, top + 0.0, p.y)), _shade(rng), _mossy * 0.5)
		_solid(Vector3(0.42, 0.9, w), Transform3D(b, o3 + Vector3(p.x, top + 0.15, p.y)))
		if i % 2 == 0 and rng.randf() > 0.15:
			var h := rng.randf_range(0.55, 0.75)
			_block(kit, Vector3(0.42, h, w * 0.92), Transform3D(b, o3 + Vector3(p.x, top + 0.3 + h * 0.5, p.y)), _shade(rng), _mossy)
			_solid(Vector3(0.42, h, w * 0.92), Transform3D(b, o3 + Vector3(p.x, top + 0.3 + h * 0.5, p.y)))
	# Vines down the outside in damp country, and what's fallen off the top below.
	if _mossy > 0.3:
		for k in rng.randi_range(2, 4):
			var a := rng.randf() * TAU
			if absf(angle_difference(a, door_a)) < 0.5:
				continue
			_vine(kit, rng, o3 + Vector3(cos(a), 0, sin(a)) * (R + 0.04) + Vector3(0, top - 0.5, 0), Vector3(cos(a), 0, sin(a)), rng.randf_range(2.0, minf(height * 0.6, 7.0)))
	_rubble(kit, rng, c + Vector2(cos(bite_a), sin(bite_a)) * (R + 1.5), 2.5, rng.randi_range(5, 9))
	_rubble(kit, rng, c, R + 3.5, rng.randi_range(3, 6))
	# The chest: on the top, across from where the stair comes up.
	var end_at: Array = _tread_at(true, end_s, rs) if with_stair else [Vector2(cos(door_a), sin(door_a)) * rs, Vector2(cos(door_a), sin(door_a))]
	var ea: float = ang_of.call(end_at[0] as Vector2)
	var chest_a := ea + PI
	var cr := minf(Ri - 1.4, 0.9) if with_stair else 0.0
	var cy := top if with_stair else base
	return Transform3D(Basis(Vector3.UP, -chest_a + PI * 0.5), o3 + Vector3(cos(chest_a), 0, sin(chest_a)) * maxf(cr, 0.0) + Vector3(0, cy, 0))


# --- Cave vaults --------------------------------------------------------------------------------

## The cave vaults (planned with the caves: see Caves._dress): a square stone room built into a deep chamber, its
## doorway toward where you come in, piers at its corners, a dais at the back with a stone coffer, and two braziers
## of glowing crystal lighting it.
func build_vaults(vaults: Array) -> void:
	_mat = ArtStyle.painted({"brush_strength": 0.3, "rim_amount": 0.2})
	var glow_mat := StandardMaterial3D.new()
	glow_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	glow_mat.albedo_color = Color(0.55, 0.95, 1.0)
	for i in vaults.size():
		var at: Vector3 = vaults[i][0]
		var rng := RandomNumberGenerator.new()
		rng.seed = hash([Game.world_seed, "vault", i])
		_frame = Transform3D(Basis(Vector3.UP, float(vaults[i][1])), at)
		_stone = Color(0.5, 0.52, 0.56).lerp(Game.palette.rock, 0.3)
		_mossy = 0.0
		_shapes = StaticBody3D.new()
		_shapes.collision_layer = TerrainChunk.LAYER_SOLID
		_shapes.collision_mask = 0
		_shapes.transform = _frame
		add_child(_shapes)
		var kit := MeshKit.new(hash([Game.world_seed, "vault", i]))
		var h := Caves.VAULT_HALF
		var floor_y := 0.1
		# A footing under it all (the cave's floor is rough), and the flagstones on it.
		_block(kit, Vector3(h * 2.0 + 0.5, 0.9, h * 2.0 + 0.5), Transform3D(Basis(), Vector3(0, floor_y - 0.45 - 0.02, 0)), _stone.darkened(0.2))
		_solid(Vector3(h * 2.0 + 0.5, 0.9, h * 2.0 + 0.5), Transform3D(Basis(), Vector3(0, floor_y - 0.45, 0)))
		var n := 5
		var slab := (h * 2.0 - 0.6) / n
		for a in n:
			for b in n:
				if rng.randf() < 0.08:
					continue
				var p := Vector3(-h + 0.3 + slab * (a + 0.5), floor_y - 0.03, -h + 0.3 + slab * (b + 0.5))
				_block(kit, Vector3(slab - 0.05, 0.08, slab - 0.05), Transform3D(Basis(Vector3.UP, rng.randf_range(-0.03, 0.03)), p), _stone.lightened(rng.randf_range(-0.04, 0.08)))
		# Walls round it, the doorway in the front (-z) one.
		var wall_h := 2.6
		_wall(kit, rng, Vector2(-h, h), Vector2(h, h), floor_y, wall_h, 0.5, [], 2.2, 0.35)
		_wall(kit, rng, Vector2(-h, -h), Vector2(-h, h), floor_y, wall_h, 0.5, [], 2.2, 0.35)
		_wall(kit, rng, Vector2(h, h), Vector2(h, -h), floor_y, wall_h, 0.5, [], 2.2, 0.35)
		_wall(kit, rng, Vector2(h, -h), Vector2(-h, -h), floor_y, wall_h, 0.5, [[h - 0.75, h + 0.75]], 2.1, 0.35)
		for sx in [-1.0, 1.0]:
			for sz in [-1.0, 1.0]:
				var p := Vector3(sx * (h - 0.6), floor_y + 1.45, sz * (h - 0.6))
				_block(kit, Vector3(0.55, 2.9, 0.55), Transform3D(Basis(), p), _shade(rng).darkened(0.05))
				_solid(Vector3(0.55, 2.9, 0.55), Transform3D(Basis(), p))
		# The dais and the coffer on it.
		var chest_at: Vector3 = Caves.VAULT_CHEST
		var dais := Vector3(0, (floor_y + chest_at.y) * 0.5, chest_at.z)
		_block(kit, Vector3(2.6, chest_at.y - floor_y, 1.5), Transform3D(Basis(), dais), _stone.lightened(0.04))
		_solid(Vector3(2.6, chest_at.y - floor_y, 1.5), Transform3D(Basis(), dais))
		_chest(kit, Transform3D(Basis(), chest_at), i, "vault_chest_%d" % i, true)
		# Braziers either side, heaped with glowing crystal, and the light they give.
		var glow := MeshKit.new(i + 31)
		for sx in [-1.0, 1.0]:
			var bp := Vector3(sx * 1.55, floor_y, chest_at.z - 0.2)
			kit.add_primitive(MeshKit.cylinder(0.16, 0.22, 0.7, 10), Transform3D(Basis(), bp + Vector3(0, 0.35, 0)), _stone.darkened(0.1), 0.0, 0.04)
			kit.add_primitive(MeshKit.cylinder(0.34, 0.2, 0.22, 12), Transform3D(Basis(), bp + Vector3(0, 0.81, 0)), _stone.darkened(0.05), 0.0, 0.04)
			_solid(Vector3(0.6, 0.92, 0.6), Transform3D(Basis(), bp + Vector3(0, 0.46, 0)))
			for k in 4:
				var a := TAU * k / 4.0 + rng.randf() * 0.5
				var tip := Vector3(cos(a) * 0.08, 0.28 + rng.randf() * 0.12, sin(a) * 0.08)
				glow.loft([bp + Vector3(cos(a) * 0.1, 0.88, sin(a) * 0.1), bp + Vector3(0, 0.88, 0) + tip], [0.06, 0.005], 5, Color.WHITE)
		var gm := MeshInstance3D.new()
		gm.mesh = glow.commit(glow_mat)
		gm.transform = _frame
		gm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(gm)
		var light := OmniLight3D.new()
		light.light_color = Color(0.55, 0.9, 1.0)
		light.light_energy = 1.3
		light.omni_range = 7.5
		light.shadow_enabled = false
		light.position = _frame * Vector3(0, 1.6, chest_at.z - 0.4)
		light.distance_fade_enabled = true   # (off when you're nowhere near)
		light.distance_fade_begin = 45.0
		light.distance_fade_length = 15.0
		add_child(light)
		_rubble(kit, rng, Vector2(0, -h * 0.2), h * 0.7, rng.randi_range(2, 4), floor_y)
		var mi := MeshInstance3D.new()
		mi.mesh = kit.commit(_mat)
		mi.transform = _frame
		mi.visibility_range_end = 90.0
		add_child(mi)
		CaveShade.apply(mi, CaveShade.at(at + Vector3(0, 1.0, 0)))


# --- The chest ----------------------------------------------------------------------------------

## The ruin's chest: an old iron-bound box, at `xf` (frame). Interact opens it (see GameActions.open_cache).
func _chest(kit: MeshKit, xf: Transform3D, index: int, key := "", stone := false) -> void:
	var wood := Color(0.34, 0.24, 0.16) if not stone else _stone.lightened(0.08)
	var iron := Color(0.26, 0.25, 0.27) if not stone else Color(0.78, 0.64, 0.32)
	var b := xf.basis
	var o := xf.origin
	_part(kit, Vector3(1.0, 0.5, 0.62), Transform3D(b, o + b * Vector3(0, 0.25, 0)), wood)
	_part(kit, Vector3(1.04, 0.18, 0.66), Transform3D(b, o + b * Vector3(0, 0.59, 0)), wood.lightened(0.06))
	for x in [-0.36, 0.36]:
		_part(kit, Vector3(0.07, 0.7, 0.7), Transform3D(b, o + b * Vector3(x, 0.34, 0)), iron)
	_part(kit, Vector3(0.14, 0.18, 0.06), Transform3D(b, o + b * Vector3(0, 0.44, -0.34)), Color(0.72, 0.6, 0.3))
	var body := StaticBody3D.new()
	body.collision_layer = TerrainChunk.LAYER_INTERACT | TerrainChunk.LAYER_SOLID
	body.collision_mask = 0
	body.transform = _frame * xf
	body.set_meta("loot_key", key if key != "" else "ruin_chest_%d" % index)
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(1.04, 0.7, 0.68)
	cs.shape = box
	cs.position.y = 0.35
	body.add_child(cs)
	add_child(body)


func _part(kit: MeshKit, size: Vector3, xf: Transform3D, col: Color) -> void:
	kit.add_primitive(_box, Transform3D(xf.basis.scaled_local(size), xf.origin), col, 0.0, 0.04)
