extends RefCounted
## The view while two people talk: from behind the traveller, past the shoulder, at the other's face.
## Where the two stand gives its direction, and of the two shoulders it takes the one it has less far
## to turn to.
##
## It moves the camera's own turn, tilt and distance by what the way there asks in a frame, on top of
## whatever the hand does meanwhile, so the view answers to its controls from the first frame on and
## stays where it is put. When the talk ends the view goes back to what it was before.
##
## Whatever stands between the eye and the two gives way as before every body in sight
## (foreground.gd). Left to do here is where the eye itself may be: not in the ground or in anything that stands there. It
## begins from a side that nothing drawn stands in the way of, where there is one. Where the player
## turns the view into something, only the drawn eye comes nearer or higher; the view they set stays.

const Camera := preload("res://explore/free_camera.gd")

const FOV := 36.0
## From the line between the two to the view [degrees], and how far it looks down.
const ASIDE := 34.0
const TILT := 15.0
## The faces are at least this far apart across the view, so the nearer head does not cover the other [m].
const APART := 0.45
const WIDEST := 75.0
## Tried after that where something stands at the traveller's back: farther round, past it.
const ROUND: Array[float] = [50.0, 66.0]
## Tried in turn where something stands in the way of a flatter one.
const TILTS: Array[float] = [TILT, 25.0, 37.0, 50.0, 64.0]
const FROM_FRONT := 37.0
const ANKLE := 0.15
const DISTANCE := 2.75
const FARTHEST := 12.0
const FARTHER := 1.04
## Above the ground halfway between the two: what the view looks at [m].
const RISE := 0.4
## The view then looks this much lower, since the band covers the lowest part [degrees], or as much
## more as keeps what it looks at within this share of the height that nothing is written over.
const DIP := 2.6
const LOWEST := 0.62
const COMES := 0.7
## How quickly it adapts where the room for the two changes meanwhile [1/s].
const ADAPTS := 7.0
const GOES := 0.5
## How near the view comes in a talk, by the player's hand or to escape something [m].
const NEAREST := 1.8
## Half the height and width of a head with what grows on it [m].
const HEAD := Vector2(0.3, 0.25)
## Kept between the eye and the ground, and between the eye and anything that stands [m].
const OFF_GROUND := 0.3
const OFF_THINGS := 0.32


class View:
	var yaw := 0.0
	var pitch := 0.0
	## Logarithm of the distance, so that the view comes nearer evenly.
	var far := 0.0
	var look := Vector3.ZERO
	var fov := 0.0

	func toward(other: View, share: float) -> View:
		var view := View.new()
		for part: String in ["yaw", "pitch", "far", "look", "fov"]:
			view.set(part, lerp(get(part), other.get(part), share))
		return view


## What a record keeps of the view meanwhile, and the angle it had.
var before := {}
var _fov := 0.0
var _from: View
var _to: View
var _last: View
var _age := 0.0
var _back := false
## How much of the talk's view there is, 0 to 1, and how much there was when it last set out.
var share := 0.0
var _had := 0.0
var _dip := DIP
var _dip_goal := DIP
## Still to go farther by, as a logarithm.
var _more := 0.0
## Whether an eye at a point is in nothing; and what is drawn between two points: 0 nothing, 1 what
## gives way before a body (foreground.gd), 2 the ground.
var _free: Callable
var _between: Callable


func _init(is_free: Callable, between: Callable) -> void:
	_free = is_free
	_between = between


## `feet` and `heads` are those of the traveller and of the other; `clear` is the part of the screen
## `room` that nothing is written over. Begins from the view as it is, also from one on its way back.
func begin(camera: Camera, feet: Array[Vector3], heads: Array[Vector3], heading: float, clear: Rect2, room: Vector2) -> void:
	if camera.shot == null:
		before = camera.state()
		_fov = camera.fov
		_dip = dip(clear, room)
	_dip_goal = dip(clear, room)
	_more = 0.0
	_from = _now(camera)
	_to = _over_shoulder(_from, feet, heads, heading, clear, room)
	camera.shot = self
	camera.attached = false
	_start(false)


## The room over the words has become another: the window was resized, or there are more replies. The
## view goes farther or nearer by as much as the two need from where it stands or is about to, so what the hand
## made of it stays.
func reframe(camera: Camera, heads: Array[Vector3], was: Array, clear: Rect2, room: Vector2) -> void:
	if camera.shot != self or _back:
		return
	_dip_goal = dip(clear, room)
	var yaw := camera.yaw + _to.yaw - _last.yaw
	var pitch := camera.pitch + _to.pitch - _last.pitch
	_more += log(distance(yaw, pitch, _to.look, heads, clear, room) / distance(yaw, pitch, _to.look, heads, was[0], was[1]))


