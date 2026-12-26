extends Node3D
## What flies off a struck body (#121): small blocks of its own outside. Which kind is the world's to
## say (Shed in goccha-sim, by the properties of the matter); this file says how each kind flies, how
## many come off and what they look like. To add a kind, add its row to FLIGHT and to MOST_OFF.
##
## The whole way of a piece is worked out as it is thrown, and a picture is a pure function of the
## observed clock: a pause holds the pieces and clear() takes them away. One ring of ROOM pieces serves
## the whole screen. The blows of one tick share it, and a newer blow takes the place of the oldest pieces.

const CELL := 1.0 / 32.0
## The most pieces on the screen at once.
const ROOM := 192
## How each kind flies: `pull` [m/s²] and `drag` [1/s], `bounce` the share of its speed it keeps off the
## ground (below 0 it is gone as it meets it), `air` the longest it flies, `lies` how long it stays where
## it came down and `fades` how long it takes to go [s], `speed` it is thrown at [m/s] and `cells` its
## sides in voxels.
const FLIGHT := {
	"chips": {"pull": 9.8, "drag": 1.0, "bounce": 0.35, "air": 1.2, "lies": 0.5, "fades": 0.3, "speed": 2.9, "cells": Vector3(2.2, 1.2, 1.7)},
	"splinters": {"pull": 9.8, "drag": 1.4, "bounce": 0.22, "air": 1.2, "lies": 0.5, "fades": 0.3, "speed": 3.1, "cells": Vector3(1.0, 1.0, 5.4)},
	"drops": {"pull": 9.8, "drag": 0.9, "bounce": 0.0, "air": 1.2, "lies": 0.7, "fades": 0.4, "speed": 2.5, "cells": Vector3(1.5, 1.5, 1.5)},
	"sparks": {"pull": 9.8, "drag": 4.5, "bounce": 0.4, "air": 0.42, "lies": 0.0, "fades": 0.16, "speed": 6.5, "cells": Vector3(1.0, 1.0, 3.4)},
	"grains": {"pull": 7.0, "drag": 1.6, "bounce": -1.0, "air": 0.7, "lies": 0.0, "fades": 0.2, "speed": 2.3, "cells": Vector3(1.4, 1.4, 1.4)},
}
## By when every piece of a blow is gone [s].
const GONE := 2.3
## How many a plain blow (force 1) knocks off at the most.
const MOST_OFF := {"chips": 12.0, "splinters": 9.0, "drops": 12.0, "sparks": 20.0, "grains": 7.0}
## The share of them that comes off of the weakest blow, and how many more a kill has.
const LEAST_SHARE := 0.2
const KILL := 1.4
## No blow throws more, however hard it is.
const EACH := 28
## Whether bare skin gives off its few red grains. A setting may turn `shows_grains` off.
const SHOWS_GRAINS := true
const RED := [Color("a3242a"), Color("c93230"), Color("e04a42")]
const HOT := [Color("fff6da"), Color("ffe08f"), Color("ffb648")]
## What freshly broken wood is the colour of, and how far a break goes to it from the weathered outside.
const BREAK := Color("fbe9c4")
const FRESH := 0.85
## How much lighter than the outside its broken faces are: small dark specks are lost on the ground.
const LIT := 0.45
## Further than any place reaches [m].
const EVERYWHERE := 8192.0
## A way that ends in rest.
const RESTS := Vector3.INF

var shows_grains := SHOWS_GRAINS
## Answers the ground point below a point, or the point itself outside the land.
var ground := func(point: Vector3) -> Vector3: return Vector3(point.x, 0.0, point.z)
## Where the blocks of the last picture are. A server without a screen keeps none of it.
var shown: Array[Transform3D] = []
var _ring: Array[Dictionary] = []
var _next := 0
## What is drawn before the first blow, and for how many more frames.
var _ahead: Array[MultiMeshInstance3D] = []
var _frames_ahead := 2
var _matte := _field(false)
var _glowing := _field(true)


func _init() -> void:
	clear()


## The first drawing of a material takes 80 ms and more, so that is done as the place is first drawn and
## not at the first blow: one block of either field without any size, which leaves no mark.
func _ready() -> void:
	for field: MultiMeshInstance3D in [_matte, _glowing]:
		var ahead := _blocks(field.multimesh.mesh, 1)
		ahead.multimesh.set_instance_transform(0, Transform3D(Basis.from_scale(Vector3.ZERO), Vector3.ZERO))
		ahead.custom_aabb = AABB(Vector3.ONE * -EVERYWHERE, Vector3.ONE * 2.0 * EVERYWHERE)
		_ahead.append(ahead)


func _process(_delta: float) -> void:
	_frames_ahead -= 1
	if _frames_ahead < 0:
		for one in _ahead:
			one.free()
		_ahead.clear()
		set_process(false)


