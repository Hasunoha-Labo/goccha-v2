extends Node3D
## A creature's v1 body: the imported GLB and its motion meta, driven by explicit seeks
## only. The pose is a function of the observed phase, its progress, the observed clock
## and the distance the body was seen to travel, which sets the stride; nothing advances
## on its own, so a paused or replayed frame shows the same pose. +Z faces the heading.
## Seek windows follow rig.gd (v1 voxel_anim_rig.gd @ ba6af630); the stride follows v1
## voxel_anim_clips.gd advance_move and cap_cadence.
const Bodies := preload("res://actor/creature_bodies.gd")
const MotionMeta := preload("res://actor/motion_meta.gd")
const RigPose := preload("res://actor/rig_pose.gd")
const Legs := preload("res://actor/creature_legs.gd")
const Joins := preload("res://actor/creature_joins.gd")
const Weight := preload("res://actor/creature_weight.gd")
const StruckSway := preload("res://actor/struck_sway.gd")
const Overturn := preload("res://actor/creature_overturn.gd")
const Blow := preload("res://actor/fall_blow.gd")
const Fall := preload("res://actor/fall_body.gd")
const FallGround := preload("res://actor/fall_ground.gd")
const FallRun := preload("res://actor/fall_run.gd")
const FallShape := preload("res://actor/fall_shape.gd")

## #120's windup holds its ground for two thirds, then rushes (ram row: final 16 of 48 ticks).
const RUSH := 2.0 / 3.0
## The telegraph pose is reached three quarters of the way through the hold.
const DRAW_END := RUSH * 0.75
## The rush crosses the ground far faster than legs can step, so a legged body leaps it: the
## feet hold their ground for the first ticks of the rush (2 of 16) while the body drives off
## them, then tuck and swing through, and come down at the blow, where the body stops.
const PUSH := 2.1 / 16.0
## How far the feet draw up toward the body in flight, beyond the leap's own height [m].
const TUCK := 0.05
## The near side, as the row's `depth` has it, of a hero who stands side-on: the arm held out toward the creature, which the
## rules, middle to middle, know nothing of. It hangs over the aim only of one who stands on it;
## from the first of these to the second off it [m], head and chest are what the horn meets.
## Drawn, it stands out 0.29 m as a blow lands and up to 0.35 m at the ready.
const TARGET_SIDE := 0.30
const SIDE_ON_AIM := 0.08
const SIDE_OFF_AIM := 0.2
## The rules land a blow on one side of a line and not on the other, whichever way the target
## moves across it, so a lunge must tell the two apart without knowing the outcome: it stops
## this much shy of a target at the edge of reach, and DROP more of one beyond it [m].
const SHY := 0.06
const DROP := 0.042
## A target this much past the side of the sim's line is not lunged at all [m].
const ASIDE := 0.03
## The quickest a lunge under way carries the body or a foot, its target moving or not [m/s].
const SWAY := 3.5
## The world moves bodies once a tick, so a frame that shows a move may take a tick's worth of
## it however little time the frame itself spans [s].
const TICK := 1.0 / 64.0
const STEP_LIFT := 0.05
## Stepping back to where the world has the body, when nothing else sets the pace [s].
const RETURN := 0.25
## A charge that stops moving has run into something: the body gives up its lunge [s].
const STALL := 0.016
const STALL_FADE := 0.0625
const GRAVITY := 9.8
## The longest pause between two steps that still counts toward the next one's cadence [s].
const STEP_MEMORY := 0.25
## After a drop the body lies still this long before the fall counts as finished.
const DROP_SETTLE := 0.5
## What a body was doing passes into its fall over this long, and its eyes go after this long, as
## in v1 (voxel_death_rigs.gd) [s].
const PASSES := 0.25
const KNOCKED_OUT := 0.12
## How a limp body leaves its spot: aside of the blow [rad], how far [m] and turned [rad]. Those
## of a flock are felled on one spot, one after another, and still lie side by side.
const THROWS: Array[Vector3] = [Vector3(-0.1, 0.42, 0.5), Vector3(0.6, 0.22, -0.7), Vector3(-1.1, 0.38, 0.9),
	Vector3(1.1, 0.44, 0.2), Vector3(-0.6, 0.18, -0.3)]
## Moments of a walk looked at for the one a body sets off with.
const STEPS := 32

## The second of its walk that each kind sets off with, once known (_first_step).
static var _first_steps := {}

