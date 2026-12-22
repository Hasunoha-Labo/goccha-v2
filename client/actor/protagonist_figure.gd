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

## A footstep's sole touched the ground: &"foot_l" or &"foot_r".
signal footstep(foot: StringName)
## A throw marker was reached: &"telegraph_hold", &"emit_start", &"contact"
## (the release), &"emit_stop" or &"cancel_open".
signal throw_marker(marker: StringName)
## The throw finished (true) or was cut short by moving after cancel_open (false).
signal throw_ended(completed: bool)

const CombatGear := preload("res://actor/combat_gear.gd")
const WornLook := preload("res://actor/worn_look.gd")
const Rig := preload("res://actor/rig.gd")
const MotionMeta := preload("res://actor/motion_meta.gd")
const Gait := preload("res://actor/gait.gd")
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
const ROLES := {&"idle": "Idle_Ready", &"move": "Run_Forward", &"throw": "Attack_Throw"}
## Picking something up off the ground (#136): the kneel, and the reach the game adds over it.
const PICK_CLIP := "Interact_Stow"
## How fast the clip plays; v1 played its pickup at this rate (voxel_ground_item.gd @ 97d5acbc).
const PICK_RATE := 2.6
## Something lying higher than this share of the shoulder's height is not knelt for.
const PICK_KNEEL_BELOW := 0.45
## The walk that brought the body here may still be ending when the world takes the thing:
## the kneel waits this long for the feet to stop, then leaves the thing to its caller [s].
const PICK_SETTLE := 0.3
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
const DRAW_END := 0.61
const SWING_START := 0.74
const DRIVE_BONE := "chest"
const DRIVE_PITCH_DEG := 11.0
const BANK_BONES := {"chest": 0.8, "head": 0.4}
const LOOK_BONES := {"chest": 0.25, "head": 0.75}

const BLEND_TO_MOVE := 0.10
const BLEND_TO_IDLE := 0.18
const BLEND_OTHER := 0.15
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
## How much of the blows it takes each part gives way to (struck_sway.gd). What hangs from the
## chest gives some of its lean back, so that the cloak falls behind the body instead of swinging
## at the striker and the arms keep their guard.
const STRUCK := {
	"shift": 0.13, "sink": 0.12, "omega": 13.0, "zeta": 0.62,
	"lean": {"pelvis": 0.17, "chest": 0.46}, "twist": {"pelvis": 0.15, "chest": 0.4}, "whip": {"head": 0.47},
	"trail": {"cape_0": 0.25, "cape_1": 0.6, "arm_l_up": 0.7, "arm_r_up": 0.8},
}
const LEGS := [["leg_l", "shin_l", "foot_l"], ["leg_r", "shin_r", "foot_r"]]
const ARMS := [["arm_l_up", "arm_l_lo", "hand_l"], ["arm_r_up", "arm_r_lo", "hand_r"]]
## How near to the ground a blow may bring a knee: its shin lies flat on it then [m].
const KNEE_CLEAR := 0.045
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

## The blows it still gives way to, or null.
var struck: StruckSway

var _gear: CombatGear
var _look: Dictionary = WornLook.EMPTY.duplicate()
var _in_combat := false
var _rig: Rig
var _meta: RefCounted
var _gait: Gait
var _blink: BlinkClock
var _face := FaceMotion.new()
var _desync := 0.0

var _heading := 0.0
var _shown_yaw := 0.0
var _intent := false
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
## Per attack clip and weapon, how it lands (fall_blow.gd measure).
var _own_blows := {}
var _step_period := 0.0
var _step_markers: Array[Dictionary] = []
var _pending_step := -1


