extends Control
## The menu a short right click opens on what lies under the pointer, after v1's
## hud_context_menu.gd open_tile_menu: the target's name above the things that can be done to
## it now. Opening it orders nothing. The world goes on behind it, as in v1, so the menu closes
## when its target is gone or changed, and an entry names only the target it was opened on.
##
## Only orders the world can carry out are listed. Keys: Esc closes the menu and goes no
## further; any other key closes it and keeps its usual meaning. A right press outside moves on
## to the world, where it opens the next menu or turns the view.

const Menu := preload("res://explore/inventory/context_menu.gd")
const Card := preload("res://explore/inventory/item_card.gd")
const ItemLook := preload("res://explore/item_look.gd")
const MaterialLooks := preload("res://explore/material_looks.gd")
const PickupHud := preload("res://explore/pickup_hud.gd")
const Orders := preload("res://explore/world_orders.gd")
const Pointer := preload("res://explore/world_pointer.gd")
const UiStyle := preload("res://explore/ui/ui_style.gd")

## The bridge names a creature by its kind alone.
const CREATURES := {"iron_beetle": "鉄甲虫", "cave_bat": "洞窟コウモリ"}
## v1 data/tiles names where v1 has the same ground.
const GROUNDS := {"grass": "草地", "road": "街道", "dirt": "土", "stone": "石床", "water": "水辺", "rock": "岩場"}
const FEATURES := {"tree": "木", "house": "家", "fence": "柵", "stones": "飛び石", "landmark": "灯の塔"}
const MODIFIERS := [KEY_SHIFT, KEY_CTRL, KEY_ALT, KEY_META]

## An entry was chosen: `verb` is one of Orders' or the three below.
signal chosen(verb: String, target: Dictionary)
## The menu or its card took a key, which reaches nothing else.
signal keyed
const OPEN_BAG := "open_bag"
const STAND := "stand"
## Opens the window over everything within reach on the ground.
const LOOK_AROUND := "look_around"

var menu := Menu.new()
var card := Card.new()
var target := {}
var _port: RefCounted
var _orders: Orders
## The picture of an appearance key, a material and whether it is broken, or null.
var _picture: Callable
var _at := Vector2.ZERO
## The item whose card is shown, and the target it belongs to.
var _read := {}


func _init(port: RefCounted, orders: Orders, picture: Callable) -> void:
	_port = port
	_orders = orders
	_picture = picture
	name = "WorldMenu"
	mouse_filter = MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	theme = UiStyle.build_theme()
	texture_filter = TEXTURE_FILTER_NEAREST
	menu.name = "TargetMenu"
	card.name = "TargetCard"
	add_child(card)
	add_child(menu)
	menu.keyed.connect(keyed.emit)


## Opens on what `WorldPointer.at` found; nothing opens where nothing can be done.
func open(found: Dictionary, at: Vector2) -> void:
	close()
	if found.kind == Pointer.GROUND:
		found.known = _port.land_at(found.cell)
	var entries := _entries(found)
	if entries.is_empty():
		return
	target = found
	_at = at
	menu.open(at, _title(found), "", entries, _icon(found), _ink(found, UiStyle.WHEAT))


func close() -> void:
	menu.close()
	target = {}
	_read = {}
	card.hide_card()


func is_open() -> bool:
	return menu.visible


## Whether the menu, or the card an entry of it left on the screen, shows.
func shows() -> bool:
	return menu.visible or not _read.is_empty()


## Called once per observation.
func refresh() -> void:
	if not menu.visible:
		target = {}
	elif target.has("id") and not _orders.where(target).is_finite():
		close()
	if not _read.is_empty():
		if _orders.where(_read).is_finite():
			card.watch(_read.id, _item_rows.bind(_read))
			card.layout(size, _at)
		else:
			close()


func _input(event: InputEvent) -> void:
	if not menu.visible and _read.is_empty():
		return
	if event is InputEventKey:
		if event.pressed and not event.echo and event.physical_keycode not in MODIFIERS:
			var reading := not menu.visible
			close()
			if reading and event.physical_keycode == KEY_ESCAPE:
				get_viewport().set_input_as_handled()
				keyed.emit()
	elif event is InputEventMouseButton and event.pressed:
		if not menu.visible or (event.button_index != MOUSE_BUTTON_LEFT and not menu.holds(event.position)):
			close()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_WINDOW_FOCUS_OUT or what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		close()


