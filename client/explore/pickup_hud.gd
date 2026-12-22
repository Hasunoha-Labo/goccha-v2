extends Label
## What G picks up, and the prompt for the bag. G and Tab follow v1's key_config.gd.
## G takes the first visible thing the bridge hasn't ruled out as distant, in the observer's
## order; X moves on to the next. With nothing at hand G sends the character to the first thing
## in sight no farther than `walk_up`, and to a thing at hand too when it lies farther off than
## the hand goes down to one (`take_within`), unless a key steers or a window is open
## (`at_once`). A ring on the ground marks what G would take, and the window over the ground
## (loot/loot_panel.gd) lists what lies at the feet. Tab only opens and closes the bag; the
## folio (inventory/inventory.gd) shows it and takes every bag operation.
##
## The prompt stays in the strip along the top, beside v1's compass and clock on the right, whose
## room is kept free unless the status panel leaves too little of it.

signal feedback(message: String)
## G asks for `item` ({kind, id, name}, as WorldPointer names it), which is out of reach, or
## farther off than the hand takes one from.
signal fetch(item: Dictionary)

## The key that opens and closes the bag. The prompt and the folio name it from here.
const BAG_KEY := KEY_TAB

const REASONS := {
	"unavailable": "今は拾えない",
	"out_of_reach": "手が届かない",
	"too_heavy": "重すぎる",
	"no_space": "鞄に空きがない",
}

## v1's compass and clock with their margin: 175 units from the right edge at 1360 wide.
const CLOCK_WIDTH := 176.0
const GAP := 12.0
const MARGIN := 12.0
## The strip the play area leaves to the HUD (explore/tests/render_checks.gd).
const STRIP := 100.0
## Less room than this does not hold the prompt, so it takes the clock's room too.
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
## What G fetches when nothing is at hand, or {}.
var _far := {}
## The names of the things at hand, and how far off each lies [tiles].
var _choices: Dictionary[int, String] = {}
var _off: Dictionary[int, float] = {}
var _open := false


static func bag_key_text() -> String:
	return OS.get_keycode_string(BAG_KEY)


func is_bag_open() -> bool:
	return _open


func _ready() -> void:
	name = "Pickup"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	text = "%s  鞄を開く" % bag_key_text()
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


## What the ring on the ground marks: the thing G would take or fetch, or 0.
func marked() -> int:
	return target if target else _far.get("id", 0)


func refresh(port: RefCounted) -> void:
	_choices.clear()
	_off.clear()
	_far = {}
	for item: Dictionary in port.objects.items:
		if not item.visible:
			continue
		var reason: String = port.query_pick_up(item.observed_id)
		if reason == "out_of_reach":
			if _far.is_empty() and _flat(port.point(item.position, 0) - port.player_point()) <= walk_up:
				_far = {"kind": "item", "id": item.observed_id, "name": item.name}
		# The fallen are told so before any distance, about everything in sight.
		elif reason != BagContract.FALLEN:
			_choices[item.observed_id] = item.name
			_off[item.observed_id] = _flat(port.point(item.position, 0) - port.player_point())
	if not _choices.has(target):
		target = 0 if _choices.is_empty() else _choices.keys()[0]
	var bag: Dictionary = port.objects.bag
	if not _has_bag_display(bag):
		_open = false
	visible = not _open and (target != 0 or not bag.items.is_empty())
	_place()


static func _flat(by: Vector3) -> float:
	return Vector2(by.x, by.z).length()


func _place() -> void:
	if not visible or not is_inside_tree():
		return
	var right := get_parent_area_size().x
	if right - CLOCK_WIDTH - _left_edge() >= MIN_ROOM:
		right -= CLOCK_WIDTH
	size = get_combined_minimum_size()
	position = Vector2(right - GAP - PAD - size.x, MARGIN + PAD).floor()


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


## Alt shows what can be taken (object_view.gd), so G and X work while it is held.
func handle(event: InputEventKey, port: RefCounted) -> bool:
	if not event.pressed or event.echo or event.is_command_or_control_pressed():
		return false
	if event.alt_pressed and event.physical_keycode == BAG_KEY:
		return false
	match event.physical_keycode:
		BAG_KEY:
			if not _has_bag_display(port.objects.bag):
				return false
			_open = not _open
		KEY_X:
			if _choices.size() < 2:
				return false
			var ids := _choices.keys()
			target = ids[(ids.find(target) + 1) % ids.size()]
		KEY_G:
			if port.paused or marked() == 0:
				return false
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
		_:
			return false
	return true
