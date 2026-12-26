extends Node3D
## The protagonist's body: the imported GLB with its skeleton and animation
## player, driven by explicit seeks only, plus the face layer. The body drawn is
## the worn look (worn_body.gd) on the GLB's skeleton; the baked body stays hidden
## and its face overlay stays. Gear hangs from it through combat_gear.gd. Ported
## from v1 src/view/voxel_anim_rig.gd @ ba6af630 (window seek, loop modes, lid
## handling, expressions, inset lids, the arm fit of a worn look), without livery,
## build fitting and ragdoll, which the staged files do not use.

const RigPose := preload("res://actor/rig_pose.gd")
const FaceMotion := preload("res://actor/face_motion.gd")
const FaceDetails := preload("res://actor/face_details.gd")
const PartsContract := preload("res://actor/parts_contract.gd")
const PartsSway := preload("res://actor/parts_sway.gd")
const LookWork := preload("res://actor/look_work.gd")
const WornBody := preload("res://actor/worn_body.gd")
const SkinContract := preload("res://actor/skin_contract.gd")
const WearPose := preload("res://actor/wear_pose.gd")
const WornLook := preload("res://actor/worn_look.gd")
const WornPiece := preload("res://actor/worn_piece.gd")
## The GLB's face mesh, which the worn body never draws.
const FACE_OVERLAY := "WandererFaceOverlay"

const KO_EYES_BONE := "ko_eyes"
const KO_EYES_HIDDEN := Vector3(0.0005, 0.0005, 0.0005)
## Lid scale shut and open; closure c gives 0.005 + 1.015 c on the closing axis.
const LIDS_SHUT := {"eyelids": Vector3(1.0, 1.0, 1.02), "eyelid_tops": Vector3(1.0, 1.02, 1.0)}
const LIDS_OPEN := {"eyelids": Vector3(1.0, 1.0, 0.005), "eyelid_tops": Vector3(1.0, 0.005, 1.0)}
const LID_FOLD_CLOSURE := 0.25
const EXPRESSIONS: Array[String] = [
	"neutral", "alert", "focused", "angry", "fear", "smile", "happy", "tired", "sleep",
	"surprised", "pain", "proud", "confused", "annoyed", "sad", "relieved", "curious",
	"sinister", "shy", "ko", "earnest",
]
const EXPRESSION_BONES: Array[String] = ["brow_angry", "brow_fear", "eyes_happy"]
const FACIAL_HIDDEN := KO_EYES_HIDDEN
const NO_BLINK_EXPRESSIONS: Array[String] = ["fear", "surprised", "curious", "confused"]
## No blinking during these clips (attacks, deaths); the throw is an Attack_.
const NO_BLINK_CLIP_PREFIXES: Array[String] = ["Attack_", "Death_"]
## The lids sit this far in front of the face so their sides do not show as lines.
const LID_INSET := 0.27

var meta: RefCounted
var skeleton: Skeleton3D
var anim_player: AnimationPlayer
var bone_index: Dictionary = {}
var pose: RefCounted
var face_details: MultiMeshInstance3D
var identity := ""
var leg_l_chain: Array[String] = []
var leg_r_chain: Array[String] = []
var arm_l_bones: Array[String] = []
var arm_r_bones: Array[String] = []
var arm_l_fist_bone := "hand_l"
var arm_r_fist_bone := "hand_r"
## The appearance key of what is worn now in each slot of the body ("" for none).
var dressed: Dictionary[String, String] = {}
## Whether what was not worn before is worked out before dress() returns. The live view does not wait for it
## and shows it some frames later (look_work.gd).
var waits := true
## A composed character drawn in place of the wanderer ("" for the wanderer): a look
## character_parts.gd added. What is worn over one is not drawn yet (#229).
var character := ""
## The body of worn_body.gd drawn now: `character`, or "" for the wanderer; and what is drawn over it, in the
## form of worn_piece.gd.
var drawn := ""
var worn: Array = []
## What dress() put on last: a row a slot, [key, whether it is broken, material].
var _wears: Array = []
## Cells each arm is moved out for the worn look ([left, right]); the arm bones follow.
var arm_room := Vector2i.ZERO
var body: MeshInstance3D
var wear_pose := WearPose.new()
## Moves the tail and the ears of a composed character.
var sway := PartsSway.new()
var _baked: MeshInstance3D
var _face: MeshInstance3D
var _contract: RefCounted
var _meshes: Array[MeshInstance3D] = []
## The renderer has not yet been given a pose for the skin dress() put on.
var _skin_unposed := false