func _title(found: Dictionary) -> String:
	match found.kind:
		Pointer.FOE:
			return CREATURES.get(found.kind_key, "敵")
		Pointer.BODY:
			return "%sの亡骸" % CREATURES.get(found.kind_key, "敵")
		Pointer.ITEM, Pointer.PERSON:
			return found.name
		Pointer.CHEST:
			return "宝箱"
		Pointer.SACK:
			return "荷物袋"
		Pointer.CART:
			return "荷車"
		Pointer.SELF:
			return "自分"
		Pointer.STAIRS:
			return "迷宮の入口" if found.down else "地上への階段"
	var known: Dictionary = found.known
	return FEATURES.get(known.feature, GROUNDS.get(known.ground, "地面"))


func _icon(found: Dictionary) -> Texture2D:
	if found.kind != Pointer.ITEM:
		return null
	var item := _item(found.id)
	return _picture.call(ItemLook.public_key(item), ItemLook.public_material(item), ItemLook.public_broken(item))


## What the name of an item is written in; `plain` for all else.
func _ink(found: Dictionary, plain: Color) -> Color:
	return MaterialLooks.ink(ItemLook.public_material(_item(found.id)), plain) if found.kind == Pointer.ITEM else plain


func _entries(found: Dictionary) -> Array:
	match found.kind:
		Pointer.FOE:
			return _foe_entries(found)
		Pointer.BODY:
			return _body_entries(found)
		Pointer.CHEST:
			return _chest_entries(found)
		Pointer.SACK:
			return _sack_entries(found)
		Pointer.CART:
			return _cart_entries(found)
		Pointer.PERSON:
			return _person_entries(found)
		Pointer.ITEM:
			return _pile_entries(found)
		Pointer.STAIRS:
			return _stairs_entries(found)
		Pointer.SELF:
			return _self_entries(found)
	# As in v1, land the character does not know offers nothing.
	if found.known.is_empty():
		return []
	return [_entry("近づく" if FEATURES.has(found.known.feature) else "ここへ移動", Orders.MOVE, found)]


func _foe_entries(found: Dictionary) -> Array:
	var far: bool = _port.query_attack(found.id) == "out_of_reach"
	var entries := [_entry("近づいて攻撃する" if far else "攻撃する", Orders.ATTACK, found, UiStyle.ROSE)]
	if far:
		entries.append(_entry("近づく", Orders.APPROACH, found))
	return entries


func _body_entries(found: Dictionary) -> Array:
	# What the world says of the body now; the window it opens reads it again.
	var inside: Dictionary = _port.query_loot(found.id)
	var reason: Variant = inside.get("reason", "unavailable")
	var entries := []
	if reason == "" and inside.get("items", []).is_empty():
		entries.append({"kind": "note", "label": "空っぽだ", "color": UiStyle.STONE_LIGHT})
	elif reason in ["", "out_of_reach"]:
		entries.append(_entry("漁る" if reason == "" else "近づいて漁る", Orders.LOOT, found, UiStyle.SPRING))
	if reason != "":
		entries.append(_entry("近づく", Orders.APPROACH, found))
	return entries


## A shut chest is only that; what an open one still holds is told from beside it.
func _chest_entries(found: Dictionary) -> Array:
	var row: Dictionary = _port.chest(found.id)
	if row.is_empty():
		return []
	var inside: Dictionary = _port.query_loot(found.id) if row.opened and row.visible else {"reason": "out_of_reach"}
	if row.opened and inside.reason == "":
		return [{"kind": "note", "label": "空っぽだ", "color": UiStyle.STONE_LIGHT}] if inside.items.is_empty() \
				else [_entry("中を見る", Orders.LOOT, found, UiStyle.SPRING)]
	var far: bool = row.opened or not row.visible or _port.query_open_chest(found.id) != ""
	var verb := "中を見る" if row.opened else "開ける"
	var entries := [_entry("近づいて" + verb if far else verb, Orders.LOOT if row.opened else Orders.OPEN, found, UiStyle.SPRING)]
	if far:
		entries.append(_entry("近づく", Orders.APPROACH, found))
	return entries


## A sack is never shut and never empty, and tells what is in it only within reach.
func _sack_entries(found: Dictionary) -> Array:
	if _port.query_loot(found.id).reason == "":
		return [_entry("開ける", Orders.LOOT, found, UiStyle.SPRING)]
	return [_entry("近づいて開ける", Orders.LOOT, found, UiStyle.SPRING), _entry("近づく", Orders.APPROACH, found)]


