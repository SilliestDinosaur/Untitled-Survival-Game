extends CharacterBody3D
## First-person player: mouse look, walk/sprint/jump, swimming, fall damage, head bob,
## footsteps, and actions: swing (destroy / hunt) with the held tool, Interact to harvest by hand,
## pick up and drop items, eat. World changes go through GameActions (host-authoritative later).

signal landed(impact: float)
signal hint(text: String)   ## short messages for the HUD ("Too hard to break by hand")
signal hit_landed           ## a swing connected with something
signal open_crafting(kind: String)   ## Interact on a station: open its crafting panel
signal open_chest(structure_id: String)   ## Interact on a chest: open it beside the satchel
signal open_cache(key: String)   ## Interact with a chest that's part of the world (a cave camp's, a ruin's, a vault's)
signal crafting_started      ## a crafting minigame began (the satchel should close)

const REACH := 3.2
const PICKUP_SCENE_LAYER := 2
const STEP_UP := 0.36   ## the highest ledge (a stair tread, a log) the body walks up without jumping

@export var walk_speed := 5.0
@export var sprint_speed := 8.5
@export var swim_speed := 3.4
@export var jump_velocity := 5.4
@export var ground_accel := 11.0
@export var air_accel := 2.5
@export var coyote_time := 0.12        ## can still jump this long after walking off a ledge
@export var jump_buffer := 0.15        ## jump pressed slightly before landing still counts
@export var safe_fall_speed := 11.0    ## landing faster than this hurts
@export var fall_damage_per_ms := 7.0

@onready var head: Node3D = $Head
@onready var camera: Camera3D = $Head/Camera3D
@onready var ray: RayCast3D = $Head/Camera3D/Interact
@onready var stats: PlayerStats = $Stats

var player_id := Game.LOCAL_PLAYER
var active := false
var spawn_point := Vector3.ZERO
## How sheltered you are where you stand, 0..1 (see GameActions.shelter_at): it keeps the cold off.
var shelter := 0.0
## Your bed (a structure id, "" for none): you wake there after a fall, instead of back at the island's landing.
var bed := ""
## In bed for the night, waiting for the morning (any move gets you up again).
var sleeping := false
signal woke   ## the night passed while you slept
var swimming := false
var underwater := false
var climbing := false          ## on a vine-hung rock face
var _vines: Array = []         ## [top, down the face (unit), length, half width, out of the face] near here
var _vine_scan := 0.0
const CLIMB_SPEED := 2.6
## What the crosshair is on: {} or {name, label, resource/chunk | animal | pickup, actions}.
var looking_at := {}
var inventory: Inventory
var viewmodel: Viewmodel
var is_sprinting := false   ## animals hear you from farther away
var _rng := RandomNumberGenerator.new()
var _swing_cooldown := 0.0
var _interact_cooldown := 0.0
var _shake := 0.0

var _gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity")
var _exhausted := false
var _coyote := 0.0
var _jump_buffer := 0.0
var _was_on_floor := true
var _bob_time := 0.0
var _bob_amount := 0.0
var _last_step := 0
var _land_dip := 0.0
var _fov_kick := 0.0
var _kick := Vector3.ZERO     ## camera rotation knocked by a blow (pitch, yaw, roll), springing back
var _lean := 0.0              ## roll into a strafe
var _cold := 0.0
var _heat := 0.0
var fire_distance := INF   ## metres to the nearest campfire or forge (for the screen's warm glow right by one)
var _exposure_timer := 0.0
## While holding a placeable: {ok, reason, pos, yaw, name}
var placement := {}
var _snapped_level := 0   ## storey the building preview is on (for the prompt)
var _ghost: MeshInstance3D
var _place_turns := 0   ## quarter turns from Rotate (R) for the piece being placed
## The building wheel's pick for the Building Plan: a shape (GameActions.SHAPES) in a material (GameActions.MATERIALS).
var build_choice := {"shape": "wall", "mat": "wood", "page": 0}   ## the wheel's picks (and per page, "decor<page>")
var wheel_open := false   ## set by the building wheel while it's up (placing waits until it closes)
var crafting: Node = null  ## the crafting minigame you're at (CraftSession), if any: you stand still while it runs
var _ghost_kind := ""
var _ghost_ok_mat: StandardMaterial3D
var _ghost_bad_mat: StandardMaterial3D
var _ghost_wait_mat: StandardMaterial3D
var _turns_by_kind := {}   ## piece kind -> quarter turns last chosen for it


func _ready() -> void:
	ray.add_exception(self)
	_rng.randomize()
	inventory = Game.inventory_of(player_id)
	viewmodel = Viewmodel.new()
	camera.add_child(viewmodel)
	viewmodel.strike.connect(_on_strike)
	viewmodel.grab.connect(_on_grab)
	Net.morning.connect(_on_morning)
	inventory.changed.connect(func() -> void: viewmodel.hold(inventory.selected_item()))
	inventory.tool_broke.connect(func(id: String) -> void:
		hint.emit("Your %s broke!" % ItemDB.display_name(id))
		Audio.play("tool_break", -1.0))
	reset_inventory()
	stats.damaged.connect(func(amount: float) -> void:
		if amount >= 3.0:
			Audio.play("hurt", linear_to_db(clampf(amount / 25.0, 0.45, 1.0)), randf_range(0.92, 1.05))
		_shake = minf(_shake + amount / 20.0, 1.0)
		kick(Vector3(randf_range(0.02, 0.04), randf_range(-0.03, 0.03), randf_range(-0.04, 0.04)) * clampf(amount / 15.0, 0.4, 1.5)))
	Game.impact.connect(_on_impact)
	set_active(false)


## Places marked on the map: [{"pos": [x, z], "name", "color" (index)}], and where you last fell ([x, y, z] or []).
var markers: Array = []
var progress := {}   ## first steps and journal milestones (see progress.gd)
var death_pos: Array = []
const MAX_MARKERS := 24


## Everything about the player that goes into a save file.
func to_save_data() -> Dictionary:
	return {
		"pos": [global_position.x, global_position.y, global_position.z],
		"yaw": rotation.y,
		"pitch": head.rotation.x,
		"health": stats.health,
		"hunger": stats.hunger,
		"stamina": stats.stamina,
		"warmth": stats.warmth,
		"effects": stats.effects.duplicate(),
		"inventory": inventory.to_data(),
		"markers": markers.duplicate(true),
		"death": death_pos,
		"progress": progress,
		"bed": bed,
	}


func apply_save_data(d: Dictionary) -> void:
	if d.is_empty():
		return
	var p: Array = d.get("pos", [])
	if p.size() == 3:
		global_position = Vector3(p[0], p[1], p[2])
	rotation = Vector3(0, float(d.get("yaw", 0.0)), 0)
	head.rotation.x = float(d.get("pitch", 0.0))
	velocity = Vector3.ZERO
	stats.health = float(d.get("health", stats.max_health))
	stats.hunger = float(d.get("hunger", stats.max_hunger))
	stats.stamina = float(d.get("stamina", stats.max_stamina))
	stats.warmth = float(d.get("warmth", stats.max_warmth))
	stats.effects = d.get("effects", {})
	markers = d.get("markers", [])
	death_pos = d.get("death", [])
	progress = d.get("progress", {})
	bed = String(d.get("bed", ""))
	if d.has("inventory"):
		inventory.from_data(d.inventory)
	elif d.has("items"):   # older saves: item counts only
		inventory.clear(true)
		var items: Dictionary = d.items
		for id: String in items:
			inventory.add(id, int(items[id]), true)


