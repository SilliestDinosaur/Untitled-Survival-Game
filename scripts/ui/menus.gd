class_name Menus
extends RefCounted
## Title screen, world list, new-world form, pause menu, settings and loading screen.
## All drawn as parchment cards (see UITheme).


static func _card(parent: Control, min_size: Vector2, seed_value := 1) -> VBoxContainer:
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	parent.add_child(center)
	var panel := PanelContainer.new()
	panel.custom_minimum_size = min_size
	panel.add_theme_stylebox_override("panel", UITheme.paper_box(UITheme.PAPER, seed_value, 34))
	center.add_child(panel)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 12)
	panel.add_child(col)
	return col


static func _dim(parent: Control, alpha := 0.45) -> void:
	var dim := ColorRect.new()
	dim.color = Color(0.06, 0.04, 0.03, alpha)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	parent.add_child(dim)


static func _row(children: Array, sep := 10) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", sep)
	for c in children:
		h.add_child(c)
	return h


## "Open to friends" switch (shared by New World and Load World).
static func _host_toggle() -> CheckButton:
	var c := CheckButton.new()
	c.text = "Open to friends (multiplayer)"
	c.button_pressed = Net.host_on_start
	c.toggled.connect(func(on: bool) -> void: Net.host_on_start = on)
	c.visibility_changed.connect(func() -> void: c.set_pressed_no_signal(Net.host_on_start))
	c.add_theme_color_override("font_color", UITheme.INK)
	c.add_theme_color_override("font_pressed_color", UITheme.INK)
	c.add_theme_color_override("font_hover_color", UITheme.INK)
	return c


static func _spacer(h := 8, w := 0) -> Control:
	var c := Control.new()
	c.custom_minimum_size = Vector2(w, h)
	if w == 0:
		c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return c


static func _world_tags(seed_value: int) -> String:
	var pal := WorldPalette.new(seed_value)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var mountains := rng.randf_range(60.0, 115.0)
	var tags: Array[String] = ["Seed %d" % seed_value]
	if pal.exotic:
		tags.append("Exotic")
	tags.append("Mountainous" if mountains > 92.0 else "Rolling hills")
	return "  ·  ".join(tags)


## Title screen: a parchment card beside a flyover of the island.
class TitleScreen extends Control:
	signal continue_pressed
	signal new_world_pressed
	signal load_world_pressed
	signal multiplayer_pressed
	signal profile_pressed
	signal settings_pressed

	var _continue: Button
	var _message: Label
	var _continue_info: Label
	var _viewing: Label

	func _ready() -> void:
		set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		var panel := PanelContainer.new()
		panel.add_theme_stylebox_override("panel", UITheme.paper_box(UITheme.PAPER, 2, 40))
		UITheme.place(panel, Control.PRESET_CENTER_LEFT, Vector2(70, -300), Vector2(470, 600))
		add_child(panel)
		var col := VBoxContainer.new()
		col.add_theme_constant_override("separation", 10)
		col.alignment = BoxContainer.ALIGNMENT_CENTER
		panel.add_child(col)

		col.add_child(UITheme.heading("Untitled Survival", 52))
		col.add_child(UITheme.label("Explore by day.  Survive the night.", 21, UITheme.INK_DIM))
		col.add_child(UITheme.divider())
		col.add_child(Menus._spacer(6))

		_continue = UITheme.button("Continue", true, 380)
		_continue.pressed.connect(func() -> void: continue_pressed.emit())
		col.add_child(_continue)
		_continue_info = UITheme.label("", 15, UITheme.INK_DIM)
		_continue_info.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		col.add_child(_continue_info)
		for entry in [["New World", new_world_pressed], ["Load World", load_world_pressed], ["Play with Friends", multiplayer_pressed], ["Profile", profile_pressed], ["Settings", settings_pressed]]:
			var b := UITheme.button(entry[0], false, 380)
			var sig: Signal = entry[1]
			b.pressed.connect(func() -> void: sig.emit())
			col.add_child(b)
		var quit := UITheme.button("Quit", false, 380)
		quit.pressed.connect(func() -> void: get_tree().quit())
		col.add_child(quit)
		_message = UITheme.label("", 15, UITheme.ACCENT)
		_message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_message.custom_minimum_size = Vector2(380, 0)
		col.add_child(_message)

		_viewing = UITheme.label("", 17, UITheme.TEXT_DIM, 5, true)
		UITheme.place(_viewing, Control.PRESET_BOTTOM_RIGHT, Vector2(-520, -54), Vector2(490, 30))
		_viewing.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		add_child(_viewing)
		var version := UITheme.label("Demo v%s" % ProjectSettings.get_setting("application/config/version", "0.0"), 14, UITheme.TEXT_DIM, 4)
		UITheme.place(version, Control.PRESET_BOTTOM_LEFT, Vector2(76, -40))
		add_child(version)
		refresh()

	## e.g. why a multiplayer game ended.
	func show_message(text: String) -> void:
		_message.text = text

	func refresh() -> void:
		var saves := SaveManager.list_saves()
		_continue.visible = not saves.is_empty()
		_continue_info.visible = not saves.is_empty()
		if not saves.is_empty():
			var s: Dictionary = saves[0]
			_continue_info.text = "%s  ·  %s" % [s.name, SaveManager.format_when(s.last_played)]
		_viewing.text = Game.world_name


