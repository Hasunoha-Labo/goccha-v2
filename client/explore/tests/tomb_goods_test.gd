extends "floor_save_test.gd"
## What lies on the ledge at the great tomb of the game's own crypt, through the real world: it lies on
## the ledge and on the dish and not in them, and a click takes each from the floor beside it, from as
## near as the game's own table asks where the way does not end sooner.

const CryptByStart := preload("res://explore/tests/crypt_by_start.gd")
const Furniture := preload("res://furniture/furniture.gd")
const Pointer := preload("res://explore/world_pointer.gd")
## Round the chamber to where one looks at the ledge from its front.
const TO_THE_LEDGE: Array[Vector2] = [Vector2(19.5, 19.5), Vector2(19.5, 11.5), Vector2(15.9, 10.5)]
const GOODS := ["silver_ring", "spear", "whetstone"]
const NEAR := 0.0001


func _cases() -> Array:
	return [_what_lies_on_the_ledge_is_taken_by_clicks]


func _what_lies_on_the_ledge_is_taken_by_clicks() -> String:
	await _open("tomb")
	var failure := _reach_the_stairs()
	if failure != "":
		return failure
	var port: RefCounted
	for way: Array in CryptByStart.DOWN:
		_use_stairs()
		port = drive.view.port
		if not port.objects.items.is_empty():
			return "told of from the stairs: %s" % [port.objects.items]
		failure = CryptByStart.go(port, way, drive.frame.bind(8 * TICK))
		if failure != "":
			return failure
	failure = CryptByStart.go(port, TO_THE_LEDGE, drive.frame.bind(8 * TICK))
	if failure != "":
		return failure
	drive.frame()
	failure = _lies_on_top()
	if failure != "":
		return failure
	drive.view.orders.take_within = drive.view._taking.take_within_percent / 100.0
	for item: Dictionary in port.objects.items.duplicate(true):
		failure = _click(item)
		if failure != "":
			return failure
	return "" if port.objects.items.is_empty() else "still there: %s" % [port.objects.items]


func _lies_on_top() -> String:
	var port: RefCounted = drive.view.port
	var looks: Array = port.objects.items.map(func(item: Dictionary) -> String: return item.appearance)
	looks.sort()
	if looks != GOODS:
		return "in sight before the ledge: %s" % [looks]
	var ledge: float = Furniture.row("tomb_ledge").tops[0].height
	var dish: float = Furniture.row("clay_dish").tops[0].height
	for item: Dictionary in port.objects.items:
		var lying: Node3D = drive.view.objects.shown(item.observed_id)
		var floor_height: float = drive.view.terrain.height(lying.position)
		var above := ledge + (dish if item.appearance == "silver_ring" else 0.0)
		if absf(lying.position.y - floor_height - above) > NEAR:
			return "%s lies %s above the floor, not %s" % [item.appearance, lying.position.y - floor_height, above]
		# As the ledge does, which looks north.
		var body: Basis = lying.get_node("Body").basis
		if not body.is_equal_approx(Basis(Vector3.UP, PI)):
			return "%s is turned %s" % [item.appearance, body.get_euler()]
	return ""


func _click(item: Dictionary) -> String:
	var view := drive.view
	var body := view.objects.shown(item.observed_id).get_node("Body/Model") as MeshInstance3D
	var pixel: Vector2 = view.camera.unproject_position(body.global_transform * body.mesh.get_aabb().get_center())
	var met: Dictionary = view.pointer.at(pixel)
	if met.get("kind") != Pointer.ITEM and item.appearance == "silver_ring":
		# Its middle is open.
		var shape: PackedVector3Array = body.mesh.get_faces()
		pixel = view.camera.unproject_position(body.global_transform * ((shape[0] + shape[1] + shape[2]) / 3.0))
		met = view.pointer.at(pixel)
	if met.get("kind") != Pointer.ITEM or met.id != item.observed_id:
		return "the pointer over the %s tells %s" % [item.appearance, met]
	drive.click(MOUSE_BUTTON_LEFT, pixel)
	for i in 300:
		drive.frame()
		if not view.orders.active():
			break
	drive.frame()
	var bag: Array = view.port.objects.bag.items.map(func(own: Dictionary) -> String: return own.appearance)
	print("%s taken from %s, %.2f off" % [item.appearance, drive.here(), drive.here().distance_to(Vector2(item.position) / GocchaExplore.UNITS_PER_TILE)])
	return "" if item.appearance in bag else "after a click on the %s: %s" % [item.appearance, view.port.issued.slice(-4)]