func _init() -> void:
	_meta = MotionMeta.open(BODY_META)
	_rig = Rig.new()
	_rig.name = "Body"
	add_child(_rig)
	_rig.build(load(BODY_SCENE), _meta)
	var refused: String = _rig.add_clips(MotionMeta.read(BODY_CLIPS))
	assert(refused == "", "%s: %s" % [BODY_CLIPS, refused])
	_gear = CombatGear.new(_rig)
	_gear.show(_look)
	var move: String = ROLES[&"move"]
	_gait = Gait.new(_rig, move, _meta.stride_cycles(move))
	_blink = BlinkClock.new(actor_id)
	_desync = fposmod(float(actor_id) * 0.6180339887, 1.0)
	_begin_transition(ROLES[&"idle"], false)
	_evaluate_pose(ROLES[&"idle"], 0.0, true, 0.0)
	_apply_layers()
	_rig.sync_attachments()


func _process(delta: float) -> void:
	if auto_advance:
		advance(delta)


## Where the protagonist stands now (ground height included) and which way it
## faces. `intent` says movement is still wanted this frame although the
## position did not change, which keeps a stuttering run from dropping to idle.
func place(at: Vector3, heading: float, intent: bool = false) -> void:
	position = at
	_heading = heading
	_intent = intent


## Moves the figure without walking there (spawn, warp, zone change).
func teleport(at: Vector3, heading: float) -> void:
	place(at, heading)
	_end_pick(false)
	_face_hold = null
	_last_position = at
	# The last stance and any step into idle are anchored in the old world.
	_gait.cancel_transfer()
	_gait.deactivate()
	_move_hold = 0.0
	_shown_yaw = heading
	_rig.rotation = Vector3(0.0, heading, 0.0)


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
	var away := item.global_position - global_position
	away.y = 0.0
	if away.length() > PICK_FACE_MIN:
		_face_hold = atan2(away.x, away.z) - deg_to_rad(PICK_ASIDE)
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
	var away: Vector3 = grip.call() - global_position
	away.y = 0.0
	if away.length() > PICK_FACE_MIN:
		_face_hold = atan2(away.x, away.z)
	return true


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


func clip_for(role: StringName) -> String:
	return ROLES[role]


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


## The look shown now; a key without a model reads as empty.
func worn() -> Dictionary:
	return _gear.look.duplicate()


## What the figure shows now: clip name, phase (clip seconds into its play
## window), whether it runs, throws or picks up, the eyelid blink closure, the measured
## ground speed and step length, the heading shown and the position.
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
	var distance := moved.length()
	var prev_yaw := _shown_yaw
	if _pick.is_empty() and (distance > MOVE_DIST_EPSILON or _intent):
		_face_hold = null
	var heading: float = _heading if _face_hold == null else float(_face_hold)
	_shown_yaw = lerp_angle(prev_yaw, heading, 1.0 - exp(-delta * YAW_RESPONSE))
	var yaw_rate := angle_difference(prev_yaw, _shown_yaw) / delta
	_rig.rotation = Vector3(0.0, _shown_yaw, 0.0)
	_rig_xf = RigPose.transform_under(_rig, null)
	var moving_now := distance > MOVE_DIST_EPSILON or _intent
	if distance > MOVE_DIST_EPSILON:
		_move_hold = MOVE_HOLD_SECONDS
	elif _intent:
		_move_hold = maxf(0.0, _move_hold - delta)
	else:
		_move_hold = 0.0
	_step_bank(delta, yaw_rate, distance / delta)
	_step_living(delta)
	var crossed: Array[Dictionary] = []
	var acting := _step_action(delta, moving_now, crossed)
	var posed := acting or _step_locomotion(delta, distance)
	if posed:
		_apply_layers()
		_apply_gait()
		if not acting:
			_rig.fit_free_arms(true, _gear.weapon() == null)
		elif _pick.get("started", false):
			_pick.apply.call()
		_give_way()
		if struck != null and struck.is_in_pain():
			_rig.set_expression("pain")
		_rig.sync_attachments()
		if _pending_step >= 0:
			var foot: String = _step_markers[_pending_step].socket
			_pending_step = -1
			footstep.emit(StringName(foot))
	for event: Dictionary in crossed:
		throw_marker.emit(StringName(event.name))
	if _oneshot.has("ended"):
		var completed: bool = _oneshot.ended
		_oneshot = {}
		throw_ended.emit(completed)


