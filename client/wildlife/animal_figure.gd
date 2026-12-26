extends Node3D
## A wild animal's drawn figure in the exploration scene: loads any species from
## res://wildlife/catalog.json and drives its motions strictly from world velocity,
## heading and public act (`feeding`, `looking`, or "") via onward.gd.
## Nothing here branches on a species name.

const Wildlife := preload("res://wildlife/wildlife.gd")
const Onward := preload("res://wildlife/onward.gd")
const FigureMotion := preload("res://explore/figure_motion.gd")
const StruckSway := preload("res://actor/struck_sway.gd")

const MAX_STEP := 1.0 / 60.0
const MAX_SUBSTEPS := 8
const FALL_SLIDE := 0.14
## Bounded drawn body turn [rad/s] and easing time constant [s]: a 60..90 deg flight-start
## turn unfolds over ~0.10..0.15 s without snapping in a single frame or whipping the gaze past.
const TURN_RATE := deg_to_rad(720.0)
const TURN_TAU := 0.045
const SWAY_ROW := {
	"shift": 0.08, "sink": 0.03, "holds": 0.8,
	"omega": 22.0, "zeta": 0.55,
	"lean": 0.25, "twist": 0.18, "whip": 0.20, "trail": 0.35, "squash": 0.08,
}

var struck: StruckSway
var kind := ""
var skeleton: Skeleton3D
var chest := 0.0
var girth := 0.0
var breadth := 0.0
var struck_low := 0.0
var struck_high := 0.0
var fall_seconds := 0.35
var landing_seconds := 0.22

var _id := 0
var _row: Dictionary
var _model: Node3D
var _onward: Onward
var _motion := FigureMotion.new()
var _last_tick := -1
var _has_motion := false
var _last_clock := INF
var _drawn_heading := 0.0
var _fell_posed := false


func _init(species: String, id: int) -> void:
	kind = species
	_id = id
	name = "Animal%d" % id
	_row = Wildlife.row(species)
	_model = Wildlife.body(species)
	_model.name = "Model"
	add_child(_model)
	skeleton = _model.find_children("*", "Skeleton3D", true, false)[0]
	_onward = Onward.new(_row, _model, id)
	var sz: Array = _row.size_m
	var hi: Array = _row.high_m
	girth = minf(float(sz[0]), float(sz[2])) * 0.5
	breadth = maxf(float(sz[0]), float(sz[2])) * 0.5
	chest = float(hi[1]) * 0.5
	struck_low = float(hi[1]) * 0.2
	struck_high = float(hi[1]) * 0.85


func falls_limp() -> bool:
	return false


func own_blow() -> Dictionary:
	return {"motion": Vector3.BACK, "force": 0.4, "spread": 0.05}


## Samples discrete world ticks onto the same continuous display clock as the player so
## fast flights never stutter when frame rate and simulation tick rate differ.
func observe_tick(tick: int, point: Vector3, heading: float, clock: float) -> void:
	if _last_tick >= 0 and tick < _last_tick:
		_motion = FigureMotion.new()
	_last_tick = tick
	_motion.observe(tick, point, heading)
	var samples: Array = _motion._samples
	_motion._clock = clampf(clock, float(samples[0][0]), float(samples[-1][0]))
	_has_motion = true


func present(point: Vector3, row: Dictionary, progress: float, _span: float, clock_seconds: float,
		hurt := {}, _target: Variant = null, _player := Vector3.ZERO, _facing: Variant = null) -> void:
	position = _motion.point() if _has_motion else point
	var target_heading: float = _motion.heading() if _has_motion else float(row.heading)
	if row.phase == "fallen":
		if not is_finite(_last_clock):
			_drawn_heading = target_heading
		rotation.y = _drawn_heading
		_present_fallen(_drawn_heading, progress, clock_seconds, hurt)
		return
	_fell_posed = false
	var vel: Vector2 = row.get("velocity", Vector2.ZERO)
	var speed := vel.length()
	var act: String = row.get("act", "")
	if not is_finite(_last_clock) or clock_seconds < _last_clock - 1e-4:
		if is_finite(_last_clock):
			_onward = Onward.new(_row, _model, _id)
		_drawn_heading = target_heading
		_onward.show(MAX_STEP, speed, _drawn_heading, act, clock_seconds)
		_last_clock = clock_seconds
	elif clock_seconds > _last_clock + 1e-6:
		var remaining := clock_seconds - _last_clock
		var steps := mini(MAX_SUBSTEPS, maxi(1, ceili(remaining / MAX_STEP)))
		var dt := remaining / float(steps)
		var t := _last_clock
		for _i in steps:
			t += dt
			_drawn_heading = _step_heading(_drawn_heading, target_heading, dt)
			_onward.show(dt, speed, _drawn_heading, act, t)
		_last_clock = clock_seconds
	rotation.y = _drawn_heading
	_model.transform = _hurt_transform(_drawn_heading)


static func _step_heading(current: float, target: float, dt: float) -> float:
	var rem := angle_difference(current, target)
	var step := rem * (1.0 - exp(-dt / TURN_TAU))
	var cap := TURN_RATE * dt
	return wrapf(current + clampf(step, -cap, cap), -PI, PI)


func _present_fallen(heading: float, progress: float, clock_seconds: float, hurt: Dictionary) -> void:
	if not _fell_posed:
		# Keep the live struck posture (feeding, looking, or mid-stride) instead of snapping
		# upright; only initialize a rest pose for a body already lying when first seen.
		if not is_finite(_last_clock):
			_onward = Onward.new(_row, _model, _id)
			_onward.show(MAX_STEP, 0.0, heading, "", clock_seconds)
		_fell_posed = true
		_last_clock = clock_seconds
	var t := smoothstep(0.0, 1.0, clampf(progress, 0.0, 1.0))
	var side := 1.0 if _id % 2 == 0 else -1.0
	var slide := Vector3.ZERO
	if hurt.has("push"):
		var world_push: Vector3 = hurt.push
		slide = Basis(Vector3.UP, -heading) * Vector3(world_push.x, 0.0, world_push.z) * (FALL_SLIDE * t)
	var roll := Basis(Vector3.BACK, side * PI * 0.5 * t)
	# Keep the lowest flank flush on y = 0 as the body rolls onto its side.
	var offset := Vector3(side * chest * t * 0.45, lerpf(0.0, girth, t), 0.0) + slide
	_model.transform = Transform3D(roll, offset)


func _hurt_transform(heading: float) -> Transform3D:
	if struck == null:
		return Transform3D.IDENTITY
	var given := struck.course(SWAY_ROW, Basis(Vector3.UP, -heading))
	var shift: Vector3 = given.get("shift", Vector3.ZERO)
	shift.y = maxf(shift.y, -girth * 0.5)
	return Transform3D(Basis.IDENTITY, shift)
