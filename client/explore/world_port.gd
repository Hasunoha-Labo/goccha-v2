extends RefCounted
## The only way the exploration view reaches the world (GocchaExplore from goccha-bridge).
## It turns frame time into microseconds, merges land deltas, keeps the commands it issued
## and surfaces every refused command. It decides nothing about the world.

const FreeCamera := preload("res://explore/free_camera.gd")
## The world of a scene opened by itself, which tests and stills know their way about in. The title
## never begins in it but by chance.
const SEED := 7
const LOG_LIMIT := 256
## The tables every new game, save and resume carries beside the JSON under `content_root`.
## A journey records only what it uses; of the last, the floors it gave.
const TABLES := ["../content/knowledge/appraisal.tsv", "combat.tsv",
	"../content/vitals/metabolism.tsv", "../content/dungeons/layouts.tsv"]
## When a new journey begins. No record carries it: a resumed one keeps its own time.
const START := "../content/journey/start.json"

## The file read for START. Tests point it at their own.
static var start_file := ProjectSettings.globalize_path("res://").path_join(START)
## The folder that holds the `content/` whose JSON the world reads. Tests point it at their own.
static var content_root := ProjectSettings.globalize_path("res://").path_join("..")

var snapshot := {}
## Full public observation, including last sightings. Independent of land deltas.
var objects := {}
var stairs := {"available": false, "walk_in": false, "return_at": null, "place": "", "ways": []}
## The traveller's own money as an int, or null in a world where they have no purse.
var money: Variant = null
## Whether the world is paused, as of the last accepted command or observation.
var paused := false
## Recent commands as [name, argument, result] and events from advance, newest last.
var issued: Array = []
## The newest pick-up among them when the character's own hand made it, until the scene shows
## it. Any pick-up after it takes its place, so one made through a window leaves none.
var by_hand := {}
var events: Array[Dictionary] = []
var refusals: Array[String] = []
## Most recent refusal outside attack input. Combat refusals stay in the diagnostic log.
var last_refusal := ""

var startup_error := ""
var _world: Object
var _revision := 0
var _buildings_revision := 0
var _elapsed := 0.0
var _sent_usec := 0
var _pending: Array[Dictionary] = []
var _floor_crossing := {}


## `world` answers like GocchaExplore; without one a journey begins in the world named on the
## command line, or in SEED's. The hand-made fixture is a world only tests ask for.
func _init(world: Object = null) -> void:
	if world != null:
		_world = world
		return
	var begun := arrived(set_out_told(OS.get_cmdline_user_args()))
	startup_error = begun.get("error", "")
	_world = begun.get("world")


## The one place a journey in a generated world begins: {"under_way"}, a GocchaUnderWay for
## `arrived`, or {"error"}, a sentence for the player. It is the world of `number` itself, or with
## `whole` the first from it on that has every kind of dungeon, whose own number `number()` then tells.
static func set_out(number: int, whole := false) -> Dictionary:
	var given := definitions()
	var begun := GocchaExplore.set_out(number, GocchaExplore.DEFAULT_RADIUS_M, whole, given[0],
			PackedStringArray(given.slice(1)), FileAccess.get_file_as_string(start_file))
	if begun.has("error"):
		return {"error": "世界 %d で遠征を開始できません。定義を確認してください。\n%s" % [number, begun.error]}
	return begun


## Sets out in the world `seed=<number>` names among what the game was told, or else as `otherwise` does.
static func set_out_told(told: PackedStringArray, otherwise := set_out.bind(SEED)) -> Dictionary:
	for word in told:
		if word.begins_with("seed="):
			var named := word.trim_prefix("seed=")
			# So few characters always fit an int, which to_int would cut a longer number to.
			var read := named.is_valid_int() and named.length() <= 18
			return set_out(named.to_int()) if read else {"error": "世界の番号を読めません：%s" % word}
	return otherwise.call()


