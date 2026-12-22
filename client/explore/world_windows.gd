extends Node
## Which window over the world has the pointer and the keys, when a body's window (loot) or a shop's,
## the folio and the world's menu are open at once. A body and a shop are never open together, and
## a shop's window is a loot window to all that is said here. Looked at anew every frame, since every window
## can be dragged and resized: one owner, one card.
##
## Whoever is in the middle of something keeps it: while the folio has a menu open or something
## in the hand, the loot window rests; otherwise the loot window goes first where it covers the
## folio or shows its own menu, and the folio rests as it stands. A resting window starts
## nothing, so the two can never wait for each other, and as soon as the other is done or closed
## it goes on where it was.
##
## The window over a body or the ground stands beside the open folio, so that things go both ways.
## The folio keeps to one page where both pages and that window do not fit side by side.

const Inventory := preload("res://explore/inventory/inventory.gd")
const LootPanel := preload("res://explore/loot/loot_panel.gd")
const WorldMenu := preload("res://explore/world_menu.gd")

## Takes the clicks meant for the resting folio, so that they do not reach the world either.
var shade := Shade.new()
## The exploration scene. Its folio, loot window and menu are read where it keeps them, so
## that whichever it holds now is the one shared.
var _view: Node


class Shade:
	extends Control
	var view: Node

	func _init() -> void:
		name = "FolioShade"
		set_anchors_and_offsets_preset(PRESET_FULL_RECT)
		mouse_filter = MOUSE_FILTER_STOP
		# A wheel over the resting folio would else go on to the camera.
		mouse_force_pass_scroll_events = false
		hide()

	func _has_point(point: Vector2) -> bool:
		return view.inventory.get_children().any(func(part: Node) -> bool:
			return part is Control and part.visible and part.mouse_filter != MOUSE_FILTER_IGNORE \
					and part.get_global_rect().has_point(point))


func _init(view: Node) -> void:
	name = "WorldWindows"
	_view = view
	shade.view = view
	# After the windows have followed the pointer and the observation of this frame.
	process_priority = 1


func _process(_delta: float) -> void:
	share()


func share() -> void:
	var folio: Inventory = _view.inventory
	var loot: LootPanel = _view.shop if _view.shop.visible else _view.loot
	var menu: WorldMenu = _view.menu
	folio.loot = loot
	folio.reserve = loot.least_width() + LootPanel.EDGE if loot.visible else 0.0
	loot.share(folio if folio.book.visible else null, folio.free_room())
	var busy := folio.menu.visible or folio._drag_id != 0 or folio._press_id != 0 or folio._grip_from.x >= 0.0
	var book := folio.book.get_global_rect() if folio.book.is_visible_in_tree() else Rect2()
	if loot.resting != busy:
		loot.resting = busy
	# The folio's menu may reach over the loot window; the folio is before it only while that is open.
	var above := folio.get_index() > loot.get_index()
	if above != folio.menu.visible:
		folio.get_parent().move_child(folio, loot.get_index() if folio.menu.visible else shade.get_index())
	var rests: bool = not busy and (loot.needs_front(book) or loot.dragging())
	if rests == folio.is_processing_input():
		folio.set_process_input(not rests)
		shade.visible = rests
	# The card the world's menu left stays until the next press, the only card meanwhile.
	if rests or menu.shows():
		folio.card.hide_card()
	if menu.shows() or loot.card.visible:
		_view.inspection.defer_card()


func folio_rests() -> bool:
	return shade.visible
