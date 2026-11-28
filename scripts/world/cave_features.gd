class_name CaveFeatures
extends Node3D
## The things inside caves that aren't ground: supply chests, glowing fungus, dripstone (hanging stalactites,
## pillars), rubble, still pools, glowing moss and glow-worms, old miners' camps, old mine workings (timbered and
## railed), the remains of lost explorers, cave beasts' lairs, waterfalls from the ceilings, the glow of crystal
## deposits and water dripping from the ceilings, placed where the cave plan put them. The rock itself comes from VoxelTerrain,
## so these simply stand in the real caves. Built once per world; the many small pieces are merged into a few meshes
## per area (with how much sky each piece sees baked into its colour's alpha, see painted.gdshader).
## (Ore, crystals and stalagmites are chunk resources: see ChunkGenerator._place_cave_resources.)

## Cave things are only seen from inside the caves: past this they aren't drawn (from the surface they were drawn
## through the ground).
const SEEN_WITHIN := 50.0

var _lights: Array = []
var _time := 0.0


func build(plan: Dictionary) -> void:
	if plan.is_empty():
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([Game.world_seed, "features"])
	_build_mouths(plan, rng)
	_build_glowcaps(plan.glow, rng)
	if plan.has("stalactites"):
		_build_dressing(plan, rng)
		var bats := CaveBats.new()
		add_child(bats)
		bats.setup(plan.roosts)
	else:
		_build_chests(plan)
		_commit_areas()


## The supply chests: the same chest as the one you can build, set down facing the most open way (a camp's faces
## its camp), merged into the area's mesh.
func _build_chests(plan: Dictionary) -> void:
	for k in plan.chests.size():
		var c: Vector3 = plan.chests[k]
		var face := _open_way(plan, c, k)
		for cp: Array in plan.get("camps", []):
			var to: Vector3 = (cp[0] as Vector3) - c
			to.y = 0.0
			if to.length() < 3.0 and to.length() > 0.1:
				face = to.normalized()
		var xf := Transform3D(Basis(Vector3.UP, atan2(face.x, face.z)), c - Vector3(0, 0.04, 0))
		_place("chest", xf)
		var body := StaticBody3D.new()
		body.collision_layer = TerrainChunk.LAYER_INTERACT | TerrainChunk.LAYER_SOLID
		body.collision_mask = 0
		body.transform = xf
		body.set_meta("loot_key", "cave_chest_%d" % k)
		var cs := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(0.96, 0.62, 0.62)
		cs.shape = box
		cs.position.y = 0.31
		body.add_child(cs)
		add_child(body)


## Which way (level) from `at` has the most room, trying eight ways starting from `turn`'s.
static func _open_way(plan: Dictionary, at: Vector3, turn: int) -> Vector3:
	var best := Vector3.FORWARD
	var most := -1.0
	for i in 8:
		var a := TAU * float(i + turn) / 8.0
		var d := Vector3(cos(a), 0, sin(a))
		var room := Caves.side_room(plan, at + Vector3(0, 0.4, 0), d, 4.0)
		if room > most + 0.05:
			most = room
			best = d
	return best


func _build_glowcaps(glow: Array, rng: RandomNumberGenerator) -> void:
	var kinds := ["glowcap_0", "glowcap_1", "glowcap_2"]
	var k := 0
	for g: Vector3 in glow:
		var key: String = kinds[rng.randi() % kinds.size()]
		if not Game.flora.has_mesh(key):
			continue
		var mi := MeshInstance3D.new()
		mi.mesh = Game.flora.mesh(key)
		mi.position = g
		mi.rotation.y = rng.randf() * TAU
		mi.scale = Vector3.ONE * rng.randf_range(0.8, 1.3)
		mi.visibility_range_end = SEEN_WITHIN
		add_child(mi)
		CaveShade.apply(mi, CaveShade.at(g))
		# Many of them cast a pool of their glow on the floor and walls round them (each light is only drawn near the
		# camera: see distance_fade).
		if k % 3 == 0 and _lights.size() < 45:
			var light := OmniLight3D.new()
			light.light_color = Game.palette.glow
			light.light_energy = 1.0
			light.omni_range = 7.5
			light.omni_attenuation = 1.5
			light.position = g + Vector3(0, 0.5, 0)
			light.distance_fade_enabled = true   # off the lighting work when you're nowhere near
			light.distance_fade_begin = SEEN_WITHIN - 10.0
			light.distance_fade_length = 10.0
			add_child(light)
			_lights.append(light)
		k += 1


func _cube(size: Vector3) -> BoxMesh:
	var b := BoxMesh.new()
	b.size = size
	return b


func _process(delta: float) -> void:
	_time += delta
	for light: OmniLight3D in _lights:
		light.light_energy = 0.8 + sin(_time * 1.3 + light.position.x) * 0.12
	for l: OmniLight3D in _lanterns:
		l.light_energy = 1.1 + 0.15 * sin(_time * 9.0 + l.position.z) * sin(_time * 4.3)
	_check -= delta
	if _check <= 0.0:
		_check = 0.5
		_wake_nearby()
		if _shaft_mat:
			var day := Game.daylight()
			_shaft_mat.set_shader_parameter("day", day)
			var cam := get_viewport().get_camera_3d()
			if cam:
				for sh: Array in _shafts:
					var p := sh[0] as CPUParticles3D
					var on := day > 0.2 and cam.global_position.distance_squared_to(sh[1]) < 35.0 * 35.0
					if p.emitting != on:
						p.emitting = on


# --- Cave mouths ---------------------------------------------------------------------------------

## Each mouth framed so it reads as a cave from down the slope: an arch of half-buried stones over the opening, a
## boulder to each side at its foot. Seen from much further off than the dressing inside (one mesh per mouth).
func _build_mouths(plan: Dictionary, rng: RandomNumberGenerator) -> void:
	var gen: WorldGen = Game.world_gen
	var mat := ArtStyle.painted({"brush_strength": 0.25, "rim_amount": 0.15})
	for e in plan.roots.size():
		var root: Dictionary = plan.nodes[plan.roots[e]]
		var mouth: Vector3 = root.p
		var inward := Vector3.ZERO
		for sg: Array in plan.segs:
			if (sg[0] as Vector3).distance_to(mouth) < 0.3:
				inward = (sg[1] as Vector3) - mouth
				break
		inward.y = 0.0
		if inward.length() < 0.1:
			continue
		inward = inward.normalized()
		var side := inward.cross(Vector3.UP).normalized()
		var stone: Color = Caves.rock_color(plan, mouth, 0.0).lerp(Game.palette.rock, 0.5)
		var kit := MeshKit.new(e + 77)
		var r := float(root.r)
		var placed := 0
		# The arch: stones round the top and sides of the opening, pushed out of the void and bedded in the ground.
		for k in 11:
			var a := lerpf(0.08, 0.92, k / 10.0) * PI + rng.randf_range(-0.05, 0.05)
			var size := rng.randf_range(0.55, 0.85) * (1.0 + 0.45 * sin(a))   # bigger over the top (the lintel)
			var p := mouth + side * cos(a) * r * 1.05 + Vector3.UP * sin(a) * r * 0.95 - inward * 0.6
			var ground := gen.get_height(p.x, p.z)
			if p.y > ground + size * 0.25:
				p.y = ground + size * 0.25   # on the slope, not hanging in the air
			if p.y < ground - size * 0.8:
				continue   # buried: nothing would show
			# Then out of the opening (the slope over it has been cut away): the stones sit in the rim, never in the
			# way in. Outward from the mouth's middle and up the slope.
			var clear := true
			for it in 10:
				var vd := Caves.void_distance(plan, p)
				if vd >= size * 0.4:
					break
				var away := p - mouth
				away.y = maxf(away.y, 0.0) + 0.5
				p += away.normalized() * (size * 0.4 - vd + 0.05)
				clear = it < 9
			if not clear or p.y > gen.get_height(p.x, p.z) + size * 0.4:
				continue   # nowhere it could sit on the rim
			var b := Basis(Vector3(rng.randf(), rng.randf(), rng.randf()).normalized(), rng.randf() * TAU)
			kit.add_primitive(MeshKit.sphere(1.0, 8, 5), Transform3D(b.scaled(Vector3(size * 1.3, size * 0.8, size)), p),
				Color(stone.darkened(rng.randf_range(0.0, 0.25)), 1.0), 0.3, 0.06)
			placed += 1
		# A boulder to each side at the foot of the mouth (solid: you walk round them).
		for sgn: float in [-1.0, 1.0]:
			var size := rng.randf_range(0.7, 1.15)
			var p := mouth + side * sgn * (r + size * 0.9) - inward * rng.randf_range(0.8, 1.8)
			if Caves.void_distance(plan, p) < size:
				continue
			p.y = ChunkGenerator.lowest_ground(gen, p.x, p.z, size * 1.1, size * 1.1) + size * 0.25   # (its downhill side too)
			kit.add_primitive(MeshKit.sphere(1.0, 9, 6), Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(size * 1.2, size * 0.85, size)), p),
				Color(stone.darkened(rng.randf_range(0.05, 0.2)), 1.0), 0.3, 0.06)
			_solid(self, p + Vector3(0, size * 0.2, 0), Vector3(size * 1.6, size * 1.2, size * 1.4))
			placed += 1
		_shaft(mouth, inward, r)
		if placed == 0:
			continue
		var mi := MeshInstance3D.new()
		mi.mesh = _recentred(kit.commit(mat), mouth)
		mi.position = mouth
		mi.visibility_range_end = 220.0
		add_child(mi)


static var _shaft_mat: ShaderMaterial
var _shafts: Array = []   ## [dust particles, mouth] (the dust only drifts while you're near)

## Daylight slanting in through a mouth (crossed quads of glowing air, see light_shaft.gdshader) with dust drifting in
## it: from the opening, in and down to the floor a few metres inside.
func _shaft(mouth: Vector3, inward: Vector3, r: float) -> void:
	if not _shaft_mat:
		_shaft_mat = ShaderMaterial.new()
		_shaft_mat.shader = preload("res://shaders/light_shaft.gdshader")
	var top := mouth + Vector3(0, r * 0.55, 0) - inward * 0.4
	var dir := (inward + Vector3(0, -0.55, 0)).normalized()
	var length := r * 3.2
	var width := r * 1.4
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var side := inward.cross(Vector3.UP).normalized()
	for across: Vector3 in [side, dir.cross(side).normalized()]:
		var corners := [top - across * width * 0.5, top + across * width * 0.5,
			top + dir * length + across * width * 0.75, top + dir * length - across * width * 0.75]
		var uvs := [Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)]
		for k: int in [0, 1, 2, 0, 2, 3]:
			st.set_uv(uvs[k])
			st.add_vertex((corners[k] as Vector3) - mouth)
	st.generate_normals()
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = _shaft_mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.position = mouth
	mi.visibility_range_end = 90.0
	add_child(mi)
	var dust := Effects.dust_drift()
	dust.amount = 26
	dust.emission_box_extents = Vector3(width * 0.4, r * 0.5, length * 0.35)
	dust.initial_velocity_min = 0.05
	dust.initial_velocity_max = 0.2
	dust.direction = Vector3(0, -0.2, 0)
	dust.gravity = Vector3(0, -0.01, 0)
	dust.scale_amount_min = 0.015
	dust.scale_amount_max = 0.035
	dust.color = Color(1.0, 0.95, 0.85, 0.5)
	add_child(dust)
	dust.global_transform = Transform3D(Basis.looking_at(dir, Vector3.UP), top + dir * length * 0.45)
	_shafts.append([dust, mouth])


