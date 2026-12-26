extends Node3D
## The v1 protagonist as a figure a view can drive from observations alone.
##
## Each frame the view calls `place(position, heading)` with where the
## protagonist stands (ground height included) and which way it faces; the
## figure measures its own ground distance from successive positions, so run
## cadence follows ground speed at any heading and speed. `wear(look)`
## shows the public look (worn_look.gd), weapon in hand. `throw()` starts the
## throw; `paused` freezes everything; `time_scale` slows everything alike.
## The figure holds no game rule. Footsteps and throw markers come out as
## signals once the pose they belong to is final.
##
## Heading is radians about +Y; 0 faces +Z and a heading h faces
## (sin h, 0, cos h).
##
## Ported from v1 @ ba6af630: src/view/voxel_entities_3d.gd (step_actor_anim,
## _step_locomotion, footsteps), src/view/voxel_anim_clips.gd (transitions,
## crossfades, push-off), src/view/voxel_anim_living.gd (one-shot actions),
## src/view/voxel_anim_layers.gd (blink, turn lean, face) and the display yaw
## smoothing of src/view/zone_view_3d.gd.

## A footstep's sole touched the ground, as the gait placed it: &"foot_l" or &"foot_r".
signal footstep(foot: StringName)
## A throw marker was reached: &"telegraph_hold", &"emit_start", &"contact"
## (the release), &"emit_stop" or &"cancel_open".
signal throw_marker(marker: StringName)
## The throw finished (true) or was cut short by moving after cancel_open (false).
signal throw_ended(completed: bool)

const AttackBeat := preload("res://actor/attack_beat.gd")
const AttackPose := preload("res://actor/attack_pose.gd")
const CombatGear := preload("res://actor/combat_gear.gd")
const RestHold := preload("res://actor/rest_hold.gd")
const WornLook := preload("res://actor/worn_look.gd")
const Rig := preload("res://actor/rig.gd")
const MotionMeta := preload("res://actor/motion_meta.gd")
const Gait := preload("res://actor/gait.gd")
const Crouch := preload("res://actor/crouch.gd")
const RigPose := preload("res://actor/rig_pose.gd")
const ThrowClock := preload("res://actor/throw_clock.gd")
const BlinkClock := preload("res://actor/blink_clock.gd")
const FaceMotion := preload("res://actor/face_motion.gd")
const Blow := preload("res://actor/fall_blow.gd")
const Fall := preload("res://actor/fall_body.gd")
const FallGround := preload("res://actor/fall_ground.gd")
const FallRun := preload("res://actor/fall_run.gd")
const FallShape := preload("res://actor/fall_shape.gd")
const StruckSway := preload("res://actor/struck_sway.gd")
const LegReach := preload("res://actor/leg_reach.gd")

## The only place the figure names its files. A rebuilt GLB replaces these
## files (and the provenance manifest); clip names and timings come from the meta.
const BODY_SCENE := "res://assets/v1/actors/actor_player_wanderer_anim.glb"
const BODY_META := "res://assets/v1/actors/actor_player_wanderer_motion_meta.json"
## The clips authored in v2 for this body (tools/art/motion/v2_clips.py), added to the GLB's.
const BODY_CLIPS := "res://assets/v2/actors/actor_player_wanderer_v2_clips.json"

## v1's player_wanderer row (src/view/voxel_anim_specs.gd) for what this figure plays.
## Two-handed weapons use the same locomotion clips with RestHold posing the arms from properties.
const ROLES := {&"idle": "Idle_Ready", &"move": "Run_Forward", &"throw": "Attack_Throw"}
## The same while it keeps low. Of these clips only the names and the times are used: the pose is
## crouch.gd's.
const LOW := {&"idle": "Sneak_Idle", &"move": "Sneak_Move"}
## Picking something up off the ground (#136): the kneel, and the reach the game adds over it.
const PICK_CLIP := "Interact_Stow"
## How fast the clip plays; v1 played its pickup at this rate (voxel_ground_item.gd @ 97d5acbc).
const PICK_RATE := 2.6
## Something lying higher than this share of the shoulder's height is not knelt for.
const PICK_KNEEL_BELOW := 0.45
## The walk that brought the body here may still be ending when the world takes the thing:
## the kneel waits this long for the feet to stop, then leaves the thing to its caller [s].
const PICK_SETTLE := 0.5
## Nearer than this the body does not turn to what it takes [m].
const PICK_FACE_MIN := 0.12
## The body turns until the thing lies this far to the side of the hand that takes it, where
## that shoulder comes down over it [degrees].
const PICK_ASIDE := 18.0
## The clip lowers the body and the head itself; over it the chest turns this far to the
## reaching arm and the eyes at most this far on to the thing [degrees].
const PICK_CHEST_TURN := -8.0
const PICK_LOOK_MAX := 12.0
## From the wrist to the middle of the palm [m].
const PICK_PALM := 0.054
## How often two arms close up on what both hold, and the gap they leave be [m].
const HAFT_PASSES := 4
const HAFT_CLOSE := 0.001
## The breast, from the chest joint in the rig's own axes (+X the right arm's side, +Z ahead).
const PICK_BREAST := Vector3(-0.025, 0.035, 0.07)
## The size of the thing as it is carried to the breast, where it is put away.
const PICK_CARRY_SCALE := 0.55
## Opening a chest, as v1 did (voxel_anim_specs.gd interact_reach): the left hand goes out, since
## the right one may hold a weapon. The game adds the reach to where the lid is.
const REACH_CLIP := "Interact_Reach"
## The chest leans this much further to a low lid [degrees].
const REACH_LEAN := 22.0
## What the other hand holds is stood up meanwhile, so that it does not go through what lies
## before the body: the wrist turns up this far and the arm goes out to its side [degrees].
const REACH_STAND := 60.0
const REACH_ASIDE := 20.0
const BLOW := ["windup", "strike", "recover"]
## One hurt out of its own blow has let go of it after this part of its pain.
const LETS_GO := 0.6
const DRIVE_BONE := "chest"
const DRIVE_PITCH_DEG := 11.0
const BANK_BONES := {"chest": 0.8, "head": 0.4}
const LOOK_BONES := {"chest": 0.25, "head": 0.75}
## How much of `lean` each part takes. The cloak trails behind what the chest does.
const LEAN_BONES := {"chest": 0.7, "head": 0.3, "cape_0": 0.8, "cape_1": 0.5}

const BLEND_TO_MOVE := 0.10
const BLEND_TO_IDLE := 0.18
const BLEND_OTHER := 0.15
## Setting off low, which nobody does with a push [s].
const BLEND_CREEP := 0.2
## One that keeps low comes up into its blow and goes down again after it: over which part of each
## phase, from low to up.
const RISES := {"windup": Vector2(0.0, AttackBeat.RISES), "strike": Vector2(-1.0, 0.0), "recover": Vector2(1.0, 0.4)}
const PUSHOFF_DRIVE_SECONDS := 0.15
const MOVE_HOLD_SECONDS := 0.05
const MOVE_DIST_EPSILON := 0.0005
const DESYNC_IDLE_RATE := 0.12
const DESYNC_ENTRY_FRAC := 0.02
const VELOCITY_PROBE := 1.0 / 60.0
const MAX_PHASE_RATE := 3.0
const YAW_RESPONSE := 20.0
const BANK_GAIN := 0.0025
const BANK_MAX := 0.14
const BANK_RESPONSE := 10.0
const BANK_REST := 0.0002
const TURN_LOOK_MAX := 0.16
const TURN_LOOK_GAIN := 2.5
const GAZE_RESPONSE := 26.0
## How much of the turn still to come each part is ahead of the body, at most of so many radians.
const AHEAD := {"chest": 0.3, "head": 0.45}
const AHEAD_MOST := 1.1
## A chest that holds a thing in both hands is turned by that already: so much of its part, and the neck the rest.
const AHEAD_IN_BOTH := 0.7
const AHEAD_RESPONSE := 24.0
## How much of the blows it takes each part gives way to (struck_sway.gd). What hangs from the
## chest gives some of its lean back, so that the cloak falls behind the body instead of swinging
## at the striker and the arms keep their guard.
const STRUCK := {
	"shift": 0.13, "sink": 0.12, "holds": 0.82, "omega": 13.0, "zeta": 0.62,
	"lean": {"pelvis": 0.17, "chest": 0.46}, "twist": {"pelvis": 0.15, "chest": 0.4}, "whip": {"head": 0.47},
	"trail": {"cape_0": 0.25, "cape_1": 0.6, "arm_l_up": 0.7, "arm_r_up": 0.8},
}
## Bent low, a body has no way down left and little to the side before its legs give out: so much of
## its shift level, of its sinking and of its turning is left.
const STRUCK_LOW := {"shift": 0.4, "sink": 0.1, "turns": 0.6}
const LEGS := [["leg_l", "shin_l", "foot_l"], ["leg_r", "shin_r", "foot_r"]]
const ARMS := [["arm_l_up", "arm_l_lo", "hand_l"], ["arm_r_up", "arm_r_lo", "hand_r"]]
## How near to the ground a blow may bring a knee: its shin lies flat on it then [m].
const KNEE_CLEAR := 0.045
## The same in a blow of its own, whose turned hips lay the shin on its edge [m].
const KNEE_CLEAR_BLOW := 0.055
## The same for where a leg begins, which is thicker there [m].
const HIP_CLEAR_BLOW := 0.092
## Radians the weapon arm opens outwards, the wrist keeping the weapon's angle: it carries the
## blade clear of the whipping head and the spear's butt clear of the floor.
const STRUCK_FLARE := 0.55
## Radians the blow presses the cloak along its push as it lands, more at its hem: cloth gives
## way at once while the body waits out the hitstop, so a horn that reaches the back finds the
## cloak against it. Any further and the cloak's top sinks into the back. The press is gone after
## so long [s].
const STRUCK_PRESS := {"cape_0": 0.1, "cape_1": 0.18}
const PRESSED := 0.07
## The corners the last fold of the cloak would go into the ground with, two of its hem and one of
## its lining, in the frame of the joint it hangs from.
const HEM: Array[Vector3] = [Vector3(0.156, 0.016, -0.162), Vector3(0.156, 0.109, -0.162), Vector3(0.156, -0.016, -0.116)]
## Turning an arm up may bring another corner of it lowest.
const ARM_PASSES := 4

## What the body was doing passes into its fall over this long [s].
const FALL_PASSES := 0.25
## How far short of a weapon's end it strikes with [m].
const WEAPON_INSET := 0.12

## Drives itself from _process. Turn off to call advance() yourself.
@export var auto_advance := true
## Seeds the blink schedule and the idle desync, as v1's entity id did.
@export var actor_id := 1
## Voluntary pause: nothing moves, blinks or sounds until it is cleared.
@export var paused := false
## Time scale for slowed aim (v1 used 0.5); 1 is normal speed.
@export_range(0.0, 4.0) var time_scale := 1.0
## Facial expression (see Rig.EXPRESSIONS); v1's protagonist explores in "neutral".
@export var expression := "neutral":
	set(value):
		assert(value in Rig.EXPRESSIONS, "unknown expression '%s'" % value)
		expression = value