## Fresh start: just a rock in hand (also used after dying).
## Dying drops everything you carried where you fall, and leaves you with a rock.
func reset_inventory() -> void:
	if Net.is_client():
		Net.request("reset", {"pos": global_position})
		inventory.select(0)
		return
	GameActions.drop_all(inventory, global_position)
	inventory.clear(true)
	inventory.add("rock", 1, true)
	inventory.select(0)


## Craft a recipe: a minigame for cooking, ingots and tools (`times` in a row), at once for everything else.
## The answer comes back through `done` ({ok, reason, out, made}) for an instant craft; a minigame reports its
## own progress on screen.
func craft(r: Dictionary, times: int, done: Callable) -> void:
	if CraftSession.mode_for(r) < 0:
		Net.request("craft", {"recipe": r.id, "pos": global_position, "times": times}, done)
		return
	if crafting:
		return
	var problem := CraftSession.problem(self, r)
	if problem != "":
		done.call({"ok": false, "reason": problem})
		return
	crafting_started.emit()
	var session := CraftSession.new()
	get_parent().add_child(session)
	session.begin(self, r, times)


func set_active(on: bool) -> void:
	if not on and crafting:
		crafting.stop(true)   # leaving the world: drop the crafting view straight away
	active = on
	looking_at = {}
	set_physics_process(on)
	set_process(on)
	set_process_unhandled_input(on)
	camera.current = on
	if _ghost and not on:
		_ghost.visible = false
	if on:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _unhandled_input(event: InputEvent) -> void:
	if crafting:
		return
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var sens := 0.0022 * Settings.mouse_sensitivity
		rotate_y(-event.relative.x * sens)
		head.rotate_x(-event.relative.y * sens * (-1.0 if Settings.invert_y else 1.0))
		head.rotation.x = clampf(head.rotation.x, deg_to_rad(-89), deg_to_rad(89))
		viewmodel.add_sway(event.relative)
	elif event is InputEventMouseButton and event.pressed and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		if event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			inventory.select(inventory.selected + 1)
		elif event.button_index == MOUSE_BUTTON_WHEEL_UP:
			inventory.select(inventory.selected - 1)
	for i in Inventory.HOTBAR_SIZE:
		if event.is_action_pressed("slot_%d" % (i + 1)):
			inventory.select(i)
	if event.is_action_pressed("drop") and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		drop_selected(Input.is_key_pressed(KEY_CTRL))

## Moves the body, and walks up any step it would otherwise stop at: when the body is pressed against
## something on the ground, it tries again raised by STEP_UP, walks on at the speed it wants to go, then
## drops back onto whatever it reached.
func _move_with_steps(delta: float, desired: Vector3) -> void:
	var before := global_transform
	var was_on_floor := is_on_floor()
	move_and_slide()
	if swimming or not was_on_floor or not is_on_wall() or desired.length() < 0.01:
		return
	var slid := global_transform
	global_transform = before
	if _climb(desired * delta, before.origin):
		return
	global_transform = slid


## One attempt at a step: up, forward, then down onto the ground there. Keeps the step only if the
## body got most of the way along the wanted walk and landed on something walkable.
func _climb(wanted: Vector3, start: Vector3) -> bool:
	var up := Vector3.UP * STEP_UP
	if test_move(global_transform, up):
		return false   # no room above
	global_position += up
	move_and_collide(wanted)
	var down := move_and_collide(Vector3.DOWN * (STEP_UP + 0.1))
	if down == null:
		return false   # nothing under the step: it's a drop, not a step
	# The rounded foot lands on a tread's edge, so the contact normal is tilted; what matters is that the
	# body rose and kept most of its forward walk.
	var rose := global_position.y - start.y
	var progress := Vector2(global_position.x - start.x, global_position.z - start.z).length()
	return rose > 0.05 and progress >= wanted.length() * 0.5


func _physics_process(delta: float) -> void:
	var on_floor := is_on_floor()
	var was_swimming := swimming
	var water_y: float = Game.world_gen.water_level(global_position.x, global_position.z)
	swimming = not Game.in_cave and global_position.y + 1.0 < water_y
	if swimming and not was_swimming and velocity.y < -2.0:   # into the water
		Effects.splash(get_parent(), Vector3(global_position.x, water_y, global_position.z), clampf(-velocity.y / 8.0, 0.6, 1.6))
		Audio.play("splash", linear_to_db(clampf(-velocity.y / 10.0, 0.45, 1.0)), randf_range(0.9, 1.05))
	var input := Input.get_vector("move_left", "move_right", "move_forward", "move_back") if not crafting else Vector2.ZERO
	if sleeping:
		if input != Vector2.ZERO or Input.is_action_just_pressed("jump"):
			sleeping = false   # got up again
			Net.request("wake", {})
		input = Vector2.ZERO
	var dir := (transform.basis * Vector3(input.x, 0.0, input.y)).normalized()

	# Timers that make jumping feel forgiving.
	_coyote = coyote_time if on_floor else maxf(_coyote - delta, 0.0)
	_jump_buffer = jump_buffer if Input.is_action_just_pressed("jump") and not crafting else maxf(_jump_buffer - delta, 0.0)

	if stats.stamina <= 0.0:
		_exhausted = true
	elif stats.stamina > 25.0:
		_exhausted = false
	var sprinting := Input.is_action_pressed("sprint") and input.y < -0.1 and not _exhausted and on_floor and not swimming

	var speed := walk_speed
	if swimming:
		speed = swim_speed
	elif sprinting:
		speed = sprint_speed

	# Vines on a rock face: walk into them and you climb (jump lets go).
	climbing = not swimming and dir != Vector3.ZERO and not Input.is_action_pressed("jump") and _on_vines(dir, delta)
	if climbing:
		velocity.y = CLIMB_SPEED
		_coyote = coyote_time
	elif swimming:
		# Float near the surface; hold jump to rise, otherwise bob at chest height.
		var target_y := water_y - 1.35
		var up := 3.0 if Input.is_action_pressed("jump") else (target_y - global_position.y) * 2.0
		velocity.y = lerpf(velocity.y, up, 1.0 - exp(-4.0 * delta))
		_jump_buffer = 0.0
	else:
		if not on_floor:
			velocity.y -= _gravity * delta
		if _jump_buffer > 0.0 and _coyote > 0.0:
			velocity.y = jump_velocity
			_jump_buffer = 0.0
			_coyote = 0.0

	var accel := ground_accel if (on_floor or swimming) else air_accel
	var w := 1.0 - exp(-accel * delta)
	# A river's current carries you along while you swim (and tugs at you while you wade).
	var current := Vector2.ZERO
	if not Game.in_cave and global_position.y < water_y:
		current = Rivers.flow_at(Game.world_gen.rivers, global_position.x, global_position.z) * (1.0 if swimming else 0.35)
	velocity.x = lerpf(velocity.x, dir.x * speed + current.x, w)
	velocity.z = lerpf(velocity.z, dir.z * speed + current.y, w)

	var fall_speed := -velocity.y
	_move_with_steps(delta, Vector3(dir.x, 0.0, dir.z) * speed)
	# Swimming into a bank: pull yourself up and out onto it.
	if swimming and is_on_wall() and dir != Vector3.ZERO and get_wall_normal().dot(dir) < -0.3:
		velocity.y = maxf(velocity.y, 4.2)

	# Landing: camera dip, thud, fall damage.
	if is_on_floor() and not _was_on_floor and not swimming:
		_land_dip = clampf(fall_speed * 0.018, 0.0, 0.35)
		if fall_speed > 4.0:
			kick(Vector3(-clampf(fall_speed * 0.004, 0.0, 0.06), 0.0, randf_range(-0.01, 0.01)))
		if fall_speed > 3.0:
			Audio.land(fall_speed / 12.0)
		if fall_speed > 5.0:
			_kick_dust(clampf(fall_speed / 10.0, 0.6, 1.6), 8)
		if fall_speed > safe_fall_speed:
			stats.take_damage((fall_speed - safe_fall_speed) * fall_damage_per_ms)
		landed.emit(fall_speed)
		viewmodel.land(fall_speed / 10.0)
	_was_on_floor = is_on_floor()

	# Keep the player on the map, and catch anyone who falls through the world.
	global_position.x = clampf(global_position.x, 4.0, Game.WORLD_SIZE - 4.0)
	global_position.z = clampf(global_position.z, 4.0, Game.WORLD_SIZE - 4.0)
	if global_position.y < -40.0 and not Game.in_cave:
		respawn()

	is_sprinting = sprinting and input != Vector2.ZERO
	_exposure_timer -= delta
	if _exposure_timer <= 0.0:
		_exposure_timer = 0.5
		_update_exposure()
	stats.tick(delta, is_sprinting, _cold, _heat)
	_update_camera(delta, sprinting, input)
	_update_looking_at()
	_update_placement()
	_update_actions(delta)