## The blows it still gives way to, or null.
var struck: StruckSway
var kind := ""
var meta: RefCounted
var skeleton: Skeleton3D
var anim_player: AnimationPlayer
var bone_index := {}
## Height above the feet where a blow lands: the middle of the body at rest.
var chest := 0.0
## How far the middle stands from the near side, and the lowest and highest a blow meets it [m].
var girth := 0.0
var struck_low := 0.0
var struck_high := 0.0
## How far it reaches to a side, at its widest [m].
var breadth := 0.0
## How long the fall runs, and when the body first meets the ground, in seconds. When a limp one
## does its fall tells (fall_run.gd landing).
var fall_seconds := 0.0
var landing_seconds := 0.0
var _row: Dictionary
var _model: Node3D
var _pose: RefCounted
var _markers := {}
var _hover := 0.0
## How the model stands in this node when nothing moves it: at its size, about its middle.
var _stood := Transform3D.IDENTITY
var _desync := 0.0
## This body's own of THROWS.
var _thrown := Vector3.ZERO
var _walk := 0.0
var _since_step := 0.0
var _last_point := Vector3.INF
var _last_clock := INF
var _legs: RefCounted
var _overturn: RefCounted
## What a limp body did when the blow came, which the fall begins from; null when nobody saw.
var _held: Fall.Pose
## The body's own attack as it lands (fall_blow.gd measure), once asked for.
var _own_blow := {}
## Where the feet stand in this node's frame when braced to leap and when the blow lands.
var _braced: Array[Vector3] = []
var _struck: Array[Vector3] = []
## Where this node stood when the observed body first moved in its windup, if it has.
var _launch: Variant = null
## Where the feet were, seen from the body, when they left the ground.
var _release: Array[Vector3] = []
## How far the body and each tripod stand from where the world has the body (world space).
## The world never hears of it: node position, reach and outcome stay the observed ones.
var _stance := _square(Vector3.ZERO)
## The stance this phase began with, the phase itself and when it was first seen.
var _from := _square(Vector3.ZERO)
var _stage := []
## How high a leap had the body when the phase that cut it short began [m].
var _aloft := 0.0
var _entered := 0.0
## The tick the world said it would end, INF when it did not.
var _ends := INF
var _last_progress := 0.0
var _last_span := 0.0
## How far off, middle to middle, the world lands its blow, and how far to either side of its aim
## there, as its last windup told [m].
var _reach := 0.0
var _line := 0.0
## The longest lunge this body makes [m], and the one the target's observed place asks for now.
var _longest := 0.0
var _ahead := Vector3.ZERO
## How far that has the body and the foot that lands last by now [m], and the time saved up to
## move them in [s].
var _carried := Vector2.ZERO
var _slack := 0.0
var _shown := {}
## How one motion runs into the next, when and where, and how the body is posed for it.
var _joins := Joins.new()
var _weight: Weight
## What the motion shown takes over from: {pose, length, drift, swell}, the pose with the rate each
## bone turned, went and grew at. Empty when there is nothing to take over.
var _over := {}
## Where the clip of the walk shown began, and where the body stood then and was last drawn.
var _walk_from := 0.0
var _drawn_from := Vector3.INF
var _drawn := Vector3.INF


func _init(creature: String, id: int) -> void:
	kind = creature
	name = "Creature%d" % id
	_row = Bodies.row(creature)
	meta = MotionMeta.open(_row.meta)
	_model = (load(_row.glb) as PackedScene).instantiate()
	_model.name = "Model"
	add_child(_model)
	skeleton = _model.find_children("*", "Skeleton3D", true, false)[0]
	anim_player = _model.find_children("*", "AnimationPlayer", true, false)[0]
	anim_player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	for i in skeleton.get_bone_count():
		bone_index[str(skeleton.get_bone_name(i))] = i
	_apply_loop_modes()
	_pose = RigPose.new(self, skeleton, bone_index, meta)
	var attack: String = _row.attack
	for event: Dictionary in meta.events(attack, _window(attack).y):
		_markers[event.name] = event.t
	var bounds := _rest_bounds()
	chest = bounds.get_center().y
	var size := float(_row.get("size", 1.0))
	girth = minf(bounds.size.x, bounds.size.z) * 0.5 * size
	breadth = maxf(bounds.size.x, bounds.size.z) * 0.5 * size
	struck_low = chest - bounds.size.y * 0.25 * size
	struck_high = chest + bounds.size.y * 0.5 * size
	_stood = Transform3D(Basis.from_scale(Vector3.ONE * size), Vector3.UP * chest * (1.0 - size))
	_model.transform = _stood
	_hover = float(meta.data.get("hover_rest_height_m", 0.0))
	# Two creatures of one kind side by side do not breathe in step.
	_desync = fposmod(id * 0.618034, 1.0) * _window(_row.idle).y
	if _row.fall == "overturn":
		_overturn = Overturn.new(self, skeleton, _row.planted, id)
		fall_seconds = Overturn.SECONDS
		landing_seconds = _overturn.landing_seconds
	elif _row.fall == "clip":
		fall_seconds = _window(_row.death).y
		landing_seconds = _first_landing(_row.death)
	elif _row.fall == "limp":
		_thrown = THROWS[id % THROWS.size()]
		fall_seconds = Fall.END
		# Kept for every body of the kind, so that no blow has to wait for it.
		FallShape.measure(skeleton)
	else:
		landing_seconds = sqrt(2.0 * _hover / GRAVITY)
		fall_seconds = landing_seconds + DROP_SETTLE
	if not _row.planted.is_empty():
		_legs = Legs.new(skeleton, _row.planted)
		_seek(attack, _markers.telegraph_hold)
		_braced = _feet()
		_seek(attack, _markers.contact)
		_struck = _feet()
	_weight = Weight.new(kind, _row, self, skeleton, _pose, _legs)
	if not _first_steps.has(kind):
		_first_steps[kind] = _first_step()


## The GLB imports every clip without looping; copy the meta's loop flags onto duplicates
## so the shared imported animations stay untouched.
func _apply_loop_modes() -> void:
	var own := anim_player.get_animation_library("")
	var looped := AnimationLibrary.new()
	for clip_name: StringName in own.get_animation_list():
		var anim := own.get_animation(clip_name)
		var mode := Animation.LOOP_LINEAR if meta.is_looping(String(clip_name)) else Animation.LOOP_NONE
		if anim.loop_mode != mode:
			anim = anim.duplicate()
			anim.loop_mode = mode
		looped.add_animation(clip_name, anim)
	anim_player.remove_animation_library("")
	anim_player.add_animation_library("", looped)