func _step_action(delta: float, moving_now: bool, crossed: Array[Dictionary]) -> bool:
	if not _pick.is_empty():
		return _step_pick(delta, moving_now)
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


## The pickup's clip: it waits for the walk that brought the body here to end, plays, and
## gives way at once to any step, since the body is moved by the world whatever it shows.
func _step_pick(delta: float, moving_now: bool) -> bool:
	if not _pick.started:
		_pick.wait -= delta
		if _intent or (moving_now and _pick.wait <= 0.0):
			_end_pick(false)
			return false
		if moving_now:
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


## Two-bone reach of an arm to `target` (skeleton space), as far as `weight` says; `side` is 1
## for the right arm and -1 for the left. Returns where the palm ended, in skeleton space.
static func _pick_reach(sk: Skeleton3D, upper: int, lower: int, hand: int, target: Vector3, weight: float, side := 1.0) -> Vector3:
	var shoulder := sk.get_bone_global_pose(upper).origin
	var elbow := sk.get_bone_global_pose(lower).origin
	var wrist := sk.get_bone_global_pose(hand).origin
	var first := shoulder.distance_to(elbow)
	var second := maxf(elbow.distance_to(wrist) + PICK_PALM, 0.001)
	var to := target - shoulder
	var span := clampf(to.length(), absf(first - second) + 0.002, first + second - 0.002)
	var aim := to.normalized()
	var bend := acos(clampf((first * first + span * span - second * second) / (2.0 * first * span), -1.0, 1.0))
	# The elbow goes out to the arm's own side, down and back.
	var pole := Vector3(0.65 * side, -0.5, -0.6).slide(aim).normalized()
	_pick_aim(sk, upper, elbow - shoulder, aim * cos(bend) + pole * sin(bend), weight)
	elbow = sk.get_bone_global_pose(lower).origin
	wrist = sk.get_bone_global_pose(hand).origin
	_pick_aim(sk, lower, wrist - elbow, shoulder + aim * span - elbow, weight)
	elbow = sk.get_bone_global_pose(lower).origin
	wrist = sk.get_bone_global_pose(hand).origin
	return wrist + (wrist - elbow).normalized() * PICK_PALM


static func _pick_aim(sk: Skeleton3D, bone: int, source: Vector3, target: Vector3, weight: float) -> void:
	var pose := sk.get_bone_global_pose(bone)
	var turn := Quaternion(source.normalized(), target.normalized())
	pose.basis = Basis(Quaternion.IDENTITY.slerp(turn, weight)) * pose.basis
	sk.set_bone_global_pose(bone, pose)


func _step_locomotion(delta: float, distance: float) -> bool:
	var idle_clip: String = ROLES[&"idle"]
	var move_clip: String = ROLES[&"move"]
	if _move_hold <= 0.0:
		if _action != idle_clip:
			_begin_transition(idle_clip, false)
		_idle_phase += delta * (1.0 + DESYNC_IDLE_RATE * (_desync - 0.5))
		return _evaluate_pose(idle_clip, _idle_phase, true, delta)
	var previous := _move_phase
	var prior := _action
	var entering := prior != move_clip
	var continuing := entering and _gait.active and Gait.supports(_rig, prior)
	if entering:
		var settled := _blend_dur <= 0.0
		_begin_transition(move_clip, false)
		if continuing and _blend_dur > 0.0:
			_blend_dur = 0.16
			_blend_ease_out = false
		if continuing and settled:
			_blend_from.live_bones = _rig.leg_l_chain + _rig.leg_r_chain
		_set_footsteps(move_clip)
	if entering or not _gait.active:
		var cycle := (previous + _gait.phase_offset) / _gait.period
		_gait.configure(_rig, move_clip, _meta.stride_cycles(move_clip))
		if continuing:
			previous = cycle * _gait.period - _gait.phase_offset
			_move_phase = previous
	if entering and not continuing:
		_move_phase = _entry_phase(move_clip)
		_pushoff_elapsed = 0.0
		_pushoff_dur = PUSHOFF_DRIVE_SECONDS
		_gait.from_rest = prior == idle_clip
	_move_phase = _gait.advance(_move_phase, distance, delta, _rig_xf, entering and not continuing)
	var posed := _evaluate_pose(move_clip, _move_phase, true, delta)
	if posed and distance > MOVE_DIST_EPSILON and (not entering or continuing):
		_queue_footstep(previous, _move_phase)
	return posed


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


