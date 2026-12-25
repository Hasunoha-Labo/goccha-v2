extends RefCounted
## Which places the map of known land shows, how large the model of each is, and which carry a plate
## with their name. Everything comes from what the character knows of a place: one of which only the
## shape was seen from afar is something, and no more.

const Land := preload("res://explore/chart/chart_land.gd")
const Tray := preload("res://explore/chart/chart_tray.gd")
const Models := preload("res://explore/chart/chart_models.gd")
const UiStyle := preload("res://explore/ui/ui_style.gd")
## Every kind of place the bridge's place_kinds() names, the one that matters most first, by its name.
const KINDS := {
	"sack": "荷物袋",
	"crypt": "墓所", "watchtower": "見張り塔", "abandoned_mine": "廃坑", "ruins": "遺跡", "rock_cave": "岩穴",
	"up": "上り階段", "down": "下り階段", "out": "地上へのはしご",
	"settlement": "人里",
	"back_way": "裏口",
	"camp": "野営地",
	"general_store": "雑貨屋", "tavern_inn": "宿屋", "chapel": "礼拝堂", "town_hall": "役場", "workshop": "工房",
	"mine_mouth": "坑口", "former_settlement": "集落の跡", "lookout": "見張り台",
	"logging_site": "伐採場", "gathering": "採集地", "ford": "浅瀬",
	"cemetery": "墓地", "memorial": "慰霊碑", "rockfall": "落石",
	"cairn": "石積み", "waymark": "道しるべ", "grove": "木立",
	"plaza_well": "井戸",
	"something": "遠くに見えたもの",
	"house": "家",
}
## Letters on the plates: of the settlements, the ways to other floors, and the rest.
const LETTERS: Array[int] = [20, 17, 13]
## Between a plate's edge and its letters, and the room for the tip on one that leads on.
const PAD := Vector2(7.0, 2.0)
const TIP := 17.0
## Room between a plate and what it belongs to, and how long the post of one that must be seen may get.
const POST := 6.0
const LONGEST := 150.0
## From this size of a cell each building carries its own name instead of the settlement.
const APART := 4.0
## A ring of stones, in which another place may lie.
const HOLLOW := ["cemetery"]


## A known place: its kind as KINDS has it, where it is in cells, the settlement of a building, and its
## number among the places of its floor, 0 for what is none. A flight of steps also has the `run` of
## cells it takes.
class Place:
	var kind: String
	var at: Vector2
	var home: String
	var id: int
	var run: Array[Vector2i] = []

	func _init(what: String, where: Vector2, whose := "", which := 0) -> void:
		kind = what
		at = where
		home = whose
		id = which

	func same(other: Place) -> bool:
		return kind == other.kind and at == other.at and home == other.home and id == other.id and run == other.run


## A place as it lies in the tray: its model, `size` times as large as it was made, and what of the
## picture that covers. Its plate, where it has one, and what is on it. The plate of a settlement has
## no model of its own.
class Mark:
	var place: Place
	var foot := Vector3.ZERO
	var size := 0.0
	var rect: Rect2
	var plate := Rect2()
	var text := ""
	var letters := 13
	## Whether a press on it shows another floor.
	var leads := false

	func _init(what: Place) -> void:
		place = what

	func has_point(pixel: Vector2) -> bool:
		return plate.has_point(pixel) or size > 0.0 and rect.has_point(pixel)


static func kind(entity: Dictionary) -> String:
	match entity.get("site_role", ""):
		"building":
			return entity.building_role
		"entrance":
			return entity.entrance_kind
		"stair":
			return entity.leads
		"":
			# Any other place without a role was not seen closely enough to say that it is one.
			return "something" if entity.get("kind") == "landmark" else ""
	return entity.site_role


