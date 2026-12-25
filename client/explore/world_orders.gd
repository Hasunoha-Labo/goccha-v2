extends RefCounted
## One order on one target in the world, as v1's app_auto_walk.gd carried it out: walk until
## the world says the target is in reach, then do the one thing asked, once. The target keeps
## the handle it was given under and is looked up anew in every observation; when it is out of
## sight, or is no longer the kind of thing that was chosen, the order ends. Another target
## never takes its place.
##
## An order and the walk it began end together, in `end`, and there is no other way out of one:
## whatever moves the character next begins anew, after it. A walk without an order is the
## world's own and is not known here.
##
## Whether the character is walking is never read from an observation, which is older than any
## command sent since. An order that arrives tells the world to stop, which it takes as often
## as it is told, and from then on the only walk there can be is the one the order began and
## the world took (`_goal`). What is read from the observation is only what changes while the
## world runs (where everyone stands, who is in sight, the stairs at hand), and `advance`
## alone, called right after each observation, reads where the world leads the character.
##
## The world decides every reach. Only APPROACH, which asks for nothing but nearness, the
## stairs, whose query names no stair, a pick-up, which the hand takes from nearer than the
## world would let it (`take_within`), and a chest, which is opened from its front, measure a
## distance here.
##
## A chest or a sack never moves, so an order on one stands while it is remembered, also out of sight.
## So does one on a cart that was left standing. Taken along by somebody meanwhile, it is either seen
## again elsewhere, and followed or refused like any other target, or the walk ends where it stood.

const Pointer := preload("res://explore/world_pointer.gd")
const PickupHud := preload("res://explore/pickup_hud.gd")

const ATTACK := "attack"
const PICK_UP := "pick_up"
const STAIRS := "stairs"
const LOOT := "loot"
const TRADE := "trade"
const TALK := "talk"
const OPEN := "open"
const APPROACH := "approach"
const MOVE := "move"
## What only opens a window to look into, which the paused world allows too.
const LOOKS := [LOOT, TRADE, TALK]

## A moving target is followed anew once it is this far from where the walk leads [tiles].
const STRAY := 0.25
## Where an approach ends [tiles]: beside a living foe, not on it. The walk is told to stop as far
## before it as the character then still goes.
const BESIDE := 1.25
## While the body recovers from its last blow the world says only that it is busy, and a
## shopkeeper on their way is no more ready. Nearer than this the walk holds meanwhile, so it does
## not run into either [tiles].
const HOLD := 0.9
## The stairs' own reach, as the world's passage rule has it [tiles].
const STAIR_REACH := 1.0
## The walk up to a thing ends this much of `take_within` from it, on the side the character
## comes from: the hand takes it from the first place seen within `take_within`, which no
## step of the walk, however long, then carries past.
const SHORT := 0.8
## Where the character stands to open a chest, before the middle of it, and how near to that is
## near enough [tiles]. The world lets a lid be lifted from the next cell, corners included, and
## takes a walk to no place nearer than this to what fills a cell.
const FRONT := 0.83
const AT_FRONT := 0.03

## A result worth telling, in words.
signal told(message: String)
## The character stands at the stairs it was sent to use.
signal stairs_reached
## The world has taken the opening of the chest `id`.
signal chest_opened(id: int)
## The body, open chest, sack or cart `source_id` is within reach, or the world gave another reason not to search it.
signal body_reached(source_id: int)
## The resident `partner_id` is within reach to trade with, or the world gave another reason not to.
signal trader_reached(partner_id: int)
## The same for one to talk with.
signal talker_reached(partner_id: int)

## A thing is picked up from no farther than this, where the hand goes down to it [tiles].
## The world would give it from anywhere in its own reach, so the walk goes on that far, and
## where the way ends sooner the thing is taken from there.
var take_within := 1.0

var _port: RefCounted
var _verb := ""
var _target := {}
## Where the walk this order began leads, or INF while it has none: before it began, and once
## it was ended.
var _goal := Vector3.INF
## The walk under way leads to where the hand takes the thing from, not to the thing.
var _closing := false


func _init(port: RefCounted) -> void:
	_port = port


func active() -> bool:
	return _verb != ""


