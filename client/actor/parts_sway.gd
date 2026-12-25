extends Node
## Tails and ears that follow the body late and come to rest (#229), on the binds parts_hang.gd
## lays out. Put on the figure by rig.gd; without anything that hangs it does nothing.
##
## Every segment of a piece is drawn to where the still body would hold it, as a rod on a spring:
##   e'' = -w^2 e - (own + air) e' - air (v - gust)        e: how far it lags behind that place
## w follows from the length (a pendulum's), and the root's width against the cells it carries: a
## short ear on a broad root is quick and hardly moves, a long tail on a thin one swings slowly.
## The air takes hold of open faces, so what is light for its size drags more and settles sooner.
## Segments near the root answer faster than the tip. One frame is the exact solution for a body
## that moves evenly through it, so the picture depends on the course of time and not on the frames.
## The body reaches a run within one frame. What is drawn follows the lag once more, over SOFT, so
## that no piece is thrown with it.
##
## The body moves in even strides; gusts, in proportion to the speed and never in step with it,
## keep the sway from repeating. A body that stands has none, and the piece comes to rest.
##
## A tail is then turned out of what it would swing into: the hair and the back piece, which lean
## towards it when the body is pushed, and the legs. One that lies under them, carried under a back
## piece or low under long hair, is pressed down instead. What already touches at rest stays as drawn.
## A body that lies limp rests on its tail as it is drawn (fall_shape.gd): there it no longer gives
## way to the hair, which would push it into the ground.

const PartsHang := preload("res://actor/parts_hang.gd")
const WornBody := preload("res://actor/worn_body.gd")

const GRAVITY := 9.8
## How much stiffer than a hanging rope a piece holds itself.
const TONE := 1.6
## What a root's width gives against the cells and the length it carries.
const ROOT := 6500.0
## Own damping, as a share of the critical one, and that of the air per open face of a cell.
const OWN := 0.24
const AIR := 0.45
## The most a segment of a thin piece turns from where it is drawn, in radians, reached softly,
## and how many times its root's width a piece is long that turns half as far.
const BEND := 0.95
const SLENDER := 3.0
## The same towards the body, for a tail and for an ear, which lies on the head. A tail near the
## heels turns no further, any way, than this little and NEAR_HEELS times its room to them.
const TAIL_IN := 0.25
const EAR_IN := 0.05
const LEAST := 0.04
const NEAR_HEELS := 3.0
const GUST := 0.35
## Seconds.
const SOFT := 0.06
## A body further away than this after one frame was put there, and did not move there.
const JUMP := 1.0
## Cells before a wall at which a tail begins to give way, and the shortest lever it turns on.
const YIELD := 1.0
const LEVER := 3.0
## The most a tail is pressed down, in cells.
const PRESS := 1.5
## The rows above a tail within which something lies close over it: a little more than parted hair
## leaves free.
const COVER := 4.0
## Seconds in which a tail stops giving way once the body goes limp.
const LIMP := 0.3
## How often a segment's turn is corrected in one frame.
const PASSES := 3

## Whether the engine's frames move it; a test or a film that steps the figure calls advance().
var auto_advance := true
## The time that has passed for it, in seconds.
var clock := 0.0
## Whether the body is out and falls or lies.
var limp := false
## How much a tail still gives way to what leans on it, 0..1.
var _gives := 1.0
var _rig: Node3D
var _contract: RefCounted
var _chains: Array[Chain] = []
## The maps of parts_hang.gd in WALL_ORDER, and from below; the bones that carry them.
var _walls: Array[PackedFloat32Array] = []
var _above: Array[PackedFloat32Array] = []
var _wall_bones := PackedInt32Array()
var _wall_baked: Array[Transform3D] = []
## From the baked body's space to the lattice, legs still stretched.
var _to_lattice := Transform3D.IDENTITY
var _seed := 0.0