func clear() -> void:
	_ring.clear()
	shown.clear()
	_next = 0
	_matte.visible = false
	_glowing.visible = false


## How many `kind` a blow of `force` knocks off, of which `part` (0 to 1) went into that.
func count(kind: String, force: float, part: float, killed: bool) -> int:
	if not kind in MOST_OFF or (kind == "grains" and not shows_grains):
		return 0
	var least := 0.0 if kind == "grains" else LEAST_SHARE
	return mini(ceili(MOST_OFF[kind] * lerpf(least, 1.0, part) * force * (KILL if killed else 1.0)), EACH)


## Throws what the blows of one tick knocked off: {kind, count, at, along, out, force, shades, floor}.
## `at` is where it was struck, `along` the way the blow went, `out` the way from the body to the
## striker and `floor` the height the body stands at.
func throw(bursts: Array[Dictionary], tick: float) -> void:
	var asked := 0
	for burst in bursts:
		asked += burst.count
	var fits := minf(1.0, float(ROOM) / maxi(asked, 1))
	for i in bursts.size():
		var burst := bursts[i]
		var rng := RandomNumberGenerator.new()
		rng.seed = hash([int(tick), i, burst.kind, burst.at])
		for one in maxi(floori(burst.count * fits), 1):
			_throw(burst, tick, rng)


func _throw(burst: Dictionary, tick: float, rng: RandomNumberGenerator) -> void:
	var how: Dictionary = FLIGHT[burst.kind]
	# Off to the sides and up, clear of the two bodies, or the one would hide what flies off the other.
	var aside: Vector3 = burst.out.cross(Vector3.UP) * rng.randf_range(-1.0, 1.0)
	var way: Vector3 = (aside + burst.out * rng.randf_range(0.0, 0.6) + burst.along * rng.randf_range(0.0, 0.5) + _scatter(rng) * 0.4
			+ Vector3.UP * rng.randf_range(0.4, 1.4)).normalized()
	var size: Vector3 = how.cells * CELL * rng.randf_range(0.75, 1.2)
	var from: Vector3 = burst.at + _scatter(rng) * 0.05
	var arcs := [[0.0, from, way * how.speed * burst.force * rng.randf_range(0.5, 1.1)]]
	var ends: float = how.air
	while arcs.size() < 3:
		var arc: Array = arcs[-1]
		var lands := _lands(how, arc, burst.floor + size.y * 0.5)
		var spot := ground.call(_at(how, arc, lands)) as Vector3
		if spot.y > from.y:
			# It flew into a wall or a rise higher than itself.
			ends = minf(ends, arc[0] + lands)
			break
		if absf(spot.y - burst.floor) > 0.01:
			lands = _lands(how, arc, spot.y + size.y * 0.5)
			spot = ground.call(_at(how, arc, lands))
		if arc[0] + lands >= how.air:
			break
		if how.bounce < 0.0:
			ends = arc[0] + lands
			break
		spot.y += size.y * 0.5
		var speed := _speed(how, arc, lands)
		var hop: float = -speed.y * how.bounce
		if hop < 0.35 or arcs.size() == 2:
			arcs.append([arc[0] + lands, spot, RESTS])
			ends = arc[0] + lands + how.lies + how.fades
			break
		arcs.append([arc[0] + lands, spot, Vector3(speed.x * 0.5, hop, speed.z * 0.5)])
	var shades: Array = burst.shades
	var piece := {"kind": burst.kind, "tick": tick, "arcs": arcs, "ends": ends, "size": size, "turn": Basis.from_euler(_scatter(rng) * PI),
		"axis": (_scatter(rng) + Vector3.UP * 0.01).normalized(), "spin": rng.randf_range(5.0, 14.0), "shade": shades[rng.randi() % shades.size()]}
	if _ring.size() < ROOM:
		_ring.append(piece)
	else:
		_ring[_next] = piece
		_next = (_next + 1) % ROOM


static func _scatter(rng: RandomNumberGenerator) -> Vector3:
	return Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1))


static func _at(how: Dictionary, arc: Array, t: float) -> Vector3:
	var fall: Vector3 = Vector3.DOWN * (how.pull / how.drag)
	return arc[1] + (arc[2] - fall) * (1.0 - exp(-how.drag * t)) / how.drag + fall * t


static func _speed(how: Dictionary, arc: Array, t: float) -> Vector3:
	var fall: Vector3 = Vector3.DOWN * (how.pull / how.drag)
	return fall + (arc[2] - fall) * exp(-how.drag * t)