## Ends any earlier order first. The walk starts at once, also while the world is paused; what
## was asked for happens in the next observation in which the world runs and allows it, and a
## body or a shopkeeper within reach is turned to at once.
func give(verb: String, target: Dictionary) -> void:
	end()
	var point := where(target)
	if not point.is_finite():
		return
	if verb == MOVE:
		if not _port.move_to(point):
			told.emit("そこへは到達できない")
		return
	_verb = verb
	_target = target
	# An order takes the place of whatever walk there was, the world's own to a place as well:
	# within reach the character stands until the world allows what was asked, and a way the
	# world refuses leaves it standing too.
	_port.stop()
	var answer := _answer(point)
	if answer == "out_of_reach":
		_walk(_beside(point))
	elif verb in LOOKS and answer != "busy" and not _drifts():
		# Within reach it opens at once, before a key in the same frame can turn to something else.
		_finish()


## Ends the order, and with it the walk it began.
func end() -> void:
	if _goal.is_finite():
		_port.stop()
	_verb = ""
	_target = {}
	_goal = Vector3.INF
	_closing = false


## Called once per observation.
func advance() -> void:
	if _verb == "" or (_port.paused and _verb not in LOOKS):
		return
	var point := where(_target)
	if not point.is_finite():
		end()
		return
	match _answer(point):
		"":
			if _verb == PICK_UP:
				_take(point)
			elif _verb == OPEN and not _port.chest(_target.id).opened:
				_step_up(_front(), AT_FRONT, _front())
			elif not (_verb in LOOKS and _drifts()):
				_finish()
		"out_of_reach":
			_walk(_beside(point))
		"busy":
			# Once: the order then has no walk until the target is out of reach again.
			if _goal.is_finite() and _near(point, HOLD + _port.coast()):
				_port.stop()
				_goal = Vector3.INF
		var reason:
			var verb := _verb
			end()
			if verb == PICK_UP and PickupHud.REASONS.has(reason):
				told.emit("拾えなかった　%s" % PickupHud.REASONS[reason])
			elif verb == OPEN:
				told.emit("今は開けられない")


## Where the target is now, or INF once it is out of sight or something else than was chosen.
func where(target: Dictionary) -> Vector3:
	if target.get("kind", "") in [Pointer.STAIRS, Pointer.GROUND]:
		return target.point
	var row := _row(target)
	return Vector3.INF if row.is_empty() else _port.point(row.position, 0)


## The target as the world shows it now, or {} once `where` is INF.
func _row(target: Dictionary) -> Dictionary:
	var rows: Array = []
	match target.get("kind", ""):
		Pointer.FOE, Pointer.BODY:
			rows = _port.objects.get("combatants", []).filter(func(row: Dictionary) -> bool:
				return (row.phase == "fallen") == (target.kind == Pointer.BODY))
		Pointer.ITEM:
			rows = _port.objects.items
		Pointer.PERSON:
			rows = _port.objects.residents
		Pointer.CHEST:
			return _port.chest(target.id)
		Pointer.SACK:
			return _port.sack(target.id)
		Pointer.CART:
			return _port.cart(target.id)
	for row: Dictionary in rows:
		if row.observed_id == target.id and row.get("visible", true):
			return row
	return {}


## What the world answers to the order now: "" when it can be done.
func _answer(point: Vector3) -> String:
	match _verb:
		ATTACK:
			return _port.query_attack(_target.id)
		PICK_UP:
			# What the hand can carry it finds out by lifting, once and told after.
			var reason: String = _port.query_pick_up(_target.id)
			return "" if reason in ["too_heavy", "no_space"] else reason
		STAIRS:
			return "" if at_stairs(_target) else "out_of_reach"
		LOOT:
			# Any other reason is told by the window that asks again.
			return _search_answer()
		OPEN:
			var row: Dictionary = _port.chest(_target.id)
			if row.opened:
				return _search_answer()
			return _port.query_open_chest(_target.id) if row.visible else "out_of_reach"
		TRADE, TALK:
			# The world lets the two trade or talk while the other is walking by, and a moment later
			# they are out of reach. The order goes along with them until they stand. From too far to tell
			# who it is, the world says nothing of either.
			if not _port.is_near(_row(_target).position):
				return "out_of_reach"
			var reason: String = (_port.query_trade(_target.id) if _verb == TRADE else _port.query_talk(_target.id)).reason
			if reason == "" and _row(_target).velocity != Vector2.ZERO:
				return "busy"
			return "out_of_reach" if reason == "out_of_reach" else ""
	return "" if _near(point, BESIDE + (_port.coast() if _goal.is_finite() else 0.0)) else "out_of_reach"


