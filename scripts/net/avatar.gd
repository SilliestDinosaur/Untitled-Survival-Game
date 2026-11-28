class_name Avatar
extends RefCounted
## How a player looks to everyone else, and the models for it: a friendly floating figure (a rounded torso in their
## shirt colour, a head with a painted face), with the skin, hair style and colour, and hat or accessory they chose
## (see the Profile screen). A look is a Dictionary of palette indices:
##   {shirt (Settings.PLAYER_COLORS), skin, hair, hair_color, hat}
## Used for the other players in a game (RemotePlayer) and the preview on the menu.

const SKINS := [Color(0.98, 0.86, 0.74), Color(0.96, 0.8, 0.66), Color(0.9, 0.7, 0.54), Color(0.86, 0.66, 0.5),
	Color(0.74, 0.54, 0.38), Color(0.68, 0.48, 0.34), Color(0.56, 0.38, 0.26), Color(0.42, 0.28, 0.2)]
const HAIR_COLORS := [Color(0.12, 0.09, 0.08), Color(0.24, 0.16, 0.11), Color(0.42, 0.27, 0.15), Color(0.56, 0.3, 0.14),
	Color(0.72, 0.38, 0.16), Color(0.86, 0.7, 0.42), Color(0.94, 0.88, 0.7), Color(0.62, 0.62, 0.64),
	Color(0.3, 0.46, 0.82), Color(0.86, 0.42, 0.62), Color(0.36, 0.66, 0.42), Color(0.56, 0.36, 0.78)]
const HAIR_STYLES := ["Short", "Long", "Ponytail", "Bald"]
const HATS := ["None", "Straw hat", "Beanie", "Cap"]
## The lists a look's indices meant before (looks saved or sent without "v": 2): matched by name, else the first.
const OLD_HAIR_STYLES := ["Short", "Long", "Ponytail", "Bun", "Spiky", "Mohawk", "Curly", "Bald"]
const OLD_HATS := ["None", "Straw hat", "Beanie", "Headband", "Bandana", "Flower", "Cap", "Feather"]
const LOOK_V := 2


## A look made whole and safe: every index there and in range (it may come from the network or an old settings file).
static func clean(look: Variant, fallback_shirt := 0) -> Dictionary:
	var l: Dictionary = look if look is Dictionary else {}
	if not l.is_empty() and int(l.get("v", 1)) < LOOK_V:
		l = l.duplicate()
		l.hair = maxi(HAIR_STYLES.find(OLD_HAIR_STYLES[posmod(int(l.get("hair", 0)), OLD_HAIR_STYLES.size())]), 0)
		l.hat = maxi(HATS.find(OLD_HATS[posmod(int(l.get("hat", 0)), OLD_HATS.size())]), 0)
	var pick := func(key: String, n: int, def: int) -> int: return posmod(int(l.get(key, def)), n)
	return {"shirt": pick.call("shirt", Settings.PLAYER_COLORS.size(), fallback_shirt), "skin": pick.call("skin", SKINS.size(), 1),
		"hair": pick.call("hair", HAIR_STYLES.size(), 0), "hair_color": pick.call("hair_color", HAIR_COLORS.size(), 1),
		"hat": pick.call("hat", HATS.size(), 0), "v": LOOK_V}


## A random look (a fresh player's, or the Randomise button).
static func random(rng: RandomNumberGenerator) -> Dictionary:
	return {"shirt": rng.randi() % Settings.PLAYER_COLORS.size(), "skin": rng.randi() % SKINS.size(),
		"hair": rng.randi() % HAIR_STYLES.size(), "hair_color": rng.randi() % 8,   # (natural colours, mostly)
		"hat": 0 if rng.randf() < 0.5 else rng.randi() % HATS.size(), "v": LOOK_V}


## A rounded torso: wide shoulders tapering to the waist, with a collar and a belt line.
static func torso_mesh(color: Color, mat: Material) -> ArrayMesh:
	var k := MeshKit.new(7)
	var path := []
	var radii := []
	var profile := [0.17, 0.25, 0.28, 0.29, 0.3, 0.31, 0.3, 0.26, 0.16]
	for i in profile.size():
		var t := float(i) / (profile.size() - 1)
		path.append(Vector3(0, 0.55 + t * 0.8, 0))
		radii.append(profile[i])
	var dark := color.darkened(0.25)
	var light := color.lightened(0.12)
	var shirt := func(t: float, a: float) -> Color:
		if t < 0.13:
			return dark            # belt / hem
		if t > 0.88:
			return light           # collar
		return color.lightened(0.05) if a > PI * 0.6 and a < PI * 1.4 else color
	var oval := func(_t: float, _a: float) -> Vector2: return Vector2(1.0, 0.72)
	k.loft(path, radii, 20, color, shirt, oval, true, true)
	return k.commit(mat)