## "A New World": name it, pick or roll a seed, preview what it will be.
class NewWorldPanel extends Control:
	signal create_pressed(world_label: String, seed_value: int, difficulty: int)
	signal seed_previewed(seed_value: int)
	signal back_pressed

	var _name: LineEdit
	var _seed: LineEdit
	var _preview_name: Label
	var _preview_tags: Label
	var _seed_value := 0
	var _difficulty: OptionButton
	var _difficulty_hint: Label

	func _ready() -> void:
		set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		Menus._dim(self, 0.25)
		var col := Menus._card(self, Vector2(560, 0), 3)
		col.add_child(UITheme.heading("A New World", 40))
		col.add_child(UITheme.divider())
		col.add_child(UITheme.label("Name", 16, UITheme.INK_DIM))
		_name = LineEdit.new()
		_name.placeholder_text = "My island"
		_name.max_length = 32
		col.add_child(_name)
		col.add_child(UITheme.label("Seed (a number or any word)", 16, UITheme.INK_DIM))
		_seed = LineEdit.new()
		_seed.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_seed.text_submitted.connect(func(_t: String) -> void: _apply_seed_text())
		_seed.focus_exited.connect(_apply_seed_text)
		var reroll := UITheme.button("Reroll", false, 130)
		reroll.pressed.connect(func() -> void: set_seed(Game.random_seed()))
		col.add_child(Menus._row([_seed, reroll]))
		col.add_child(Menus._spacer(4))
		_preview_name = UITheme.label("", 30, UITheme.ACCENT, 0, true)
		col.add_child(_preview_name)
		_preview_tags = UITheme.label("", 16, UITheme.INK_DIM)
		col.add_child(_preview_tags)
		col.add_child(Menus._spacer(4))
		col.add_child(UITheme.label("Difficulty", 16, UITheme.INK_DIM))
		_difficulty = OptionButton.new()
		for dname: String in Difficulty.NAMES:
			_difficulty.add_item(dname)
		_difficulty.select(Difficulty.NORMAL)
		_difficulty.item_selected.connect(func(i: int) -> void: _difficulty_hint.text = Difficulty.DESCRIPTIONS[i])
		col.add_child(_difficulty)
		_difficulty_hint = UITheme.label(Difficulty.DESCRIPTIONS[Difficulty.NORMAL], 15, UITheme.INK_DIM)
		_difficulty_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		col.add_child(_difficulty_hint)
		col.add_child(Menus._spacer(4))
		col.add_child(Menus._host_toggle())
		col.add_child(Menus._spacer(4))
		var back := UITheme.button("Back", false, 160)
		back.pressed.connect(func() -> void: back_pressed.emit())
		var create := UITheme.button("Create World", true, 240)
		create.pressed.connect(func() -> void:
			_apply_seed_text()
			create_pressed.emit(_name.text.strip_edges(), _seed_value, _difficulty.selected))
		col.add_child(Menus._row([back, Menus._spacer(), create]))

	func open() -> void:
		_name.text = ""
		_difficulty.select(Difficulty.NORMAL)
		_difficulty_hint.text = Difficulty.DESCRIPTIONS[Difficulty.NORMAL]
		set_seed(Game.random_seed())
		show()

	func set_seed(v: int) -> void:
		_seed_value = v
		_seed.text = str(v)
		_preview_name.text = NameGen.world_name(v)
		_preview_tags.text = Menus._world_tags(v)
		seed_previewed.emit(v)

	func _apply_seed_text() -> void:
		var t := _seed.text.strip_edges()
		var v := _seed_value
		if t.is_valid_int() and int(t) > 0:
			v = clampi(int(t), 1, Game.MAX_SEED)
		elif t != "":
			v = absi(hash(t)) % Game.MAX_SEED + 1   # any word works as a seed
		if v != _seed_value:
			set_seed(v)


## List of saved worlds: play, rename, delete.
class LoadPanel extends Control:
	signal play_pressed(save_id: String)
	signal back_pressed

	var _list: VBoxContainer

	func _ready() -> void:
		set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		Menus._dim(self, 0.25)
		var col := Menus._card(self, Vector2(720, 520), 4)
		col.add_child(UITheme.heading("Your Worlds", 40))
		col.add_child(UITheme.divider())
		var scroll := ScrollContainer.new()
		scroll.custom_minimum_size = Vector2(0, 380)
		scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
		scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		col.add_child(scroll)
		_list = VBoxContainer.new()
		_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_list.add_theme_constant_override("separation", 8)
		scroll.add_child(_list)
		var back := UITheme.button("Back", false, 160)
		back.pressed.connect(func() -> void: back_pressed.emit())
		col.add_child(Menus._row([back, Menus._spacer(), Menus._host_toggle()]))

	func open() -> void:
		refresh()
		show()

	func refresh() -> void:
		for c in _list.get_children():
			c.queue_free()
		var saves := SaveManager.list_saves()
		if saves.is_empty():
			_list.add_child(UITheme.label("No saved worlds yet. Start a new one!", 19, UITheme.INK_DIM))
			return
		for i in saves.size():
			_list.add_child(_make_row(saves[i], i))

	func _make_row(s: Dictionary, i: int) -> Control:
		var panel := PanelContainer.new()
		panel.add_theme_stylebox_override("panel", UITheme.paper_box(UITheme.PAPER_DARK, 80 + i, 16, 22, 128))
		var h := HBoxContainer.new()
		h.add_theme_constant_override("separation", 8)
		panel.add_child(h)
		var info := VBoxContainer.new()
		info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		info.add_theme_constant_override("separation", 0)
		var title := UITheme.label(s.name, 25, UITheme.INK, 0, true)
		var rename_edit := LineEdit.new()
		rename_edit.text = s.name
		rename_edit.max_length = 32
		rename_edit.visible = false
		info.add_child(title)
		info.add_child(rename_edit)
		info.add_child(UITheme.label("%s  ·  seed %d" % [s.world_name, s.seed], 15, UITheme.INK_DIM))
		info.add_child(UITheme.label("%s played  ·  %s" % [SaveManager.format_play_time(s.play_time), SaveManager.format_when(s.last_played)], 15, UITheme.INK_DIM))
		h.add_child(info)

		var play := UITheme.button("Play", true, 100)
		play.pressed.connect(func() -> void: play_pressed.emit(s.id))
		var rename := UITheme.button("Rename", false, 110)
		var commit_rename := func() -> void:
			SaveManager.rename(s.id, rename_edit.text)
			refresh()
		rename.pressed.connect(func() -> void:
			if rename_edit.visible:
				commit_rename.call()
			else:
				title.visible = false
				rename_edit.visible = true
				rename_edit.grab_focus()
				rename_edit.select_all()
				rename.text = "Save")
		rename_edit.text_submitted.connect(func(_t: String) -> void: commit_rename.call())
		var delete := UITheme.button("Delete", false, 100)
		delete.theme_type_variation = "DangerButton"
		delete.pressed.connect(func() -> void:
			if delete.text == "Sure?":
				SaveManager.delete(s.id)
				refresh()
			else:
				delete.text = "Sure?"
				get_tree().create_timer(3.0).timeout.connect(func() -> void:
					if is_instance_valid(delete):
						delete.text = "Delete"))
		for b in [play, rename, delete]:
			b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			h.add_child(b)
		return panel