## (start, length) of a clip's play window in seconds of the imported animation. Blender's
## frame_start=1 export puts a copy of frame 1 at frame 0; the window skips it.
func _window(clip: String) -> Vector2:
	var anim := anim_player.get_animation(clip)
	var length := anim.length
	var start := 0.0
	var authored := float(meta.entry(clip).get("duration_sec", 0.0))
	if authored > 0.0 and length - authored > 0.005 and length - authored <= 0.06:
		start = length - authored
		length = authored
	var sub: Vector2 = meta.play_range_seconds(clip, length, meta.is_looping(clip))
	return Vector2(start + sub.x, sub.y)


func _seek(clip: String, at: float) -> void:
	_pose.reset()
	if anim_player.assigned_animation != clip or not anim_player.is_playing():
		anim_player.play(clip, -1.0, 0.0)
	anim_player.speed_scale = 0.0
	var window := _window(clip)
	var local := fposmod(at, window.y) if meta.is_looping(clip) else clampf(at, 0.0, window.y)
	anim_player.seek(window.x + local, true)
	_shown = {"clip": clip, "at": local}


## Axis-aligned bounds of the body's meshes at rest, in this node's frame.
func _rest_bounds() -> AABB:
	var bounds := AABB()
	var first := true
	for mesh: MeshInstance3D in skeleton.find_children("*", "MeshInstance3D", false, false):
		var box := RigPose.transform_under(mesh, self) * mesh.get_aabb()
		bounds = box if first else bounds.merge(box)
		first = false
	return bounds


## The first moment the death clip's root comes back down after rising: the body lands.
func _first_landing(clip: String) -> float:
	var anim := anim_player.get_animation(clip)
	var root := ""
	for bone in skeleton.get_parentless_bones():
		root = skeleton.get_bone_name(bone)
	var track := -1
	for i in anim.get_track_count():
		if anim.track_get_type(i) == Animation.TYPE_POSITION_3D and anim.track_get_path(i).get_concatenated_subnames() == root:
			track = i
	var window := _window(clip)
	if track < 0:
		return window.y
	var step: float = 1.0 / meta.fps
	var heights := PackedFloat32Array()
	var t := 0.0
	while t <= window.y + 0.0001:
		heights.append(anim.position_track_interpolate(track, window.x + t).y)
		t += step
	var peak := 0
	for i in heights.size():
		if heights[i] > heights[peak]:
			peak = i
	for i in range(peak + 1, heights.size() - 1):
		if heights[i] <= heights[i + 1]:
			return i * step
	return window.y


## Poses the body for one observed combatant. `progress` runs 0..1 through the phase (held
## by the view during hitstop), `span` is the phase's length in seconds, `clock` the observed
## clock in seconds. `hurt` carries {push}, the world direction the blow that felled the body
## drove it, and {fall} of one that falls limp (_lie). `target` is where the world has
## the one it fights, or null, and `drawn` where that one is shown, which trails the world;
## `facing` is which way the world has it face, as a struck body is shown at once, and which way
## it is shown to face so far (radians about +Y), or null for toward this body.
func present(point: Vector3, observed: Dictionary, progress: float, span: float, clock: float,
		hurt := {}, target: Variant = null, drawn: Variant = null, facing: Variant = null) -> void:
	var phase: String = observed.phase
	if observed.has("tell"):
		_reach = float(observed.tell.reach) / GocchaExplore.UNITS_PER_TILE
		_line = float(observed.tell.far_half) / GocchaExplore.UNITS_PER_TILE
		_longest = maxf(_reach - _row.horn - _row.depth - SHY, 0.0) if _row.horn > 0.0 else 0.0
	if phase == "fallen" and falls_limp():
		_lie(point, observed.heading, clock, hurt)
		return
	var travelled := 0.0
	if _last_point.is_finite():
		travelled = Vector2(point.x - _last_point.x, point.z - _last_point.z).length()
	var elapsed := clampf(clock - _last_clock, 0.0, 1.0) if is_finite(_last_clock) else 0.0
	var before := Transform3D(Basis(Vector3.UP, observed.heading), _last_point)
	_last_point = point
	_last_clock = clock
	position = point
	var stage := [phase, observed.get("phase_start_tick", 0)]
	var seconds := progress * span
	_model.transform = _stood
	var since := minf(_since_step + elapsed, STEP_MEMORY)
	_since_step = 0.0 if travelled > 0.0 else since
	# What the last phase had come to by now, so one frame a tick or four give the same.
	var reached := progress
	if stage != _stage:
		reached = 1.0
		if _last_span > 0.0 and stage[1] < _ends and not (_is_winding_up() and phase == "strike"):
			reached = minf(_last_progress + elapsed / _last_span, 1.0)
	elif phase == "windup" and progress > RUSH and _launch == null and travelled > 0.0 and _legs != null:
		_launch = before
	var began := clock if not observed.has("phase_start_tick") else clampf(observed.phase_start_tick * TICK, clock - elapsed, clock)
	_turn(phase, observed.heading, seconds, reached, elapsed, clock - began if stage != _stage else -1.0)
	_slack = minf(_slack + elapsed, maxf(elapsed, TICK))
	var shares := _shares((reached - RUSH) / (1.0 - RUSH)) if _is_winding_up() else Vector2.ZERO
	_aim(target, target if drawn == null else drawn, facing, observed.heading, shares, _last_progress > RUSH)
	_joins.pass_time(elapsed)
	if stage != _stage:
		if not _stage.is_empty():
			_aloft = 0.0
			if _launch != null and _stage[0] == "windup":
				_aloft = _rise((reached - RUSH) / (1.0 - RUSH), (1.0 - RUSH) * _last_span)
			if _stage[0] == "move" and phase != "move":
				_walk_on(point, travelled, elapsed, since, clock)
		_join(phase, reached, point if not before.origin.is_finite() else before.origin, span, began, clock)
		_stage = stage
		_ends = observed.get("phase_end_tick", 0) if observed.get("phase_end_tick", 0) > 0 else INF
		_entered = clock
	_last_progress = progress
	_last_span = span
	if phase != "windup" or progress <= RUSH:
		_launch = null
		_release = []
	if phase == "move":
		_walk_on(point, travelled, elapsed, since, clock)
	var into := _joins.into(phase, seconds, clock)
	_stance = _joined(_poise(phase, progress, seconds, clock), phase, progress, into)
	var feet: Array[Vector3] = []
	if phase == "fallen":
		_fall(seconds, hurt.get("push", -global_basis.z))
		# Killed in mid-leap, it drops to the ground before anything else.
		_model.position.y += maxf(_aloft - 0.5 * GRAVITY * seconds * seconds, 0.0)
	else:
		_seek_phase(phase, progress, clock, _walk)
		# The world alone says whether this windup charges: a body that stays put strikes
		# from its planted feet, as the clip has it.
		if phase == "windup" and _launch != null:
			feet = _leap((progress - RUSH) / (1.0 - RUSH), (1.0 - RUSH) * span)
	_blend_over(phase, into)
	var sway := _weight.sway(_joins.weight(phase, _drawn_back(phase, progress), into),
			maxf(Joins.FURTHEST - _level(_stance.body), 0.0))
	_model.position += sway.origin
	_model.basis *= sway.basis
	_stand(feet)
	var given := struck.course(_row.struck, global_basis.inverse()) if struck != null else {}
	if not given.is_empty():
		var away := _weight.give_way(given, basis.inverse() * _stance.body)
		_model.position += away.origin
		_model.basis *= away.basis
		_shown.lean = given.swung
	for attach in skeleton.find_children("*", "BoneAttachment3D", false, false):
		(attach as BoneAttachment3D).on_skeleton_update()