## What was set out, once the rest of its time has run: with the "world" its traveller is in instead
## of "under_way", or {"error"}.
static func arrived(begun: Dictionary) -> Dictionary:
	if begun.has("error"):
		return begun
	var there: Dictionary = begun.under_way.arrive()
	if there.has("error"):
		return {"error": "遠征を開始できません。定義を確認してください。\n%s" % there.error}
	there.merge(begun)
	there.erase("under_way")
	return there


## Both at once, for those who show nothing meanwhile.
static func begin(number: int, whole := false) -> Dictionary:
	return arrived(set_out(number, whole))


## Whether journeys begun from `start_file` place natural caves on the land.
static func has_caves() -> bool:
	return GocchaExplore.start_has_caves(FileAccess.get_file_as_string(start_file))


## What `begin` takes to begin this journey again, if it is in a generated world.
func number() -> int:
	return _world.seed()


## What the bridge takes: the folder of the JSON definitions, then the text of each table, ""
## where one is missing. The same start a new expedition and check a saved one.
static func definitions() -> Array:
	var root := ProjectSettings.globalize_path("res://")
	return [content_root] + TABLES.map(func(file: String) -> String:
		return FileAccess.get_file_as_string(root.path_join(file)))


## The name of the supply a quick slot waits for, by the `refill_key` of its bag rows.
static func supply_name(refill_key: String) -> String:
	return GocchaExplore.supply_name(content_root, refill_key)


## The name of an enemy kind from content/enemies/enemies.json, or "" if unknown.
static func enemy_name(kind: String) -> String:
	return GocchaExplore.enemy_name(content_root, kind)


## What each weapon is by the definitions, by its id: its sides, how hard it is to swing and whether it
## takes both hands (the bridge's `weapons`).
static func weapons() -> Dictionary:
	return GocchaExplore.weapons(content_root)


## What a blow knocks off each material and substance, by its id (the bridge's `sheds`).
static func sheds() -> Dictionary:
	return GocchaExplore.sheds(content_root)


## How each kind of ground rings under a foot, by its name, as the world's own rule of sound has it.
static func ground_rings() -> Dictionary:
	return GocchaExplore.ground_rings(content_root)


## What each material looks like, read from the text of content/materials/looks.json, or {error}.
static func looks(text: String) -> Dictionary:
	return GocchaExplore.read_looks(text)


## Height of one ground step in tile edges (the view draws one tile per scene unit).
func step_size() -> float:
	return float(GocchaExplore.MILLIMETRES_PER_HEIGHT_STEP) / GocchaExplore.MILLIMETRES_PER_TILE


## Whether the character is on a floor below ground.
func is_below() -> bool:
	return stairs.place != ""


## What taking a row of `stairs.ways` comes to: "up" or "down" to another floor, "back" up steps
## to the ground, or up the "ladder" to it.
static func way_kind(way: Dictionary) -> String:
	if way.leads == "out":
		return "ladder"
	return "back" if way.outside else way.leads


## The same for a perceived way above ground: "enter" for an entrance, or down a "shaft" or a
## "cave_mouth". Told from the land, which is remembered.
func way_in(entity: Dictionary) -> String:
	var feature: String = land_at(entity.cell).get("feature", "")
	return feature if feature in ["shaft", "cave_mouth"] else "enter"


## The same for the way at hand while `stairs.available`: the nearest one. Above ground one that
## is only remembered is not at hand.
func way_at_hand() -> String:
	var here: Vector2i = snapshot.player.position
	var ways: Array = stairs.ways.duplicate()
	ways.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return (a.at - here).length_squared() < (b.at - here).length_squared())
	if not ways.is_empty():
		return way_kind(ways[0])
	var into: Array = snapshot.entities.filter(func(entity: Dictionary) -> bool:
		return entity.kind == "dungeon_entrance" and entity.visible)
	into.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return (a.position - here).length_squared() < (b.position - here).length_squared())
	return "enter" if into.is_empty() else way_in(into[0])


## A fixed-point position and an elevation as a point in scene units.
func point(position: Vector2i, elevation: int) -> Vector3:
	var unit := float(GocchaExplore.UNITS_PER_TILE)
	var height := float(elevation) / GocchaExplore.ELEVATION_UNITS_PER_STEP * step_size()
	return Vector3(position.x / unit, height, position.y / unit)