## The view goes back to what it was.
func end(camera: Camera) -> void:
	if camera.shot != self or _back:
		return
	_from = _now(camera)
	_to = View.new()
	_to.yaw = _from.yaw + wrapf(before.yaw - _from.yaw, -180.0, 180.0)
	_to.pitch = before.pitch
	_to.far = log(before.distance)
	_to.fov = _fov
	_more = 0.0
	_start(true)


## At once: another place is about to be shown.
func cut(camera: Camera) -> void:
	if camera.shot == self:
		camera.shot = null
		camera.restore(before)
		camera.fov = _fov
	share = 0.0


func _start(back: bool) -> void:
	_back = back
	_age = 0.0
	_had = share
	_last = _from


func _now(camera: Camera) -> View:
	var view := View.new()
	view.yaw = camera.yaw
	view.pitch = camera.pitch
	view.far = log(camera.distance)
	view.look = camera.look
	view.fov = camera.fov
	return view


## Called by the camera before it places itself. `traveller` is where it goes back to.
func lead(camera: Camera, traveller: Vector3, delta: float) -> void:
	_age += delta
	var gone := smoothstep(0.0, 1.0, clampf(_age / (GOES if _back else COMES), 0.0, 1.0))
	if _back:
		_to.look = traveller if before.look == null else before.look
	share = lerpf(_had, 0.0 if _back else 1.0, gone)
	var next := _from.toward(_to, gone)
	camera.yaw += next.yaw - _last.yaw
	camera.pitch = clampf(camera.pitch + next.pitch - _last.pitch, Camera.PITCH_RANGE.x, Camera.PITCH_RANGE.y)
	var adapted := 1.0 - exp(-ADAPTS * delta)
	_dip = lerpf(_dip, _dip_goal, adapted)
	camera.distance = clampf(camera.distance * exp(next.far - _last.far + _more * adapted), NEAREST, Camera.DISTANCE_RANGE.y)
	_more *= 1.0 - adapted
	camera.look += next.look - _last.look
	camera.fov = next.fov
	_last = next
	if _back and gone >= 1.0:
		_arrive(camera)


## Exactly the view from before, but for what the hand did on the way back.
func _arrive(camera: Camera) -> void:
	camera.shot = null
	camera.fov = _fov
	camera.distance = clampf(camera.distance, Camera.DISTANCE_RANGE.x, Camera.DISTANCE_RANGE.y)
	if camera.look.distance_to(_to.look) < 0.001:
		camera.attached = before.look == null
		camera.look = _to.look
	if absf(wrapf(camera.yaw - before.yaw, -180.0, 180.0)) < 0.001:
		camera.yaw = before.yaw
	for part: String in ["pitch", "distance"]:
		if absf(camera.get(part) - before[part]) < 0.001:
			camera.set(part, before[part])


## Called by the camera once it stands: the dip, and the eye out of whatever it is in.
func place(camera: Camera, focus: Vector3) -> void:
	var eye := camera.position
	var out := escape(eye, focus, _free)
	if out != eye:
		camera.look_at_from_position(eye.lerp(out, share), focus)
	camera.rotate_object_local(Vector3.RIGHT, -deg_to_rad(_dip * share))


## The place nearest to `eye` on its way to `focus` that is free, or higher up round `focus` where
## all the way down to NEAREST is taken, since from nearer the two no longer fit into the view.
static func escape(eye: Vector3, focus: Vector3, is_free: Callable) -> Vector3:
	if is_free.call(eye):
		return eye
	var arm := eye - focus
	var far := arm.length()
	var flat := Vector3(arm.x, 0.0, arm.z).normalized()
	var tilt := asin(clampf(arm.y / far, -1.0, 1.0))
	while tilt < deg_to_rad(88.0):
		var way := flat * cos(tilt) + Vector3.UP * sin(tilt)
		var taken := far
		var near := far
		while near > NEAREST:
			near = maxf(near - 0.1, NEAREST)
			if is_free.call(focus + way * near):
				for i in 6:
					var middle := (near + taken) * 0.5
					if is_free.call(focus + way * middle):
						near = middle
					else:
						taken = middle
				return focus + way * near
			taken = near
		tilt += deg_to_rad(4.0)
		if is_free.call(focus + (flat * cos(tilt) + Vector3.UP * sin(tilt)) * far):
			return focus + (flat * cos(tilt) + Vector3.UP * sin(tilt)) * far
	return eye