class Chain:
	var bone := 0
	var bind := 0
	var baked: Transform3D
	## The joints and the tip, in the baked body's space.
	var joints := PackedVector3Array()
	var length := 0.0
	## Spring and damping of the whole piece: w^2, own and air damping in 1/s.
	var spring := 0.0
	var own := 0.0
	var air := 0.0
	var bend := 0.0
	## Room of each segment to the heels, as a turn; none for an ear.
	var room := PackedFloat32Array()
	## The way to the body it hangs beside, and how far it bends that way.
	var inwards := Vector3(0.0, -1.0, 1.0).normalized()
	var bend_in := TAIL_IN
	## Whether hair or a back piece lies close over all of it, so that upwards is towards the body as well.
	var covered := false
	## Each segment's lag and its speed through the world, and where the still body held its end.
	var lag := PackedVector3Array()
	var speed := PackedVector3Array()
	var held := PackedVector3Array()
	## The lag as it is drawn.
	var eased := PackedVector3Array()
	var known := false
	## For each segment [[point in the baked body's space, {wall: its gap at rest}]], of the walls it
	## leaves backwards, and of all of them [[point, wall, gap]], of those it leaves downwards.
	var probes: Array = []
	var below: Array = []


func mount(rig: Node3D, contract: RefCounted) -> void:
	_rig = rig
	_contract = contract
	# After the figures, whose poses it follows.
	process_priority = 100
	set_process(false)


## Lays out what hangs of the look now drawn, on the skin just put on the body.
func wear(plan: Dictionary) -> void:
	_chains.clear()
	_walls.clear()
	_above.clear()
	_wall_bones.clear()
	_wall_baked.clear()
	set_process(not plan.is_empty())
	if plan.is_empty():
		return
	var skin: Skin = _rig.body.skin
	var binds := WornBody.binds(skin, _rig.skeleton)
	var first := skin.get_bind_count()
	for i in PartsHang.CHAINS * PartsHang.JOINTS:
		var bone := "pelvis" if i < PartsHang.JOINTS else "head"
		skin.add_bind(_rig.bone_index[bone], skin.get_bind_pose(binds[bone]))
	# Whoever looks a bone up in this skin finds the last bind of its name: a still one.
	for bone: String in ["pelvis", "head"]:
		skin.add_bind(_rig.bone_index[bone], skin.get_bind_pose(binds[bone]))
	for wall in WALL_ORDER if not plan.walls.is_empty() else ([] as Array[String]):
		var bone: String = PartsHang.WALLS[wall]
		_walls.append(plan.walls[wall])
		_wall_bones.append(_rig.bone_index[bone])
		_wall_baked.append(skin.get_bind_pose(binds[bone]))
	for wall: String in PartsHang.UNDER if not plan.walls.is_empty() else {}:
		_above.append(plan.walls[PartsHang.UNDER[wall]])
	var pivot: Array = WornBody.data().pivot
	# x right, y back, z up, in cells.
	_to_lattice = Transform3D(Basis(Vector3(32, 0, 0), Vector3(0, 0, 32), Vector3(0, -32, 0)), Vector3(float(pivot[0]), float(pivot[1]), 0.0))
	for row: Dictionary in plan.chains:
		var chain := Chain.new()
		chain.bone = _rig.bone_index[row.bone]
		chain.bind = first + int(row.chain) * PartsHang.JOINTS
		chain.baked = skin.get_bind_pose(binds[row.bone])
		for joint: Array in row.piece.joints:
			chain.joints.append(_placed(Vector3(joint[0], joint[1], joint[2])))
		for k in chain.joints.size() - 1:
			chain.length += chain.joints[k].distance_to(chain.joints[k + 1])
		set_nature(chain, float(row.piece.cells), float(row.piece.open), float(row.piece.root))
		if row.bone == "head":
			chain.inwards = Vector3.LEFT * signf(chain.joints[-1].x)
			chain.bend_in = EAR_IN
		else:
			chain.room = row.room
		var under := _under_all(row.probes)
		chain.covered = under[0] or under[1]
		for points: Array in row.probes:
			var kept := []
			for point: Vector3 in points:
				var over := _under(0, _middle(point))
				# What runs under the back piece has the hair above it as well.
				var carried := over >= 0.0 and over + point.z < PartsHang.NOTHING_ABOVE
				var gaps: Dictionary[int, float] = {}
				for i in WALL_ORDER.size():
					if i > 0 and (carried or under[i - 1]):
						chain.below.append([_placed(point), i, minf(_under(i - 1, point), YIELD)])
					else:
						gaps[i] = minf(_behind(i, point), YIELD)
				kept.append([_placed(point), gaps])
			chain.probes.append(kept)
		_chains.append(chain)
	var figure := _rig.get_parent()
	_seed = float(hash(figure.get("actor_id") if figure != null else 0) % 1000)