## A cart stands open and tells what is in it only within reach, and nothing while somebody pulls it.
func _cart_entries(found: Dictionary) -> Array:
	var inside: Dictionary = _port.query_loot(found.id)
	if inside.reason == "":
		return [{"kind": "note", "label": "空っぽだ", "color": UiStyle.STONE_LIGHT}] if inside.items.is_empty() \
				else [_entry("中を見る", Orders.LOOT, found, UiStyle.SPRING)]
	var approach := _entry("近づく", Orders.APPROACH, found)
	if inside.reason == "pulled":
		return [{"kind": "note", "label": "人が引いている", "color": UiStyle.STONE_LIGHT}, approach]
	return [_entry("近づいて中を見る", Orders.LOOT, found, UiStyle.SPRING), approach]


## Only the one who keeps a shop is traded with, as far as the world says so now.
func _person_entries(found: Dictionary) -> Array:
	var reason: String = _port.query_trade(found.id).reason
	var entries := []
	if reason in ["", "out_of_reach"]:
		entries.append(_entry("取引する" if reason == "" else "近づいて取引する", Orders.TRADE, found, UiStyle.GOLD_LIGHT))
	if reason != "":
		entries.append(_entry("近づく", Orders.APPROACH, found))
	return entries


func _stairs_entries(found: Dictionary) -> Array:
	var here := _orders.at_stairs(found)
	var verb := "迷宮へ下りる" if found.down else "地上へ戻る"
	var entries := [_entry(verb if here else "近づいて" + verb, Orders.STAIRS, found, UiStyle.GOLD_LIGHT)]
	entries[0].hint = (">" if found.down else "<") if here else ""
	if not here:
		entries.append(_entry("近づく", Orders.MOVE, found))
	return entries


func _self_entries(found: Dictionary) -> Array:
	var entries := []
	if _port.snapshot.player.destination != null:
		entries.append(_entry("その場で停止", STAND, found))
	if not _port.objects.bag.items.is_empty():
		entries.append(_entry("鞄を開く", OPEN_BAG, found))
		entries[-1].hint = "Tab"
	return entries


## One body is drawn per pile, so the others at the very same place are listed under it.
func _pile_entries(found: Dictionary) -> Array:
	var place: Vector2i = _item(found.id).position
	var pile: Array = _port.objects.items.filter(func(item: Dictionary) -> bool:
		return item.visible and item.position == place and item.observed_id != found.id)
	# As in v1, among several things at hand the menu also opens the window that lists them.
	var around: Array = [_entry("周囲の品を見る", LOOK_AROUND, found)] \
			if _reach(found.id) == "" and _port.query_ground().items.size() > 1 else []
	if pile.is_empty():
		return _item_entries(found) + around
	var entries: Array = [{"kind": "note", "label": "落ちている品", "color": UiStyle.STONE_LIGHT}]
	for item: Dictionary in [_item(found.id)] + pile:
		var each := found.duplicate()
		each.id = item.observed_id
		each.name = item.name
		entries.append({"kind": "submenu", "label": item.name, "icon": _icon(each), "color": _ink(each, UiStyle.PARCHMENT), "entries": _item_entries(each)})
	return entries + around


func _item_entries(found: Dictionary) -> Array:
	var reason := _reach(found.id)
	var take := _entry("近づいて拾う" if reason == "out_of_reach" else "拾う", Orders.PICK_UP, found, UiStyle.SPRING)
	if reason != "" and reason != "out_of_reach":
		take.label = "拾う（%s）" % PickupHud.REASONS.get(reason, "今は拾えない")
		take.disabled = true
	var read := _entry("情報を見る", "", found, UiStyle.SKY_LIGHT)
	read.callback = _show_card.bind(found)
	return [take, read]


func _entry(label: String, verb: String, found: Dictionary, color := UiStyle.PARCHMENT) -> Dictionary:
	return {"label": label, "color": color, "callback": func() -> void: chosen.emit(verb, found)}


func _item(id: int) -> Dictionary:
	for item: Dictionary in _port.objects.items:
		if item.observed_id == id:
			return item
	return {}


func _show_card(found: Dictionary) -> void:
	_read = found


## What may be said of taking a thing from the ground before a hand tries: whether it is still
## there and within reach. Whether it can be carried is told only once the hand has tried.
func _reach(id: int) -> String:
	var reason: String = _port.query_pick_up(id)
	return reason if reason in ["unavailable", "out_of_reach"] else ""


## What the card tells of a thing on the ground: its name, its look and whether a hand reaches it
## now. Its weight shows in the window over the ground and in the bag.
func _item_rows(found: Dictionary) -> Array:
	var reason := _reach(found.id)
	return [[_item(found.id).name, _ink(found, UiStyle.PARCHMENT), 13, true],
		["手が届く" if reason == "" else PickupHud.REASONS.get(reason, "今は拾えない"), UiStyle.STONE_LIGHT, 12, false],
		["性能は、鞄に入れると分かる。", UiStyle.PARCHMENT_DIM, 12, false]]
