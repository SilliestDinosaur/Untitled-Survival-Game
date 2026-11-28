extends Node3D
## Game flow: title screen (with a flyover of the island) -> new / load world -> loading ->
## playing <-> paused. Handles saving: autosave, save on pause / quit / window close.

enum State { TITLE, LOADING, PLAYING, PAUSED }

const AUTOSAVE_SECONDS := 120.0

@onready var world: Node3D = $World
@onready var player: CharacterBody3D = $Player
@onready var menu_camera: Camera3D = $MenuCamera

var state := State.TITLE
var _ui: CanvasLayer
var _hud: HUD
var _title: Menus.TitleScreen
var _new_world: Menus.NewWorldPanel
var _load: Menus.LoadPanel
var _pause: Menus.PauseMenu
var _settings: Menus.SettingsPanel
var _loading: Menus.LoadingScreen
var _inventory: InventoryUI.InventoryPanel
var _debug_items: Menus.DebugItems
var _multiplayer: Menus.MultiplayerPanel
var _profile: Menus.ProfilePanel
var _profile_from_friends := false   ## the profile was opened from Play with Friends (Back goes back there)
var _wildlife: Node3D
var _spawn := Vector3.ZERO
var _load_pos := Vector3.ZERO       ## where the player will appear once loading finishes
var _pending_player := {}           ## saved player data to apply after loading
var _models_ready := false   ## every item's model is built (during loading; see ItemModels.prewarm_some)
var _orbit := 0.0
var _ambience_timer := 0.0
var _cave_sound_cd := 3.0
var _river_level := 0.0
var _jungle_level := 0.0
var _ocean_level := 0.0
var _autosave := AUTOSAVE_SECONDS
var _warmup: Node3D   ## (see shader_warmup.gd)
var _cave_features: CaveFeatures
var _landmarks: LandmarkModels
var _ruins: RuinModels
var _cave_check := 0.0            ## counts down to the next look at whether the player is underground
var _map: WorldMap
const Progress := preload("res://scripts/gameplay/progress.gd")
var _journal: Control    ## the journal page (see journal_ui.gd)
var _progress_t := 0.0
var _reveal_timer := 0.0          ## counts down to the next uncovering of the map around the player


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	world.process_mode = Node.PROCESS_MODE_PAUSABLE
	player.process_mode = Node.PROCESS_MODE_PAUSABLE
	get_tree().set_auto_accept_quit(false)   # so closing the window saves first

	_ui = CanvasLayer.new()
	add_child(_ui)
	var root := Control.new()
	root.theme = UITheme.build()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ui.add_child(root)

	_hud = HUD.new()
	root.add_child(_hud)
	_hud.setup(player, world)
	_inventory = InventoryUI.InventoryPanel.new()
	root.add_child(_inventory)
	_inventory.setup(player.inventory, player)
	_map = WorldMap.new()
	root.add_child(_map)
	_map.player = player
	_journal = preload("res://scripts/ui/journal_ui.gd").new()
	root.add_child(_journal)
	_journal.player = player
	_debug_items = Menus.DebugItems.new()
	root.add_child(_debug_items)
	_debug_items.setup(player.inventory)
	_title = Menus.TitleScreen.new()
	root.add_child(_title)
	_new_world = Menus.NewWorldPanel.new()
	root.add_child(_new_world)
	_load = Menus.LoadPanel.new()
	root.add_child(_load)
	_pause = Menus.PauseMenu.new()
	root.add_child(_pause)
	_settings = Menus.SettingsPanel.new()
	root.add_child(_settings)
	_loading = Menus.LoadingScreen.new()
	root.add_child(_loading)
	_multiplayer = Menus.MultiplayerPanel.new()
	root.add_child(_multiplayer)
	_multiplayer.hide()
	_multiplayer.back_pressed.connect(_back_to_title_menu)
	_title.multiplayer_pressed.connect(func() -> void:
		_title.hide()
		_multiplayer.open())
	_profile = Menus.ProfilePanel.new()
	root.add_child(_profile)
	_profile.hide()
	_title.profile_pressed.connect(func() -> void:
		_title.hide()
		_profile_from_friends = false
		_profile.open())
	_multiplayer.profile_pressed.connect(func() -> void:
		_multiplayer.hide()
		_profile_from_friends = true
		_profile.open())
	_profile.back_pressed.connect(func() -> void:
		_profile.hide()
		if _profile_from_friends:
			_multiplayer.open()
		else:
			_back_to_title_menu())

	_title.continue_pressed.connect(func() -> void:
		var saves := SaveManager.list_saves()
		if not saves.is_empty():
			load_world(saves[0].id))
	_title.new_world_pressed.connect(func() -> void:
		_title.hide()
		_new_world.open())
	_title.load_world_pressed.connect(func() -> void:
		_title.hide()
		_load.open())
	_title.settings_pressed.connect(func() -> void: _settings.show())
	_new_world.back_pressed.connect(_back_to_title_menu)
	_new_world.seed_previewed.connect(_preview_seed)
	_new_world.create_pressed.connect(create_world)
	_load.back_pressed.connect(_back_to_title_menu)
	_load.play_pressed.connect(load_world)
	_pause.resume_pressed.connect(_resume)
	_pause.save_pressed.connect(func() -> void:
		save_now()
		_pause.show_status("Saved."))
	_pause.settings_pressed.connect(func() -> void: _settings.show())
	_pause.quit_to_title_pressed.connect(func() -> void:
		save_now()
		Net.stop()
		_to_title())
	_pause.quit_game_pressed.connect(func() -> void:
		save_now()
		Net.stop()
		get_tree().quit())
	_settings.closed.connect(func() -> void: _settings.hide())

	# Dying drops everything you carried and sends you back to the spawn point.
	player.stats.died.connect(func() -> void:
		var at: Vector3 = player.global_position
		player.death_pos = [at.x, at.y, at.z]   # marked on the map and compass, to go back for your things
		# Whatever was open closes: you wake up looking at the world, not a page left over from before.
		if _inventory.visible:
			_toggle_inventory(false)
		if _map.visible:
			_toggle_map(false)
		if _journal.visible:
			_toggle_journal(false)
		player.reset_inventory()
		_start_loading(_spawn, "You collapsed... waking up on")
		save_now())

	# Multiplayer
	Net.main = self
	Net.world = world
	Net.player = player
	Net.joined.connect(_join_world)
	Net.session_ended.connect(func(reason: String) -> void:
		if state != State.TITLE:
			_to_title()
		_multiplayer.hide()
		_profile.hide()
		_title.show()
		_title.show_message(reason))
	Net.player_message.connect(func(t: String) -> void:
		if state in [State.PLAYING, State.PAUSED]:
			_hud.show_hint(t))

	var pickups := preload("res://scripts/world/pickups.gd").new()
	pickups.name = "Pickups"
	add_child(pickups)
	var structures := preload("res://scripts/world/structures.gd").new()
	structures.name = "Structures"
	add_child(structures)
	player.open_cache.connect(_open_cache)
	player.crafting_started.connect(func() -> void:
		if _inventory.visible:
			_toggle_inventory(false))
	player.open_crafting.connect(func(kind: String) -> void:
		if state == State.PLAYING and not _inventory.visible:
			_toggle_inventory(true, kind))
	player.open_chest.connect(func(sid: String) -> void:
		if state == State.PLAYING and not _inventory.visible:
			_inventory.show_chest(sid)
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
			Audio.play("chest", -6.0))
	_inventory.left_station.connect(func() -> void:
		if _inventory.visible:
			_toggle_inventory(false))

	_wildlife = preload("res://scripts/wildlife/wildlife_manager.gd").new()
	_wildlife.name = "Wildlife"
	_wildlife.process_mode = Node.PROCESS_MODE_PAUSABLE
	_wildlife.player = player
	Net.wildlife = _wildlife
	add_child(_wildlife)

	_set_focus(menu_camera)
	_new_world_loaded()
	_to_title()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		if state in [State.PLAYING, State.PAUSED]:
			save_now()
		Net.stop()
		get_tree().quit()