## How far the upper body leans with a change of speed: which way across the ground, in the
## world, and how far [rad] (pace_lean.gd).
var lean := Vector3.ZERO
## Whether it keeps low, standing or going.
var crouched := false
## Whether armour never worn before is on it with the next frame, or some frames later (rig.gd).
var waits: bool:
	get:
		return _rig.waits
	set(value):
		_rig.waits = value
## How far down it is, from upright to its low stand, with trailing settle and direction.
var _posture := Crouch.Change.new()
## How far down the pose actually shown last was (and its trailing lag), 0 upright to 1 low.
var _shown_low := 0.0
var _shown_trail := 0.0
var _blend_start_low := 0.0
var _blend_start_trail := 0.0
var _shown_hold := Crouch.Hold.new()
var _blend_start_hold := Crouch.Hold.new()
## The blows it still gives way to, or null.
var struck: StruckSway
## How far the left hand has come to a haft held in both, 0 to 1.
var _on_haft := 0.0
## The steps that what both hands hold gives way to.
var _steps := RestHold.Steps.new()
## How far the world still turns this body [rad], or null for one that is handed where it goes and
## turns there by itself.
var off: Variant = null
## What of `off` the head and the chest look ahead by.
var _ahead := 0.0
## Optional per-foot ground query: func(world_point: Vector3) -> Dictionary {y, stair, tread_z, grade}.
var foot_ground: Callable:
	set(value):
		foot_ground = value
		if _gait != null:
			_gait.foot_ground = value

## The motion meta and the clips, which every figure on this body reads and none changes.
static var _moves := {}

var _gear: CombatGear
var _look: Dictionary = WornLook.EMPTY.duplicate()
## What was worn as the blow began that goes on now (_shown_look).
var _blow_look: Dictionary = _look
var _in_combat := false
var _blow: AttackPose
## {phase, tick} of the blow shown last, and the pose it was left in; empty out of one.
var _blow_shown := {}
var _blow_left := {}
## How its weapon lay in the hand then, and how far down it the left one was.
var _lies_left := Quaternion.IDENTITY
var _apart_left := 0.0
## The pose shown without its lean and what it gives way: both come over the next pose again.
var _upright := {}
## The last move, until the body has come to rest from it.
var _last_move := ""
var _rig: Rig
var _meta: RefCounted
var _gait: Gait
var _blink: BlinkClock
var _face := FaceMotion.new()
var _desync := 0.0

var _heading := 0.0
var _shown_yaw := 0.0
## How far the body is shown from its heading, for turns that are not the world's.
var _aside := 0.0
var _intent := false
## The world's time that goes with where it stands [s], or NAN for one that is not told.
var _seconds := NAN
var _last_position := Vector3.ZERO

var _action := ""
var _phase := 0.0
var _move_phase := 0.0
var _idle_phase := 0.0
var _move_hold := 0.0
var _start_foot := 0
var _blend_from: Dictionary = {}
var _blend_elapsed := 0.0
var _blend_dur := 0.0
var _blend_ease_out := false
## The steps between two stands and the gait put the feet down where one of the two is low.
var _blend_low := false
## The hips as posed last, before the gait and the layers.
var _posed_hips: Transform3D
var _phase_clip := ""
var _phase_in := 0.0
var _phase_rate := 0.0
var _phase_loop := true
var _pushoff_elapsed := 0.0
var _pushoff_dur := 0.0
var _rig_xf := Transform3D.IDENTITY
var _bank := 0.0
var _turn_gaze := 0.0
var _layer_time := 0.0
var _blink_closure := 0.0
var _shown_blink := 0.0
var _throw_pending := false
## Smoothly eases standing on treads in after gait or step-in ends, so that they never snap.
var _stand_ground_blend := 1.0
## The ground height the camera goes by and the smoothed speed over it: that of the body, but over
## treads, whose risers it takes at a rate bounded by the speed until it has caught up behind them.
var _cam_ground_y := NAN
var _cam_late := false
var _cam_speed := 0.0
## What the hand is picking up: {clip, rate, apply, node, floor, grab, offset, ended, wait,
## started}, or reaching for: {clip, rate, apply, grip, ended, wait, started}; empty when
## nothing. Its clip is the one-shot under way only once it has started.
var _pick: Dictionary = {}
## The heading kept toward what was picked up until the next step; null for none.
var _face_hold: Variant = null
## How far the palm was from the thing when the hand closed on it [m], for checks; -1 before.
var _pick_gap := -1.0
var _oneshot: Dictionary = {}
## What the body did when it was felled, which the fall begins from.
var _held: Fall.Pose
## Its feet in a blow and until they stand again after one, or null.
var _stance: Gait.Stance
## How far the low pelvis still has to settle from a walk into a stand or a blow taken.
var _hips_carry := Vector3.ZERO
## Where the feet are as it stands ready, upright and low.
var _ready: Array[Transform3D] = []
var _ready_low: Array[Transform3D] = []
## Per attack clip and weapon, how it lands (fall_blow.gd measure).
var _own_blows := {}


## One of many has an `id` of its own, and neither breathes nor blinks in time with the others.
func _init(id := 0) -> void:
	if id > 0:
		actor_id = id
	_rig = Rig.new()
	_rig.name = "Body"
	add_child(_rig)
	if _moves.is_empty():
		_meta = MotionMeta.open(BODY_META)
		_rig.build(load(BODY_SCENE), _meta)
		var refused: String = _rig.add_clips(MotionMeta.read(BODY_CLIPS))
		assert(refused == "", "%s: %s" % [BODY_CLIPS, refused])
		_moves = {"meta": _meta, "clips": _rig.anim_player.get_animation_library("")}
	else:
		_meta = _moves.meta
		_rig.build(load(BODY_SCENE), _meta, _moves.clips)
	_gear = CombatGear.new(_rig)
	_gear.show(_look)
	var move: String = ROLES[&"move"]
	_gait = Gait.new(_rig, move, _meta.stride_cycles(move))
	_gait.foot_ground = foot_ground
	_blink = BlinkClock.new(actor_id)
	_desync = fposmod(float(actor_id) * 0.6180339887, 1.0)
	if id > 0:
		_idle_phase = _desync * _rig.action_length(clip_for(&"idle"))
	_begin_transition(clip_for(&"idle"), false)
	_evaluate_pose(clip_for(&"idle"), _idle_phase, true, 0.0)
	_apply_layers()
	_rig.sync_attachments()


func _process(delta: float) -> void:
	if auto_advance:
		advance(delta)


## Where the protagonist stands now (ground height included) and which way it
## faces. `intent` says movement is still wanted this frame although the
## position did not change, which keeps a stuttering run from dropping to idle.
## `seconds` is the world's time this belongs to.
func place(at: Vector3, heading: float, intent: bool = false, seconds := NAN) -> void:
	position = at
	_heading = heading
	_intent = intent
	_seconds = seconds


## Moves the figure across a floor transition while keeping its walk stride, gait phase and
## posture continuous (shifted into the new floor's coordinates by `world_shift` when given).
func continue_on_floor(at: Vector3, heading: float, world_shift := Vector3.INF) -> void:
	var shift := world_shift if world_shift.is_finite() else (at - position)
	position = at
	_last_position += shift
	_heading = heading
	_shown_yaw = heading
	_aside = 0.0
	_rig.rotation = Vector3(0.0, heading, 0.0)
	_rig_xf = RigPose.transform_under(_rig, null)
	_gait.shift_world(shift)
	if is_finite(_cam_ground_y):
		_cam_ground_y += shift.y


## Continuous world-space ground height for camera tracking across treads.
func smooth_ground_y() -> float:
	return _cam_ground_y if is_finite(_cam_ground_y) else position.y


func _step_cam_ground(delta: float, horiz_distance: float) -> void:
	if is_nan(_cam_ground_y):
		_cam_ground_y = position.y
		return
	if delta <= 0.0:
		return
	var horiz_speed := horiz_distance / delta
	if horiz_speed > _cam_speed:
		_cam_speed = horiz_speed
	else:
		_cam_speed = lerpf(_cam_speed, horiz_speed, 1.0 - exp(-delta * 8.0))
	var on_tread := _gait.has_tread([position])
	var err := position.y - _cam_ground_y
	var cap := maxf(_cam_speed * 1.15, 0.24) * delta
	if on_tread:
		_cam_late = true
		_cam_ground_y += clampf(err * (1.0 - exp(-delta * 10.0)), -cap, cap)
	elif not _cam_late or absf(err) <= maxf(horiz_speed * 0.65 * delta, 0.002):
		_cam_late = false
		_cam_ground_y = position.y
	else:
		_cam_ground_y += clampf(err * (1.0 - exp(-delta * 12.0)), -cap, cap)


## Moves the figure without walking there (spawn, warp, zone change).
func teleport(at: Vector3, heading: float) -> void:
	place(at, heading)
	_stance = null
	_end_pick(false)
	_face_hold = null
	_last_position = at
	# The last stance and any step into idle are anchored in the old world.
	_gait.cancel_transfer()
	_gait.deactivate()
	_steps.clear()
	_move_hold = 0.0
	_shown_yaw = heading
	_aside = 0.0
	_ahead = 0.0
	_hips_carry = Vector3.ZERO
	_stand_ground_blend = 1.0
	_cam_ground_y = at.y
	_cam_late = false
	_cam_speed = 0.0
	_rig.rotation = Vector3(0.0, heading, 0.0)
	_rig_xf = RigPose.transform_under(_rig, null)


## Starts the pickup of `item`, a body lying where it was seen: the figure kneels, takes it in
## the right hand and puts it away at the breast. Display only: the world has already taken
## the thing, so nothing here can undo or repeat that.
##
## False when the body is not free for it (it is being moved, fights, throws, is paused) or
## the thing lies too high to kneel for; `item` is then left alone. Once true, the figure moves
## `item` until it calls `ended`, once, with whether the hand put it away. A step, a blow, a
## throw or a warp cuts it short, and the caller shows the rest from where the thing then is.
func pick(item: Node3D, ended: Callable) -> bool:
	if paused or _in_combat or _intent or _throw_pending or not _oneshot.is_empty() or not _pick.is_empty():
		return false
	var model := item.get_node_or_null("Body/Model") as MeshInstance3D
	var grab := item.global_position + Vector3.UP * 0.03
	if model != null and model.mesh != null:
		grab = model.global_transform * model.mesh.get_aabb().get_center()
	var sk := _rig.skeleton
	var shoulder: float = sk.get_bone_global_rest(_rig.bone_index.arm_r_up).origin.y
	if (sk.global_transform.affine_inverse() * grab).y >= shoulder * PICK_KNEEL_BELOW:
		return false
	_pick = {"clip": PICK_CLIP, "rate": PICK_RATE, "apply": _apply_pick,
		"node": item, "floor": item.global_transform, "grab": grab,
		"offset": item.global_transform.affine_inverse() * grab, "ended": ended,
		"wait": PICK_SETTLE, "started": false}
	_pick_gap = -1.0
	_turn_to_pick()
	return true