## A puff of whatever's underfoot: sand, snow, dirt (landing hard, running on loose ground).
func _kick_dust(size: float, count: int) -> void:
	if Game.in_cave or swimming:
		return
	var p := global_position
	var col: Color
	match Game.world_gen.get_surface(p.x, p.z):
		"sand": col = Game.palette.sand
		"snow": col = Game.palette.snow
		"rock": col = Game.palette.rock_light
		_: col = Game.palette.sand.darkened(0.15)
	Effects.dust(get_parent(), p + Vector3(0, 0.1, 0), col.lightened(0.1), count, 0.35 * size, 0.6 * size)


## A blow landed: the arm hangs for a beat and the view jolts with it.
func _blow(weight: float) -> void:
	viewmodel.hit_stop(0.025 + 0.02 * weight)
	kick(Vector3(0.006 * weight, randf_range(-0.003, 0.003) * weight, randf_range(-0.005, 0.005) * weight))


## Whether the player is against a curtain of vines and heading into its rock face (the climbable vines near here
## are looked up a few times a second, from the chunks around).
func _on_vines(dir: Vector3, delta: float) -> bool:
	_vine_scan -= delta
	if _vine_scan <= 0.0:
		_vine_scan = 0.25
		_vines.clear()
		var world: Node = get_node_or_null("/root/Main/World")
		if world:
			var here: Vector2i = world.world_to_chunk(global_position)
			for dz in range(-1, 2):
				for dx in range(-1, 2):
					var chunk = world.get_chunk(here + Vector2i(dx, dz))
					if not chunk:
						continue
					for r: Dictionary in _chunk_vines(chunk):
						if r.get("removed", false):
							continue
						var xf: Transform3D = r.transform
						if xf.origin.distance_to(global_position) > 16.0:
							continue
						var down := -xf.basis.y.normalized()
						_vines.append([xf.origin, down, xf.basis.y.length() * FloraLibrary.VINE_LENGTH, 1.1, xf.basis.z.normalized()])
	var chest := global_position + Vector3(0, 0.9, 0)
	for v: Array in _vines:
		var top: Vector3 = v[0]
		var down: Vector3 = v[1]
		var out: Vector3 = v[4]
		var rel := chest - top
		var along := rel.dot(down)
		if along < -0.6 or along > float(v[2]) + 0.5:
			continue
		var side: Vector3 = out.cross(down)
		if absf(rel.dot(side)) > float(v[3]) + 0.3:
			continue
		if absf(rel.dot(out)) > 1.3:
			continue
		var into := Vector2(-out.x, -out.z).normalized()
		if Vector2(dir.x, dir.z).dot(into) > 0.35:
			return true
	return false


## A chunk's vine curtains, picked out of its resources once (a chunk that's rebuilt is a new one).
var _vine_cache := {}
func _chunk_vines(chunk: Node) -> Array:
	var id := chunk.get_instance_id()
	if not _vine_cache.has(id):
		if _vine_cache.size() > 200:
			_vine_cache.clear()
		_vine_cache[id] = (chunk.resources as Array).filter(func(r: Dictionary) -> bool: return r.kind == "cliff_vine")
	return _vine_cache[id]


## Knock the camera (radians of pitch, yaw, roll); it springs back by itself.
func kick(by: Vector3) -> void:
	if Settings.camera_shake:
		_kick += by


## Something heavy landed nearby (a tree coming down, a piece finished): a shake that fades with distance.
func _on_impact(at: Vector3, strength: float) -> void:
	if not active:
		return
	var d := global_position.distance_to(at)
	var s := strength * clampf(1.0 - d / 25.0, 0.0, 1.0)
	if s > 0.01:
		_shake = minf(_shake + s * 0.6, 1.0)
		kick(Vector3(s * 0.02, 0.0, randf_range(-1.0, 1.0) * s * 0.02))


func _update_camera(delta: float, sprinting: bool, input: Vector2) -> void:
	var horizontal := Vector2(velocity.x, velocity.z).length()
	var moving := (is_on_floor() or swimming) and horizontal > 0.5 and input != Vector2.ZERO
	_bob_amount = lerpf(_bob_amount, 1.0 if moving else 0.0, 1.0 - exp(-8.0 * delta))
	if moving:
		_bob_time += delta * horizontal * (0.9 if swimming else 1.45)

	# A footstep each time the bob reaches its lowest point.
	var step := int(_bob_time / PI)
	if step != _last_step:
		_last_step = step
		if moving:
			if swimming:
				Audio.play("stroke", -6.0, randf_range(0.9, 1.1))
			else:
				var surface := _step_surface()
				Audio.footstep(surface, 1.25 if sprinting else 0.9)
				if sprinting and surface in ["sand", "snow"] and not Game.in_cave:
					_kick_dust(0.5, 3)

	_land_dip = lerpf(_land_dip, 0.0, 1.0 - exp(-7.0 * delta))
	var bob_scale := 0.6 if swimming else 1.0
	var bob := Vector3(cos(_bob_time) * 0.035, -absf(sin(_bob_time)) * 0.06, 0.0) * _bob_amount * bob_scale
	# Screen shake when hurt (decays quickly).
	_shake = maxf(_shake - delta * 2.5, 0.0)
	var shake := Vector3(randf_range(-1, 1), randf_range(-1, 1), 0) * _shake * _shake * 0.08
	if not Settings.camera_shake:
		shake = Vector3.ZERO
	camera.position = bob + Vector3(0, -_land_dip, 0) + shake
	# Blows knock the view and it springs back; strafing leans into the turn a little.
	_kick = _kick.lerp(Vector3.ZERO, 1.0 - exp(-12.0 * delta))
	var lean_to := -input.x * (0.03 if sprinting else 0.015) if Settings.camera_shake and is_on_floor() else 0.0
	_lean = lerpf(_lean, lean_to, 1.0 - exp(-6.0 * delta))
	camera.rotation = Vector3(_kick.x, _kick.y, _kick.z + _lean)

	_fov_kick = lerpf(_fov_kick, 9.0 if sprinting and horizontal > 6.0 else 0.0, 1.0 - exp(-6.0 * delta))
	camera.fov = Settings.fov + _fov_kick
	viewmodel.update_motion(delta, _bob_time, _bob_amount, sprinting and horizontal > 6.0)
	underwater = not Game.in_cave and camera.global_position.y < Game.world_gen.water_level(camera.global_position.x, camera.global_position.z) - 0.05


