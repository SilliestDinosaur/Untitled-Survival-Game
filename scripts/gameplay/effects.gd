class_name Effects
extends RefCounted
## Particles and one-shot effects: chips, splinters and shards off things you hit, dust, leaves, sparks, steam,
## splashes, blood, little twinkles; fires' embers and smoke; trees falling over, rocks crumbling.
##
## Everything is a CPUParticles3D sharing a handful of meshes and materials made once. One-shot bursts free
## themselves when done, and there's a cap on how many may be alive at once (the least important are skipped
## when it's reached), so a busy moment can't pile up.

const MAX_BURSTS := 64
## The colour of the dust and bits knocked off each building material.
const MAT_DUST := {"wood": Color(0.72, 0.56, 0.38), "stone": Color(0.62, 0.62, 0.64), "brick": Color(0.74, 0.46, 0.36)}

static var _active := 0
static var _slow := 0.0   ## while > 0, new bursts start in slow motion and speed up over this many seconds
static var _soft_tex: Texture2D        ## a soft round blob (puffs, smoke, glows)
static var _leaf_tex: Texture2D        ## a leaf shape
static var _puff_tex: Texture2D        ## a soft, lumpy cloud (smoke, dust)
static var _lit_mat: StandardMaterial3D       ## lit solid bits: chips, shards, splinters
static var _puff_mat: StandardMaterial3D      ## soft lit puffs: dust, smoke, steam
static var _glow_mat: StandardMaterial3D      ## additive glows: embers, sparks, fireflies, twinkles
static var _leaf_mat: StandardMaterial3D      ## two-sided leaves
static var _box: BoxMesh
static var _shard: Mesh
static var _splinter: BoxMesh
static var _quad: QuadMesh
static var _glow_quad: QuadMesh
static var _streak: QuadMesh
static var _leaf: QuadMesh
static var _drop: SphereMesh
static var _puff: QuadMesh             ## lumpy cloud puffs (smoke, dust)
static var _pop_mat: StandardMaterial3D       ## the flash at a hit point (always faces you, drawn on top of nearby bits)
static var _pop: QuadMesh
## Bright bits that must read in daylight too (sparks, twinkles, rings): drawn over the scene (not added to it, which
## vanishes against a bright sky or grass), unshaded and hot enough to bloom at night.
static var _sliver: Mesh   ## a long, ragged splinter of wood (chopping)
static var _flake: Mesh    ## a thin, jagged flake (bark, stone, plaster)
static var _chunk: Mesh    ## a faceted, irregular lump of stone (mining)
static var _cloud_mat: StandardMaterial3D    ## lumpy cloud puffs' material (dust, steam, smoke)
static var _hot_mat: StandardMaterial3D
static var _hot_quad: QuadMesh
static var _hot_streak: QuadMesh


static func _setup() -> void:
	if _box:
		return
	var g := Gradient.new()   # an eased falloff (not a straight cone), so glows and puffs have no hard rim
	g.set_color(0, Color(1, 1, 1, 1))
	g.set_color(1, Color(1, 1, 1, 0))
	g.add_point(0.4, Color(1, 1, 1, 0.85))
	g.add_point(0.72, Color(1, 1, 1, 0.35))
	var soft := GradientTexture2D.new()
	soft.gradient = g
	soft.fill = GradientTexture2D.FILL_RADIAL
	soft.fill_from = Vector2(0.5, 0.5)
	soft.fill_to = Vector2(1.0, 0.5)
	soft.width = 64
	soft.height = 64
	_soft_tex = soft
	var img := Image.create(32, 32, false, Image.FORMAT_RGBA8)
	for y in 32:
		for x in 32:
			var u := (x - 15.5) / 15.5
			var v := (y - 15.5) / 15.5
			var w := 0.55 * (1.0 - v * v)   # a leaf: wide in the middle, pointed at both ends
			img.set_pixel(x, y, Color(1, 1, 1, 1.0 if absf(u) < w else 0.0))
	_leaf_tex = ImageTexture.create_from_image(img)
	# A cloud: a round falloff broken up by a few octaves of noise, so a puff reads as billowing smoke or dust
	# rather than a perfect disc (and turned at random, no two look alike).
	var noise := FastNoiseLite.new()
	noise.seed = 11
	noise.frequency = 0.09
	noise.fractal_octaves = 3
	var cloud := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	for y in 64:
		for x in 64:
			var d := Vector2(x - 31.5, y - 31.5).length() / 31.5
			var n := noise.get_noise_2d(x, y) * 0.5 + 0.5
			var a := clampf((1.0 - d * (0.85 + 0.5 * (1.0 - n))) * 1.6, 0.0, 1.0)
			a = a * a * (3.0 - 2.0 * a)
			cloud.set_pixel(x, y, Color(1, 1, 1, a * lerpf(0.65, 1.0, n)))
	cloud.generate_mipmaps()
	_puff_tex = ImageTexture.create_from_image(cloud)

	_lit_mat = StandardMaterial3D.new()
	_lit_mat.vertex_color_use_as_albedo = true
	_lit_mat.roughness = 1.0
	_puff_mat = StandardMaterial3D.new()
	_puff_mat.vertex_color_use_as_albedo = true
	_puff_mat.albedo_texture = _soft_tex
	_puff_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_puff_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	_puff_mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	_puff_mat.billboard_keep_scale = true   # (or every particle is drawn a metre across, whatever its scale)
	# Not lit by the scene (a camera-facing puff in its own shade went sky-blue grey): its own colour, tinted by the
	# daylight instead (see set_daylight), so dust is dusty by day and dim at night.
	_puff_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_puff_mat.roughness = 1.0
	_puff_mat.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	_puff_mat.proximity_fade_enabled = true
	_puff_mat.proximity_fade_distance = 0.4
	_glow_mat = _puff_mat.duplicate()
	_glow_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_glow_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_glow_mat.proximity_fade_enabled = false
	_hot_mat = _glow_mat.duplicate()
	_hot_mat.blend_mode = BaseMaterial3D.BLEND_MODE_MIX
	_pop_mat = _hot_mat.duplicate()
	_pop_mat.no_depth_test = true   # a hit's flash shows even where the chips already cover the spot
	var puff_mat: StandardMaterial3D = _puff_mat.duplicate()
	puff_mat.albedo_texture = _puff_tex
	_cloud_mat = puff_mat
	_leaf_mat = StandardMaterial3D.new()
	_leaf_mat.vertex_color_use_as_albedo = true
	_leaf_mat.albedo_texture = _leaf_tex
	_leaf_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	_leaf_mat.alpha_scissor_threshold = 0.5
	_leaf_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_leaf_mat.roughness = 1.0

	_box = BoxMesh.new()
	_box.size = Vector3.ONE
	_box.material = _lit_mat
	var shard := PrismMesh.new()   # a wedge: reads as a broken flake of stone, where a box reads as a brick
	shard.size = Vector3(1.0, 0.55, 0.7)
	shard.left_to_right = 0.3
	shard.material = _lit_mat
	_shard = shard
	_splinter = BoxMesh.new()
	_splinter.size = Vector3(0.22, 0.22, 1.0)
	_splinter.material = _lit_mat
	_quad = QuadMesh.new()
	_quad.material = _puff_mat
	_glow_quad = QuadMesh.new()
	_glow_quad.material = _glow_mat
	_streak = QuadMesh.new()
	_streak.size = Vector2(0.35, 1.0)
	_streak.material = _glow_mat
	_leaf = QuadMesh.new()
	_leaf.size = Vector2(0.6, 1.0)
	_leaf.material = _leaf_mat
	_drop = SphereMesh.new()
	_drop.radius = 0.5
	_drop.height = 1.0
	_drop.radial_segments = 6
	_drop.rings = 3
	_drop.material = _lit_mat
	_puff = QuadMesh.new()
	_puff.material = puff_mat
	_pop = QuadMesh.new()
	_pop.material = _pop_mat
	_sliver = _jagged_mesh([Vector3(0, 0, 0.5), Vector3(0, 0, -0.5)],
		[[-0.2, 0.5, Vector2(0.09, 0.05)], [0.22, 0.45, Vector2(0.07, 0.045)]], 41)
	_flake = _jagged_mesh([Vector3(0.05, 0.0, 0.5), Vector3(-0.08, 0.02, -0.45)],
		[[0.0, 0.0, Vector2(0.5, 0.07)]], 53, 5)
	_chunk = _jagged_mesh([Vector3(0.05, 0.42, 0.0), Vector3(-0.04, -0.38, 0.06)],
		[[0.12, 0.0, Vector2(0.5, 0.42)], [-0.1, 0.6, Vector2(0.4, 0.46)]], 67, 5, true)
	_hot_quad = QuadMesh.new()
	_hot_quad.material = _hot_mat
	_hot_streak = QuadMesh.new()
	_hot_streak.size = Vector2(0.4, 1.0)
	_hot_streak.material = _hot_mat