## Pause menu.
class PauseMenu extends Control:
	signal resume_pressed
	signal save_pressed
	signal settings_pressed
	signal quit_to_title_pressed
	signal quit_game_pressed
	signal help_pressed

	var _help: Control
	var _sub: Label
	var _status: Label
	var _mp: MultiplayerBox

	func _ready() -> void:
		set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		Menus._dim(self)
		var card := Menus._card(self, Vector2(780, 0), 5)
		var title := UITheme.heading("Paused", 44)
		title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		card.add_child(title)
		_sub = UITheme.label("", 17, UITheme.INK_DIM)
		_sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		card.add_child(_sub)
		card.add_child(UITheme.divider())
		# Two columns: the usual buttons, and multiplayer beside them.
		var cols := HBoxContainer.new()
		cols.add_theme_constant_override("separation", 28)
		card.add_child(cols)
		var col := VBoxContainer.new()
		col.add_theme_constant_override("separation", 10)
		cols.add_child(col)
		for entry in [["Resume", resume_pressed, true], ["Save Game", save_pressed, false], ["Settings", settings_pressed, false],
				["How to Play", help_pressed, false], ["Save & Quit to Title", quit_to_title_pressed, false], ["Save & Quit Game", quit_game_pressed, false]]:
			var b := UITheme.button(entry[0], entry[2], 340)
			var sig: Signal = entry[1]
			b.pressed.connect(func() -> void: sig.emit())
			col.add_child(b)
		help_pressed.connect(func() -> void:
			if _help:
				_help.queue_free()
			_help = HelpCard.new()
			add_child(_help))
		visibility_changed.connect(func() -> void:
			if not visible and _help:
				_help.queue_free()
				_help = null)
		_status = UITheme.label("", 15, UITheme.ACCENT)
		_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		col.add_child(_status)
		_mp = MultiplayerBox.new()
		_mp.custom_minimum_size = Vector2(360, 0)
		cols.add_child(_mp)
		visibility_changed.connect(func() -> void:
			if visible:
				if Net.is_client():
					_sub.text = "Playing in %s's world" % Net.host_name()
				else:
					_sub.text = "%s  ·  %s played" % [Game.save_name, SaveManager.format_play_time(Game.play_time)]
				_status.text = ""
				_mp.refresh())

	func show_status(text: String) -> void:
		_status.text = text