## The run records several stride cycles; its footstep markers sit on the first.
func _set_footsteps(clip: String) -> void:
	_step_period = _rig.action_length(clip) / _meta.stride_cycles(clip)
	_step_markers.clear()
	for marker: Dictionary in _meta.events(clip, _step_period):
		if marker.name in ["footstep_l", "footstep_r"]:
			var socket := "foot_l" if marker.name == "footstep_l" else "foot_r"
			_step_markers.append({"t": marker.t, "socket": socket})
	if _step_markers.is_empty():
		_step_markers.assign([{"t": 0.0, "socket": ""}, {"t": _step_period * 0.5, "socket": ""}])


## Queues only the last contact in (previous, current]; a slow frame does not
## stack several sounds.
func _queue_footstep(previous: float, current: float) -> void:
	if _step_period <= 0.0:
		return
	var last := previous
	for i in _step_markers.size():
		var at: float = _step_markers[i].t
		var contact := at + floorf((current - at) / _step_period) * _step_period
		if contact > last:
			last = contact
			_pending_step = i


func _begin_transition(next_action: String, force_retrigger: bool) -> void:
	if next_action == "" or not _rig.has_action(next_action):
		return
	var prev_action := _action
	if prev_action == "" or (prev_action == next_action and not force_retrigger):
		_action = next_action
		return
	_gait.cancel_transfer()
	if (
		_gait.active
		and Gait.supports(_rig, prev_action)
		and next_action != ROLES[&"move"]
		and _meta.is_grounded(next_action)
	):
		_gait.begin_transfer(_rig, next_action, next_action == ROLES[&"idle"])
	if next_action == ROLES[&"move"]:
		# From standing, step into the push-off fast with a quadratic ease-out.
		_start_blend(BLEND_TO_MOVE, true)
	elif next_action == ROLES[&"idle"]:
		_start_blend(Gait.STEP_TIME if _gait.is_stepping() else BLEND_TO_IDLE, false)
	else:
		_start_blend(BLEND_OTHER, false)
	_action = next_action


func _start_blend(duration: float, ease_out: bool) -> void:
	var snapshot: Dictionary = _rig.pose.capture_base_pose()
	_capture_velocity(snapshot)
	_blend_from = snapshot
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
	var shown_at := _rig.seek_action(clip, _phase_in, _phase_loop)
	var now: Dictionary = _rig.pose.capture_displayed_pose()
	var prior_at := _rig.seek_action(clip, _phase_in - _phase_rate * VELOCITY_PROBE, _phase_loop)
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
	_phase = _rig.seek_action(clip, phase, looping)
	if looping and _oneshot.is_empty():
		_rig.relax_arms(clip, true, _gear.weapon() == null)
	_gait.aim_steps(_rig, clip)
	var blend_dur := _blend_dur
	var blend_from := _blend_from if blend_dur > 0.0 else {}
	var alpha := _advance_blend(delta)
	var coasted := RigPose.coast(_blend_elapsed, blend_dur)
	var push := _pushoff_progress(clip, delta)
	if not blend_from.is_empty() or push > 0.0:
		_rig.pose.blend_from(
			blend_from, alpha, DRIVE_BONE, push, DRIVE_PITCH_DEG, _meta.is_grounded(clip), coasted
		)
	_gait.apply_transfer(_rig, clip, _rig_xf, delta)
	return true


func _pushoff_progress(clip: String, delta: float) -> float:
	if _pushoff_dur <= 0.0 or clip != ROLES[&"move"]:
		return 0.0
	_pushoff_elapsed = minf(_pushoff_dur, _pushoff_elapsed + delta)
	var progress := _pushoff_elapsed / _pushoff_dur
	if progress < 1.0:
		return progress
	_pushoff_dur = 0.0
	return 0.0