## A small faceted, irregular solid for debris (flat-shaded, so every face catches the light differently): two tip
## points and rings of points between them. Each ring: [position along the tips (-0.5..0.5), turn, half size
## (across, up)], its points jittered so no two faces match. `around`: points per ring. `blocky`: the rings spread
## round the long axis being up (a lump) rather than along z (a sliver or flake).
static func _jagged_mesh(tips: Array, rings: Array, seed_v: int, around := 4, blocky := false) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_v
	var a: Vector3 = tips[0]
	var b: Vector3 = tips[1]
	var ring_pts: Array = []
	for r: Array in rings:
		var t := float(r[0]) + 0.5
		var centre := b.lerp(a, t)
		var half: Vector2 = r[2]
		var pts: Array = []
		for k in around:
			var ang := TAU * k / around + float(r[1]) + rng.randf_range(-0.35, 0.35)
			var m := rng.randf_range(0.65, 1.25)
			var off := Vector3(cos(ang) * half.x * m, sin(ang) * half.y * m, rng.randf_range(-0.06, 0.06)) if not blocky \
				else Vector3(cos(ang) * half.x * m, rng.randf_range(-0.06, 0.06), sin(ang) * half.y * m)
			pts.append(centre + off)
		ring_pts.append(pts)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_smooth_group(-1)   # flat: crisp facets
	var tri := func(p0: Vector3, p1: Vector3, p2: Vector3) -> void:
		# Wound to face out from the middle.
		var mid := (a + b) * 0.5
		if (p2 - p0).cross(p1 - p0).dot((p0 + p1 + p2) / 3.0 - mid) < 0.0:
			st.add_vertex(p0); st.add_vertex(p2); st.add_vertex(p1)
		else:
			st.add_vertex(p0); st.add_vertex(p1); st.add_vertex(p2)
	var first: Array = ring_pts[0]
	var last: Array = ring_pts[ring_pts.size() - 1]
	for k in around:
		var k2 := (k + 1) % around
		tri.call(b, first[k], first[k2])
		tri.call(a, last[k2], last[k])
	for r in ring_pts.size() - 1:
		var p: Array = ring_pts[r]
		var q: Array = ring_pts[r + 1]
		for k in around:
			var k2 := (k + 1) % around
			tri.call(p[k], q[k], q[k2])
			tri.call(p[k], q[k2], p[k2])
	st.generate_normals()
	var m := st.commit()
	m.surface_set_material(0, _lit_mat)
	return m


## The light the soft puffs (dust, smoke, steam, snow, mist) take on: the day's, dim at night and in caves. Set by
## Atmosphere as the day turns.
static func set_daylight(tint: Color) -> void:
	if _puff_mat == null:
		return
	_puff_mat.albedo_color = tint
	_cloud_mat.albedo_color = tint


static func _curve(points: Array) -> Curve:
	var c := Curve.new()
	for p: Vector2 in points:
		c.add_point(p)
	return c


static func _ramp(a: Color, b: Color) -> Gradient:
	var g := Gradient.new()
	g.set_color(0, a)
	g.set_color(1, b)
	return g


## A one-shot burst: made, placed, started and freed when done. Skipped (null) when too many are alive, unless
## `must` (the thing you just did should always show something).
static func _burst(parent: Node, pos: Vector3, mesh: Mesh, count: int, lifetime: float, must := false) -> CPUParticles3D:
	if parent == null or not parent.is_inside_tree() or count <= 0:
		return null
	if _active >= MAX_BURSTS and not must:
		return null
	_setup()
	var p := CPUParticles3D.new()
	p.mesh = mesh
	p.one_shot = true
	p.explosiveness = 0.95
	p.amount = count
	p.lifetime = lifetime
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.local_coords = false
	p.fixed_fps = 60   # stepped evenly (a long frame doesn't throw a burst away), drawn smoothly between steps
	p.fract_delta = true
	if mesh is QuadMesh:
		p.draw_order = CPUParticles3D.DRAW_ORDER_VIEW_DEPTH   # see-through puffs drawn back to front: no popping in front of each other
	parent.add_child(p)
	p.global_position = pos
	_active += 1
	var extra := 0.0
	if _slow > 0.0:
		p.speed_scale = 0.2
		p.create_tween().tween_property(p, "speed_scale", 1.0, _slow).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		extra = _slow * 0.8
	# Its own timer frees it, and the count drops when it leaves the tree whichever way it goes (freed with what
	# it was on, like a crafting session closing): nothing is left holding a burst that's gone.
	p.tree_exited.connect(func() -> void: _active -= 1, CONNECT_ONE_SHOT)
	var t := Timer.new()
	t.wait_time = lifetime + 0.2 + extra
	t.one_shot = true
	t.autostart = true
	t.timeout.connect(p.queue_free)
	p.add_child(t)
	return p


## How long a bit thrown up at `up_speed` (m/s, upward part) from `pos` takes to come down to the ground under it
## under `gravity` (m/s², positive down): bits that fly and fall end as they land, not sinking on into the ground.
## (A ray down for the ground: terrain, rocks, floors. Nothing found: `fallback`.)
static func _land_time(parent: Node, pos: Vector3, up_speed: float, gravity: float, fallback: float) -> float:
	if parent == null or not parent.is_inside_tree():
		return fallback
	var w := parent.get_viewport().get_world_3d()
	var hit := w.direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(pos + Vector3.UP * 0.05, pos + Vector3.DOWN * 12.0, TerrainChunk.LAYER_SOLID))
	if hit.is_empty():
		return fallback
	var h := maxf(pos.y - (hit.position as Vector3).y, 0.05)
	return (up_speed + sqrt(up_speed * up_speed + 2.0 * gravity * h)) / gravity