## Worn meshes by rig identity and look, shared by every figure on the same GLB.
static var _worn_meshes: Dictionary = {}


## Builds the body from a GLB scene and its motion meta. `clips` is another rig's library for the
## same two, clips added to it included; without one it is made from the GLB's.
func build(scene: PackedScene, motion_meta: RefCounted, clips: AnimationLibrary = null) -> void:
	meta = motion_meta
	identity = scene.resource_path
	var model := scene.instantiate()
	model.name = "Model"
	add_child(model)
	skeleton = model.find_children("*", "Skeleton3D", true, false)[0]
	anim_player = model.find_children("*", "AnimationPlayer", true, false)[0]
	for i in skeleton.get_bone_count():
		bone_index[str(skeleton.get_bone_name(i))] = i
	for found in skeleton.find_children("*", "MeshInstance3D", false, false):
		_meshes.append(found)
		if found.name == FACE_OVERLAY:
			_face = found
		else:
			_baked = found
	leg_l_chain = meta.leg_chain("l")
	leg_r_chain = meta.leg_chain("r")
	arm_l_bones = meta.arm_bones("l")
	arm_r_bones = meta.arm_bones("r")
	arm_l_fist_bone = meta.fist_bone("l")
	arm_r_fist_bone = meta.fist_bone("r")
	anim_player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	if clips == null:
		_apply_loop_modes()
	else:
		anim_player.remove_animation_library("")
		anim_player.add_animation_library("", clips)
	pose = RigPose.new(self, skeleton, bone_index, meta)
	if bone_index.has("head"):
		face_details = FaceDetails.new()
		face_details.name = "FaceDetails"
		face_details.mount(skeleton, meta.leg_extension_cells())
		_inset_lids()
		_lift_head(1.0)
	set_expression("neutral")
	_contract = PartsContract.bound(SkinContract.from_meta(meta.data))
	add_child(sway)
	sway.mount(self, _contract)
	body = MeshInstance3D.new()
	body.name = "WornBody"
	skeleton.add_child(body)
	# A mesh built in code follows no skeleton by default and would be drawn at rest.
	body.skeleton = body.get_path_to(skeleton)
	_meshes.append(body)
	_baked.visible = false
	put_on([], true)
	dress({})


## Draws the body wearing what a WornLook has in the slots of the body, each piece in the colours of its
## material and broken or not. An unknown key draws nothing there. The arms move out by the room of it at
## once, even while no clip is seeked. Until a piece that was not worn before can be drawn, all stays as it was.
func dress(look: Dictionary) -> void:
	var next := []
	for slot in WornLook.WORN:
		var key: String = look.get(slot, "")
		next.append([key, look.get(slot + WornLook.BROKEN, false), look.get(slot + WornLook.MATERIAL, "")]
			if WornPiece.has(key) else ["", false, ""])
	if next == _wears:
		return
	var pieces := next.filter(func(row: Array) -> bool: return row[0] != "")
	if not put_on(pieces.map(func(row: Array) -> Array: return [row[0], row[1]]), waits):
		return
	_wears = next
	for i in WornLook.WORN.size():
		dressed[WornLook.WORN[i]] = next[i][0]
	var materials := {}
	for row: Array in pieces:
		materials[row[0]] = row[2]
	WornBody.dye(body, materials, worn)


## Draws the body again, which has changed or is another.
func redraw() -> void:
	var wears := _wears
	var look := {}
	for i in wears.size():
		look[WornLook.WORN[i]] = wears[i][0]
		look[WornLook.WORN[i] + WornLook.BROKEN] = wears[i][1]
		look[WornLook.WORN[i] + WornLook.MATERIAL] = wears[i][2]
	_wears = []
	body.mesh = null
	var waited := waits
	waits = true
	dress(look)
	waits = waited