func _set_focus(n: Node3D) -> void:
	world.focus = n
	_wildlife.focus = n


# --- Worlds & saves -----------------------------------------------------------------

## Switch the generated world (title-screen preview or before starting a save).
func _switch_world(seed_value: int) -> void:
	# (The title screen's world can be an older save's, at its old size and without what's been added since: a new
	# world is always made fresh then, even of the same seed.)
	if seed_value != Game.world_seed or Game.save_id != "" or Game.WORLD_SIZE != Game.NEW_WORLD_SIZE or Game.world_v != Game.WORLD_V:
		Game.new_world(seed_value)
	world.reset()
	_new_world_loaded()


func _preview_seed(seed_value: int) -> void:
	_switch_world(seed_value)
	_title.refresh()


func _new_world_loaded() -> void:
	_spawn = Game.world_gen.find_spawn_point()
	player.spawn_point = _spawn
	_build_cave_features()
	_map.reset_for_world()


## Chests and glowing fungus in the caves of this island (the caves themselves are ground).
func _build_cave_features() -> void:
	if _cave_features:
		remove_child(_cave_features)   # out of the tree now, so the new one can take its name
		_cave_features.queue_free()
	_cave_features = CaveFeatures.new()
	_cave_features.name = "CaveFeatures"
	add_child(_cave_features)
	_cave_features.build(Game.world_gen.caves)
	if _landmarks:
		remove_child(_landmarks)
		_landmarks.queue_free()
	_landmarks = LandmarkModels.new()
	_landmarks.name = "Landmarks"
	add_child(_landmarks)
	_landmarks.build(Game.world_gen.landmarks)
	if _ruins:
		remove_child(_ruins)
		_ruins.queue_free()
	_ruins = RuinModels.new()
	_ruins.name = "Ruins"
	add_child(_ruins)
	var t0 := Time.get_ticks_msec()
	_ruins.build(Game.world_gen.ruins)
	_ruins.build_vaults(Game.world_gen.caves.get("vaults", []))
	if OS.is_debug_build() and not Game.world_gen.ruins.is_empty():
		print_verbose("ruins built in %d ms" % (Time.get_ticks_msec() - t0))