## Debris thrown up from `pos`: lasts until the middling bit lands (the quicker ones touch down a moment early, the
## higher ones are still dropping as they shrink away), never sinking into the ground below.
static func _fit_to_ground(p: CPUParticles3D, parent: Node, pos: Vector3) -> void:
	if p == null:
		return
	var g := -p.gravity.y
	if g <= 0.1:
		return
	var v := (p.initial_velocity_min + p.initial_velocity_max) * 0.5 * cos(deg_to_rad(p.spread) * 0.5) * maxf(p.direction.normalized().y, 0.0)
	var t := _land_time(parent, pos, v, g, p.lifetime)
	p.lifetime = clampf(t, 0.25, p.lifetime)
	# Shrink over the last part (as they come down), so the moment they vanish they're small and low.
	p.scale_amount_curve = _curve([Vector2(0, 1), Vector2(0.62, 1), Vector2(1, 0)])
	var timer := p.get_child(0) as Timer
	if timer:
		timer.wait_time = p.lifetime + 0.2


## Bursts made inside `body` start in slow motion and catch up over `seconds` (a perfect strike, a finished piece).
static func slow_motion(seconds: float, body: Callable) -> void:
	_slow = seconds
	body.call()
	_slow = 0.0


## A quick flash of light (a strike on hot metal, a finished piece), fading out by itself.
static func flash(parent: Node, pos: Vector3, color := Color(1.0, 0.7, 0.35), energy := 2.0, radius := 3.0, time := 0.25) -> void:
	if parent == null or not parent.is_inside_tree():
		return
	var l := OmniLight3D.new()
	l.light_color = color
	l.light_energy = energy
	l.omni_range = radius
	l.shadow_enabled = false
	parent.add_child(l)
	l.global_position = pos
	var tw := l.create_tween()
	tw.tween_property(l, "light_energy", 0.0, time).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_callback(l.queue_free)


## A ring of glowing motes bursting outwards (a finishing flourish).
static func ring(parent: Node, pos: Vector3, color := Color(1.0, 0.9, 0.55), count := 18, size := 1.0) -> void:
	_setup()
	var p := _burst(parent, pos, _hot_quad, count, 0.8, true)
	if p:
		p.explosiveness = 1.0
		p.emission_shape = CPUParticles3D.EMISSION_SHAPE_RING
		p.emission_ring_axis = Vector3.UP
		p.emission_ring_radius = 0.05 * size
		p.emission_ring_inner_radius = 0.0
		p.emission_ring_height = 0.0
		p.direction = Vector3(1, 0.15, 0)
		p.spread = 180.0
		p.flatness = 0.85
		p.initial_velocity_min = 0.8 * size
		p.initial_velocity_max = 1.2 * size
		p.damping_min = 1.5 * size
		p.damping_max = 2.0 * size
		p.gravity = Vector3(0, 0.3 * size, 0)
		p.scale_amount_min = 0.035 * size
		p.scale_amount_max = 0.06 * size
		p.scale_amount_curve = _curve([Vector2(0, 1), Vector2(1, 0)])
		p.color_ramp = _ramp(Color(color.r * 1.5, color.g * 1.5, color.b * 1.5), Color(color, 0.0))
		_start(p)


## Bubbles popping up at a liquid's surface (a pot on the boil): a continuous emitter, `radius` across.
static func bubbles(radius := 0.1, color := Color(0.75, 0.55, 0.35)) -> CPUParticles3D:
	_setup()
	var p := CPUParticles3D.new()
	p.mesh = _drop
	p.amount = 14
	p.lifetime = 0.6
	p.randomness = 0.6
	p.local_coords = false
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_RING
	p.emission_ring_axis = Vector3.UP
	p.emission_ring_radius = radius
	p.emission_ring_inner_radius = 0.0
	p.emission_ring_height = 0.0
	p.direction = Vector3.UP
	p.spread = 10.0
	p.initial_velocity_min = 0.03
	p.initial_velocity_max = 0.08
	p.gravity = Vector3.ZERO
	p.scale_amount_min = 0.008
	p.scale_amount_max = 0.018
	p.scale_amount_curve = _curve([Vector2(0, 0.3), Vector2(0.85, 1.0), Vector2(1, 1.4)])
	p.color = color.lightened(0.25)
	return p


## Fine dust hanging and drifting in the air round a workplace (sawdust at the bench).
static func motes(box: Vector3, color := Color(0.85, 0.72, 0.5), amount := 24) -> CPUParticles3D:
	_setup()
	var p := CPUParticles3D.new()
	p.mesh = _glow_quad
	p.amount = amount
	p.lifetime = 5.0
	p.randomness = 0.5
	p.local_coords = false
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	p.emission_box_extents = box
	p.direction = Vector3(1, 0.3, 0.2)
	p.spread = 180.0
	p.initial_velocity_min = 0.02
	p.initial_velocity_max = 0.07
	p.gravity = Vector3(0.0, -0.01, 0.0)
	p.scale_amount_min = 0.006
	p.scale_amount_max = 0.012
	var g := Gradient.new()
	g.set_color(0, Color(color, 0.0))
	g.add_point(0.3, Color(color, 0.5))
	g.add_point(0.7, Color(color, 0.5))
	g.set_color(g.get_point_count() - 1, Color(color, 0.0))
	p.color_ramp = g
	return p


## A card of heat haze to hang over something hot; set its strength with set_shimmer.
static func shimmer(size := Vector2(0.3, 0.5)) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = size
	q.center_offset = Vector3(0, size.y * 0.5, 0)
	mi.mesh = q
	var m := ShaderMaterial.new()
	m.shader = preload("res://shaders/heat_shimmer.gdshader")
	mi.material_override = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visible = false
	return mi


static func set_shimmer(mi: MeshInstance3D, strength: float) -> void:
	if mi == null:
		return
	mi.visible = strength > 0.02
	if mi.visible:
		(mi.material_override as ShaderMaterial).set_shader_parameter("strength", strength)


static func _start(p: CPUParticles3D) -> void:
	if p:
		# One-shot CPU particles with explosiveness much above this can fail to show at all (seen with low frame
		# rates); 0.85 still throws them out together.
		p.explosiveness = minf(p.explosiveness, 0.85)
		p.emitting = true


## What colour a plant's leaves are, and its wood (for what flies off it).
static func leaf_color(kind: String) -> Color:
	var pal: WorldPalette = Game.palette
	match kind:
		"pine": return pal.pine_leaves
		"fir": return pal.fir_leaves
		"birch": return pal.birch_leaves
		"willow": return pal.willow_leaves
		"acacia": return pal.acacia_leaves
		"jungle_tree", "palm": return pal.jungle_leaves
		"autumn_oak": return pal.autumn_leaves[0] if not pal.autumn_leaves.is_empty() else pal.oak_leaves
		"oak": return pal.oak_leaves
		"cactus": return pal.cactus
		"giant_mushroom": return pal.mushroom_caps[0] if not pal.mushroom_caps.is_empty() else pal.bush_leaves
		"dead_tree", "log", "stump", "sapling": return pal.dead_wood
	return pal.bush_leaves


static func bark_color(kind: String) -> Color:
	var pal: WorldPalette = Game.palette
	match kind:
		"birch": return pal.birch_bark
		"dead_tree", "log", "stump": return pal.dead_wood
		"cactus": return pal.cactus
	return pal.bark


## True for kinds that have leaves to shake loose.
static func has_leaves(kind: String) -> bool:
	return not kind in ["dead_tree", "log", "stump", "cactus", "giant_mushroom"]


# --- Bursts ---------------------------------------------------------------------------------