## How a piece of `length` metres swings, from its cells, its open faces and the cells of its root.
static func set_nature(chain: Chain, cells: float, open: float, root: float) -> void:
	var length := maxf(chain.length, 1.0 / 32.0)
	var reach := length * 32.0
	chain.spring = TONE * GRAVITY / length + ROOT * pow(root, 1.5) / (cells * reach * reach)
	chain.own = 2.0 * OWN * sqrt(chain.spring)
	chain.air = AIR * open / cells
	var slender := reach / sqrt(root)
	chain.bend = BEND * slender / (slender + SLENDER)
	var count := chain.joints.size() - 1
	for values: PackedVector3Array in [chain.lag, chain.speed, chain.held, chain.eased]:
		values.resize(count)
		values.fill(Vector3.ZERO)
	chain.known = false


func _process(delta: float) -> void:
	if not auto_advance:
		return
	var figure := _rig.get_parent()
	if figure.get("paused") == true:
		return
	var scale: Variant = figure.get("time_scale")
	advance(delta * (float(scale) if scale != null else 1.0))


## Moves everything that hangs through `seconds`, to the pose the body has now.
func advance(seconds: float) -> void:
	if _chains.is_empty() or seconds <= 0.0:
		return
	if not _rig.is_visible_in_tree():
		for chain in _chains:
			chain.known = false
		return
	clock += seconds
	_gives = move_toward(_gives, float(not limp), seconds / LIMP if _chains[0].known else 1.0)
	var bones: Skeleton3D = _rig.skeleton
	var stand := bones.global_transform
	for chain in _chains:
		var body := bones.get_bone_global_pose(chain.bone) * chain.baked
		var place := stand * body
		follow(chain, place, seconds, clock + _seed)
		# How each wall stands to the hips, which carry the tail.
		var walls: Array[Transform3D] = []
		if not chain.probes.is_empty():
			var hips := body.affine_inverse()
			for wall in _walls.size():
				walls.append(hips * bones.get_bone_global_pose(_wall_bones[wall]) * _wall_baked[wall])
		_show(chain, place, walls)


## One step of the rod's equation for every segment of a chain whose body now stands at `place`.
static func follow(chain: Chain, place: Transform3D, seconds: float, now: float) -> void:
	var count := chain.lag.size()
	if chain.known and chain.held[count - 1].distance_to(place * chain.joints[count]) > JUMP:
		chain.known = false
	for k in count:
		var held := place * chain.joints[k + 1]
		if not chain.known:
			chain.lag[k] = Vector3.ZERO
			chain.speed[k] = Vector3.ZERO
			chain.eased[k] = Vector3.ZERO
			chain.held[k] = held
			continue
		var moved := (held - chain.held[k]) / seconds
		chain.held[k] = held
		var spring := chain.spring * count / (k + 1.0)
		var damping := chain.own * sqrt(count / (k + 1.0)) + chain.air
		var gust := Vector3(_wave(now, 0.0), _wave(now, 11.3), _wave(now, 23.9)) * moved.length() * GUST
		var drawn := (gust - moved) * chain.air / spring
		var y := chain.lag[k] - drawn
		var v := chain.speed[k] - moved
		var half := damping * 0.5
		var fade := exp(-half * seconds)
		var square := spring - half * half
		var c := 1.0
		var s := seconds
		if square > 1e-6:
			var turn := sqrt(square)
			c = cos(turn * seconds)
			s = sin(turn * seconds) / turn
		elif square < -1e-6:
			var turn := sqrt(-square)
			c = cosh(turn * seconds)
			s = sinh(turn * seconds) / turn
		var lag := drawn + (y * c + (v + y * half) * s) * fade
		var behind := (lag - chain.lag[k]) / seconds * SOFT
		chain.eased[k] = lag - behind + (chain.eased[k] - chain.lag[k] + behind) * exp(-seconds / SOFT)
		chain.lag[k] = lag
		chain.speed[k] = moved + (v * c - (y * spring + v * half) * s) * fade
	chain.known = true