func _apply_gait() -> void:
	if not _gait.active:
		return
	if Gait.supports(_rig, _action):
		_gait.swing_blend = smoothstep(0.0, _blend_dur, _blend_elapsed) if _blend_dur > 0.0 else 1.0
		_gait.apply(_rig, _phase, _action, _gear.weapon() != null)
	elif _blend_dur > 0.0 and _action == ROLES[&"idle"]:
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
	var allowed := Rig.follows_blinks(expression) and Rig.clip_blinks(_throw_clip())
	_blink_closure = _blink.advance(delta, allowed)


func _throw_clip() -> String:
	return ROLES[&"throw"] if _throw_pending or (not _oneshot.is_empty() and _pick.is_empty()) else ""


## Face, then the turn lean and the look into the turn.
func _apply_layers() -> void:
	_face.update(expression, _rig.bone_index.has("eyes_happy"), _layer_time, false, false, false)
	_face.blink = 0.0 if not Rig.clip_blinks(_throw_clip()) else _blink_closure
	_shown_blink = _face.blink
	_rig.set_expression(expression, false, _face)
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


## Has the body posed so far give way to the blows it took, over the feet as they stand.
func _give_way() -> void:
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
	_move_pelvis(to_skeleton * (course.shift as Vector3))
	for bone: String in course.turns:
		turns[bone] = (turns.get(bone, Quaternion.IDENTITY) as Quaternion) * StruckSway.turned(course.turns[bone])
	_rig.pose.rotate_model_space(turns, PackedStringArray())
	var flare := Quaternion(Vector3.BACK, STRUCK_FLARE * float(course.swung))
	_rig.pose.rotate_model_space({"arm_r_up": flare, "hand_r": flare.inverse()}, PackedStringArray())
	for i in feet.size():
		# Standing, the joint of a foot is as high as at rest.
		var high := (feet[i].origin - sk.get_bone_global_rest(legs[i][2]).origin).dot(up)
		feet[i] = LegReach.kept(feet[i], sk.get_bone_global_pose(legs[i][2]), high)
	_move_pelvis(-up * LegReach.stretch(sk, legs, feet, up))
	LegReach.stand(_rig.pose, sk, legs, feet, to_skeleton * Vector3.BACK, up, knees, KNEE_CLEAR, _move_pelvis)
	_raise_arms(to_skeleton)
	_lay_hem()


