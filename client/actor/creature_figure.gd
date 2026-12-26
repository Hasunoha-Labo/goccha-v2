extends Node3D
## A creature's v1 body: the imported GLB and its motion meta, driven by explicit seeks
## only. The pose is a function of the observed phase, its progress, the observed clock
## and the distance the body was seen to travel, which sets the stride; nothing advances
## on its own, so a paused or replayed frame shows the same pose. +Z faces the heading.
## Seek windows follow rig.gd (v1 voxel_anim_rig.gd @ ba6af630); the stride follows v1
## voxel_anim_clips.gd advance_move and cap_cadence.
const Bodies := preload("res://actor/creature_bodies.gd")
const MotionMeta := preload("res://actor/motion_meta.gd")
const Rig := preload("res://actor/rig.gd")
const RigPose := preload("res://actor/rig_pose.gd")
const Legs := preload("res://actor/creature_legs.gd")
const ManyLegs := preload("res://actor/many_legs.gd")
const Steps := preload("res://actor/creature_steps.gd")
const Joins := preload("res://actor/creature_joins.gd")
const Weight := preload("res://actor/creature_weight.gd")
const StruckSway := preload("res://actor/struck_sway.gd")
const Gear := preload("res://actor/creature_gear.gd")
const Sweep := preload("res://actor/creature_sweep.gd")
const Listen := preload("res://actor/creature_listen.gd")
const Overturn := preload("res://actor/creature_overturn.gd")
const Blow := preload("res://actor/fall_blow.gd")
const Fall := preload("res://actor/fall_body.gd")
const FallGround := preload("res://actor/fall_ground.gd")
const FallRun := preload("res://actor/fall_run.gd")
const FallShape := preload("res://actor/fall_shape.gd")

## Display convention for a windup that does not rush: hold for two thirds, then finish.
## A charging windup overrides this from the world's observed `tell.rush_ticks`.
const RUSH := 2.0 / 3.0
## The telegraph pose is reached three quarters of the way through the hold.
const DRAW_END := RUSH * 0.75
## The rush crosses the ground far faster than legs can step, so a legged body leaps it: the
## feet hold their ground for the first ticks of the rush while the body drives off them,
## then tuck and swing through, and come down at the blow, where the body stops [ticks].
const PUSH_TICKS := 2.1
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
## Less than this from one frame to the next is no turn [rad].
const TURNED := 0.0001
## When each foot steps from where a walk left it to where a stand or a wind-up has it [s].
const STEPS_UP: Array[Vector2] = [Vector2(0.0, 0.28), Vector2(0.28, 0.56)]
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
## What a body was doing passes into its fall over this long, and its eyes shut and then are crosses after
## these, as in v1 (voxel_death_rigs.gd) [s].
const PASSES := 0.25
## In these a body whose row has a `gait` walks and stands on its own feet; in any other its clip has them,
## once it has taken them over: in a wind-up by its hold, in the others within these [s].
const OWN_FEET: Array[String] = ["idle", "move", "hurt"]
const TAKES := {"notice": 0.24, "strike": 0.12, "recover": RETURN}
## From how much of a leg's length on the body begins to follow the foot, and what it never leaves it short of.
const HELD := Vector2(0.84, 0.95)
## How much further out than a foot can stand it still stands without the body giving way.
const FOLDED := 1.1
## How much further from its hip than folded right up a foot stays, of the length of its leg.
const UNFOLDED := 0.04
## From where on the way up to its hip the foot of a leg that folds back (many_legs.gd) bears its body less and less,
## and where no more: a body rises off feet that stand close under it, not off one on its way up past its hip
## [of the height of the hip].
const BEARS := Vector2(0.35, 0.6)
## How fast the feet of one that goes turned aside step round with it, where it stands and on its way [m/s].
const STEPS_ROUND := {"idle": 0.7, "hurt": 0.7, "move": 0.4}
## A foot that its clip has as high as the first is about to leave the ground, and has left it by the second [m].
const RAISED := Vector2(0.01, 0.06)
## How long the ground takes to have the feet of limbs that were folded, all of what moves the body kept from them [s].
const LANDS := 0.15
const SHUT := 0.06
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
## How the feet of a two-legged body with `rounds` go with it as it turns, and how far out they stand.
var _turning := Steps.new()
var _out := 0.0
## The ground those feet covered by turning, in this frame and since this walk began [m].
var _round := 0.0
var _rounded := 0.0
## How a body with a `gait` walks (many_legs.gd), or null; where its feet and hips are at rest [this node's
## frame]; and where its feet were drawn last [world, but for the height, which is over the ground] and what
## the stand its last pose ran out of did with them.
var _gait: ManyLegs
var _id: int
var _homes := PackedVector3Array()
var _hips := PackedVector3Array()
var _trod := PackedVector3Array()
var _gestured := PackedVector3Array()
## How far the feet of such a body are turned about `_pivot` from how they stand at rest, now and as this phase
## began [rad]: a clip may leave them so. And how many times longer than another it takes over the pose of
## its walk or its stand, so that they can step round with it.
var _aside_now := 0.0
var _aside_from := 0.0
var _pivot := Vector3.ZERO
var _turns_in := 1.0
## Whether they step round by its rule while a clip has them, for the world turns the body meanwhile, and where
## that body stood in the last frame.
var _goes_round := false
var _faced := Transform3D.IDENTITY
## Whether folded limbs (as in a still/open ambush) are still unfolding via _blend_over before gait takes them.
var _unfolding := false
## Since when the ground has the feet of a body whose limbs were folded [s].
var _landed := -INF
## Where the clip that takes the feet over stands once it has, or empty where they follow it [this node's frame].
var _lands := PackedVector3Array()
var _overturn: RefCounted
## What a limp body did when the blow came, which the fall begins from; null when nobody saw.
var _held: Fall.Pose
## The body's own attack as it lands (fall_blow.gd measure), once asked for.
var _own_blow := {}
## Where the feet stand in this node's frame when braced to leap and when the blow lands.
var _braced: Array[Vector3] = []
var _struck: Array[Vector3] = []
## Where this node stood when the observed body first moved in its windup, if it has, and where its
## feet stood in that frame when the rush began (empty falls back to `_braced`).
var _launch: Variant = null
var _launched_feet: Array[Vector3] = []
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
var _last_rush := RUSH
## How many final ticks of the current windup rush (from `observed.tell.rush_ticks`), 0 when standing.
var _rush_ticks := 0
## How far off, middle to middle, the world lands its blow, and how far to either side of its aim
## there, as its last windup told [m].
var _reach := 0.0
var _line := 0.0
## The longest lunge this body makes [m], and the one the target's observed place asks for now.
var _longest := 0.0
var _ahead := Vector3.ZERO
## The level swing the world tells of (creature_sweep.gd), or {}, and how its clip runs; null for a kind
## that has none.
var _sweep := {}
var _swing: Sweep
## Whether this phase took over from a walk.
var _walked := false
## Turns the head to `heard`, the last sound it heard as creature_listen.gd has it; null for one that does not.
var heard := {}
var _listen: Listen
## How much of its listening shows, and how much did as this phase began.
var _heeds := 1.0
var _heeded := 1.0
## How far that has the body and the foot that lands last by now [m], and the time saved up to
## move them in [s].
var _carried := Vector2.ZERO
var _slack := 0.0
var _shown := {}
## How one motion runs into the next, when and where, and how the body is posed for it.
var _joins := Joins.new()
var _weight: Weight
## What it carries that is not of its body, or null.
var _gear: Gear
## Whether each leg of `weight` steps first (0) or last (1) in a lunge; empty for a body whose feet go
## with it.
var _steps := []
## How those feet were last drawn and when, how fast they go, and the two as a walk ended [world space].
var _soles: Array[Transform3D] = []
var _soled := 0.0
var _swift := PackedVector3Array()
var _left: Array[Transform3D] = []
var _ran := PackedVector3Array()
var _left_at := 0.0
## Where those feet stand once a wind-up is drawn, by the clip of the attack [the frame of the model].
var _drawn_feet := {}
## How quickly it steps, against STEPS_UP: a wind-up has both where its blow wants them once it is drawn.
var _haste := 1.0
## What the motion shown takes over from: {pose, length, drift, swell}, the pose with the rate each
## bone turned, went and grew at. Empty when there is nothing to take over.
var _over := {}
## Where the clip of the walk shown began, and where the body stood then and was last drawn.
var _walk_from := 0.0
var _drawn_from := Vector3.INF
var _drawn := Vector3.INF


