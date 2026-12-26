extends RefCounted
## What each weapon is before anybody takes it up, as the rules of the world tell it
## (WorldPort.weapons): how big and how hard to swing it is, where its weight and what strikes lie, and
## whether it takes both hands. It follows the definitions the world reads, wherever those are.
## Nothing here is worked out from an item's name.

const WorldPort := preload("res://explore/world_port.gd")

static var _weapons := {}
static var _under := ""
## What was already told of in the log.
static var _unknown := {}


static func _all() -> Dictionary:
	if _under != WorldPort.content_root:
		_under = WorldPort.content_root
		_weapons = WorldPort.weapons()
		_unknown.clear()
	return _weapons


static func has_weapon(id: String) -> bool:
	return _all().has(id)


## All weapons, in the order of their definitions.
static func weapon_ids() -> Array[String]:
	var out: Array[String] = []
	out.assign(_all().keys())
	return out


## How hard `id` is to swing, made of `material`, beside the least that takes both hands, which is 1.
## "" is a material that nobody has told of: then it weighs what it is defined with.
static func load_of(id: String, material := "") -> float:
	if not has_weapon(id):
		return 0.0
	var loads: Dictionary = _all()[id].loads
	if not loads.has(material):
		if not _unknown.has(material):
			_unknown[material] = true
			push_error("item_defs: no material \"%s\"" % material)
		return loads[""]
	return loads[material]


## Whether it is held in both hands.
static func takes_both_hands(id: String) -> bool:
	return has_weapon(id) and _all()[id].both_hands


## Whether what strikes cuts, and whether it is made to be thrust.
static func is_edge(id: String) -> bool:
	return has_weapon(id) and _all()[id].edge


static func is_point(id: String) -> bool:
	return has_weapon(id) and _all()[id].point


## How much of the edge or head lands at once [m].
static func striking_width_m(id: String) -> float:
	return _all()[id].width_mm / 1000.0 if has_weapon(id) else 0.0


## How far from the hand all of its weight would lie to be as hard to swing [m].
static func swing_radius_m(id: String) -> float:
	return _metres(_all()[id].radius) if has_weapon(id) else 0.0


## How far from the hand the middle of what strikes is [m].
static func strikes_at_m(id: String) -> float:
	return _metres(_all()[id].strikes_at) if has_weapon(id) else 0.0


## Its width, height and thickness [m], whole or broken.
static func size_m(id: String, broken := false) -> Vector3:
	if not has_weapon(id):
		return Vector3.ZERO
	var size: Vector3i = _all()[id].broken_size if broken else _all()[id].size
	return Vector3(size) / GocchaExplore.UNITS_PER_TILE


static func _metres(units: int) -> float:
	return float(units) / GocchaExplore.UNITS_PER_TILE
