extends RefCounted
## The one place the HUD and the bag read the controlled character's own condition from an
## observation. Each part stands alone and is null unless the world published it whole:
##
## - health: `hp` and `max_hp` on the observer's own row of `objects.combatants`, the row whose
##   `observed_id` is the integer 0. Another row, a row sent twice, values of another type
##   (0.0, "0", true), a maximum of zero or below, or a value outside 0..max read as absent.
## - needs: `snapshot.vitals`, null in worlds without vitals, otherwise exactly the eight keys
##   sp, max_sp, hunger, max_hunger (ints), hunger_tier (full, normal, hungry or starving),
##   needs_food (bool), burden_tier (normal, overburdened or overloaded) and
##   burden_threshold_permille (int, 1..9999: the load, in thousandths of the limit, from which
##   the loaded rules count overburdened; 1000 and above lies past a full bag). A missing, extra
##   or mistyped key, an unknown tier or a value outside its range makes the whole part absent.
## - carried: `objects.bag.weight_g` and `max_weight_g` as ints, the maximum above zero.
## - money: the port's `money`, an int of zero or more; null for one without a purse.
##
## Nothing is converted, defaulted or kept from an earlier observation, so a missing field can
## never show up as a believable number. Tier keys stay as the world spells them; display
## words belong to the panels.

const WorldPort := preload("res://explore/world_port.gd")
const HUNGER_TIERS: Array[String] = ["full", "normal", "hungry", "starving"]
const BURDEN_TIERS: Array[String] = ["normal", "overburdened", "overloaded"]
const NEEDS_KEYS: Array[String] = ["sp", "max_sp", "hunger", "max_hunger", "hunger_tier", "needs_food", "burden_tier",
		"burden_threshold_permille"]
## The highest threshold the rules can order below overloaded, whose own limit is 10000.
const MAX_BURDEN_THRESHOLD := 9999


class Health:
	extends RefCounted
	var hp: int
	var max_hp: int

	func _init(current: int, top: int) -> void:
		hp = current
		max_hp = top


class Needs:
	extends RefCounted
	var sp: int
	var max_sp: int
	var hunger: int
	var max_hunger: int
	var hunger_tier: String
	var needs_food: bool
	var burden_tier: String
	var burden_threshold_permille: int

	func _init(fields: Dictionary) -> void:
		sp = fields.sp
		max_sp = fields.max_sp
		hunger = fields.hunger
		max_hunger = fields.max_hunger
		hunger_tier = fields.hunger_tier
		needs_food = fields.needs_food
		burden_tier = fields.burden_tier
		burden_threshold_permille = fields.burden_threshold_permille


class Carried:
	extends RefCounted
	var weight_g: int
	var max_weight_g: int

	func _init(weight: int, top: int) -> void:
		weight_g = weight
		max_weight_g = top


class Reading:
	extends RefCounted
	var health: Health
	var needs: Needs
	var carried: Carried
	## An int or null.
	var money: Variant

	func _init(own_health: Health, own_needs: Needs, own_load: Carried, own_money: Variant) -> void:
		health = own_health
		needs = own_needs
		carried = own_load
		money = own_money


## This frame's reading from the port; each part is null when the world did not publish it.
static func read(port: WorldPort) -> Reading:
	return Reading.new(health(port.objects), needs(port.snapshot), carried(port.objects), money(port.money))


static func health(objects: Variant) -> Health:
	if typeof(objects) != TYPE_DICTIONARY:
		return null
	var rows: Variant = (objects as Dictionary).get("combatants")
	if typeof(rows) != TYPE_ARRAY:
		return null
	var own: Dictionary = {}
	var found := 0
	for row: Variant in rows:
		if typeof(row) != TYPE_DICTIONARY:
			continue
		var id: Variant = (row as Dictionary).get("observed_id")
		if typeof(id) == TYPE_INT and id == 0:
			own = row
			found += 1
	if found != 1:
		return null
	var hp: Variant = own.get("hp")
	var max_hp: Variant = own.get("max_hp")
	if typeof(hp) != TYPE_INT or typeof(max_hp) != TYPE_INT:
		return null
	if max_hp <= 0 or hp < 0 or hp > max_hp:
		return null
	return Health.new(hp, max_hp)


static func needs(snapshot: Variant) -> Needs:
	if typeof(snapshot) != TYPE_DICTIONARY:
		return null
	var fields: Variant = (snapshot as Dictionary).get("vitals")
	if typeof(fields) != TYPE_DICTIONARY or (fields as Dictionary).size() != NEEDS_KEYS.size():
		return null
	for key in NEEDS_KEYS:
		if not (fields as Dictionary).has(key):
			return null
	for key in ["sp", "max_sp", "hunger", "max_hunger", "burden_threshold_permille"]:
		if typeof(fields[key]) != TYPE_INT:
			return null
	if typeof(fields.hunger_tier) != TYPE_STRING or typeof(fields.burden_tier) != TYPE_STRING \
			or typeof(fields.needs_food) != TYPE_BOOL:
		return null
	if fields.max_sp <= 0 or fields.sp < 0 or fields.sp > fields.max_sp:
		return null
	if fields.max_hunger <= 0 or fields.hunger < 0 or fields.hunger > fields.max_hunger:
		return null
	if fields.burden_threshold_permille < 1 or fields.burden_threshold_permille > MAX_BURDEN_THRESHOLD:
		return null
	if fields.hunger_tier not in HUNGER_TIERS or fields.burden_tier not in BURDEN_TIERS:
		return null
	return Needs.new(fields)


static func money(purse: Variant) -> Variant:
	return purse if typeof(purse) == TYPE_INT and purse >= 0 else null


static func carried(objects: Variant) -> Carried:
	if typeof(objects) != TYPE_DICTIONARY:
		return null
	var bag: Variant = (objects as Dictionary).get("bag")
	if typeof(bag) != TYPE_DICTIONARY:
		return null
	var weight: Variant = (bag as Dictionary).get("weight_g")
	var top: Variant = (bag as Dictionary).get("max_weight_g")
	if typeof(weight) != TYPE_INT or typeof(top) != TYPE_INT or top <= 0 or weight < 0:
		return null
	return Carried.new(weight, top)
