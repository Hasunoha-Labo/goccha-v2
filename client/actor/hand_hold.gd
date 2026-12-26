extends RefCounted
## The one rule for how a hand holds a thing (#136, #428).
##
## A hand tells, in its own bone's frame, where the middle of its palm is, which way a haft runs
## through the closed fist (`along`), and which way the knuckles or front face (`ahead`).
## A thing tells, in its own model's frame, where the primary hand grips it (`grip`), an optional
## second grip (`other_grip`) when it takes two hands, which way its haft or stave runs (`along`),
## and which way its striking side or front faces (`ahead`).
##
## `place(hand, thing, lies)` returns the thing's transform under the hand bone. The protagonist,
## townspeople, the crypt guardian and the human-shaped monsters all go through this one function.


class Hand:
	extends RefCounted
	## Middle of the closed fist, in the hand bone's frame [m].
	var palm := Vector3.ZERO
	## Unit vector along a haft held through the fist, in the hand bone's frame.
	var along := Vector3.BACK
	## Unit vector facing out from the knuckles / edge side, in the hand bone's frame.
	var ahead := Vector3.DOWN

	func frame() -> Basis:
		var y := along.normalized()
		var x := ahead.slide(y).normalized()
		return Basis(x, y, x.cross(y))


class Thing:
	extends RefCounted
	## Where the primary hand closes on the thing, in model space [m].
	var grip := Vector3.ZERO
	## Unit vector along the haft or stave, in model space.
	var along := Vector3.UP
	## Unit vector facing the striking side or front (away from cord/back), in model space.
	var ahead := Vector3.RIGHT
	## Whether the thing also has a grip for the other hand, and where that lies [m].
	var has_other := false
	var other_grip := Vector3.ZERO

	func is_two_handed() -> bool:
		return has_other

	func spread() -> float:
		return (grip - other_grip).dot(along.normalized()) if has_other else 0.0

	func frame() -> Basis:
		var y := along.normalized()
		var x := ahead.slide(y).normalized()
		return Basis(x, y, x.cross(y))


## How `thing` lies under `hand`'s bone, turned `lies` further in the hand's frame.
static func place(hand: Hand, thing: Thing, lies := Quaternion.IDENTITY) -> Transform3D:
	return place_at(grip_frame(hand, lies), thing)


## How `thing` lies when its grip frame is placed at `at`.
static func place_at(at: Transform3D, thing: Thing) -> Transform3D:
	var turned := at.basis * thing.frame().inverse()
	return Transform3D(turned, at.origin - turned * thing.grip)


## The held frame at the palm of `hand`, turned `lies` further in the hand's frame.
static func grip_frame(hand: Hand, lies := Quaternion.IDENTITY) -> Transform3D:
	return Transform3D(hand.frame() * Basis(lies), hand.palm)


## Reads a hand's palm and axes from a body's motion-meta socket (protagonist, crypt guardian).
static func hand_from_socket(sock: Dictionary, meta: RefCounted) -> Hand:
	var base: Transform3D = meta.socket_transform(sock)
	var ref: Array = sock.get("godot_grip_m", [0.0, 0.0, 0.0])
	var out := Hand.new()
	out.palm = base * Vector3(ref[0], ref[1], ref[2])
	out.along = base.basis.y.normalized()
	out.ahead = base.basis.x.normalized()
	return out


## Reads a hand's palm and axes from a body JSON row (`hands.<bone>`).
static func hand_from_dict(row: Dictionary) -> Hand:
	var out := Hand.new()
	var p: Array = row.palm
	var a: Array = row.along
	var f: Array = row.ahead
	out.palm = Vector3(p[0], p[1], p[2])
	out.along = Vector3(a[0], a[1], a[2]).normalized()
	out.ahead = Vector3(f[0], f[1], f[2]).normalized()
	return out


## Derives a hand's axes from an upright rest skeleton (+Z ahead, -Y down along a hanging arm).
static func hand_from_rest(skeleton: Skeleton3D, bone: String, palm := Vector3.ZERO) -> Hand:
	var rest := skeleton.get_bone_global_rest(skeleton.find_bone(bone)).basis.orthonormalized()
	var out := Hand.new()
	out.palm = palm
	out.along = (rest.inverse() * Vector3.BACK).normalized()
	out.ahead = (rest.inverse() * Vector3.DOWN).normalized()
	return out


## The way the knuckles/fingers go round a haft that `points` there with the wrist straight.
static func fingers_for(forearm: Vector3, points: Vector3) -> Vector3:
	var across := forearm.slide(points)
	return across.normalized() if across.length_squared() > 1e-8 else Vector3.RIGHT.slide(points).normalized()


## The fist's world/rig basis holding a haft that `points` there, turned `bend` around the haft
## from straight and tilted `aslant` in the forearm-haft plane.
static func fist_basis(forearm: Vector3, points: Vector3, bend := 0.0, aslant := 0.0) -> Basis:
	var fingers := fingers_for(forearm, points).rotated(points, bend)
	return Basis(fingers, points, fingers.cross(points)).rotated(fingers.cross(points), aslant)