## Starts reaching for what `grip` says lies where, a point that may move, such as the edge of
## a lid that goes up. Display only, as `pick` is. False when the body is not free for it. Once
## true, `touched` is called once: when the hand is there, or when the reach is cut short.
func reach(grip: Callable, touched: Callable) -> bool:
	if paused or _in_combat or _intent or _throw_pending or not _oneshot.is_empty() or not _pick.is_empty():
		return false
	_pick = {"clip": REACH_CLIP, "rate": _meta.playback_speed(REACH_CLIP), "apply": _apply_reach, "node": null,
		"grip": grip, "ended": func(_done: bool) -> void: touched.call(), "wait": PICK_SETTLE, "started": false}
	_pick_gap = -1.0
	_turn_to_pick()
	return true


## Turns the body to what it reaches for, from where it stands by now.
func _turn_to_pick() -> void:
	var away: Vector3 = (_pick.floor.origin if _pick.has("floor") else _pick.grip.call()) - global_position
	away.y = 0.0
	if away.is_finite() and away.length() > PICK_FACE_MIN:
		_face_hold = atan2(away.x, away.z) - (deg_to_rad(PICK_ASIDE) if _pick.has("floor") else 0.0)


## Lets go of what is being picked up: put away (`taken`) or handed back to the caller.
func _end_pick(taken: bool) -> void:
	if _pick.is_empty():
		return
	var node: Variant = _pick.node
	var ended: Callable = _pick.ended
	var reached: bool = _pick.has("grip")
	if _pick.started:
		_oneshot = {}
	_pick = {}
	if reached:
		if ended.is_valid():
			ended.call(taken)
		return
	# Cut short after it went out of sight at the breast, it is put away all the same.
	if is_instance_valid(node) and ended.is_valid():
		ended.call(taken or not (node as Node3D).visible)


## Starts the throw. False while a throw is already under way.
func throw() -> bool:
	_end_pick(false)
	if _throw_pending or not _oneshot.is_empty():
		return false
	_throw_pending = true
	return true


## The throw's clip, length and marker times in seconds at time scale 1,
## measured from the frame that first shows the throw.
func throw_timeline() -> Dictionary:
	var clip: String = ROLES[&"throw"]
	var speed: float = _meta.playback_speed(clip)
	var window := _rig.action_length(clip, false)
	var markers := {}
	for event: Dictionary in _meta.events(clip, window):
		markers[event.name] = float(event.t) / speed
	return {"clip": clip, "duration": window / speed, "markers": markers}


## With what is in hand now.
func clip_for(role: StringName) -> String:
	return LOW[role] if crouched and LOW.has(role) else ROLES[role]


static func _plays(clip: String, role: StringName) -> bool:
	return clip == ROLES[role] or clip == LOW.get(role)


## Poses the body as it is at `phase` seconds of `clip`, or low instead where the clip is one of LOW.
func _seek(clip: String, phase: float, looping: bool) -> float:
	var at := _rig.seek_action(clip, phase, looping)
	if clip in LOW.values():
		var stride := (phase + _gait.phase_offset) / _gait.period if clip == LOW[&"move"] else NAN
		Crouch.put(_rig, _gait.legs, stride, phase, _gear.weapon() != null)
	return at


func skeleton() -> Skeleton3D:
	return _rig.skeleton


## The rotated body under the figure's root (its basis shows the heading).
func body() -> Node3D:
	return _rig


## The drawn body: the worn look skinned to the skeleton (the baked body stays hidden).
func body_mesh() -> MeshInstance3D:
	return _rig.body


## The weapon shown (in hand or across the back), or null with nothing in hand.
func weapon() -> MeshInstance3D:
	return _gear.weapon()


## Shows `look` (a WornLook) from the next pose on. The weapon is in the hand, the slot the
## observation puts it in: no observation says a weapon is put away.
func wear(look: Dictionary) -> void:
	_look = look.duplicate()


## What it shows of that. The world fixes a blow as it is raised, whatever is taken in hand after: so
## that thing stays in the hand to the end of the blow, and only that it breaks is seen at once.
func _shown_look() -> Dictionary:
	if not _keeps_its_thing():
		return _look
	var out := _look.duplicate()
	for key: String in ["hand", "hand" + WornLook.MATERIAL, "hand" + WornLook.BROKEN]:
		out.erase(key)
		if _blow_look.has(key):
			out[key] = _blow_look[key]
	return out


func _keeps_its_thing() -> bool:
	return not _blow_shown.is_empty() and _look.get("hand", "") != _blow_look.get("hand", "")


## What the blow that lands was raised with, "" for the fist, where the world has `told` in the hand by now.
func dealt_with(told: String) -> String:
	if not _keeps_its_thing():
		return told
	return "" if _blow_look.has("hand" + WornLook.BROKEN) else str(_blow_look.get("hand", ""))


## The look shown now; a key without a model reads as empty.
func worn() -> Dictionary:
	return _gear.look.duplicate()


## What the figure shows now: clip name, phase (clip seconds into its play window), whether it is
## `moving` (its feet step, to go or to turn where it stands; never while it kneels or reaches),
## whether it throws or picks up, the eyelid blink closure, the measured ground speed and step
## length, the heading shown and the position.
func observe() -> Dictionary:
	return {
		"clip": _action,
		"phase": _phase,
		"moving": _move_hold > 0.0,
		"throwing": _throw_pending or (not _oneshot.is_empty() and _pick.is_empty()),
		"picking": not _pick.is_empty(),
		"blink": _shown_blink,
		"ground_speed": _gait.speed,
		"step_length": _gait.step,
		"heading": _shown_yaw,
		"position": position,
	}


## Advances the posture clock toward `crouched` and shares it with the gait.
func _step_low(delta: float) -> void:
	_posture.step(crouched, delta)
	_gait.crouch = _posture.low


## Snaps the posture clock on a reset (spawn, load, observer change).
func _reset_low() -> void:
	_posture.reset(crouched)
	_shown_low = _posture.low
	_shown_trail = _posture.trail
	_shown_hold = Crouch.Hold.uniform(_posture.low)
	_gait.crouch = _posture.low


## Advances the figure by `real_delta` seconds of wall time.
func advance(real_delta: float) -> void:
	var moved := position - _last_position
	moved.y = 0.0
	_last_position = position
	# What is worn follows the observation even while paused: an equip during a pause shows
	# at once, in the pose already standing.
	_gear.show(_look)
	if paused:
		_rig.sync_attachments()
		return
	var delta := real_delta * time_scale
	if delta <= 0.0:
		return
	_gear.lies = _gear.lies.slerp(Quaternion.IDENTITY, minf(delta / BLEND_TO_IDLE, 1.0))
	_hips_carry = Vector3.ZERO
	_gait.landed.clear()
	var distance := moved.length()
	_step_cam_ground(delta, distance)
	var prev_yaw := _shown_yaw
	if _pick.is_empty() and (distance > MOVE_DIST_EPSILON or _intent):
		_face_hold = null
	var heading: float = _heading if _face_hold == null else float(_face_hold)
	# What the world still turns of the body as it is shown: nothing while it turns to a thing by itself.
	var turning: Variant = off if _face_hold == null else null
	var behind := _aside if turning != null else angle_difference(heading, prev_yaw)
	_shown_yaw = heading + behind * exp(-delta * YAW_RESPONSE)
	_aside = angle_difference(_heading, _shown_yaw)
	var yaw_rate := angle_difference(prev_yaw, _shown_yaw) / delta
	_gait.carried = off != null
	var left: float = turning if turning != null else 0.0
	var ahead := clampf(left, -AHEAD_MOST, AHEAD_MOST)
	_ahead = lerpf(_ahead, ahead, 1.0 - exp(-delta * AHEAD_RESPONSE))
	if _gait.carried:
		_gait.carry(_rig, _rig_xf, moved / delta, yaw_rate, left + angle_difference(_shown_yaw, heading), _intent)
	_rig.rotation = Vector3(0.0, _shown_yaw, 0.0)
	_gait.stood = _rig_xf
	_rig_xf = RigPose.transform_under(_rig, null)
	var moving_now := distance > MOVE_DIST_EPSILON or _intent
	var steps_round := turning != null and _gait.turns()
	if distance > MOVE_DIST_EPSILON:
		_move_hold = MOVE_HOLD_SECONDS
	elif steps_round:
		_move_hold = MOVE_HOLD_SECONDS
	elif _intent:
		_move_hold = maxf(0.0, _move_hold - delta)
	else:
		_move_hold = 0.0
	_step_bank(delta, yaw_rate, distance / delta)
	_step_living(delta)
	_step_low(delta)
	var crossed: Array[Dictionary] = []
	var acting := _step_action(delta, moving_now, steps_round, crossed)
	var posed := acting or _step_locomotion(delta, distance)
	if _blend_dur <= 0.0:
		_last_move = ""
	if posed:
		_apply_layers()
		_apply_gait()
		if acting or not _plays(_action, &"idle"):
			_stance = null
		elif _stance != null:
			_step_round({}, 0.0, _posture.low)
			if _blend_dur <= 0.0 and (off == null or absf(float(off)) < 0.01) and _stance.feet.all(func(f: Gait.Stance.Foot) -> bool: return f.takes == 0.0 and f.there):
				_stance = null
		if acting or _gait.active or _gait.is_stepping() or _stance != null:
			_stand_ground_blend = 0.0
		elif _gait.has_tread(_stands_on()):
			_stand_ground_blend = move_toward(_stand_ground_blend, 1.0, delta / 0.10)
			_ground_standing_feet(_stand_ground_blend)
		var holds := not acting and _gear.is_in_both_hands()
		_on_haft = move_toward(_on_haft, float(holds), delta / BLEND_TO_IDLE)
		if not acting:
			var strides := _gait.active and _gait.step > 0.0 and Gait.supports(_rig, _action) and _gait.stopped <= 0.0
			_steps.advance(delta, strides, _gait.swings(), TAU * (_move_phase + _gait.phase_offset) / _gait.period, PI * _gait.cadence)
			RestHold.apply(_rig, _gear, smoothstep(0.0, 1.0, _on_haft) if holds else 1.0, _steps, _shown_hold)
		# Over the gait and the resting hold, which set the chest and the head.
		_look_ahead()
		if not acting:
			_rig.fit_free_arms(not _gear.is_in_both_hands(), _gear.weapon() == null)
		_lean_over()
		if acting and _pick.get("started", false):
			_pick.apply.call()
		_give_way(_posture.low)
		if holds and struck != null:
			_hold_haft(smoothstep(0.0, 1.0, _on_haft))
		if struck != null and struck.is_in_pain():
			_rig.set_expression("pain")
		_rig.sync_attachments()
		for leg in _gait.landed:
			footstep.emit(StringName(LEGS[leg][2]))
	for event: Dictionary in crossed:
		throw_marker.emit(StringName(event.name))
	if _oneshot.has("ended"):
		var completed: bool = _oneshot.ended
		_oneshot = {}
		throw_ended.emit(completed)


## Where the body and each foot as drawn stand in the world.
func _stands_on() -> Array[Vector3]:
	var out: Array[Vector3] = [position]
	for leg: Gait.Leg in _gait.legs:
		out.append(_rig_xf * _rig.skeleton.get_bone_global_pose(leg.foot).origin)
	return out