## `row` stands in for the kind's own, for a test of what no kind uses yet.
func _init(creature: String, id: int, row := {}) -> void:
	kind = creature
	_id = id
	name = "Creature%d" % id
	_row = Bodies.row(creature) if row.is_empty() else row
	_joins.inertia = _row.get("inertia", 1.0)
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
	if _row.has("gear"):
		_gear = Gear.new(_row.gear, skeleton, meta)
	if not _row.planted.is_empty():
		_legs = Legs.new(skeleton, _row.planted)
		_seek(_row.idle, 0.0)
		_legs.measure_soles()
	_weight = Weight.new(kind, _row, self, skeleton, _pose, _legs)
	_steps = _row.get("steps", [])
	if _row.get("rounds", false):
		_seek(_row.idle, 0.0)
		var feet := _soles_now()
		for foot: Transform3D in feet:
			_out += _level(foot.origin) / feet.size()
	if meta.entry(attack).has("sweep"):
		_swing = Sweep.new(_markers, meta.entry(attack).sweep, meta.fps, _window(attack).y)
	if _row.has("listens"):
		_listen = Listen.new(_row.listens)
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
	var hide_skin: bool = meta.entry(clip).get("hide_skin", false) == true
	for mesh: MeshInstance3D in skeleton.find_children("*", "MeshInstance3D", false, false):
		mesh.visible = not hide_skin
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
		_rush_ticks = int(observed.tell.rush_ticks)
	else:
		_rush_ticks = 0
	var swept: Dictionary = observed.get("sweep", {}) if _swing != null else {}
	if not swept.is_empty():
		assert(float(swept.half) <= _swing.widest() + 0.001, "%s is drawn to swing no further round than %.2f rad to a side" % [kind, _swing.widest()])
		_longest = _swing.steps_in(swept)
	if phase == "fallen" and falls_limp():
		_lie(point, observed.heading, clock, hurt)
		return
	if phase == "still" and _row.has("still"):
		position = point
		rotation = Vector3(0.0, observed.heading, 0.0)
		_faced = Transform3D(basis, point)
		_unfolding = false
		_model.transform = _stood
		if _gear != null:
			_gear.hold()
		_seek(_row.still, 0.0)
		for attach in skeleton.find_children("*", "BoneAttachment3D", false, false):
			(attach as BoneAttachment3D).on_skeleton_update()
		_last_point = point
		_last_clock = clock
		_stage = [phase, observed.get("phase_start_tick", 0)]
		_last_progress = progress
		_last_span = span
		_over = {}
		return
	if _gait == null and _row.get("gait", false):
		_find_its_feet()
	# Not before it is in the tree: out of it a player that has shown one moment of a clip shows no other.
	if _legs != null and _braced.is_empty():
		_seek(_row.attack, _markers.telegraph_hold)
		_braced = _feet()
		_seek(_row.attack, _markers.contact)
		_struck = _feet()
	var travelled := 0.0
	if _last_point.is_finite():
		travelled = Vector2(point.x - _last_point.x, point.z - _last_point.z).length()
	var elapsed := clampf(clock - _last_clock, 0.0, 1.0) if is_finite(_last_clock) else 0.0
	var before := Transform3D(Basis(Vector3.UP, rotation.y if not _stage.is_empty() else observed.heading), _last_point)
	_last_point = point
	_last_clock = clock
	position = point
	var stage := [phase, observed.get("phase_start_tick", 0)]
	var seconds := progress * span
	var rush_at := _rush_at(span)
	_model.transform = _stood
	if _gear != null:
		_gear.hold()
	var since := minf(_since_step + elapsed, STEP_MEMORY)
	_since_step = 0.0 if travelled > 0.0 else since
	var began := clock if not observed.has("phase_start_tick") else clampf(observed.phase_start_tick * TICK, clock - elapsed, clock)
	var until := maxf(began - (clock - elapsed), 0.0)
	# What the last phase had come to at `began`, so one frame a tick or four give the same.
	var reached := progress
	if stage != _stage:
		reached = 1.0
		if _last_span > 0.0 and stage[1] < _ends and not (_is_winding_up() and phase == "strike"):
			reached = minf(_last_progress + until / _last_span, 1.0)
	elif phase == "windup" and progress > rush_at and _launch == null and travelled > 0.0 and _legs != null:
		_launch = before
		_launched_feet.clear()
		if _gait != null:
			if (_goes_round or _gait.is_handing()) and _trod.size() == _braced.size():
				var inv := before.affine_inverse()
				for i in _trod.size():
					var local := inv * Vector3(_trod[i].x, before.origin.y + _trod[i].y, _trod[i].z)
					_launched_feet.append(Vector3(local.x, _braced[i].y if _trod[i].y < 0.004 else _trod[i].y, local.z))
			_goes_round = false
			_gait.handed(PackedVector3Array(), 1.0)
	var turned := angle_difference(rotation.y, observed.heading) if not _stage.is_empty() else 0.0
	if absf(turned) < TURNED:
		turned = 0.0
	rotation = Vector3(0, observed.heading, 0)
	_round = absf(turned) * _out if _gait == null else 0.0
	_slack = minf(_slack + elapsed, maxf(elapsed, TICK))
	var last_rush_span := (1.0 - _last_rush) * _last_span
	var shares := _shares((reached - _last_rush) / (1.0 - _last_rush), last_rush_span) if _is_winding_up() else Vector2.ZERO
	_aim(target, target if drawn == null else drawn, facing, observed.heading, shares, _last_progress > _last_rush)
	_joins.pass_time(elapsed)
	if stage != _stage:
		if not _stage.is_empty():
			_aloft = 0.0
			if _launch != null and _stage[0] == "windup":
				_aloft = _rise((reached - _last_rush) / (1.0 - _last_rush), last_rush_span)
			if _stage[0] == "move" and phase != "move":
				_walk_on(point, travelled, elapsed, since, clock)
		_join(phase, reached, point if not before.origin.is_finite() else before.origin, span, rush_at, began)
		_walked = _stage[0] == "move" if not _stage.is_empty() else false
		_stage = stage
		_ends = observed.get("phase_end_tick", 0) if observed.get("phase_end_tick", 0) > 0 else INF
		_entered = clock
		_heeded = _heeds
	_last_progress = progress
	_last_span = span
	_last_rush = rush_at
	if not swept.is_empty() and swept != _sweep:
		_own_blow = {}
	_sweep = swept
	if phase != "windup" or progress <= rush_at:
		_launch = null
		_release = []
		_launched_feet.clear()
	if phase == "move":
		_walk_on(point, travelled, elapsed, since, clock)
	var into := _joins.into(phase, seconds, clock)
	_stance = _joined(_poise(phase, progress, seconds, clock, rush_at), phase, progress, into, rush_at, seconds)
	var feet: Array[Vector3] = []
	if phase == "fallen":
		_fall(seconds, hurt.get("push", -global_basis.z))
		# Killed in mid-leap, it drops to the ground before anything else.
		_model.position.y += maxf(_aloft - 0.5 * GRAVITY * seconds * seconds, 0.0)
	else:
		_seek_phase(phase, progress, clock, _walk, rush_at)
		# The world alone says whether this windup charges: a body that stays put strikes
		# from its planted feet, as the clip has it.
		if phase == "windup" and _launch != null:
			feet = _leap((progress - rush_at) / (1.0 - rush_at), (1.0 - rush_at) * span)
	var gestures := _gestures(phase)
	_blend_over(phase, into)
	var asked := PackedVector3Array(_feet()) if _gait != null else PackedVector3Array()
	if _listen != null:
		_pose.rotate_model_space(_listen.turns(heard, observed.heading, clock, _listens(phase, progress, into)), PackedStringArray())
	if phase == "recover" and _sweep.has("stop"):
		_shake(seconds)
	var sway := _weight.sway(_joins.weight(phase, _drawn_back(phase, progress, rush_at), into),
			maxf(Joins.FURTHEST - _level(_stance.body), 0.0), _held_down(phase, clock))
	_model.position += sway.origin
	_model.basis *= sway.basis
	_stand(feet, phase, into)
	if _gait != null and phase != "fallen":
		if phase == "open":
			_trod = _over_ground(Transform3D(basis, position + _stance.body), PackedVector3Array(_feet()))
			_faced = Transform3D(basis, position + _stance.body)
		elif feet.is_empty():
			_tread(phase, _taken_over(phase, progress, seconds, rush_at), _blow_release(phase, progress, rush_at),
					into, clock, asked, gestures, elapsed if turned != 0.0 else 0.0)
		else:
			_trod = _over_ground(transform, PackedVector3Array(_feet()))
			_faced = Transform3D(basis, position + _stance.body)
	if phase != "fallen":
		if _row.get("rounds", false):
			_step_round(turned, elapsed, _blow_release(phase, progress, rush_at))
		_step_up(into, clock)
	var given := struck.course(_row.struck, global_basis.inverse()) if struck != null else {}
	if not given.is_empty():
		var away := _weight.give_way(given, basis.inverse() * _stance.body, _held_down(phase, clock))
		_model.position += away.origin
		_model.basis *= away.basis
		_shown.lean = given.swung
	for attach in skeleton.find_children("*", "BoneAttachment3D", false, false):
		(attach as BoneAttachment3D).on_skeleton_update()