## What the crosshair says about a building piece. The hammer shows its health (or, on a blueprint, how far it's
## built and what it needs) and builds or repairs it; the right tool for its material knocks it down.
func _piece_look(sid: String, st: Dictionary) -> Dictionary:
	var name := ItemDB.display_name(st.kind)
	var tool_type: String = ItemDB.tool_stats(inventory.selected_item()).get("type", "")
	var look := {"name": name, "label": "Building piece", "structure": sid}
	if GameActions.is_decor(st.kind):
		look.label = {"furniture": "Furniture", "lights": "Light", "storage": "Storage"}.get(String(GameActions.DECOR[st.kind].page), "Furniture")
	var hp := GameActions.piece_health(st)
	if GameActions.is_blueprint(st):
		look.name = "%s blueprint" % name
		look.label = "Blueprint · %d%% built" % roundi(float(st.get("built", 0.0)) * 100.0)
		if tool_type == "hammer":
			look.label += " · " + cost_line(GameActions.PIECE_COSTS.get(st.kind, {})).to_lower()
			look.attack = "Build"
		elif tool_type != "plan":
			look.attack = "Take down"
	else:
		if tool_type == "hammer":
			look.label = "Health %d / %d" % [ceili(hp.x), roundi(hp.y)]
			if hp.x < hp.y - 0.01:
				look.attack = "Repair  ·  Shift: repair all nearby"
		elif tool_type == GameActions.BREAK_TOOL[GameActions.piece_mat(st.kind)]:
			look.label = "Health %d / %d" % [ceili(hp.x), roundi(hp.y)]
			look.attack = "Take down" if GameActions.is_decor(st.kind) else "Knock down"
			if GameActions.just_finished(st) and not GameActions.is_decor(st.kind):
				look.label += " · full refund for %ds" % ceili(GameActions.FULL_REFUND - (Game.play_time - float(st.finished_at)))
		if GameActions.DECOR.get(st.kind, {}).has("slots"):
			look.chest = sid
			look.interact = "Open"
		if st.kind in GameActions.DOOR_KINDS:
			look.door = sid
			look.interact = "Close" if bool(st.get("open", false)) else "Open"
		if st.kind == "bed":
			look.bed = sid
			var night := Game.is_night() or Game.time_of_day > Game.SUNSET - 0.04
			look.interact = "Sleep" if night else ("Make this your bed" if bed != sid else "")
			if bed == sid:
				look.name = "Your bed"
	return look


## What a piece takes to build, and what of it you're short: "Builds with 4 Plank, 2 Rope · short 2 Plank".
## (The blueprint itself is free; the hammer takes these as it builds.)
func cost_line(items: Dictionary) -> String:
	if items.is_empty():
		return ""
	var short: Array[String] = []
	for item: String in items:
		var have := inventory.count(item)
		if have < int(items[item]):
			short.append("%d %s" % [int(items[item]) - have, ItemDB.display_name(item)])
	var line := "Builds with %s" % _cost_text(items)
	return line + ("  ·  short %s" % ", ".join(short) if not short.is_empty() else "  ·  you have it all")


static func _cost_text(items: Dictionary) -> String:
	var parts: Array[String] = []
	for item: String in items:
		parts.append("%d %s" % [int(items[item]), ItemDB.display_name(item)])
	return ", ".join(parts)


func _update_looking_at() -> void:
	looking_at = {}
	if not ray.is_colliding():
		return
	var hit_obj: Object = ray.get_collider()
	if not is_instance_valid(hit_obj):
		return   # removed this frame (just gathered or knocked down)
	var body := hit_obj as CollisionObject3D
	if not body or ray.get_collision_point().distance_to(camera.global_position) > REACH + 0.6:
		return
	if body.has_meta("loot_key"):
		var key := String(body.get_meta("loot_key"))
		var opened: bool = Game.looted.has(key)
		var title: String = {"cave": "Supply chest", "ruin": "Old chest", "vault": "Stone coffer"}.get(key.get_slice("_", 0), "Chest")
		if body.has_meta("loot_title"):
			title = String(body.get_meta("loot_title"))   # (an explorer's pack)
		looking_at = {"name": title, "label": "Empty" if opened else ("Pack" if body.has_meta("loot_title") else "Chest"), "loot_key": key, "interact": "" if opened else "Open"}
		return
	if body.has_meta("pickup"):
		var pid: String = body.get_meta("pickup")
		if Game.pickups.has(pid):
			var p: Dictionary = Game.pickups[pid]
			looking_at = {"name": "%s%s" % [ItemDB.display_name(p.item), (" x%d" % p.count) if int(p.count) > 1 else ""],
				"label": "Dropped item", "pickup": pid, "interact": "Pick up"}
		return
	if body.has_meta("structure"):
		var sid: String = body.get_meta("structure")
		if Game.structures.has(sid):
			var st: Dictionary = Game.structures[sid]
			if GameActions.is_building(st.kind):
				looking_at = _piece_look(sid, st)
			elif st.kind in Recipes.STATION_NAMES and st.kind != "":
				looking_at = {"name": ItemDB.display_name(st.kind), "label": "Crafting station", "structure": sid,
					"station": st.kind, "interact": "Craft", "attack": "Pack up"}
			else:
				looking_at = {"name": ItemDB.display_name(st.kind), "label": "Structure", "structure": sid, "attack": "Pack up"}
		return
	if body.has_meta("animal"):
		var animal: Node = body.get_meta("animal")
		looking_at = {
			"name": animal.species.name,
			"label": "Carcass" if animal.dead else animal.species.label,
			"animal": animal,
			"interact": "Butcher" if animal.dead else "",
			"attack": "" if animal.dead else "Attack",
		}
		return
	if body.get_parent() is TerrainChunk:
		var chunk := body.get_parent() as TerrainChunk
		var res: Dictionary = chunk.resource_from_hit(body, ray.get_collider_shape())
		if not res.is_empty():
			var label: String = FloraLibrary.KINDS[res.kind].label
			# Ore and crystal tell you up front which pickaxe they need (red when what you hold won't do).
			var need := int(FloraLibrary.KINDS[res.kind].get("min_tier", -1))
			if need >= 0:
				var held := ItemDB.tool_stats(inventory.selected_item())
				var can: bool = held.get("type", "") == "pickaxe" and int(held.get("tier", 0)) >= need
				label += " · needs a %s pickaxe%s" % [ItemDB.tier_info(need).name, "" if can else " ✗"]
			looking_at = {
				"name": Game.flora.resource_name(res),
				"label": label,
				"resource": res,
				"chunk": chunk,
				"interact": _interact_verb(res),
				"attack": _attack_verb(res),
			}


func _interact_verb(r: Dictionary) -> String:
	if r.kind == "cache":
		return "Open"
	var key := ItemDB.harvest_key(r.kind)
	if key == "":
		return ""
	if key in ItemDB.PICKUP_KEYS:
		return {"sapling": "Uproot", "cattail": "Pull up", "wild_garlic": "Pick", "aloe": "Cut a leaf"}.get(key, "Pick up")
	if Game.is_harvested(r.id):
		return "(nothing left yet)"
	match key:
		"berry", "bramble", "juniper", "lingonberry": return "Pick berries"
		"heather", "sagebrush", "spore_bush": return "Gather"
		"fruit_tree": return "Shake for fruit"
		"tree", "conifer": return "Gather sticks"
		"cactus": return "Cut flesh"
		"agave", "bush", "reeds": return "Pull fiber"
	return "Gather"