# --- Dressing -------------------------------------------------------------------------------------

const AREA := 32.0           ## pieces are merged per area this many metres square
const DRIP_NEAR := 22.0      ## drips only run within this of the camera
const GLOW_COLOURS := [Color(0.35, 1.0, 0.82), Color(0.72, 0.5, 1.0), Color(1.0, 0.72, 0.3)]
const CRYSTAL_COLOURS := [Color(0.45, 0.85, 1.0), Color(0.75, 0.5, 1.0), Color(1.0, 0.5, 0.75)]
const SHROOM_COLOURS := [Color(0.55, 0.4, 1.0), Color(0.3, 0.85, 0.95), Color(1.0, 0.45, 0.7)]
const MAX_GLOW_LIGHTS := 40


## How far above a planned ceiling spot a hanging thing starts, so it's rooted in the rock: the built ceiling can sit
## a little higher than the planned one (the ground mesh only follows it to within its grid), and a thing hung from
## exactly the planned spot would float under it. Up to a metre, but never out through the ground above.
static func _root_lift(top: Vector3) -> float:
	var ground: float = Game.world_gen.get_height(top.x, top.z)
	return clampf(ground - top.y - 0.25, 0.0, 1.0)


static func _drip_colour(theme: int, stone: Color) -> Color:
	match theme:
		Caves.Rock.ICE:
			return Color(0.7, 0.84, 0.94)
		Caves.Rock.SAND:
			return Color(0.72, 0.55, 0.38)
		Caves.Rock.FUNGAL:
			return Color(0.5, 0.42, 0.52)
		Caves.Rock.CRYSTAL:
			return Color(0.42, 0.42, 0.52)
		Caves.Rock.MOSS:
			return stone.lerp(Color(0.4, 0.46, 0.32), 0.4)
	return stone

var _areas := {}             ## Vector2i -> {"rock": MeshKit, "glow": MeshKit, "water": MeshKit, "centre": Vector3}
var _lanterns: Array = []
var _drips: Array = []       ## [CPUParticles3D, ceiling pos]
var _crystals: Array = []    ## [OmniLight3D, resource id]
var _check := 0.0
var k_lights := 0
static var _glow_mat: ShaderMaterial
static var _water_mat: ShaderMaterial


func _area(p: Vector3) -> Dictionary:
	var key := Vector2i(floori(p.x / AREA), floori(p.z / AREA))
	if not _areas.has(key):
		_areas[key] = {"rock": MeshKit.new(hash(key)), "glow": MeshKit.new(hash(key) + 1), "water": MeshKit.new(hash(key) + 2),
			"props": MeshKit.new(0), "props_glow": MeshKit.new(0),
			"centre": Vector3((key.x + 0.5) * AREA, p.y, (key.y + 0.5) * AREA), "n": {"rock": 0, "glow": 0, "water": 0}}
	return _areas[key]


## A colour carrying how much sky this spot sees (the painted shader darkens by it).
static func _lit(c: Color, p: Vector3) -> Color:
	return Color(c, Caves.sky_seen(Game.world_gen.caves, p))


