extends RefCounted
## The parts of a weapon that strike and where it is gripped, as drawn (tools/art/weapons.py ->
## weapon_parts.json) or derived from its item definition (item_defs.gd) when no model exists yet.
## The first part is what the weapon is made for. A blow brings one of them to bear (attack_beat.gd),
## and that one looks the way it goes.

const HandHold := preload("res://actor/hand_hold.gd")
const ItemDefs := preload("res://actor/item_defs.gd")
const DATA := "res://assets/weapon_parts.json"
## A part this much shorter is still there: a model's cells and its outline differ by less [m].
const CELL := 1.0 / 128.0
## How far apart two hands hold what is known by its definition alone [m].
const TWO_HAND_SPREAD := 15.0 / 128.0


class Part:
	## "edge", "point" or "face".
	var kind := ""
	## From where to where it is on the model [m].
	var start := Vector3.ZERO
	var stop := Vector3.ZERO
	## Which way it looks there; zero for what strikes with whichever side goes ahead.
	var looks := Vector3.ZERO

	func middle() -> Vector3:
		return (start + stop) * 0.5

	## Whether it looks along the weapon, as what is thrust does, and not to a side.
	func is_ahead() -> bool:
		return looks.y > absf(looks.x)


static var _told := {}
static var _things := {}


## Whether `key` tells where it is gripped and what of it strikes (authored or defined as a weapon).
static func has(key: String) -> bool:
	return _all().has(key) or ItemDefs.has_weapon(key)


## How `key` is held: primary grip, optional second grip, haft and front axes.
static func thing(key: String) -> HandHold.Thing:
	_all()
	if _things.has(key):
		return _things[key]
	if ItemDefs.has_weapon(key):
		return _thing_from_def(key)
	return HandHold.Thing.new()


## Where the middle of the primary hand holds `key` in its model's frame [m].
static func grip(key: String) -> Vector3:
	return thing(key).grip


## Whole striking parts of `key` (authored or derived from its item definition).
static func raw_parts(key: String) -> Array[Part]:
	if _all().has(key):
		var out: Array[Part] = []
		for p: Part in _all()[key]:
			out.append(p)
		return out
	if ItemDefs.has_weapon(key):
		return _parts_from_def(key)
	return []


## What strikes of `key`, shown as `mesh`: a broken weapon has lost what was beyond its break, and with
## nothing left it strikes with its stump.
static func of(key: String, mesh: Mesh) -> Array[Part]:
	var top := mesh.get_aabb().end.y
	var out: Array[Part] = []
	for whole: Part in raw_parts(key):
		if whole.start.y > (top + CELL if whole.start == whole.stop else top - CELL):
			continue
		var part := made(whole.kind, whole.start, whole.stop, whole.looks)
		if part.stop.y > top + CELL:
			part.stop = part.start.lerp(part.stop, (top - part.start.y) / (part.stop.y - part.start.y))
		out.append(part)
	if out.is_empty():
		out.append(made("face", Vector3(0.0, top, 0.0), Vector3(0.0, top, 0.0), Vector3.ZERO))
	return out


static func made(kind: String, start: Vector3, stop: Vector3, looks: Vector3) -> Part:
	var out := Part.new()
	out.kind = kind
	out.start = start
	out.stop = stop
	out.looks = looks
	return out


static func keys() -> Array:
	return _all().keys()


## A bare fist strikes with its knuckles, ahead of what it would hold.
static func fist() -> Array[Part]:
	return [made("face", Vector3.ZERO, Vector3.ZERO, Vector3.UP)]


## Those a blow may lead with that goes `ahead`, or to a side: all of the kind of the first that looks so.
static func leading(parts: Array[Part], ahead: bool) -> Array[Part]:
	var fit := parts.filter(func(part: Part) -> bool: return part.is_ahead() == ahead)
	if fit.is_empty():
		return []
	return fit.filter(func(part: Part) -> bool: return part.kind == fit[0].kind)


