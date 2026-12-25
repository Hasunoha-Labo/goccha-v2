extends Label
## What G picks up or looks into, and the prompt for the bag and the map. G and Tab follow v1's key_config.gd.
## G takes the first visible thing the bridge hasn't ruled out as distant, in the observer's
## order; X moves on to the next. With nothing at hand G sends the character to the first thing
## in sight no farther than `walk_up`, and to a thing at hand too when it lies farther off than
## the hand goes down to one (`take_within`), unless a key steers or a window is open
## (`at_once`). Where none of these things can be taken along, G looks into the nearest of what
## holds goods in sight, no farther than `walk_up` either: whatever the world says can be looked
## into, of any kind; without one G says why the thing stays. One that its own window has shown to be
## empty is passed over; one never looked into is not, so passing one over tells nothing new. A ring
## on the ground marks what G would take or look into, one at a time, and the window over the ground
## (loot/loot_panel.gd) lists what lies at the feet. Tab only opens and closes the bag; the folio
## (inventory/inventory.gd) shows it and takes every bag operation.
##
## The prompt stays in the strip along the top, left of the clock and the compass, or below them where
## the status panel leaves too little of it.

signal feedback(message: String)
## G asks for `item` ({kind, id, name}, as WorldPointer names it), which is out of reach, or
## farther off than the hand takes one from.
signal fetch(item: Dictionary)
## G asks to look into what the player sees as `id`, as a click on it does.
signal search(id: int)

const KeyNames := preload("res://explore/ui/key_names.gd")

const REASONS := {
	"unavailable": "今は拾えない",
	"out_of_reach": "手が届かない",
	"too_heavy": "重すぎる",
	"no_space": "鞄に空きがない",
}

const CompassClock := preload("res://explore/ui/compass_clock.gd")
## The clock and the compass with their margin, as wide as they are on the screen.
const CLOCK_WIDTH := CompassClock.MARGIN + CompassClock.LINE.size.x
const GAP := 12.0
const MARGIN := 12.0
## The strip the play area leaves to the HUD (explore/tests/render_checks.gd).
const STRIP := 100.0
## Another holder of goods takes the place of the marked one only when it is this much nearer
## [tiles], so that the mark does not jump to and fro between two on the way past them.
const CLEARLY := 0.25
## Less room than this does not hold the prompt.
const MIN_ROOM := 160.0
const PAD := 10.0

## The thing at hand that G takes, or 0.
var target := 0
## How far off G still fetches a thing [tiles].
var walk_up := 0
## The hand takes a thing from no farther than this [tiles]; G walks up to one farther off.
var take_within := 1.0
## Whether G takes where the character stands, as it does under a window: a key steers the
## character, or a window that shows what is taken is open over the world. The bag is asked
## here. Nothing then walks or kneels, and the thing rises to the body.
var at_once := func() -> bool: return false
## Whether a window or a talk lies over the world, under which G looks into nothing. The bag is
## asked here.
var covered := func() -> bool: return false
## What G looks into, since no thing near it can be taken along, or 0.
var holder := 0
## What G fetches when nothing is at hand, or {}.
var _far := {}
## The names of the things at hand, and how far off each lies [tiles].
var _choices: Dictionary[int, String] = {}
var _off: Dictionary[int, float] = {}
var _open := false
## Those whose window showed nothing in them the last time.
var _emptied: Dictionary[int, bool] = {}


func is_bag_open() -> bool:
	return _open


func _ready() -> void:
	name = "Pickup"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	KeyNames.follow(self, func() -> void: text = "%s 鞄　%s 地図" % [KeyNames.of("bag"), KeyNames.of("chart")])
	add_theme_color_override("font_color", Color("f7da94"))
	add_theme_constant_override("outline_size", 3)
	add_theme_color_override("font_outline_color", Color("1e1621"))
	var panel := StyleBoxFlat.new()
	panel.bg_color = Color("161620d8")
	panel.set_corner_radius_all(4)
	panel.set_expand_margin_all(PAD)
	add_theme_stylebox_override("normal", panel)


## What stands on the left may change after the prompt's own refresh, so each frame places it.
func _process(_delta: float) -> void:
	_place()


## What the ring on the ground marks: the thing G would take or fetch, or look into, or 0.
func marked() -> int:
	return holder if holder else target if target else _far.get("id", 0)


## The window on `id` showed what is in it.
func looked_into(id: int, empty: bool) -> void:
	if empty:
		_emptied[id] = true
	else:
		_emptied.erase(id)