## When standing still on treads, keeps each foot on the drawn surface under it
## and drops the pelvis only as far as needed so neither foot floats or sinks.
func _ground_standing_feet(weight := 1.0) -> void:
	if _gait.is_stepping() or _stance != null or weight <= 0.0:
		return
	var sk := _rig.skeleton
	var feet: Array[Transform3D] = []
	var offsets := PackedFloat32Array()
	var max_delta := 0.0
	for leg: Gait.Leg in _gait.legs:
		var foot_pose := sk.get_bone_global_pose(leg.foot)
		var world_foot := _rig_xf * foot_pose.origin
		var info: Dictionary = foot_ground.call(world_foot)
		var dy := float(info.y) - position.y
		# Ignore sheer drops or vertical walls/rails beyond one riser: a standing body never sinks
		# into the step beneath its supporting foot or climbs a vertical curb.
		if absf(dy) > 0.13:
			dy = 0.0
		# Lift a foot over an upper tread right away so it never sits inside solid rock; ease
		# downward pelvis/foot settling in over 0.10 s so ending step-in never snaps the hips.
		dy = clampf(dy, -0.115, 0.105) * (1.0 if dy > 0.0 else weight)
		max_delta = maxf(max_delta, absf(dy))
		offsets.append(dy)
		feet.append(foot_pose)
	if max_delta < 0.004:
		return
	var min_off := clampf(minf(offsets[0], offsets[1]), -0.075 * weight, 0.0)
	var pelvis := sk.get_bone_parent(_gait.legs[0].thigh)
	var body := sk.get_bone_global_pose(pelvis)
	body.origin.y += min_off
	sk.set_bone_global_pose(pelvis, body)
	for i in _gait.legs.size():
		var leg: Gait.Leg = _gait.legs[i]
		leg.target = feet[i]
		leg.target.origin.y = feet[i].origin.y + offsets[i]
	var drop := 0.0
	for i in _gait.legs.size():
		var leg: Gait.Leg = _gait.legs[i]
		var hip := sk.get_bone_global_pose(leg.thigh).origin
		var gap := hip - leg.target.origin
		var planar := Vector2(gap.x, gap.z).length()
		var max_span := _gait.reach * 0.92
		if planar > max_span:
			leg.target.origin += Vector3(gap.x, 0.0, gap.z) * (1.0 - max_span / planar)
			planar = max_span
		drop = maxf(drop, gap.y - sqrt(_gait.reach * _gait.reach * 0.99 - planar * planar))
	drop = clampf(drop, 0.0, 0.04)
	if drop > 0.0:
		body.origin.y -= drop
		sk.set_bone_global_pose(pelvis, body)
	for leg: Gait.Leg in _gait.legs:
		leg.solve(sk, Vector3.BACK.lerp(Crouch.knee_way(leg.ankle_rest), _posture.low))
	if _posture.low > 0.0:
		Crouch.spare(_rig, _gait.legs, Crouch.spare_shares(_gait.legs.size(), _posture.low))


func _step_action(delta: float, moving_now: bool, steps_round: bool, crossed: Array[Dictionary]) -> bool:
	if not _pick.is_empty():
		return _step_pick(delta, moving_now, steps_round)
	if _throw_pending:
		_throw_pending = false
		var clip: String = ROLES[&"throw"]
		_oneshot = {
			"clip": clip,
			"t": 0.0,
			"timeline": ThrowClock.new(clip, _rig.action_length(clip, false), _meta.events(clip, _rig.action_length(clip, false))),
		}
		_begin_transition(clip, true)
	if _oneshot.is_empty():
		return false
	var clip: String = _oneshot.clip
	var t: float = _oneshot.t
	var timeline: ThrowClock = _oneshot.timeline
	var clip_len := _rig.action_length(clip, false)
	var cancellable := not timeline.cancel_declared or timeline.cancel_open()
	if moving_now and cancellable:
		_oneshot = {"ended": false}
		return false
	if t >= clip_len:
		crossed.append_array(timeline.follow(clip_len))
		_oneshot = {"ended": true}
		return false
	_evaluate_pose(clip, t, false, delta)
	crossed.append_array(timeline.follow(t))
	_oneshot.t = t + delta * _meta.playback_speed(clip)
	return true


## The pickup's clip: it waits for the walk that brought the body here to end, and for the steps
## that turn it, plays, and gives way at once to any step, since the body is moved by the world
## whatever it shows.
func _step_pick(delta: float, moving_now: bool, steps_round: bool) -> bool:
	if not _pick.started:
		var busy := moving_now or steps_round
		_pick.wait -= delta
		if _intent or (busy and _pick.wait <= 0.0):
			_end_pick(false)
			return false
		if busy:
			_turn_to_pick()
			return false
		var window := _rig.action_length(_pick.clip, false)
		_pick.started = true
		_oneshot = {"clip": _pick.clip, "t": 0.0, "timeline": ThrowClock.new(_pick.clip, window, _meta.events(_pick.clip, window))}
		_begin_transition(_pick.clip, true)
	elif moving_now:
		_end_pick(false)
		return false
	var t: float = _oneshot.t
	if t >= _rig.action_length(_pick.clip, false):
		_end_pick(true)
		return false
	_stand_on(delta)
	_evaluate_pose(_pick.clip, t, false, delta)
	_oneshot.t = t + delta * float(_pick.rate)
	return true


## Over the clip's kneel: the eyes go to the thing and follow it, the right hand goes out to
## where it lies, closes on it and brings it to the breast, where it is put away. The thing
## waits where it lay until the hand is there; what the arm could not cover it crosses then.
func _apply_pick() -> void:
	var idx := _rig.bone_index
	var clock: ThrowClock = _oneshot.timeline
	var contact := clock.contact_t if clock.contact_t > 0.0 and clock.contact_t < clock.duration else clock.duration * 0.44
	# Contact is 1 and the end of the clip 2.
	var t := _phase / contact if _phase < contact else 1.0 + (_phase - contact) / (clock.duration - contact)
	var sk := _rig.skeleton
	var world := sk.global_transform
	var grab: Vector3 = _pick.grab
	var goal := world.affine_inverse() * grab
	var lean := smoothstep(0.12, 0.95, t) * (1.0 - smoothstep(1.05, 1.55, t))
	var chest: int = idx.chest
	var chest_pose := sk.get_bone_global_pose(chest)
	chest_pose.basis = Basis.from_euler(Vector3(0.0, deg_to_rad(PICK_CHEST_TURN) * lean, 0.0)) * chest_pose.basis
	sk.set_bone_global_pose(chest, chest_pose)
	var head: int = idx.head
	var head_pose := sk.get_bone_global_pose(head)
	var face := head_pose.basis.orthonormalized() * sk.get_bone_global_rest(head).basis.orthonormalized().inverse() * Vector3.BACK
	var look := Quaternion(face.normalized(), (goal - head_pose.origin).normalized())
	var most := deg_to_rad(PICK_LOOK_MAX)
	if look.get_angle() > most:
		look = Quaternion.IDENTITY.slerp(look, most / look.get_angle())
	var gaze := smoothstep(0.0, 0.4, t) * (1.0 - smoothstep(1.1, 1.5, t))
	head_pose.basis = Basis(Quaternion.IDENTITY.slerp(look, gaze)) * head_pose.basis
	sk.set_bone_global_pose(head, head_pose)
	# The hand: out to the thing, in to the breast, then back to the clip's own arm.
	chest_pose = sk.get_bone_global_pose(chest)
	var chest_turn := chest_pose.basis.orthonormalized() * sk.get_bone_global_rest(chest).basis.orthonormalized().inverse()
	var carry := smoothstep(1.05, 1.5, t)
	var weight := smoothstep(0.12, 0.92, t) * (1.0 - smoothstep(1.74, 1.98, t))
	var palm := world * _pick_reach(sk, idx.arm_r_up, idx.arm_r_lo, idx.hand_r,
		goal.lerp(chest_pose.origin + chest_turn * PICK_BREAST, carry), weight)
	if _pick_gap < 0.0 and t >= 0.8:
		_pick_gap = palm.distance_to(grab)
	var item: Variant = _pick.node
	if not is_instance_valid(item):
		return
	var held := smoothstep(0.8, 1.0, t)
	var tuck := smoothstep(1.5, 1.74, t)
	var size := lerpf(1.0, PICK_CARRY_SCALE, carry) * (1.0 - tuck)
	item.visible = size > 0.001
	if not item.visible:
		return
	var lay: Transform3D = _pick.floor
	var at := grab.lerp(palm, held).lerp(world * chest_pose.origin, tuck * 0.6)
	var turn := lay.basis.orthonormalized().slerp(world.basis.orthonormalized(), held * 0.6).scaled(Vector3.ONE * size)
	item.global_transform = Transform3D(turn, at - turn * (_pick.offset as Vector3))


## Over the clip's reach: the chest goes down to what is low, the eyes to it, and the left hand
## to the grip, which it follows as it moves until the arm goes back with the clip. A weapon in
## the right one stands at the body's side meanwhile.
func _apply_reach() -> void:
	var idx := _rig.bone_index
	var contact: float = _oneshot.timeline.contact_t
	var t := _phase / contact if _phase < contact else 1.0 + (_phase - contact) / (float(_oneshot.timeline.duration) - contact)
	if _phase >= contact and _pick.ended.is_valid():
		var touched: Callable = _pick.ended
		_pick.ended = Callable()
		touched.call(true)
	var grip: Vector3 = _pick.grip.call()
	if not grip.is_finite():
		return
	var sk := _rig.skeleton
	var goal := sk.global_transform.affine_inverse() * grip
	var lean := smoothstep(0.3, 0.95, t) * (1.0 - smoothstep(1.2, 1.7, t))
	var chest_pose := sk.get_bone_global_pose(idx.chest)
	chest_pose.basis = Basis(Vector3.RIGHT, deg_to_rad(REACH_LEAN) * lean) * chest_pose.basis
	sk.set_bone_global_pose(idx.chest, chest_pose)
	if _gear.weapon() != null:
		var clear := smoothstep(-0.05, 0.18, t) * (1.0 - smoothstep(1.5, 1.95, t))
		var out := Quaternion(Vector3.BACK, deg_to_rad(REACH_ASIDE) * clear)
		var up := Quaternion(Vector3.LEFT, deg_to_rad(REACH_STAND) * clear)
		_rig.pose.rotate_model_space({"arm_r_up": out, "hand_r": out.inverse() * up}, PackedStringArray())
	var weight := smoothstep(0.35, 0.95, t) * (1.0 - smoothstep(1.2, 1.55, t))
	var palm := sk.global_transform * _pick_reach(sk, idx.arm_l_up, idx.arm_l_lo, idx.hand_l, goal, weight, -1.0)
	if _pick_gap < 0.0 and t >= 1.0:
		_pick_gap = palm.distance_to(grip)


## Over all else: the left hand is on the haft, wherever armour has the shoulders and a blow the
## arms. Each arm goes half of what is between them, and again where one was too short for its half.
## A blow does not bring what they hold into the ground: both go up as far.
func _hold_haft(weight: float) -> void:
	var sk := _rig.skeleton
	var idx := _rig.bone_index
	var at := _gear.other_hand()
	for attempt in HAFT_PASSES:
		var apart := sk.get_bone_global_pose(idx.hand_r) * at - sk.get_bone_global_pose(idx.hand_l).origin
		if apart.length() < HAFT_CLOSE:
			break
		_shift_hand(ARMS[0], apart * 0.5, weight)
		_shift_hand(ARMS[1], apart * -0.5, weight)
	if struck != null:
		var up := RigPose.transform_under(sk, _rig).basis.orthonormalized().inverse() * Vector3.UP
		var low := minf(_lowest(["hand_r"], _hulls(), up).dot(up), 0.0)
		if low < 0.0:
			for arm: Array in ARMS:
				_shift_hand(arm, up * -low, weight)


