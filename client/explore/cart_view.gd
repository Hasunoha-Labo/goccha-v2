extends Node3D
## The hand carts the character knows of (#115): level behind whoever pulls one, tipped back on its
## tail with the shafts in the air where it was left. One left out of sight keeps its shape under the
## filter of remembered things. One last seen in somebody's hands has gone with them, so it is not
## drawn. All are drawn alike: nothing here says whether anything is in one.
##
## The piece comes from the furniture list, which is read when the first cart is seen and not before.

const LandView := preload("res://explore/land_view.gd")
const ObjectView := preload("res://explore/object_view.gd")
const FURNITURE := "res://furniture/furniture.gd"
const PIECE := "hand_cart"
## v1 drew it for its own rooms. This is its size beside a person of 170 cm.
const SIZE := 1.2
## How far back it leans when nobody holds the shafts [rad].
const TIPPED := 0.62
## How far it sinks into the ground it rests on [m].
const SUNK := 0.015
## Drawn, it follows what is seen of it at this speed at most [m/s] and turns this fast [rad/s]:
## faster than anybody walks, so only a jump round a corner is spread over some frames. Further than
## `APART` [m] it is simply where it is seen again.
const CATCH_UP := 5.0
const TURN := 8.0
const APART := 1.5
## How long it takes to be lifted or let down, from level to tipped [s].
const TIP_SECONDS := 0.3


class Cart extends Node3D:
	var body := MeshInstance3D.new()
	## From level, 0, to tipped back, 1.
	var tip := 0.0
	var yaw := 0.0
	## What stands on its place, tipped by `w`: the middle, and in height the lowest edge.
	var rests := Vector4(0.0, 0.0, 0.0, -1.0)
	## How much it looks remembered, 0 to 1.
	var memory := 0.0


## The corners of the piece, each once.
var _points := PackedVector3Array()
var _carts: Dictionary[int, Cart] = {}


## Shows `port.objects.carts` as of this frame.
func refresh(port: RefCounted, terrain: Node3D, real_delta: float) -> void:
	var present := {}
	for row: Dictionary in port.objects.get("carts", []):
		if row.pulled and not row.visible:
			continue
		var id: int = row.observed_id
		present[id] = true
		var cart := _carts.get(id) as Cart
		var fresh := cart == null
		if fresh:
			cart = _make(id)
		var seen: Vector3 = port.point(row.position, 0)
		var from := Vector3(cart.position.x, 0.0, cart.position.z)
		var step := maxf(real_delta, 0.0)
		var jumps := fresh or from.distance_to(seen) > APART
		var point := seen if jumps else from.move_toward(seen, CATCH_UP * step)
		point.y = terrain.height(point)
		var rest := 0.0 if row.pulled else 1.0
		cart.tip = rest if jumps else move_toward(cart.tip, rest, step / TIP_SECONDS)
		cart.yaw = row.heading if jumps else rotate_toward(cart.yaw, row.heading, TURN * step)
		cart.position = point
		cart.basis = ObjectView.lean(terrain, point)
		cart.body.transform = _pose(cart)
		var target := 0.0 if row.visible else 1.0
		_fade(cart, target if fresh else move_toward(cart.memory, target, step / LandView.DIM))
	for id: int in _carts.keys():
		if not present.has(id):
			_carts[id].free()
			_carts.erase(id)


## What is drawn of cart `id`, or null.
func shown(id: int) -> Node3D:
	return _carts.get(id)


## Every cart drawn, whether in sight or remembered.
func standing() -> Array:
	return _carts.values()


## Tipped, then turned about its middle, with whatever is then its lowest edge on the ground.
func _pose(cart: Cart) -> Transform3D:
	var tipped := Basis(Vector3.RIGHT, -TIPPED * cart.tip).scaled(Vector3.ONE * SIZE)
	if cart.tip != cart.rests.w:
		var box := Transform3D(tipped, Vector3.ZERO) * _points
		var low := box[0]
		var high := box[0]
		for point in box:
			low = low.min(point)
			high = high.max(point)
		cart.rests = Vector4((low.x + high.x) / 2.0, low.y + SUNK, (low.z + high.z) / 2.0, cart.tip)
	var turn := Basis(Vector3.UP, cart.yaw)
	return Transform3D(turn * tipped, turn * -Vector3(cart.rests.x, cart.rests.y, cart.rests.z))


## Only a change is written: at rest the dark of the floor may lie over a cart in sight.
static func _fade(cart: Cart, memory: float) -> void:
	if memory == cart.memory:
		return
	cart.memory = memory
	cart.body.material_overlay = LandView._filter(memory)


func _make(id: int) -> Cart:
	var cart := Cart.new()
	cart.name = "Cart%d" % id
	cart.body.mesh = load(FURNITURE).mesh(PIECE)
	if _points.is_empty():
		var corners := {}
		for corner in cart.body.mesh.get_faces():
			corners[corner] = true
		_points = PackedVector3Array(corners.keys())
	cart.add_child(cart.body)
	add_child(cart)
	_carts[id] = cart
	return cart