func _build_dressing(plan: Dictionary, rng: RandomNumberGenerator) -> void:
	var pal: WorldPalette = Game.palette
	var drip_col := pal.rock.lerp(Color(0.72, 0.66, 0.56), 0.35)
	# Stalactites: lumpy cones hanging from the ceiling, banded, pale and wet at the tip (clear blue icicles in the
	# ice caves, sandy in the sandstone, tinted in the fungal and crystal caves).
	for st: Array in plan.stalactites:
		var top: Vector3 = st[0]
		var length: float = st[1]
		var a := _area(top)
		var c := _lit(_drip_colour(Caves.theme_at(plan, top), drip_col).lerp(pal.rock, rng.randf() * 0.25), top - Vector3(0, length * 0.5, 0))
		var path: Array = []
		var radii: Array = []
		var lean := Vector3(rng.randf_range(-0.06, 0.06), 0, rng.randf_range(-0.06, 0.06)) * length
		var lift := maxf(_root_lift(top), 0.15)
		path.append(top + Vector3(0, lift, 0))   # the root, up in the rock
		radii.append(0.18 + length * 0.13)
		for i in 6:
			var t := i / 5.0
			path.append(top + Vector3(0, -t * length, 0) + lean * t * t)
			radii.append(lerpf(0.16 + length * 0.12, 0.015, pow(t, 0.75)))
		(a.rock as MeshKit).loft(path, radii, 7, c, Callable(), Callable(), true, true, 0.02)
		a.n.rock += 1
	# Pillars: where a stalactite met a stalagmite long ago, floor to ceiling, waisted in the middle.
	for pl: Array in plan.pillars:
		var foot: Vector3 = pl[0]
		var ceil_y: float = pl[1]
		var r: float = pl[2]
		var a := _area(foot)
		var c := _lit(drip_col, foot + Vector3(0, 1.0, 0))
		var hgt := ceil_y - foot.y + 0.3
		var path: Array = []
		var radii: Array = []
		for i in 7:
			var t := i / 6.0
			path.append(foot + Vector3(0, -0.15 + t * hgt, 0))
			radii.append(r * (1.0 + 0.7 * pow(absf(t - 0.5) * 2.0, 2.0)) * (1.0 + 0.06 * sin(t * 23.0)))
		(a.rock as MeshKit).loft(path, radii, 10, c, func(t: float, _ang: float) -> Color:
			return c.lightened(0.12) if fmod(t * 11.0, 1.0) > 0.7 else c, Callable(), true, true, 0.05)
		a.n.rock += 1
		var body := StaticBody3D.new()
		body.collision_layer = TerrainChunk.LAYER_SOLID
		body.collision_mask = 0
		var cs := CollisionShape3D.new()
		var cyl := CylinderShape3D.new()
		cyl.radius = r * 1.05
		cyl.height = hgt
		cs.shape = cyl
		body.position = foot + Vector3(0, hgt * 0.5 - 0.15, 0)
		body.add_child(cs)
		add_child(body)
	# Rubble: fallen stones heaped at the foot of the walls.
	for rb: Array in plan.rubble:
		var at: Vector3 = rb[0]
		var rad: float = rb[1]
		var a := _area(at)
		for k in rng.randi_range(4, 8):
			var ang := rng.randf() * TAU
			var d := rng.randf() * rad
			var sz := rng.randf_range(0.12, 0.3) * (1.2 - d / rad * 0.5)
			var p := at + Vector3(cos(ang) * d, sz * 0.25 - 0.04, sin(ang) * d)
			(a.rock as MeshKit).add_primitive(MeshKit.sphere(sz, 6, 4), Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(1.2, 0.7, 1.0)), p),
				_lit(_drip_colour(Caves.theme_at(plan, at), pal.rock).darkened(rng.randf_range(0.1, 0.3)), p), 0.25, 0.04)
		a.n.rock += 1
	# Pebbles: small stones scattered along the tunnel floors (on each piece's own flat floor, near its middle).
	var gen: WorldGen = Game.world_gen
	for sg: Array in plan.segs:
		if float(sg[6]) <= Caves.NO_FLOOR * 0.5:
			continue   # a lake's basin
		var a0: Vector3 = sg[0]
		var b0: Vector3 = sg[1]
		var len := a0.distance_to(b0)
		var flat := Vector3(b0.x - a0.x, 0, b0.z - a0.z)
		if flat.length() < 0.5:
			continue
		var sd := flat.normalized().cross(Vector3.UP)
		for k in int(len / 2.5):
			if rng.randf() < 0.45:
				continue
			var t := rng.randf()
			var mid := a0.lerp(b0, t)
			var fl := lerpf(float(sg[6]), float(sg[7]), t)
			var r := lerpf(float(sg[2]), float(sg[3]), t)
			var dy := mid.y - fl
			if dy >= r:
				continue
			var half := sqrt(r * r - dy * dy) * 0.75   # the flat floor's half width, kept clear of the wall's foot
			var p := Vector3(mid.x, fl, mid.z) + sd * rng.randf_range(-half, half)
			if p.y > gen.get_height(p.x, p.z) - 0.4:
				continue   # out in the mouth: the open ground has its own stones
			var a := _area(p)
			var col := _drip_colour(Caves.theme_at(plan, p), pal.rock)
			for n in rng.randi_range(1, 3):
				var sz := rng.randf_range(0.04, 0.11)
				var q := p + Vector3(rng.randf_range(-0.3, 0.3), sz * 0.2 - 0.02, rng.randf_range(-0.3, 0.3))
				(a.rock as MeshKit).add_primitive(MeshKit.sphere(sz, 5, 3), Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(1.3, 0.6, 1.0)), q),
					_lit(col.darkened(rng.randf_range(0.0, 0.3)), q), 0.25, 0.04)
			a.n.rock += 1
	# Underground lakes: still dark water filling the bowl in a chamber's floor, wet stones along the shore.
	for lk: Array in plan.get("lakes", []):
		var at: Vector3 = lk[0]
		var lr: float = lk[1]
		var a := _area(at)
		# (Reaching a little in under the shore all round: the built floor rounds off at the bowl's rim, and the water's
		# edge must never show over it.)
		if lk.size() > 3 and not (lk[3] as PackedVector2Array).is_empty():
			_water_fan(a.water, at, lk[3], Color(0.1, 0.26, 0.3))
		else:
			(a.water as MeshKit).add_primitive(MeshKit.cylinder(lr + 0.35, lr + 0.35, 0.02, 40), Transform3D(Basis(), at - Vector3(0, 0.01, 0)), Color(0.1, 0.26, 0.3), 0.0, 0.0)
		a.n.water += 1
		var stones := int(lr * 5.0)
		for k in stones:
			var ang := TAU * k / stones + rng.randf_range(-0.08, 0.08)
			var p := at + Vector3(cos(ang) * (lr - 0.1), 0.0, sin(ang) * (lr - 0.1))
			if rng.randf() < 0.35:
				continue
			(a.rock as MeshKit).add_primitive(MeshKit.sphere(rng.randf_range(0.1, 0.24), 6, 4), Transform3D(Basis().scaled(Vector3(1.3, 0.5, 1.0)), p),
				_lit(pal.rock.darkened(0.3), p), 0.2, 0.03)
		a.n.rock += 1
	# Crystal caverns: six-sided crystals in clusters, glowing.
	for cr: Array in plan.get("crystals", []):
		var foot: Vector3 = cr[0]
		var dir: Vector3 = cr[1]
		var length: float = cr[2]
		var col: Color = CRYSTAL_COLOURS[int(cr[3])]
		var a := _area(foot)
		for k in rng.randi_range(3, 6):
			var d := (dir + Vector3(rng.randf_range(-0.45, 0.45), rng.randf_range(-0.3, 0.3), rng.randf_range(-0.45, 0.45))).normalized()
			var l := length * (1.0 if k == 0 else rng.randf_range(0.35, 0.75))
			var w := l * rng.randf_range(0.12, 0.17)
			# Rooted well into the rock (the rock curves away under a cluster's outer crystals).
			var base := foot - dir * 0.35 + Vector3(rng.randf_range(-0.15, 0.15), 0, rng.randf_range(-0.15, 0.15)) * (0.0 if k == 0 else 1.0)
			var b := Basis(Quaternion(Vector3.UP, d)) * Basis(Vector3.UP, rng.randf() * TAU)
			var shade := col.darkened(rng.randf_range(0.0, 0.3)).lerp(Color.WHITE, rng.randf_range(0.0, 0.2))
			(a.glow as MeshKit).add_primitive(MeshKit.cylinder(w, w * 1.08, l + 0.35, 6), Transform3D(b, base + d * ((l + 0.35) * 0.5)), shade, 0.0, 0.0)
			(a.glow as MeshKit).add_primitive(MeshKit.cylinder(0.0, w, w * 1.6, 6, false), Transform3D(b, base + d * (l + 0.35 + w * 0.8)), shade.lightened(0.25), 0.0, 0.0)
		a.n.glow += 1
		if k_lights < MAX_GLOW_LIGHTS + 8 and rng.randf() < 0.55:   # crystal caverns get their own share of lights
			_glow_light(foot + dir * length * 0.6 + Vector3(0, 0.3, 0), col, 1.3, 8.0)
		if dir.y > 0.5 and length > 1.0:
			_solid(self, foot + Vector3(0, length * 0.4, 0), Vector3(length * 0.3, length * 0.8, length * 0.3))
	# Vines over the cave mouths and from the ceilings of the green caves; pale roots deeper in.
	for hg: Array in plan.get("hanging", []):
		var top: Vector3 = hg[0]
		var length: float = hg[1]
		var leafy: bool = int(hg[2]) == 0
		var a := _area(top)
		for k in rng.randi_range(3, 6):
			var p := top + Vector3(rng.randf_range(-0.7, 0.7), 0.0, rng.randf_range(-0.7, 0.7))
			if Caves.void_distance(Game.world_gen.caves, p - Vector3(0, 0.4, 0)) > -0.05:
				continue
			# Over a mouth the "ceiling" can be the open sky (the void ends above the ground there): nothing to hang from.
			if p.y > Game.world_gen.get_height(p.x, p.z) - 0.15:
				continue
			var l := length * rng.randf_range(0.5, 1.0)
			var path: Array = []
			var radii: Array = []
			var sway := Vector3(rng.randf_range(-0.15, 0.15), 0, rng.randf_range(-0.15, 0.15))
			var lift := maxf(_root_lift(p), 0.1)
			if lift < 0.45:   # a thin lip of rock: the vine grows over it from the ground on top
				lift = maxf(Game.world_gen.get_height(p.x, p.z) - p.y - 0.03, 0.1)
			path.append(p + Vector3(0, lift, 0))   # grown from up in the rock, so it never hangs from thin air
			radii.append(0.022 if leafy else 0.03)
			for i in 6:
				var t := i / 5.0
				path.append(p + Vector3(0, -l * t, 0) + sway * sin(t * PI) + Vector3(sin(t * 7.0 + p.x), 0, cos(t * 6.0 + p.z)) * 0.03)
				radii.append(lerpf(0.022 if leafy else 0.03, 0.01, t))
			var vc := Color(0.24, 0.36, 0.16) if leafy else Color(0.62, 0.55, 0.44)
			(a.rock as MeshKit).loft(path, radii, 4, _lit(vc, p), Callable(), Callable(), false, true)
			if leafy:
				for i in range(2, 7):
					if rng.randf() < 0.25:
						continue
					var lp: Vector3 = path[i] + Vector3(rng.randf_range(-0.06, 0.06), 0, rng.randf_range(-0.06, 0.06))
					(a.rock as MeshKit).add_primitive(MeshKit.sphere(rng.randf_range(0.06, 0.1), 5, 3),
						Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(1.4, 0.35, 0.8)), lp),
						_lit(Color(0.27, 0.45, 0.18).darkened(rng.randf_range(0.0, 0.25)), lp), 0.1, 0.05)
			elif rng.randf() < 0.5:   # roots fork
				var fork: Vector3 = path[3]
				(a.rock as MeshKit).loft([fork, fork + Vector3(rng.randf_range(-0.3, 0.3), -l * 0.35, rng.randf_range(-0.3, 0.3))], [0.014, 0.006], 4, _lit(vc, fork), Callable(), Callable(), false, true)
		a.n.rock += 1
	# Giant mushrooms in the fungal caves: a pale stalk, a broad glowing cap with gills underneath.
	for sh: Array in plan.get("shrooms", []):
		var foot: Vector3 = sh[0]
		var hgt: float = sh[1]
		var col: Color = SHROOM_COLOURS[int(sh[2])]
		var a := _area(foot)
		var lean := Vector3(rng.randf_range(-0.12, 0.12), 0, rng.randf_range(-0.12, 0.12)) * hgt
		var path: Array = []
		var radii: Array = []
		for i in 5:
			var t := i / 4.0
			path.append(foot + Vector3(0, -0.1 + t * hgt, 0) + lean * t * t)
			radii.append(lerpf(0.16, 0.09, t) * (1.0 + hgt * 0.1))
		(a.rock as MeshKit).loft(path, radii, 8, _lit(Color(0.78, 0.74, 0.66), foot + Vector3(0, 0.5, 0)), Callable(), Callable(), true, false)
		var top: Vector3 = path[4]
		var cap := hgt * 0.42 + 0.25
		(a.glow as MeshKit).add_primitive(MeshKit.sphere(cap, 14, 7), Transform3D(Basis().scaled(Vector3(1.0, 0.42, 1.0)), top + Vector3(0, 0.05, 0)), col, 0.08, 0.04)
		(a.glow as MeshKit).add_primitive(MeshKit.cylinder(cap * 0.95, 0.12, cap * 0.12, 14), Transform3D(Basis(), top - Vector3(0, 0.02, 0)), col.darkened(0.45), 0.0, 0.0)
		a.n.rock += 1
		a.n.glow += 1
		_solid(self, foot + Vector3(0, hgt * 0.5, 0), Vector3(0.36, hgt, 0.36))
		if k_lights < MAX_GLOW_LIGHTS and rng.randf() < 0.4:
			_glow_light(top + Vector3(0, -0.4, 0), col, 0.7, 6.0)
	# Still pools: dark water in a shallow basin cut in the floor (see Caves._dress), a rim of wet stones round it.
	for pool: Array in plan.pools:
		var at: Vector3 = pool[0]          # the water's surface, a little under the floor
		var wr: float = pool[1]            # its reach (in under the rim)
		var pr: float = pool[2] if pool.size() > 2 else wr   # the basin's rim
		var fy: float = pool[3] if pool.size() > 3 else at.y
		var a := _area(at)
		if pool.size() > 4:
			_water_fan(a.water, at, pool[4], Color(0.08, 0.17, 0.2))
		else:
			(a.water as MeshKit).add_primitive(MeshKit.cylinder(wr, wr, 0.02, 24), Transform3D(Basis(), at - Vector3(0, 0.01, 0)), Color(0.08, 0.17, 0.2), 0.0, 0.0)
		a.n.water += 1
		for k in 14:
			var ang := TAU * k / 14.0 + rng.randf_range(-0.1, 0.1)
			var p := Vector3(at.x, fy, at.z) + Vector3(cos(ang) * pr, -0.04, sin(ang) * pr)
			(a.rock as MeshKit).add_primitive(MeshKit.sphere(rng.randf_range(0.12, 0.22), 6, 4), Transform3D(Basis().scaled(Vector3(1.3, 0.55, 1.0)), p),
				_lit(pal.rock.darkened(0.25), p), 0.2, 0.03)
		a.n.rock += 1
	# Glowing moss: soft clumps spread on the wall.
	for m: Array in plan.moss:
		var at: Vector3 = m[0]
		var nrm: Vector3 = m[1]
		var col: Color = GLOW_COLOURS[int(m[2])]
		var a := _area(at)
		var side := nrm.cross(Vector3.UP).normalized()
		for k in rng.randi_range(7, 13):
			var p := at + side * rng.randf_range(-0.7, 0.7) + Vector3(0, rng.randf_range(-0.5, 0.5), 0)
			var sz := rng.randf_range(0.06, 0.16)
			(a.glow as MeshKit).add_primitive(MeshKit.sphere(sz, 6, 3), Transform3D(Basis(Quaternion(Vector3.UP, nrm)).scaled(Vector3(1.0, 0.35, 1.0)), p),
				col.darkened(rng.randf_range(0.0, 0.35)), 0.2, 0.0)
		a.n.glow += 1
		if k_lights < MAX_GLOW_LIGHTS and rng.randf() < 0.3:
			_glow_light(at + nrm * 0.4, col, 0.5, 4.5)
	# Glow-worms: silk threads hanging from the ceiling, a glowing bead at the end of each.
	for w: Array in plan.worms:
		var top: Vector3 = w[0]
		var col: Color = GLOW_COLOURS[int(w[1])]
		var a := _area(top)
		# Threads no longer than a third of the head-room here, each starting in the air just under the ceiling (one
		# that would start in the rock, where the ceiling dips, is left out).
		var under: Variant = Caves.floor_at(Game.world_gen.caves, top - Vector3(0, 0.3, 0))
		var headroom: float = top.y - (under as Vector3).y if under != null else 1.5
		for k in rng.randi_range(8, 16):
			var p := top + Vector3(rng.randf_range(-0.9, 0.9), -0.06, rng.randf_range(-0.9, 0.9))
			var len := minf(rng.randf_range(0.25, 1.3), headroom * 0.33)
			if Caves.void_distance(Game.world_gen.caves, p) > -0.01 or Caves.void_distance(Game.world_gen.caves, p - Vector3(0, len + 0.3, 0)) > -0.01:
				continue
			# Each thread runs up into the rock, so none hangs from the air under the ceiling.
			var anchor := p + Vector3(0, maxf(_root_lift(p), 0.1), 0)
			(a.rock as MeshKit).loft([anchor, p - Vector3(0, len, 0)], [0.006, 0.004], 3, _lit(Color(0.75, 0.78, 0.72), p), Callable(), Callable(), false, false)
			(a.glow as MeshKit).add_primitive(MeshKit.sphere(rng.randf_range(0.014, 0.024), 5, 3), Transform3D(Basis(), p - Vector3(0, len, 0)), col, 0.0, 0.0)
		a.n.rock += 1
		a.n.glow += 1
		if k_lights < MAX_GLOW_LIGHTS and rng.randf() < 0.35:
			_glow_light(top - Vector3(0, 0.8, 0), col, 0.45, 5.0)
	# Old miners' camps.
	for camp: Array in plan.camps:
		_build_camp(plan, camp[0], float(camp[1]), rng)
	_build_chests(plan)
	_build_mines(plan)
	_build_remains(plan)
	_build_lairs(plan)
	_build_falls(plan)
	# Crystal deposits glow (their light goes when they're mined).
	for i in plan.ores.size():
		var o: Array = plan.ores[i]
		if o[1] != "gem_t4" or _crystals.size() >= 16:
			continue
		var p: Vector3 = o[0]
		var cc := Vector2i(floori(p.x / Game.CHUNK_SIZE), floori(p.z / Game.CHUNK_SIZE))
		var l := OmniLight3D.new()
		l.light_color = ItemDB.tier_info(4).color.lightened(0.3)
		l.light_energy = 0.8
		l.omni_range = 5.5
		l.omni_attenuation = 1.6
		l.position = p + Vector3(0, 0.7, 0)
		l.distance_fade_enabled = true
		l.distance_fade_begin = SEEN_WITHIN - 10.0
		l.distance_fade_length = 10.0
		add_child(l)
		_crystals.append([l, "%d_%d_c%d" % [cc.x, cc.y, i]])
	# Water drips: one falling drop at a time from each, run only near the camera.
	for d: Vector3 in plan.drips:
		var fl: Variant = Caves.floor_at(Game.world_gen.caves, d - Vector3(0, 0.3, 0))
		if fl == null:
			continue
		var fall := maxf(d.y - (fl as Vector3).y, 0.3)
		var e := Effects.drip(fall)
		e.position = d
		e.emitting = false
		add_child(e)
		_drips.append([e, d])
	_commit_areas()