## Width and depth of the world's land in tiles.
func area_size() -> Vector2i:
	return _world.area_size()


## The shape of the land in `area`, its ground and the trees on it, as the bridge's terrain
## v0. Above ground the same for land the character has not been to; below ground that is
## "unknown". Nothing else that has to be perceived is in it.
func terrain(area: Rect2i) -> Dictionary:
	return _world.terrain(area.position, area.size)


## The banks in the ground whose shadows the character sees now, as the bridge's old_ground.
## It changes with the character's cell and the published minute.
func old_ground() -> Dictionary:
	return _world.old_ground() if _world.has_method("old_ground") else {}


## The buildings the character knows of that are new to it, or not as they were, since the last call;
## all of them to a view that starts anew. They change with the land's revision. Each is
## {at: the cell of the north-west corner of its rows, height: of its floor in steps, storeys: [{rows}]
## from the ground up as the outside shows them, look, fires: [[x, z]] in those rows, visible: whether
## any of it is in sight}. No land has any yet.
func buildings() -> Array:
	if not _world.has_method("buildings") or snapshot.land_revision == _buildings_revision:
		return []
	var since := _buildings_revision
	_buildings_revision = snapshot.land_revision
	return _world.buildings(since)


func ticks_per_second() -> float:
	return 1_000_000.0 / GocchaExplore.TICK_USEC


static func units_per_tile() -> float:
	return float(GocchaExplore.UNITS_PER_TILE)


## How quickly the traveller gains and loses speed [m/s²].
static func acceleration() -> float:
	return float(GocchaExplore.WALK_MILLIMETRES_PER_SECOND) / GocchaExplore.RAMP_MILLISECONDS


## How far the traveller still goes once told to stop, or once a pause ends [m].
func coast() -> float:
	return (snapshot.player.momentum as Vector2).length_squared() / (2.0 * acceleration())


func player_point() -> Vector3:
	return point(snapshot.player.position, snapshot.player.elevation)


## Current player position straight from the simulation, for floor-crossing alignment before the
## next observe() refreshes `snapshot`.
func player_point_now() -> Vector3:
	var live: Dictionary = _world.snapshot()
	return point(live.player.position, live.player.elevation)


## Whether what stands at `position` is so near that everything is noticed there, whatever its size.
## What is seen from further off is only drawn: it has no name, nothing gives way before it and no
## key goes to it by itself.
func is_near(position: Vector2i) -> bool:
	return Vector2(position - snapshot.player.position).length() <= snapshot.get("near_units", INF)


## How near that is [m].
func near_metres() -> float:
	return snapshot.get("near_units", INF) / float(GocchaExplore.UNITS_PER_TILE)


## Resolve an arrival only against the observation that accompanies it.
func arrived_at_entrance(event: Dictionary) -> bool:
	if event.get("type") == "arrived":
		for entity: Dictionary in snapshot.entities:
			if entity.id == event.entity:
				return entity.kind == "dungeon_entrance"
	return false


## First known landmark in scene units, including remembered ones. INF means none.
func landmark_point() -> Vector3:
	for entity: Dictionary in snapshot.entities:
		if entity.kind == "landmark":
			return point(entity.position, 0)
	return Vector3.INF


func set_move(direction: Vector2) -> void:
	_record("set_move", direction, _world.set_move(direction))


## Whether the world already holds the move `direction` means to it.
func holds_move(direction: Vector2) -> bool:
	return _world.holds_move(direction)


func set_crouched(low: bool) -> void:
	_record("set_crouched", low, _world.set_crouched(low))


## Half the width of the traveller's body [m].
static func body_radius() -> float:
	return float(GocchaExplore.BODY_RADIUS_UNITS) / GocchaExplore.UNITS_PER_TILE


## The stairs' own reach, by the world's passage rule [tiles].
static func stairs_reach() -> float:
	return float(GocchaExplore.STAIRS_REACH_UNITS) / GocchaExplore.UNITS_PER_TILE