## Draws the body in `pieces`, in the form of worn_piece.gd, without their paint. Whether that could be done.
func put_on(pieces: Array, wait: bool) -> bool:
	if character != "":
		# What is worn over another body is not drawn yet.
		pieces = []
	if body.mesh != null and drawn == character and worn == pieces:
		return true
	if not LookWork.worn(self, character, pieces, wait):
		return false
	drawn = character
	worn = pieces
	var look: Dictionary = WornBody.data().looks[drawn]
	var lids := WornBody.lids(drawn, _baked.mesh)
	for surface in _face.mesh.get_surface_count() if _face != null else 0:
		if _face.mesh.surface_get_material(surface).resource_name == "vox_skin":
			_face.set_surface_override_material(surface, lids)
	var room := WornPiece.room(worn)
	body.mesh = _worn_meshes[mesh_name(drawn, worn)]
	body.skin = WornBody.skin(_baked.skin, skeleton, room)
	sway.wear(look.get("hang", {}))
	_skin_unposed = true
	wear_pose.undo(skeleton)
	wear_pose.bind(bone_index, WornPiece.fit(look.fit, worn))
	_move_arms(room - arm_room)
	arm_room = room
	return true


func mesh_name(key: String, pieces: Array = []) -> String:
	return "|".join(PackedStringArray([identity, key] + pieces.map(func(piece: Array) -> String:
		return piece[0] + (" broken" if piece[1] else ""))))


func has_mesh(key: String, pieces: Array = []) -> bool:
	return _worn_meshes.has(mesh_name(key, pieces))


## What look_surfaces.gd needs of this rig: [contract, bone numbers].
func skinning() -> Array:
	return [_contract, WornBody.binds(_baked.skin, skeleton)]


## The surfaces of the look `key` in `pieces`, worked out for this rig's skinning() (look_work.gd).
func take_mesh(key: String, pieces: Array, surfaces: Dictionary) -> void:
	_worn_meshes[mesh_name(key, pieces)] = WornBody.committed(surfaces, WornBody.materials(key), _baked.mesh)


## Draws the composed character `key` (character_parts.gd look()) in place of the wanderer;
## "" draws the wanderer again.
func show_character(key: String) -> void:
	character = key if WornBody.has_look(key) else ""
	redraw()


## Settles the free arms of a standing clip's pose by the sides of the worn look (wear_pose.gd).
func relax_arms(clip: String, free_left: bool, free_right: bool) -> void:
	wear_pose.relax(skeleton, clip, free_left, free_right)


## Turns the free arms out where this frame's swing would carry them into the worn armour.
func fit_free_arms(free_left: bool, free_right: bool) -> void:
	wear_pose.apply(skeleton, pose.remember_pre_layer, free_left, free_right)


## v1 voxel_body_fit.gd fit_pose(): moves the upper arms out along the chest's width by
## `cells` ([left, right]), so the hands, sockets and the cells moved with them stay together.
func _move_arms(cells: Vector2i) -> void:
	if cells == Vector2i.ZERO or not bone_index.has("chest"):
		return
	var chest: int = bone_index.chest
	var unit: float = WornBody.data().voxel_size
	var across: Vector3 = (
		skeleton.get_bone_global_pose(chest).basis
		* skeleton.get_bone_global_rest(chest).basis.inverse()
		* Vector3.RIGHT * unit
	)
	for side: Array in [["arm_l_up", -cells.x], ["arm_r_up", cells.y]]:
		if not bone_index.has(side[0]) or side[1] == 0:
			continue
		var index: int = bone_index[side[0]]
		var shift: Vector3 = across * float(side[1])
		var parent := skeleton.get_bone_parent(index)
		if parent >= 0:
			shift = skeleton.get_bone_global_pose(parent).basis.inverse() * shift
		skeleton.set_bone_pose_position(index, skeleton.get_bone_pose_position(index) + shift)


## Stands the head and all it carries `share` of the neck of worn_looks.json (tools/art/wear.py
## NECK_RISE) higher over the chest than the GLB has it. No clip moves the head but by turning it.
func _lift_head(share: float) -> void:
	var head: int = bone_index.head
	var doc := WornBody.data()
	var chest := skeleton.get_bone_global_rest(skeleton.get_bone_parent(head)).basis
	var rest := skeleton.get_bone_rest(head)
	rest.origin += chest.inverse() * Vector3.UP * float(doc.neck_rise) * float(doc.voxel_size) * share
	skeleton.set_bone_rest(head, rest)
	skeleton.set_bone_pose_position(head, rest.origin)


## The GLB imports every clip without looping; copy the meta's loop flags onto
## duplicates so the shared imported animations stay untouched.
func _apply_loop_modes() -> void:
	var own := anim_player.get_animation_library("")
	var looped := AnimationLibrary.new()
	for clip_name: StringName in own.get_animation_list():
		var anim := own.get_animation(clip_name)
		if meta.has(String(clip_name)):
			var mode := Animation.LOOP_LINEAR if meta.is_looping(String(clip_name)) else Animation.LOOP_NONE
			if anim.loop_mode != mode:
				anim = anim.duplicate()
				anim.loop_mode = mode
		looped.add_animation(clip_name, anim)
	anim_player.remove_animation_library("")
	anim_player.add_animation_library("", looped)