## Still water: a level sheet at `at`'s height out to `outline` (round its middle; see Caves._water_shape).
func _water_fan(kit: MeshKit, at: Vector3, outline: PackedVector2Array, col: Color) -> void:
	var n := outline.size()
	for i in n:
		var a := Vector3(at.x, at.y, at.z)
		var b := Vector3(outline[i].x, at.y, outline[i].y)
		var c := Vector3(outline[(i + 1) % n].x, at.y, outline[(i + 1) % n].y)
		if (c - a).cross(b - a).y > 0.0:   # facing up (Godot's front faces are clockwise)
			kit.add_tri(a, b, c, col)
		else:
			kit.add_tri(a, c, b, col)


func _glow_light(at: Vector3, col: Color, energy: float, rng_m: float) -> void:
	k_lights += 1
	var l := OmniLight3D.new()
	l.light_color = col
	l.light_energy = energy
	l.omni_range = rng_m
	l.omni_attenuation = 1.8
	l.position = at
	l.distance_fade_enabled = true
	l.distance_fade_begin = SEEN_WITHIN - 10.0
	l.distance_fade_length = 10.0
	add_child(l)


func _commit_areas() -> void:
	if not _water_mat:
		if not _glow_mat:
			_glow_mat = ShaderMaterial.new()
			_glow_mat.shader = preload("res://shaders/glow_vertex.gdshader")
		_water_mat = ShaderMaterial.new()   # an inky mirror: see cave_water.gdshader
		_water_mat.shader = preload("res://shaders/cave_water.gdshader")
	var rock_mat := ArtStyle.painted({"brush_strength": 0.2, "rim_amount": 0.2})
	for key: Vector2i in _areas:
		var a: Dictionary = _areas[key]
		for part: String in ["rock", "glow", "water"]:
			if int(a.n[part]) == 0:
				continue
			var centre: Vector3 = a.centre
			# Moved to the area's own frame before it's committed: the nudges that keep the parts' faces apart (see
			# MeshKit.commit) are far finer than a float can tell apart a couple of kilometres from the origin.
			var kit: MeshKit = a[part]
			for i in kit.verts.size():
				kit.verts[i] -= centre
			if part != "water":   # the models set down here, already in the area's frame
				kit.append_kit(a["props" if part == "rock" else "props_glow"], Transform3D.IDENTITY)
			if kit.verts.is_empty():
				continue
			var mi := MeshInstance3D.new()
			mi.mesh = kit.commit(rock_mat if part == "rock" else (_glow_mat if part == "glow" else _water_mat))
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if part != "rock" else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
			mi.position = centre
			# Seen only from inside the caves near it (the area's middle plus its reach).
			mi.visibility_range_end = SEEN_WITHIN + AREA * 0.75
			add_child(mi)
	_areas.clear()


## The same mesh with its vertices moved so `centre` is its origin (so it can stand at the centre and be faded by
## distance from there).
static func _recentred(mesh: ArrayMesh, centre: Vector3) -> ArrayMesh:
	var out := ArrayMesh.new()
	for si in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(si)
		var v: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		for i in v.size():
			v[i] -= centre
		arrays[Mesh.ARRAY_VERTEX] = v
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		out.surface_set_material(si, mesh.surface_get_material(si))
	return out


## An abandoned miners' camp, in its own frame (x across, z back; see Caves.CAMP_SPOTS): a dead fire in a ring of
## stones with a pot hanging from a tripod over it and a log to sit on, a canvas tent over a bedroll, crates (one
## stacked on another), sacks and a barrel, a mine cart full of ore, bones, a pick leaning on the crates, and a
## lantern on a post still burning low. The things that need room only go where the cave has it.
func _build_camp(plan: Dictionary, at: Vector3, facing: float, rng: RandomNumberGenerator) -> void:
	var root := Node3D.new()
	root.position = at
	root.rotation.y = facing
	add_child(root)
	var cx := Transform3D(Basis(Vector3.UP, facing), at)
	var sky := Caves.sky_seen(plan, at + Vector3(0, 0.6, 0))
	var k := MeshKit.new(hash(at))
	# The floor under a spot of the camp (in the camp's frame), and whether there's room round it up to a height.
	var ground := func(x: float, z: float) -> Vector3:
		var w: Vector3 = cx * Vector3(x, 0, z)
		var f: Variant = Caves.floor_at(plan, Vector3(w.x, at.y + 0.7, w.z))
		return Vector3(x, ((f as Vector3).y - 0.05 - at.y) if f != null else 0.0, z)
	var fits := func(x: float, z: float, r: float, h: float) -> bool:
		var w: Vector3 = cx * Vector3(x, 0, z)
		for y: float in [0.35, h]:
			if Caves.void_distance(plan, Vector3(w.x, at.y + y, w.z)) > -r:
				return false
		return true
	var put := func(kind: String, p: Vector3, yaw: float, solid: Vector3) -> void:
		var xf := cx * Transform3D(Basis(Vector3.UP, yaw), p)
		_place(kind, xf)
		if solid != Vector3.ZERO:
			_box_solid(Transform3D(xf.basis, xf * Vector3(0, solid.y * 0.5, 0)), solid)
	var wood := Color(0.42, 0.3, 0.2)
	var dark := Color(0.24, 0.17, 0.12)
	var stone := Game.palette.rock.darkened(0.1)
	var iron := Color(0.3, 0.29, 0.3)
	var canvas := Color(0.6, 0.55, 0.43)
	# The dead fire: stones round a bed of ash and two charred logs.
	var fire: Vector3 = ground.call(0.0, 0.0)
	for i in 9:
		var ang := TAU * i / 9.0
		var sp: Vector3 = ground.call(cos(ang) * 0.45, sin(ang) * 0.45)
		k.add_primitive(MeshKit.sphere(0.13, 6, 4), Transform3D(Basis(Vector3.UP, ang).scaled(Vector3(1.2, 0.7, 1.0)), sp + Vector3(0, 0.04, 0)), stone.lightened(rng.randf_range(-0.05, 0.08)), 0.2, 0.04)
	k.add_primitive(MeshKit.cylinder(0.38, 0.4, 0.04, 12), Transform3D(Basis(), fire + Vector3(0, 0.02, 0)), Color(0.32, 0.31, 0.3), 0.0, 0.06)
	for s in [-1.0, 1.0]:
		k.loft([fire + Vector3(-0.3, 0.08, s * 0.08), fire + Vector3(0.3, 0.1, -s * 0.05)], [0.06, 0.05], 6, Color(0.1, 0.09, 0.08))
	# A tripod of poles over it, a blackened pot hanging from a chain.
	var apex := fire + Vector3(0, 1.08, 0)
	for i in 3:
		var ang := TAU * i / 3.0 + 0.4
		var foot: Vector3 = ground.call(cos(ang) * 0.62, sin(ang) * 0.62)
		k.loft([foot - Vector3(0, 0.03, 0), apex + Vector3(cos(ang), 0.6, sin(ang)) * 0.1], [0.028, 0.022], 5, wood.darkened(0.1))
	k.loft([apex, apex - Vector3(0, 0.42, 0)], [0.008, 0.008], 4, iron)
	var pot := apex - Vector3(0, 0.66, 0)
	k.loft([pot - Vector3(0, 0.12, 0), pot - Vector3(0, 0.04, 0), pot + Vector3(0, 0.1, 0)], [0.1, 0.16, 0.14], 10, Color(0.15, 0.14, 0.14), Callable(), Callable(), true, false)
	k.loft([pot + Vector3(-0.14, 0.1, 0), pot + Vector3(0, 0.24, 0), pot + Vector3(0.14, 0.1, 0)], [0.007, 0.007, 0.007], 4, iron)
	# A log to sit on, if there's room for it.
	if fits.call(0.0, -1.0, 0.3, 0.6):
		var lg: Vector3 = ground.call(0.0, -1.0)
		k.loft([lg + Vector3(-0.55, 0.13, 0.02), lg + Vector3(0.0, 0.15, -0.02), lg + Vector3(0.55, 0.13, 0.03)], [0.14, 0.15, 0.13], 8, wood.darkened(0.05),
			func(_t: float, a: float) -> Color: return wood.darkened(0.05) if fposmod(a * 3.0, 1.0) < 0.5 else wood.darkened(0.15))
	# Crates, one stacked on the other, sacks by them.
	var c0: Vector3 = ground.call(1.45, -0.85)
	put.call("crate", c0, 0.15, Vector3(0.72, 0.62, 0.72))
	put.call("crate", c0 + Vector3(0, 0.625, 0), 0.6, Vector3(0.72, 0.62, 0.72))
	if fits.call(2.05, -0.3, 0.38, 0.7):
		put.call("crate", ground.call(2.05, -0.3), -0.25, Vector3(0.72, 0.62, 0.72))
	for sk: Vector3 in [Vector3(0.85, 0, -1.15), Vector3(1.0, 0, -1.55)]:
		if fits.call(sk.x, sk.z, 0.25, 0.5):
			var sp: Vector3 = ground.call(sk.x, sk.z)
			var sb := Basis(Vector3.UP, rng.randf() * TAU)
			k.add_primitive(MeshKit.sphere(0.22, 9, 6), Transform3D(sb.scaled(Vector3(1.0, 1.2, 0.85)), sp + Vector3(0, 0.22, 0)), canvas.darkened(rng.randf_range(0.0, 0.15)), 0.12, 0.08)
			k.loft([sp + Vector3(0, 0.44, 0), sp + Vector3(0, 0.54, 0)], [0.07, 0.04], 6, canvas.darkened(0.2))
	if fits.call(2.1, -1.25, 0.35, 1.0):
		put.call("barrel", ground.call(2.1, -1.25), 0.0, Vector3(0.6, 0.9, 0.6))
	# The cart, full of ore.
	put.call("ore_cart", ground.call(-1.6, 0.6), 0.5, Vector3(0.85, 0.9, 1.15))
	# A tent of canvas over a bedroll, pegged out with ropes (or just the bedroll, if it's too low for a tent).
	var bed: Vector3 = ground.call(0.05, 1.3)
	k.add_primitive(StructureModels._box(Vector3(1.25, 0.05, 0.58)), Transform3D(Basis(), bed + Vector3(0, 0.025, 0)), Color(0.42, 0.22, 0.2), 0.02, 0.06)
	k.add_primitive(MeshKit.cylinder(0.1, 0.1, 0.52, 9), Transform3D(Basis(Vector3.RIGHT, PI * 0.5), bed + Vector3(-0.5, 0.11, 0)), Color(0.5, 0.42, 0.33), 0.03, 0.05)
	var tent := true
	for x: float in [-0.6, 0.05, 0.7]:
		if not fits.call(x, 1.3, 0.2, 1.05):
			tent = false
	if tent:
		var ridge := bed.y + 0.98
		for x: float in [-0.62, 0.72]:
			var pf: Vector3 = ground.call(x, 1.3)
			k.loft([pf - Vector3(0, 0.04, 0), Vector3(x, ridge + 0.06, 1.3)], [0.03, 0.026], 5, wood)
		k.loft([Vector3(-0.68, ridge + 0.03, 1.3), Vector3(0.78, ridge + 0.03, 1.3)], [0.028, 0.028], 5, wood)
		for s: float in [-1.0, 1.0]:
			var foot_z := 1.3 + s * 0.64
			var slope := Vector2(ridge - bed.y, 0.64).length()
			var mid := Vector3(0.05, (ridge + bed.y) * 0.5 + 0.02, 1.3 + s * 0.32)
			var tilt := Basis(Vector3.RIGHT, atan2(ridge - bed.y, s * 0.64))
			k.add_primitive(StructureModels._box(Vector3(1.42, 0.02, slope + 0.04)), Transform3D(tilt, mid + tilt * Vector3(0, 0.03, 0)), canvas.darkened(0.04 if s > 0 else 0.1), 0.02, 0.08)
			# A patch sewn on one side, and the guy ropes to their pegs.
			if s > 0:
				k.add_primitive(StructureModels._box(Vector3(0.3, 0.02, 0.26)), Transform3D(tilt, mid + tilt * Vector3(0.3, 0.05, 0.05)), Color(0.5, 0.38, 0.3), 0.0, 0.04)
			for x: float in [-0.62, 0.72]:
				var peg: Vector3 = ground.call(x + signf(x) * 0.35, foot_z + s * 0.3)
				k.loft([Vector3(x, ridge, 1.3), peg + Vector3(0, 0.08, 0)], [0.006, 0.006], 3, Color(0.7, 0.64, 0.5))
				k.loft([peg - Vector3(0, 0.02, 0), peg + Vector3(0, 0.1, 0)], [0.015, 0.012], 4, wood)
	# Bones of someone who stayed: a skull and a scatter by the tent's mouth.
	var bone := Color(0.82, 0.78, 0.68)
	var bp: Vector3 = ground.call(-0.85, 1.5)
	k.add_primitive(MeshKit.sphere(0.11, 8, 6), Transform3D(Basis(Vector3.UP, 0.7).scaled(Vector3(0.9, 0.85, 1.1)), bp + Vector3(0, 0.09, 0)), bone, 0.0, 0.03)
	for i in 4:
		var a0: Vector3 = bp + Vector3(0.3 + i * 0.1, 0.03, -0.25 + rng.randf_range(-0.1, 0.1))
		k.loft([a0, a0 + Vector3(rng.randf_range(-0.3, 0.3), 0.0, 0.32)], [0.024, 0.02], 5, bone)
	# A pick leaning on the crates.
	var handle_a: Vector3 = ground.call(1.02, -0.4) + Vector3(0, 0.02, 0)
	var handle_b := c0 + Vector3(-0.3, 0.85, 0.2)
	k.loft([handle_a, handle_b], [0.025, 0.022], 6, wood.lightened(0.1))
	k.loft([handle_b + Vector3(-0.25, 0.02, 0.05), handle_b + Vector3(0, 0.06, 0), handle_b + Vector3(0.25, 0.0, -0.05)], [0.02, 0.04, 0.015], 6, iron)
	# The lantern: on a post where there's headroom, else on the stacked crates.
	var lamp: Vector3
	if fits.call(-0.9, -0.95, 0.25, 2.2):
		var lp: Vector3 = ground.call(-0.9, -0.95)
		put.call("lantern_post", lp, PI * 0.25, Vector3(0.14, 2.0, 0.14))
		lamp = lp + Basis(Vector3.UP, PI * 0.25) * Vector3(0, 1.78, 0.34)
	else:
		lamp = c0 + Vector3(0, 1.25 + 0.125, 0)
		put.call("lantern", c0 + Vector3(0, 1.25, 0), 0.3, Vector3.ZERO)
	_merge(at, k, cx, sky)
	_lantern_light(root, lamp, Color(1.0, 0.66, 0.32), 7.0)


