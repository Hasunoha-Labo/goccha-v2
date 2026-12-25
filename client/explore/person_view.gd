extends Node3D
## One person in view, on the hero's rig and at the hero's size, in the parts their public look
## gives them (person_look.gd). Where this node stands and which way it is turned is all that others
## set or read of them; the figure under it walks there by its own strides.
##
## Whatever they do comes from the pose the world tells: how somebody holds a raised arm, gives way
## to a blow and falls is the hero's way of doing it. Nobody is told whose blow it was, so a person
## struck gives way to a plain one from the front, as any body whose striker is out of sight.
##
## Somebody seen for the first time is not drawn for the few frames in which their look is worked
## out beside the main thread (look_work.gd), nor somebody found lying until all of their fall is
## (fall_run.gd). No frame waits for either. Outside the picture nobody is posed.

const Blow := preload("res://actor/fall_blow.gd")
const CharacterParts := preload("res://actor/character_parts.gd")
const Fall := preload("res://actor/fall_body.gd")
const FallGround := preload("res://actor/fall_ground.gd")
const FallRun := preload("res://actor/fall_run.gd")
const Figure := preload("res://actor/protagonist_figure.gd")
const LookWork := preload("res://actor/look_work.gd")
const PersonLook := preload("res://actor/person_look.gd")
const StruckSway := preload("res://actor/struck_sway.gd")
## The hero's, for the body is the same: how far the skin of the chest is from its middle, and how
## high a blow meets it [m].
const GIRTH := 0.15
const CHEST := 0.95
## Nobody walks this far in a frame: they were moved [m].
const MOVED := 1.0
## Around the middle of a body, all that shows of it and of its shadow, which is longest under the
## lowest sun that still casts one: 11 degrees up (daylight.gd, PATH) [m].
const REACH := 7.5
## What a sight line meets, per bone: how far up the bone its middle is, and half its size [m].
const BLOCKS := {"head": Vector2(0.2, 0.19), "chest": Vector2(0.05, 0.15), "pelvis": Vector2(0.0, 0.13),
		"shin_l": Vector2(0.0, 0.07), "shin_r": Vector2(0.0, 0.07)}

## For checks: everybody is drawn in the frame they are first seen in, however long it takes.
static var at_once := false
## The frame in which somebody was last made ready, so that a crowd is spread over several.
static var _made_in := -1

## Null until somebody is first presented.
var figure: Node3D
var _wanted := []
var _look := {}
var _shown := []
var _stands := false
var _struck: StruckSway
var _hurt_at := -1
var _fell_at := -1
var _fall: FallRun
## Whether they were down already when they were first seen, or seen again: nobody sees them drop.
var _found_down := false


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		_rise()


## Shows `row` of the observation once this node stands where they are. `land` may be null, where
## the ground is level. With `wait` they are drawn at once if they are new or found lying.
func present(row: Dictionary, port: RefCounted, land: Node3D, delta: float, wait := false) -> void:
	wait = wait or at_once
	var dressed := _dress(row.get("look", 0), row.get("calling", ""), wait)
	var phase: String = row.get("phase", "idle")
	if phase != "fallen":
		_rise()
	elif dressed:
		# Not before: how a body falls and lies is measured on the parts it is drawn in.
		_go_down(row, land)
		if _found_down and wait:
			_fall.pose_at(Fall.END)
	if not dressed or (_found_down and not _fall.is_ended()):
		visible = false
		return
	var now: float = port.snapshot.tick
	var tps: float = port.ticks_per_second()
	var scale: Vector2i = port.snapshot.time_scale
	if _is_out_of_picture() and (_fall == null or _fall.is_ended()):
		# Back in the picture they are as new, so nothing is caught up with.
		figure.teleport(position, rotation.y)
		figure.struck = null
		_struck = null
		_hurt_at = -1
		_stands = false
		visible = true
		return
	figure.paused = port.paused
	figure.time_scale = float(scale.x) / scale.y
	if _stands and figure.position.distance_to(position) < MOVED:
		figure.place(position, rotation.y, row.velocity != Vector2.ZERO)
	else:
		figure.teleport(position, rotation.y)
	var since: float = now - row.get("phase_start_tick", 0)
	var length: float = row.get("phase_end_tick", 0) - row.get("phase_start_tick", 0)
	var state := {"phase": phase, "heading": rotation.y}
	_sway(row, now, tps)
	var fall := {}
	if phase == "fallen":
		fall = {"run": _fall, "seconds": Fall.END if _found_down else since / tps}
		if fall.seconds >= Fall.END:
			_fall.rest()
	visible = true
	_stands = true
	if not figure.present_combat(state, clampf(since / length, 0.0, 1.0) if length > 0.0 else 1.0, false, fall, delta):
		figure.advance(delta)