## Turns the body toward `heading`. The phase before had come to `reached`; a new one began `since`
## seconds ago, one that goes on has a minus there. A blow taken and a fall run on their own time,
## which stands still in a hitstop.
func _turn(phase: String, heading: float, seconds: float, reached: float, elapsed: float, since: float) -> void:
	var was: String = _stage[0] if since >= 0.0 and not _stage.is_empty() else phase
	var ran := elapsed - maxf(since, 0.0)
	if not was in ["idle", "move"]:
		ran = (reached - _last_progress) * _last_span
	var after := 0.0
	if since >= 0.0:
		after = since if phase in ["idle", "move"] else seconds
	rotation = Vector3(0, heading + _joins.turn(phase, heading, ran, after), 0)


## The clip of any phase but a fall, whose clip is not all there is to it (_fall).
func _seek_phase(phase: String, progress: float, clock: float, walk: float) -> void:
	var attack: String = _row.attack
	var contact: float = _markers.contact
	var release: float = _markers.get("emit_stop", contact)
	match phase:
		"windup":
			var at: float = _markers.telegraph_hold * smoothstep(0.0, DRAW_END, progress)
			_seek(attack, lerpf(at, contact, smoothstep(RUSH, 1.0, progress)))
		"strike":
			_seek(attack, lerpf(contact, release, progress))
		"recover":
			_seek(attack, lerpf(release, _window(attack).y, progress))
		"move":
			_seek(_row.move, walk)
		_:
			_seek(_row.idle, clock * float(_row.idle_speed) + _desync)


## How far a windup has the body drawn to its hold, 0 for any other phase.
static func _drawn_back(phase: String, progress: float) -> float:
	return progress / DRAW_END if phase == "windup" else 0.0


## Begins `phase`, which the world began at the clock `at`: what the last one, `reached` of the way
## through, had the body do runs on into it.
func _join(phase: String, reached: float, from: Vector3, span: float, at: float, clock: float) -> void:
	var was: String = _stage[0] if not _stage.is_empty() else ""
	var left := Vector2.ZERO
	var over := {}
	if was != "":
		var seconds := reached * _last_span
		var into := _joins.into(was, seconds, clock)
		left = _joins.weight(was, _drawn_back(was, reached), into)
		_from = _joined(_poise(was, reached, seconds, clock), was, reached, into)
		# A blow is shown as the world has it, so neither its strike nor its recovery is joined to what
		# came before. The one exception is meant: a body struck in its recovery goes back into what is
		# left of it, from a flinch and not from its blow, and would snap to the blow's end. No blow can
		# land in a recovery, so joining the pose there moves none.
		var joined := was == "hurt" if phase == "recover" else phase != "strike"
		if was != "fallen" and joined and (phase != was or phase == "hurt"):
			over = _run_out(was, reached, seconds, into, clock)
			over.length = Joins.passing(phase, span * DRAW_END)
	_over = over
	_joins.begin(phase, was, left, at, from)
	if phase == "move":
		if _joins.from_a_stand():
			_walk = _first_steps[kind]
		_walk_from = _walk
		_drawn_from = from + _from.body
		_drawn = _drawn_from


