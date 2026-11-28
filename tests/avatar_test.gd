extends SceneTree
## Every hair style under every hat (see Avatar): nothing of the head or the hair may cross a hat's rim ring, stand
## outside its shell above the rim, or poke into the cap's peak. Also: old looks (saved before the lists were cut
## down) come back as the nearest style and hat.

var _fails := 0


func _check(ok: bool, what: String) -> void:
	if not ok:
		_fails += 1
		print("  FAIL ", what)


## How far out from the axis the hair may come at height y under this hat (-1: above the hat altogether).
static func _room_at(room: Array, y: float) -> float:
	for i in range(1, room.size()):
		var a: Vector2 = room[i - 1]
		var b: Vector2 = room[i]
		if y >= a.y and y <= b.y:
			return lerpf(a.x, b.x, (y - a.y) / maxf(b.y - a.y, 1e-6))
	return -1.0


func _initialize() -> void:
	for hat in range(1, Avatar.HATS.size()):
		var shape := Avatar.hat_shape(hat)
		var rim: Vector2 = shape.rim
		for style in Avatar.HAIR_STYLES.size():
			var k := MeshKit.new(9)
			k.add_primitive(MeshKit.sphere(0.26, 22, 16), Transform3D(Basis.from_scale(Vector3(1.0, 1.06, 0.98)), Vector3.ZERO), Color.WHITE, 0.0, 0.0)
			Avatar._hair(k, style, Color.BLACK, true)
			var v := k.verts.duplicate()
			var to_hat: Transform3D = (shape.xf as Transform3D).affine_inverse()   # (the checks are in the hat's own frame)
			for i in v.size():
				v[i] = to_hat * v[i]
			var name := "%s under %s" % [Avatar.HAIR_STYLES[style], Avatar.HATS[hat]]
			var peak: Array = []   # the cap's peak: the points of the hat out beyond its crown
			if Avatar.HATS[hat] == "Cap":
				var hk := MeshKit.new(1)
				Avatar._hat(hk, hat, Color.RED)
				for q in hk.verts:
					q = to_hat * q
					if q.z < -0.29:
						peak.append(q)
			_check(Avatar.HATS[hat] != "Cap" or peak.size() > 20, "the cap's peak is found (for the check under it)")
			var worst_rim := 0.0
			var worst_room := 0.0
			var in_peak := 0
			for t in range(0, v.size() - 2, 3):
				for e in 3:
					var a := v[t + e]
					var b := v[t + (e + 1) % 3]
					if (a.y - rim.y) * (b.y - rim.y) < 0.0:   # this edge crosses the rim's plane
						var p := a.lerp(b, (rim.y - a.y) / (b.y - a.y))
						worst_rim = maxf(worst_rim, Vector2(p.x, p.z).length() - (rim.x - 0.004))
			for p in v:
				if p.y > rim.y:
					var r := _room_at(shape.room, p.y)
					worst_room = maxf(worst_room, Vector2(p.x, p.z).length() - r if r >= 0.0 else 1.0)
				# Under the cap's peak (beyond the crown, out over the brow): below its underside, with room to spare.
				if Avatar.HATS[hat] == "Cap" and p.z < -0.26:
					for q in peak:
						if Vector2(q.x - p.x, q.z - p.z).length() < 0.03 and p.y > q.y - 0.006:
							in_peak += 1
							break
			_check(worst_rim <= 0.0, "%s: crosses the rim ring by %.3f m" % [name, worst_rim])
			_check(worst_room <= 0.0, "%s: stands %.3f m outside the hat" % [name, worst_room])
			_check(in_peak == 0, "%s: %d points in the cap's peak" % [name, in_peak])
			print("%-22s rim %+.3f  shell %+.3f" % [name, worst_rim, worst_room])
	# Old looks: matched by name.
	var old := Avatar.clean({"hair": 7, "hat": 6, "skin": 2})   # Bald, Cap (in the old lists)
	_check(Avatar.HAIR_STYLES[old.hair] == "Bald" and Avatar.HATS[old.hat] == "Cap", "an old look keeps its bald head and cap")
	var gone := Avatar.clean({"hair": 4, "hat": 7})   # Spiky, Feather: no longer offered
	_check(gone.hair == 0 and gone.hat == 0, "an old look with a style that's gone falls back to the first")
	var again := Avatar.clean(old)
	_check(again.hair == old.hair and again.hat == old.hat, "a cleaned look stays as it is")
	print("RESULT: ", "PASS" if _fails == 0 else "FAIL (%d)" % _fails)
	quit()