## Fraction of the current windup where the rush begins, from the world's observed `tell.rush_ticks`
## when charging or the default display convention RUSH when standing.
func _rush_at(span: float) -> float:
	if _rush_ticks > 0 and span > 0.0:
		return clampf(1.0 - _rush_ticks * TICK / span, 0.0, 1.0 - TICK / span)
	return RUSH


static func _draw_end(rush_at: float) -> float:
	return rush_at * 0.75


static func _push_of(rush_seconds: float) -> float:
	return minf(PUSH_TICKS * TICK / maxf(rush_seconds, TICK), 0.5)


## How far into delivering a blow a body is: ramps to 1 through the rush of a windup and stays 1 in strike,
## releasing gait lean and leg-reach carry so the striking part lands where the world aims it.
static func _blow_release(phase: String, progress: float, rush_at: float) -> float:
	if phase == "strike":
		return 1.0
	return smoothstep(rush_at, 1.0, progress) if phase == "windup" else 0.0


## The clip of any phase but a fall, whose clip is not all there is to it (_fall).
func _seek_phase(phase: String, progress: float, clock: float, walk: float, rush_at: float) -> void:
	var attack: String = _attack()
	var contact: float = _markers.contact
	var release: float = _markers.get("emit_stop", contact)
	var span := _last_span
	match phase:
		"windup":
			var draw_end := _draw_end(rush_at)
			# One that creeps never stands still at its hold: it goes on drawing until the rush.
			var drawn := lerpf(smoothstep(0.0, draw_end, progress), minf(progress / maxf(rush_at, 0.001), 1.0), _row.get("creeps", 0.0))
			if _walked and not _sweep.is_empty():
				# What it drags behind it as it walks is on its way there already.
				drawn = lerpf(_row.dragged[_side()], 1.0, drawn)
			var at: float = _markers.telegraph_hold * drawn
			if _sweep.is_empty():
				_seek(attack, lerpf(at, contact, smoothstep(rush_at, 1.0, progress)))
			else:
				_seek(attack, _swing.windup(progress, span, drawn, rush_at, _sweep))
		"strike":
			_seek(attack, lerpf(contact, release, progress) if _sweep.is_empty() else _swing.strike(progress * span, _sweep))
		"recover":
			if _sweep.is_empty():
				_seek(attack, lerpf(release, _window(attack).y, progress))
			elif not _sweep.has("stop"):
				_seek(attack, _swing.recover(progress, span, _sweep))
			else:
				var drawn_back := _swing.stopped(progress, span, _sweep)
				if drawn_back.back > 0.0:
					var home: String = _row.pulled[_side()]
					_seek(home, _window(home).y * drawn_back.back)
				else:
					_seek(attack, drawn_back.at)
		"move":
			_seek_move(walk, clock)
		"notice":
			_seek(_row.notice, progress * span)
		"open":
			_seek(_row.open, progress * span)
		"still":
			_seek(_row.still, 0.0)
		_:
			_seek(_row.idle, clock * float(_row.idle_speed) + _desync)


## How much of the run clip a body with a `run` row shows at its current travel speed (0..1).
func _run_share(clock: float) -> float:
	if not _row.has("run"):
		return 0.0
	var band: Vector2 = _row.run.at
	return smoothstep(band.x, band.y, _joins.run_speed * _joins.pace_share(clock))


func _move_stride(clock: float) -> float:
	var share := _run_share(clock)
	return lerpf(float(_row.move_stride_m), float(_row.run.stride_m), share) if share > 0.0 else float(_row.move_stride_m)


## Plays the walk clip, or blends phase-locked into the row's `run` clip as travel speed rises.
func _seek_move(walk: float, clock: float) -> void:
	var share := _run_share(clock)
	if share <= 0.001:
		_seek(_row.move, walk)
		return
	var run: Dictionary = _row.run
	var run_at := walk * (_window(run.clip).y / float(run.stride_cycles)) / _cycle()
	if share >= 0.999:
		_seek(run.clip, run_at)
		return
	_seek(_row.move, walk)
	var walked: Dictionary = _pose.capture_displayed_pose()
	_seek(run.clip, run_at)
	_pose.blend_from(walked, share, "", 0.0, 0.0, false, 0.0)
	_weight.keep_up()


## Which of its two clips a swing takes: 0 from the body's right, 1 from its left.
func _side() -> int:
	return int(_sweep.get("side", 1) < 0)


func _attack() -> String:
	return _row.attack if _side() == 0 else _row.attack_left


## How much of its listening shows: none in a blow of its own. It takes it up again from what was left.
func _listens(phase: String, progress: float, into: float) -> float:
	match phase:
		"windup":
			_heeds = _heeded * (1.0 - smoothstep(0.0, 0.4, progress))
		"strike", "recover":
			_heeds = 0.0
		_:
			_heeds = lerpf(_heeded, 1.0, smoothstep(0.0, Listen.LEAVES, into))
	return _heeds