## Slow and without a period: three waves whose lengths have no common measure.
static func _wave(now: float, off: float) -> float:
	return (sin(now * 1.93 + off) + sin(now * 3.17 + off * 1.7) + sin(now * 5.09 + off * 2.3)) / 3.0


## How far each segment turns for its lag, as rotation vectors in the world.
static func turns(chain: Chain, place: Transform3D) -> PackedVector3Array:
	var out := PackedVector3Array()
	for k in chain.lag.size():
		var along := (place.basis * (chain.joints[k + 1] - chain.joints[k])).normalized()
		var turn := along.cross(chain.eased[k]) / maxf(chain.length, 1.0 / 32.0)
		var size := turn.length()
		var bend := chain.bend if chain.room.is_empty() else minf(chain.bend, chain.room[k] * NEAR_HEELS + LEAST)
		out.append(turn * (bend * tanh(size / bend) / size) if size > 1e-6 else Vector3.ZERO)
	return out


## Puts the binds where the segments turned to. `walls` stand in the space of the chain's body.
func _show(chain: Chain, place: Transform3D, walls: Array[Transform3D]) -> void:
	var turned := turns(chain, place)
	var skin: Skin = _rig.body.skin
	var back := place.basis.inverse()
	var into: Array[Transform3D] = []
	for wall in walls:
		into.append(_to_lattice * wall.affine_inverse())
	var before := Transform3D.IDENTITY
	if not chain.probes.is_empty():
		before = _pressed(chain, into)
	for k in turned.size():
		var along := (chain.joints[k + 1] - chain.joints[k]).normalized()
		var turn := _held_off(back * turned[k], along, chain.inwards, chain.bend_in)
		var joint := chain.joints[k]
		var at := before * joint
		if k < chain.probes.size():
			turn = _cleared(chain, k, turn, at, walls, into)
		if chain.covered:
			turn = _held_off(turn, along, Vector3.UP, EAR_IN)
		var spin := _spin(turn)
		before = Transform3D(spin, at - spin * joint)
		skin.set_bind_pose(chain.bind + k, chain.baked * before)


## `turn` of a segment that points `along`, with at most `most` of what brings its end `inwards`.
static func _held_off(turn: Vector3, along: Vector3, inwards: Vector3, most: float) -> Vector3:
	var axis := along.cross(inwards)
	var nearer := turn.cross(along).dot(inwards)
	if nearer > 0.0 and axis.length_squared() > 1e-3:
		turn += axis * (most * tanh(nearer / most) - nearer) / axis.length_squared()
	return turn


## The point in the middle of its column: the maps from below know nothing between two columns.
static func _middle(at: Vector3) -> Vector3:
	return Vector3(at.x, floorf(at.y) + 0.5, at.z)


## Whether the tail as a whole lies close under the back piece and the hair, and not behind them:
## which of the two leaves it more room at rest. Out of what it lies under it goes down, else back.
func _under_all(probes: Array) -> Array[bool]:
	var out: Array[bool] = []
	for i in [1, 2]:
		var back := INF
		var down := INF
		for points: Array in probes:
			for at: Vector3 in points:
				# Behind a wall its lower edge goes on.
				var edge := _middle(at)
				while edge.y > 0.0 and _under(i - 1, edge) + edge.z >= PartsHang.NOTHING_ABOVE:
					edge.y -= 1.0
				if edge.y > 0.0:
					back = minf(back, _behind(i, at))
					down = minf(down, _under(i - 1, edge))
		out.append(down > back and down <= COVER)
	return out