## Adds the clips authored in v2 (tools/art/motion/v2_clips.py) to those the GLB brought, and
## their rows to the motion meta, so everything else finds them as it finds a v1 clip. They
## were posed on one skeleton: on any other body, or beside a clip of the same name, nothing
## is added and the reason comes back.
func add_clips(doc: Dictionary) -> String:
	# They were posed on the GLB's skeleton.
	_lift_head(-1.0)
	var refused := _add_clips(doc)
	_lift_head(1.0)
	return refused


func _add_clips(doc: Dictionary) -> String:
	if doc.get("schema") != 1.0 or not doc.get("skeleton") is Dictionary:
		return "not a v2 clip document of schema 1"
	var drift := _skeleton_drift(doc.skeleton.get("bones", []))
	if drift != "":
		return "posed on another skeleton: " + drift
	var clips: Dictionary = doc.get("clips", {})
	var rows: Dictionary = doc.get("actions", {})
	if clips.is_empty() or clips.size() != rows.size() or not rows.has_all(clips.keys()):
		return "clips %s without matching rows %s" % [clips.keys(), rows.keys()]
	var library := anim_player.get_animation_library("")
	var base := str(anim_player.get_node(anim_player.root_node).get_path_to(skeleton))
	var kept := moved_channels(library, base)
	for clip: String in clips:
		if library.has_animation(clip) or meta.has(clip):
			return "clip %s is already there" % clip
		for bone: String in clips[clip].tracks:
			if not bone_index.has(bone):
				return "clip %s moves the unknown bone %s" % [clip, bone]
		for channel: String in moving(clips[clip], skeleton):
			kept[channel] = true
	for clip: String in clips:
		var anim := clip_animation(clips[clip], base, kept)
		anim.loop_mode = Animation.LOOP_LINEAR if rows[clip].get("loop", false) == true else Animation.LOOP_NONE
		library.add_animation(clip, anim)
		meta.data.actions[clip] = rows[clip]
	return ""


const CHANNELS := {"translation": Animation.TYPE_POSITION_3D, "rotation": Animation.TYPE_ROTATION_3D,
	"scale": Animation.TYPE_SCALE_3D}


## The bone channels ("bone channel") the clips in `library` have tracks for. The engine's
## importer gives every clip of a GLB the same ones: a channel some clip moves off its rest is
## a track in all of them, and one that rests in every clip is a track in none
## (animation/remove_immutable_tracks), which leaves the lids and brows to the face layer.
static func moved_channels(library: AnimationLibrary, base: String) -> Dictionary:
	var found := {}
	for clip: StringName in library.get_animation_list():
		var anim := library.get_animation(clip)
		for track in anim.get_track_count():
			var path := str(anim.track_get_path(track))
			var channel: Variant = CHANNELS.find_key(anim.track_get_type(track))
			if channel != null and path.begins_with(base + ":"):
				found["%s %s" % [path.trim_prefix(base + ":"), channel]] = true
	return found


## The bone channels of `clip` that leave the bone's rest.
static func moving(clip: Dictionary, bones: Skeleton3D) -> Array[String]:
	var found: Array[String] = []
	for bone: String in clip.tracks:
		var rest := bones.get_bone_rest(bones.find_bone(bone))
		var still := {"translation": rest.origin, "rotation": rest.basis.get_rotation_quaternion(),
			"scale": rest.basis.get_scale()}
		for channel: String in clip.tracks[bone]:
			var values: Array = clip.tracks[bone][channel].values
			if not values.all(func(v: Array) -> bool: return _key(channel, v).is_equal_approx(still[channel])):
				found.append("%s %s" % [bone, channel])
	return found