## Moves a hand without turning it, and leaves the elbow on the side it is on.
func _shift_hand(arm: Array, by: Vector3, weight: float) -> void:
	var sk := _rig.skeleton
	var upper: int = _rig.bone_index[arm[0]]
	var lower: int = _rig.bone_index[arm[1]]
	var hand: int = _rig.bone_index[arm[2]]
	var was := sk.get_bone_global_pose(hand)
	var elbow := sk.get_bone_global_pose(lower).origin - sk.get_bone_global_pose(upper).origin
	_pick_reach(sk, upper, lower, hand, was.origin + by, weight, 1.0, 0.0, elbow)
	was.origin = sk.get_bone_global_pose(hand).origin
	sk.set_bone_global_pose(hand, was)


## Two-bone reach of an arm to `target` (skeleton space), as far as `weight` says; `side` is 1
## for the right arm and -1 for the left, and its elbow goes that way, or `bent` if that is given.
## What reaches is `palm` beyond the wrist. Returns where it ended, in skeleton space.
static func _pick_reach(sk: Skeleton3D, upper: int, lower: int, hand: int, target: Vector3, weight: float, side := 1.0, palm := PICK_PALM, bent := Vector3.ZERO) -> Vector3:
	var shoulder := sk.get_bone_global_pose(upper).origin
	var elbow := sk.get_bone_global_pose(lower).origin
	var wrist := sk.get_bone_global_pose(hand).origin
	var first := shoulder.distance_to(elbow)
	var second := maxf(elbow.distance_to(wrist) + palm, 0.001)
	var to := target - shoulder
	var span := clampf(to.length(), absf(first - second) + 0.002, first + second - 0.002)
	var aim := to.normalized()
	var bend := acos(clampf((first * first + span * span - second * second) / (2.0 * first * span), -1.0, 1.0))
	# The elbow goes out to the arm's own side, down and back.
	var pole := (Vector3(0.65 * side, -0.5, -0.6) if bent == Vector3.ZERO else bent).slide(aim).normalized()
	_pick_aim(sk, upper, elbow - shoulder, aim * cos(bend) + pole * sin(bend), weight)
	elbow = sk.get_bone_global_pose(lower).origin
	wrist = sk.get_bone_global_pose(hand).origin
	_pick_aim(sk, lower, wrist - elbow, shoulder + aim * span - elbow, weight)
	elbow = sk.get_bone_global_pose(lower).origin
	wrist = sk.get_bone_global_pose(hand).origin
	return wrist + (wrist - elbow).normalized() * palm


static func _pick_aim(sk: Skeleton3D, bone: int, source: Vector3, target: Vector3, weight: float) -> void:
	var pose := sk.get_bone_global_pose(bone)
	var turn := Quaternion(source.normalized(), target.normalized())
	pose.basis = Basis(Quaternion.IDENTITY.slerp(turn, weight)) * pose.basis
	sk.set_bone_global_pose(bone, pose)


func _step_locomotion(delta: float, distance: float) -> bool:
	var idle_clip := LOW[&"idle"] if _posture.low >= 0.5 else ROLES[&"idle"]
	var move_clip := clip_for(&"move")
	if _move_hold <= 0.0:
		if not _plays(_action, &"idle"):
			_begin_transition(idle_clip, false)
		_stand_on(delta)
		return _evaluate_pose(idle_clip, _idle_phase, true, delta)
	var prior := _action
	var entering := prior != move_clip
	var was_low := _goes_low(prior)
	var continuing := entering and _gait.active and Gait.supports(_rig, prior)
	if entering:
		var settled := _blend_dur <= 0.0
		_begin_transition(move_clip, false)
		if continuing and _blend_dur > 0.0:
			_blend_dur = Crouch.GOES_DOWN
			_blend_ease_out = false
			# What it blends from still has the push in it, but not yet what the gait does to the hips.
			_pushoff_dur = 0.0
			var hips: int = _rig.bone_index.pelvis
			_blend_from.pos[hips] = _posed_hips.origin
			_blend_from.rot[hips] = _posed_hips.basis.get_rotation_quaternion()
		if continuing and settled:
			_blend_from.live_bones = (_rig.leg_l_chain + _rig.leg_r_chain).filter(func(bone: String) -> bool: return bone != "pelvis")
	if entering or not _gait.active:
		var cycle := (_move_phase + _gait.phase_offset) / _gait.period
		_gait.configure(_rig, move_clip, _meta.stride_cycles(move_clip))
		if continuing:
			_move_phase = cycle * _gait.period - _gait.phase_offset
	if entering and not continuing:
		_move_phase = _entry_phase(move_clip)
		_pushoff_elapsed = 0.0
		_pushoff_dur = 0.0 if was_low or crouched else PUSHOFF_DRIVE_SECONDS
		_gait.from_rest = _plays(prior, &"idle")
	_move_phase = _gait.advance(_move_phase, distance, delta, _rig_xf, entering and not continuing)
	return _evaluate_pose(move_clip, _move_phase, true, delta)


func _stand_on(delta: float) -> void:
	_idle_phase += delta * (1.0 + DESYNC_IDLE_RATE * (_desync - 0.5))


## Start phases alternate feet; the desync nudges each actor off the others.
func _entry_phase(move_clip: String) -> float:
	var move_len := _rig.action_length(move_clip)
	if move_len <= 0.0:
		return 0.0
	var phases: PackedFloat32Array = _meta.start_phases(move_clip)
	if phases.is_empty():
		phases = PackedFloat32Array([0.0])
	var pick := posmod(_start_foot, phases.size())
	_start_foot += 1
	return fposmod((phases[pick] + _desync * DESYNC_ENTRY_FRAC) * move_len, move_len)


func _begin_transition(next_action: String, force_retrigger: bool) -> void:
	if next_action == "" or not _rig.has_action(next_action):
		return
	var prev_action := _action
	if prev_action == "" or (prev_action == next_action and not force_retrigger):
		_action = next_action
		return
	var low := _goes_low(prev_action)
	_gait.cancel_transfer()
	if (
		_gait.active
		and Gait.supports(_rig, prev_action)
		and not _plays(next_action, &"move")
		and _meta.is_grounded(next_action)
	):
		_gait.begin_transfer(_rig, next_action, _plays(next_action, &"idle"), low, _shown_low)
	elif low and not _plays(next_action, &"move") and prev_action != _gear.attack_clip() and _meta.is_grounded(next_action):
		_gait.stand_at(_rig, _rig_xf)
		_gait.begin_transfer(_rig, next_action, true, true, _shown_low)
	if _plays(next_action, &"move"):
		# From standing, step into the push-off fast with a quadratic ease-out.
		_start_blend(BLEND_TO_MOVE if not low else BLEND_CREEP if crouched and prev_action in LOW.values() else Crouch.GOES_DOWN, not low)
	elif _plays(next_action, &"idle"):
		_start_blend(Gait.STEP_TIME if _gait.is_stepping() else BLEND_TO_IDLE, false)
	else:
		_start_blend(Gait.STEP_TIME if _gait.is_stepping() else BLEND_OTHER, false)
	_blend_from.clip = prev_action
	_blend_low = low
	_action = next_action


## Whether it gets down, gets up or stays down as it leaves off `prior`, or was still about that: its
## feet then step from the one stand to the other.
func _goes_low(prior: String) -> bool:
	return crouched or _posture.low > 0.0 or prior in LOW.values() or (_blend_low and _blend_dur > 0.0)


func _start_blend(duration: float, ease_out: bool) -> void:
	var snapshot: Dictionary = _rig.pose.capture_base_pose()
	_capture_velocity(snapshot)
	_blend_from = snapshot
	_blend_start_low = _shown_low
	_blend_start_trail = _shown_trail
	_blend_start_hold = _shown_hold
	_blend_elapsed = 0.0
	_blend_dur = duration
	_blend_ease_out = ease_out


func _advance_blend(delta: float) -> float:
	if _blend_dur <= 0.0 or _blend_from.is_empty():
		return 1.0
	_blend_elapsed = minf(_blend_dur, _blend_elapsed + delta)
	var t := clampf(_blend_elapsed / _blend_dur, 0.0, 1.0)
	if t >= 1.0:
		_blend_from = {}
		_blend_dur = 0.0
	return 1.0 - (1.0 - t) * (1.0 - t) if _blend_ease_out else t * t * (3.0 - 2.0 * t)


## Adds each bone's angular velocity in the clip just shown, so a looping pose
## the crossfade starts from keeps turning and coasts to a stop.
func _capture_velocity(snapshot: Dictionary) -> void:
	var clip := _phase_clip
	if clip == "" or is_zero_approx(_phase_rate) or not _rig.has_action(clip):
		return
	var saved: Dictionary = _rig.pose.snapshot()
	var shown_at := _seek(clip, _phase_in, _phase_loop)
	var now: Dictionary = _rig.pose.capture_displayed_pose()
	var prior_at := _seek(clip, _phase_in - _phase_rate * VELOCITY_PROBE, _phase_loop)
	var before: Dictionary = _rig.pose.capture_displayed_pose()
	_rig.pose.restore(saved)
	if is_equal_approx(shown_at, prior_at):
		return
	var now_rot: Array[Quaternion] = now.rot
	var before_rot: Array[Quaternion] = before.rot
	var spins := PackedVector3Array()
	spins.resize(now_rot.size())
	for i in now_rot.size():
		spins[i] = RigPose.spin(before_rot[i], now_rot[i], VELOCITY_PROBE)
	if Gait.supports(_rig, clip):
		var swung := _gait.swing_spins()
		for idx: int in swung:
			spins[idx] = swung[idx]
	snapshot["spin"] = spins


func _evaluate_pose(clip: String, phase: float, looping: bool, delta: float) -> bool:
	if not _rig.has_action(clip):
		return false
	if delta > 0.0:
		var rate := (phase - _phase_in) / delta if _phase_clip == clip and looping else 0.0
		_phase_rate = rate if absf(rate) <= MAX_PHASE_RATE else 0.0
	_phase_clip = clip
	_phase_in = phase
	_phase_loop = looping
	_action = clip
	var relax := looping and _oneshot.is_empty()
	if _plays(clip, &"idle"):
		_phase = _rise_into(ROLES[&"idle"], phase, _posture.low, phase, looping, relax, true)
	else:
		_phase = _seek(clip, phase, looping)
		if relax:
			_rig.relax_arms(clip, true, _gear.weapon() == null)
	_gait.aim_steps(_rig, clip)
	var blend_dur := _blend_dur
	var blend_from := _blend_from if blend_dur > 0.0 else {}
	var alpha := _advance_blend(delta)
	var coasted := RigPose.coast(_blend_elapsed, blend_dur)
	var push := _pushoff_progress(clip, delta)
	if not blend_from.is_empty() or push > 0.0:
		_rig.pose.blend_from(
			blend_from, alpha, DRIVE_BONE, push, DRIVE_PITCH_DEG, _meta.is_grounded(clip) and not _blend_low, coasted
		)
	_gait.apply_transfer(_rig, clip, _rig_xf, delta)
	var target_low := _posture.low if _plays(clip, &"idle") else (1.0 if clip in LOW.values() else 0.0)
	var target_trail := _posture.trail if _plays(clip, &"idle") else target_low
	var target_hold := (
		Crouch.Hold.from_sample(Crouch.sample(_posture, _gear.heft().heft()))
		if _plays(clip, &"idle")
		else Crouch.Hold.uniform(target_low)
	)
	_shown_low = lerpf(_blend_start_low, target_low, alpha) if not blend_from.is_empty() else target_low
	_shown_trail = lerpf(_blend_start_trail, target_trail, alpha) if not blend_from.is_empty() else target_trail
	_shown_hold = _blend_start_hold.blend(target_hold, alpha) if not blend_from.is_empty() else target_hold
	_posed_hips = _rig.skeleton.get_bone_pose(_rig.bone_index.pelvis)
	return true


