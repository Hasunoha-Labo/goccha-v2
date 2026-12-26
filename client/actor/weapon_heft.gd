extends RefCounted
## How hard a weapon is to swing and where its weight lies. How hard it is as a whole and where its
## weight lies the rules of the world tell (item_defs.gd); here that is only fitted to what is drawn of
## it, such as the stump of a broken one. The look and sound of a blow follow from these properties and
## from what strikes (weapon_parts.gd), never from the weapon's name.

const ItemDefs := preload("res://actor/item_defs.gd")

## Radius of gyration of a uniform rod about its grip, relative to its length above the hand
## (1 / sqrt(3)): a head on a haft has more of its weight further out than this, a blade has less.
const UNIFORM_RATIO := 0.5773502691896257
## Centre-of-mass ratio to radius of gyration for a uniform rod (sqrt(3) / 2).
const BALANCE_RATIO := 0.8660254037844386

## How hard it is to swing beside the least that takes both hands, which is 1.
var swing_load := 0.0
## How far from the hand all of its weight would lie to be as hard to swing [m].
var radius := 0.0
## How far beyond the hand its weight has its middle [m].
var balance := 0.0
## What there is of it beyond the hand and behind it [m].
var above := 0.0
var below := 0.0
## Twice how far it stands out from its haft to the side it stands out furthest [m].
var breadth := 0.0


## Built directly from physical properties, for any real or generated weapon.
static func of_properties(own_load: float, radius_m: float, above_m: float, below_m: float, breadth_m: float) -> RefCounted:
	var out := new()
	out.swing_load = maxf(own_load, 0.0)
	out.above = maxf(above_m, 0.0)
	out.below = maxf(below_m, 0.0)
	out.breadth = maxf(breadth_m, 0.0)
	out.radius = maxf(radius_m, 0.0)
	out.balance = minf(out.radius * BALANCE_RATIO, out.above) if out.swing_load > 0.0 else 0.0
	return out


## From the item's definition alone, without needing a mesh.
static func of_key(key: String, material := "", grip_y := -1.0, broken := false) -> RefCounted:
	if not ItemDefs.has_weapon(key):
		return none()
	var full := ItemDefs.size_m(key, false)
	var shown := ItemDefs.size_m(key, broken)
	var g := grip_y if grip_y >= 0.0 else clampf(minf(full.y * 0.2, maxf(full.y - ItemDefs.strikes_at_m(key), 0.0)), 0.0, full.y)
	return _fitted(key, material, shown.y / full.y if broken else 1.0, maxf(shown.y - g, 0.0), maxf(g, 0.0), shown.x)


## From the item's definition together with the held mesh's bounds about `grip`. A whole one is as hard
## to swing as the rules say; a stump or a resized mesh is so by the length that is left.
static func of_item(key: String, material: String, broken: bool, mesh: Mesh, grip: Vector3) -> RefCounted:
	if mesh == null:
		return of_key(key, material, grip.y, broken)
	if not ItemDefs.has_weapon(key):
		return none()
	var box := mesh.get_aabb()
	var above_m := maxf(box.end.y - grip.y, 0.0)
	var below_m := maxf(grip.y - box.position.y, 0.0)
	var breadth_m := 2.0 * maxf(absf(box.position.x), absf(box.end.x))
	var full_h := ItemDefs.size_m(key, false).y
	var resized := broken or absf(box.size.y - full_h) > 0.02 * full_h
	return _fitted(key, material, maxf(box.size.y / full_h, 0.05) if resized else 1.0, above_m, below_m, breadth_m)


## With `share` of its length left it has as much of its weight, that much closer to the hand and never
## beyond its ends. The load goes with the weight and the square of the radius.
static func _fitted(key: String, material: String, share: float, above_m: float, below_m: float, breadth_m: float) -> RefCounted:
	var whole := ItemDefs.swing_radius_m(key)
	var own := ItemDefs.load_of(key, material)
	if share == 1.0:
		return of_properties(own, whole, above_m, below_m, breadth_m)
	var left := minf(whole * share, maxf(above_m, below_m))
	return of_properties(own * share * (left / whole) ** 2, left, above_m, below_m, breadth_m)


## An empty hand.
static func none() -> RefCounted:
	return new()


## 0 for nothing at all, a half for the least that takes both hands, towards 1 for what is ever harder
## to swing.
func heft() -> float:
	return swing_load / (swing_load + 1.0)


## Whether what strikes is a head on a haft, which falls by itself, and not a blade.
func is_top_heavy() -> bool:
	return above > 0.0 and radius > above * UNIFORM_RATIO