## One clip with a track for each of its bone channels in `kept`, keys where they were baked.
## The importer thins the keys of a GLB's clips within its optimizer's tolerance; these are
## kept as baked.
static func clip_animation(clip: Dictionary, base: String, kept: Dictionary) -> Animation:
	var anim := Animation.new()
	anim.length = float(clip.length)
	for bone: String in clip.tracks:
		for channel: String in clip.tracks[bone]:
			if not kept.has("%s %s" % [bone, channel]):
				continue
			var keys: Dictionary = clip.tracks[bone][channel]
			var track := anim.add_track(CHANNELS[channel])
			anim.track_set_path(track, "%s:%s" % [base, bone])
			if keys.get("stepped", false):
				anim.track_set_interpolation_type(track, Animation.INTERPOLATION_NEAREST)
			for i in keys.times.size():
				match channel:
					"translation":
						anim.position_track_insert_key(track, keys.times[i], _key(channel, keys.values[i]))
					"rotation":
						anim.rotation_track_insert_key(track, keys.times[i], _key(channel, keys.values[i]))
					"scale":
						anim.scale_track_insert_key(track, keys.times[i], _key(channel, keys.values[i]))
	return anim


static func _key(channel: String, v: Array) -> Variant:
	return Quaternion(v[0], v[1], v[2], v[3]) if channel == "rotation" else Vector3(v[0], v[1], v[2])


## How this body's skeleton differs from `bones` ({name, parent, translation, rotation, scale}
## in bone order), or "" when it is that skeleton.
func _skeleton_drift(bones: Array) -> String:
	if bones.size() != skeleton.get_bone_count():
		return "%d bones, here %d" % [bones.size(), skeleton.get_bone_count()]
	for i in bones.size():
		var bone: Dictionary = bones[i]
		var above := skeleton.get_bone_parent(i)
		if bone.name != skeleton.get_bone_name(i) or bone.parent != (skeleton.get_bone_name(above) if above >= 0 else ""):
			return "bone %d is %s under %s" % [i, bone.name, bone.parent]
		var rest := skeleton.get_bone_rest(i)
		var t: Array = bone.translation
		var r: Array = bone.rotation
		var s: Array = bone.scale
		var turn := Quaternion(r[0], r[1], r[2], r[3])
		if not rest.origin.is_equal_approx(Vector3(t[0], t[1], t[2])) \
				or absf(rest.basis.get_rotation_quaternion().dot(turn)) < 1.0 - 1e-6 \
				or not rest.basis.get_scale().is_equal_approx(Vector3(s[0], s[1], s[2])):
			return "bone %s rests elsewhere" % bone.name
	return ""


func has_action(clip: String) -> bool:
	return meta.has(clip) and anim_player.has_animation(clip)


func action_length(clip: String, looping: bool = true) -> float:
	var anim := anim_player.get_animation(clip)
	if anim == null:
		return 0.0
	return _play_window(clip, anim, looping).y


## Seeks clip to `phase` seconds from the start of its play window and returns
## the time actually shown. Loops wrap; one-shots stop at the end.
func seek_action(clip: String, phase: float, looping: bool = true) -> float:
	var anim := anim_player.get_animation(clip)
	if anim == null or anim.length <= 0.0:
		return 0.0
	var win := _play_window(clip, anim, looping)
	var dur := win.y
	var local_phase := fposmod(phase, dur) if looping and dur > 0.0 else clampf(phase, 0.0, dur)
	_seek_window(clip, win.x + local_phase)
	if not meta.cycle_distances(clip).is_empty():
		pose.stabilize_support()
	return local_phase


func _seek_window(clip: String, at: float) -> void:
	pose.reset()
	wear_pose.prior.clear()
	# The GLB's lid rest is nearly shut, so open them before every seek.
	for lid: String in LIDS_OPEN:
		_scale_face_bone(lid, LIDS_OPEN[lid], false)
	if anim_player.assigned_animation != clip or not anim_player.is_playing():
		anim_player.play(clip, -1.0, 0.0)
	anim_player.speed_scale = 0.0
	anim_player.seek(at, true)
	_move_arms(arm_room)


func _play_window(clip: String, anim: Animation, looping: bool) -> Vector2:
	var win := _loop_window(clip, anim)
	var sub: Vector2 = meta.play_range_seconds(clip, win.y, looping)
	return Vector2(win.x + sub.x, sub.y)


## Blender's frame_start=1 export puts a copy of frame 1 at frame 0; skip it.
func _loop_window(clip: String, anim: Animation) -> Vector2:
	var meta_dur := float(meta.entry(clip).get("duration_sec", 0.0))
	var extra := anim.length - meta_dur
	if meta_dur > 0.0 and extra > 0.005 and extra <= 0.06:
		return Vector2(extra, meta_dur)
	return Vector2(0.0, anim.length)