## When this arc comes down to `height`: Newton's steps from beyond it, where the way down only steepens.
static func _lands(how: Dictionary, arc: Array, height: float) -> float:
	var above: float = maxf(arc[1].y - height, 0.0)
	var up: float = arc[2].y
	# With the drag it falls slower than this, so begin with the time a fall at its last speed adds.
	var t: float = (up + sqrt(maxf(up * up + 2.0 * how.pull * above, 0.0))) / how.pull * (1.0 + how.drag * 0.3) + 0.01
	for i in 4:
		var down := _speed(how, arc, t).y
		if down > -0.01:
			break
		t = maxf(t - (_at(how, arc, t).y - height) / down, 0.0)
	return t


## Shows every piece as it is at `clock`.
func show_at(clock: float, tps: float) -> void:
	if _ring.is_empty():
		return
	shown.clear()
	var counts := {_matte: 0, _glowing: 0}
	var box := AABB()
	var left := false
	for piece in _ring:
		var age: float = (clock - piece.tick) / tps
		left = left or age < piece.ends
		if age < 0.0 or age >= piece.ends:
			continue
		var place := _place(piece, age)
		var field := _glowing if piece.kind == "sparks" else _matte
		field.multimesh.set_instance_transform(counts[field], place)
		field.multimesh.set_instance_color(counts[field], piece.shade)
		counts[field] += 1
		box = box.expand(place.origin) if not shown.is_empty() else AABB(place.origin, Vector3.ZERO)
		shown.append(place)
	for field: MultiMeshInstance3D in counts:
		field.multimesh.visible_instance_count = counts[field]
		field.custom_aabb = box.grow(0.2)
		field.visible = counts[field] > 0
	if not left:
		_ring.clear()
		_next = 0


## The block a piece is `age` seconds after the blow.
static func _place(piece: Dictionary, age: float) -> Transform3D:
	var how: Dictionary = FLIGHT[piece.kind]
	var arcs: Array = piece.arcs
	var i := arcs.size() - 1
	while arcs[i][0] > age:
		i -= 1
	var arc: Array = arcs[i]
	var rests: bool = arc[2] == RESTS
	var size: Vector3 = piece.size * minf((piece.ends - age) / how.fades, 1.0)
	var turn: Basis
	if rests:
		turn = Basis(Vector3.UP, piece.spin)
		if piece.kind == "drops":
			size *= Vector3(1.7, 0.35, 1.7)
	elif piece.kind == "sparks":
		var way := _speed(how, arc, age - arc[0])
		turn = Basis.looking_at(way, Vector3.RIGHT if absf(way.x) < absf(way.y) else Vector3.UP)
	else:
		turn = (piece.turn as Basis).rotated(piece.axis, piece.spin * age)
	return Transform3D(turn.scaled_local(size), arc[1] if rests else _at(how, arc, age - arc[0]))


## The three colours that cover most of a drawn body, dark to light.
static func shades_of(body: Node3D) -> Array:
	var covers := {}
	for drawn: MeshInstance3D in body.find_children("*", "MeshInstance3D", true, false):
		for i in drawn.mesh.get_surface_count() if drawn.mesh is ArrayMesh else 0:
			var paint := drawn.get_active_material(i) as BaseMaterial3D
			if paint != null:
				covers[paint.albedo_color] = covers.get(paint.albedo_color, 0) + drawn.mesh.surface_get_array_len(i)
	var most := covers.keys()
	most.sort_custom(func(a: Color, b: Color) -> bool: return covers[a] > covers[b])
	most = most.slice(0, 3)
	most.sort_custom(func(a: Color, b: Color) -> bool: return a.get_luminance() < b.get_luminance())
	return most.map(func(one: Color) -> Color: return Color(one, 1.0).lightened(LIT)) if not most.is_empty() else [Color.GRAY]


## The colours of `kind` broken off what is of `shades`.
static func shades(kind: String, own: Array) -> Array:
	match kind:
		"sparks":
			return HOT
		"grains":
			return RED
		"splinters":
			return own.map(func(one: Color) -> Color: return one.lerp(BREAK, FRESH))
	return own


func _field(glows: bool) -> MultiMeshInstance3D:
	var paint := StandardMaterial3D.new()
	paint.vertex_color_use_as_albedo = true
	paint.vertex_color_is_srgb = true
	paint.roughness = 1.0
	paint.metallic_specular = 0.0
	if glows:
		paint.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	var box := BoxMesh.new()
	box.material = paint
	return _blocks(box, ROOM)


## Draws `mesh` up to `most` times.
func _blocks(mesh: Mesh, most: int) -> MultiMeshInstance3D:
	var many := MultiMesh.new()
	many.transform_format = MultiMesh.TRANSFORM_3D
	many.use_colors = true
	many.mesh = mesh
	many.instance_count = most
	var node := MultiMeshInstance3D.new()
	node.multimesh = many
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)
	return node