## The flash at the point of a hit: a bright spot that swells and is gone in a blink (sells the moment of contact).
static func pop(parent: Node, pos: Vector3, color := Color(1.0, 0.95, 0.85), size := 1.0) -> void:
	_setup()
	var p := _burst(parent, pos, _pop, 2, 0.13)
	if p:
		p.explosiveness = 1.0
		p.initial_velocity_min = 0.0
		p.initial_velocity_max = 0.0
		p.gravity = Vector3.ZERO
		p.angle_min = 0.0
		p.angle_max = 360.0
		p.scale_amount_min = 0.3 * size
		p.scale_amount_max = 0.45 * size
		p.scale_amount_curve = _curve([Vector2(0, 0.35), Vector2(0.3, 1.0), Vector2(1, 1.25)])
		p.color_ramp = _ramp(Color(color.r * 1.3, color.g * 1.3, color.b * 1.3, 0.8), Color(color, 0.0))
		_start(p)


## Bits coming to rest: as the flying ones come down, a few lie on the ground below `pos` (skidding to a stop
## toward you), stay a moment and shrink away. (Particles here can't collide, so this is how they "land".)
static func _settle(parent: Node, pos: Vector3, mesh: Mesh, color: Color, count: int, size: float, delay := 0.4) -> void:
	_setup()
	if count <= 0 or parent == null or not parent.is_inside_tree() or _active >= MAX_BURSTS - 8:
		return
	var cam := parent.get_viewport().get_camera_3d()
	var toward := Vector3.ZERO
	if cam:
		toward = cam.global_position - pos
		toward.y = 0.0
		toward = toward.normalized() * minf(toward.length(), 0.5)
	var w := parent.get_viewport().get_world_3d()
	var from := pos + toward + Vector3.UP * 0.15
	var hit := w.direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * 4.0, TerrainChunk.LAYER_SOLID))
	if hit.is_empty() or (hit.normal as Vector3).y < 0.5:
		return
	var ground: Vector3 = hit.position
	parent.get_tree().create_timer(delay).timeout.connect(func() -> void:
		if not is_instance_valid(parent):
			return
		var p := _burst(parent, ground + Vector3.UP * size * 0.25, mesh, count, 2.2)
		if p:
			p.explosiveness = 0.6   # landing one after another
			p.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
			p.emission_box_extents = Vector3(0.4, 0.0, 0.4)
			p.direction = Vector3(toward.x, 0.0, toward.z) if toward != Vector3.ZERO else Vector3.FORWARD
			p.spread = 70.0
			p.flatness = 1.0
			p.initial_velocity_min = 0.3
			p.initial_velocity_max = 1.0
			p.damping_min = 3.0
			p.damping_max = 5.0
			p.gravity = Vector3.ZERO
			p.particle_flag_rotate_y = true
			p.angle_min = 0.0
			p.angle_max = 360.0
			p.scale_amount_min = size * 0.6
			p.scale_amount_max = size * 1.1
			p.scale_amount_curve = _curve([Vector2(0, 0), Vector2(0.05, 1), Vector2(0.7, 1), Vector2(1, 0)])
			p.color_initial_ramp = _ramp(color, color.darkened(0.2))
			_start(p))

## Which way debris is thrown: out of the surface that was hit (toward whoever hit it) and up, or straight up.
static func _throw_dir(out: Vector3) -> Vector3:
	if out.length() < 0.01:
		return Vector3.UP
	var o := Vector3(out.x, 0.0, out.z).normalized()
	return (o * 0.75 + Vector3.UP * 0.8).normalized()


## Small coloured flakes flying off whatever you hit (and a few left lying where they came down).
static func chips(parent: Node, pos: Vector3, color: Color, count := 10, size := 0.08, spread := 3.5, out := Vector3.ZERO) -> void:
	_setup()
	var p := _burst(parent, pos, _flake, count, 0.9, true)
	if p:
		p.direction = _throw_dir(out)
		p.spread = 60.0
		p.initial_velocity_min = spread * 0.55
		p.initial_velocity_max = spread * 1.15
		p.gravity = Vector3(0, -12, 0)
		p.angular_velocity_min = -720
		p.angular_velocity_max = 720
		p.particle_flag_rotate_y = true
		p.angle_min = 0.0
		p.angle_max = 360.0
		p.scale_amount_min = size * 0.6
		p.scale_amount_max = size * 1.5
		p.color_initial_ramp = _ramp(color.lightened(0.15), color.darkened(0.2))
		_fit_to_ground(p, parent, pos)
		_start(p)
	_settle(parent, pos, _flake, color.darkened(0.1), count / 3, size)


## Chopping: long ragged splinters of pale wood spinning off the cut, flakes of bark, sawdust and a flash.
static func splinters(parent: Node, pos: Vector3, wood: Color, bark: Color, count := 8, size := 1.0, out := Vector3.ZERO) -> void:
	_setup()
	var p := _burst(parent, pos, _sliver, count, 1.0, true)
	if p:
		p.direction = _throw_dir(out)
		p.spread = 55.0
		p.initial_velocity_min = 2.8 * sqrt(size)
		p.initial_velocity_max = 6.0 * sqrt(size)
		p.gravity = Vector3(0, -11, 0)
		p.angular_velocity_min = -900
		p.angular_velocity_max = 900
		p.particle_flag_rotate_y = true
		p.angle_min = 0.0
		p.angle_max = 360.0
		p.scale_amount_min = 0.09 * size
		p.scale_amount_max = 0.26 * size   # a few big ones among the small
		p.color_initial_ramp = _ramp(wood.lightened(0.12), wood.darkened(0.15))
		_fit_to_ground(p, parent, pos)
		_start(p)
	chips(parent, pos, bark, maxi(count * 2 / 3, 3), 0.09 * size, 3.4 * sqrt(size), out)
	pop(parent, pos, Color(1.0, 0.86, 0.62), 0.8 * sqrt(size))
	dust(parent, pos, wood.lightened(0.3), maxi(count / 3, 2), 0.28 * size, 0.6)
	_settle(parent, pos, _sliver, wood, count / 3, 0.12 * size)


## Mining: jagged chunks of stone (or ore, or crystal) burst off the face, thin sharp flakes faster still, a spray
## of grit, a flash and a puff of rock dust.
static func shards(parent: Node, pos: Vector3, color: Color, count := 9, out := Vector3.ZERO) -> void:
	_setup()
	var dir := _throw_dir(out)
	var p := _burst(parent, pos, _chunk, count, 0.9, true)
	if p:
		p.direction = dir
		p.spread = 60.0
		p.initial_velocity_min = 3.0
		p.initial_velocity_max = 6.5
		p.gravity = Vector3(0, -13, 0)
		p.angular_velocity_min = -720
		p.angular_velocity_max = 720
		p.angle_min = 0.0
		p.angle_max = 360.0
		p.particle_flag_rotate_y = true
		p.scale_amount_min = 0.06
		p.scale_amount_max = 0.2   # a few big ones among the small
		p.color_initial_ramp = _ramp(color.lightened(0.04), color.darkened(0.32))   # (flat facets in full sun read pale)
		_fit_to_ground(p, parent, pos)
		_start(p)
	var f := _burst(parent, pos, _flake, maxi(count * 2 / 3, 3), 0.7)
	if f:
		f.direction = dir
		f.spread = 70.0
		f.initial_velocity_min = 4.0
		f.initial_velocity_max = 8.0
		f.gravity = Vector3(0, -13, 0)
		f.angular_velocity_min = -1000
		f.angular_velocity_max = 1000
		f.particle_flag_rotate_y = true
		f.angle_min = 0.0
		f.angle_max = 360.0
		f.scale_amount_min = 0.06
		f.scale_amount_max = 0.13
		f.color_initial_ramp = _ramp(color.lightened(0.08), color.darkened(0.18))
		_fit_to_ground(f, parent, pos)
		_start(f)
	# Grit: a spray of fine specks, faster and further than the rest.
	var g := _burst(parent, pos, _chunk, count + 4, 0.5)
	if g:
		g.direction = dir
		g.spread = 80.0
		g.initial_velocity_min = 4.0
		g.initial_velocity_max = 8.5
		g.gravity = Vector3(0, -14, 0)
		g.scale_amount_min = 0.02
		g.scale_amount_max = 0.04
		g.color = color.lightened(0.3)
		_fit_to_ground(g, parent, pos)
		_start(g)
	pop(parent, pos, Color(1.0, 0.97, 0.9), 1.0)
	dust(parent, pos, color.lightened(0.25), 6, 0.45)
	_settle(parent, pos, _chunk, color.darkened(0.05), count / 3, 0.1)