## Whether the player is inside a cave tunnel right now (sets Game.in_cave for the sky, music and
## the swimming / underwater checks).
func _update_cave_state(delta: float) -> void:
	_cave_check -= delta
	if _cave_check > 0.0:
		return
	_cave_check = 0.25
	if not Game.world_gen:
		return
	var p: Vector3 = player.global_position + Vector3(0, 1.0, 0)
	Game.in_cave = Caves.void_distance(Game.world_gen.caves, p) < 0.0


func create_world(display_name: String, seed_value: int, difficulty := Difficulty.NORMAL) -> void:
	Game.difficulty = difficulty
	_switch_world(seed_value)
	Game.start_new_save(display_name)
	player.reset_inventory()
	player.stats.reset()
	_fresh_character()
	_pending_player = {}
	_new_world.hide()
	_start_loading(_spawn, "Generating")


## A brand-new world: nothing of the last one's carried over (map marks, where you fell, the journal). (Not on a
## death: that starts loading with no saved character too, and must keep them.)
func _fresh_character() -> void:
	player.markers = []
	player.death_pos = []
	player.progress = {}


func load_world(save_id: String) -> void:
	var player_data := Game.load_save(save_id)
	if Game.save_id == "":
		return   # unreadable save
	world.reset()
	_new_world_loaded()
	_pending_player = player_data
	var p: Array = player_data.get("pos", [])
	var pos := Vector3(p[0], p[1], p[2]) if p.size() == 3 else _spawn
	_load.hide()
	_title.hide()
	_start_loading(pos, "Loading")


func is_playing() -> bool:
	return state == State.PLAYING or state == State.PAUSED


## Guest: the host's world arrived; load it like a save.
func _join_world(snap: Dictionary) -> void:
	world.reset()
	_new_world_loaded()
	var sp: Array = snap.get("spawn", [])
	if sp.size() == 3:
		_spawn = Vector3(sp[0], sp[1], sp[2])
		player.spawn_point = _spawn
	_pending_player = snap.get("you", {})
	player.stats.reset()
	if _pending_player.is_empty():
		_fresh_character()   # first time in this host's world
	var p: Array = _pending_player.get("pos", [])
	var pos := Vector3(p[0], p[1], p[2]) if p.size() == 3 else _spawn
	_multiplayer.hide()
	_profile.hide()
	_title.hide()
	_start_loading(pos, "Joining %s's world:" % Net.host_name())