func _solid(parent: Node3D, at: Vector3, size: Vector3) -> void:
	var body := StaticBody3D.new()
	body.collision_layer = TerrainChunk.LAYER_SOLID
	body.collision_mask = 0
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	cs.shape = box
	body.position = at
	body.add_child(cs)
	parent.add_child(body)


## Every half second: drips run near the camera only, and a mined crystal's glow goes out.
func _wake_nearby() -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var eye := cam.global_position
	var near := DRIP_NEAR * DRIP_NEAR
	for d: Array in _drips:
		var on: bool = Game.in_cave and eye.distance_squared_to(d[1]) < near
		if (d[0] as CPUParticles3D).emitting != on:
			(d[0] as CPUParticles3D).emitting = on
	for c: Array in _crystals:
		(c[0] as OmniLight3D).visible = not Game.is_removed(String(c[1]))
	for f: Array in _falls:
		var on: bool = Game.in_cave and eye.distance_squared_to(f[0]) < 40.0 * 40.0
		var spray := f[1] as CPUParticles3D
		if spray.emitting != on:
			spray.emitting = on
			(f[2] as CPUParticles3D).emitting = on
		var rush := f[3] as AudioStreamPlayer3D
		if on and rush.stream and not rush.playing:
			rush.play(randf() * 5.0)
		elif not on and rush.playing:
			rush.stop()


# --- Models set down many times: built once, merged into each area's mesh ---------------------------------------

var _prefabs := {}   ## kind -> [MeshKit, MeshKit of its glowing parts]
var _body: StaticBody3D   ## one body holding the solid boxes of everything here that you can't walk through
var _falls: Array = []    ## [middle of the fall, spray, falling streaks, rush]
var _lit_lanterns := 0
const MAX_LANTERNS := 18


func _prefab(kind: String) -> Array:
	if not _prefabs.has(kind):
		var k := MeshKit.new(hash(kind))
		var g := MeshKit.new(hash(kind) + 1)
		var r := RandomNumberGenerator.new()
		r.seed = hash([kind, "prefab"])
		match kind:
			"cart": _cart_model(k, r, false)
			"ore_cart": _cart_model(k, r, true)
			"lantern": DecorModels._lantern(k, g, Vector3(0, 0.125, 0), 1.0)
			_: DecorModels.build(kind, k, g, r)
		_prefabs[kind] = [k, g]
	return _prefabs[kind]


## A prefab set down at `xf`, darkened by the sky its spot sees (see painted.gdshader).
func _place(kind: String, xf: Transform3D) -> void:
	var pf := _prefab(kind)
	_merge(xf.origin, pf[0], xf, Caves.sky_seen(Game.world_gen.caves, xf.origin + Vector3(0, 0.5, 0)))
	if not (pf[1] as MeshKit).is_empty():
		_merge(xf.origin, pf[1], xf, 1.0, true)


## A model merged into the area's mesh at `xf` (darkened by `sky`): kept in the area's own frame from the start, so the
## nudges keeping its parts' faces apart survive (a float far from the origin can't tell them apart). `in_world`: its
## points are already where they go in the world (they're moved into the area's frame here, before it's nudged).
func _merge(at: Vector3, src: MeshKit, xf: Transform3D, sky: float, glow := false, in_world := false) -> void:
	var a := _area(at)
	var c: Vector3 = a.centre
	if in_world:
		for i in src.verts.size():
			src.verts[i] -= c
		xf = Transform3D.IDENTITY
	else:
		xf = Transform3D(xf.basis, xf.origin - c)
	(a["props_glow" if glow else "props"] as MeshKit).append_kit(src, xf, sky)
	a.n["glow" if glow else "rock"] += 1


## A solid box (centred on xf's origin) you can't walk through.
func _box_solid(xf: Transform3D, size: Vector3) -> void:
	if _body == null:
		_body = StaticBody3D.new()
		_body.collision_layer = TerrainChunk.LAYER_SOLID
		_body.collision_mask = 0
		add_child(_body)
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	cs.shape = box
	cs.transform = xf
	_body.add_child(cs)


## A squared timber (or an iron rail) from a to b, w wide and h deep; `across` points the way its depth faces.
static func _beam(k: MeshKit, a: Vector3, b: Vector3, w: float, h: float, col: Color, across: Vector3) -> Transform3D:
	var y := (b - a).normalized()
	var z := (across - y * across.dot(y)).normalized()
	var xf := Transform3D(Basis(y.cross(z), y, z), (a + b) * 0.5)
	StructureModels._board(k, Vector3(w, a.distance_to(b), h), xf, col, 0.004)
	return xf


## A lantern's flickering glow (only drawn near: see distance_fade).
func _lantern_light(parent: Node3D, at: Vector3, col: Color, reach: float) -> void:
	var l := OmniLight3D.new()
	l.light_color = col
	l.omni_range = reach
	l.omni_attenuation = 1.4
	l.position = at + Vector3(0, 0.05, 0)
	l.distance_fade_enabled = true
	l.distance_fade_begin = SEEN_WITHIN - 10.0
	l.distance_fade_length = 10.0
	parent.add_child(l)
	_lanterns.append(l)


## A mine cart along +z: a tub of planks bound in iron on a frame, four wheels on two axles (their gauge the rails'),
## a bar at the back to push it by. Full of ore, or empty.
static func _cart_model(k: MeshKit, rng: RandomNumberGenerator, full: bool) -> void:
	var wood := Color(0.4, 0.29, 0.19)
	var iron := Color(0.28, 0.27, 0.28)
	var rust := Color(0.42, 0.27, 0.18)
	# Wheels, axles, and the frame they carry.
	for z in [-0.32, 0.32]:
		k.loft([Vector3(-0.42, 0.13, z), Vector3(0.42, 0.13, z)], [0.025, 0.025], 6, iron)
		for x in [-0.38, 0.38]:
			k.add_primitive(MeshKit.cylinder(0.13, 0.13, 0.05, 12), Transform3D(Basis(Vector3.FORWARD, PI * 0.5), Vector3(x, 0.13, z)), iron, 0.0, 0.03)
			k.add_primitive(MeshKit.cylinder(0.145, 0.145, 0.02, 12), Transform3D(Basis(Vector3.FORWARD, PI * 0.5), Vector3(x + signf(x) * -0.03, 0.13, z)), rust, 0.0, 0.03)   # the flange
	for x in [-0.22, 0.22]:
		k.add_primitive(StructureModels._box(Vector3(0.08, 0.08, 1.0)), Transform3D(Basis(), Vector3(x, 0.25, 0)), wood.darkened(0.2), 0.0, 0.04)
	# The tub: wider at the top, its planks shaded by turns, iron at the rim and the corners.
	var tub := Transform3D(Basis(Vector3.UP, PI * 0.25).scaled(Vector3(1.0, 1.0, 1.0)), Vector3(0, 0.56, 0))
	var stretch := Basis.from_scale(Vector3(0.95, 1.0, 1.4))
	k.add_primitive(MeshKit.cylinder(0.56, 0.44, 0.5, 4), Transform3D(stretch, Vector3.ZERO) * tub, wood, 0.0, 0.06,
		null, func(p: Vector3) -> Color: return wood.lightened(0.05) if int(floor(p.y * 9.0)) % 2 == 0 else wood.darkened(0.06))
	k.add_primitive(MeshKit.cylinder(0.575, 0.575, 0.05, 4, false), Transform3D(stretch, Vector3.ZERO) * Transform3D(tub.basis, Vector3(0, 0.79, 0)), iron, 0.0, 0.03)
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			k.loft([Vector3(sx * 0.3, 0.32, sz * 0.43), Vector3(sx * 0.385, 0.8, sz * 0.555)], [0.018, 0.018], 4, iron)
	k.loft([Vector3(-0.3, 0.7, -0.6), Vector3(-0.3, 0.85, -0.78), Vector3(0.3, 0.85, -0.78), Vector3(0.3, 0.7, -0.6)], [0.02, 0.02, 0.02, 0.02], 5, iron)
	if full:
		for i in 9:
			var p := Vector3(rng.randf_range(-0.22, 0.22), 0.7 + rng.randf_range(0.0, 0.12), rng.randf_range(-0.36, 0.36))
			var col := Game.palette.rock.darkened(rng.randf_range(0.0, 0.25)) if rng.randf() < 0.7 else Color(0.62, 0.4, 0.25).lerp(Color(0.5, 0.48, 0.5), rng.randf())
			k.add_primitive(MeshKit.sphere(rng.randf_range(0.1, 0.16), 6, 4), Transform3D(Basis(Vector3(rng.randf(), rng.randf(), rng.randf()).normalized(), rng.randf() * TAU), p), col, 0.3, 0.06)


