extends Camera3D
## Orbit camera around the observed player. Starts at v1's quarter view and runs on real time,
## so it keeps working while the world is paused or slowed. The view travels with the player
## until W A S D or a pan slides it away; from then on it stays where it was put, wherever
## the player walks, until it is reset.

const PressOrder := preload("res://explore/ui/press_order.gd")
const QUARTER_YAW := -45.0
const QUARTER_PITCH := 39.0
const QUARTER_DISTANCE := 15.5
const TARGET_HEIGHT := 0.35
const PITCH_RANGE := Vector2(8.0, 80.0)
const DISTANCE_RANGE := Vector2(6.0, 40.0)
const ZOOM_STEP := 1.15
const KEY_TURN_SPEED := 90.0
const KEY_TILT_SPEED := 45.0
const DRAG_DEGREES_PER_PIXEL := 0.3
## v1 zone_camera_drag.gd THRESHOLD: a right press let go within this distance is a click.
const CLICK_SLOP := 6.0
const PAN_PER_PIXEL := 0.0015
## Ground covered per second by the keys, as a share of the camera's distance.
const KEY_PAN_SPEED := 0.45

## The right button was pressed at `at` and let go without turning the view.
signal clicked(at: Vector2)

var yaw := QUARTER_YAW
var pitch := QUARTER_PITCH
var distance := QUARTER_DISTANCE
## Whether the view travels with the player, and the ground point it looks at.
var attached := true
var look := Vector3.ZERO
## Leads the view during a talk and back (talk/shot.gd), or null.
var shot: RefCounted = null
var _orbiting := false
## Until the pointer has left the slop, the right press it came down with and how far it moved.
var _pressing := false
var _pressed_at := Vector2.ZERO
var _moved := Vector2.ZERO
var _panning := false


func _init() -> void:
	fov = 26.0
	near = 0.3
	far = 200.0


func reset() -> void:
	if shot != null:
		shot.cut(self)
	yaw = QUARTER_YAW
	pitch = QUARTER_PITCH
	distance = QUARTER_DISTANCE
	attached = true


## Turns, by as little as it takes, to a quarter view from the side that somebody with a wall behind
## them faces, so that the wall does not stand in front of them. `heading` is the world's facing in
## radians, which counts as `yaw` does. A view from lower than the first one is raised to it.
## Something else is under the pointer then, so a right press from before is no click on it.
func turn_to_front(heading: float) -> void:
	_pressing = false
	var front := rad_to_deg(heading)
	var left := wrapf(front + QUARTER_YAW - yaw, -180.0, 180.0)
	var right := wrapf(front - QUARTER_YAW - yaw, -180.0, 180.0)
	yaw += left if absf(left) <= absf(right) else right
	pitch = maxf(pitch, QUARTER_PITCH)


## What a journey keeps of the view. `look` is null while it travels with the player. A drag
## under way is the hand's, not the journey's, and a talk keeps the view it goes back to.
func state() -> Dictionary:
	if shot != null:
		return shot.before
	return {"yaw": yaw, "pitch": pitch, "distance": distance, "look": null if attached else look}


## Whether the controls could have set this view: a drag or a key never leaves these ranges.
static func reaches(saved: Dictionary) -> bool:
	return saved.pitch >= PITCH_RANGE.x and saved.pitch <= PITCH_RANGE.y \
			and saved.distance >= DISTANCE_RANGE.x and saved.distance <= DISTANCE_RANGE.y


func restore(saved: Dictionary) -> void:
	yaw = saved.yaw
	pitch = saved.pitch
	distance = saved.distance
	attached = saved.look == null
	if not attached:
		look = saved.look


## Converts stick input (x right, y down as Input.get_vector gives it) to a ground direction.
func ground_direction(input: Vector2) -> Vector2:
	var r := deg_to_rad(yaw)
	var forward := Vector2(-sin(r), -cos(r))
	var right := Vector2(cos(r), -sin(r))
	return (right * input.x - forward * input.y).limit_length(1.0)