## One struck in the lunge of its own blow has its arms low already: one that would go into the
## ground, or what its hand holds, comes up from the shoulder.
func _raise_arms(to_skeleton: Basis) -> void:
	var sk := _rig.skeleton
	var up := to_skeleton * Vector3.UP
	var hulls := {}
	for part in FallShape.measure(sk).parts:
		hulls[part.name] = part.hull
	var held := _gear.held()
	if held != null:
		var hand := sk.get_bone_name(held.bone)
		var all: PackedVector3Array = hulls[hand].duplicate()
		for corner in 8:
			all.append(held.place * held.box.get_endpoint(corner))
		hulls[hand] = all
	for arm: Array in ARMS:
		for attempt in ARM_PASSES:
			var low := _lowest(PackedStringArray(arm), hulls, up)
			if low.dot(up) >= 0.0:
				break
			var reach := low - sk.get_bone_global_pose(_rig.bone_index[arm[0]]).origin
			var high := reach.dot(up)
			var turn := asin(clampf((high - low.dot(up)) / reach.length(), -1.0, 1.0)) - asin(clampf(high / reach.length(), -1.0, 1.0))
			_rig.pose.rotate_model_space({arm[0]: Quaternion((to_skeleton.inverse() * reach.cross(up)).normalized(), turn)}, PackedStringArray())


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
	var turn := 0.0
	var room := fold.origin.y
	for corner in HEM:
		for side: float in [-1.0, 1.0]:
			var hem := fold.basis * (corner * Vector3(side, 1.0, 1.0))
			var hangs := Vector2(-hem.y, -hem.z)
			if hangs.x > room:
				turn = maxf(turn, acos(clampf(room / hangs.length(), -1.0, 1.0)) - hangs.angle())
	if turn > 0.0:
		_rig.pose.rotate_model_space({"cape_1": Quaternion(Vector3.RIGHT, turn)}, PackedStringArray())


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
func present_combat(state: Dictionary, progress: float, reset: bool, fall := {}) -> bool:
	var phase: String = state.get("phase", "idle")
	if phase == "fallen" and not fall.is_empty():
		if fall.has("run"):
			_in_combat = true
			_action = ""
			var pose: Fall.Pose = fall.run.pose_at(fall.seconds)
			var share := smoothstep(0.0, FALL_PASSES, fall.seconds)
			fall.run.put(_rig.skeleton, pose, _held, share)
			if _gear.weapon() != null:
				_gear.hang(fall.run.held_at(pose, _held, share))
			_rig.set_expression("ko")
			_rig.sync_attachments()
		return true
	var acting := phase in ["windup", "strike", "recover", "hurt", "fallen"]
	_gear.show(_look)
	var clip := _gear.attack_clip()
	if not acting and not _in_combat and not reset:
		return false
	if acting and not _in_combat:
		# Kept for as long as the same things are worn, so that no blow has to wait for it.
		FallShape.measure(_rig.skeleton)
	_in_combat = acting
	teleport(position, state.get("heading", _heading))
	_gait.cancel_transfer()
	_gait.deactivate()
	_move_hold = 0.0
	_blend_from.clear()
	_blend_dur = 0.0
	_phase_rate = 0.0
	var at := 0.0
	var face := "focused"
	match phase:
		"windup", "strike", "recover":
			var duration := _rig.action_length(clip, false)
			var markers := {}
			for event: Dictionary in _meta.events(clip, duration):
				markers[event.name] = event.t
			var contact: float = markers.contact
			var release: float = markers.get("emit_stop", contact)
			match phase:
				"windup":
					at = markers.telegraph_hold * smoothstep(0, DRAW_END, progress)
					at = lerpf(at, contact, smoothstep(SWING_START, 1, progress))
				"strike":
					at = lerpf(contact, release, progress)
				"recover":
					at = lerpf(release, duration, progress)
		"fallen":
			clip = "Death_Collapse"
			face = "ko"
			at = progress * _rig.action_length(clip, false)
		_:
			clip = ROLES[&"idle"]
			face = "pain" if phase == "hurt" else expression
	_action = clip
	_phase = _rig.seek_action(clip, at, false)
	_give_way()
	if struck != null and struck.is_in_pain() and phase != "fallen":
		face = "pain"
	_rig.set_expression(face)
	_rig.sync_attachments()
	return acting


## How the attack of the weapon in hand lands, in the body's own frame (+Z ahead). The pose
## shown is left as it was.
func own_blow() -> Dictionary:
	_gear.show(_look)
	var clip := _gear.attack_clip()
	var key := "%s %s" % [clip, _look.get("hand", "")]
	if not _own_blows.has(key):
		var kept: Dictionary = _rig.pose.snapshot()
		var contact := 0.0
		for event: Dictionary in _meta.events(clip, _rig.action_length(clip, false)):
			if event.name == "contact":
				contact = event.t
		_own_blows[key] = Blow.measure(func(at: float) -> void:
				_rig.seek_action(clip, at, false)
				_rig.sync_attachments(),
			_striking_end, contact)
		_rig.pose.restore(kept)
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
	var pose: Dictionary = _rig.pose.capture_displayed_pose()
	var stood := RigPose.transform_under(_rig.skeleton, self)
	teleport(position, heading)
	_rig.seek_action(ROLES[&"idle"], 0.0)
	var fall := Fall.new(_rig.skeleton, RigPose.transform_under(_rig.skeleton, self), blow, ground,
			Vector3(0.0, Fall.ROOM, 0.0), 0, _gear.held())
	_held = fall.shown(pose, stood)
	return FallRun.new(fall)