## How far the traveller's own steps carry while they keep low, as the bridge's own_reach.
func own_reach() -> Dictionary:
	return _world.own_reach() if snapshot.player.crouched else {}


func query_attack(observed_id: Variant) -> String:
	return _world.query_attack(observed_id)


func attack(observed_id: Variant) -> String:
	var result: String = _world.attack(observed_id)
	_record("attack", observed_id, result)
	return result


func use_stairs() -> bool:
	var result: String = _world.use_stairs()
	_record("use_stairs", null, result)
	if result != "":
		return false
	_start_anew()
	return true


## Revisions and pending arrivals are local to a single floor.
func _start_anew() -> void:
	_revision = 0
	_buildings_revision = 0
	_pending.clear()
	_floor_crossing = {}


## What the traveller's fall costs, as the bridge's query_rescue says it. Changes nothing.
func query_rescue() -> Dictionary:
	return _world.query_rescue()


## Wakes the fallen traveller in the town, hours later. The answer is query_rescue's.
func rescue() -> Dictionary:
	var result: Dictionary = _world.rescue()
	_record("rescue", null, result.reason)
	if result.reason == "":
		# Another place, as after the stairs.
		_start_anew()
	return result


## The refusal pick_up would give now, by the real weight, which is also the one shown.
##
## `observed_id` stays a Variant so a float or bool reaches the world unconverted and is
## refused there; an int parameter would turn 1.0 or true into handle 1.
func query_pick_up(observed_id: Variant) -> String:
	return _world.query_pick_up(observed_id)


## Whether a thing in sight could be taken along once at it: "" also for one out of reach. One whose
## weight nobody can tell from afar is refused only within reach.
func query_carry(observed_id: Variant) -> String:
	return _world.query_carry(observed_id)


## observed_id: int (a nonzero row, or BagContract.WHOLE_BAG), action: String from
## BagContract, x/y: int cell for move only. Values pass through unconverted: a typed
## int parameter would turn 0.4 or true into a valid handle, so Rust checks the types.
func bag_action(observed_id: Variant, action: Variant, x: Variant = -1, y: Variant = -1) -> String:
	var result: String = _world.bag_action(observed_id, action, x, y)
	_record("bag_action", [observed_id, action, x, y], result)
	_see_objects()
	return result


## What the fallen body, open chest, sack or cart `source_id` (its observed_id) offers from here:
## {reason: String, items: Array[Dictionary]}. Rows have the keys of a bag row, with
## take / take_equip / take_use as their actions. An emptied one has reason "" and no items, a shut chest "closed", a cart somebody pulls "pulled". A sack goes with its last piece.
## Changes nothing. The same untyped handles as bag_action.
func query_loot(source_id: Variant) -> Dictionary:
	return _world.query_loot(source_id)


## Everything in sight that query_loot may look into, near or far: {observed_id, position, opened},
## and `heading` where it is opened from one side alone. A cart somebody pulls is not among them,
## and nothing tells whether one is empty.
func query_sources() -> Array[Dictionary]:
	return _world.query_sources()


## What lies within reach on the ground, in the same answer as query_loot: one row a piece,
## which pick_up takes.
func query_ground() -> Dictionary:
	return _world.query_ground()


## item_id: int (a row of query_loot, or exactly 0 for take_all), action: String.
## "" when done; take_all is done once it took anything, so query_loot again for the rest.
## `cell` is the bag cell a take goes to, or onto the stack there, and nowhere else.
func loot_action(source_id: Variant, item_id: Variant, action: Variant, cell := BagContract.ANY_CELL) -> String:
	var result: String = _world.loot_action(source_id, item_id, action, cell.x, cell.y)
	_record("loot_action", [source_id, item_id, action], result)
	_see_objects()
	return result