## The pose a phase had come to, and how fast each part was moving in it.
func _run_out(was: String, reached: float, seconds: float, into: float, clock: float) -> Dictionary:
	var prior := _pose_of(was, reached, seconds, into, clock, TICK)
	var pose := _pose_of(was, reached, seconds, into, clock, 0.0)
	var spin := PackedVector3Array()
	var drift := PackedVector3Array()
	var swell := PackedVector3Array()
	for i in skeleton.get_bone_count():
		spin.append(RigPose.spin(prior.rot[i], pose.rot[i], TICK))
		drift.append((pose.pos[i] - prior.pos[i]) / TICK)
		swell.append((pose.scale[i] - prior.scale[i]) / TICK)
	pose.spin = spin
	return {"pose": pose, "drift": drift, "swell": swell}


## The pose a phase had `ago` seconds before it came to `reached`.
func _pose_of(was: String, reached: float, seconds: float, into: float, clock: float, ago: float) -> Dictionary:
	var progress := maxf(reached - ago / _last_span, 0.0) if _last_span > 0.0 else 0.0
	var pace := _joins.velocity.length() / float(_row.move_stride_m)
	if _row.max_cadence_hz > 0.0:
		pace = minf(pace, _row.max_cadence_hz)
	pace *= _cycle()
	if not meta.is_grounded(_row.move):
		pace = maxf(pace, _row.idle_speed)
	_seek_phase(was, progress, clock - ago, _walk - ago * pace)
	_blend_over(was, into - ago)
	return _pose.capture_displayed_pose()


## Has the pose taken over run out into the one the clip has now, `into` seconds after it began.
func _blend_over(phase: String, into: float) -> void:
	if _over.is_empty():
		return
	var t := maxf(into, 0.0)
	var share := Joins.taken(phase, _over.length, t)
	if share >= 1.0:
		return
	var ran := RigPose.coast(t, _over.length)
	var from: Dictionary = _over.pose.duplicate()
	var places: PackedVector3Array = from.pos.duplicate()
	var sizes: PackedVector3Array = from.scale.duplicate()
	for i in places.size():
		places[i] += _over.drift[i] * ran
		sizes[i] = (sizes[i] + _over.swell[i] * ran).max(Vector3.ONE * 0.001)
	from.pos = places
	from.scale = sizes
	_pose.blend_from(from, share, "", 0.0, 0.0, false, ran)
	_weight.keep_up()


## The stance with what the body is behind as it sets off, or runs on as it stops.
func _joined(stance: Dictionary, phase: String, progress: float, into: float) -> Dictionary:
	var by := _behind(stance.body)
	return {"body": stance.body + by + _joins.glide(_drawn_back(phase, progress), into),
		"feet": [stance.feet[0] + by, stance.feet[1] + by], "lifts": stance.lifts}


## How far the body is behind as it sets off, on top of what it is still `off` its place from before:
## one struck as it set off sets off again from there, and the two together stay within FURTHEST.
func _behind(off: Vector3) -> Vector3:
	return _joins.behind.limit_length(maxf(Joins.FURTHEST - _level(off), 0.0))


## The second of the walk that has the body stand most like it does at rest: a start begins with
## it, so that no foot has to slide to where the walk wants it.
func _first_step() -> float:
	_seek(_row.idle, 0.0)
	var rest := _joints()
	var best := 0.0
	var least := INF
	for i in STEPS:
		var at := _window(_row.move).y * i / STEPS
		_seek(_row.move, at)
		var now := _joints()
		var off := 0.0
		for bone in now.size():
			off += now[bone].distance_squared_to(rest[bone])
		if off < least:
			least = off
			best = at
	return best


func _joints() -> PackedVector3Array:
	var out := PackedVector3Array()
	for bone in skeleton.get_bone_count():
		out.append(skeleton.get_bone_global_pose(bone).origin)
	return out


## Walks the clip on to where the body is drawn now that the world has it at `point`.
func _walk_on(point: Vector3, travelled: float, elapsed: float, since: float, clock: float) -> void:
	_joins.walk_to(point, clock)
	# A body that still stands ahead walks less far until the world has caught up with it,
	# so its stride matches the ground it is seen to cover.
	_from.body = _from.body.limit_length(maxf(_from.body.length() - 0.5 * travelled, 0.0))
	var now: Vector3 = point + _from.body + _behind(_from.body)
	if not _drawn.is_finite():
		_drawn = now
	if _joins.is_setting_off(clock):
		# The whole start's ground against the whole start's time, however many frames show it.
		_walk = maxf(_walk, _walk_from + _paced(_level(now - _drawn_from), _joins.into("move", 0.0, clock)))
		_drawn = now
		return
	_stride(_level(now - _drawn) if travelled > 0.0 else 0.0, elapsed, since)
	if travelled > 0.0:
		_drawn = now


static func _level(way: Vector3) -> float:
	return Vector2(way.x, way.z).length()


## How long one step cycle of the walk is in its clip [s].
func _cycle() -> float:
	return _window(_row.move).y / float(_row.stride_cycles)