func _attack_verb(r: Dictionary) -> String:
	if r.kind == "cache":
		return ""
	match ItemDB.target_type(r.kind):
		"tree": return "Chop"
		"rock": return "Mine"
	return "Break"


func respawn() -> void:
	sleeping = false
	var at := spawn_point + Vector3.UP * 1.5
	var st: Dictionary = Game.structures.get(bed, {})
	if not st.is_empty() and st.kind == "bed" and not GameActions.is_blueprint(st):
		# Up from your own bed: beside it, on the floor it stands on.
		var bp := Vector3(st.pos[0], st.pos[1], st.pos[2])
		var side := Basis(Vector3.UP, float(st.get("yaw", 0.0))) * Vector3(0.95, 0, 0)
		at = bp + side + Vector3.UP * 0.3
	elif bed != "":
		bed = ""   # it's gone
		hint.emit("Your bed is gone: you woke where you first landed")
	global_position = at
	velocity = Vector3.ZERO
	stats.reset()


## Into bed: this is your bed now, and at night you sleep (when everyone playing is in bed, the night passes).
func _use_bed(sid: String) -> void:
	if bed != sid:
		bed = sid
		hint.emit("This is your bed now: you'll wake here if you fall")
	if not (Game.is_night() or Game.time_of_day > Game.SUNSET - 0.04):
		return
	Net.request("sleep", {"structure": sid}, func(res: Dictionary) -> void:
		if not res.get("ok", false):
			hint.emit(String(res.get("reason", "")))
			Audio.error_buzz()
			return
		if Game.is_night() or Game.time_of_day > Game.SUNSET - 0.04:   # (not already morning: that was everyone)
			sleeping = true
			velocity = Vector3.ZERO
			var waiting := int(res.get("waiting", 0))
			if waiting > 0:
				hint.emit("Sleeping... waiting for %d more to turn in (move to get up)" % waiting))


func _on_morning() -> void:
	sleeping = false
	# A night's sleep: warm, rested and mended a little, and hungry for breakfast.
	stats.warmth = stats.max_warmth
	stats.stamina = stats.max_stamina
	stats.health = minf(stats.max_health, stats.health + stats.max_health * 0.3)
	stats.hunger = maxf(stats.hunger - stats.max_hunger * 0.12, stats.max_hunger * 0.1)
	hint.emit("You wake at dawn, rested")
	if not progress.is_empty():
		if not progress.has("flags"):
			progress.flags = {}
		progress.flags.slept = 1
	woke.emit()


# --- Actions --------------------------------------------------------------------------

func _update_actions(delta: float) -> void:
	_swing_cooldown = maxf(_swing_cooldown - delta, 0.0)
	_interact_cooldown = maxf(_interact_cooldown - delta, 0.0)
	var focused := Input.mouse_mode == Input.MOUSE_MODE_CAPTURED or DisplayServer.get_name() == "headless"
	if not focused or viewmodel.is_busy() or crafting:
		return
	if Input.is_action_pressed("interact") and not wheel_open and _interact_cooldown <= 0.0 and looking_at.get("interact", "") != "":
		_interact_cooldown = 0.35
		viewmodel.reach()
		return
	if not Input.is_action_pressed("attack") or _swing_cooldown > 0.0:
		return
	var item := inventory.selected_item()
	if item != "" and ItemDB.tool_stats(item).get("type", "") == "plan":
		_swing_cooldown = 0.3
		if wheel_open:
			return
		if placement.get("ok", false):
			var at: Vector3 = placement.pos
			Net.request("place_blueprint", {"kind": placement.kind, "pos": at, "yaw": placement.yaw}, func(res: Dictionary) -> void:
				if res.get("ok", false):
					Audio.play_3d(Audio.sfx.click, at, -4.0, 1.1)
					viewmodel.place()
				elif res.get("reason", "") != "":
					hint.emit(res.reason))
		elif placement.get("reason", "") != "":
			hint.emit(placement.reason)
			Audio.error_buzz()
		return
	if item != "" and ItemDB.info(item).kind == "placeable" and looking_at.is_empty():
		_swing_cooldown = 0.4
		if placement.get("ok", false):
			var at: Vector3 = placement.pos
			Net.request("place", {"slot": inventory.selected, "pos": at, "yaw": placement.yaw}, func(res: Dictionary) -> void:
				if res.get("ok", false):
					Audio.play_3d("place_stone" if _is_stony(item) else "place_wood", at, -2.0)
					viewmodel.place()
					Effects.dust(get_parent(), at + Vector3.UP * 0.15, Game.palette.sand.darkened(0.1), 6, 0.45, 0.6)
				elif res.get("reason", "") != "":
					hint.emit(res.reason))
		elif placement.get("reason", "") != "":
			hint.emit(placement.reason)
			Audio.error_buzz()
		return
	if item != "" and ItemDB.info(item).kind == "food":
		_swing_cooldown = 0.6
		viewmodel.eat(func() -> void:
			Net.request("consume", {"slot": inventory.selected}, func(taken: Dictionary) -> void:
				if not taken.get("ok", false):
					return
				var res := GameActions.apply_food(stats, String(taken.id))
				Audio.play(Audio.eat_sound(String(taken.id)), -4.0)
				if res.first_time:
					var e: Dictionary = ItemDB.EFFECTS[res.effect]
					hint.emit("%s: %s" % [e.name, e.desc])
				elif ItemDB.info(res.id).get("health", 0.0) < 0.0:
					hint.emit("That didn't sit well...")))
		return
	if item != "" and ItemDB.info(item).kind != "tool":
		return   # holding a material: nothing to swing
	var tool := ItemDB.tool_stats(item)
	_swing_cooldown = tool.cooldown
	viewmodel.swing(tool.cooldown, String(tool.type))
	Net.note_swing()
	Audio.play("swoosh", -10.0)