## Settings, in tabs. Changes apply and save immediately.
class SettingsPanel extends Control:
	signal closed

	var _waiting_action := ""
	var _bind_buttons := {}

	var _tabs: TabContainer
	var _preset_ob: OptionButton

	func _ready() -> void:
		set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_build()

	## Build the panel afresh (after a preset changes many options at once), on the same tab.
	func _rebuild() -> void:
		var tab := _tabs.current_tab if _tabs else 0
		for c in get_children():
			remove_child(c)
			c.queue_free()
		_bind_buttons.clear()
		_build()
		_tabs.current_tab = tab

	func _build() -> void:
		Menus._dim(self, 0.5)
		var col := Menus._card(self, Vector2(720, 600), 6)
		col.add_child(UITheme.heading("Settings", 40))
		var tabs := TabContainer.new()
		_tabs = tabs
		tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
		col.add_child(tabs)

		var game := _tab(tabs, "Game")
		_slider(game, "Mouse sensitivity", 0.2, 3.0, 0.05, Settings.mouse_sensitivity, "%.2fx",
			func(v: float) -> void: Settings.mouse_sensitivity = v)
		_check(game, "Invert mouse Y", Settings.invert_y, func(on: bool) -> void: Settings.invert_y = on)
		_slider(game, "Field of view", 60.0, 110.0, 1.0, Settings.fov, "%d°", func(v: float) -> void: Settings.fov = v)
		_check(game, "Show FPS", Settings.show_fps, func(on: bool) -> void: Settings.show_fps = on)
		_check(game, "Show first-steps guide", Settings.show_guide, func(on: bool) -> void: Settings.show_guide = on)

		var gfx := _tab(tabs, "Graphics", true)
		var presets: Array = Settings.PRESETS.keys()
		var now := Settings.current_preset()
		if now == "Custom":
			presets.append("Custom")
		_options(gfx, "Preset", presets, now, func(v: String) -> void:
			if v != "Custom":
				Settings.apply_preset(v)
				_rebuild.call_deferred())
		_preset_ob = gfx.get_child(gfx.get_child_count() - 1)
		_options(gfx, "View distance", Settings.VIEW_DISTANCES.keys(), Settings.view_distance,
			func(v: String) -> void: Settings.view_distance = v)
		_options(gfx, "Model detail", Settings.MODEL_DETAIL.keys(), Settings.model_detail,
			func(v: String) -> void: Settings.model_detail = v)
		_options(gfx, "Shadows", Settings.SHADOW_LEVELS, Settings.shadow_quality,
			func(v: String) -> void: Settings.shadow_quality = v)
		_options(gfx, "Anti-aliasing", Settings.AA_MODES, Settings.anti_aliasing,
			func(v: String) -> void: Settings.anti_aliasing = v)
		_options(gfx, "Grass & flowers", Settings.GRASS_LEVELS.keys(), Settings.grass,
			func(v: String) -> void: Settings.grass = v)
		var scales: Array = Settings.RENDER_SCALES.map(func(x: float) -> String: return "%d%%" % roundi(x * 100.0))
		_options(gfx, "Render scale (FSR)", scales, "%d%%" % roundi(Settings.render_scale * 100.0),
			func(v: String) -> void: Settings.render_scale = float(v.trim_suffix("%")) / 100.0)
		var caps: Array = Settings.FPS_CAPS.map(func(x: int) -> String: return "Unlimited" if x == 0 else str(x))
		_options(gfx, "FPS limit", caps, "Unlimited" if Settings.fps_cap == 0 else str(Settings.fps_cap),
			func(v: String) -> void: Settings.fps_cap = 0 if v == "Unlimited" else int(v))
		_check(gfx, "V-Sync", Settings.vsync, func(on: bool) -> void: Settings.vsync = on)
		_check(gfx, "Leaf details on trees", Settings.leaf_detail, func(on: bool) -> void: Settings.leaf_detail = on)
		_check(gfx, "Ambient occlusion", Settings.ambient_occlusion, func(on: bool) -> void: Settings.ambient_occlusion = on)
		_check(gfx, "Glow", Settings.glow, func(on: bool) -> void: Settings.glow = on)
		_check(gfx, "Depth of field (crafting & menus)", Settings.depth_of_field, func(on: bool) -> void: Settings.depth_of_field = on)
		_check(gfx, "Screen effects (frost, warmth, hurt)", Settings.screen_effects, func(on: bool) -> void: Settings.screen_effects = on)
		_check(gfx, "Camera shake & sway", Settings.camera_shake, func(on: bool) -> void: Settings.camera_shake = on)
		var note := UITheme.label("Model detail sets how smooth plants, rocks, animals and items are.\nView distance, model detail and grass apply as new terrain loads.", 14, UITheme.INK_DIM)
		gfx.get_parent().get_parent().add_child(note)

		var audio := _tab(tabs, "Audio")
		_slider(audio, "Master volume", 0.0, 1.0, 0.01, Settings.master_volume, "%d%%",
			func(v: float) -> void: Settings.master_volume = v, 100.0)
		_slider(audio, "Music", 0.0, 1.0, 0.01, Settings.music_volume, "%d%%",
			func(v: float) -> void: Settings.music_volume = v, 100.0)
		_slider(audio, "Effects", 0.0, 1.0, 0.01, Settings.sfx_volume, "%d%%",
			func(v: float) -> void: Settings.sfx_volume = v, 100.0)

		var controls := _tab(tabs, "Controls", true)
		for entry: Array in Settings.ACTIONS:
			if entry[0] == "debug_items" and not Settings.developer_mode():
				continue   # a developer tool: not listed in a released game
			controls.add_child(UITheme.label(entry[1], 17))
			var b := UITheme.button("", false, 200)
			b.custom_minimum_size = Vector2(200, 40)
			var action: String = entry[0]
			b.pressed.connect(func() -> void: _start_rebind(action))
			controls.add_child(b)
			_bind_buttons[action] = b
		var reset := UITheme.button("Reset to defaults", false, 220)
		reset.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		reset.pressed.connect(func() -> void:
			Settings.reset_bindings()
			_refresh_bindings())
		controls.get_parent().get_parent().add_child(reset)
		_refresh_bindings()

		var back := UITheme.button("Done", true, 180)
		back.pressed.connect(func() -> void:
			_waiting_action = ""
			closed.emit())
		col.add_child(Menus._row([Menus._spacer(), back]))

	func _tab(tabs: TabContainer, title: String, scroll := false) -> GridContainer:
		var page := VBoxContainer.new()
		page.name = title
		page.add_theme_constant_override("separation", 12)
		tabs.add_child(page)
		page.add_child(Menus._spacer(6))
		var grid := GridContainer.new()
		grid.columns = 2
		grid.add_theme_constant_override("h_separation", 28)
		grid.add_theme_constant_override("v_separation", 10)
		if scroll:
			var sc := ScrollContainer.new()
			sc.custom_minimum_size = Vector2(0, 300)
			sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
			sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
			page.add_child(sc)
			sc.add_child(grid)
		else:
			page.add_child(grid)
		return grid

	func _changed() -> void:
		Settings.apply()
		Settings.save_settings()
		# The preset shown follows the options (one changed by hand makes it "Custom").
		if _preset_ob:
			var now := Settings.current_preset()
			var found := -1
			for i in _preset_ob.item_count:
				if _preset_ob.get_item_text(i) == now:
					found = i
			if found < 0:
				_preset_ob.add_item(now)
				found = _preset_ob.item_count - 1
			_preset_ob.select(found)

	func _slider(grid: GridContainer, title: String, lo: float, hi: float, step: float, value: float, fmt: String, setter: Callable, display_mul := 1.0) -> void:
		grid.add_child(UITheme.label(title, 18))
		var s := HSlider.new()
		s.min_value = lo
		s.max_value = hi
		s.step = step
		s.value = value
		s.custom_minimum_size = Vector2(230, 24)
		s.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		var lbl := UITheme.label(fmt % (value * display_mul), 16, UITheme.INK_DIM)
		lbl.custom_minimum_size = Vector2(60, 0)
		s.value_changed.connect(func(v: float) -> void:
			setter.call(v)
			lbl.text = fmt % (v * display_mul)
			_changed())
		grid.add_child(Menus._row([s, lbl], 12))

	func _check(grid: GridContainer, title: String, value: bool, setter: Callable) -> void:
		grid.add_child(UITheme.label(title, 18))
		var c := CheckButton.new()
		c.button_pressed = value
		c.toggled.connect(func(on: bool) -> void:
			setter.call(on)
			_changed())
		grid.add_child(c)

	func _options(grid: GridContainer, title: String, items: Array, current: String, setter: Callable) -> void:
		grid.add_child(UITheme.label(title, 18))
		var ob := OptionButton.new()
		ob.custom_minimum_size = Vector2(230, 42)
		for i in items.size():
			ob.add_item(items[i])
			if items[i] == current:
				ob.select(i)
		ob.item_selected.connect(func(i: int) -> void:
			setter.call(ob.get_item_text(i))
			_changed())
		grid.add_child(ob)

	# --- Rebinding -----------------------------------------------------------------

	func _start_rebind(action: String) -> void:
		_refresh_bindings()
		_waiting_action = action
		_bind_buttons[action].text = "Press a key..."

	func _input(event: InputEvent) -> void:
		if _waiting_action == "" or not visible:
			return
		var pressed: bool = (event is InputEventKey and event.pressed and not event.echo) or (event is InputEventMouseButton and event.pressed)
		if not pressed:
			return
		get_viewport().set_input_as_handled()
		if event is InputEventKey and event.physical_keycode == KEY_ESCAPE:
			_waiting_action = ""   # cancel
		else:
			var code := Settings.code_from_event(event)
			if code != "":
				Settings.rebind(_waiting_action, code)
			_waiting_action = ""
		_refresh_bindings()

	func _refresh_bindings() -> void:
		for action: String in _bind_buttons:
			_bind_buttons[action].text = Settings.code_label(Settings.binding_of(action))