# --- Old mine workings ------------------------------------------------------------------------------------------

## Each stretch the plan shored up: timber sets (a post at each side, a cap beam over) every couple of metres with
## boards laid over from one cap to the next, rails on sleepers along the floor, lanterns hung on the posts (some
## still burning), and now and then a cart left on the rails, a crate or barrel by the wall, a shovel.
func _build_mines(plan: Dictionary) -> void:
	var mines: Array = plan.get("mines", [])
	for mi in mines.size():
		var m: Array = mines[mi]
		var fa: Vector3 = m[0]
		var fb: Vector3 = m[m.size() - 1]
		var rng := RandomNumberGenerator.new()
		rng.seed = hash([fa, "mine"])
		# Distances along the run, to find a point (and the way it runs there) any distance along it.
		var dist: Array = [0.0]
		for i in range(1, m.size()):
			var d := (m[i] as Vector3) - (m[i - 1] as Vector3)
			d.y = 0.0
			dist.append(float(dist[i - 1]) + d.length())
		var length: float = dist[dist.size() - 1]
		if length < 3.0:
			continue
		var point := func(x: float) -> Vector3:
			x = clampf(x, 0.0, length)
			var i := 1
			while i < m.size() - 1 and float(dist[i]) < x:
				i += 1
			var span := maxf(float(dist[i]) - float(dist[i - 1]), 0.001)
			return (m[i - 1] as Vector3).lerp(m[i], clampf((x - float(dist[i - 1])) / span, 0.0, 1.0))
		var at := func(t: float) -> Array:   # [floor point, the way along (level, smoothed round the bends)]
			var x := t * length
			var w: Vector3 = point.call(x + 1.2) - point.call(x - 1.2)
			w.y = 0.0
			return [point.call(x), w.normalized()]
		var mid: Vector3 = at.call(0.5)[0]
		var k := MeshKit.new(mi)
		var g := MeshKit.new(mi + 7)
		var timber := Color(0.36, 0.26, 0.17)
		var iron := Color(0.33, 0.3, 0.29).lerp(Color(0.45, 0.28, 0.18), 0.35)
		# Timber sets.
		var n := maxi(1, int(length / 2.4))
		var caps: Array = []   # [the cap's middle, half its span] per set, or null where none could stand
		var sides: Array = []   # the way across, per set
		for i in n:
			var here: Array = at.call((i + 0.5) / n)
			var c: Vector3 = here[0]
			var along: Vector3 = here[1]
			var side := along.cross(Vector3.UP)
			sides.append(side)
			caps.append(null)
			var f: Variant = Caves.floor_at(plan, c + Vector3(0, 0.8, 0))
			if f == null:
				continue
			var pf: Vector3 = f
			var ce: Variant = Caves.ceiling_at(plan, pf + Vector3(0, 0.8, 0))
			if ce == null or (ce as Vector3).y - pf.y < 1.95:
				continue
			var cap_y := minf(pf.y + 2.15, (ce as Vector3).y - 0.14)
			var feet: Array = []
			var tops: Array = []
			for s: float in [-1.0, 1.0]:
				var dir: Vector3 = side * s
				var lo: Variant = Caves.wall_at(plan, pf + Vector3(0, 0.5, 0), dir)
				var hi: Variant = Caves.wall_at(plan, Vector3(pf.x, cap_y - 0.15, pf.z), dir)
				if lo == null or hi == null:
					break
				var dl := Vector2((lo as Vector3).x - pf.x, (lo as Vector3).z - pf.z).length() - 0.14
				var dh := Vector2((hi as Vector3).x - pf.x, (hi as Vector3).z - pf.z).length() - 0.14
				if dl < 0.7 or dh < 0.6:
					break
				var foot := minf(dl, 1.3)
				var top := minf(dh, foot)
				var fy: Variant = Caves.floor_at(plan, pf + dir * foot + Vector3(0, 0.7, 0))
				if fy == null:
					break
				feet.append(Vector3(pf.x, (fy as Vector3).y - 0.1, pf.z) + dir * foot)
				tops.append(Vector3(pf.x, cap_y - 0.09, pf.z) + dir * top)
			if feet.size() < 2:
				continue
			for j in 2:
				var pxf := _beam(k, feet[j], tops[j], 0.18, 0.18, timber.lightened(rng.randf_range(-0.06, 0.04)), along)
				_box_solid(pxf, Vector3(0.18, (feet[j] as Vector3).distance_to(tops[j]), 0.18))
			var t0: Vector3 = tops[0]
			var t1: Vector3 = tops[1]
			var half := maxf(Vector2(t0.x - pf.x, t0.z - pf.z).length(), Vector2(t1.x - pf.x, t1.z - pf.z).length())
			_beam(k, Vector3(t0.x, cap_y + 0.01, t0.z) - side * 0.22, Vector3(t1.x, cap_y + 0.01, t1.z) + side * 0.22, 0.2, 0.2, timber.darkened(0.08), Vector3.UP)
			caps[i] = [Vector3(pf.x, cap_y, pf.z), half]
			# A lantern hung on a nail in one post (every other set); a shovel leaning on one now and then.
			if i % 2 == 0:
				var s := 1 if rng.randf() < 0.5 else 0
				var inward: Vector3 = -side * (1.0 if s == 1 else -1.0)
				var hook: Vector3 = (feet[s] as Vector3).lerp(tops[s], 0.78) + inward * 0.1
				k.loft([hook - inward * 0.1, hook + inward * 0.03, hook + inward * 0.05 - Vector3(0, 0.04, 0)], [0.008, 0.008, 0.008], 4, iron)
				var lc := hook + inward * 0.06 - Vector3(0, 0.24, 0)
				var lit := _lit_lanterns < MAX_LANTERNS and rng.randf() < 0.65
				var dummy := MeshKit.new(0)
				DecorModels._lantern(k, g if lit else dummy, lc, 0.9)
				if lit:
					_lit_lanterns += 1
					_lantern_light(self, lc, Color(1.0, 0.68, 0.34), 7.5)
				else:
					k.add_primitive(StructureModels._box(Vector3(0.1, 0.15, 0.1)), Transform3D(Basis(), lc), Color(0.18, 0.17, 0.15), 0.0, 0.0)
			elif rng.randf() < 0.25:
				var s := rng.randi() % 2
				var post_top: Vector3 = (feet[s] as Vector3).lerp(tops[s], 0.5)
				var dirv: Vector3 = (post_top - mid)
				dirv.y = 0.0
				var foot_p: Vector3 = Vector3(post_top.x, (feet[s] as Vector3).y + 0.1, post_top.z) - dirv.normalized() * 0.4 + along * 0.15
				k.loft([foot_p, post_top + along * 0.12], [0.022, 0.02], 5, Color(0.5, 0.38, 0.25))
				k.add_primitive(StructureModels._box(Vector3(0.2, 0.26, 0.02)), Transform3D(Basis.looking_at(post_top - foot_p, along), foot_p + (foot_p - post_top).normalized() * 0.1), iron, 0.0, 0.03)
		# Boards laid over the caps from one set to the next.
		for i in n - 1:
			if caps[i] == null or caps[i + 1] == null:
				continue
			var ca: Vector3 = caps[i][0]
			var cb: Vector3 = caps[i + 1][0]
			var hw := minf(float(caps[i][1]), float(caps[i + 1][1]))
			var way := (cb - ca).normalized()
			for o: float in [-0.62, -0.2, 0.2, 0.62]:
				var oa: Vector3 = (sides[i] as Vector3) * o * hw + Vector3(0, 0.135, 0)
				var ob: Vector3 = (sides[i + 1] as Vector3) * o * hw + Vector3(0, 0.135, 0)
				_beam(k, ca + oa - way * 0.1, cb + ob + way * 0.1, 0.24, 0.045, timber.lightened(rng.randf_range(-0.04, 0.08)), Vector3.UP)
		# Rails on sleepers, following the floor.
		var railed := rng.randf() < 0.8
		var pts: Array = []
		if railed:
			var steps := maxi(2, int(length / 0.65))
			for i in steps + 1:
				var here: Array = at.call(float(i) / steps)
				var c: Vector3 = here[0]
				var side: Vector3 = (here[1] as Vector3).cross(Vector3.UP)
				var hy := -1e9
				for s: float in [-1.0, 1.0]:
					var f: Variant = Caves.floor_at(plan, c + side * s * 0.42 + Vector3(0, 0.8, 0))
					if f == null:
						railed = false
						break
					hy = maxf(hy, (f as Vector3).y - 0.05)
				if not railed:
					break
				pts.append([Vector3(c.x, hy, c.z), side])
		if railed:
			for i in pts.size() - 1:
				var p: Vector3 = pts[i][0]
				var ps: Vector3 = pts[i][1]
				var q: Vector3 = pts[i + 1][0]
				var qs: Vector3 = pts[i + 1][1]
				# A sleeper midway (none at the ends: a stretch carries straight on from the one before).
				var ms := (ps + qs).normalized()
				var yaw := atan2(-ms.z, ms.x)   # (its length across)
				k.add_primitive(StructureModels._box(Vector3(1.05, 0.07, 0.16)), Transform3D(Basis(Vector3.UP, yaw + rng.randf_range(-0.05, 0.05)), (p + q) * 0.5 + Vector3(0, minf(p.y, q.y) - (p.y + q.y) * 0.5, 0)), timber.darkened(rng.randf_range(0.1, 0.25)), 0.0, 0.05)
				var way := (q - p).normalized()
				for s: float in [-1.0, 1.0]:
					var ra := p + ps * s * 0.38 + Vector3(0, 0.065, 0)
					var rb := q + qs * s * 0.38 + Vector3(0, 0.065, 0)
					# Each length overlaps the next a little (but not past the stretch's own ends).
					_beam(k, ra - way * (0.012 if i > 0 else 0.0), rb + way * (0.012 if i < pts.size() - 2 else 0.0), 0.05, 0.06, iron, Vector3.UP)
			# A cart left on the rails.
			if rng.randf() < 0.4 and pts.size() >= 4:
				var j := rng.randi_range(1, pts.size() - 2)
				var cp: Vector3 = pts[j][0] + Vector3(0, 0.1, 0)
				var cs: Vector3 = pts[j][1]
				var cw := Vector3.UP.cross(cs)
				var xf := Transform3D(Basis(Vector3.UP, atan2(cw.x, cw.z)), cp)
				_place("ore_cart" if rng.randf() < 0.6 else "cart", xf)
				_box_solid(Transform3D(xf.basis, cp + Vector3(0, 0.45, 0)), Vector3(0.85, 0.9, 1.15))
		# A crate or a barrel against the wall.
		if rng.randf() < 0.45:
			var s := 1.0 if rng.randf() < 0.5 else -1.0
			var here: Array = at.call(rng.randf_range(0.2, 0.8))
			var c: Vector3 = here[0]
			var side: Vector3 = (here[1] as Vector3).cross(Vector3.UP)
			var w: Variant = Caves.wall_at(plan, c + Vector3(0, 0.5, 0), side * s)
			if w != null:
				var spot := Vector3((w as Vector3).x, c.y, (w as Vector3).z) - side * s * 0.45
				var f: Variant = Caves.floor_at(plan, spot + Vector3(0, 0.8, 0))
				if f != null and Caves.void_distance(plan, (f as Vector3) + Vector3(0, 0.5, 0)) < -0.32:
					var kind := "crate" if rng.randf() < 0.55 else "barrel"
					var xf := Transform3D(Basis(Vector3.UP, rng.randf() * TAU), (f as Vector3) - Vector3(0, 0.07, 0))
					_place(kind, xf)
					_box_solid(Transform3D(xf.basis, xf.origin + Vector3(0, 0.4, 0)), Vector3(0.62, 0.8, 0.62))
		_merge(mid, k, Transform3D.IDENTITY, Caves.sky_seen(plan, mid + Vector3(0, 1.0, 0)), false, true)
		if not g.is_empty():
			_merge(mid, g, Transform3D.IDENTITY, 1.0, true, true)