## The viewmodel's swing reached the target.
func _on_strike() -> void:
	if not ray.is_colliding() or ray.get_collision_point().distance_to(camera.global_position) > REACH:
		return
	var point := ray.get_collision_point()
	var look := looking_at
	if look.has("animal") and not is_instance_valid(look.animal):
		return   # the animal was removed (e.g. despawned) mid-swing
	if look.has("animal"):
		var animal: Node = look.animal
		if animal.dead:
			hint.emit("Press %s to butcher" % Settings.code_label(Settings.binding_of("interact")))
			return
		hit_landed.emit()
		_blow(0.9)
		# Fighting something that fights back is combat; chasing down prey is a hunt.
		if animal.state in [animal.State.ATTACK, animal.State.WARN] or animal.species.role == "defensive":
			Music.combat_ping(0.8)
		else:
			Music.hunt_ping(0.8)
		Net.request("hit_animal", {"animal": animal.net_id, "slot": inventory.selected, "from": global_position})
		Audio.play_3d("thud", point, 0.0, randf_range(0.9, 1.1) / clampf(float(animal.species.size), 0.6, 1.6))
		Effects.blood(get_parent(), point, point - global_position + Vector3.UP * 0.3, 1.0)
		return
	if look.has("structure"):
		hit_landed.emit()
		_blow(0.6)
		var hammer: bool = ItemDB.tool_stats(inventory.selected_item()).get("type", "") == "hammer"
		var pmat := GameActions.piece_mat(String(Game.structures.get(look.structure, {}).get("kind", "")))
		Audio.play_3d("hammer" if hammer else ("chop" if pmat in ["wood", ""] else "clink"), point, -2.0, 1.0 if hammer else 0.85)
		if hammer and Input.is_key_pressed(KEY_SHIFT):
			# Shift + hammer: a share of repair on everything damaged around you.
			Net.request("repair_all", {"pos": global_position}, func(res: Dictionary) -> void:
				if res.get("ok", false):
					hint.emit("Repaired %d piece%s" % [int(res.repaired), "" if int(res.repaired) == 1 else "s"])
				elif String(res.get("reason", "")) != "":
					hint.emit(res.reason))
			return
		var smat := GameActions.piece_mat(String(Game.structures.get(look.structure, {}).get("kind", "")))
		var scol: Color = Effects.MAT_DUST.get(smat, Game.palette.bark.lightened(0.2))
		if smat == "wood":
			Effects.splinters(get_parent(), point, scol.lightened(0.1), scol.darkened(0.2), 6, 1.0, global_position - point)
		else:
			Effects.shards(get_parent(), point, scol, 7, global_position - point)
		Net.request("hit_structure", {"structure": look.structure, "slot": inventory.selected}, func(res: Dictionary) -> void:
			if res.get("packed", false):
				hint.emit("Packed up the %s" % ItemDB.display_name(res.kind))
			elif res.get("finished", false):
				hint.emit("Finished building")
			elif res.get("destroyed", false):
				hint.emit("Knocked down the %s" % ItemDB.display_name(res.kind))
			elif res.get("removed", false):
				hint.emit("Took down the blueprint")
			elif not res.get("ok", false) and res.get("reason", "") != "":
				hint.emit(res.reason))
		return
	if look.has("resource"):
		_hit_resource(look.chunk, look.resource, point)


func _hit_resource(_chunk: TerrainChunk, r: Dictionary, point: Vector3) -> void:
	var args := {"id": r.id, "kind": r.kind, "key": r.key, "slot": inventory.selected, "pos": point, "from": global_position}
	# A guest's swing waits a round trip for the host's answer; when it's plain the blow lands (the right tool, tough
	# enough), its chips and sound go off now, as they would playing alone. (Anything doubtful waits for the answer.)
	var early := Net.is_client() and _hit_will_land(r)
	if early:
		_hit_feedback(ItemDB.target_type(r.kind), r, point)
	Net.request("hit_resource", args, func(res: Dictionary) -> void: _on_hit_resource(res, r, point, early))


## Whether a swing at r with what's in hand does something (the same tests the host makes: see hit_resource_r).
func _hit_will_land(r: Dictionary) -> bool:
	if r.get("removed", false) or r.kind == "cache":
		return false
	var tool := ItemDB.tool_stats(inventory.selected_item())
	if float(tool.get(ItemDB.target_type(r.kind), 0.0)) <= 0.0:
		return false
	var need: int = FloraLibrary.KINDS[r.kind].get("min_tier", -1)
	return need < 0 or (tool.get("type", "") == "pickaxe" and int(tool.get("tier", 0)) >= need)


## The result of a swing at a tree / rock / plant: sounds, chips and hints. (How the thing
## itself changes, wobbling or falling, is applied by World for everyone who can see it.)
func _on_hit_resource(res: Dictionary, r: Dictionary, point: Vector3, shown := false) -> void:
	if not res.has("target"):
		return
	var target: String = res.target
	if res.blocked:
		Audio.play_3d("clink", point, -6.0, 0.7)
		if res.get("use_interact", false):
			hint.emit("Press %s to open" % Settings.code_label(Settings.binding_of("interact")))
		elif res.need_tier >= 0:
			hint.emit("Needs a %s pickaxe or better" % ItemDB.tier_info(res.need_tier).name)
		else:
			hint.emit("Too hard to break by hand. Use a rock or a pickaxe.")
		return
	if not res.get("ok", false):
		return
	_drop_overflow(res.items, point)
	if not shown:
		_hit_feedback(target, r, point)


## What a landed blow on a tree / rock / plant looks and sounds like where you hit it.
func _hit_feedback(target: String, r: Dictionary, point: Vector3) -> void:
	var pal: WorldPalette = Game.palette
	hit_landed.emit()
	_blow(1.0 if target in ["tree", "rock"] else 0.4)
	match target:
		"tree":
			Audio.play_3d("chop", point)
			var bark := Effects.bark_color(r.kind)
			Effects.splinters(get_parent(), point, bark.lightened(0.45), bark, 10, 1.0, global_position - point)
			if Effects.has_leaves(r.kind) and FloraLibrary.category_of(r.kind) == "tree":
				var top := Vector3(point.x, (r.transform as Transform3D).origin.y + 3.5, point.z)
				if randf() < 0.5:   # now and then a leaf or two comes down, not a shower every blow
					Effects.leaves(get_parent(), top, Effects.leaf_color(r.kind), 2, 1.0)
		"rock":
			Audio.play_3d("ore" if r.kind.begins_with("ore") or r.kind.begins_with("gem") or r.kind.contains("crystal") else "clink", point, -2.0)
			var col := pal.rock.lightened(0.1)
			if r.kind.begins_with("ore") or r.kind.begins_with("gem"):
				col = ItemDB.tier_info(int(r.kind.right(1))).color
			Effects.shards(get_parent(), point, col, 13, global_position - point)
			if r.kind.begins_with("ore") or r.kind.begins_with("gem"):
				Effects.sparks(get_parent(), point, col.lightened(0.3), 5, 3.0)
		_:
			Audio.play_3d("rustle", point)
			Effects.leaves(get_parent(), point, Effects.leaf_color(r.kind), 7, 0.3)
			Effects.chips(get_parent(), point, Effects.leaf_color(r.kind), 6, 0.06, 2.4, global_position - point)


## Interact: the viewmodel's hand reached out.
func _on_grab() -> void:
	var look := looking_at
	if look.has("loot_key"):
		open_cache.emit(String(look.loot_key))
		return
	if look.has("door"):
		Net.request("toggle_door", {"structure": look.door})
		return
	if look.has("bed"):
		_use_bed(String(look.bed))
		return
	if look.has("chest"):
		open_chest.emit(String(look.chest))
		return
	if look.has("station"):
		open_crafting.emit(String(look.station))
		return
	if look.has("pickup"):
		var ppos: Array = Game.pickups.get(look.pickup, {}).get("pos", [])
		Net.request("pick_up", {"pickup": look.pickup}, func(res: Dictionary) -> void:
			if int(res.get("got", 0)) > 0:
				Audio.play(Audio.sfx.pickup, -6.0)
				if ppos.size() == 3:
					Effects.twinkle(get_parent(), Vector3(ppos[0], ppos[1], ppos[2]) + Vector3(0, 0.25, 0), Color(1.0, 0.92, 0.6), 5, 0.7)
			else:
				Audio.error_buzz()
				hint.emit("Your satchel is full"))
		return
	if look.has("animal"):
		if not is_instance_valid(look.animal):
			return
		var animal: Node = look.animal
		Net.request("carcass", {"animal": animal.net_id, "slot": inventory.selected}, func(res: Dictionary) -> void:
			if res.get("ok", false) and is_instance_valid(animal):
				Audio.play_3d("thud", animal.global_position, -6.0)
				_drop_overflow(res.items, animal.global_position))
		return
	if look.has("resource"):
		var r: Dictionary = look.resource
		var at: Vector3 = r.transform.origin + Vector3.UP * 0.5
		var args := {"id": r.id, "kind": r.kind, "key": r.key, "pos": at, "from": global_position}
		Net.request("harvest_resource", args, func(res: Dictionary) -> void:
			if res.get("empty", false):
				hint.emit("Nothing to gather here right now")
			elif res.get("ok", false):
				_drop_overflow(res.items, at)
				Audio.play_3d("rustle", at, -4.0, 1.2))