func save_now() -> void:
	if Game.save_id == "" or state == State.TITLE:
		return
	if Net.is_host():
		Net.store_all_guests()
	var data: Dictionary = player.to_save_data()
	Game.write_save(data)
	_autosave = AUTOSAVE_SECONDS


## Open a chest that's part of the world: through the host (it rolls the loot and keeps it to one opening, for
## guests too).
func _open_cache(key: String) -> void:
	if Game.looted.has(key):
		_hud.show_hint("Empty already")
		return
	Net.request("open_cache", {"key": key, "pos": player.global_position}, func(res: Dictionary) -> void:
		Game.looted[key] = true
		if res.get("empty", false):
			_hud.show_hint("Empty already")
			return
		if not res.get("ok", false):
			return
		Audio.play("chest", -4.0)
		var n := 0
		for k: String in res.items:
			if not k.begins_with("_"):
				n += 1
		_hud.show_hint("Found %d things in the chest" % n if n > 0 else "Nothing useful inside"))


## Come back up to the entrance.
# --- Screens ------------------------------------------------------------------------

func _back_to_title_menu() -> void:
	_new_world.hide()
	_load.hide()
	_multiplayer.hide()
	_profile.hide()
	_title.show()
	_title.refresh()


func _to_title() -> void:
	get_tree().paused = false
	state = State.TITLE
	player.set_active(false)
	_set_focus(menu_camera)
	menu_camera.current = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	for c in [_hud, _pause, _settings, _inventory, _loading, _new_world, _load, _debug_items]:
		c.hide()
	Game.save_id = ""
	Game.menu_open = false   # (quitting from the pause menu: the menu's blur mustn't follow you out)
	Game.time_of_day = 0.4   # the title screen sits in a warm afternoon
	_title.show()
	_title.refresh()


func _start_loading(at: Vector3, heading := "Generating") -> void:
	state = State.LOADING
	Game.menu_open = false   # nothing's open over a world that's loading (no blur carried in from a menu)
	_models_ready = false   # each world has its own metals, so its own item models
	Game.time_paused = not Net.is_online()   # with friends, the world keeps going
	get_tree().paused = false
	player.set_active(false)
	for c in [_hud, _title, _pause, _inventory]:
		c.hide()
	_loading.set_world(Game.save_name if Game.save_name != "" else Game.world_name, heading)
	_loading.modulate.a = 1.0
	_loading.show()
	_load_pos = at
	player.global_position = at + Vector3.UP * 1.0
	player.velocity = Vector3.ZERO
	if _pending_player.is_empty():
		player.rotation = Vector3(0, randf() * TAU, 0)
		player.stats.reset()
	_set_focus(player)


## Materials only made or used later in play, for the shader warm-up (the rest are found in the scene).
func _warm_materials() -> Array:
	var out: Array = []
	for k: String in Game.flora.mesh_keys():
		var m: Mesh = Game.flora.mesh(k)
		for s in m.get_surface_count():
			out.append(m.surface_get_material(s))
	if Game.fauna:
		out.append(Game.fauna.material)
	Effects._setup()
	out.append_array([Effects._lit_mat, Effects._puff_mat, Effects._glow_mat, Effects._leaf_mat, Effects._pop_mat])
	out.append_array([StructureModels.shared_material, StructureModels.shared_glow, player.viewmodel.held_material()])
	return out


func _start_playing() -> void:
	state = State.PLAYING
	Game.time_paused = false
	player.stats.apply_difficulty(Game.difficulty)
	if not _pending_player.is_empty():
		player.apply_save_data(_pending_player)
		_pending_player = {}
	var ground: float = Game.world_gen.get_height(player.global_position.x, player.global_position.z)
	player.global_position.y = maxf(player.global_position.y, ground + 0.2)
	player.set_active(true)
	_hud.show()
	_hud.show_arrival(Game.world_name)
	_hud.sync_time()
	if player.progress.is_empty():
		player.progress = Progress.blank()
	Progress.update(player.progress, player, [])   # what's already done (an old save) counts without fanfare
	_hud.guide.refresh([])
	if Net.host_on_start and not Net.is_online():
		Net.host()
	_autosave = AUTOSAVE_SECONDS
	var tw := create_tween()
	tw.tween_property(_loading, "modulate:a", 0.0, 0.8)
	tw.tween_callback(_loading.hide)