## Loading screen shown while the area around the player generates.
class LoadingScreen extends Control:
	const TIPS := [
		"Every seed is a different island: new terrain, colors, plants, animals and names.",
		"The caves hold the best ore: the deeper you go, the better the metal. Take a torch.",
		"Beasts lair in the deepest cave chambers. They carry shadow essence, for Duskforged tools.",
		"Sprinting burns food faster, and animals hear you coming.",
		"Ore deposits are more common high in the mountains, and richer underground.",
		"Click the map to mark a place. Where you last fell is marked too, so you can fetch your things.",
		"Quick stack (in the satchel) puts things away into the chests nearby that already hold them.",
		"Shift-click with a hammer to repair everything damaged around you.",
		"Ctrl-click Craft to make as many as you have the makings of.",
		"Knock a piece down within 30 seconds of finishing it and you get everything back.",
		"Falling from high places hurts. Water breaks your fall.",
		"Territorial beasts leave you alone... until you hit them.",
		"Mushrooms grow near fallen logs in damp forests.",
		"Gathered trees and rocks grow back after a while.",
		"Your world saves when you pause, quit, and every couple of minutes.",
		"Crafting at a station is done with the mouse: flick, drag, stroke or circle as it asks. Clean work makes tougher tools.",
		"Old temples and watchtowers stand here and there, and stone vaults lie deep in the caves. Each has a chest.",
		"Ruins you've found go on your map, and your journal counts how many you've seen.",
	]
	var _bar: ProgressBar
	var _name: Label
	var _heading: Label
	var _tip: Label

	func _ready() -> void:
		set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		var bg := ColorRect.new()
		bg.color = Color(0.13, 0.1, 0.08)
		bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		add_child(bg)
		var col := Menus._card(self, Vector2(640, 0), 7)
		_heading = UITheme.label("Generating", 18, UITheme.ACCENT)
		_name = UITheme.heading("", 56)
		_bar = ProgressBar.new()
		_bar.custom_minimum_size = Vector2(560, 26)
		_bar.show_percentage = false
		_bar.max_value = 1.0
		_tip = UITheme.label("", 17, UITheme.INK_DIM)
		_tip.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_tip.custom_minimum_size = Vector2(560, 0)
		for c in [_heading, _name, _bar, _tip]:
			if c is Label:
				c.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			col.add_child(c)

	func set_world(world_name: String, heading := "Generating") -> void:
		_name.text = world_name
		_heading.text = heading
		_bar.value = 0.0
		_tip.text = TIPS[randi() % TIPS.size()]

	func set_progress(p: float) -> void:
		_bar.value = lerpf(_bar.value, p, 0.25)


## F9: every item in this world, click to add (Shift-click for a full stack). For testing tiers
## until crafting arrives.
class DebugItems extends Control:
	var inventory: Inventory
	var _grid: GridContainer

	func setup(inv: Inventory) -> void:
		inventory = inv
		Game.world_changed.connect(func() -> void:
			if visible:
				_fill())

	func _ready() -> void:
		set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		Menus._dim(self, 0.3)
		var col := Menus._card(self, Vector2(860, 560), 11)
		col.add_child(UITheme.heading("Debug: items", 32))
		col.add_child(UITheme.label("Click to add one, Shift-click for a stack. F9 or Esc to close.", 15, UITheme.INK_DIM))
		var scroll := ScrollContainer.new()
		scroll.custom_minimum_size = Vector2(0, 430)
		scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		col.add_child(scroll)
		_grid = GridContainer.new()
		_grid.columns = 4
		_grid.add_theme_constant_override("h_separation", 6)
		_grid.add_theme_constant_override("v_separation", 6)
		scroll.add_child(_grid)
		hide()
		visibility_changed.connect(func() -> void:
			if visible:
				_fill())

	func _fill() -> void:
		for c in _grid.get_children():
			c.queue_free()
		var ids := ItemDB.all_ids()
		ids.sort_custom(func(a: String, b: String) -> bool:
			var ia := ItemDB.info(a)
			var ib := ItemDB.info(b)
			return "%s%d%s" % [ia.kind, ia.get("tier", 0), a] < "%s%d%s" % [ib.kind, ib.get("tier", 0), b])
		for id: String in ids:
			var b := Button.new()
			b.text = ItemDB.display_name(id)
			b.icon = null
			b.custom_minimum_size = Vector2(200, 40)
			b.add_theme_font_size_override("font_size", 15)
			b.tooltip_text = ItemDB.describe(id)
			b.pressed.connect(func() -> void:
				Net.request("debug_add", {"item": id, "count": ItemDB.stack_size(id) if Input.is_key_pressed(KEY_SHIFT) else 1}))
			_grid.add_child(b)