## Whatever didn't fit in the satchel was dropped on the ground (by whoever ran the action).
func _drop_overflow(items: Dictionary, _at: Vector3) -> void:
	for k: String in items:
		if k.begins_with("_overflow_"):
			hint.emit("Satchel full - some items fell on the ground")
			return


## Q drops one of the held item (Ctrl+Q drops the whole stack).
func drop_selected(whole_stack := false) -> void:
	drop_slot(inventory.selected, whole_stack)


func drop_slot(slot: int, whole_stack := true) -> void:
	var s: Dictionary = inventory.slots[slot]
	if s.is_empty():
		return
	var fwd := -camera.global_transform.basis.z
	var pos := camera.global_position + fwd * 1.2
	var ground: float = Game.world_gen.get_height(pos.x, pos.z)
	pos.y = maxf(ground, Game.world_gen.water_level(pos.x, pos.z)) + 0.15
	Net.request("drop", {"slot": slot, "amount": int(s.count) if whole_stack else 1, "pos": pos})
	Audio.slot()


## What's underfoot, for footsteps: boards or stone of a building, else the ground's own surface.
func _step_surface() -> String:
	for i in get_slide_collision_count():
		var c := get_slide_collision(i)
		if c.get_normal().y < 0.6:
			continue
		var body := c.get_collider() as Node
		if body and body.has_meta("structure"):
			var st: Dictionary = Game.structures.get(String(body.get_meta("structure")), {})
			if not st.is_empty():
				return "rock" if GameActions.piece_mat(st.kind) in ["stone", "brick"] else "wood"
	if Game.in_cave:
		for lk: Array in Game.world_gen.caves.get("lakes", []):   # wading in an underground lake
			var at: Vector3 = lk[0]
			if global_position.y < at.y + 0.05 and Vector2(global_position.x - at.x, global_position.z - at.z).length() < float(lk[1]):
				return "water"
		return "rock"
	if Game.world_gen.water_level(global_position.x, global_position.z) > global_position.y + 0.1:
		return "water"   # wading
	return Game.world_gen.get_surface(global_position.x, global_position.z)


## Is this item (a placeable) made of stone? (Sets down with a stony thud rather than a wooden knock.)
func _is_stony(item: String) -> bool:
	return item.contains("stone") or item.contains("forge") or item.contains("furnace") or item.contains("brick") or item.contains("anvil")


# --- Placing stations -----------------------------------------------------------------

## What the held item places: a station's kind, the building wheel's piece for the Building Plan, or "".
func held_build_kind() -> String:
	var item := inventory.selected_item()
	if item == "":
		return ""
	var info := ItemDB.info(item)
	if info.get("kind", "") == "placeable":
		return String(info.station)
	if ItemDB.tool_stats(item).get("type", "") == "plan":
		var page := int(build_choice.get("page", 0))
		if page > 0:
			return String(build_choice.get("decor%d" % page, BuildWheel.page_items(page)[0]))
		return GameActions.piece_kind(String(build_choice.shape), String(build_choice.mat))
	return ""


func _update_placement() -> void:
	var kind_now := held_build_kind()
	if kind_now == "" or not active or wheel_open:
		placement = {}
		if _ghost:
			_ghost.visible = false
		return
	var from := camera.global_position
	var dir := -camera.global_transform.basis.z
	var pos := Vector3.INF
	# Building pieces snap to whatever the crosshair is on: the ground, a foundation's top, a wall face.
	var aimed: Object = ray.get_collider() if ray.is_colliding() else null   # (can be gone already: a plant just gathered)
	if GameActions.is_building(kind_now) and is_instance_valid(aimed) and ray.get_collision_point().distance_to(from) <= REACH + 2.0:
		var hit := ray.get_collision_point()
		var an := aimed as Node
		if an.name != "TerrainBody" and not an.has_meta("structure") and an.get_parent() is TerrainChunk:
			hit = Vector3.INF   # plants and rocks don't count: aim at the ground behind them instead
		if hit != Vector3.INF:
			pos = hit
	if pos == Vector3.INF and (kind_now in GameActions.FLOOR_KINDS or kind_now in GameActions.COVER_KINDS) and dir.y < -0.05 \
			and global_position.y > Game.world_gen.get_height(global_position.x, global_position.z) + 1.5:
		# Up on a floor and looking out into the air: aim at the height you're standing at, so a floor (a balcony) or
		# roof can be laid out beside you.
		var t := (global_position.y - from.y) / dir.y
		if t > 0.0 and t < 8.0:
			pos = from + dir * t
	if pos == Vector3.INF:
		# March along the view ray until it meets the ground (max ~6 m); else 3 m ahead.
		var d := 0.5
		while d < 6.0:
			var p := from + dir * d
			if p.y <= Game.world_gen.get_height(p.x, p.z):
				pos = p
				break
			d += 0.2
	if pos == Vector3.INF:
		var flat := Vector3(dir.x, 0, dir.z).normalized()
		pos = global_position + flat * 3.0
	var mount_spot := {}
	if GameActions.is_mounted(kind_now):
		# A wall light or hanging lantern: the set spot nearest the crosshair on the wall face (or ceiling) aimed at.
		if is_instance_valid(aimed) and (aimed as Node).has_meta("structure") and ray.get_collision_point().distance_to(from) <= REACH + 2.0:
			var ast: Dictionary = Game.structures.get(String((aimed as Node).get_meta("structure")), {})
			if not ast.is_empty():
				mount_spot = GameActions.nearest_mount(kind_now, ast, ray.get_collision_point(), ray.get_collision_normal())
		if not mount_spot.is_empty():
			pos = mount_spot.pos
	elif not GameActions.is_building(kind_now) or GameActions.is_decor(kind_now):
		# A station (or furniture, a light...) stands on the ground, or on the top of a floor when that's what you're
		# aiming at.
		pos.y = Game.world_gen.get_height(pos.x, pos.z)
		if is_instance_valid(aimed) and (aimed as Node).has_meta("structure") and ray.get_collision_normal().y > 0.7 \
				and ray.get_collision_point().distance_to(from) <= REACH + 2.0:
			var top := ray.get_collision_point()
			var under := GameActions.floor_under(top)
			if not under.is_empty():
				pos = top
				pos.y = float(under.pos[1]) + GameActions.FLOOR_TOP   # exactly on its top, not in it
	_place_turns = int(_turns_by_kind.get(kind_now, 0))   # each kind of piece remembers which way you last turned it
	if Input.is_action_just_pressed("rotate_piece"):
		_place_turns = (_place_turns + 1) % 4
		_turns_by_kind[kind_now] = _place_turns
	var yaw := rotation.y + PI + _place_turns * PI * 0.5
	var kind := kind_now
	if GameActions.is_building(kind) and not GameActions.is_decor(kind):
		# Building pieces snap to the grid (and walls to a foundation edge).
		var prefer := float(placement.get("yaw", -1.0)) if placement.get("kind", "") == kind else -1.0
		var snap := GameActions.snap_piece(kind, pos, prefer, rotation.y)
		pos = snap.pos
		yaw = snap.yaw
		if kind in GameActions.EDGE_KINDS:
			yaw += PI * (_place_turns % 2)   # a wall stays on its edge, so Rotate flips which face looks out
		else:
			yaw += _place_turns * PI * 0.5
		_snapped_level = int(snap.get("level", 0))
	if not mount_spot.is_empty():
		yaw = float(mount_spot.yaw)   # facing out from the wall it hangs on
	yaw = fposmod(yaw, TAU)
	var flat_dist := Vector2(pos.x - global_position.x, pos.z - global_position.z).length()
	var reason := GameActions.placement_problem(pos, kind, yaw)
	if reason == "" and flat_dist < 1.2 and not GameActions.is_mounted(kind):
		reason = "Too close to you"
	if reason == "" and GameActions.is_building(kind) and not GameActions.is_decor(kind) and _overlaps_player(pos, kind, yaw):
		reason = "You're standing there"
	var level := int(_snapped_level)
	var label := ItemDB.display_name(kind)
	if GameActions.is_building(kind):
		label += " blueprint"
		if level > 0:
			label += " (level %d)" % (level + 1)
	placement = {"ok": reason == "", "reason": reason, "pos": pos, "yaw": yaw, "name": label, "kind": kind}
	if GameActions.is_building(kind):
		placement.cost = cost_line(GameActions.PIECE_COSTS.get(kind, {}))
	if not _ghost:
		_ghost = MeshInstance3D.new()
		_ghost.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_ghost_ok_mat = _ghost_material(Color(0.55, 1.0, 0.6, 0.45))
		_ghost_bad_mat = _ghost_material(Color(1.0, 0.4, 0.35, 0.45))
		get_parent().add_child(_ghost)
	var fresh := _ghost_kind != kind or not _ghost.visible
	if _ghost_kind != kind:
		_ghost_kind = kind
		_ghost.mesh = StructureModels.shared_model(kind, _ghost_ok_mat).body   # (its colour comes from material_override)
	_ghost.visible = true
	# Green: fine. Amber: only where you're standing is in the way (step back). Red: it can't go there.
	if not _ghost_wait_mat:
		_ghost_wait_mat = _ghost_material(Color(1.0, 0.78, 0.3, 0.45))
	var you := reason in ["Too close to you", "You're standing there"]
	_ghost.material_override = _ghost_ok_mat if placement.ok else (_ghost_wait_mat if you else _ghost_bad_mat)
	# It glides to each new spot and turns smoothly (a quick ease, a few hundredths of a second), rather than jumping
	# from grid cell to grid cell; a new piece, or a big jump, puts it straight there.
	if fresh or _ghost.global_position.distance_to(pos) > 4.0:
		_ghost.global_position = pos
		_ghost.rotation = Vector3(0, yaw, 0)
	else:
		var k := 1.0 - exp(-28.0 * get_process_delta_time())
		_ghost.global_position = _ghost.global_position.lerp(pos, k)
		_ghost.rotation = Vector3(0, lerp_angle(_ghost.rotation.y, yaw, k), 0)