func refresh(port: RefCounted) -> void:
	_choices.clear()
	_off.clear()
	var far: Array[Dictionary] = []
	for item: Dictionary in port.objects.items:
		if not item.visible:
			continue
		var reason: String = port.query_pick_up(item.observed_id)
		if reason == "out_of_reach":
			if _flat(port.point(item.position, 0) - port.player_point()) <= walk_up:
				far.append(item)
		# The fallen are told so before any distance, about everything in sight.
		elif reason != BagContract.FALLEN:
			_choices[item.observed_id] = item.name
			_off[item.observed_id] = _flat(port.point(item.position, 0) - port.player_point())
	_keep_target()
	var bag: Dictionary = port.objects.bag
	if not _has_bag_display(bag):
		_open = false
	holder = 0 if _open or covered.call() else _nearest_holder(port)
	if holder != 0:
		# What cannot be taken along, by the rule of the taking itself, is no choice beside something to
		# look into, neither for G nor for X; and that waits until nothing is left that can.
		var stays := func(id: int) -> bool: return port.query_carry(id) != ""
		for id: int in _choices.keys().filter(stays):
			_choices.erase(id)
		far = far.filter(func(item: Dictionary) -> bool: return not stays.call(item.observed_id))
		if not _choices.is_empty() or not far.is_empty():
			holder = 0
		_keep_target()
	_far = {} if far.is_empty() else {"kind": "item", "id": far[0].observed_id, "name": far[0].name}
	visible = not _open and (target != 0 or not bag.items.is_empty())
	_place()


## The one X chose stays chosen as long as it is a choice.
func _keep_target() -> void:
	if not _choices.has(target):
		target = 0 if _choices.is_empty() else _choices.keys()[0]


## The marked one as long as no other is clearly nearer.
func _nearest_holder(port: RefCounted) -> int:
	var off: Dictionary[int, float] = {}
	var nearest := 0
	for source: Dictionary in port.query_sources():
		var id: int = source.observed_id
		var away := _flat(port.point(source.position, 0) - port.player_point())
		if away <= walk_up and not _emptied.has(id):
			off[id] = away
			if nearest == 0 or away < off[nearest]:
				nearest = id
	return holder if off.has(holder) and off[holder] <= off[nearest] + CLEARLY else nearest


static func _flat(by: Vector3) -> float:
	return Vector2(by.x, by.z).length()


func _place() -> void:
	if not visible or not is_inside_tree():
		return
	var right := get_parent_area_size().x - CLOCK_WIDTH
	var top := MARGIN
	if right - _left_edge() < MIN_ROOM:
		right += CLOCK_WIDTH
		top = CompassClock.MARGIN + CompassClock.LINE.end.y + GAP
	size = get_combined_minimum_size()
	position = Vector2(right - GAP - PAD - size.x, top + PAD).floor()


## Where the strip is free from: past the status panel and the status lines that reach into it.
func _left_edge() -> float:
	var left := 0.0
	for title: String in ["StatusPanel", "Status"]:
		var other: Control = get_parent().get_node_or_null(title)
		if other == null or not other.visible or other.position.y >= STRIP or (other is Label and other.text == ""):
			continue
		# A label keeps the width of its longest text so far; its minimum is today's.
		left = maxf(left, other.position.x + other.get_combined_minimum_size().x)
	return left


func _has_bag_display(bag: Dictionary) -> bool:
	return target != 0 or not bag.items.is_empty() or bag.max_slots != 0 or bag.max_weight_g != 0


## Opens the bag, or closes it. False when there is none to show.
func turn_bag(port: RefCounted) -> bool:
	if not _has_bag_display(port.objects.bag):
		return false
	_open = not _open
	return true


func use(given: Array, port: RefCounted) -> bool:
	if &"bag" in given:
		return turn_bag(port)
	if &"take_next" in given:
		if _choices.size() < 2:
			return false
		var ids := _choices.keys()
		target = ids[(ids.find(target) + 1) % ids.size()]
		return true
	if &"take" not in given:
		return false
	if port.paused or marked() == 0:
		return false
	if holder:
		search.emit(holder)
		return true
	if not target:
		fetch.emit(_far)
		return true
	# The window over the ground may have taken it since the last observation.
	var answer: String = port.query_pick_up(target)
	if answer == "unavailable":
		return true
	var standing: bool = _open or at_once.call()
	# What the world already refuses is told where the character stands.
	if answer == "" and _off.get(target, 0.0) > take_within and not standing:
		fetch.emit({"kind": "item", "id": target, "name": _choices[target]})
		return true
	var result: String = port.pick_up(target) if standing else port.pick_up_by_hand(target)
	if result == "":
		feedback.emit("%sを拾った" % _choices[target])
		# Don't send another command against a stale observation in this frame.
		target = 0
		_choices.clear()
		_off.clear()
		_far = {}
	else:
		feedback.emit("拾えなかった　%s" % REASONS.get(result, "今は拾えない"))
	return true