## How far the tail is pressed down as a whole by what it lies under: a turn at the root would lift
## the end of one that is carried under a back piece.
func _pressed(chain: Chain, into: Array[Transform3D]) -> Transform3D:
	var most := 0.0
	for probe: Array in chain.below:
		var wall: int = probe[1]
		most = maxf(most, probe[2] - _under(wall - 1, _fitted(into[wall] * (probe[0] as Vector3))))
	return Transform3D(Basis.IDENTITY, Vector3.DOWN * smoothstep(0.0, 1.0, _gives) * PRESS * tanh(_yield(most) / PRESS) / 32.0)


static func _spin(turn: Vector3) -> Basis:
	var size := turn.length()
	return Basis(turn / size, size) if size > 1e-6 else Basis.IDENTITY


## `turn` of segment `k` about its joint, now `at`, and what brings its points out of the walls:
## a turn about the body's own width, as the walls lie before a tail.
func _cleared(chain: Chain, k: int, turn: Vector3, at: Vector3, walls: Array[Transform3D], into: Array[Transform3D]) -> Vector3:
	for again in PASSES:
		var spin := _spin(turn)
		var most := 0.0
		var on := spin * (chain.joints[k + 1] - chain.joints[k])
		for probe: Array in chain.probes[k]:
			var lever: Vector3 = spin * ((probe[0] as Vector3) - chain.joints[k])
			var push := Vector3.ZERO
			for i: int in probe[1]:
				# The figure faces +z in the engine's axes.
				push -= walls[i].basis.z * _yield(probe[1][i] - _behind(i, _fitted(into[i] * (at + lever))))
			push *= smoothstep(0.0, 1.0, _gives)
			if push == Vector3.ZERO:
				continue
			var reach := maxf(Vector2(lever.y, lever.z).length(), LEVER / 32.0)
			var needed := lever.cross(push).x / (32.0 * reach * reach)
			# What lies before the joint does not clear itself by turning the end in.
			if lever.dot(on) <= 0.0 and Vector3(needed, 0.0, 0.0).cross(on).dot(chain.inwards) > 0.0:
				continue
			if absf(needed) > absf(most):
				most = needed
		if absf(most) < 0.002:
			break
		turn.x += most
	return turn


## The hips, and then those that are also met from below.
const WALL_ORDER: Array[String] = ["hips", "trunk", "head"]


## The cells to move for a gap that shrank by `lost`: eases in, then follows it.
static func _yield(lost: float) -> float:
	return lost * lost / (lost + 0.5) if lost > 0.0 else 0.0


## Cells between the point and the wall in front of it, negative inside.
func _behind(wall: int, at: Vector3) -> float:
	return at.y - _read(_walls[wall], at.x - PartsHang.LOW.x - 0.5, at.z - PartsHang.LOW.z - 0.5, PartsHang.SIZE.x, PartsHang.SIZE.z)


func _under(wall: int, at: Vector3) -> float:
	return minf(_read(_above[wall], at.x - PartsHang.LOW.x - 0.5, at.y - PartsHang.LOW.y - 0.5, PartsHang.SIZE.x, PartsHang.SIZE.y), PartsHang.NOTHING_ABOVE) - at.z


static func _read(map: PackedFloat32Array, a: float, b: float, wide: int, deep: int) -> float:
	a = clampf(a, 0.0, wide - 1.001)
	b = clampf(b, 0.0, deep - 1.001)
	var i := int(a)
	var j := int(b)
	var at := i * deep + j
	return lerpf(lerpf(map[at], map[at + 1], b - j), lerpf(map[at + deep], map[at + deep + 1], b - j), a - i)


## A lattice point in the baked body's space.
func _placed(at: Vector3) -> Vector3:
	var pivot: Array = WornBody.data().pivot
	return Vector3(at.x - float(pivot[0]), _contract.fitted_height(at.z), float(pivot[1]) - at.y) / 32.0


## A point of _to_lattice with the legs as they were drawn (skin_contract.gd fitted_height()).
func _fitted(at: Vector3) -> Vector3:
	var longer: float = _contract.leg_extension_cells
	at.z -= longer * clampf((at.z - 2.0) / (2.0 + longer), 0.0, 1.0)
	return at