## Would a piece at pos overlap the player's body (feet to head, about 0.4 m around)?
func _overlaps_player(pos: Vector3, kind: String, yaw: float) -> bool:
	var half := Vector2(GameActions.CELL * 0.5, GameActions.CELL * 0.5)
	if kind in GameActions.EDGE_KINDS:
		half = Vector2(GameActions.CELL * 0.5, 0.15) if absf(sin(yaw)) < 0.5 else Vector2(0.15, GameActions.CELL * 0.5)
	elif kind in GameActions.COVER_KINDS:
		half = Vector2(GameActions.CELL * 0.5, GameActions.CELL * 0.5)
	var lo := pos.y - 0.2
	var hi := pos.y + 3.2
	var feet := global_position.y
	var top := feet + 1.85
	if top < lo or feet > hi:
		return false
	return absf(global_position.x - pos.x) < half.x + 0.4 and absf(global_position.z - pos.z) < half.y + 0.4


func _ghost_material(col: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.no_depth_test = false
	return m


# --- Cold & warmth ----------------------------------------------------------------------

const FIRE_WARMTH_RANGE := 7.0

## How cold it is here right now, and how much nearby fire (or a held torch) warms you.
func _update_exposure() -> void:
	fire_distance = INF
	# Back where you fell: its mark has done its job.
	if death_pos.size() == 3 and global_position.distance_to(Vector3(death_pos[0], death_pos[1], death_pos[2])) < 3.0:
		death_pos = []
	var p := global_position
	var gen: WorldGen = Game.world_gen
	var night := 1.0 - Game.daylight()
	shelter = 0.0
	if Game.in_cave:
		# Underground there is no sun; the cold and dark are worst without a light in hand.
		_cold = 0.5 if inventory.selected_item() == "torch" else 1.3
		_heat = 0.0
		if inventory.selected_item() == "torch":
			_heat += 0.45
		return
	var h := gen.get_height(p.x, p.z)
	var w := gen.biome_weights_at(p.x, p.z, h)
	var cold_biome := 0.0
	for b: int in WorldGen.COLD_BIOMES:
		cold_biome += w.get(b, 0.0)
	cold_biome = maxf(cold_biome, smoothstep(45.0, 75.0, h))   # thin, cold air up high
	_cold = night * 0.8 + cold_biome * (0.7 + night * 1.0)
	# Out of the wind under a roof, and more so with walls round you: a closed house keeps nearly all the chill out.
	shelter = GameActions.shelter_at(p)
	_cold *= 1.0 - 0.85 * shelter
	if stats.effects.has("warm"):
		_cold *= 0.4   # juniper berries: warm from the inside
	if shelter >= 0.95 and not progress.is_empty() and not (progress.get("flags", {}) as Dictionary).has("home"):
		# The first time you stand in a room of your own, closed all round: what it's good for.
		if not progress.has("flags"):
			progress.flags = {}
		progress.flags.home = 1
		hint.emit("A shelter of your own: the cold stays out, animals can't get in, and a bed here sleeps the night away")
		Audio.play(Audio.sfx.chime, -6.0, 0.9)
	if swimming:
		_cold += 1.2
	_heat = 0.0
	if inventory.selected_item() == "torch":
		_heat += 0.45
	for id: String in Game.structures:
		var st: Dictionary = Game.structures[id]
		var warm := float(GameActions.DECOR.get(st.kind, {}).get("warm", 0.0))
		if warm > 0.0 and not GameActions.is_blueprint(st):
			# A wall torch or candles: a little warmth close by (kept in by the room, like a fire's).
			var wd := p.distance_to(Vector3(st.pos[0], st.pos[1], st.pos[2]))
			if wd < 3.5:
				_heat += warm * (1.0 - wd / 3.5) * (1.0 + maxf(shelter - 0.5, 0.0))
			continue
		if not st.kind in ["campfire", "forge"]:
			continue
		var sp: Array = st.pos
		var d := p.distance_to(Vector3(sp[0], sp[1], sp[2]))
		fire_distance = minf(fire_distance, d)
		if d < FIRE_WARMTH_RANGE:
			# A fire's warmth stays in a room: a hearth indoors warms you half again as fast.
			_heat += (8.0 if st.kind == "campfire" else 5.0) * (1.0 - d / FIRE_WARMTH_RANGE * 0.6) * (1.0 + 0.5 * maxf(shelter - 0.5, 0.0) * 2.0)
	if _heat > 1.0:
		_cold = 0.0   # standing by a fire: no chill at all