func _pushoff_progress(clip: String, delta: float) -> float:
	if _pushoff_dur <= 0.0 or not _plays(clip, &"move"):
		return 0.0
	_pushoff_elapsed = minf(_pushoff_dur, _pushoff_elapsed + delta)
	var progress := _pushoff_elapsed / _pushoff_dur
	if progress < 1.0:
		return progress
	_pushoff_dur = 0.0
	return 0.0


func _apply_gait() -> void:
	if not _gait.active:
		if not _gait.is_stepping() and _plays(_action, &"idle"):
			_gait.touch(_rig.skeleton)
		return
	if Gait.supports(_rig, _action):
		_gait.swing_blend = smoothstep(0.0, _blend_dur, _blend_elapsed) if _blend_dur > 0.0 else 1.0
		_gait.apply(_rig, _phase, _action, _gear.weapon() != null, not _gear.is_in_both_hands())
	elif _blend_dur > 0.0 and _plays(_action, &"idle"):
		_gait.clear_floor(_rig)
	else:
		_gait.deactivate()


func _step_bank(delta: float, yaw_rate: float, speed: float) -> void:
	var target := clampf(yaw_rate * speed * BANK_GAIN, -BANK_MAX, BANK_MAX)
	_bank = lerpf(_bank, target, 1.0 - exp(-delta * BANK_RESPONSE))
	if absf(_bank) < BANK_REST and absf(target) < BANK_REST:
		_bank = 0.0
	_turn_gaze = lerpf(_turn_gaze, target, 1.0 - exp(-delta * GAZE_RESPONSE))


func _step_living(delta: float) -> void:
	_layer_time += delta
	var allowed := Rig.follows_blinks(_mien()) and Rig.clip_blinks(_throw_clip())
	_blink_closure = _blink.advance(delta, allowed)


## The face it goes about with: one that keeps low is in earnest unless it feels something else.
func _mien() -> String:
	return "earnest" if _posture.low >= 0.5 and expression == "neutral" else expression


func _throw_clip() -> String:
	return ROLES[&"throw"] if _throw_pending or (not _oneshot.is_empty() and _pick.is_empty()) else ""


## Face, then the turn lean and the look into the turn.
func _apply_layers() -> void:
	_face.update(_mien(), _rig.bone_index.has("eyes_happy"), _layer_time, false, false, false)
	_face.blink = 0.0 if not Rig.clip_blinks(_throw_clip()) else _blink_closure
	_shown_blink = _face.blink
	_rig.set_expression(_mien(), false, _face)
	if _bank == 0.0:
		return
	var rotations := {}
	for bone: String in BANK_BONES:
		var lean := Vector2(_bank * BANK_BONES[bone], 0.0)
		rotations[bone] = _lean_rotation(lean)
	var lead := clampf(_turn_gaze * TURN_LOOK_GAIN, -TURN_LOOK_MAX, TURN_LOOK_MAX)
	for bone: String in LOOK_BONES:
		var prior: Quaternion = rotations.get(bone, Quaternion.IDENTITY)
		rotations[bone] = Quaternion(Vector3.UP, lead * LOOK_BONES[bone]) * prior
	_rig.pose.rotate_model_space(rotations, PackedStringArray())


## Has the chest and the head, and with the chest what the hands hold, turn ahead of the body.
func _look_ahead() -> void:
	if absf(_ahead) <= 0.001:
		return
	var turns := {}
	var looks := _looks()
	for bone: String in looks:
		turns[bone] = Quaternion(Vector3.UP, looks[bone])
	_rig.pose.rotate_model_space(turns, PackedStringArray())


## How far each part is turned ahead of the one below it [rad].
func _looks() -> Dictionary:
	var chest: float = AHEAD.chest * (AHEAD_IN_BOTH if _gear.is_in_both_hands() else 1.0)
	return {"chest": _ahead * chest, "head": _ahead * (AHEAD.chest + AHEAD.head - chest)}


## Has the upper body posed so far lean with its change of speed.
func _lean_over() -> void:
	_upright = _rig.pose.capture_displayed_pose()
	if lean == Vector3.ZERO:
		return
	var way := _rig.global_basis.orthonormalized().inverse() * lean
	var turns := {}
	for bone: String in LEAN_BONES:
		turns[bone] = _lean_rotation(Vector2(way.x, way.z) * float(LEAN_BONES[bone]))
	_rig.pose.rotate_model_space(turns, PackedStringArray())


## Has the body posed so far give way to the blows it took, over the feet as they stand.
func _give_way(down: float) -> void:
	if struck == null:
		return
	var into := _rig.global_basis.orthonormalized().inverse()
	var turns := {}
	var press := into * struck.press(PRESSED)
	for bone: String in STRUCK_PRESS:
		turns[bone] = _lean_rotation(-Vector2(press.x, press.z) * float(STRUCK_PRESS[bone]))
	var course := struck.course(STRUCK, into)
	if course.is_empty():
		_rig.pose.rotate_model_space(turns, PackedStringArray())
		_lay_hem()
		return
	var bones := _rig.bone_index
	var sk := _rig.skeleton
	var to_skeleton := RigPose.transform_under(sk, _rig).basis.orthonormalized().inverse()
	var up := to_skeleton * Vector3.UP
	var legs: Array[PackedInt32Array] = []
	var feet: Array[Transform3D] = []
	for leg: Array in LEGS:
		legs.append(PackedInt32Array(leg.map(func(bone: String) -> int: return bones[bone])))
		feet.append(sk.get_bone_global_pose(legs[-1][2]))
	var knees := LegReach.knees(sk, legs, up)
	var most := LegReach.BOWS
	var clear := KNEE_CLEAR
	if _action == _gear.attack_clip():
		# What a lunge has the body down already it does not come down once more: a leg stretched out would
		# be laid into the ground.
		most -= 2.0 * maxf((sk.get_bone_global_rest(bones.pelvis).origin - sk.get_bone_global_pose(bones.pelvis).origin).dot(up), 0.0)
		clear = KNEE_CLEAR_BLOW
	var level := lerpf(1.0, STRUCK_LOW.shift, down)
	_move_pelvis(to_skeleton * ((course.shift as Vector3) * Vector3(level, lerpf(1.0, STRUCK_LOW.sink, down), level)))
	var both := _gear.is_in_both_hands()
	for bone: String in course.turns:
		# Two arms that hold one thing go with the chest as they are.
		if both and bone in ["arm_l_up", "arm_r_up"]:
			continue
		var turned := StruckSway.turned(course.turns[bone] * lerpf(1.0, STRUCK_LOW.turns, down))
		turns[bone] = (turns.get(bone, Quaternion.IDENTITY) as Quaternion) * turned
	_rig.pose.rotate_model_space(turns, PackedStringArray())
	var flare := Quaternion(Vector3.BACK, 0.0 if both else STRUCK_FLARE * float(course.swung))
	_rig.pose.rotate_model_space({"arm_r_up": flare, "hand_r": flare.inverse()}, PackedStringArray())
	var highs: Array[float] = []
	for i in feet.size():
		# Standing, the joint of a foot is as high as at rest.
		var high := (feet[i].origin - sk.get_bone_global_rest(legs[i][2]).origin).dot(up)
		feet[i] = LegReach.kept(feet[i], sk.get_bone_global_pose(legs[i][2]), high)
		highs.append(high)
	if _action == _gear.attack_clip():
		for leg in legs:
			most = minf(most, sk.get_bone_global_pose(leg[0]).origin.dot(up) - HIP_CLEAR_BLOW)
		_move_pelvis(-up * minf(most, 0.0))
	var stood: Array[Transform3D] = feet.duplicate()
	_move_pelvis(-up * LegReach.stretch(sk, legs, feet, up, maxf(most, LegReach.LEAST)))
	if _stance != null:
		for i in feet.size():
			feet[i].origin += up * maxf(Gait.dragged(feet[i].origin.distance_to(stood[i].origin)) - maxf(highs[i], 0.0), 0.0)
			_stance.take(i, _rig_xf * feet[i])
	var ahead := to_skeleton * Vector3.BACK
	if _action == _gear.attack_clip():
		# In a blow the knees go with the hips (attack_pose.gd).
		ahead = (sk.get_bone_global_pose(bones.pelvis).basis * sk.get_bone_global_rest(bones.pelvis).basis.inverse() * ahead).slide(up).normalized()
	LegReach.stand(_rig.pose, sk, legs, feet, ahead, up, knees, clear, _move_pelvis, LegReach.KNEE)
	_raise_arms(to_skeleton)
	_lay_hem()


## One struck in the lunge of its own blow has its arms low already: one that would go into the
## ground, or what its hand holds, comes up from the shoulder.
func _raise_arms(to_skeleton: Basis) -> void:
	var sk := _rig.skeleton
	var up := to_skeleton * Vector3.UP
	var hulls := _hulls()
	for arm: Array in ARMS:
		for attempt in ARM_PASSES:
			var low := _lowest(PackedStringArray(arm), hulls, up)
			if low.dot(up) >= 0.0:
				break
			var reach := low - sk.get_bone_global_pose(_rig.bone_index[arm[0]]).origin
			var high := reach.dot(up)
			var turn := asin(clampf((high - low.dot(up)) / reach.length(), -1.0, 1.0)) - asin(clampf(high / reach.length(), -1.0, 1.0))
			_rig.pose.rotate_model_space({arm[0]: Quaternion((to_skeleton.inverse() * reach.cross(up)).normalized(), turn)}, PackedStringArray())


## The corners of what each bone carries, of what is in the hand too.
func _hulls() -> Dictionary:
	var out := {}
	for part in FallShape.measure(_rig.skeleton).parts:
		out[part.name] = part.hull
	var held := _gear.held()
	if held != null:
		var hand := _rig.skeleton.get_bone_name(held.bone)
		var all: PackedVector3Array = out[hand].duplicate()
		for corner in 8:
			all.append(held.place * held.box.get_endpoint(corner))
		out[hand] = all
	return out


## The lowest corner of what `bones` carry.
func _lowest(bones: PackedStringArray, hulls: Dictionary, up: Vector3) -> Vector3:
	var out := Vector3.INF
	for bone in bones:
		var pose := _rig.skeleton.get_bone_global_pose(_rig.bone_index[bone])
		for corner: Vector3 in hulls[bone]:
			var at := pose * corner
			if not out.is_finite() or at.dot(up) < out.dot(up):
				out = at
	return out