## Soft dust: puffs that swell, drift up a little and fade.
static func dust(parent: Node, pos: Vector3, color: Color, count := 6, size := 0.4, rise := 0.5) -> void:
	_setup()
	var p := _burst(parent, pos, _puff, count, 1.4)
	if p:
		p.explosiveness = 0.85
		p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
		p.emission_sphere_radius = size * 0.4
		p.direction = Vector3.UP
		p.spread = 90.0
		p.initial_velocity_min = rise * 0.4
		p.initial_velocity_max = rise
		p.gravity = Vector3(0, 0.2, 0)
		p.damping_min = 1.5
		p.damping_max = 2.5
		p.angle_min = 0.0
		p.angle_max = 360.0
		p.scale_amount_min = size * 0.85
		p.scale_amount_max = size * 1.45
		p.angular_velocity_min = -40.0
		p.angular_velocity_max = 40.0
		p.scale_amount_curve = _curve([Vector2(0, 0.35), Vector2(0.25, 0.95), Vector2(1, 1.5)])
		var dg := Gradient.new()   # quick to show, slow to clear
		dg.set_color(0, Color(color, 0.0))
		dg.set_color(1, Color(color, 0.0))
		dg.add_point(0.08, Color(color, 0.85))
		dg.add_point(0.45, Color(color, 0.45))
		p.color_ramp = dg
		_start(p)


## Leaves shaken loose: they flutter and spin down slowly, drifting with the air.
static func leaves(parent: Node, pos: Vector3, color: Color, count := 6, spread := 1.2) -> void:
	_setup()
	var p := _burst(parent, pos, _leaf, count, 2.6)
	if p:
		p.explosiveness = 0.7
		p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
		p.emission_sphere_radius = spread
		p.direction = Vector3(0.3, -1, 0.2)
		p.spread = 60.0
		p.initial_velocity_min = 0.2
		p.initial_velocity_max = 0.8
		p.gravity = Vector3(0.25, -1.3, 0.15)
		p.damping_min = 0.6
		p.damping_max = 1.2
		p.angular_velocity_min = -220
		p.angular_velocity_max = 220
		p.particle_flag_rotate_y = true
		p.scale_amount_min = 0.07
		p.scale_amount_max = 0.12
		p.scale_amount_curve = _curve([Vector2(0, 1), Vector2(0.85, 1), Vector2(1, 0)])
		p.color_initial_ramp = _ramp(color.lightened(0.12), color.darkened(0.12))
		_start(p)


## Sparks: bright streaks flung out, falling as they cool.
static func sparks(parent: Node, pos: Vector3, color := Color(1.0, 0.62, 0.22), count := 10, speed := 3.5) -> void:
	_setup()
	var p := _burst(parent, pos, _hot_streak, count, 0.6, true)
	if p:
		p.direction = Vector3.UP
		p.spread = 85.0
		p.initial_velocity_min = speed * 0.5
		p.initial_velocity_max = speed
		p.gravity = Vector3(0, -9, 0)
		p.particle_flag_align_y = true
		p.scale_amount_min = 0.06
		p.scale_amount_max = 0.11
		p.scale_amount_curve = _curve([Vector2(0, 1), Vector2(0.6, 0.8), Vector2(1, 0)])
		# White-hot as they leave, through the metal's colour, cooling dull as they fall.
		var sg := Gradient.new()
		sg.set_color(0, Color(1.6, 1.45, 1.1, 1.0))
		sg.add_point(0.25, Color(color.r * 1.5, color.g * 1.3, color.b * 1.1, 1.0))
		sg.set_color(sg.get_point_count() - 1, Color(color.darkened(0.4), 0.0))
		p.color_ramp = sg
		_start(p)


## Steam: white puffs rising and swelling (a quench, a boiling pot).
static func steam(parent: Node, pos: Vector3, count := 8, size := 0.25) -> void:
	_setup()
	var p := _burst(parent, pos, _puff, count, 1.6)
	if p:
		p.explosiveness = 0.6
		p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
		p.emission_sphere_radius = size * 0.4
		p.direction = Vector3.UP
		p.spread = 20.0
		p.initial_velocity_min = 0.6
		p.initial_velocity_max = 1.2
		p.gravity = Vector3(0, 0.4, 0)
		p.damping_min = 0.8
		p.damping_max = 1.2
		p.angle_min = 0.0
		p.angle_max = 360.0
		p.scale_amount_min = size * 0.6
		p.scale_amount_max = size
		p.scale_amount_curve = _curve([Vector2(0, 0.5), Vector2(1, 2.0)])
		p.color_ramp = _ramp(Color(0.95, 0.96, 1.0, 0.75), Color(0.95, 0.96, 1.0, 0.0))
		_start(p)


## A splash: droplets thrown up and a ring of spray (going into water, a stone thrown in).
static func splash(parent: Node, pos: Vector3, strength := 1.0) -> void:
	_setup()
	var p := _burst(parent, pos, _drop, roundi(14 * strength), 0.8, true)
	if p:
		p.direction = Vector3.UP
		p.spread = 35.0
		p.initial_velocity_min = 2.0 * strength
		p.initial_velocity_max = 4.0 * strength
		p.gravity = Vector3(0, -12, 0)
		p.scale_amount_min = 0.03
		p.scale_amount_max = 0.06
		p.color_initial_ramp = _ramp(Color(0.82, 0.9, 0.96), Color(0.55, 0.72, 0.85))
		_start(p)
	dust(parent, pos + Vector3(0, 0.05, 0), Color(0.9, 0.95, 1.0), roundi(5 * strength), 0.45 * strength, 0.4)
	# Spray thrown out flat across the surface, and a few fat drops falling back in after.
	var r := _burst(parent, pos + Vector3(0, 0.05, 0), _puff, roundi(10 * strength), 0.7)
	if r:
		r.explosiveness = 1.0
		r.emission_shape = CPUParticles3D.EMISSION_SHAPE_RING
		r.emission_ring_axis = Vector3.UP
		r.emission_ring_radius = 0.25 * strength
		r.emission_ring_inner_radius = 0.2 * strength
		r.emission_ring_height = 0.0
		r.direction = Vector3(1, 0.4, 0)
		r.spread = 180.0
		r.flatness = 0.8
		r.initial_velocity_min = 1.5 * strength
		r.initial_velocity_max = 2.6 * strength
		r.damping_min = 3.0
		r.damping_max = 4.0
		r.gravity = Vector3(0, -2.0, 0)
		r.angle_min = 0.0
		r.angle_max = 360.0
		r.scale_amount_min = 0.18 * strength
		r.scale_amount_max = 0.3 * strength
		r.scale_amount_curve = _curve([Vector2(0, 0.4), Vector2(1, 1.2)])
		r.color_ramp = _ramp(Color(0.96, 0.98, 1.0, 0.7), Color(0.9, 0.95, 1.0, 0.0))
		_start(r)
	var f := _burst(parent, pos, _drop, roundi(5 * strength), 1.1)
	if f:
		f.direction = Vector3.UP
		f.spread = 12.0
		f.initial_velocity_min = 3.0 * strength
		f.initial_velocity_max = 5.0 * strength
		f.gravity = Vector3(0, -11, 0)
		f.scale_amount_min = 0.05
		f.scale_amount_max = 0.08
		f.scale_amount_curve = _curve([Vector2(0, 1), Vector2(0.75, 1), Vector2(0.8, 0)])
		f.color = Color(0.85, 0.92, 0.98)
		_start(f)


