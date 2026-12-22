extends RefCounted
## The only way the exploration view reaches the world (GocchaExplore from goccha-bridge).
## It turns frame time into microseconds, merges land deltas, keeps the commands it issued
## and surfaces every refused command. It decides nothing about the world.

const FreeCamera := preload("res://explore/free_camera.gd")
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
var stairs := {"available": false, "return_at": null}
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
var _elapsed := 0.0
var _sent_usec := 0
var _pending: Array[Dictionary] = []


## `world` answers like GocchaExplore; by default the region the game is played on, grown
## from the seed. The hand-made fixture is a world only tests ask for.
func _init(world: Object = null) -> void:
	if world != null:
		_world = world
		return
	_begin()


## The one place a new journey is made.
func _begin() -> void:
	var texts := definitions()
	var begun: Dictionary = GocchaExplore.expedition(
			SEED, GocchaExplore.DEFAULT_RADIUS_M, texts[0], texts[1], texts[2], texts[3], texts[4])
	if begun.has("error"):
		startup_error = "遠征を開始できません。定義を確認してください。\n%s" % begun.error
		return
	_world = begun.world
	var refused: String = _world.begin_at(FileAccess.get_file_as_string(start_file))
	if refused != "":
		startup_error = "遠征を開始できません。旅の開始時刻の定義を確認してください。\n%s" % refused


## What the bridge takes: the folder of the JSON definitions, then the text of each table, ""
## where one is missing. The same start a new expedition and check a saved one.
static func definitions() -> Array:
	var root := ProjectSettings.globalize_path("res://")
	return [content_root] + TABLES.map(func(file: String) -> String:
		return FileAccess.get_file_as_string(root.path_join(file)))


## The name of the supply a quick slot waits for, by the `refill_key` of its bag rows.
static func supply_name(refill_key: String) -> String:
	return GocchaExplore.supply_name(content_root, refill_key)


## What each material looks like, read from the text of content/materials/looks.json, or {error}.
static func looks(text: String) -> Dictionary:
	return GocchaExplore.read_looks(text)


## Height of one ground step in tile edges (the view draws one tile per scene unit).
func step_size() -> float:
	return float(GocchaExplore.MILLIMETRES_PER_HEIGHT_STEP) / GocchaExplore.MILLIMETRES_PER_TILE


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


func ticks_per_second() -> float:
	return 1_000_000.0 / GocchaExplore.TICK_USEC


func player_point() -> Vector3:
	return point(snapshot.player.position, snapshot.player.elevation)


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
	# Revisions and pending arrivals are local to a single floor.
	_revision = 0
	_pending.clear()
	return true


## What the traveller's fall costs, as the bridge's query_rescue says it. Changes nothing.
func query_rescue() -> Dictionary:
	return _world.query_rescue()


## Wakes the fallen traveller in the town, hours later. The answer is query_rescue's.
func rescue() -> Dictionary:
	var result: Dictionary = _world.rescue()
	_record("rescue", null, result.reason)
	if result.reason == "":
		# Another place, as after the stairs.
		_revision = 0
		_pending.clear()
	return result


## The refusal pick_up would give now, by the real weight, which is also the one shown.
##
## `observed_id` stays a Variant so a float or bool reaches the world unconverted and is
## refused there; an int parameter would turn 1.0 or true into handle 1.
func query_pick_up(observed_id: Variant) -> String:
	return _world.query_pick_up(observed_id)


## observed_id: int (a nonzero row, or BagContract.WHOLE_BAG), action: String from
## BagContract, x/y: int cell for move only. Values pass through unconverted: a typed
## int parameter would turn 0.4 or true into a valid handle, so Rust checks the types.
func bag_action(observed_id: Variant, action: Variant, x: Variant = -1, y: Variant = -1) -> String:
	var result: String = _world.bag_action(observed_id, action, x, y)
	_record("bag_action", [observed_id, action, x, y], result)
	objects = _world.object_snapshot()
	return result


## What the fallen body, open chest, sack or cart `source_id` (its observed_id) offers from here:
## {reason: String, items: Array[Dictionary]}. Rows have the keys of a bag row, with
## take / take_equip / take_use as their actions. An emptied one has reason "" and no items, a shut chest "closed", a cart somebody pulls "pulled". A sack goes with its last piece.
## Changes nothing. The same untyped handles as bag_action.
func query_loot(source_id: Variant) -> Dictionary:
	return _world.query_loot(source_id)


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
	objects = _world.object_snapshot()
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
	objects = _world.object_snapshot()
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
	objects = _world.object_snapshot()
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
		_pending.append(event)
	_trim(events)


## Events from advance that the view has not handled yet.
func take_events() -> Array[Dictionary]:
	var taken := _pending
	_pending = []
	return taken


## Reads the world once per frame. Returns the known land entries that changed since the
## last call, {Vector2i cell: {ground, feature, corners: Vector4i, visible}}; merge, never replace.
func observe() -> Dictionary:
	snapshot = _world.snapshot()
	objects = _world.object_snapshot()
	if _world.has_method("stairs_snapshot"):
		stairs = _world.stairs_snapshot()
	if _world.has_method("money"):
		money = _world.money()
	paused = snapshot.paused
	var changed := {}
	if snapshot.land_revision != _revision:
		changed = _world.land(_revision)
		_revision = snapshot.land_revision
	return changed


## The same public entry as in observe(), or {} for a cell never seen.
func land_at(cell: Vector2i) -> Dictionary:
	return _world.land_at(cell)


## All known land straight from the world, without the merge. For checks.
func known_land() -> Dictionary:
	return _world.land(0)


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