## What the character knows of that is on the map of `land`, in the order of KINDS.
static func places(snapshot: Dictionary, objects: Dictionary, land: Land = null) -> Array[Place]:
	var by_kind := {}
	for entity: Dictionary in snapshot.entities:
		var what := kind(entity)
		if what != "":
			var home := "%s %s" % [entity.settlement, entity.get("hamlet", "")] if entity.has("settlement") else ""
			var place := Place.new(what, Vector2(entity.cell) + Vector2(0.5, 0.5), home, entity.id)
			if land != null and what in ["up", "down"]:
				place.run = land.openings_from(entity.cell)
			by_kind.get_or_add(what, []).append(place)
	for sack: Dictionary in objects.get("sacks", []):
		by_kind.get_or_add("sack", []).append(Place.new("sack", Vector2(sack.position) / GocchaExplore.UNITS_PER_TILE))
	var found: Array[Place] = []
	for what: String in KINDS:
		found.append_array(by_kind.get(what, []))
	return found


## How large a kind's model is on land whose cells are `size` units large: what is as large as its
## cells goes with them, the small ones stay large enough to be told apart in a wide view.
static func grown(what: String, size: float) -> float:
	if what in ["up", "down", "out"]:
		return size
	if what in Models.HOUSES:
		return maxf(size, 1.0)
	# What the character left behind is looked for more than anything else.
	return pow(size, 0.6) * (1.8 if what == "sack" else 1.0)


## The places in the tray, the one that matters most first. `ways` holds what a place leads to whose
## other end was seen, by its number, with whether that is `above` ground. Where two models would stand
## in each other, only the one that matters more does; no plate lies on another or on what is `taken`.
static func lay(found: Array[Place], tray: Tray, ways := {}, taken: Array[Rect2] = []) -> Array[Mark]:
	var marks: Array[Mark] = []
	var boxes := {}
	var homes := {}
	for place in found:
		var mark := _stand(place, tray)
		if mark == null:
			continue
		var wide := Models.reach(place.kind) * mark.size
		var box := Rect2(mark.foot.x - wide.x, mark.foot.z - wide.z, wide.x * 2.0, wide.z * 2.0)
		if place.kind not in HOLLOW:
			var near: Array = boxes.get_or_add(place.home, [])
			if near.any(func(other: Rect2) -> bool: return other.intersects(box)):
				continue
			near.append(box)
		marks.append(mark)
		if place.home != "":
			homes.get_or_add(place.home, []).append(mark)
	var towns: Array[Mark] = []
	if tray.size < APART:
		for home: String in homes:
			towns.append(_town(home, homes[home]))
	taken = taken.duplicate()
	var shown := Rect2(Vector2.ZERO, tray.picture)
	for what: String in KINDS:
		for mark: Mark in towns if what == "settlement" else marks.filter(func(one: Mark) -> bool: return one.place.kind == what):
			if what == "house" or what == "plaza_well" or mark.place.home != "" and what != "settlement" and tray.size < APART:
				continue
			_name(mark, ways.get(mark.place.id, {}) if mark.place.id > 0 else {}, tray.size)
	# Those a press on which leads on are the first to find room.
	var named := (towns + marks).filter(func(mark: Mark) -> bool: return mark.text != "")
	for mark: Mark in named.filter(func(one: Mark) -> bool: return one.leads) + named.filter(func(one: Mark) -> bool: return not one.leads):
		# No name lies on another place, which it would seem to be the name of.
		var covered: Array[Rect2] = taken.duplicate()
		for other in marks:
			if other != mark and other.place.kind not in HOLLOW and other.place.kind != "house":
				covered.append(other.rect)
		_put_up(mark, covered, shown)
		if mark.plate.has_area():
			taken.append(mark.plate)
	return towns.filter(func(mark: Mark) -> bool: return mark.plate.has_area()) + marks