## What the resident `partner_id` (an observed_id) has for sale and would buy from here:
## {reason: String, money: int, shop_money: int, shop: Array[Dictionary], bag: Array[Dictionary]}.
## Each row is one piece, or one stack of the bag, with the `price_money` of one piece (absent for
## what no shop deals in) and the `refusal` that trade_action would give now. Someone who does not
## trade is "unavailable". Changes nothing. The same untyped handles as bag_action.
func query_trade(partner_id: Variant) -> Dictionary:
	return _world.query_trade(partner_id)


## item_id: int (a row of query_trade), action: "buy" or "sell". One piece and its price change
## hands and "" comes back, or a refusal and no change. `cell` is where a purchase goes, as in
## loot_action.
func trade_action(partner_id: Variant, item_id: Variant, action: Variant, cell := BagContract.ANY_CELL) -> String:
	var result: String = _world.trade_action(partner_id, item_id, action, cell.x, cell.y)
	_record("trade_action", [partner_id, item_id, action], result)
	_see_objects()
	money = _world.money()
	return result


## What one piece of the bag's row `item_id` would come to for the shop's rows `goods`, each named
## once: {reason, price_money, goods_money, short_money}. The shop pays the first, asks the second,
## and wants goods for `short_money` more before its money makes up the rest. Changes nothing.
func query_exchange(partner_id: Variant, item_id: Variant, goods: Variant) -> Dictionary:
	return _world.query_exchange(partner_id, item_id, goods)


## All of that exchange and "", or a refusal and no change.
func exchange_action(partner_id: Variant, item_id: Variant, goods: Variant) -> String:
	var result: String = _world.exchange_action(partner_id, item_id, goods)
	_record("exchange_action", [partner_id, item_id, goods], result)
	_see_objects()
	money = _world.money()
	return result


## Into the bag `cell`, or onto the stack there, and nowhere else.
func pick_up(observed_id: Variant, cell := BagContract.ANY_CELL) -> String:
	by_hand = {}
	var result: String = _world.pick_up(observed_id, cell.x, cell.y)
	_record("pick_up", observed_id, result)
	return result


## The same with the character's own hand, for G and for an order to pick something up: the
## scene shows the body going down for what `by_hand` names. A window's take is not one.
func pick_up_by_hand(observed_id: Variant) -> String:
	var result := pick_up(observed_id)
	if result == "":
		by_hand = {observed_id: true}
	return result


## The refusal open_chest would give now; "unavailable" for one that stands open.
func query_open_chest(observed_id: Variant) -> String:
	return _world.query_open_chest(observed_id)


## Lifts the lid of a chest of `objects.chests` within reach, for good.
func open_chest(observed_id: Variant) -> String:
	var result: String = _world.open_chest(observed_id)
	_record("open_chest", observed_id, result)
	return result


## The public row of the chest `observed_id`, in sight or remembered, or {}.
func chest(observed_id: int) -> Dictionary:
	return _row("chests", observed_id)


## The same of the sack `observed_id`.
func sack(observed_id: int) -> Dictionary:
	return _row("sacks", observed_id)


## The same of the cart `observed_id`.
func cart(observed_id: int) -> Dictionary:
	return _row("carts", observed_id)


func _row(list: String, observed_id: int) -> Dictionary:
	for row: Dictionary in objects.get(list, []):
		if row.observed_id == observed_id:
			return row
	return {}


## Orders travel to a ground point in scene units; the world plans the route over what the
## character knows and may settle on a nearby spot (see destination_point). True when the
## world took the order, which also drops any move it was holding; a refusal changes nothing.
func move_to(ground: Vector3) -> bool:
	var position := Vector2i((Vector2(ground.x, ground.z) * GocchaExplore.UNITS_PER_TILE).round())
	var result: String = _world.move_to(position)
	_record("move_to", position, result)
	return result == ""


## Ends any held move and any order to a point, where the player stands.
func stop() -> void:
	_record("stop", null, _world.stop())


## Where the world is taking the player by order, in scene units at height 0. INF means none.
func destination_point() -> Vector3:
	var goal: Variant = snapshot.player.get("destination")
	return Vector3.INF if goal == null else point(goal, 0)