## How far into the move clip a start is that covered so much ground in `seconds`, by _stride's rules.
func _paced(ground: float, seconds: float) -> float:
	var steps := ground / float(_row.move_stride_m) * _cycle()
	if _row.max_cadence_hz > 0.0:
		steps = minf(steps, (seconds + TICK) * float(_row.max_cadence_hz) * _cycle())
	return steps if meta.is_grounded(_row.move) else seconds * float(_row.idle_speed) + maxf(steps - seconds, 0.0)


## Advances the move clip by the distance covered, as v1 did, never faster than the body's
## cadence allows; a flyer keeps beating its wings when it barely moves. The world moves a
## body once a tick, so the cadence is measured over the time since it last moved, which
## keeps the stride the same however many frames show one tick.
func _stride(travelled: float, elapsed: float, since: float) -> void:
	var grounded: bool = meta.is_grounded(_row.move)
	if not grounded:
		_walk += elapsed * float(_row.idle_speed)
	if travelled <= 0.0:
		return
	var advance := travelled / (float(_row.move_stride_m) / _cycle())
	var cap := float(_row.max_cadence_hz)
	if cap > 0.0:
		advance = minf(advance, since * cap * _cycle())
	if not grounded:
		advance = maxf(advance - since, 0.0)
	_walk += advance


func _feet() -> Array[Vector3]:
	var to_node := RigPose.transform_under(skeleton, self)
	var out: Array[Vector3] = []
	for foot: Vector3 in _legs.feet():
		out.append(to_node * foot)
	return out


## The legs of a charging body, `rush` of the way (0..1) through a rush of `seconds`. The
## flight is a thrown body's arc over the time it has, so it lands when the blow does.
func _leap(rush: float, seconds: float) -> Array[Vector3]:
	var feet: Array[Vector3] = []
	if rush <= PUSH:
		var behind := transform.affine_inverse() * (_launch as Transform3D)
		for foot in _braced:
			var held := behind * foot
			# The ground under the body is the ground the feet push on.
			feet.append(Vector3(held.x, foot.y, held.z))
		_release = feet
		_shown.leap = "push"
	else:
		var flight := (rush - PUSH) / (1.0 - PUSH)
		var rise := _rise(rush, seconds)
		_model.position.y = rise
		var from := _release if not _release.is_empty() else _braced
		for i in from.size():
			var foot := from[i].lerp(_struck[i], smoothstep(0.0, 1.0, flight))
			feet.append(foot + Vector3.UP * (rise + TUCK * sin(PI * sqrt(flight))))
		_shown.leap = "flight"
		_shown.rise = rise
	return feet


## How high the leap has the body, `rush` of the way through a rush of `seconds`.
static func _rise(rush: float, seconds: float) -> float:
	var flight := clampf((rush - PUSH) / (1.0 - PUSH), 0.0, 1.0)
	var airborne := (1.0 - PUSH) * seconds
	return 0.5 * GRAVITY * airborne * airborne * flight * (1.0 - flight)


## A stance with the body and both tripods the same way ahead.
static func _square(ahead: Vector3) -> Dictionary:
	return {"body": ahead, "feet": [ahead, ahead], "lifts": [0.0, 0.0]}


## How far a blow must be carried to reach `target`, along the committed heading only: a
## target that has stepped aside or away is not followed, and is not touched. Whether it is in
## reach and on the line is the world's to say; how much room there is, is seen where it is
## `drawn` and in how far side-on it is `facing` there. `shares` of the lunge are what the
## body and its last foot make of it now; with the lunge `under_way` neither is carried faster
## than SWAY, so the aim gives way to that.
func _aim(target: Variant, drawn: Variant, facing: Variant, heading: float, shares: Vector2, under_way: bool) -> void:
	if target == null or _longest <= 0.0:
		_ahead = Vector3.ZERO
		_carried = Vector2.ZERO
		return
	var along := Vector3(sin(heading), 0.0, cos(heading))
	var to: Vector3 = (target as Vector3) - position
	to.y = 0.0
	var seen: Vector3 = (drawn as Vector3) - position
	# The sim's own test: middle to middle, whatever way the body faces.
	var beyond: float = to.length() - _reach
	var side := 0.0
	if facing != null:
		side = sin(facing.x - heading) ** 2
		# One out of reach is not struck, so nothing cuts its turn short.
		if beyond > 0.0:
			side = maxf(side, sin(facing.y - heading) ** 2)
	var off := absf(Vector3(seen.x, 0.0, seen.z).cross(along).y)
	var depth := lerpf(_row.depth, TARGET_SIDE, side * (1.0 - smoothstep(SIDE_ON_AIM, SIDE_OFF_AIM, off)))
	var gap: float = along.dot(seen) - _row.horn - depth - maxf(beyond + SHY, 0.0)
	if beyond > 0.0:
		gap -= DROP
	var across := absf(to.cross(along).y)
	var asked := clampf(gap, 0.0, _longest) * (1.0 - smoothstep(_line, _line + ASIDE, across))
	# A stopped charge with its target still too far off has nothing to lunge at.
	if _launch != null and beyond > 0.0:
		asked *= 1.0 - smoothstep(STALL, STALL_FADE, _since_step)
	if under_way:
		for part in 2:
			if shares[part] > 0.0:
				asked = clampf(asked, (_carried[part] - SWAY * _slack) / shares[part], (_carried[part] + SWAY * _slack) / shares[part])
	var moved := (shares * asked - _carried).abs()
	_slack = maxf(_slack - maxf(moved.x, moved.y) / SWAY, 0.0)
	_carried = shares * asked
	_ahead = along * asked


func _is_winding_up() -> bool:
	return not _stage.is_empty() and _stage[0] == "windup"