## A cloak the body leans back into the ground folds outwards at its last joint and lies on it.
func _lay_hem() -> void:
	var fold := _rig.skeleton.get_bone_global_pose(_rig.bone_index.cape_1)
	fold = RigPose.transform_under(_rig.skeleton, _rig) * fold
	# It folds about its own width, which goes round with the chest.
	var wide := Vector3(fold.basis.x.x, 0.0, fold.basis.x.z).normalized()
	var out := wide.cross(Vector3.UP)
	var turn := 0.0
	var room := fold.origin.y
	# Folding one corner out may bring another down.
	for attempt in HEM.size():
		for corner in HEM:
			for side: float in [-1.0, 1.0]:
				var hem := fold.basis * (corner * Vector3(side, 1.0, 1.0))
				var hangs := Vector2(-hem.y, -hem.dot(out)).rotated(turn)
				if hangs.x > room:
					turn += acos(clampf(room / hangs.length(), -1.0, 1.0)) - hangs.angle()
	if turn > 0.0:
		_rig.pose.rotate_model_space({"cape_1": Quaternion(wide, turn)}, PackedStringArray())


func _move_pelvis(by: Vector3) -> void:
	var sk := _rig.skeleton
	var pelvis: int = _rig.bone_index.pelvis
	var parent := sk.get_bone_parent(pelvis)
	var under := sk.get_bone_global_pose(parent).basis.inverse() if parent >= 0 else Basis.IDENTITY
	_rig.pose.remember_pre_layer(pelvis)
	sk.set_bone_pose_position(pelvis, sk.get_bone_pose_position(pelvis) + under * by)


static func _lean_rotation(lean: Vector2) -> Quaternion:
	var angle := lean.length()
	if angle < 0.000001:
		return Quaternion.IDENTITY
	return Quaternion(Vector3(lean.y, 0.0, -lean.x) / angle, angle)


## A combat observation owns the whole pose; what is worn still comes from wear(). It can be
## sampled directly after a load or while paused, without advancing a clip.
## `fall` is {run, seconds} of the fall fall_by() began, or {pending} in the frame the blow that
## felled the body is still to be told; without one, as when nobody struck it, the body sinks down.
func present_combat(state: Dictionary, progress: float, reset: bool, fall := {}, real_delta := 0.0) -> bool:
	var phase: String = state.get("phase", "idle")
	var delta := 0.0 if paused else maxf(real_delta, 0.0) * time_scale
	if delta > 0.0:
		var combat_moved := position - _last_position
		combat_moved.y = 0.0
		_step_cam_ground(delta, combat_moved.length())
	if phase == "fallen" and not fall.is_empty():
		if reset:
			_reset_low()
		else:
			_step_low(delta)
		_shown_low = 0.0
		_shown_trail = 0.0
		_shown_hold = Crouch.Hold.uniform(0.0)
		if fall.has("run"):
			_in_combat = true
			_action = ""
			var pose: Fall.Pose = fall.run.pose_at(fall.seconds)
			var share := smoothstep(0.0, FALL_PASSES, fall.seconds)
			fall.run.put(_rig.skeleton, pose, _held, share)
			if _gear.weapon() != null:
				_gear.hang(fall.run.held_clear(_rig.skeleton, pose, _held, share) * Transform3D(_lies_left.slerp(Quaternion.IDENTITY, share)))
			_rig.set_expression("ko")
			_rig.sync_attachments()
		return true
	var acting := phase in ["windup", "strike", "recover", "hurt", "fallen"]
	if reset or not _goes_on(state, phase):
		_blow_look = _look
	_gear.show(_shown_look())
	var clip := _gear.attack_clip()
	if not acting and not _in_combat and not reset:
		return false
	if reset:
		_reset_low()
	elif acting:
		# Start from the posture and lag actually drawn when combat cuts short a blend or a blow.
		if not _in_combat or (phase == "hurt" and _action != "" and not _plays(_action, &"idle")):
			_posture.sync(_shown_low, _shown_trail)
			_gait.crouch = _posture.low
		_step_low(delta)
	var was_in_combat := _in_combat
	var prev_hips_rel := _rig_xf.basis * _rig.skeleton.get_bone_global_pose(_rig.bone_index.pelvis).origin
	var hips_carry := _hips_carry
	if acting and not _in_combat:
		# Kept for as long as the same things are worn, so that no blow has to wait for it.
		FallShape.measure(_rig.skeleton)
	_in_combat = acting
	var stands := _stance
	var seconds := _seconds
	if off == null or is_nan(seconds) or phase == "fallen":
		stands = null
	elif stands == null and acting and not reset:
		# A kneel and a turn to a thing are only shown: it fights from where the world has it stand.
		_rig_xf.basis = Basis(Vector3.UP, -_aside) * _rig_xf.basis
		stands = Gait.Stance.new(_gait.legs, _standing_feet(), _rig_xf, seconds)
	# One whom the world turns is shown as far round as where it stands is.
	var facing: float = state.get("heading", _heading) if off == null else _heading
	if _follow_blow(state, phase, reset, facing) and not acting:
		return false
	teleport(position, facing)
	_seconds = seconds
	_stance = stands
	_hips_carry = Vector3.ZERO if reset or not acting or phase == "fallen" else hips_carry * exp(-delta / Gait.PACE_TIME)
	_rig_xf = RigPose.transform_under(_rig, null)
	_gait.cancel_transfer()
	_gait.deactivate()
	_move_hold = 0.0
	_blend_from.clear()
	_blend_dur = 0.0
	_phase_rate = 0.0
	var at := 0.0
	# How far a body in pain has let go of the blow it was in.
	var let_go := 0.0 if phase in BLOW else 1.0
	var face := "focused"
	match phase:
		"windup", "strike", "recover":
			at = _blow_seconds(clip, phase, progress)
		"fallen":
			clip = "Death_Collapse"
			face = "ko"
			at = progress * _rig.action_length(clip, false)
		_:
			clip = ROLES[&"idle"]
			face = "pain" if phase == "hurt" else _mien()
	var down := _combat_low(phase, progress)
	var uses_clock := not phase in BLOW and phase != "fallen"
	_shown_low = down
	_shown_trail = _posture.trail if uses_clock else down
	_shown_hold = (
		Crouch.Hold.from_sample(Crouch.sample(_posture, _gear.heft().heft()))
		if uses_clock
		else Crouch.Hold.uniform(down)
	)
	_action = LOW[&"idle"] if clip == ROLES[&"idle"] and down >= 0.5 else clip
	if phase in BLOW:
		_phase = at
		_stand_ready(down)
		_blow.low = _posture.low
		_blow.show(phase, progress)
		_apart_left = _gear.apart
		_lay_hem()
		_rig.pose.take_as_shown()
	else:
		_phase = _rise_into(clip, at, down, 0.0 if reset else _idle_phase, false, false, uses_clock)
		if not was_in_combat and not reset and phase == "hurt" and down > 0.0:
			var prev_hips := _rig_xf.basis.inverse() * prev_hips_rel
			_hips_carry = prev_hips - _rig.skeleton.get_bone_global_pose(_rig.bone_index.pelvis).origin
		if down > 0.0 and _hips_carry.length_squared() > 0.000001:
			_move_pelvis(_hips_carry * down)
		_gear.lies = _lies_left.slerp(Quaternion.IDENTITY, let_go)
		if phase != "fallen":
			RestHold.apply(_rig, _gear, 1.0, null, _shown_hold)
		if phase == "hurt" and not _blow_left.is_empty():
			let_go = smoothstep(0.0, LETS_GO, progress)
			_rig.pose.blend_from(_blow_left, let_go)
			_gear.apart = lerpf(_apart_left, _gear.apart, let_go)
			_gear.lies = _lies_left.slerp(_gear.lies, let_go)
	if _stance == null and acting and off != null and not is_nan(seconds) and phase != "fallen":
		_stance = Gait.Stance.new(_gait.legs, _drawn_feet(), _rig_xf, seconds)
	if _stance != null:
		_step_round(state, progress, down)
		if phase in BLOW:
			_lay_hem()
	_lean_over()
	_give_way(down)
	_on_haft = float(phase != "fallen" and _gear.is_in_both_hands())
	if _on_haft > 0.0 and (struck != null or (phase == "hurt" and not _blow_left.is_empty())):
		_hold_haft(1.0)
	if struck != null and struck.is_in_pain() and phase != "fallen":
		face = "pain"
	_rig.set_expression(face)
	_rig.sync_attachments()
	return acting


## Keeps to the blow the world tells of, before the body is turned to it: takes up a new one from the
## pose shown, and remembers that of one it leaves. The body will be shown `facing` there. Whether it leaves
## one now.
func _follow_blow(state: Dictionary, phase: String, reset: bool, facing: float) -> bool:
	if reset:
		_blow_shown = {}
		_last_move = ""
	var was := _blow_shown
	if not phase in BLOW:
		if not was.is_empty():
			_blow_left = _rig.pose.capture_displayed_pose()
			_lies_left = _gear.lies
		elif phase != "hurt":
			_blow_left = {}
		_blow_shown = {}
		return not was.is_empty()
	var goes_on := _goes_on(state, phase)
	_blow_shown = _told(state, phase)
	if goes_on:
		return false
	var next := AttackPose.new(_rig, _gear)
	var found: AttackBeat.Stance = null
	# One whom the world turns stands where that has it, however it shows, and still has the rest to go.
	var stood := _shown_yaw if off == null else _shown_yaw - _aside
	if phase == "windup" and not reset and _action != "":
		found = _upright_stance(next, was.is_empty(), angle_difference(facing, stood))
	var turns := angle_difference(stood, facing) + (float(off) if off != null else 0.0)
	next.low = _posture.low
	next.begin(_next_move(turns), found, _stand_ready)
	_blow = next
	_last_move = next.move
	return false


## Whether the world tells of the blow that is shown already.
func _goes_on(state: Dictionary, phase: String) -> bool:
	return phase in BLOW and not _blow_shown.is_empty() and (phase != "windup" or _blow_shown == _told(state, phase))


static func _told(state: Dictionary, phase: String) -> Dictionary:
	return {"phase": phase, "tick": state.get("phase_start_tick", -1)}


## The stance a new blow is found in.
func _upright_stance(blow: AttackPose, walks: bool, turned: float) -> AttackBeat.Stance:
	if _upright.is_empty():
		return blow.taken(turned)
	var shown: Dictionary = _rig.pose.snapshot()
	if _only_kneels():
		_stand_ready()
		_rise_into(ROLES[&"idle"], _idle_phase, _posture.low, _idle_phase, true, true, true)
		RestHold.apply(_rig, _gear, 1.0, null, Crouch.Hold.uniform(_posture.low))
		_rig.fit_free_arms(not _gear.is_in_both_hands(), _gear.weapon() == null)
	else:
		_rig.pose.restore({"shown": _upright, "pre_layer": {}})
	if not walks:
		_gear.apart = _apart_left
	var out := blow.taken(turned)
	out.sets = 1.0 if _gear.is_in_both_hands() else float(not walks)
	_rig.pose.restore(shown)
	return out