func follow(point: Vector3, real_delta: float) -> void:
	yaw += PressOrder.axis("explore_turn_left", "explore_turn_right") * KEY_TURN_SPEED * real_delta
	pitch += PressOrder.axis("explore_tilt_down", "explore_tilt_up") * KEY_TILT_SPEED * real_delta
	pitch = clampf(pitch, PITCH_RANGE.x, PITCH_RANGE.y)
	var slide := PressOrder.vector(
		"explore_camera_left", "explore_camera_right", "explore_camera_forward", "explore_camera_back"
	)
	if attached:
		look = point
	if shot != null:
		shot.lead(self, point, real_delta)
	var across := ground_direction(slide) * distance * KEY_PAN_SPEED * real_delta
	_slide(Vector3(across.x, 0.0, across.y))
	var focus := look + Vector3.UP * TARGET_HEIGHT
	var r := deg_to_rad(yaw)
	var p := deg_to_rad(pitch)
	var offset := Vector3(sin(r) * cos(p), sin(p), cos(r) * cos(p)) * distance
	look_at_from_position(focus + offset, focus)
	if shot != null:
		shot.place(self, focus)


## Moves the look point over the ground and lets go of the player.
func _slide(by: Vector3) -> void:
	if by != Vector3.ZERO:
		attached = false
		look += by


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_WINDOW_FOCUS_OUT or what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_pressing = false
		_orbiting = false
		_panning = false


## A drag that began on the world goes on over whatever part of the screen the pointer crosses, so it
## follows the motion before that part can keep it.
func _input(event: InputEvent) -> void:
	if not event is InputEventMouseMotion:
		return
	# A release can be lost (outside the window, a dropped event); motion says what is held.
	var orbit_held := _held("explore_orbit", event.button_mask)
	_pressing = _pressing and orbit_held
	_orbiting = _orbiting and orbit_held
	_panning = _panning and _held("explore_pan", event.button_mask)
	var turn: Vector2 = event.relative
	if _pressing:
		_moved += turn
		if _moved.length() > CLICK_SLOP:
			# The view catches up with the hand, so a drag turns it by its whole length.
			turn = _moved
			_pressing = false
			_orbiting = true
	if _orbiting:
		yaw -= turn.x * DRAG_DEGREES_PER_PIXEL
		pitch = clampf(pitch + turn.y * DRAG_DEGREES_PER_PIXEL, PITCH_RANGE.x, PITCH_RANGE.y)
	elif _panning:
		var r := deg_to_rad(yaw)
		var right := Vector3(cos(r), 0.0, -sin(r))
		var forward := Vector3(-sin(r), 0.0, -cos(r))
		_slide(-(right * event.relative.x - forward * event.relative.y) * distance * PAN_PER_PIXEL)


static func _held(action: StringName, buttons: int) -> bool:
	return InputMap.action_get_events(action).any(func(event: InputEvent) -> bool:
		return event is InputEventMouseButton and buttons & 1 << event.button_index - 1 != 0)


func _unhandled_input(event: InputEvent) -> void:
	if not event is InputEventMouseButton:
		return
	if event.is_action("explore_orbit"):
		var short: bool = _pressing and not event.pressed
		_pressing = event.pressed
		_pressed_at = event.position if event.pressed else _pressed_at
		_moved = Vector2.ZERO
		_orbiting = false
		if short:
			clicked.emit(_pressed_at)
	elif event.is_action("explore_pan"):
		_panning = event.pressed
	elif event.pressed:
		use([&"explore_zoom_in", &"explore_zoom_out"].filter(func(action: StringName) -> bool: return event.is_action(action)))


## What a key or the wheel does at once (press_order.gd).
func use(given: Array) -> bool:
	if &"explore_zoom_in" in given:
		distance = clampf(distance / ZOOM_STEP, shot.NEAREST if shot != null else DISTANCE_RANGE.x, DISTANCE_RANGE.y)
	elif &"explore_zoom_out" in given:
		distance = minf(distance * ZOOM_STEP, DISTANCE_RANGE.y)
	elif &"explore_camera_reset" in given:
		reset()
	else:
		return false
	return true