func _over_shoulder(now: View, feet: Array[Vector3], heads: Array[Vector3], heading: float, clear: Rect2, room: Vector2) -> View:
	var way := feet[1] - feet[0]
	way.y = 0.0
	var apart := way.length()
	var behind := rad_to_deg(atan2(-way.x, -way.z)) if apart > 0.05 else rad_to_deg(heading) + 180.0
	var aside := clampf(rad_to_deg(asin(minf(1.0, APART / maxf(apart, 0.05)))), ASIDE, WIDEST)
	var turns: Array[float] = []
	for wide: float in [aside] + ROUND.filter(func(wider: float) -> bool: return wider > aside):
		var pair: Array[float] = []
		for side: float in [wide, -wide]:
			pair.append(now.yaw + wrapf(behind + side - now.yaw, -180.0, 180.0))
		pair.sort_custom(func(a: float, b: float) -> bool: return absf(a - now.yaw) < absf(b - now.yaw))
		turns.append_array(pair)
	# The first of all, the first whose eye is in nothing, the first that also sees both past the
	# ground, the first with nothing at all before the middle of either from head to foot, and the
	# first with nothing before their sides as well. The last two only from as low down as a face is
	# still seen from the front: what stands free gives way, and is better than a look at two crowns.
	var best: Array[View] = [null, null, null, null, null]
	for tilt in TILTS:
		for yaw in turns:
			var view := View.new()
			view.yaw = yaw
			view.pitch = tilt
			view.fov = FOV
			view.look = feet[0].lerp(feet[1], 0.5) + Vector3.UP * (RISE - Camera.TARGET_HEIGHT)
			view.far = log(distance(yaw, tilt, view.look, heads, clear, room))
			var eye := eye_of(view)
			var good := 0
			if _free.call(eye):
				good = 1
				if _most_between(eye, heads) < 2:
					good = 2
					if tilt <= FROM_FRONT:
						var ends: Array[Vector3] = heads.duplicate()
						ends.append_array(feet.map(func(foot: Vector3) -> Vector3: return foot + Vector3.UP * ANKLE))
						var side := Vector3.UP.cross(arm(yaw, 0.0)) * HEAD.x
						if _most_between(eye, ends) == 0:
							good = 3
							if _most_between(eye, ends.map(func(end: Vector3) -> Vector3: return end + side)) == 0 \
									and _most_between(eye, ends.map(func(end: Vector3) -> Vector3: return end - side)) == 0:
								good = 4
			if best[good] == null:
				best[good] = view
	for good in [4, 3, 2, 1]:
		if best[good] != null:
			return best[good]
	return best[0]


func _most_between(eye: Vector3, points: Array) -> int:
	return points.map(func(point: Vector3) -> int: return _between.call(eye, point)).max()


static func focus_of(view: View) -> Vector3:
	return view.look + Vector3.UP * Camera.TARGET_HEIGHT


static func eye_of(view: View) -> Vector3:
	return focus_of(view) + arm(view.yaw, view.pitch) * exp(view.far)


static func arm(yaw: float, pitch: float) -> Vector3:
	var r := deg_to_rad(yaw)
	var p := deg_to_rad(pitch)
	return Vector3(sin(r) * cos(p), sin(p), cos(r) * cos(p))


static func dip(clear: Rect2, room: Vector2) -> float:
	var up := room.y * 0.5 - (clear.position.y + clear.size.y * LOWEST)
	return maxf(DIP, rad_to_deg(atan(up / (room.y * 0.5) * tan(deg_to_rad(FOV) * 0.5))))


## DISTANCE, or as much farther as brings both heads into `clear`.
static func distance(yaw: float, pitch: float, look: Vector3, heads: Array[Vector3], clear: Rect2, room: Vector2) -> float:
	var far := DISTANCE
	var focus := look + Vector3.UP * Camera.TARGET_HEIGHT
	var lower := Basis(Vector3.RIGHT, -deg_to_rad(dip(clear, room)))
	while far < FARTHEST:
		var from := Transform3D(Basis.IDENTITY, focus + arm(yaw, pitch) * far).looking_at(focus, Vector3.UP)
		from.basis = from.basis * lower
		if heads.all(func(head: Vector3) -> bool: return clear.encloses(on_screen(from, head, FOV, room))):
			break
		far *= FARTHER
	return far


## The room a head takes on a screen of `room`, or everything where it is not before the eye.
static func on_screen(eye: Transform3D, head: Vector3, fov: float, room: Vector2) -> Rect2:
	var at := eye.affine_inverse() * head
	if at.z > -0.3:
		return Rect2(-room, room * 3.0)
	var unit := room.y * 0.5 / tan(deg_to_rad(fov) * 0.5) / -at.z
	return Rect2(room * 0.5 + Vector2(at.x, -at.y) * unit - HEAD * unit, HEAD * unit * 2.0)