func _toggle_journal(open: bool) -> void:
	if open:
		_fade_in(_journal)
		_journal.open()
	else:
		_journal.visible = false
	Audio.play(Audio.sfx.open if open else Audio.sfx.close, -6.0)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if open else Input.MOUSE_MODE_CAPTURED


## A panel opening eases in over a moment rather than popping up (closing stays instant).
func _fade_in(c: CanvasItem) -> void:
	c.modulate.a = 0.0
	create_tween().tween_property(c, "modulate:a", 1.0, 0.12)


func _toggle_map(open: bool) -> void:
	if open and not _map.visible:
		_fade_in(_map)
	_map.visible = open
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if open else Input.MOUSE_MODE_CAPTURED


## Open or close the satchel; opened at a station (`station`), its crafting side is that station's own panel.
func _toggle_inventory(open: bool, station := "") -> void:
	if open != _inventory.visible:
		Audio.play(Audio.sfx.open if open else Audio.sfx.close, -6.0)
	if open:
		_inventory.show_for(station)
		if not _inventory.visible:
			_fade_in(_inventory)
	else:
		_inventory.close_chest()
		if station != "":
			Audio.play("chop" if station == "workbench" else "clink" if station == "forge" else "rustle", -10.0, 0.9)
	_inventory.visible = open
	Game.menu_open = open
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if open else Input.MOUSE_MODE_CAPTURED


func _pause_game() -> void:
	state = State.PAUSED
	get_tree().paused = not Net.is_online()   # can't freeze a shared world
	if Net.is_online():
		player.set_physics_process(false)   # stand still while the menu is open
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	Game.menu_open = true
	_pause.show()
	save_now()   # pausing is a natural checkpoint


func _resume() -> void:
	state = State.PLAYING
	get_tree().paused = false
	player.set_physics_process(true)
	_pause.hide()
	_settings.hide()
	Game.menu_open = false
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("debug_items") and state == State.PLAYING and Settings.developer_mode():
		_debug_items.visible = not _debug_items.visible
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if _debug_items.visible else Input.MOUSE_MODE_CAPTURED
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("inventory") and state == State.PLAYING:
		_toggle_inventory(not _inventory.visible)
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("journal") and state == State.PLAYING and not _inventory.visible and not _map.visible:
		_toggle_journal(not _journal.visible)
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("map") and state == State.PLAYING and not _inventory.visible and not _journal.visible:
		_toggle_map(not _map.visible)
		get_viewport().set_input_as_handled()
		return
	if not event.is_action_pressed("pause"):
		return
	if _settings.visible:
		_settings.hide()
	elif _debug_items.visible:
		_debug_items.hide()
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif _inventory.visible:
		_toggle_inventory(false)
	elif _map.visible:
		_toggle_map(false)
	elif _journal.visible:
		_toggle_journal(false)
	elif _profile.visible:
		_profile.back_pressed.emit()   # (back to wherever it was opened from)
	elif _new_world.visible or _load.visible or _multiplayer.visible:
		_back_to_title_menu()
	elif state == State.PLAYING:
		_pause_game()
	elif state == State.PAUSED:
		_resume()
	get_viewport().set_input_as_handled()