## Pause menu: open the world to friends, show the invite codes and who's here.
class MultiplayerBox extends VBoxContainer:
	var _title: Label
	var _open: Button
	var _code_row: HBoxContainer
	var _code: Label
	var _lan_row: HBoxContainer
	var _lan: Label
	var _info: Label
	var _retry: Button
	var _who: Label

	func _ready() -> void:
		add_theme_constant_override("separation", 6)
		_title = UITheme.label("Multiplayer", 19, UITheme.INK)
		_title.add_theme_font_override("font", UITheme.BOLD_FONT)
		add_child(_title)
		_open = UITheme.button("Open to Friends", false, 340)
		_open.pressed.connect(func() -> void:
			Net.host()
			refresh())
		add_child(_open)
		_code = UITheme.label("", 30, UITheme.ACCENT, 0, true)
		_code_row = _copy_row("Invite code", _code)
		add_child(_code_row)
		_lan = UITheme.label("", 20, UITheme.INK)
		_lan_row = _copy_row("Same network", _lan)
		add_child(_lan_row)
		_info = UITheme.label("", 14, UITheme.INK_DIM)
		_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_info.custom_minimum_size = Vector2(340, 0)
		add_child(_info)
		_retry = UITheme.button("Try again", false, 160)
		_retry.custom_minimum_size = Vector2(160, 34)
		_retry.pressed.connect(func() -> void:
			Net.retry_relay()
			refresh())
		add_child(_retry)
		_who = UITheme.label("", 15, UITheme.INK)
		_who.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_who.custom_minimum_size = Vector2(340, 0)
		add_child(_who)
		Net.invite_ready.connect(refresh)
		Net.roster_changed.connect(refresh)
		Net.status_changed.connect(func(_t: String) -> void: refresh())

	func _copy_row(caption: String, value: Label) -> HBoxContainer:
		var v := VBoxContainer.new()
		v.add_theme_constant_override("separation", -2)
		v.add_child(UITheme.label(caption, 13, UITheme.INK_DIM))
		v.add_child(value)
		v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var copy := UITheme.button("Copy", false, 90)
		copy.custom_minimum_size = Vector2(90, 36)
		copy.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		copy.pressed.connect(func() -> void:
			DisplayServer.clipboard_set(value.text)
			copy.text = "Copied"
			get_tree().create_timer(1.2).timeout.connect(func() -> void:
				if is_instance_valid(copy):   # the panel may have closed in the meantime
					copy.text = "Copy"))
		return Menus._row([v, copy])

	func refresh() -> void:
		if not is_inside_tree():
			return
		_open.visible = not Net.is_online()
		_code_row.visible = Net.is_host() and Net.invite_code != ""
		_lan_row.visible = Net.is_host()
		_code.text = Net.invite_code
		_lan.text = Net.lan_code
		match "ok" if Net.relay_state == "ok" else ("working" if Net.relay_state == "working" and Net.upnp_state != "ok" else Net.upnp_state):
			"working": _info.text = "Setting up..."
			"ok": _info.text = "Give your friend the invite code. They enter it under Play with Friends."
			"failed":
				if Net.relay_state == "failed" and Net.relay_server() != "":
					# The usual cause: the matchmaking server is down or has moved (say so, rather than blame the router).
					_info.text = "Couldn't get an invite code: the matchmaking server (%s) %s. It's tried again every 30 seconds. Friends on your Wi-Fi can still use the same-network code." % [
						Net.relay_server(), "isn't answering" if Net.relay_error == "unreachable" else "didn't reply"]
				else:
					_info.text = "Your router didn't allow automatic setup, so the invite code isn't available. Friends on your Wi-Fi can use the same-network code. For internet play, forward UDP port %d to this computer, or both join a virtual LAN (Tailscale, ZeroTier, Radmin) and share that address." % Net.port
			_: _info.text = "Let up to %d friends join this world. Their characters are saved here." % (Net.MAX_PLAYERS - 1) if not Net.is_client() else ""
		_retry.visible = Net.is_host() and Net.relay_state == "failed" and Net.invite_code == ""
		var names: Array[String] = []
		for p: int in Net.players:
			names.append(String(Net.players[p].name))
		_who.text = ("Here: " + ", ".join(names)) if not names.is_empty() else ("Waiting for friends..." if Net.is_host() else "")