func _next_move(turns: float) -> String:
	var among := AttackBeat.moves(_gear.parts, _gear.is_in_both_hands())
	if _last_move in among:
		return AttackBeat.next(_last_move, among)
	return AttackBeat.first(_gear.parts, _gear.heft(), _gear.is_in_both_hands(), turns)


## The body as it stands ready with what is in its hands, so far `down` to its low stand.
func _stand_ready(down := 0.0) -> void:
	_gear.apart = _gear.default_apart()
	_gear.lies = Quaternion.IDENTITY
	_rise_into(ROLES[&"idle"], 0.0, down)
	RestHold.apply(_rig, _gear, 1.0, null, Crouch.Hold.uniform(down))
	RestHold.hang_shoulders(_rig, down)


## Where v1's clip of this blow would be [s]: what tells its sounds and its reader how far it is.
func _blow_seconds(clip: String, phase: String, progress: float) -> float:
	var duration := _rig.action_length(clip, false)
	var marks := {}
	for event: Dictionary in _meta.events(clip, duration):
		marks[event.name] = event.t
	var release: float = marks.get("emit_stop", marks.contact)
	match phase:
		"windup":
			return marks.contact * progress
		"strike":
			return lerpf(marks.contact, release, progress)
	return lerpf(release, duration, progress)


## How low the body is during a combat phase: a blow lifts whatever crouch is under way, and a
## collapse does not crouch.
func _combat_low(phase: String, progress: float) -> float:
	if phase == "fallen":
		return 0.0
	if phase in RISES:
		return _posture.low * (1.0 - _risen(phase, progress))
	return _posture.low


## How far it is up from its low stand for a blow of its own.
func _risen(phase: String, progress: float) -> float:
	var span: Vector2 = RISES[phase]
	return clampf(inverse_lerp(span.x, span.y, progress), 0.0, 1.0)


## Poses the body at `at` seconds of `clip`, or between its upright and low stands: over the live
## posture clock when `live`, or at static depth `down` otherwise, without disturbing `_gait`.
func _rise_into(
	clip: String, at: float, down: float, low_phase := 0.0, looping := false, relax := false, live := false
) -> float:
	var shown := 0.0
	if (live and _posture.settled_upright()) or (not live and down <= 0.0):
		shown = _seek(clip, at, looping)
		if relax:
			_rig.relax_arms(clip, true, _gear.weapon() == null)
	elif ((live and _posture.settled_low()) or (not live and down >= 1.0)) and clip == ROLES[&"idle"]:
		shown = _seek(LOW[&"idle"], low_phase, true)
	else:
		_seek(LOW[&"idle"], low_phase, true)
		var low_pose := Crouch.snapshot_pose(_rig)
		shown = _seek(clip, at, looping)
		if relax:
			_rig.relax_arms(clip, true, _gear.weapon() == null)
		var up_pose := Crouch.snapshot_pose(_rig)
		var s := Crouch.sample(_posture, _gear.heft().heft(), NAN if live else down)
		Crouch.between(_rig, _gait.legs, up_pose, low_pose, s, _gait.reach)
	if clip == ROLES[&"idle"]:
		Crouch.keep_weapon_clear(_rig, _gear)
	return shown


## In how many seconds the blow comes down. The state counts in the world's ticks.
func _blow_due(state: Dictionary, progress: float) -> float:
	var start: float = state.get("phase_start_tick", 0)
	var left: float = (state.get("phase_end_tick", 0) - start) * (1.0 - progress)
	return left * _seconds / maxf(state.get("phase_end_tick", 0) - left, 1.0)


## As they are drawn, or in a kneel and as it gets up from one as they would be had it stood on.
func _standing_feet() -> Array[Transform3D]:
	if not _only_kneels():
		return _drawn_feet()
	var out: Array[Transform3D] = []
	var stand := _feet_at(ROLES[&"idle"], _idle_phase)
	if _posture.low > 0.0:
		var low := _ready_feet(1.0)
		for i in stand.size():
			stand[i] = stand[i].interpolate_with(low[i], _posture.low)
	for foot in stand:
		out.append(_rig_xf * foot)
	return out


## Whether it is shown in a kneel, a reach or getting up from one, which the world knows nothing of.
func _only_kneels() -> bool:
	var from: String = _blend_from.get("clip", "") if _plays(_action, &"idle") else _action
	return from in [PICK_CLIP, REACH_CLIP]


func _drawn_feet() -> Array[Transform3D]:
	var out: Array[Transform3D] = []
	for leg: Gait.Leg in _gait.legs:
		out.append(_rig_xf * _rig.skeleton.get_bone_global_pose(leg.foot))
	return out


func _ready_feet(down: float) -> Array[Transform3D]:
	if _ready.is_empty():
		_ready.assign(_feet_at(ROLES[&"idle"], 0.0))
	if down <= 0.0:
		return _ready
	if _ready_low.is_empty():
		_ready_low.assign(_feet_at(LOW[&"idle"], 0.0))
	if down >= 1.0:
		return _ready_low
	var out: Array[Transform3D] = []
	for i in _ready.size():
		out.append(_ready[i].interpolate_with(_ready_low[i], down))
	return out


## Has the body as posed stand on its feet, which step round to where they stand once it points where
## it turns, and out with a blow. Nothing but the legs changes, unless they do not reach.
func _step_round(state: Dictionary, progress: float, down: float) -> void:
	var sk := _rig.skeleton
	var rest := _ready_feet(down)
	var phase: String = state.get("phase", "idle")
	var leads := -1
	var out: Variant = null
	if phase in BLOW:
		leads = _blow.front()
		# It goes back when the pose does, and not out again after that.
		if phase != "recover" or _stance.out and progress < _blow.back():
			out = _ready[leads].translated(_blow.lunge())
	_stance.out = out != null
	_stance.step(_seconds, _rig_xf, off if off != null else 0.0, rest, leads, out,
			_blow_due(state, progress) if phase == "windup" else 0.0)
	var legs: Array[PackedInt32Array] = []
	var feet: Array[Transform3D] = []
	for i in _gait.legs.size():
		var leg: Gait.Leg = _gait.legs[i]
		legs.append(PackedInt32Array([leg.thigh, leg.shin, leg.foot]))
		feet.append(_rig_xf.affine_inverse() * _stance.feet[i].at)
	if phase in BLOW:
		_blow.rise()
	_move_pelvis(Vector3.DOWN * _gait.short(sk, feet))
	for i in feet.size():
		_stance.take(i, _rig_xf * feet[i])
	if phase in BLOW:
		_blow.stand_on(feet)
		if down > 0.0:
			# The legs it is found on had the room they need.
			var shares: Array[float] = []
			shares.resize(_gait.legs.size())
			shares.fill(down * (_blow.found_left(progress) if phase == "windup" else 1.0))
			Crouch.spare(_rig, _gait.legs, shares)
		return
	for i in feet.size():
		# The knee goes half as far round as the foot below it, and outwards as the body goes low.
		var round := _gait.legs[i].ankle_rest.basis.x.signed_angle_to(feet[i].basis.x, Vector3.UP)
		var knee := Vector3.BACK.lerp(Crouch.knee_way(_gait.legs[i].ankle_rest), down)
		LegReach.bend(_rig.pose, sk, legs[i], feet[i], knee.rotated(Vector3.UP, round * 0.5))
	if down > 0.0:
		Crouch.spare(_rig, _gait.legs, Crouch.spare_shares(_gait.legs.size(), down))


## Where `clip` has the feet at `at`, in the body's own frame. The pose shown is left as it was.
func _feet_at(clip: String, at: float) -> Array[Transform3D]:
	var kept: Dictionary = _rig.pose.snapshot()
	_seek(clip, at, false)
	var out: Array[Transform3D] = []
	for leg: Gait.Leg in _gait.legs:
		out.append(_rig.skeleton.get_bone_global_pose(leg.foot))
	_rig.pose.restore(kept)
	return out


## How its attack lands, in the body's own frame (+Z ahead): with `struck_with` whole, whatever the
## hand shows by now, or with what the hand shows where that is empty. The pose shown is left as
## it was.
func own_blow(struck_with := "") -> Dictionary:
	_gear.show(_shown_look())
	var look := _shown_look().duplicate()
	if struck_with != "":
		look.hand = struck_with
		look.erase("hand" + WornLook.BROKEN)
	var move := "" if _blow_shown.is_empty() else _blow.move
	var key := "%s %s %s" % [look.get("hand", ""), look.has("hand" + WornLook.BROKEN), move]
	if not _own_blows.has(key):
		var kept_lies := _gear.lies
		var kept_apart := _gear.apart
		_gear.show(look)
		var kept: Dictionary = _rig.pose.snapshot()
		var clip := _gear.attack_clip()
		var contact := _blow_seconds(clip, "windup", 1.0)
		if not move in AttackBeat.moves(_gear.parts, _gear.is_in_both_hands()):
			move = AttackBeat.first(_gear.parts, _gear.heft(), _gear.is_in_both_hands())
		var blow := AttackPose.new(_rig, _gear)
		blow.begin(move, null, _stand_ready)
		var lands: Dictionary = Blow.measure(func(at: float) -> void:
				_stand_ready()
				blow.show("windup", at / contact)
				_rig.sync_attachments(),
			_striking_end, contact)
		# It goes the way it looks and drives a body as hard as v1's clip does: a keener look is no harder blow.
		_gear.lies = Quaternion.IDENTITY
		lands.speed = Blow.measure(func(at: float) -> void:
				_rig.seek_action(clip, at, false)
				_rig.sync_attachments(),
			_striking_end, contact).speed
		_own_blows[key] = lands
		_rig.pose.restore(kept)
		_gear.show(_shown_look())
		_gear.apart = kept_apart
		_gear.lies = kept_lies
		_rig.sync_attachments()
	return _own_blows[key]


## Where the weapon strikes, or the fist with nothing in hand, in the body's own frame.
func _striking_end() -> Vector3:
	var into := _rig.global_transform.affine_inverse()
	var held := _gear.weapon()
	if held == null:
		return into * _rig.skeleton.global_transform * _rig.skeleton.get_bone_global_pose(_rig.bone_index.hand_r).origin
	var box := held.mesh.get_aabb()
	return into * held.global_transform * Vector3(box.get_center().x, box.end.y - WEAPON_INSET, box.get_center().z)


## Begins the fall the blow drives the body into. It falls from where it stands ready, whatever
## it was doing, so that a blow alike has it lie alike; what it was doing passes into the fall
## as it is shown. `heading` is the way the world has it face.
func fall_by(blow: Blow, ground: FallGround, heading: float) -> FallRun:
	# It lies there with what it has by now, whatever its last blow was dealt with.
	_blow_look = _look
	_gear.show(_look)
	var pose: Dictionary = _rig.pose.capture_displayed_pose()
	var stood := RigPose.transform_under(_rig.skeleton, self)
	teleport(position, heading)
	_rig.seek_action(ROLES[&"idle"], 0.0)
	_lies_left = _gear.lies
	_gear.lies = Quaternion.IDENTITY
	var fall := Fall.new(_rig.skeleton, RigPose.transform_under(_rig.skeleton, self), blow, ground,
			Vector3(0.0, Fall.ROOM, 0.0), 0, _gear.held())
	_held = fall.shown(pose, stood)
	return FallRun.new(fall)