func set_paused(pause: bool) -> void:
	var result: String = _world.set_paused(pause)
	_record("set_paused", pause, result)
	if result == "":
		paused = pause


## Feeds real frame time; rounding the running total keeps fractions between frames. Paused
## time is not counted, so it cannot shift the rounding of the time that follows.
func advance(real_seconds: float) -> void:
	if paused:
		return
	_elapsed += maxf(real_seconds, 0.0)
	var total := int(round(_elapsed * 1_000_000.0))
	var usec := total - _sent_usec
	_sent_usec = total
	for event in _world.advance(usec):
		events.append(event)
		if event.get("kind") == "floor_changed":
			_start_anew()
			_floor_crossing = event
		else:
			_pending.append(event)
	_trim(events)


## Most recent walked-steps floor crossing from advance, or {} if none occurred.
func take_floor_crossing() -> Dictionary:
	var taken := _floor_crossing
	_floor_crossing = {}
	return taken


## Events from advance that the view has not handled yet.
func take_events() -> Array[Dictionary]:
	var taken := _pending
	_pending = []
	return taken


## A surface view can query sight without retaining a copy of the whole journey.
## Stand-in worlds that only have land deltas keep using those.
func sight_query() -> Callable:
	return _world.has_seen if _world is GocchaExplore else Callable()


## Reads the world once per frame. Returns the known land entries that changed since the
## last call, {Vector2i cell: {ground, feature, corners: Vector4i, visible, ...}}; merge, never replace.
## Optional `afar: true` marks a cell only ever noticed from afar, `cracked: true` a failing wall below.
## A view of the surface that starts anew gets what is in sight and what stands on the rest: bare
## ground and trees that are only remembered come with the terrain.
func observe(for_drawing := false) -> Dictionary:
	if _world is GocchaExplore:
		# What is in these four is read-only and stays the same instance for as long as it is true. Only
		# their outsides are copies, so that what is put into one lasts until the next observation.
		var seen: Dictionary = _world.observation()
		snapshot = seen.snapshot.duplicate()
		objects = seen.objects.duplicate()
		stairs = seen.stairs.duplicate()
		money = seen.money
	else:
		snapshot = _world.snapshot()
		objects = _world.object_snapshot()
		if _world.has_method("stairs_snapshot"):
			stairs = _world.stairs_snapshot()
		if _world.has_method("money"):
			money = _world.money()
	paused = snapshot.paused
	var changed := {}
	if snapshot.land_revision != _revision:
		if for_drawing and _revision == 0 and _world is GocchaExplore and not is_below():
			changed = _world.land_to_draw()
		else:
			changed = _world.land(_revision)
		_revision = snapshot.land_revision
	return changed


## The objects alone, after a command that no time follows.
func _see_objects() -> void:
	objects = _world.observation().objects.duplicate() if _world is GocchaExplore else _world.object_snapshot()


## What the traveller knows of themselves (GocchaExplore.person), or {} for one without abilities.
func person() -> Dictionary:
	return _world.person() if _world.has_method("person") else {}


## The same four answers for a window that asks in every frame: read-only, and the same instance until
## the answer is another, so that comparing it takes no look at the rows. A stand-in is asked anew.
func kept_loot(source_id: Variant) -> Dictionary:
	return _world.kept_loot(source_id) if _world is GocchaExplore else query_loot(source_id)


func kept_ground() -> Dictionary:
	return _world.kept_ground() if _world is GocchaExplore else query_ground()


func kept_trade(partner_id: Variant) -> Dictionary:
	return _world.kept_trade(partner_id) if _world is GocchaExplore else query_trade(partner_id)


func kept_person() -> Dictionary:
	return _world.kept_person() if _world is GocchaExplore else person()


## The things that stay which the character has found on this floor after the one numbered `last`,
## as [{observed_id, piece, cell: Vector2i, facing: Vector2i}]. None goes or changes.
func things_after(last: int) -> Array:
	return _world.things_after(last) if _world.has_method("things_after") else []