## Title screen: joining a friend's world, by code or from the games on this Wi-Fi. (Who you are to friends, your
## name and how you look, is on the Profile screen.)
class MultiplayerPanel extends Control:
	signal back_pressed
	signal profile_pressed

	var _code: LineEdit
	var _status: Label
	var _join: Button
	var _games: VBoxContainer
	var _who: Label

	func _ready() -> void:
		set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		Menus._dim(self, 0.25)
		var col := Menus._card(self, Vector2(640, 0), 8)
		col.add_child(UITheme.heading("Play with Friends", 38))
		col.add_child(UITheme.divider())
		# Who you'll be: your name, and where to change it (and how you look).
		_who = UITheme.label("", 17, UITheme.INK)
		_who.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_who.clip_text = true
		var edit := UITheme.button("Edit profile", false, 170)
		edit.pressed.connect(func() -> void: profile_pressed.emit())
		col.add_child(Menus._row([_who, edit]))
		col.add_child(Menus._spacer(2))
		var right := VBoxContainer.new()
		right.add_theme_constant_override("separation", 8)
		right.custom_minimum_size = Vector2(560, 0)
		col.add_child(right)
		right.add_child(UITheme.label("Join a friend: enter their invite code", 16, UITheme.INK_DIM))
		_code = LineEdit.new()
		_code.placeholder_text = "e.g. KQ7M-B3X"
		_code.text_submitted.connect(func(_t: String) -> void: _do_join())
		_join = UITheme.button("Join", true, 140)
		_join.pressed.connect(_do_join)
		_code.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		right.add_child(Menus._row([_code, _join]))
		right.add_child(Menus._spacer(4))
		right.add_child(UITheme.label("Games on this Wi-Fi", 16, UITheme.INK_DIM))
		_games = VBoxContainer.new()
		_games.add_theme_constant_override("separation", 6)
		right.add_child(_games)
		_status = UITheme.label("", 15, UITheme.ACCENT)
		_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_status.custom_minimum_size = Vector2(540, 0)
		right.add_child(_status)
		right.add_child(Menus._spacer(4))
		var host_note := UITheme.label("To host: start or load a world with \"Open to friends\" switched on, or open it from the pause menu at any time. You'll get a code to share. Friends see you as you look on your Profile.", 14, UITheme.INK_DIM)
		host_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		host_note.custom_minimum_size = Vector2(540, 0)
		right.add_child(host_note)
		col.add_child(UITheme.divider())
		var back := UITheme.button("Back", false, 160)
		back.pressed.connect(func() -> void:
			Net.stop_listening()
			if Net.is_client() or Net.joining:
				Net.stop()
			back_pressed.emit())
		col.add_child(Menus._row([back]))
		Net.status_changed.connect(func(t: String) -> void:
			_status.text = t
			_join.disabled = Net.is_client() or Net.joining)
		Net.games_changed.connect(_refresh_games)
		_refresh_games()

	func open() -> void:
		var pname := Settings.player_name.strip_edges()
		_who.text = "Playing as  %s" % (pname if pname != "" else "Wanderer")
		_status.text = ""
		_join.disabled = false
		Net.start_listening()
		_refresh_games()
		show()

	## Rebuild the list of games heard on the local network: one tap joins, no code needed.
	func _refresh_games() -> void:
		if not _games:
			return
		for c in _games.get_children():
			c.queue_free()
		var keys: Array = Net.found_games.keys()
		if keys.is_empty():
			var none := UITheme.label("No games found yet. Ask your friend to open their world to friends (pause menu > Open to Friends).", 14, UITheme.INK_DIM)
			none.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			none.custom_minimum_size = Vector2(360, 0)
			_games.add_child(none)
			return
		for ip: String in keys:
			var g: Dictionary = Net.found_games[ip]
			var row := HBoxContainer.new()
			row.add_theme_constant_override("separation", 10)
			var info := UITheme.label("%s  ·  %s" % [g.name, g.world], 17, UITheme.INK)
			info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			info.clip_text = true
			info.custom_minimum_size = Vector2(200, 0)
			row.add_child(info)
			var b := UITheme.button("Join", true, 110)
			b.custom_minimum_size = Vector2(110, 38)
			b.disabled = Net.is_online()
			var address := "%s:%d" % [ip, int(g.port)]
			b.pressed.connect(func() -> void:
				if Settings.player_name.strip_edges() == "":
					Settings.player_name = "Wanderer"
				b.disabled = true
				Net.join(address))
			row.add_child(b)
			_games.add_child(row)

	func _do_join() -> void:
		if _code.text.strip_edges() == "":
			_status.text = "Enter your friend's code first."
			return
		if Settings.player_name.strip_edges() == "":
			Settings.player_name = "Wanderer"
		_join.disabled = true
		if not Net.join(_code.text):
			_join.disabled = false




## Title screen: who you are to friends, your name and how you look (see Avatar), with you turning on a little stage
## as you choose. (Friends see you like this whether you host or join.)
class ProfilePanel extends Control:
	signal back_pressed

	var _name: LineEdit
	var _preview: AvatarPreview
	var _swatch_sets := {}    ## look key -> [Button]
	var _cyclers := {}        ## look key -> [Label, names]

	func _ready() -> void:
		set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		Menus._dim(self, 0.25)
		var col := Menus._card(self, Vector2(860, 0), 5)
		col.add_child(UITheme.heading("Profile", 38))
		col.add_child(UITheme.label("How your friends see you in their worlds, and in yours.", 16, UITheme.INK_DIM))
		col.add_child(UITheme.divider())
		var you := HBoxContainer.new()
		you.add_theme_constant_override("separation", 18)
		col.add_child(you)
		_preview = AvatarPreview.new(Vector2i(230, 330))
		you.add_child(_preview)
		var edit := VBoxContainer.new()
		edit.add_theme_constant_override("separation", 8)
		edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		edit.alignment = BoxContainer.ALIGNMENT_CENTER
		_name = LineEdit.new()
		_name.max_length = 20
		_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_name.placeholder_text = "Wanderer"
		_name.text_changed.connect(func(t: String) -> void:
			Settings.player_name = t.strip_edges()
			Settings.save_settings())
		edit.add_child(_line("Name", _name))
		edit.add_child(_line("Hair", _cycler("hair", Avatar.HAIR_STYLES)))
		edit.add_child(_line("Hat", _cycler("hat", Avatar.HATS)))
		edit.add_child(_line("Shirt", _swatches_for("shirt", Settings.PLAYER_COLORS)))
		edit.add_child(_line("Skin", _swatches_for("skin", Avatar.SKINS)))
		edit.add_child(_line("Hair colour", _swatches_for("hair_color", Avatar.HAIR_COLORS)))
		var dice := UITheme.button("Randomise", false, 160)
		dice.pressed.connect(func() -> void:
			var rng := RandomNumberGenerator.new()
			rng.randomize()
			Settings.player_look = Avatar.random(rng)
			Settings.player_color = int(Settings.player_look.shirt)
			Settings.save_settings()
			_refresh_look())
		edit.add_child(Menus._row([Menus._spacer(0, 114), dice]))
		you.add_child(edit)
		col.add_child(UITheme.divider())
		var back := UITheme.button("Back", false, 160)
		back.pressed.connect(func() -> void: back_pressed.emit())
		col.add_child(Menus._row([back]))

	func open() -> void:
		_name.text = Settings.player_name
		_refresh_look()
		show()

	## A row of the character editor: its name on the left, the control on the right.
	func _line(title: String, control: Control) -> HBoxContainer:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		var lab := UITheme.label(title, 16, UITheme.INK_DIM)
		lab.custom_minimum_size = Vector2(104, 0)
		row.add_child(lab)
		row.add_child(control)
		return row

	## Colour swatches for one part of your look; a tick on the one you've chosen.
	func _swatches_for(key: String, colors: Array) -> HBoxContainer:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 4)
		var list: Array = []
		for i in colors.size():
			var c: Color = colors[i]
			var b := Button.new()
			b.custom_minimum_size = Vector2(27, 27)
			b.focus_mode = Control.FOCUS_NONE
			var sb := UITheme.box(c, 14, Color(0.25, 0.19, 0.14, 0.55), 2, 0)   # (outlined: the pale ones show on the page)
			for st in ["normal", "hover", "pressed", "focus"]:
				b.add_theme_stylebox_override(st, sb)
			var ink := Color(0.1, 0.07, 0.05) if c.v > 0.62 else Color(1, 0.97, 0.9)
			b.add_theme_color_override("font_color", ink)
			b.add_theme_color_override("font_hover_color", ink)
			b.add_theme_color_override("font_pressed_color", ink)
			b.pressed.connect(func() -> void: _set_look(key, i))
			row.add_child(b)
			list.append(b)
		_swatch_sets[key] = list
		return row

	## A ◀ name ▶ chooser for one part of your look (hair style, hat).
	func _cycler(key: String, names: Array) -> HBoxContainer:
		var lab := UITheme.label("", 17, UITheme.INK)
		lab.custom_minimum_size = Vector2(150, 0)
		lab.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		var prev := UITheme.button("<", false, 46)
		var next := UITheme.button(">", false, 46)
		prev.pressed.connect(func() -> void: _set_look(key, posmod(int(Settings.look()[key]) - 1, names.size())))
		next.pressed.connect(func() -> void: _set_look(key, posmod(int(Settings.look()[key]) + 1, names.size())))
		_cyclers[key] = [lab, names]
		return Menus._row([prev, lab, next])

	func _set_look(key: String, value: int) -> void:
		var l := Settings.look()
		l[key] = value
		Settings.player_look = l
		Settings.player_color = int(l.shirt)
		Settings.save_settings()
		_refresh_look()

	## Ticks on the chosen swatches, the chosen names, and the figure turning in the preview.
	func _refresh_look() -> void:
		var l := Settings.look()
		for key: String in _swatch_sets:
			var list: Array = _swatch_sets[key]
			for i in list.size():
				(list[i] as Button).text = "✓" if i == int(l[key]) else ""
		for key: String in _cyclers:
			(_cyclers[key][0] as Label).text = String(_cyclers[key][1][int(l[key])])
		_preview.set_look(l)