## Blood from a hit: a spray of drops thrown away from the blow, a red mist, and drops falling after.
static func blood(parent: Node, pos: Vector3, away: Vector3, amount := 1.0) -> void:
	_setup()
	away.y = maxf(away.y, 0.2)
	var dir := away.normalized() if away.length() > 0.01 else Vector3.UP
	var p := _burst(parent, pos, _drop, roundi(16 * amount), 1.0, true)
	if p:
		p.direction = dir
		p.spread = 30.0
		p.initial_velocity_min = 2.0
		p.initial_velocity_max = 4.5
		p.gravity = Vector3(0, -12, 0)
		p.scale_amount_min = 0.025
		p.scale_amount_max = 0.06
		p.scale_amount_curve = _curve([Vector2(0, 1), Vector2(0.8, 1), Vector2(1, 0.3)])
		p.color_initial_ramp = _ramp(Color(0.62, 0.06, 0.06), Color(0.35, 0.02, 0.03))
		_fit_to_ground(p, parent, pos)
		_start(p)
	var m := _burst(parent, pos, _quad, roundi(5 * amount), 0.7)
	if m:
		m.direction = dir
		m.spread = 40.0
		m.initial_velocity_min = 0.6
		m.initial_velocity_max = 1.4
		m.gravity = Vector3(0, -1.0, 0)
		m.damping_min = 2.0
		m.damping_max = 3.0
		m.scale_amount_min = 0.15
		m.scale_amount_max = 0.3
		m.scale_amount_curve = _curve([Vector2(0, 0.5), Vector2(1, 1.4)])
		m.color_ramp = _ramp(Color(0.55, 0.05, 0.05, 0.55), Color(0.4, 0.02, 0.02, 0.0))
		_start(m)
	var d := _burst(parent, pos, _drop, roundi(6 * amount), 1.4)
	if d:
		d.explosiveness = 0.2
		d.direction = Vector3.DOWN
		d.spread = 10.0
		d.initial_velocity_min = 0.1
		d.initial_velocity_max = 0.4
		d.gravity = Vector3(0, -9, 0)
		d.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
		d.emission_sphere_radius = 0.12
		d.scale_amount_min = 0.02
		d.scale_amount_max = 0.035
		d.color = Color(0.45, 0.03, 0.04)
		_fit_to_ground(d, parent, pos)
		_start(d)
	_settle(parent, pos, _drop, Color(0.32, 0.02, 0.03), roundi(4 * amount), 0.05, 0.3)


## A little twinkle: a few soft stars that pop and fade (picking something up, finishing a craft).
static func twinkle(parent: Node, pos: Vector3, color := Color(1.0, 0.92, 0.6), count := 6, size := 1.0) -> void:
	_setup()
	var p := _burst(parent, pos, _hot_quad, count, 0.7)
	if p:
		p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
		p.emission_sphere_radius = 0.2 * size
		p.direction = Vector3.UP
		p.spread = 180.0
		p.initial_velocity_min = 0.3 * size
		p.initial_velocity_max = 0.9 * size
		p.gravity = Vector3(0, 0.6 * size, 0)
		p.scale_amount_min = 0.08 * size
		p.scale_amount_max = 0.16 * size
		p.scale_amount_curve = _curve([Vector2(0, 0), Vector2(0.25, 1), Vector2(1, 0)])
		p.color = color
		_start(p)


# --- Continuous emitters ----------------------------------------------------------------------

## Embers rising off a fire, flickering out as they climb. `size` scales it (a torch is small, a forge big).
static func embers(size := 1.0, color := Color(1.0, 0.58, 0.2)) -> CPUParticles3D:
	_setup()
	var p := CPUParticles3D.new()
	p.mesh = _glow_quad
	p.amount = maxi(5, roundi(13 * size))
	p.lifetime = 1.8
	p.randomness = 0.6
	p.local_coords = false
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	p.emission_sphere_radius = 0.12 * size
	p.direction = Vector3.UP
	p.spread = 25.0
	p.initial_velocity_min = 0.5 * size
	p.initial_velocity_max = 1.3 * size
	p.gravity = Vector3(0.15, 0.6, 0.0)
	p.damping_min = 0.3
	p.damping_max = 0.6
	p.tangential_accel_min = -0.6
	p.tangential_accel_max = 0.6
	p.scale_amount_min = 0.025
	p.scale_amount_max = 0.045
	p.scale_amount_curve = _curve([Vector2(0, 1), Vector2(0.6, 0.8), Vector2(1, 0)])
	var eg := Gradient.new()   # bright as it leaves the fire, flickering darker as it climbs
	eg.set_color(0, Color(1.5, 0.95, 0.4))
	eg.add_point(0.4, Color(color.r * 1.4, color.g * 1.2, color.b, 1.0))
	eg.set_color(eg.get_point_count() - 1, Color(color.darkened(0.5), 0.0))
	p.color_ramp = eg
	p.visibility_range_end = 60.0
	return p


## Wisps of smoke curling up and spreading out.
static func smoke(size := 1.0, color := Color(0.36, 0.35, 0.35)) -> CPUParticles3D:
	_setup()
	var p := CPUParticles3D.new()
	p.mesh = _puff
	p.amount = maxi(5, roundi(11 * size))
	p.lifetime = 4.0
	p.randomness = 0.5
	p.local_coords = false
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	p.emission_sphere_radius = 0.1 * size
	p.direction = Vector3.UP
	p.spread = 12.0
	p.initial_velocity_min = 0.4 * size
	p.initial_velocity_max = 0.8 * size
	p.gravity = Vector3(0.12, 0.25, 0.05)
	p.damping_min = 0.2
	p.damping_max = 0.4
	p.angle_min = 0.0
	p.angle_max = 360.0
	p.angular_velocity_min = -25
	p.angular_velocity_max = 25
	p.scale_amount_min = 0.3 * size
	p.scale_amount_max = 0.5 * size
	p.scale_amount_curve = _curve([Vector2(0, 0.35), Vector2(0.5, 1.8), Vector2(1, 3.0)])
	var g := Gradient.new()   # dark and dense off the fire, thinning to a pale haze as it spreads
	g.set_color(0, Color(color.darkened(0.2), 0.0))
	g.add_point(0.12, Color(color.darkened(0.1), 0.32))
	g.add_point(0.5, Color(color.lightened(0.1), 0.16))
	g.set_color(g.get_point_count() - 1, Color(color.lightened(0.25), 0.0))
	p.color_ramp = g
	p.visibility_range_end = 90.0
	return p