static func _stand(place: Place, tray: Tray) -> Mark:
	var mark := Mark.new(place)
	mark.foot = tray.foot(place.at)
	mark.size = grown(place.kind, tray.size)
	var wide := Models.reach(place.kind) * mark.size
	var low := mark.foot - Vector3(wide.x, 0.0, wide.z)
	var high := mark.foot + wide
	if place.run.is_empty():
		# At the rim it sinks away instead of standing through it.
		mark.size *= clampf((tray.inside(mark.foot) - maxf(wide.x, wide.z)) * 0.8, 0.0, 1.0)
	else:
		for cell: Vector2i in place.run:
			var at := tray.foot(Vector2(cell) + Vector2(0.5, 0.5))
			var half := Vector3(tray.size, 0.0, tray.size) * 0.5
			if tray.inside(at) < tray.size * 0.5:
				return null
			if cell == place.run[0]:
				low = at - half
				high = at + half
			low = low.min(at - half)
			high = high.max(at + half)
		# With the wall behind it, which its plate stands on.
		low.z -= tray.size
		high.y = maxf(tray.wall(), low.y + (place.run.size() * 0.4 * tray.size if place.kind == "up" else 0.0))
	if mark.size <= 0.0 or tray.inside(mark.foot) <= 0.0:
		return null
	mark.rect = Rect2(tray.point(low), Vector2.ZERO)
	for corner in 8:
		mark.rect = mark.rect.expand(tray.point(Vector3(high.x if corner & 1 else low.x, high.y if corner & 2 else low.y, high.z if corner & 4 else low.z)))
	return mark


## The plate for all the houses of a settlement that stand in the tray.
static func _town(home: String, houses: Array) -> Mark:
	var mark := Mark.new(Place.new("settlement", houses[0].place.at, home))
	mark.rect = houses[0].rect
	for house: Mark in houses:
		mark.rect = mark.rect.merge(house.rect)
	return mark


static func _name(mark: Mark, beyond: Dictionary, size: float) -> void:
	var what := mark.place.kind
	mark.leads = not beyond.is_empty()
	# One that has all but sunk at the rim is named once it is there.
	if not mark.leads and what != "settlement" and mark.size < grown(what, size) * 0.5:
		return
	mark.text = KINDS[what]
	mark.letters = LETTERS[1] if mark.leads or what == "sack" else LETTERS[2]
	if what == "settlement":
		mark.letters = LETTERS[0]
		mark.text = "町" if mark.place.home.begins_with("town") else "集落"
	elif mark.leads and what in ["up", "down", "out"]:
		mark.text = "地上へ" if beyond.get("above", false) else "上の階へ" if what == "up" else "下の階へ"


## Finds room for a mark's plate: above it, or else beside or below it. One that leads on is put up on as
## long a post as it takes.
static func _put_up(mark: Mark, covered: Array[Rect2], shown: Rect2) -> void:
	var wide := UiStyle.bold_font().get_string_size(mark.text, HORIZONTAL_ALIGNMENT_LEFT, -1, mark.letters)
	wide = (Vector2(wide.x + (TIP if mark.leads else 0.0), mark.letters * 1.35) + PAD * 2.0).ceil()
	var middle := mark.rect.get_center()
	var above := Vector2(middle.x - wide.x * 0.5, mark.rect.position.y - wide.y - POST)
	var right := Vector2(mark.rect.end.x + POST, middle.y - wide.y * 0.5)
	var left := Vector2(mark.rect.position.x - wide.x - POST, middle.y - wide.y * 0.5)
	var spots: Array[Vector2] = [above, right, left, Vector2(middle.x - wide.x * 0.5, mark.rect.end.y + POST)]
	if mark.place.home != "":
		spots = [right, left, above]
	if mark.place.kind == "settlement":
		# Anywhere along its houses.
		for along: float in [0.25, -0.25, 0.5, -0.5]:
			spots.append(right + mark.rect.size * Vector2(0.0, along))
			spots.append(left + mark.rect.size * Vector2(0.0, along))
	if mark.leads:
		for longer in range(8, int(LONGEST), 8):
			spots.append(above - Vector2(0.0, longer))
	for at in spots:
		var plate := Rect2(at.round(), wide)
		if shown.encloses(plate) and not covered.any(func(other: Rect2) -> bool: return other.intersects(plate)):
			mark.plate = plate
			return