## The shares of a lunge the body and the foot that lands last have made, `rush` of the way
## through the rush. A leaping body takes its feet along, and a flying one has none to wait for.
func _shares(rush: float) -> Vector2:
	if _launch != null:
		return Vector2.ONE * smoothstep(PUSH, 1.0, rush)
	var body := smoothstep(0.0, 1.0, rush)
	return Vector2(body, body if _legs == null else smoothstep(0.0, 1.0, 2.0 * rush - 1.0))


## The stance a phase calls for, given the one it began with.
func _poise(phase: String, progress: float, seconds: float, clock: float) -> Dictionary:
	match phase:
		"windup":
			if progress <= RUSH:
				return _pace(Vector3.ZERO, progress / DRAW_END)
			var rush := (progress - RUSH) / (1.0 - RUSH)
			if _launch != null:
				return _square(_ahead * _shares(rush).x)
			return _lunge(rush)
		"recover":
			# Thrown back off the blow: the body draws its lunge in at once and slows as it comes
			# home, so the horn leaves whoever it struck as they stand up rather than resting on them
			# through the whole recovery. The feet follow at the same pace.
			return _pace(Vector3.ZERO, seconds / RETURN, true)
		"strike", "hurt":
			# It stands where it is; a foot caught in the air is put straight down.
			var down := 1.0 - clampf(progress * 2.0, 0.0, 1.0)
			return {"body": _from.body, "feet": _from.feet, "lifts": [_from.lifts[0] * down, _from.lifts[1] * down]}
		"move":
			# Feet caught apart step under the body as it walks off.
			return _pace(_from.body, (clock - _entered) / RETURN)
		"fallen":
			if _overturn != null:
				# The feet stay where they stood until the blow has the body off the ground.
				var home := smoothstep(0.0, 1.0, (seconds - Overturn.TOSS) / RETURN)
				var down := 1.0 - clampf(seconds / Overturn.SQUASH, 0.0, 1.0)
				return {"body": _from.body.lerp(Vector3.ZERO, home),
					"feet": [_from.feet[0].lerp(Vector3.ZERO, home), _from.feet[1].lerp(Vector3.ZERO, home)],
					"lifts": [_from.lifts[0] * down, _from.lifts[1] * down]}
			return _pace(Vector3.ZERO, seconds / RETURN)
	return _pace(Vector3.ZERO, (clock - _entered) / RETURN)


## Steps from the stance the phase began with to one standing `to` ahead. A body `recoiling`
## sets off at speed and slows as it arrives instead of gathering pace first.
func _pace(to: Vector3, q: float, recoiling := false) -> Dictionary:
	var body: Vector3 = _from.body
	var feet := []
	var lifts := []
	for tripod in 2:
		var start: Vector3 = _from.feet[tripod]
		var step := clampf(2.0 * q - tripod, 0.0, 1.0)
		feet.append(start.lerp(to, smoothstep(0.0, 1.0, step)))
		var lift: float = _from.lifts[tripod] * (1.0 - clampf(2.0 * q, 0.0, 1.0))
		if step > 0.0 and step < 1.0:
			lift = maxf(lift, minf(STEP_LIFT, start.distance_to(to)) * sin(PI * step))
		lifts.append(lift)
	var way := clampf(q, 0.0, 1.0)
	way = 1.0 - (1.0 - way) ** 2 if recoiling else smoothstep(0.0, 1.0, way)
	return {"body": body.lerp(to, way), "feet": feet, "lifts": lifts}


## Lunges at the target with three feet always down: the first tripod steps, then the second.
## The first always goes half the longest lunge, from where its legs let the body end
## anywhere from its own place to the full length, however the target moves meanwhile.
func _lunge(q: float) -> Dictionary:
	if _longest <= 0.0:
		return _square(Vector3.ZERO)
	var first := Vector3(sin(rotation.y), 0.0, cos(rotation.y)) * 0.5 * _longest
	var lead := clampf(2.0 * q, 0.0, 1.0)
	var follow := clampf(2.0 * q - 1.0, 0.0, 1.0)
	# Both are lifted clear, even to step in place: where the second lands follows the target.
	return {
		"body": _ahead * _shares(q).x,
		"feet": [first * smoothstep(0.0, 1.0, lead), _ahead * _shares(q).y],
		"lifts": [STEP_LIFT * sin(PI * lead), STEP_LIFT * sin(PI * follow)],
	}


## Puts the body and its feet where the stance has them. `feet` are the feet a leap asks
## for; otherwise they are the clip's own.
func _stand(feet: Array[Vector3]) -> void:
	var into := basis.inverse()
	var body: Vector3 = into * _stance.body
	_shown.lunge = body.length()
	var split: bool = _stance.feet[0] != _stance.body or _stance.feet[1] != _stance.body or _stance.lifts != [0.0, 0.0]
	if _legs == null or (feet.is_empty() and not split):
		_model.position += body
		return
	if feet.is_empty():
		feet = _feet()
	_model.position += body
	var to_skeleton := RigPose.transform_under(skeleton, self).affine_inverse()
	var targets: Array[Vector3] = []
	for i in feet.size():
		# Legs are listed front to back, left then right; tripods alternate, as in v1's walk.
		var tripod := (i / 3 + i % 3) % 2
		var stand: Vector3 = into * _stance.feet[tripod]
		targets.append(to_skeleton * (feet[i] + stand + Vector3.UP * float(_stance.lifts[tripod])))
	_legs.place(targets)