func _process(delta: float) -> void:
	if state == State.PLAYING:
		_update_cave_state(delta)
		_reveal_timer -= delta
		if _reveal_timer <= 0.0:
			_reveal_timer = 0.5
			if Game.reveal(player.global_position):
				_map.mark_dirty()
	match state:
		State.TITLE:
			_fly_menu_camera(delta)
		State.LOADING:
			_loading.set_progress(world.area_progress(_load_pos, 1))
			# Item models are built meanwhile, a slice a frame, so none is built mid-game the first time it's held.
			_models_ready = _models_ready or ItemModels.prewarm_some(player.viewmodel.held_material(), 12000)
			if world.is_area_ready(_load_pos, 1):
				while not _models_ready:   # the rest now, still behind the loading screen
					_models_ready = ItemModels.prewarm_some(player.viewmodel.held_material(), 1000000)
				# Last, every shader drawn once (still behind the loading screen), then play.
				if not _warmup:
					_warmup = preload("res://scripts/world/shader_warmup.gd").new()
					add_child(_warmup)
					_warmup.start(player.get_node("Head/Camera3D"), _warm_materials())
				elif _warmup.done:
					_warmup.queue_free()
					_warmup = null
					_start_playing()
		State.PLAYING:
			_progress_t -= delta
			if _progress_t <= 0.0:
				_progress_t = 0.5
				var steps: Array = []
				for id: String in Progress.update(player.progress, player, steps):
					_hud.toast.show_milestone(id)
				if not steps.is_empty():
					_hud.guide.refresh(steps)
			_autosave -= delta
			if _autosave <= 0.0:
				save_now()
				_hud.show_hint("Game saved")
	if state == State.PLAYING and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED and not _settings.visible and not _inventory.visible and not _debug_items.visible \
			and not _map.visible and not _journal.visible:
		# Clicking back into the game window recaptures the mouse.
		if Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	_update_ambience(delta)


## Slow orbit around the spawn area for the title screen background.
func _fly_menu_camera(delta: float) -> void:
	if not Game.world_gen:
		return   # no island yet (the title screen before a world exists)
	_orbit += delta * 0.035
	var radius := 120.0
	var pos := _spawn + Vector3(cos(_orbit) * radius, 0.0, sin(_orbit) * radius)
	var ground: float = Game.world_gen.get_height(pos.x, pos.z)
	pos.y = maxf(ground, 0.0) + 38.0
	menu_camera.global_position = menu_camera.global_position.lerp(pos, 1.0 - exp(-2.0 * delta)) if menu_camera.global_position.distance_to(pos) < 200.0 else pos
	menu_camera.look_at(_spawn + Vector3.UP * 12.0)


func _update_ambience(delta: float) -> void:
	var cam := get_viewport().get_camera_3d()
	if not cam:
		return
	var p := cam.global_position
	# Check for ocean around the listener a couple of times per second.
	_ambience_timer -= delta
	if _ambience_timer <= 0.0 and Game.world_gen:
		_ambience_timer = 0.5
		var water := 0
		for i in 8:
			var a := TAU * i / 8.0
			if Game.world_gen.get_height(p.x + cos(a) * 45.0, p.z + sin(a) * 45.0) < 0.0:
				water += 1
		_ocean_level = clampf(water / 4.0, 0.0, 1.0) * clampf(1.0 - p.y / 50.0, 0.1, 1.0)
		# The jungle's insects and birds, by how much jungle is round you (louder at dusk and night, the insects).
		var jw := Game.world_gen.biome_weights_at(p.x, p.z, p.y)
		_jungle_level = smoothstep(0.2, 0.65, float(jw.get(WorldGen.Biome.JUNGLE, 0.0))) * lerpf(1.25, 0.8, Game.daylight())
		# A river or stream babbling nearby: louder the closer you are.
		var hit := Rivers.nearest_water(Game.world_gen.rivers, p.x, p.z, 16.0)
		_river_level = 0.0 if hit.is_empty() else (1.0 - smoothstep(0.0, 16.0, maxf(float(hit.past), 0.0))) * (1.0 if hit.big else 0.6) \
			* clampf(1.0 - (p.y - float(hit.surface)) / 25.0, 0.0, 1.0)
	var wind := 0.25 + clampf((p.y - 10.0) / 60.0, 0.0, 0.75)
	# Underground: the cave's hollow tone, deeper the further from daylight; now and then a drip or a far rumble.
	var cave := 0.0
	if Game.in_cave and Game.world_gen:
		cave = 1.0 - Caves.sky_seen(Game.world_gen.caves, p) * 0.8
		_cave_sound_cd -= delta
		if _cave_sound_cd <= 0.0:
			_cave_sound_cd = randf_range(2.5, 7.0)
			var where := p + Vector3(randf_range(-12, 12), randf_range(0, 4), randf_range(-12, 12))
			if randf() < 0.12 * cave:
				Audio.play_3d("rumble", where, -6.0, randf_range(0.7, 1.0))
			else:
				Audio.play_3d("drip", where, -12.0, randf_range(0.85, 1.2))
	Audio.set_ambience(wind, _ocean_level, delta, cave, _river_level, _jungle_level)