## The same public entry as in observe(), or {} for a cell never seen.
func land_at(cell: Vector2i) -> Dictionary:
	return _world.land_at(cell)


## The row of `objects.talks` for the person `id`, or {} for one who has nothing to say. Each is
## {observed_id: int, call: String}: whom the traveller can talk to, only ever of residents in sight,
## and what they call out to the traveller now, "" for one who does not.
func talk(id: int) -> Dictionary:
	return _row("talks", id)


## What the person `partner_id` (an observed_id) says from here and what can be answered:
## {reason: String, says: Array, replies: Array}. `says` is a list of pages, each a list of
## {text: String, strong: bool}; what is not empty is said whole before anything can be answered. Each
## reply is {id: int, label: String, refusal: String that talk_action would give now, then: what
## follows once it is given}: "talk" for more to hear, "end", or "loot" for the window on what this
## person carries. With a `reason` other than "", such as "out_of_reach", both are empty. They tell
## only what the traveller may know. Changes nothing. The same untyped handles as bag_action.
func query_talk(partner_id: Variant) -> Dictionary:
	if not _world.has_method("query_talk"):
		return {"reason": "unavailable", "says": [], "replies": []}
	return _world.query_talk(partner_id)


## Gives the reply `reply_id` of query_talk and "", or a refusal and no change.
func talk_action(partner_id: Variant, reply_id: Variant) -> String:
	var result: String = _world.talk_action(partner_id, reply_id)
	_record("talk_action", [partner_id, reply_id], result)
	_see_objects()
	money = _world.money()
	return result


## All known land straight from the world, without the merge. For checks.
func known_land() -> Dictionary:
	return _world.land(0)


## What stands on every cell of known_land(), as the bridge's known_features() tells it, or {} of a
## stand-in world, which tells all it knows in observe().
func known_features() -> Dictionary:
	return _world.known_features() if _world is GocchaExplore else {}


## The number of the floor the character is on among those they have been on, which lasts until they
## take a way to another. -1 in a stand-in world.
func floor_number() -> int:
	return _world.floor() if _world is GocchaExplore else -1


## What the character remembers of the floor `number`, as the bridge's floor_memory().
func floor_memory(number: int) -> Dictionary:
	return _world.floor_memory(number)


## As terrain(), of the floor `number`.
func floor_terrain(number: int, area: Rect2i) -> Dictionary:
	return _world.floor_terrain(number, area.position, area.size)


## Where the way with the entity `id` on the floor `number` leads: {floor: int, at: Vector2i}, or {}
## until the character has seen both ends of it.
func floor_beyond(number: int, id: int) -> Dictionary:
	return _world.floor_beyond(number, id) if number >= 0 else {}


func _record(command: String, argument: Variant, result: String) -> void:
	issued.append([command, argument, result])
	_trim(issued)
	if result != "":
		refusals.append(result)
		_trim(refusals)
		if command == "attack":
			last_refusal = ""
			return
		# A run of the same refusal is logged once.
		if result != last_refusal:
			push_warning("GocchaExplore refused %s(%s): %s" % [command, argument, result])
	last_refusal = result


func _trim(log: Array) -> void:
	if log.size() > LOG_LIMIT:
		log.remove_at(0)


## `view` is what the screen is set to, kept in the same file: {camera: free_camera.gd state(),
## hotbar: hotbar.gd state()}. {} records none, for a world nobody watches.
func save_journey(path: String, view := {}) -> String:
	return _world.save_journey(path) if view.is_empty() else _world.save_journey_view(path, view)


## {world, direction, view} or {error}. `view` is {} when the journey was saved without a screen.
static func resume_journey(path: String) -> Dictionary:
	var texts := definitions()
	var result := GocchaExplore.resume_journey(path, texts[0], texts[1], texts[2], texts[3], texts[4])
	if result.has("world"):
		# A camera no control could have set is a damaged record, refused before anything changes.
		if result.has("view") and not FreeCamera.reaches(result.view.camera):
			return {"error": "invalid"}
		result.direction = result.world.snapshot().player.move
		result.get_or_add("view", {})
	return result