## Whether this body falls by its blow alone, and so needs fall_by() once it is known.
func falls_limp() -> bool:
	return _row.fall == "limp"


## This body's own attack as it lands, in its own frame: where the weapon the row's `horn` tells
## of goes. The pose shown is left as it was.
func own_blow() -> Dictionary:
	if _own_blow.is_empty():
		var kept: Dictionary = _pose.snapshot()
		var placed := _model.transform
		var shown := _shown
		_model.transform = _stood
		var contact: float = _markers.contact
		_seek(_row.attack, contact)
		var bone: int = bone_index.get("head", 0)
		var weapon := _bone_place(bone).affine_inverse() * Vector3(0.0, chest, _row.horn)
		_own_blow = Blow.measure(func(at: float) -> void: _seek(_row.attack, at),
			func() -> Vector3: return _bone_place(bone) * weapon, contact)
		_model.transform = placed
		_pose.restore(kept)
		_shown = shown
	return _own_blow


func _bone_place(bone: int) -> Transform3D:
	return RigPose.transform_under(skeleton, self) * skeleton.get_bone_global_pose(bone)


## Begins this body's fall where the world has it. It falls from its hover, whatever it was doing,
## so that a blow alike has it lie alike; what it was doing passes into the fall as it is shown.
func fall_by(blow: Blow, ground: FallGround, point: Vector3, heading: float) -> FallRun:
	var pose: Dictionary = _pose.capture_displayed_pose()
	var stood := Transform3D(basis, position - point) * RigPose.transform_under(skeleton, self)
	var seen := _last_point.is_finite()
	_stand_at(point, heading)
	var fall := Fall.new(skeleton, Transform3D(basis, Vector3.ZERO) * RigPose.transform_under(skeleton, self),
		blow, ground, _thrown)
	_held = fall.shown(pose, stood) if seen else null
	return FallRun.new(fall)


func _stand_at(point: Vector3, heading: float) -> void:
	position = point
	rotation = Vector3(0, heading, 0)
	_model.transform = _stood
	_seek(_row.idle, 0.0)


## Shows a limp body: `hurt.fall` is {run, seconds} of its fall, {run} alone when it fell unseen
## and only its end is shown, {pending} in the frame its blow is still to be told, or missing.
## A body whose end is not known yet lies on its back meanwhile: it is never left out.
func _lie(point: Vector3, heading: float, clock: float, hurt: Dictionary) -> void:
	var fall: Dictionary = hurt.get("fall", {})
	var seen := _last_point.is_finite()
	if fall.has("pending"):
		if not seen:
			_stand_at(point, heading)
		return
	_last_point = point
	_last_clock = clock
	var run: FallRun = fall.get("run")
	var seconds: float = fall.get("seconds", Fall.END)
	if run != null and (fall.has("seconds") or run.is_ended()):
		if not _shown.has("fall") or not seen:
			_stand_at(point, heading)
		run.put(skeleton, run.pose_at(seconds), _held, smoothstep(0.0, PASSES, seconds))
		_shown = {"clip": "", "at": seconds, "fall": true}
	else:
		_stand_at(point, heading)
		_lay_on_its_back(hurt.get("push", -global_basis.z))
		_shown.erase("fall")
	if bone_index.has("ko_eyes") and seconds > KNOCKED_OUT:
		skeleton.set_bone_pose_scale(bone_index.ko_eyes, Vector3.ONE)
	for attach in skeleton.find_children("*", "BoneAttachment3D", false, false):
		(attach as BoneAttachment3D).on_skeleton_update()


## `push` is the way the blow drove it; with none to be had, one from the way it faces.
func _fall(seconds: float, push: Vector3) -> void:
	if not _row.death.is_empty():
		_seek(_row.death, seconds)
		if _overturn != null:
			# Only the eyes are the clip's.
			_overturn.pose(seconds, global_basis.inverse() * push)
		return
	# A body without a death clip stops flying and drops out of its hover.
	_seek(_row.idle, 0.0)
	var t := minf(seconds, landing_seconds)
	var dropped := 0.5 * GRAVITY * t * t
	_shown.dropped = dropped
	_model.position.y -= dropped


## The fixed pose of a limp body whose fall is not worked out yet, off its spot by the blow.
func _lay_on_its_back(push: Vector3) -> void:
	var middle: Vector3 = Vector3.UP * _row.lies \
			+ global_basis.inverse() * push.rotated(Vector3.UP, _thrown.x) * _thrown.y
	_model.basis = Basis(Vector3.UP, _thrown.z) * Basis(Vector3.LEFT, 0.5 * PI) * _stood.basis
	_model.position = middle - _model.basis * (Vector3.UP * chest)


## A vfx socket's point in the world, or this body's origin when the meta lacks it.
func socket_point(socket_name: String) -> Vector3:
	var sock: Dictionary = meta.vfx_socket(socket_name)
	if not bone_index.has(str(sock.get("bone", ""))):
		return global_position
	var bone: int = bone_index[str(sock.bone)]
	return skeleton.global_transform * skeleton.get_bone_global_pose(bone) * MotionMeta.socket_transform(sock).origin


## What the body shows: clip, seconds into its window, the stage and height of a leap, the
## swing of the blows taken, the height dropped and how far the body stands ahead in a lunge. For tests
## and captures only.
func observe() -> Dictionary:
	return _shown.merged({"walk": _walk})