## The head (its middle at the origin, facing -z): skin, painted eyes and a smile, hair in its style, and the hat.
static func head_mesh(look: Dictionary, mat: Material) -> ArrayMesh:
	var l := clean(look)
	var skin: Color = SKINS[l.skin]
	var hair: Color = HAIR_COLORS[l.hair_color]
	var shirt: Color = Settings.PLAYER_COLORS[l.shirt]
	var k := MeshKit.new(9)
	k.add_primitive(MeshKit.sphere(0.26, 22, 16), Transform3D(Basis.from_scale(Vector3(1.0, 1.06, 0.98)), Vector3.ZERO), skin, 0.0, 0.03)
	var eye := Color(0.12, 0.09, 0.08)
	for side in [-1.0, 1.0]:
		k.add_primitive(MeshKit.sphere(0.042, 10, 7), Transform3D(Basis.from_scale(Vector3(0.8, 1.25, 0.5)), Vector3(side * 0.09, 0.04, -0.243)), eye, 0.0, 0.0)
		k.add_primitive(MeshKit.sphere(0.013, 6, 4), Transform3D(Basis(), Vector3(side * 0.09 + 0.012, 0.065, -0.262)), Color(1, 1, 1), 0.0, 0.0)
	var smile := []
	var sr := []
	for i in 7:
		var t := (i / 6.0 - 0.5) * 1.4
		smile.append(Vector3(sin(t) * 0.085, -0.075 - cos(t) * 0.025 + 0.025, -0.247 + absf(t) * 0.015))
		sr.append(0.011)
	k.loft(smile, sr, 6, eye.lightened(0.15), Callable(), Callable(), true, true)
	_hair(k, int(l.hair), hair, int(l.hat) != 0)
	_hat(k, int(l.hat), shirt)
	return k.commit(mat)


# --- Hair and hats: every style fits under every hat ---------------------------------------------------------------
# The head is an egg 0.26 across, 0.276 up and 0.255 deep round the origin (its face toward -z). A hat is a shell spun
# round the vertical axis (see MeshKit.lathe), open underneath: a flat ring at its rim (`rim`: its height, and the
# inner radius of the ring), then up its side and over. Hair under a hat is tucked: a closer cap, tilted so it shows
# at the temples and the nape but stays inside the hat, and whatever hangs down (long hair, a ponytail) starts below
# the rim. tests/avatar_test.gd checks every pairing: nothing of the head or the hair may cross a hat's rim ring or
# stand outside its shell above the rim.

const HEAD := Vector3(0.26, 0.2756, 0.2548)


## A hat's shape, in its own frame: {rim: Vector2(inner radius, height), room: [Vector2(radius, height)] from the rim
## up (how far out from the axis the hair may come at each height, just inside the shell), outer: the lathe profile
## it's spun from, xf: where that frame sits on the head (tipped back, so it sits lower behind than over the brow)}.
static func hat_shape(hat: int) -> Dictionary:
	match HATS[hat]:
		"Straw hat":
			var outer := [Vector2(0.262, 0.15), Vector2(0.45, 0.15), Vector2(0.456, 0.167), Vector2(0.285, 0.18), Vector2(0.266, 0.19),
				Vector2(0.264, 0.236), Vector2(0.2635, 0.24), Vector2(0.258, 0.3), Vector2(0.228, 0.356), Vector2(0.16, 0.374), Vector2(0.0, 0.38)]
			return {"rim": Vector2(0.262, 0.15), "outer": outer, "xf": Transform3D(Basis(Vector3.RIGHT, 0.12), Vector3(0, -0.02, 0)),
				"room": [Vector2(0.262, 0.15), Vector2(0.262, 0.19), Vector2(0.254, 0.3), Vector2(0.222, 0.352), Vector2(0.15, 0.368), Vector2(0.0, 0.372)]}
		"Beanie":
			var outer := [Vector2(0.266, 0.112), Vector2(0.298, 0.112), Vector2(0.3, 0.19), Vector2(0.282, 0.2)]
			var room := [Vector2(0.266, 0.112), Vector2(0.29, 0.13), Vector2(0.29, 0.19)]
			for i in range(1, 9):
				var a := PI * 0.5 * i / 8.0
				outer.append(Vector2(0.282 * cos(a), 0.2 + 0.15 * sin(a)))
				room.append(Vector2(0.27 * cos(a), 0.2 + 0.138 * sin(a)))
			return {"rim": Vector2(0.266, 0.112), "outer": outer, "room": room, "xf": Transform3D(Basis(Vector3.RIGHT, 0.18), Vector3(0, -0.046, 0))}
		"Cap":
			var outer := [Vector2(0.258, 0.115), Vector2(0.278, 0.115)]
			var room := [Vector2(0.258, 0.115)]
			for i in range(1, 9):
				var a := PI * 0.5 * i / 8.0
				outer.append(Vector2(0.278 * cos(a), 0.115 + 0.235 * sin(a)))
				room.append(Vector2(0.268 * cos(a), 0.115 + 0.225 * sin(a)))
			return {"rim": Vector2(0.258, 0.115), "outer": outer, "room": room, "xf": Transform3D(Basis(Vector3.RIGHT, 0.14), Vector3(0, -0.035, 0))}
	return {}