## What it held has stopped and the body goes on for a moment, against its shoulder.
func _shake(seconds: float) -> void:
	var felt := Sweep.shock(seconds) * (1.0 if _side() == 0 else -1.0)
	var turns := {}
	for bone: String in _row.jolts:
		turns[bone] = Quaternion(Vector3.UP, felt * float(_row.jolts[bone]))
	_pose.rotate_model_space(turns, PackedStringArray())


## How far a windup has the body drawn to its hold, 0 for any other phase.
static func _drawn_back(phase: String, progress: float, rush_at: float) -> float:
	return progress / maxf(_draw_end(rush_at), 0.001) if phase == "windup" else 0.0


## Begins `phase`, which the world began at the clock `at`: what the last one, `reached` of the way
## through, had the body do runs on into it.
func _join(phase: String, reached: float, from: Vector3, span: float, rush_at: float, at: float) -> void:
	var was: String = _stage[0] if not _stage.is_empty() else ""
	var left := Vector2.ZERO
	var over := {}
	if was != "" and not (was == "still" and phase == "open"):
		var seconds := reached * _last_span
		var into := _joins.into(was, seconds, at)
		left = _joins.weight(was, _drawn_back(was, reached, _last_rush), into)
		_from = _joined(_poise(was, reached, seconds, at, _last_rush), was, reached, into, _last_rush, seconds)
		# A blow is shown as the world has it, so neither its strike nor its recovery is joined to what
		# came before. The one exception is meant: a body struck in its recovery goes back into what is
		# left of it, from a flinch and not from its blow, and would snap to the blow's end. No blow can
		# land in a recovery, so joining the pose there moves none.
		var joined := was == "hurt" if phase == "recover" else phase != "strike"
		if was != "fallen" and joined and (phase != was or phase == "hurt"):
			over = _run_out(was, reached, seconds, into, at, phase == "fallen")
			over.length = Joins.passing(phase, span * _draw_end(rush_at))
		if _gait != null and was != "fallen" and phase != "open":
			_aside_now = _turned_aside(was, into)
			_change_feet(was, phase, reached, _taken_over(was, reached, seconds, _last_rush),
					_blow_release(was, reached, _last_rush), over, at, from, span, rush_at)
	_over = over
	if phase == "fallen":
		_turning.reset()
		_left.clear()
		_unfolding = false
	else:
		# Feet that were still on their way to each other go on from where they are, whatever comes now.
		var stepping := was != "" and not _left.is_empty() and _joins.into(was, reached * _last_span, at) * _haste < STEPS_UP[1].y
		_left.clear()
		if stepping or (was == "move" and phase in ["windup", "idle", "notice"]):
			_left.assign(_soles)
			_left_at = _soled
			_haste = STEPS_UP[1].y / maxf(span * _draw_end(rush_at), TICK) if phase == "windup" else 1.0
	_ran = _swift.duplicate()
	_joins.begin(phase, was, left, at, from)
	if phase == "move":
		if _joins.from_a_stand():
			_walk = _first_steps[kind]
		_walk_from = _walk
		_rounded = 0.0
		_drawn_from = from + _from.body
		_drawn = _drawn_from


## The pose a phase had come to, and how fast each part was moving in it.
func _run_out(was: String, reached: float, seconds: float, into: float, clock: float, to_fallen: bool) -> Dictionary:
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
	# When a two-legged body dies while turning or stepping, bake its displayed foot IK into the handover pose.
	if to_fallen and _gait == null:
		var applied := false
		if _row.get("rounds", false) and _turning.is_askew():
			_apply_round()
			applied = true
		if not _steps.is_empty() and not _left.is_empty() and into * _haste < STEPS_UP[1].y:
			_apply_step_up(was, into, clock)
			applied = true
		if applied:
			var bent: Dictionary = _pose.capture_displayed_pose()
			if _weight._carrier >= 0:
				pose.pos[_weight._carrier] = bent.pos[_weight._carrier]
			for bone: int in _weight.limbs:
				pose.rot[bone] = bent.rot[bone]
				pose.spin[bone] = Vector3.ZERO
	# Written to by every frame that runs out of this pose. A leg may turn over: its foot is put where it
	# stands after that, whichever way round the leg came.
	pose.toward = {}
	for i in skeleton.get_bone_count():
		if not i in _weight.limbs:
			pose.toward[i] = null
	return {"pose": pose, "drift": drift, "swell": swell, "sunk": _weight.rest_sunk()}


## The pose a phase had `ago` seconds before it came to `reached`.
func _pose_of(was: String, reached: float, seconds: float, into: float, clock: float, ago: float) -> Dictionary:
	var progress := maxf(reached - ago / _last_span, 0.0) if _last_span > 0.0 else 0.0
	var pace := _joins.velocity.length() / _move_stride(clock - ago)
	if _row.max_cadence_hz > 0.0:
		pace = minf(pace, _row.max_cadence_hz)
	pace *= _cycle()
	if not meta.is_grounded(_row.move):
		pace = maxf(pace, _row.idle_speed)
	_seek_phase(was, progress, clock - ago, _walk - ago * pace, _last_rush)
	_gestured = _gestures(was)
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
	var clip_sunk := 0.0 if phase == "fallen" else _weight.rest_sunk()
	_pose.blend_from(from, share, "", 0.0, 0.0, false, ran)
	_weight.keep_up(lerpf(float(_over.sunk), clip_sunk, share))


## How far into free flight an overturned body is: 0 while its feet still stand on the ground
## before TOSS, reaching 1 right as it leaves the ground so ground IK never runs on a rolling body.
static func _overturn_airborne(seconds: float) -> float:
	return smoothstep(Overturn.TOSS, Overturn.TOSS + 0.05, seconds)


## The stance with what the body is behind as it sets off, or runs on as it stops.
func _joined(stance: Dictionary, phase: String, progress: float, into: float, rush_at: float, seconds := 0.0) -> Dictionary:
	var by := _behind(stance.body)
	var glide := _joins.glide(_drawn_back(phase, progress, rush_at), into)
	var airborne := _overturn_airborne(seconds) if phase == "fallen" and _overturn != null else 0.0
	return {"body": stance.body + by + glide,
		"feet": [stance.feet[0] + by + glide * airborne, stance.feet[1] + by + glide * airborne], "lifts": stance.lifts}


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
	_rounded += _round
	var now: Vector3 = point + _from.body + _behind(_from.body)
	if not _drawn.is_finite():
		_drawn = now
	if _joins.is_setting_off(clock):
		# The whole start's ground against the whole start's time, however many frames show it.
		_walk = maxf(_walk, _walk_from + _paced(_level(now - _drawn_from) + _rounded, _joins.into("move", 0.0, clock)))
		_drawn = now
		return
	_stride((_level(now - _drawn) if travelled > 0.0 else 0.0) + _round, elapsed, since, clock)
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
func _stride(travelled: float, elapsed: float, since: float, clock := 0.0) -> void:
	var grounded: bool = meta.is_grounded(_row.move)
	if not grounded:
		_walk += elapsed * float(_row.idle_speed)
	if travelled <= 0.0:
		return
	var advance := travelled / (_move_stride(clock) / _cycle())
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
	var push := _push_of(seconds)
	var start := _launched_feet if not _launched_feet.is_empty() else _braced
	if rush <= push:
		var behind := transform.affine_inverse() * (_launch as Transform3D)
		var hips := _in_node(_legs.hips())
		var lengths: PackedFloat32Array = _legs.lengths()
		for i in start.size():
			var foot := start[i]
			var held := behind * foot
			# The ground under the body is the ground the feet push on; one stretched to full
			# extension by a turn into the rush leaves the ground instead of dragging.
			var at := Vector3(held.x, foot.y, held.z)
			var reach := lengths[i] * HELD.y
			var off := at - hips[i]
			if off.length() > reach:
				at = hips[i] + off.normalized() * reach
				at.y = maxf(at.y, foot.y + 0.03)
			feet.append(at)
		_release = feet
		_shown.leap = "push"
	else:
		var flight := (rush - push) / (1.0 - push)
		var rise := _rise(rush, seconds)
		_model.position.y = rise
		var from := _release if not _release.is_empty() else start
		for i in from.size():
			var foot := from[i].lerp(_struck[i], smoothstep(0.0, 1.0, flight))
			feet.append(foot + Vector3.UP * (rise + TUCK * sin(PI * sqrt(flight))))
		_shown.leap = "flight"
		_shown.rise = rise
	return feet