## A fire's particles together (embers and smoke) under one node, to hang on a campfire, brazier or torch.
static func fire(size := 1.0, smoke_at := Vector3(0, 0.3, 0)) -> Node3D:
	var n := Node3D.new()
	n.name = "FireFx"
	n.add_child(embers(size))
	var s := smoke(size)
	s.position = smoke_at
	n.add_child(s)
	return n


## Switch a fire's particles on or off (they cost nothing while off: used to skip far-away fires).
static func set_fire_on(n: Node, on: bool) -> void:
	if n == null:
		return
	for c in n.get_children():
		if c is CPUParticles3D and (c as CPUParticles3D).emitting != on:
			(c as CPUParticles3D).emitting = on


# --- Ambient (see AmbientFx) ------------------------------------------------------------------

static func _ambient(mesh: Mesh, amount: int, lifetime: float, box: Vector3) -> CPUParticles3D:
	_setup()
	var p := CPUParticles3D.new()
	p.mesh = mesh
	p.amount = amount
	p.lifetime = lifetime
	p.randomness = 0.5
	p.local_coords = false
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	p.emission_box_extents = box
	p.emitting = false
	return p


## Fireflies: little lights drifting about low over the grass, blinking on and off.
static func fireflies() -> CPUParticles3D:
	_setup()   # (before the mesh is read: it's made there)
	var p := _ambient(_glow_quad, 40, 7.0, Vector3(14, 1.2, 14))
	p.direction = Vector3.UP
	p.spread = 180.0
	p.initial_velocity_min = 0.1
	p.initial_velocity_max = 0.35
	p.gravity = Vector3(0, 0.02, 0)
	p.tangential_accel_min = -0.15
	p.tangential_accel_max = 0.15
	p.scale_amount_min = 0.08
	p.scale_amount_max = 0.12
	var g := Gradient.new()   # blinks: dark, glow, dark, glow, dark
	g.set_color(0, Color(0.75, 1.0, 0.35, 0.0))
	g.add_point(0.18, Color(0.85, 1.0, 0.45, 1.0))
	g.add_point(0.32, Color(0.75, 1.0, 0.35, 0.0))
	g.add_point(0.55, Color(0.75, 1.0, 0.35, 0.0))
	g.add_point(0.7, Color(0.9, 1.0, 0.5, 1.0))
	g.set_color(g.get_point_count() - 1, Color(0.75, 1.0, 0.35, 0.0))
	p.color_ramp = g
	return p


## Leaves coming down out of the canopy and spinning to the ground.
static func falling_leaves() -> CPUParticles3D:
	_setup()   # (before the mesh is read: it's made there)
	var p := _ambient(_leaf, 26, 8.0, Vector3(18, 2.5, 18))
	p.direction = Vector3.DOWN
	p.spread = 30.0
	p.initial_velocity_min = 0.2
	p.initial_velocity_max = 0.5
	p.gravity = Vector3(0.3, -0.9, 0.15)
	p.damping_min = 0.3
	p.damping_max = 0.6
	p.angular_velocity_min = -160
	p.angular_velocity_max = 160
	p.tangential_accel_min = -0.4
	p.tangential_accel_max = 0.4
	p.particle_flag_rotate_y = true
	p.scale_amount_min = 0.08
	p.scale_amount_max = 0.13
	p.scale_amount_curve = _curve([Vector2(0, 0), Vector2(0.05, 1), Vector2(0.9, 1), Vector2(1, 0)])
	return p


## Snow drifting down and sideways.
static func snowfall() -> CPUParticles3D:
	_setup()   # (before the mesh is read: it's made there)
	var p := _ambient(_quad, 160, 7.0, Vector3(20, 5, 20))
	p.direction = Vector3.DOWN
	p.spread = 15.0
	p.initial_velocity_min = 0.6
	p.initial_velocity_max = 1.1
	p.gravity = Vector3(0.35, -0.5, 0.15)
	p.damping_min = 0.2
	p.damping_max = 0.4
	p.tangential_accel_min = -0.3
	p.tangential_accel_max = 0.3
	p.scale_amount_min = 0.04
	p.scale_amount_max = 0.08
	var g := Gradient.new()
	g.set_color(0, Color(1, 1, 1, 0.0))
	g.add_point(0.1, Color(1, 1, 1, 0.9))
	g.add_point(0.85, Color(1, 1, 1, 0.9))
	g.set_color(g.get_point_count() - 1, Color(1, 1, 1, 0.0))
	p.color_ramp = g
	return p


## Dust motes and grit drifting along on the wind (deserts, badlands, dry plains).
static func dust_drift() -> CPUParticles3D:
	_setup()   # (before the mesh is read: it's made there)
	var p := _ambient(_quad, 70, 6.0, Vector3(18, 2.0, 18))
	p.direction = Vector3(1, 0.1, 0.4)
	p.spread = 25.0
	p.initial_velocity_min = 0.8
	p.initial_velocity_max = 1.8
	p.gravity = Vector3(0.1, 0.02, 0.05)
	p.tangential_accel_min = -0.2
	p.tangential_accel_max = 0.2
	p.scale_amount_min = 0.03
	p.scale_amount_max = 0.09
	return p


## Spray over a cascade: fine white mist thrown up off the falling water, drifting and fading. `width`: the river's.
static func spray(width: float) -> CPUParticles3D:
	_setup()
	var p := CPUParticles3D.new()
	p.mesh = _puff
	p.amount = 16
	p.lifetime = 2.4
	p.local_coords = false
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	p.emission_box_extents = Vector3(width * 0.8, 0.2, width * 0.8)
	p.direction = Vector3.UP
	p.spread = 35.0
	p.initial_velocity_min = 0.4
	p.initial_velocity_max = 1.2
	p.gravity = Vector3(0.1, -0.1, 0.05)
	p.damping_min = 0.4
	p.damping_max = 0.8
	p.angle_min = 0.0
	p.angle_max = 360.0
	p.scale_amount_min = 0.8
	p.scale_amount_max = 1.6
	p.scale_amount_curve = _curve([Vector2(0, 0.4), Vector2(1, 1.5)])
	var g := Gradient.new()
	g.set_color(0, Color(0.95, 0.98, 1.0, 0.0))
	g.set_color(1, Color(0.95, 0.98, 1.0, 0.0))
	g.add_point(0.2, Color(0.95, 0.98, 1.0, 0.3))
	p.color_ramp = g
	p.emitting = false
	p.visibility_range_end = 90.0
	return p


## Water falling from a cave ceiling: pale streaks pouring down `fall` metres over a strip `width` wide.
static func fall_stream(width: float, fall: float) -> CPUParticles3D:
	_setup()
	var p := CPUParticles3D.new()
	p.mesh = _puff
	p.amount = 22
	p.lifetime = sqrt(2.0 * fall / 9.8) * 0.9 + 0.05
	p.local_coords = false
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	p.emission_box_extents = Vector3(width * 0.35, 0.05, width * 0.12)
	p.direction = Vector3.DOWN
	p.spread = 4.0
	p.initial_velocity_min = 0.6
	p.initial_velocity_max = 1.4
	p.gravity = Vector3(0, -9.8, 0)
	p.scale_amount_min = 0.35
	p.scale_amount_max = 0.6
	var g := Gradient.new()
	g.set_color(0, Color(0.9, 0.95, 1.0, 0.0))
	g.set_color(1, Color(0.9, 0.95, 1.0, 0.0))
	g.add_point(0.15, Color(0.9, 0.95, 1.0, 0.35))
	g.add_point(0.85, Color(0.9, 0.95, 1.0, 0.25))
	p.color_ramp = g
	p.emitting = false
	p.visibility_range_end = 60.0
	return p