# --- Lost explorers ---------------------------------------------------------------------------------------------

## Someone who never found the way out: a skeleton sat back against the wall in the rags of their clothes and their
## boots, one knee up, a hat fallen beside them, their lantern dropped on its side and their pick on the floor. Their
## pack, still full, leans by them (opens like a supply chest).
func _build_remains(plan: Dictionary) -> void:
	var remains: Array = plan.get("remains", [])
	for i in remains.size():
		var spot: Vector3 = remains[i][0]
		var yaw := float(remains[i][1])
		var xf := Transform3D(Basis(Vector3.UP, yaw), spot - Vector3(0, 0.05, 0))
		var rng := RandomNumberGenerator.new()
		rng.seed = hash([spot, "remains"])
		var k := MeshKit.new(i + 300)
		var bone := Color(0.8, 0.76, 0.66)
		var dark := Color(0.1, 0.08, 0.07)
		var cloth := Color(0.42, 0.36, 0.28).lerp(Color(0.3, 0.32, 0.36), rng.randf())
		var leather := Color(0.3, 0.2, 0.13)
		# Pelvis in the rags of their breeches, the spine leaning back to the wall, ribs round it.
		k.add_primitive(MeshKit.sphere(0.12, 8, 5), Transform3D(Basis.from_scale(Vector3(1.35, 0.7, 0.95)), Vector3(0, 0.12, -0.16)), bone, 0.05, 0.04)
		k.add_primitive(MeshKit.sphere(0.2, 8, 5), Transform3D(Basis.from_scale(Vector3(1.15, 0.38, 1.1)), Vector3(0, 0.1, -0.02)), cloth.darkened(0.1), 0.25, 0.1)
		var spine: Array = [Vector3(0, 0.16, -0.2), Vector3(0, 0.42, -0.3), Vector3(0, 0.66, -0.36), Vector3(0.02, 0.8, -0.37)]
		k.loft(spine, [0.024, 0.026, 0.024, 0.02], 5, bone, Callable(), Callable(), true, true, 0.25)
		for r in 5:
			var y := 0.42 + r * 0.055
			var sp := Vector3(0, y, -0.3 - r * 0.012)
			var w := 0.13 - absf(r - 1.5) * 0.012
			for s: float in [-1.0, 1.0]:
				k.loft([sp + Vector3(s * 0.02, 0, 0), sp + Vector3(s * w, -0.02, 0.05), sp + Vector3(s * w * 0.85, -0.05, 0.14), sp + Vector3(s * 0.03, -0.07, 0.18)],
					[0.011, 0.012, 0.011, 0.009], 4, bone)
		# A torn shirt still over the shoulders.
		k.add_primitive(MeshKit.sphere(0.17, 8, 5), Transform3D(Basis.from_scale(Vector3(1.15, 0.5, 0.55)), Vector3(0, 0.7, -0.33)), cloth, 0.35, 0.1)
		# The skull, fallen forward and to one side; dark eyes; the jaw dropped.
		var hb := Basis(Vector3.FORWARD, 0.35) * Basis(Vector3.RIGHT, 0.45)
		var head := Vector3(0.06, 0.9, -0.3)
		k.add_primitive(MeshKit.sphere(0.1, 10, 7), Transform3D(hb.scaled(Vector3(0.88, 1.0, 1.1)), head), bone, 0.02, 0.04)
		for s: float in [-1.0, 1.0]:
			k.add_primitive(MeshKit.sphere(0.025, 6, 4), Transform3D(hb, head + hb * Vector3(s * 0.038, 0.0, 0.088)), dark, 0.0, 0.0)
		k.add_primitive(MeshKit.sphere(0.012, 5, 3), Transform3D(hb, head + hb * Vector3(0, -0.04, 0.1)), dark, 0.0, 0.0)
		k.add_primitive(StructureModels._box(Vector3(0.1, 0.03, 0.08)), Transform3D(hb * Basis(Vector3.RIGHT, 0.4), head + hb * Vector3(0, -0.1, 0.06)), bone.darkened(0.05), 0.0, 0.03)
		# Arms: one hanging to the floor, one across the lap.
		for s: float in [-1.0, 1.0]:
			var sh := Vector3(s * 0.15, 0.68, -0.34)
			var elbow := Vector3(s * 0.24, 0.38, -0.24) if s < 0 else Vector3(0.2, 0.34, -0.16)
			var wrist := Vector3(s * 0.3, 0.06, -0.06) if s < 0 else Vector3(0.02, 0.2, 0.04)
			k.loft([Vector3(0, 0.7, -0.35), sh], [0.012, 0.012], 4, bone)
			k.loft([sh, elbow], [0.02, 0.016], 5, bone)
			k.loft([elbow, wrist], [0.015, 0.013], 5, bone)
			for f in 3:
				var tip := wrist + Vector3(s * (0.03 + f * 0.015), -0.02 if s < 0 else -0.04, 0.06 + f * 0.01)
				k.loft([wrist, tip], [0.006, 0.005], 3, bone)
		# Legs in tattered breeches and old boots, the left knee up.
		for s: float in [-1.0, 1.0]:
			var hip := Vector3(s * 0.09, 0.12, -0.12)
			var knee := Vector3(-0.12, 0.36, 0.18) if s < 0 else Vector3(0.14, 0.1, 0.3)
			var ankle := Vector3(-0.15, 0.08, 0.42) if s < 0 else Vector3(0.17, 0.08, 0.68)
			k.loft([hip, knee], [0.03, 0.022], 5, bone)
			k.loft([hip, hip.lerp(knee, 0.6)], [0.07, 0.06], 6, cloth.darkened(0.08), Callable(), Callable(), true, true, 0.2)
			k.loft([knee, ankle.lerp(knee, 0.45)], [0.02, 0.018], 5, bone)
			var toe := ankle + Vector3(s * 0.03, -0.03, 0.2)
			k.loft([ankle.lerp(knee, 0.45), ankle, ankle + Vector3(0, -0.04, 0.06), toe], [0.055, 0.058, 0.055, 0.04], 7, leather)
		# Their hat, fallen beside them; their lantern on its side; their pick.
		var hat := Vector3(-0.42, 0.02, 0.22)
		k.add_primitive(MeshKit.cylinder(0.2, 0.2, 0.02, 12), Transform3D(Basis(Vector3.RIGHT, 0.08), hat), leather.lightened(0.05), 0.08, 0.06)
		k.add_primitive(MeshKit.cylinder(0.1, 0.12, 0.12, 10), Transform3D(Basis(Vector3.RIGHT, 0.08), hat + Vector3(0, 0.07, 0)), leather.lightened(0.02), 0.06, 0.06)
		var lk := MeshKit.new(0)
		var lantern := MeshKit.new(1)
		DecorModels._lantern(lantern, lk, Vector3.ZERO, 0.9)
		k.append_kit(lantern, Transform3D(Basis(Vector3.FORWARD, PI * 0.5) * Basis(Vector3.UP, 0.4), Vector3(0.42, 0.09, 0.28)))
		k.add_primitive(StructureModels._box(Vector3(0.09, 0.14, 0.09)), Transform3D(Basis(Vector3.FORWARD, PI * 0.5), Vector3(0.42, 0.09, 0.28)), Color(0.2, 0.19, 0.16), 0.0, 0.0)
		k.loft([Vector3(-0.55, 0.03, 0.05), Vector3(-0.38, 0.03, 0.8)], [0.022, 0.02], 5, Color(0.45, 0.34, 0.22))
		k.loft([Vector3(-0.62, 0.04, 0.8), Vector3(-0.38, 0.05, 0.82), Vector3(-0.14, 0.04, 0.78)], [0.018, 0.035, 0.014], 6, Color(0.3, 0.29, 0.3))
		# The pack: by whichever side has room.
		var pack := Vector3.INF
		for cand: Vector3 in [Vector3(0.5, 0, -0.14), Vector3(-0.52, 0, -0.14), Vector3(0.36, 0, 0.55)]:
			if Caves.void_distance(plan, xf * (cand + Vector3(0, 0.32, 0))) < -0.14:
				pack = cand
				break
		if pack != Vector3.INF:
			var pb := Basis(Vector3.UP, rng.randf_range(-0.4, 0.4)) * Basis(Vector3.RIGHT, -0.12)
			_pack(k, Transform3D(pb, pack), rng)
			var body := StaticBody3D.new()
			body.collision_layer = TerrainChunk.LAYER_INTERACT | TerrainChunk.LAYER_SOLID
			body.collision_mask = 0
			body.transform = xf * Transform3D(Basis(), pack)
			body.set_meta("loot_key", "cave_chest_%d" % (Caves.REMAINS_KEY + i))
			body.set_meta("loot_title", "Explorer's pack")
			var cs := CollisionShape3D.new()
			var box := BoxShape3D.new()
			box.size = Vector3(0.46, 0.6, 0.36)
			cs.shape = box
			cs.position.y = 0.3
			body.add_child(cs)
			add_child(body)
		_merge(spot, k, xf, Caves.sky_seen(plan, spot + Vector3(0, 0.5, 0)))