## How high the leap has the body, `rush` of the way through a rush of `seconds`.
static func _rise(rush: float, seconds: float) -> float:
	var push := _push_of(seconds)
	var flight := clampf((rush - push) / (1.0 - push), 0.0, 1.0)
	var airborne := (1.0 - push) * seconds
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
	if not _sweep.is_empty():
		# A swing goes round in front of it whoever stands there: it follows nobody.
		_ahead = Vector3(sin(heading), 0.0, cos(heading)) * _longest
		_carried = shares * _longest
		return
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
## through a rush of `seconds`. A leaping body takes its feet along, and a flying one has none to wait for.
func _shares(rush: float, seconds: float) -> Vector2:
	if _launch != null:
		return Vector2.ONE * smoothstep(_push_of(seconds), 1.0, rush)
	var body := smoothstep(0.0, 1.0, rush)
	return Vector2(body, body if _legs == null and _steps.is_empty() else smoothstep(0.0, 1.0, 2.0 * rush - 1.0))


## The stance a phase calls for, given the one it began with.
func _poise(phase: String, progress: float, seconds: float, clock: float, rush_at: float) -> Dictionary:
	match phase:
		"windup":
			if progress <= rush_at:
				return _pace(Vector3.ZERO, progress / maxf(_draw_end(rush_at), 0.001))
			var rush := (progress - rush_at) / (1.0 - rush_at)
			var rush_seconds := (1.0 - rush_at) * _last_span
			if _launch != null:
				return _square(_ahead * _shares(rush, rush_seconds).x)
			return _lunge(rush, rush_seconds)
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
				var airborne := _overturn_airborne(seconds)
				var down := 1.0 - clampf(seconds / Overturn.SQUASH, 0.0, 1.0)
				var body: Vector3 = _from.body.lerp(Vector3.ZERO, home)
				return {"body": body,
					"feet": [body + (_from.feet[0] - _from.body) * (1.0 - airborne),
						body + (_from.feet[1] - _from.body) * (1.0 - airborne)],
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
func _lunge(q: float, rush_seconds: float) -> Dictionary:
	if _longest <= 0.0 and (_sweep.is_empty() or _longest == 0.0):
		return _square(Vector3.ZERO)
	var first := Vector3(sin(rotation.y), 0.0, cos(rotation.y)) * 0.5 * _longest
	var lead := clampf(2.0 * q, 0.0, 1.0)
	var follow := clampf(2.0 * q - 1.0, 0.0, 1.0)
	# Both are lifted clear, even to step in place: where the second lands follows the target. A swing
	# follows nobody, and for next to no step it lifts none.
	var lift := STEP_LIFT if _sweep.is_empty() else minf(STEP_LIFT, 3.0 * absf(_longest))
	var share := _shares(q, rush_seconds)
	return {
		"body": _ahead * share.x,
		"feet": [first * smoothstep(0.0, 1.0, lead), _ahead * share.y],
		"lifts": [lift * sin(PI * lead), lift * sin(PI * follow)],
	}


## Puts the body and its feet where the stance has them. `feet` are the feet a leap asks
## for; otherwise they are the clip's own.
func _stand(feet: Array[Vector3], phase: String, into: float) -> void:
	var into_basis := basis.inverse()
	var body: Vector3 = into_basis * _stance.body
	_shown.lunge = body.length()
	var split: bool = _stance.feet[0] != _stance.body or _stance.feet[1] != _stance.body or _stance.lifts != [0.0, 0.0]
	if (not split and feet.is_empty()) or (_legs == null and _steps.is_empty()):
		_model.position += body
		return
	if _legs == null:
		_model.position += body
		var by: Array[Vector3] = []
		for step: int in _steps:
			by.append(into_basis * _stance.feet[step] - body + Vector3.UP * float(_stance.lifts[step]))
		_weight.step(by)
		return
	var foot_share := 1.0
	if feet.is_empty() and _over.get("feet_placed", false):
		# _over.pose already carries the outgoing world feet (including _from.feet), so only apply the
		# stance foot offset in proportion to the new clip's share to avoid double-adding it on handover.
		foot_share = Joins.taken(phase, _over.length, maxf(into, 0.0))
	if feet.is_empty():
		feet = _feet()
	_model.position += body
	var to_skeleton := RigPose.transform_under(skeleton, self).affine_inverse()
	var targets: Array[Vector3] = []
	for i in feet.size():
		# Legs are listed front to back, left then right; every second foot takes turns, as in v1's walk.
		var tripod := (i / (feet.size() / 2) + i % (feet.size() / 2)) % 2
		var stand: Vector3 = body + (into_basis * _stance.feet[tripod] - body) * foot_share
		targets.append(to_skeleton * (feet[i] + stand + Vector3.UP * float(_stance.lifts[tripod]) * foot_share))
	var was_any: bool = _legs.any_way
	if not _stage.is_empty() and _stage[0] == "fallen":
		_legs.any_way = false
	_legs.place(targets)
	_legs.any_way = was_any


static var _gait_rest := {}


## Has a body with a `gait` stand on its own feet from now on. Not before it is in the tree, as no clip poses
## it until then.
func _find_its_feet() -> void:
	_legs.any_way = true
	var key := [_row.glb, _row.idle, _row.move, _row.get("size", 1.0), _row.planted]
	var c: Dictionary = _gait_rest.get(key, {})
	if c.is_empty():
		_seek(_row.idle, 0.0)
		var homes := PackedVector3Array(_feet())
		var hips := _in_node(_legs.hips())
		var knees := _in_node(_legs.knees())
		var measures := [_legs.lengths(), _legs.half_widths()]
		var pivot := _bone_place(bone_index[_row.weight.carrier]).origin
		for i in 8:
			_seek(_row.move, _window(_row.move).y * i / 8.0)
			# It steps so that its legs do as high up as it goes.
			var high := _in_node(_legs.hips())
			for leg in high.size():
				hips[leg].y = maxf(hips[leg].y, high[leg].y)
		c = {"homes": homes, "hips": hips, "knees": knees, "lengths": measures[0], "widths": measures[1], "pivot": pivot}
		_gait_rest[key] = c
	_homes = c.homes
	_hips = c.hips
	_pivot = c.pivot
	_gait = ManyLegs.new(_hips, c.knees, _homes, c.lengths, c.widths, _id)


## How far the feet that stand on the ground, `at` these places of the world, are turned about the body from
## where they stand at rest [rad].
func _feet_aside(at: PackedVector3Array) -> float:
	var from := Vector2.ZERO
	for i in at.size():
		var rest := _homes[i] - _pivot
		var now := basis.inverse() * (at[i] - position) - _pivot
		if at[i].y < Legs.SOLE_DEPTH:
			from += Vector2(rest.z * now.z + rest.x * now.x, rest.z * now.x - rest.x * now.z)
	return from.angle() if from.length() > 0.0 else 0.0


func _in_node(points: PackedVector3Array) -> PackedVector3Array:
	return RigPose.transform_under(skeleton, self) * points


## Ways of this node's frame, in the world.
func _turned(ways: PackedVector3Array) -> PackedVector3Array:
	return Transform3D(basis, Vector3.ZERO) * ways


## Points of a body at rest as it stands turned aside now.
func _as_it_goes(points: PackedVector3Array) -> PackedVector3Array:
	return Transform3D(Basis(Vector3.UP, _aside_now), _pivot) * Transform3D(Basis.IDENTITY, -_pivot) * points


func _slowly(phase: String) -> float:
	return _turns_in if phase in ["idle", "move"] else 1.0


## What the clip of a stand does with its feet just now, off where they stand in it.
func _gestures(phase: String) -> PackedVector3Array:
	var out := PackedVector3Array()
	if _gait != null and phase == "idle":
		var now := _feet()
		for i in _homes.size():
			out.append(now[i] - _homes[i])
	return out


## How far a clip has taken the feet over, 0 where it never does.
static func _taken_over(phase: String, progress: float, seconds: float, rush_at: float) -> float:
	if phase == "windup":
		return progress / maxf(_draw_end(rush_at), 0.001)
	return seconds / float(TAKES[phase]) if TAKES.has(phase) else 0.0


## Points of this node standing at `here`, in the world, their height over the ground kept.
static func _over_ground(here: Transform3D, points: PackedVector3Array) -> PackedVector3Array:
	return Transform3D(here.basis, Vector3(here.origin.x, 0.0, here.origin.z)) * points


## Where the feet of a clip stand in the world, `feet` in a body that faces so `at` a place, in a stance: a body
## that runs on goes over them.
func _clip_stands(feet: Array, faces: Basis, at: Vector3, stance: Dictionary) -> PackedVector3Array:
	var out := PackedVector3Array()
	for i in feet.size():
		var foot: Vector3 = faces * (feet[i] as Vector3) + at + (stance.feet[_gait.group(i)] as Vector3)
		foot.y = (feet[i] as Vector3).y + float(stance.lifts[_gait.group(i)])
		out.append(foot)
	return out


## Whether any foot in `at` (world-over-ground) is still folded tighter than the gait's legal envelope
## at `here` (e.g. a disguised body cut short during its opening).
func _are_folded(at: PackedVector3Array, here: Transform3D) -> bool:
	var local := Transform3D(here.basis, Vector3(here.origin.x, 0.0, here.origin.z)).affine_inverse() * at
	var hips := _in_node(_legs.hips())
	var lengths: PackedFloat32Array = _legs.lengths()
	var folds: PackedFloat32Array = _legs.folds()
	for i in local.size():
		var out := local[i] - hips[i]
		if _level(out) < Legs.CLEAR * FOLDED or out.length() < folds[i] + lengths[i] * UNFOLDED or local[i].y > hips[i].y:
			return true
	return false


## How far the ground has the feet while a blow or its own weight moves the body: folded limbs go along with it, and
## the ground takes them over bit by bit once they are out.
func _held_down(phase: String, clock: float) -> float:
	return 0.0 if _unfolding or phase == "open" else smoothstep(0.0, LANDS, clock - _landed)


## Hands over feet from gait to clip via ManyLegs.handed, keeping limbs already raised clear of the ground
## on the clip's own path instead of pulling them through a ground-stepping arc.
func _handed_feet(goal_asked: PackedVector3Array, asked: PackedVector3Array, faces: Basis, at: Vector3,
		stance: Dictionary, through: float) -> PackedVector3Array:
	var handed := _gait.handed(_clip_stands(goal_asked, faces, at, stance), through)
	if handed.is_empty():
		return PackedVector3Array()
	var clip_now := _clip_stands(asked, faces, at, stance)
	for i in handed.size():
		var air := smoothstep(RAISED.x, RAISED.y, minf(_gait.left_height(i), clip_now[i].y))
		if air > 0.0:
			handed[i] = handed[i].lerp(clip_now[i], air)
	return handed


## Passes the feet on from `was`, whose clip had taken them over by `through`, to `phase`, as they were drawn
## when it ended at the clock `at` with the world having the body at `from`. The legs of the pose taken `over`
## are bent for them. The new one lasts for `span`.
func _change_feet(was: String, phase: String, reached: float, through: float, was_release: float, over: Dictionary,
		at: float, from: Vector3, span: float, rush_at: float) -> void:
	var here := Transform3D(basis, from + _from.body)
	var was_here := Transform3D(_faced.basis, from + _from.body)
	var gait_owned := (was in OWN_FEET or _goes_round or _gait.is_handing()) and not _unfolding and was != "still" and was != "open"
	if was == "still" or was == "open" or _unfolding:
		_landed = at
		if over.is_empty():
			_seek_phase(was, reached, at, _walk, _last_rush)
		_trod = _over_ground(was_here, PackedVector3Array(_feet()))
	elif was in OWN_FEET:
		_trod = _gait.feet(at, _turned(_gestured))
	else:
		if over.is_empty():
			_seek_phase(was, reached, at, _walk, _last_rush)
		# The world may have turned it since: they stand as it faced then.
		var shows := PackedVector3Array(_feet())
		var goal := shows if through >= 1.0 or was_release >= 1.0 else _goes_to(shows)
		var handed := _going_round(at, _clip_stands(goal, _faced.basis, from, _from), through, was_release) if _goes_round \
				else _handed_feet(goal, shows, _faced.basis, from, _from, through)
		_trod = _clip_stands(shows, _faced.basis, from, _from) if handed.is_empty() else handed
	if not over.is_empty() and gait_owned:
		var rel := maxf(was_release, smoothstep(0.65, 1.0, through) if not was in OWN_FEET and not _goes_round else 0.0)
		var stretch := lerpf(Legs.STRETCH, 0.995, rel)
		if phase == "fallen":
			var was_by := (_gait.lean(at, 1.0 - was_release) if (was in OWN_FEET or _goes_round)
					else _gait.lean_out(_trod, through, 1.0 - was_release))
			var was_legs_by := _within_its_legs(Transform3D(_faced.basis, from)) * (1.0 - rel)
			_weight.carry(basis.inverse() * was_by)
			_weight.carry(was_legs_by)
		_set_feet(_trod, here, stretch)
		var bent: Dictionary = _pose.capture_displayed_pose()
		if phase == "fallen" and _weight._carrier >= 0:
			over.pose.pos[_weight._carrier] = bent.pos[_weight._carrier]
			over.sunk = _weight.rest_sunk()
		for bone: int in _legs.bones():
			over.pose.rot[bone] = bent.rot[bone]
			over.pose.spin[bone] = Vector3.ZERO
		over.feet_placed = true
	if phase == "fallen" or phase == was:
		if phase == "fallen":
			_goes_round = false
			_unfolding = false
		return
	if not over.is_empty() and (was == "still" or ((was == "open" or _unfolding) and _are_folded(_trod, here))):
		_unfolding = true
		_goes_round = false
		_gait.handed(PackedVector3Array(), 1.0)
		return
	_unfolding = false
	_aside_from = _aside_now
	if phase in OWN_FEET:
		if not was in OWN_FEET:
			_aside_from = _feet_aside(_trod)
			_gait.take(_trod, at)
		elif was == "idle":
			_gait.fold(_turned(_gestured), at)
	elif phase in ["windup", "notice"] or was in OWN_FEET or _goes_round or _gait.is_handing():
		if was in OWN_FEET:
			_gait.lean(at)
		var hand_span := span * _draw_end(rush_at) if phase == "windup" else float(TAKES.get(phase, 0.0))
		_gait.hand_over(_trod, at if was in OWN_FEET or _goes_round else -1.0, hand_span)
		# They go to where the clip stands by then, whatever its own feet do on the way.
		_lands.clear()
		if phase == "notice":
			_seek(_row.notice, TAKES.notice)
		else:
			_seek_phase(phase, _draw_end(rush_at) if phase == "windup" else minf(float(TAKES[phase]) / maxf(span, TICK), 1.0), at, 0.0, rush_at)
		_lands = PackedVector3Array(_feet())
	_goes_round = false
	var out := 0.0
	for foot in _homes:
		out = maxf(out, Vector2(foot.x - _pivot.x, foot.z - _pivot.z).length())
	_turns_in = maxf(absf(_aside_from) * out / float(STEPS_ROUND.get(phase, INF)) / Joins.INTO_STAND, 1.0)


## Puts each foot where it is told in the world, the body standing at `here`.
func _set_feet(at: PackedVector3Array, here: Transform3D, stretch := Legs.STRETCH) -> void:
	var into := (Transform3D(here.basis, Vector3(here.origin.x, 0.0, here.origin.z)) * RigPose.transform_under(skeleton, self)).affine_inverse()
	var targets: Array[Vector3] = []
	for foot in at:
		targets.append(into * foot)
	_legs.place(targets, stretch)


## How far aside of where it faces the body has its feet, `into` seconds after `phase` began [rad].
func _turned_aside(phase: String, into: float) -> float:
	if not phase in OWN_FEET:
		return 0.0
	# A blow taken leaves it no time to turn.
	var share := 0.0 if phase == "hurt" else 1.0 if _over.is_empty() else Joins.taken(phase, _over.length, maxf(into, 0.0) / _slowly(phase))
	return lerpf(_aside_from, 0.0, share)


## Where the feet go that a clip takes over, `asked` being where it has them now: straight to where they stand once
## it has them all. But one that it raises, of a leg that cannot pass near its hip, goes the way round the clip takes.
func _goes_to(asked: PackedVector3Array) -> PackedVector3Array:
	if _lands.is_empty():
		return asked
	var out := _lands.duplicate()
	var hips := _in_node(_legs.hips())
	var lengths: PackedFloat32Array = _legs.lengths()
	var folds: PackedFloat32Array = _legs.folds()
	for i in out.size():
		if folds[i] > ManyLegs.FOLDS_BACK * lengths[i]:
			out[i] = out[i].lerp(asked[i], smoothstep(BEARS.x, BEARS.y, maxf(_lands[i].y, asked[i].y) / maxf(hips[i].y, 0.001)))
	return out


## Has a body with a `gait` go on its own feet, `asked` being where the clip shown has them. The world has turned it
## in the last `turning` seconds, 0 where it has not.
func _tread(phase: String, through: float, blow_release: float, into: float, clock: float, asked: PackedVector3Array,
		gestures: PackedVector3Array, turning: float) -> void:
	var stands := Transform3D(basis, position + _stance.body)
	if _unfolding:
		_trod = _over_ground(stands, asked)
		_faced = stands
		if not _over.is_empty() and Joins.taken(phase, _over.length, maxf(into, 0.0)) < 1.0:
			return
		_unfolding = false
		_landed = clock
		if phase in OWN_FEET:
			_aside_from = _feet_aside(_trod)
			_gait.take(_trod, clock)
		else:
			return
	var by := Vector3.ZERO
	_aside_now = _turned_aside(phase, into)
	if phase in OWN_FEET:
		_gait.walk(clock, _over_ground(stands, _as_it_goes(_homes)), _over_ground(stands, _as_it_goes(_hips)),
				rotation.y, _joins.sets_off_at(position, clock))
		_trod = _gait.feet(clock, _turned(gestures))
		by = _gait.lean(clock)
	else:
		var goal := asked if through >= 1.0 or blow_release >= 1.0 else _goes_to(asked)
		# Its clip may have the body lean far off where it stands at rest, and its hips with it.
		var hips := _in_node(_legs.hips())
		if turning > 0.0 and not _goes_round:
			# From where the last frame had them, however many ticks ago that was.
			_goes_round = true
			_gait.take(_trod, clock - turning)
			_gait.walk(clock - turning, _over_ground(_faced, goal), _over_ground(_faced, hips), _faced.basis.get_euler().y)
		if _goes_round:
			_gait.walk(clock, _clip_stands(goal, basis, position, _stance), _over_ground(transform, hips), rotation.y)
			_trod = _going_round(clock, _clip_stands(goal, basis, position, _stance), through, blow_release)
			by = _gait.lean(clock, 1.0 - blow_release)
		else:
			_trod = _handed_feet(goal, asked, basis, position, _stance, through)
			if _trod.is_empty():
				# It has them there by now (_stand).
				_trod = _clip_stands(asked, basis, position, _stance)
				_faced = stands
				return
			by = _gait.lean_out(_trod, through, 1.0 - blow_release)
	_faced = stands
	var legs_by := _within_its_legs()
	var release := maxf(blow_release, smoothstep(0.65, 1.0, through) if not phase in OWN_FEET and not _goes_round else 0.0)
	legs_by *= 1.0 - release
	var stretch := lerpf(Legs.STRETCH, 0.995, release)
	_weight.carry(basis.inverse() * by)
	_weight.carry(legs_by)
	_set_feet(_trod, transform, stretch)


## Where the feet are that step round with a body while a clip that has them `through` by so much has them at `goal`:
## one that this lifts is where it has it.
func _going_round(clock: float, goal: PackedVector3Array, through: float, blow_release: float) -> PackedVector3Array:
	var out := _gait.feet(clock)
	var lift := maxf(smoothstep(0.0, 0.5, through), blow_release)
	for i in out.size():
		var up := goal[i].y * lift
		var top := lerpf(maxf(out[i].y, up), goal[i].y, blow_release)
		out[i] = Vector3(out[i].x, maxf(out[i].y, up), out[i].z).lerp(Vector3(goal[i].x, top, goal[i].z), smoothstep(RAISED.x, RAISED.y, up))
	return out


## How far the body has to give for each leg to reach where its foot is, stretched or folded [this node's
## frame]: the feet do not give, whatever its weight does.
func _within_its_legs(here := Transform3D(basis, position)) -> Vector3:
	var feet := Transform3D(here.basis, Vector3(here.origin.x, 0.0, here.origin.z)).affine_inverse() * _trod
	var hips := _in_node(_legs.hips())
	var lengths: PackedFloat32Array = _legs.lengths()
	var folds: PackedFloat32Array = _legs.folds()
	var by := Vector3.ZERO
	var reach := PackedFloat32Array()
	var bears := PackedFloat32Array()
	for i in feet.size():
		bears.append(1.0 - smoothstep(BEARS.x, BEARS.y, feet[i].y / maxf(hips[i].y, 0.001)) if folds[i] > ManyLegs.FOLDS_BACK * lengths[i] else 1.0)
		var asked := feet[i].distance_to(hips[i]) / lengths[i]
		var room := HELD.y - HELD.x
		reach.append(lengths[i] * (HELD.x if asked < HELD.x else HELD.x + room * (1.0 - exp(-(asked - HELD.x) / room))))
	for attempt in 24:
		var most := 0.0
		for i in feet.size():
			var out := feet[i] - hips[i] - by
			var over := out.length() - reach[i]
			var level := Vector3(out.x, 0.0, out.z)
			var under: float = Legs.CLEAR * FOLDED - level.length()
			if over > 0.0:
				by += out.normalized() * over
			if under > 0.0:
				by -= level.normalized() * under
			most = maxf(most, maxf(over, under))
		# One over feet that stand close under its hips rises off them.
		for i in feet.size():
			var out := feet[i] - hips[i] - by
			var least: float = (folds[i] + lengths[i] * UNFOLDED) * bears[i]
			var under := sqrt(maxf(least * least - out.x * out.x - out.z * out.z, 0.0)) + out.y
			if under > 0.0 and out.y < 0.0:
				by.y += under
				most = maxf(most, under)
		if most < 0.001:
			break
	return by


## Has the feet of a body on two legs stay behind as it turns, each foot for itself.
func _step_round(turned: float, elapsed: float, release: float) -> void:
	_turning.turn(turned, elapsed, _weight.heights(), release)
	if not _turning.is_askew():
		return
	_apply_round()


func _apply_round() -> void:
	var feet: Array[Transform3D] = []
	for foot: Transform3D in _soles_now():
		feet.append(_askew(foot, feet.size()))
	_weight.step_to(feet)


## Where `foot`, one of two, stands with the turn it is behind or ahead by [this node's frame].
func _askew(foot: Transform3D, i: int) -> Transform3D:
	return Transform3D(Basis(Vector3.UP, _turning.skew[i]), Vector3.UP * _turning.lifts[i]) * foot


## Has the feet of a body that steps stay where a walk had them and come one after the other to where
## the motion now under way wants them, the one that was on its way first.
func _step_up(into: float, clock: float) -> void:
	if _steps.is_empty():
		return
	var here := Transform3D(basis, position)
	var now: Array[Transform3D] = []
	now.assign(_soles_now().map(func(foot: Transform3D) -> Transform3D: return here * foot))
	if not _left.is_empty() and into * _haste < STEPS_UP[1].y:
		_apply_step_up(_stage[0], into, clock, now)
	# The world moves a body once a tick, so how fast it goes shows over a tick and no less.
	var since := clock - _soled
	if _soles.size() == now.size() and since < TICK - 0.0001:
		return
	if _soles.size() == now.size():
		_swift.clear()
		for i in now.size():
			_swift.append((now[i].origin - _soles[i].origin) / since)
	_soles = now
	_soled = clock


func _apply_step_up(phase: String, into: float, clock: float, now_in: Array[Transform3D] = []) -> void:
	var here := Transform3D(basis, position)
	var now: Array[Transform3D] = now_in
	if now.is_empty():
		now.assign(_soles_now().map(func(foot: Transform3D) -> Transform3D: return here * foot))
	if phase == "windup":
		# The clip steps on its own from a stand: with those steps on top of these both feet would be up.
		now.assign(_drawn_to(_attack()).map(func(foot: Transform3D) -> Transform3D: return here * _model.transform * foot))
		if _turning.is_askew():
			for i in now.size():
				now[i] = here * _askew(here.affine_inverse() * now[i], i)
	_weight.step_to(_stepped(now, into * _haste, clock - into - _left_at))


## The feet of `weight` as they are posed, in the frame of this node.
func _soles_now() -> Array:
	return _row.weight.legs.map(func(leg: Array) -> Transform3D: return _bone_place(bone_index[leg[-1]]))


## The same in the frame of the model as the wind-up of a clip has them once it is drawn.
func _drawn_to(clip: String) -> Array:
	if not _drawn_feet.has(clip):
		var kept: Dictionary = _pose.snapshot()
		var shown := _shown
		_seek(clip, _markers.telegraph_hold)
		_drawn_feet[clip] = _soles_now().map(func(foot: Transform3D) -> Transform3D: return _model.transform.affine_inverse() * foot)
		_pose.restore(kept)
		_shown = shown
	return _drawn_feet[clip]


## Moves each foot of `now` from where the motion has it to where it has stepped, and tells of it in the
## frame of this node. The step began `since` after the feet were last seen in the walk.
func _stepped(now: Array[Transform3D], into: float, since: float) -> Array[Transform3D]:
	var out: Array[Transform3D] = []
	var first := 1 if _ran.size() == now.size() and _ran[1].length() > _ran[0].length() else 0
	for i in now.size():
		var goes := i == first
		var turn := STEPS_UP[0 if goes else 1]
		var way := clampf((into - turn.x) / (turn.y - turn.x), 0.0, 1.0)
		var from := _left[i]
		# It goes on as it went for a moment, without coasting downward below ground height.
		if goes:
			from.origin += (_ran[i] if _ran.size() == now.size() else Vector3.ZERO) * (since + RigPose.coast(into, turn.y) / _haste)
			from.origin.y = maxf(from.origin.y, minf(_left[i].origin.y, now[i].origin.y))
		var lift := minf(STEP_LIFT, 0.4 * _level(now[i].origin - from.origin)) * sin(PI * way)
		# As he sets off again the walk has the first foot up by now, so the second is dragged along.
		if not goes and _stage[0] == "move":
			lift = 0.0
		now[i] = from.interpolate_with(now[i], smoothstep(0.0, 1.0, way)).translated(Vector3.UP * lift)
		out.append(Transform3D(basis, position).affine_inverse() * now[i])
	return out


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
		if _row.has("tip"):
			bone = _gear.held().bone
			weapon = _gear.tip(_row.tip)
		var pose := func(at: float) -> void: _seek(_row.attack, at)
		if not _sweep.is_empty():
			# A swing strikes all along its way: as it passes ahead of it, and as fast as it goes there.
			var pace := _swing.pace(_sweep.half, _sweep)
			contact = _swing.moment(_sweep.half, _sweep)
			var ahead := contact
			pose = func(at: float) -> void: _seek(_attack(), ahead + (at - ahead) * pace)
		_own_blow = Blow.measure(pose, func() -> Vector3: return _bone_place(bone) * weapon, contact)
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
		blow, ground, _thrown, 0, null if _gear == null else _gear.held())
	_held = fall.shown(pose, stood) if seen else null
	return FallRun.new(fall)