## How to play: the controls (as the player has them bound) and the few things worth knowing to get going.
class HelpCard extends Control:
	const TIPS := [
		"Food and warmth run down over time. Eat, and keep near a fire at night and in the cold.",
		"Harvest bushes and plants by hand; swing a tool (or your fists) to chop, mine and break things.",
		"Your satchel shows what you can make by hand. Stand at a campfire, workbench or forge and use it to make more.",
		"Better tools come from better materials: stone, then a workbench, then a forge and metal.",
		"To build: hold a building plan and the building wheel key, place free blueprints, then build them up with a hammer.",
		"If you fall, your things stay where you dropped. It's marked on your map and compass.",
		"Caves hold ore and crystals, and they're dark: bring a torch.",
		"Crafting at a station is a little job for your hands: follow what it asks (flick, drag, stroke, circle). Clean work makes better things.",
		"Ruins are worth the walk: old temples, watchtowers, and vaults deep in the caves each hold a chest.",
		"Your journal has things to aim for once you've found your feet.",
	]

	func _ready() -> void:
		set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		mouse_filter = Control.MOUSE_FILTER_STOP
		Menus._dim(self)
		var card := Menus._card(self, Vector2(980, 0), 11)
		var title := UITheme.heading("How to Play", 40)
		title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		card.add_child(title)
		card.add_child(UITheme.divider())
		var cols := HBoxContainer.new()
		cols.add_theme_constant_override("separation", 36)
		card.add_child(cols)
		var keys := VBoxContainer.new()
		keys.custom_minimum_size = Vector2(360, 0)
		keys.add_theme_constant_override("separation", 3)
		cols.add_child(keys)
		keys.add_child(UITheme.label("Controls", 24, UITheme.ACCENT, 0, true))
		var progress_script := preload("res://scripts/gameplay/progress.gd")
		for entry: Array in Settings.ACTIONS:
			var action: String = entry[0]
			if action.begins_with("slot_") or action.begins_with("debug") or action == "toggle_debug":
				continue
			var row := HBoxContainer.new()
			var l := UITheme.label(entry[1], 17, UITheme.INK)
			l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			row.add_child(l)
			var k := UITheme.label(progress_script.key_name(action), 17, UITheme.INK)
			k.add_theme_font_override("font", UITheme.BOLD_FONT)
			row.add_child(k)
			keys.add_child(row)
		var hot := HBoxContainer.new()
		var hl := UITheme.label("Hotbar", 17, UITheme.INK)
		hl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		hot.add_child(hl)
		var hk := UITheme.label("1 - 8, mouse wheel", 17, UITheme.INK)
		hk.add_theme_font_override("font", UITheme.BOLD_FONT)
		hot.add_child(hk)
		keys.add_child(hot)
		var tips := VBoxContainer.new()
		tips.custom_minimum_size = Vector2(500, 0)
		tips.add_theme_constant_override("separation", 8)
		cols.add_child(tips)
		tips.add_child(UITheme.label("Getting by", 24, UITheme.ACCENT, 0, true))
		for t: String in TIPS:
			var l := UITheme.label("•  " + t, 17, UITheme.INK)
			l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			l.custom_minimum_size = Vector2(500, 0)
			tips.add_child(l)
		card.add_child(UITheme.divider())
		var back := UITheme.button("Back", true, 260)
		back.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		back.pressed.connect(queue_free)
		card.add_child(back)