## A canvas pack standing on its base (origin) facing +z: a rounded body with a flap buckled down over its top, a
## pocket on its front, a blanket rolled and strapped on top and a tin cup hanging off the side.
static func _pack(k: MeshKit, xf: Transform3D, rng: RandomNumberGenerator) -> void:
	var canvas := Color(0.5, 0.44, 0.32).darkened(rng.randf_range(0.0, 0.12))
	var strap := Color(0.28, 0.19, 0.12)
	k.add_primitive(MeshKit.sphere(0.2, 10, 7), xf * Transform3D(Basis.from_scale(Vector3(1.05, 1.3, 0.8)), Vector3(0, 0.25, 0)), canvas, 0.1, 0.08)
	k.add_primitive(MeshKit.sphere(0.17, 9, 5), xf * Transform3D(Basis.from_scale(Vector3(1.2, 0.5, 1.0)), Vector3(0, 0.46, 0.02)), canvas.darkened(0.1), 0.06, 0.06)
	k.add_primitive(MeshKit.sphere(0.1, 8, 5), xf * Transform3D(Basis.from_scale(Vector3(1.3, 1.0, 0.6)), Vector3(0, 0.2, 0.15)), canvas.lightened(0.05), 0.08, 0.06)
	for x in [-0.09, 0.09]:
		k.add_primitive(StructureModels._box(Vector3(0.035, 0.22, 0.02)), xf * Transform3D(Basis(Vector3.RIGHT, -0.5), Vector3(x, 0.4, 0.14)), strap, 0.0, 0.03)
		k.add_primitive(StructureModels._box(Vector3(0.04, 0.04, 0.01)), xf * Transform3D(Basis(Vector3.RIGHT, -0.5), Vector3(x, 0.33, 0.18)), Color(0.7, 0.6, 0.35), 0.0, 0.0)
	k.add_primitive(MeshKit.cylinder(0.08, 0.08, 0.5, 10), xf * Transform3D(Basis(Vector3.FORWARD, PI * 0.5), Vector3(0, 0.62, -0.02)), Color(0.45, 0.2, 0.18), 0.05, 0.08)
	for x in [-0.15, 0.15]:
		k.add_primitive(MeshKit.cylinder(0.085, 0.085, 0.03, 10), xf * Transform3D(Basis(Vector3.FORWARD, PI * 0.5), Vector3(x, 0.62, -0.02)), strap, 0.0, 0.03)
	k.loft([xf * Vector3(0.22, 0.2, 0.0), xf * Vector3(0.25, 0.08, 0.0), xf * Vector3(0.25, 0.0, 0.0)], [0.05, 0.055, 0.05], 8, Color(0.6, 0.6, 0.62), Callable(), Callable(), true, false)


# --- Lairs ------------------------------------------------------------------------------------------------------

## Where a cave beast sleeps: a trodden ring of matted fur and dry grass round a hollow, the bones of what it ate
## scattered about (long bones, a ribcage half sunk in the floor, horned skulls).
func _build_lairs(plan: Dictionary) -> void:
	for lair: Vector3 in plan.get("lairs", []):
		var rng := RandomNumberGenerator.new()
		rng.seed = hash([lair, "lair"])
		var k := MeshKit.new(hash(lair))
		var fur := Color(0.26, 0.21, 0.17)
		var straw := Color(0.55, 0.47, 0.3)
		var bone := Color(0.78, 0.74, 0.64)
		var on_floor := func(p: Vector3) -> Vector3:
			var f: Variant = Caves.floor_at(plan, Vector3(p.x, lair.y + 0.7, p.z))
			return Vector3(p.x, (f as Vector3).y - 0.05 if f != null else lair.y, p.z)
		k.add_primitive(MeshKit.cylinder(0.85, 0.9, 0.04, 14), Transform3D(Basis(), on_floor.call(lair) + Vector3(0, 0.01, 0)), fur.darkened(0.25), 0.1, 0.08)
		for i in 15:
			var ang := TAU * i / 15.0 + rng.randf_range(-0.12, 0.12)
			var rr := rng.randf_range(0.72, 0.95)
			var p: Vector3 = on_floor.call(lair + Vector3(cos(ang), 0, sin(ang)) * rr)
			k.add_primitive(MeshKit.sphere(0.28, 7, 4), Transform3D(Basis(Vector3.UP, -ang).scaled(Vector3(0.75, 0.32, 1.35)), p + Vector3(0, 0.04, 0)), fur.lerp(straw, rng.randf() * 0.7), 0.35, 0.12)
		for i in 9:
			var ang := rng.randf() * TAU
			var p: Vector3 = on_floor.call(lair + Vector3(cos(ang), 0, sin(ang)) * rng.randf_range(1.3, 2.8))
			if Caves.void_distance(plan, p + Vector3(0, 0.3, 0)) > -0.2:
				continue
			var roll := rng.randf()
			if roll < 0.55:   # a long bone, knobbed at the ends
				var d := Vector3(cos(ang * 3.0), 0, sin(ang * 3.0)) * rng.randf_range(0.2, 0.3)
				k.loft([p - d + Vector3(0, 0.03, 0), p + d + Vector3(0, 0.03, 0)], [0.028, 0.024], 5, bone)
				for e: Vector3 in [p - d, p + d]:
					k.add_primitive(MeshKit.sphere(0.042, 6, 4), Transform3D(Basis(), e + Vector3(0, 0.03, 0)), bone, 0.1, 0.03)
			elif roll < 0.8:   # a horned skull
				var b := Basis(Vector3.UP, rng.randf() * TAU) * Basis(Vector3.FORWARD, rng.randf_range(-0.3, 0.3))
				k.add_primitive(MeshKit.sphere(0.1, 8, 6), Transform3D(b.scaled(Vector3(0.9, 0.75, 1.0)), p + Vector3(0, 0.07, 0)), bone, 0.05, 0.04)
				k.loft([p + b * Vector3(0, 0.05, 0.05), p + b * Vector3(0, 0.03, 0.22)], [0.06, 0.035], 6, bone)
				for s: float in [-1.0, 1.0]:
					k.add_primitive(MeshKit.sphere(0.022, 5, 3), Transform3D(b, p + b * Vector3(s * 0.05, 0.09, 0.07)), Color(0.1, 0.08, 0.07), 0.0, 0.0)
					k.loft([p + b * Vector3(s * 0.06, 0.12, -0.02), p + b * Vector3(s * 0.17, 0.18, -0.08), p + b * Vector3(s * 0.2, 0.27, 0.02)], [0.025, 0.017, 0.006], 5, Color(0.36, 0.32, 0.26))
			else:   # a ribcage, half sunk in the floor
				var b := Basis(Vector3.UP, rng.randf() * TAU)
				k.loft([p + b * Vector3(0, 0.12, -0.3), p + b * Vector3(0, 0.15, 0.3)], [0.03, 0.025], 5, bone)
				for r in 5:
					var z := -0.24 + r * 0.12
					for s: float in [-1.0, 1.0]:
						k.loft([p + b * Vector3(0, 0.14, z), p + b * Vector3(s * 0.16, 0.1, z + 0.02), p + b * Vector3(s * 0.22, -0.04, z + 0.04)], [0.014, 0.013, 0.011], 4, bone)
		_merge(lair, k, Transform3D.IDENTITY, Caves.sky_seen(plan, lair + Vector3(0, 0.6, 0)), false, true)


# --- Underground waterfalls -------------------------------------------------------------------------------------

## Water pouring out of a crack in the ceiling into a pool or a lake: a ribbon of white water, wet dark stones round
## the crack, foam where it lands; spray, falling streaks and its rush only while you're near.
func _build_falls(plan: Dictionary) -> void:
	for f: Array in plan.get("falls", []):
		var top: Vector3 = f[0]
		var wy := float(f[1])
		var w := float(f[2])
		var h := top.y - wy
		var rng := RandomNumberGenerator.new()
		rng.seed = hash([top, "fall"])
		var k := MeshKit.new(hash(top))
		var foam := Color(0.8, 0.88, 0.94)
		var deep := Color(0.46, 0.62, 0.72)
		# Strands of water side by side across its width, each wavering as it falls and spreading as it goes.
		var strands := maxi(4, int(w / 0.12))
		var across := Vector3(cos(top.x * 1.7), 0, sin(top.x * 1.7))
		for j in strands:
			var off := (float(j) / (strands - 1) - 0.5) * w * 0.9
			var ph := rng.randf() * TAU
			var path: Array = []
			var radii: Array = []
			var r0 := rng.randf_range(0.045, 0.08)
			for i in 13:
				var t := i / 12.0
				var sway := across * (off * lerpf(0.4, 1.3, t) + sin(t * 6.0 + ph) * 0.09 * t) + across.cross(Vector3.UP) * (sin(t * 5.0 + ph * 1.3) * 0.08 * t + (off * 0.3 if j % 2 == 0 else -off * 0.2) * t)
				path.append(Vector3(top.x, lerpf(top.y + 0.4, wy - 0.06, t), top.z) + sway)
				radii.append(r0 * lerpf(0.7, 1.6, t) * (1.0 + 0.3 * sin(t * 13.0 + ph * 2.0)))
			var c0 := foam.lerp(deep, rng.randf_range(0.0, 0.3))
			k.loft(path, radii, 6, c0, func(t: float, ang: float) -> Color:
				return c0.lerp(foam, 0.5 * absf(sin(ang * 2.0 + t * 19.0 + ph))), Callable(), false, false, 0.03)
		# Foam on the water where it lands.
		for i in 9:
			var ang := TAU * i / 9.0 + rng.randf_range(-0.2, 0.2)
			var p := Vector3(top.x + cos(ang) * w * 0.75, wy + 0.012, top.z + sin(ang) * w * 0.75)
			k.add_primitive(MeshKit.sphere(w * 0.38, 7, 4), Transform3D(Basis(Vector3.UP, ang).scaled(Vector3(1.2, 0.12, 0.8)), p), foam.darkened(rng.randf_range(0.0, 0.12)), 0.3, 0.06)
		# Wet dark stones round the crack.
		for i in 7:
			var ang := TAU * i / 7.0 + rng.randf_range(-0.25, 0.25)
			var p := top + Vector3(cos(ang) * w * 0.85, 0.08, sin(ang) * w * 0.85)
			var col := Game.palette.rock.darkened(0.35).lerp(Color(0.2, 0.3, 0.22), rng.randf() * 0.5)
			k.add_primitive(MeshKit.sphere(rng.randf_range(0.18, 0.3), 7, 4), Transform3D(Basis(Vector3.UP, ang).scaled(Vector3(1.3, 0.7, 1.0)), p), col, 0.35, 0.08)
		_merge(top, k, Transform3D.IDENTITY, Caves.sky_seen(plan, Vector3(top.x, wy + 1.0, top.z)), false, true)
		var node := Node3D.new()
		node.position = Vector3(top.x, wy + 0.1, top.z)
		add_child(node)
		var spray := Effects.spray(w * 1.2)
		node.add_child(spray)
		var stream := Effects.fall_stream(w, h)
		stream.position = Vector3(0, h - 0.2, 0)
		node.add_child(stream)
		var rush := Audio.rush_loop(node)
		rush.volume_db = -3.0
		rush.unit_size = 3.0
		_falls.append([Vector3(top.x, (top.y + wy) * 0.5, top.z), spray, stream, rush])