func _stand_at(point: Vector3, heading: float) -> void:
	position = point
	rotation = Vector3(0, heading, 0)
	_model.transform = _stood
	if _gear != null:
		_gear.hold()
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
		var pose := run.pose_at(seconds)
		var share := smoothstep(0.0, PASSES, seconds)
		run.put(skeleton, pose, _held, share)
		if _gear != null and _gear.held() != null:
			_gear.hang(run.held_clear(skeleton, pose, _held, share))
		_shown = {"clip": "", "at": seconds, "fall": true}
	else:
		_stand_at(point, heading)
		_lay_on_its_back(hurt.get("push", -global_basis.z))
		_shown.erase("fall")
	_go_out(seconds)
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
	_go_out(seconds)


## The eyes of a body that no death clip shows, so long into its fall: they shut, and then they are crosses.
func _go_out(seconds: float) -> void:
	if seconds > SHUT:
		for lids: String in Rig.LIDS_SHUT:
			if bone_index.has(lids):
				skeleton.set_bone_pose_scale(bone_index[lids], Rig.LIDS_SHUT[lids])
	if seconds > KNOCKED_OUT and bone_index.has(Rig.KO_EYES_BONE):
		skeleton.set_bone_pose_scale(bone_index[Rig.KO_EYES_BONE], Vector3.ONE)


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