func _search_answer() -> String:
	if not _row(_target).get("visible", true):
		return "out_of_reach"
	return "out_of_reach" if _port.query_loot(_target.id).reason == "out_of_reach" else ""


## Where to walk to for a target at `point`: a chest stands on its ground, so to its front.
func _beside(point: Vector3) -> Vector3:
	return _front() if _target.kind == Pointer.CHEST else point


## The ground before the lock of the chest that is asked for: in its own cell where it leaves that free.
func _front() -> Vector3:
	var row: Dictionary = _port.chest(_target.id)
	return _port.point(row.position, 0) + Vector3(sin(row.heading), 0.0, cos(row.heading)) * (FRONT if row.blocks else 0.0)


## Whether the stairs the world offers now are these.
func at_stairs(target: Dictionary) -> bool:
	return _port.stairs.available and _near(target.point, STAIR_REACH)


func _finish() -> void:
	var verb := _verb
	var target := _target
	# The character stands for what was asked: the walk ends with the order. A blow the world
	# takes ends the walk itself.
	if verb == ATTACK and _port.attack(target.id) == "":
		_goal = Vector3.INF
	end()
	match verb:
		PICK_UP:
			# From where the order was given its name may not have been told.
			var picked := Pointer.called(Pointer.ITEM, _row(target))
			var reason: String = _port.pick_up_by_hand(target.id)
			told.emit("%sを拾った" % picked if reason == "" else
					"拾えなかった　%s" % PickupHud.REASONS.get(reason, "今は拾えない"))
		STAIRS:
			stairs_reached.emit()
		OPEN:
			# It may stand open by now; then there is only what is in it to look at.
			if _port.chest(target.id).opened:
				body_reached.emit(target.id)
			elif _port.open_chest(target.id) == "":
				chest_opened.emit(target.id)
			else:
				told.emit("今は開けられない")
		LOOT:
			body_reached.emit(target.id)
		TRADE:
			trader_reached.emit(target.id)
		TALK:
			talker_reached.emit(target.id)


## The world would give the thing now. The hand takes it from `take_within`: farther off the
## walk goes on to it, and where the walk ended sooner or the world refuses one, it is taken
## from where the character stands. An unidentified thing too heavy or with no place left is
## found out by that lifting, wherever it is asked.
func _take(point: Vector3) -> void:
	var back: Vector3 = _port.player_point() - point
	_step_up(point, take_within, point + Vector3(back.x, 0.0, back.z) * (take_within * SHORT / maxf(_flat(back), 0.001)))


## Finishes within `near` of `point`, or where the walk to `stand` ends sooner.
func _step_up(point: Vector3, near: float, stand: Vector3) -> void:
	if _near(point, near):
		_finish()
	elif _closing:
		if _port.snapshot.player.destination == null:
			_finish()
	else:
		if _port.move_to(stand):
			_goal = stand
			_closing = true
		else:
			_finish()


func _walk(point: Vector3) -> void:
	if _goal.is_finite() and _flat(point - _goal) <= STRAY:
		# The walk is still under way, or it ended where the target stays out of reach: the
		# world stopped it, and the view marks where. What was asked is not done after all.
		# Only `advance` comes here, on an observation newer than the walk.
		if _port.snapshot.player.destination == null:
			end()
		return
	if _port.move_to(point):
		_goal = point
	else:
		# The walk toward where the target was ends with the order.
		end()
		told.emit("そこへは到達できない")


## The character still runs on from what it did before, and may leave the reach it is in: a window
## that shows what is in reach waits until it stands.
func _drifts() -> bool:
	return not _goal.is_finite() and _port.coast() > 0.0


func _near(point: Vector3, tiles: float) -> bool:
	return _flat(point - _port.player_point()) <= tiles


static func _flat(by: Vector3) -> float:
	return Vector2(by.x, by.z).length()