## Mist: big soft pale puffs drifting slowly along low over the ground (the jungle's damp air).
static func mist() -> CPUParticles3D:
	_setup()   # (before _puff is read: it's made there)
	var p := _ambient(_puff, 22, 12.0, Vector3(20, 1.2, 20))
	p.direction = Vector3(1, 0.05, 0.3)
	p.spread = 40.0
	p.initial_velocity_min = 0.15
	p.initial_velocity_max = 0.4
	p.gravity = Vector3(0.02, 0.0, 0.01)
	p.angle_min = 0.0
	p.angle_max = 360.0
	p.angular_velocity_min = -4.0
	p.angular_velocity_max = 4.0
	p.scale_amount_min = 3.5
	p.scale_amount_max = 6.0
	var g := Gradient.new()
	g.set_color(0, Color(0.85, 0.92, 0.86, 0.0))
	g.set_color(1, Color(0.85, 0.92, 0.86, 0.0))
	g.add_point(0.3, Color(0.85, 0.92, 0.86, 0.16))
	g.add_point(0.7, Color(0.85, 0.92, 0.86, 0.12))
	p.color_ramp = g
	return p


## Water dripping from a cave ceiling: one drop at a time, falling `fall` metres and gone as it lands.
static func drip(fall: float) -> CPUParticles3D:
	_setup()
	var p := CPUParticles3D.new()
	p.mesh = _drop
	p.amount = 1
	p.lifetime = sqrt(2.0 * fall / 9.8)   # it lands (and is gone) just as the next one falls
	p.randomness = 0.0
	p.local_coords = false
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.direction = Vector3.DOWN
	p.spread = 0.0
	p.initial_velocity_min = 0.0
	p.initial_velocity_max = 0.0
	p.gravity = Vector3(0, -9.8, 0)
	p.scale_amount_min = 0.02
	p.scale_amount_max = 0.028
	# Swelling off the tip, then falling; it vanishes as it reaches the floor.
	p.scale_amount_curve = _curve([Vector2(0, 0.3), Vector2(0.12, 1.0), Vector2(0.96, 1.0), Vector2(1, 0)])
	p.color = Color(0.7, 0.82, 0.88)
	p.visibility_range_end = 30.0
	return p


## Set the colour of an ambient emitter's bits (faded in and out at the ends of their lives).
static func tint_ambient(p: CPUParticles3D, color: Color, alpha := 1.0) -> void:
	var g := Gradient.new()
	g.set_color(0, Color(color, 0.0))
	g.add_point(0.12, Color(color, alpha))
	g.add_point(0.85, Color(color, alpha))
	g.set_color(g.get_point_count() - 1, Color(color, 0.0))
	p.color_ramp = g


# --- Bigger moments ---------------------------------------------------------------------------

## Topple a chopped tree away from the player, then fade it out.
static func fall_tree(parent: Node, mesh: Mesh, xf: Transform3D, away: Vector3, color: Color, leaf := Color(0.35, 0.55, 0.3)) -> void:
	_setup()
	var pivot := Node3D.new()
	parent.add_child(pivot)
	pivot.global_transform = Transform3D(Basis(), xf.origin)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.transform = Transform3D(xf.basis, Vector3.ZERO)
	pivot.add_child(mi)
	away.y = 0.0
	away = away.normalized() if away.length() > 0.01 else Vector3.FORWARD
	var axis := Vector3.UP.cross(away).normalized()
	# It comes to rest along the ground it falls onto: further than flat down a slope, short of flat up one
	# (the crown props it a little off the ground, hence a few degrees short of the slope itself).
	var height := mesh.get_aabb().size.y * xf.basis.get_scale().y
	var reach := maxf(height * 0.6, 1.0)
	var land := xf.origin + away * reach
	var rise := Game.world_gen.get_height(land.x, land.z) - Game.world_gen.get_height(xf.origin.x, xf.origin.z)
	var rest := clampf(deg_to_rad(84.0) - atan2(rise, reach), deg_to_rad(40.0), deg_to_rad(130.0))
	leaves(parent, xf.origin + Vector3(0, height * 0.75, 0), leaf, 10, 1.4)   # shaken loose as it goes
	# The fall's sound creaks first and crashes 0.85 s in: started so the crash meets the ground.
	var crash := Vector3(land.x, Game.world_gen.get_height(land.x, land.z) + 0.3, land.z)
	parent.get_tree().create_timer(0.65).timeout.connect(func() -> void: Audio.play_3d("tree_fall", crash, 2.0))
	var tw := pivot.create_tween()
	tw.tween_method(func(a: float) -> void: pivot.basis = Basis(axis, a), 0.0, rest, 1.5) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.tween_callback(func() -> void:
		var hit := Vector3(land.x, Game.world_gen.get_height(land.x, land.z) + 0.3, land.z)
		splinters(parent, hit, color.lightened(0.3), color, 10)
		dust(parent, hit, Color(0.62, 0.55, 0.42), 10, 0.9, 0.8)
		for k in 3:   # and all along the trunk where it slammed down
			var along := xf.origin.lerp(land, 0.25 + k * 0.3)
			along.y = Game.world_gen.get_height(along.x, along.z) + 0.25
			dust(parent, along, Color(0.62, 0.55, 0.42), 5, 0.7, 0.6)
		leaves(parent, hit + Vector3(0, 0.8, 0), leaf, 14, 1.8)
		Game.impact.emit(hit, clampf(height / 8.0, 0.4, 1.2)))
	tw.tween_interval(1.6)
	# Then it goes: a little dust rising all along it, and the trunk settles down and shrinks away as one (squashing
	# it along its length read as the tree sliding back into its stump).
	tw.tween_callback(func() -> void:
		for k in 4:
			var along := xf.origin.lerp(land, 0.15 + k * 0.25)
			along.y = Game.world_gen.get_height(along.x, along.z) + 0.2
			dust(parent, along, Color(0.6, 0.54, 0.42), 4, 0.8, 0.4))
	# (About the middle of the lying trunk, so it doesn't draw back toward its foot.)
	var base_pos := pivot.position
	var base_scale := mi.scale
	var mid := (land - xf.origin) * 0.5
	mid.y = 0.0
	tw.tween_method(func(k: float) -> void:
		var s := 1.0 - 0.97 * k
		mi.scale = base_scale * s
		pivot.position = base_pos + mid * (1.0 - s) + Vector3.DOWN * 0.5 * k, 0.0, 1.0, 0.9).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.tween_callback(pivot.queue_free)


## Rocks and bushes: shrink away with a burst.
static func crumble(parent: Node, mesh: Mesh, xf: Transform3D, color := Color(0.55, 0.56, 0.6), is_rock := true) -> void:
	_setup()
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	parent.add_child(mi)
	mi.global_transform = xf
	var at := xf.origin + Vector3(0, 0.3, 0)
	if is_rock:
		shards(parent, at, color, 12)
		dust(parent, at, color.lightened(0.2), 10, 0.75, 0.7)
	else:
		leaves(parent, at + Vector3(0, 0.3, 0), color, 8, 0.5)
	var tw := mi.create_tween()
	tw.tween_property(mi, "scale", mi.scale * 0.05, 0.35).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_IN)
	tw.tween_callback(mi.queue_free)