## The cap of hair over the crown: full and round bare-headed; under a hat, tucked close (tilted back, so it shows at
## the temples and the nape but not over the brow).
static func _cap(k: MeshKit, hair: Color, tucked: bool) -> void:
	if tucked:
		k.add_primitive(MeshKit.sphere(1.0, 18, 12), Transform3D(Basis(Vector3.RIGHT, 0.3).scaled(Vector3(0.246, 0.2, 0.243)), Vector3(0, 0.07, 0.006)), hair, 0.0, 0.05)
	else:
		k.add_primitive(MeshKit.sphere(0.265, 16, 10), Transform3D(Basis.from_scale(Vector3(1.03, 0.6, 1.0)), Vector3(0, 0.125, 0.025)), hair, 0.03, 0.05)


static func _hair(k: MeshKit, style: int, hair: Color, hatted: bool) -> void:
	match HAIR_STYLES[style]:
		"Short":
			_cap(k, hair, hatted)
		"Long":   # the cap, and hair falling to the shoulders behind and at the sides
			_cap(k, hair, hatted)
			if hatted:   # (from under the rim)
				k.add_primitive(MeshKit.sphere(1.0, 14, 10), Transform3D(Basis.from_scale(Vector3(0.25, 0.26, 0.16)), Vector3(0, -0.13, 0.11)), hair, 0.0, 0.05)
			else:
				k.add_primitive(MeshKit.sphere(0.25, 14, 10), Transform3D(Basis.from_scale(Vector3(1.04, 1.25, 0.6)), Vector3(0, -0.06, 0.14)), hair, 0.02, 0.05)
			for side in [-1.0, 1.0]:
				k.add_primitive(MeshKit.sphere(1.0, 10, 8), Transform3D(Basis.from_scale(Vector3(0.06, 0.17, 0.09)), Vector3(side * 0.232, -0.1, 0.03)), hair, 0.0, 0.05)
		"Ponytail":   # tied low at the nape (so it hangs clear of any hat)
			_cap(k, hair, hatted)
			k.loft([Vector3(0, -0.06, 0.2), Vector3(0, -0.09, 0.29), Vector3(0, -0.21, 0.32), Vector3(0, -0.36, 0.28)], [0.065, 0.075, 0.06, 0.025], 10, hair)
			k.add_primitive(MeshKit.cylinder(0.052, 0.052, 0.04, 10), Transform3D(Basis(Vector3.RIGHT, 1.2), Vector3(0, -0.075, 0.262)), hair.darkened(0.4), 0.0, 0.0)
		_:   # Bald
			pass


static func _hat(k: MeshKit, hat: int, shirt: Color) -> void:
	var shape := hat_shape(hat)
	if shape.is_empty():
		return
	var outer: Array = shape.outer
	var xf: Transform3D = shape.xf
	match HATS[hat]:
		"Straw hat":
			var straw := Color(0.86, 0.74, 0.46)
			var band := shirt.darkened(0.2)
			var n := outer.size() - 1.0
			k.lathe(outer, 28, straw, func(t: float, a: float) -> Color:
				if t > 3.5 / n and t < 5.5 / n:
					return band   # the band round the crown, just over the brim
				return straw.darkened(0.06) if int(floor(a / TAU * 36.0)) % 2 == 0 else straw, xf)
		"Beanie":
			var cuff := shirt.darkened(0.15)
			k.lathe(outer, 24, shirt, func(t: float, a: float) -> Color:
				if t < 0.25:
					return cuff
				return shirt.lightened(0.04) if int(floor(a / TAU * 20.0)) % 2 == 0 else shirt, xf)   # (ribbed)
			k.add_primitive(MeshKit.sphere(0.06, 10, 7), xf * Transform3D(Basis(), Vector3(0, 0.39, 0)), shirt.lightened(0.3), 0.04, 0.0)
		"Cap":
			k.lathe(outer, 24, shirt, func(_t: float, a: float) -> Color:
				return shirt.darkened(0.06) if int(floor(a / TAU * 6.0 + 0.5)) % 2 == 0 else shirt, xf)   # (panels)
			k.add_primitive(MeshKit.sphere(0.025, 8, 6), xf * Transform3D(Basis(), Vector3(0, 0.35, 0)), shirt.darkened(0.2), 0.0, 0.0)
			# The peak: a flat curve out over the brow from the front of the rim.
			var peak := PackedVector2Array()
			for i in 13:
				var a := lerpf(-1.25, 1.25, i / 12.0)
				peak.append(Vector2(sin(a) * 0.262, -cos(a) * 0.262))
			for i in 13:
				var a := lerpf(1.25, -1.25, i / 12.0)
				peak.append(Vector2(sin(a) * 0.3, -cos(a) * 0.3 - 0.2 * cos(a * 1.2)))
			k.extrude(peak, xf * Transform3D(Basis(Vector3.RIGHT, PI * 0.5 + 0.12), Vector3(0, 0.125, 0)), 0.018, 0.006, shirt.darkened(0.2), shirt.darkened(0.1))