## Moves the bone attachments (gear, face details) to this frame's pose now
## rather than at the skeleton's deferred update, so what hangs from a bone
## agrees with the bone within the same frame. A skin just put on gets its first pose here too:
## in a scene that has only just replaced another the deferred update comes after the drawing,
## and the body would be missing from that frame.
func sync_attachments() -> void:
	if _skin_unposed:
		_skin_unposed = false
		skeleton.notification(Skeleton3D.NOTIFICATION_UPDATE_SKELETON)
	for attach in skeleton.find_children("*", "BoneAttachment3D", false, false):
		(attach as BoneAttachment3D).on_skeleton_update()


func extra_leg_height() -> float:
	return 0.0


## Lays the expression over the evaluated pose: lids, the expression's brows
## or smile eyes (others hidden), the knocked-out eyes only for "ko".
func set_expression(expr: String, blink_suppress: bool = false, motion: RefCounted = null) -> void:
	assert(expr in EXPRESSIONS, "unknown expression '%s'" % expr)
	sway.limp = expr == "ko"
	if motion == null:
		motion = FaceMotion.new()
		motion.update(expr, bone_index.has("eyes_happy"), 0.0, false, false, true)
	if face_details != null:
		face_details.display(motion.detail, motion.weight, motion.mouth)
	var follow_blinks := not blink_suppress and follows_blinks(expr)
	var lids: float = maxf(motion.eyes.x, motion.blink) if follow_blinks else motion.eyes.x
	for i in EXPRESSION_BONES.size():
		var height: float = motion.eyes[i + 1]
		var scale_value := Vector3(1, 1, height) if height > 0.001 else FACIAL_HIDDEN
		_scale_face_bone(EXPRESSION_BONES[i], scale_value)
	_scale_face_bone(KO_EYES_BONE, Vector3.ONE if expr == "ko" else KO_EYES_HIDDEN)
	for lid: String in LIDS_SHUT:
		if not bone_index.has(lid):
			continue
		var baked := _lid_closure(lid)
		if not follow_blinks or baked < lids:
			_set_lid_closure(lid, maxf(baked, lids) if follow_blinks else lids)


static func follows_blinks(expr: String) -> bool:
	return expr not in NO_BLINK_EXPRESSIONS


static func clip_blinks(clip: String) -> bool:
	for prefix: String in NO_BLINK_CLIP_PREFIXES:
		if clip.begins_with(prefix):
			return false
	return true


func _lid_closure(lid: String) -> float:
	var shut: Vector3 = LIDS_SHUT[lid]
	var open: Vector3 = LIDS_OPEN[lid]
	var axis := shut.max_axis_index()
	var now := skeleton.get_bone_pose_scale(int(bone_index[lid]))
	return clampf((now[axis] - open[axis]) / (shut[axis] - open[axis]), 0.0, 1.0)


func _set_lid_closure(lid: String, closure: float) -> void:
	var idx := int(bone_index[lid])
	pose.remember_pre_layer(idx)
	var open: Vector3 = LIDS_OPEN[lid]
	var shut: Vector3 = LIDS_SHUT[lid]
	var target := shut if closure >= 1.0 else open.lerp(shut, closure)
	var baked := skeleton.get_bone_pose_scale(idx)
	var unfold := smoothstep(0.0, LID_FOLD_CLOSURE, closure)
	for other in 3:
		if other != shut.max_axis_index() and baked[other] < target[other]:
			target[other] = lerpf(baked[other], target[other], unfold)
	skeleton.set_bone_pose_scale(idx, target)


func _scale_face_bone(bone: String, scale_value: Vector3, record_layer: bool = true) -> void:
	if bone_index.has(bone):
		var idx := int(bone_index[bone])
		if record_layer and pose != null:
			pose.remember_pre_layer(idx)
		skeleton.set_bone_pose_scale(idx, scale_value)


## Moves the eyelids' bind pose forward so the lid sides stay hidden up close.
func _inset_lids() -> void:
	var offset := Vector3.FORWARD * FaceDetails.UNIT * LID_INSET
	for baked: MeshInstance3D in _meshes:
		var skin := baked.skin
		if skin == null:
			continue
		for index in skin.get_bind_count():
			var bone := skin.get_bind_name(index)
			if bone == &"" and skin.get_bind_bone(index) >= 0:
				bone = skeleton.get_bone_name(skin.get_bind_bone(index))
			if bone == &"eyelids":
				var fitted: Skin = skin.duplicate()
				fitted.set_bind_pose(index, skin.get_bind_pose(index).translated_local(offset))
				baked.skin = fitted
				break