## Boxes about the body as it is posed now, for sight lines past it.
func boxes() -> Array[AABB]:
	var out: Array[AABB] = []
	if figure == null:
		return out
	var bones: Skeleton3D = figure.skeleton()
	for bone: String in BLOCKS:
		var at := bones.global_transform * bones.get_bone_global_pose(bones.find_bone(bone))
		var half := Vector3.ONE * (BLOCKS[bone] as Vector2).y
		out.append(AABB(at * Vector3(0.0, BLOCKS[bone].x, 0.0) - half, half * 2.0))
	return out


## Whether they can be drawn in the look of that number and calling, or in the one before it while
## a new one is worked out.
func _dress(number: int, calling: String, wait: bool) -> bool:
	if _shown == [number, calling]:
		return true
	if _wanted != [number, calling]:
		_wanted = [number, calling]
		_look = PersonLook.of(number, calling)
	if wait or _made_in != Engine.get_process_frames():
		if figure == null:
			_made_in = Engine.get_process_frames()
			_make_figure(number)
		if LookWork.ready(figure.body(), _look.parts, _look.colours, wait):
			_made_in = Engine.get_process_frames()
			_shown = _wanted
			figure.body().show_character(CharacterParts.look_key(_look.parts, _look.colours))
	return not _shown.is_empty()


func _make_figure(number: int) -> void:
	figure = Figure.new(number)
	figure.name = "Figure"
	figure.auto_advance = false
	# It strides by how far it is set on across the world, so this node must not carry it.
	figure.top_level = true
	add_child(figure)


func _is_out_of_picture() -> bool:
	var camera := get_viewport().get_camera_3d() if is_inside_tree() else null
	if camera == null:
		return false
	var middle := global_position + Vector3.UP * CHEST
	return camera.get_frustum().any(func(side: Plane) -> bool: return side.distance_to(middle) > REACH)


## Has the body give way to the blow that began the pain it is in.
func _sway(row: Dictionary, now: float, tps: float) -> void:
	if row.get("phase") == "hurt" and row.phase_start_tick != _hurt_at:
		_hurt_at = row.phase_start_tick
		if _struck == null:
			_struck = StruckSway.new()
		_struck.take(_hurt_at, Blow.unseen(rotation.y, GIRTH, CHEST), 1.0)
	if _struck != null:
		_struck.look({"phase": "idle", "phase_start_tick": 0, "phase_end_tick": 0}.merged(row, true), now, tps)
		if _struck.is_over():
			_struck = null
	figure.struck = _struck


func _go_down(row: Dictionary, land: Node3D) -> void:
	if _fell_at == row.phase_start_tick:
		return
	_rise()
	_fell_at = row.phase_start_tick
	_found_down = not _stands
	var level := position.y
	var read := FallGround.of_land(land) if land != null else func(_cell: Vector2i) -> Dictionary:
		return {"corners": Vector4.ONE * level, "solid": false, "boxes": [] as Array[AABB]}
	_fall = figure.fall_by(Blow.unseen(rotation.y, GIRTH, CHEST), FallGround.new(position, read), rotation.y)


func _rise() -> void:
	if _fall != null:
		_fall.stop()
	_fall = null
	_fell_at = -1
	_found_down = false