## Where a weapon that exists only as a definition is gripped, from its length and where it strikes. The
## rules say whether it takes both hands.
static func _thing_from_def(key: String) -> HandHold.Thing:
	var size := ItemDefs.size_m(key, false)
	var height := size.y
	var strikes_at := ItemDefs.strikes_at_m(key)
	var out := HandHold.Thing.new()
	if ItemDefs.takes_both_hands(key):
		var gy := clampf(minf(height * 0.30, height - strikes_at * 0.7), 0.19, maxf(height - 0.15, 0.19))
		out.grip = Vector3(0.0, gy, 0.0)
		out.has_other = true
		out.other_grip = Vector3(0.0, maxf(gy - TWO_HAND_SPREAD, 0.06), 0.0)
	else:
		var gy := clampf(minf(height * 0.20, maxf(height - strikes_at, 0.05)), 0.05, maxf(height * 0.35, 0.05))
		out.grip = Vector3(0.0, gy, 0.0)
	return out


## Striking parts derived solely from an item definition's size, striking distance and form.
static func _parts_from_def(key: String) -> Array[Part]:
	var size := ItemDefs.size_m(key, false)
	var form_w := ItemDefs.striking_width_m(key)
	var grip_y := _thing_from_def(key).grip.y
	var height := size.y
	var strike_mid := clampf(grip_y + ItemDefs.strikes_at_m(key), grip_y + 0.05, height)
	var half_span := minf(form_w * 0.5, minf(height - strike_mid, strike_mid - grip_y) * 0.9)
	var y0 := maxf(grip_y + 0.04, strike_mid - maxf(half_span, 0.02))
	var y1 := minf(height, strike_mid + maxf(half_span, 0.02))
	var x_side := maxf(size.x * 0.5, 0.015)
	var out: Array[Part] = []
	if ItemDefs.is_point(key):
		out.append(made("point", Vector3(0.0, height, 0.0), Vector3(0.0, height, 0.0), Vector3.UP))
		out.append(made("edge", Vector3(x_side, y0, 0.0), Vector3(x_side, y1, 0.0), Vector3.RIGHT))
		out.append(made("edge", Vector3(-x_side, y0, 0.0), Vector3(-x_side, y1, 0.0), Vector3.LEFT))
	elif ItemDefs.is_edge(key):
		out.append(made("edge", Vector3(x_side, y0, 0.0), Vector3(x_side, y1, 0.0), Vector3.RIGHT))
		if size.x <= size.z * 4.5 or form_w >= 0.14:
			out.append(made("edge", Vector3(-x_side, y0, 0.0), Vector3(-x_side, y1, 0.0), Vector3.LEFT))
		out.append(made("point", Vector3(0.0, height, 0.0), Vector3(0.0, height, 0.0), Vector3.UP))
	elif size.x > size.z * 1.4:
		out.append(made("face", Vector3(x_side, y0, 0.0), Vector3(x_side, y1, 0.0), Vector3.RIGHT))
		out.append(made("face", Vector3(-x_side, y0, 0.0), Vector3(-x_side, y1, 0.0), Vector3.LEFT))
	else:
		out.append(made("face", Vector3(0.0, y0, 0.0), Vector3(0.0, y1, 0.0), Vector3.ZERO))
	return out


static func _all() -> Dictionary:
	if _told.is_empty():
		var read: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(DATA))
		for key: String in read:
			var entry: Dictionary = read[key]
			var item := HandHold.Thing.new()
			item.grip = _vec3(entry.grip)
			item.along = _vec3(entry.get("along", [0.0, 1.0, 0.0])).normalized()
			item.ahead = _vec3(entry.get("ahead", [1.0, 0.0, 0.0])).normalized()
			if entry.get("other_grip") != null:
				item.has_other = true
				item.other_grip = _vec3(entry.other_grip)
			_things[key] = item
			_told[key] = entry.parts.map(func(row: Dictionary) -> Part:
				var looks: Variant = row.looks
				return made(row.kind, _at(row.start), _at(row.stop), Vector3.ZERO if looks == null else _at(looks).normalized()))
	return _told


static func _vec3(triple: Array) -> Vector3:
	return Vector3(triple[0], triple[1], triple[2])


static func _at(pair: Array) -> Vector3:
	return Vector3(pair[0], pair[1], 0.0)
