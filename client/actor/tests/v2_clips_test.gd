extends SceneTree
## Clips authored in v2 ride in their own asset beside v1's GLB (#136): the rig adds them where
## it finds v1's, makes of their keys what the engine's importer makes of the same keys in a
## GLB, and refuses a document posed on another skeleton or naming a clip that is already there.
##
## The importer is the reference: every v1 clip is read out of the committed GLB here, key by
## key, built the way a v2 clip is built, and compared with the clip the engine imported.

const Figure := preload("res://actor/protagonist_figure.gd")
const Rig := preload("res://actor/rig.gd")
const MotionMeta := preload("res://actor/motion_meta.gd")
const WIDTH := {"SCALAR": 1, "VEC3": 3, "VEC4": 4}
const CHANNELS := {"translation": Animation.TYPE_POSITION_3D, "rotation": Animation.TYPE_ROTATION_3D,
	"scale": Animation.TYPE_SCALE_3D}
## Sampled moments per clip, and how far a sampled value may be from the importer's [m, rad,
## scale]: the importer thins a GLB's keys within its optimizer's tolerance, the v2 path keeps
## them all. The furthest found is printed.
const SAMPLES := 97
const CLOSE := {Animation.TYPE_POSITION_3D: 0.004, Animation.TYPE_ROTATION_3D: 0.05, Animation.TYPE_SCALE_3D: 0.002}
## At a key the importer kept, which is a key of the GLB, the two agree this closely.
const EXACT := 1e-4

var failures: Array[String] = []
var furthest := {Animation.TYPE_POSITION_3D: 0.0, Animation.TYPE_ROTATION_3D: 0.0, Animation.TYPE_SCALE_3D: 0.0}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_figure_has_the_clip()
	_built_as_the_importer_builds()
	_refusals()
	if not failures.is_empty():
		push_error("%d v2 clip failures:\n%s" % [failures.size(), "\n".join(failures.slice(0, 30))])
		quit(1)
		return
	print("GOCCHA_TEST_OK")
	quit()


func _body() -> Rig:
	var rig := Rig.new()
	root.add_child(rig)
	rig.build(load(Figure.BODY_SCENE), MotionMeta.open(Figure.BODY_META))
	return rig


func _figure_has_the_clip() -> void:
	var figure := Figure.new()
	root.add_child(figure)
	var rig: Rig = figure._rig
	var clip: String = Figure.PICK_CLIP
	var anim := rig.anim_player.get_animation(clip)
	var window := rig.action_length(clip, false)
	var events: Array = figure._meta.events(clip, window).map(func(event: Dictionary) -> String: return event.name)
	print("%s: %d tracks, %.3f s, window %.3f s, events %s" % [clip, anim.get_track_count() if anim else 0,
		anim.length if anim else 0.0, window, events])
	if not rig.has_action(clip) or anim.get_track_count() < 20 or window < 2.5 or events != ["contact", "cancel_open"]:
		failures.append("the figure does not have %s as a clip like any other" % clip)
	elif anim.loop_mode != Animation.LOOP_NONE:
		failures.append("%s loops" % clip)
	figure.free()


## Every v1 clip, built from the GLB's keys by the v2 path, is the clip the engine imported.
func _built_as_the_importer_builds() -> void:
	var rig := _body()
	# v1's clips were posed with the head where the GLB has it.
	rig._lift_head(-1.0)
	var glb := _glb(Figure.BODY_SCENE)
	var base := str(rig.anim_player.get_node(rig.anim_player.root_node).get_path_to(rig.skeleton))
	var compared := 0
	var tracks := 0
	# What the importer left out is what no v1 clip moves, found here from the keys alone.
	var kept := {}
	for animation: Dictionary in glb.doc.animations:
		for channel in Rig.moving(_clip(glb, animation), rig.skeleton):
			kept[channel] = true
	var imported_channels := Rig.moved_channels(rig.anim_player.get_animation_library(""), base)
	if kept.is_empty() or kept.keys().size() != imported_channels.size() or not imported_channels.has_all(kept.keys()):
		failures.append("the channels v1's clips move are not the importer's tracks: %s, imported %s" % [kept.keys(), imported_channels.keys()])
	for animation: Dictionary in glb.doc.animations:
		var name: String = animation.name
		var imported := rig.anim_player.get_animation(name)
		var built := Rig.clip_animation(_clip(glb, animation), base, kept)
		var difference := _difference(imported, built)
		if difference != "":
			failures.append("%s: %s" % [name, difference])
		compared += 1
		tracks += built.get_track_count()
	print("v1 clips rebuilt by the v2 path and compared with the import: %d clips, %d tracks, %d moments each; furthest %.5f m, %.5f rad, %.5f scale" % [
		compared, tracks, SAMPLES, furthest[Animation.TYPE_POSITION_3D], furthest[Animation.TYPE_ROTATION_3D], furthest[Animation.TYPE_SCALE_3D]])
	if compared < 29 or tracks == 0:
		failures.append("only %d v1 clips were compared" % compared)
	# The comparison can fail: a clip built without dropping the tracks that only hold the rest.
	var kneel: Dictionary = glb.doc.animations.filter(func(a: Dictionary) -> bool: return a.name == "Interact_Kneel")[0]
	var moved := _clip(glb, kneel)
	for key: Array in moved.tracks.pelvis.translation.values.slice(30, 40):
		key[1] += 0.01
	if _difference(rig.anim_player.get_animation("Interact_Kneel"), Rig.clip_animation(moved, base, kept)) == "":
		failures.append("moved keys went unnoticed")
	var fewer := kept.duplicate()
	fewer.erase("hand_l rotation")
	if _difference(rig.anim_player.get_animation("Interact_Kneel"), Rig.clip_animation(_clip(glb, kneel), base, fewer)) == "":
		failures.append("a missing track went unnoticed")
	rig.free()


func _difference(imported: Animation, built: Animation) -> String:
	if imported == null:
		return "not imported"
	if absf(imported.length - built.length) > 1e-4:
		return "length %f, imported %f" % [built.length, imported.length]
	var paths := {}
	for track in imported.get_track_count():
		paths["%s %d" % [imported.track_get_path(track), imported.track_get_type(track)]] = track
	if built.get_track_count() != paths.size():
		var mine := {}
		for track in built.get_track_count():
			mine["%s %d" % [built.track_get_path(track), built.track_get_type(track)]] = true
		return "%d tracks, imported %d: only imported %s" % [built.get_track_count(), paths.size(),
			paths.keys().filter(func(key: String) -> bool: return not mine.has(key))]
	for track in built.get_track_count():
		var key := "%s %d" % [built.track_get_path(track), built.track_get_type(track)]
		if not paths.has(key):
			return "track %s is not in the import" % key
		var other: int = paths[key]
		if built.track_get_interpolation_type(track) != imported.track_get_interpolation_type(other):
			return "track %s interpolates as %d, imported %d (%d keys, imported %d)" % [key, built.track_get_interpolation_type(track),
				imported.track_get_interpolation_type(other), built.track_get_key_count(track), imported.track_get_key_count(other)]
		# The importer's own keys are keys of the GLB: there the two agree exactly.
		for k in imported.track_get_key_count(other):
			var at := imported.track_get_key_time(other, k)
			var exact := _apart(built, track, at, imported.track_get_key_value(other, k))
			if exact > EXACT:
				return "track %s is %f off the imported key at %.4f s" % [key, exact, at]
		for i in SAMPLES:
			var t := imported.length * i / (SAMPLES - 1)
			var far := _apart(built, track, t, _value(imported, other, t))
			var kind := built.track_get_type(track)
			furthest[kind] = maxf(furthest[kind], far)
			if far > CLOSE[kind]:
				return "track %s is %f off at %.3f s" % [key, far, t]
	return ""


func _value(anim: Animation, track: int, t: float) -> Variant:
	match anim.track_get_type(track):
		Animation.TYPE_POSITION_3D:
			return anim.position_track_interpolate(track, t)
		Animation.TYPE_ROTATION_3D:
			return anim.rotation_track_interpolate(track, t)
	return anim.scale_track_interpolate(track, t)


## How far `anim`'s track is from `value` at `t` [m, rad or scale].
func _apart(anim: Animation, track: int, t: float, value: Variant) -> float:
	var mine: Variant = _value(anim, track, t)
	if not mine is Quaternion:
		return mine.distance_to(value)
	# The angle between two turns from their components: angle_to() cannot tell an angle
	# under 0.0007 rad from none in single precision.
	var a := Vector4(mine.x, mine.y, mine.z, mine.w)
	var b := Vector4(value.x, value.y, value.z, value.w)
	return 2.0 * minf(a.distance_to(b), a.distance_to(-b))


## A document posed on another skeleton, or naming a clip already there, adds nothing.
func _refusals() -> void:
	var good := MotionMeta.read(Figure.BODY_CLIPS)
	var clip: String = Figure.PICK_CLIP
	var cases := {
		"another schema": func(doc: Dictionary) -> void: doc.schema = 2,
		"a bone resting elsewhere": func(doc: Dictionary) -> void: doc.skeleton.bones[3].translation[1] += 0.01,
		"a bone turned at rest": func(doc: Dictionary) -> void: doc.skeleton.bones[0].rotation = [0.0, 0.0, 0.0, 1.0],
		"a renamed bone": func(doc: Dictionary) -> void: doc.skeleton.bones[5].name = "arm_r_upper",
		"a bone under another parent": func(doc: Dictionary) -> void: doc.skeleton.bones[4].parent = "chest",
		"a bone fewer": func(doc: Dictionary) -> void: doc.skeleton.bones.pop_back(),
		"a v1 clip's name": func(doc: Dictionary) -> void:
			doc.clips = {"Interact_Kneel": doc.clips[clip]}
			doc.actions = {"Interact_Kneel": doc.actions[clip]},
		"a clip without its row": func(doc: Dictionary) -> void: doc.actions = {},
		"a track on an unknown bone": func(doc: Dictionary) -> void: doc.clips[clip].tracks["tail"] = {},
		"no clips": func(doc: Dictionary) -> void:
			doc.clips = {}
			doc.actions = {},
	}
	for label: String in cases:
		var rig := _body()
		var doc := good.duplicate(true)
		cases[label].call(doc)
		var refused := rig.add_clips(doc)
		print("%s: %s" % [label, refused])
		if refused == "" or rig.has_action(clip) or rig.meta.has(clip) or rig.anim_player.has_animation(clip):
			failures.append("%s was not refused whole: '%s'" % [label, refused])
		rig.free()
	var rig := _body()
	if rig.has_action(clip):
		failures.append("the GLB already has %s" % clip)
	var first := rig.add_clips(good.duplicate(true))
	var again := rig.add_clips(good.duplicate(true))
	print("added: '%s', added again: '%s'" % [first, again])
	if first != "" or not rig.has_action(clip) or again == "":
		failures.append("the committed clips: added '%s', added again '%s'" % [first, again])
	rig.free()


func _glb(path: String) -> Dictionary:
	var data := FileAccess.get_file_as_bytes(path)
	var size := data.decode_u32(12)
	return {"doc": JSON.parse_string(data.slice(20, 20 + size).get_string_from_utf8()), "bin": data.slice(28 + size)}


func _floats(glb: Dictionary, index: int) -> Array:
	var accessor: Dictionary = glb.doc.accessors[index]
	var view: Dictionary = glb.doc.bufferViews[int(accessor.bufferView)]
	var width: int = WIDTH[accessor.type]
	var start := int(view.get("byteOffset", 0)) + int(accessor.get("byteOffset", 0))
	var flat := (glb.bin as PackedByteArray).slice(start, start + int(accessor.count) * width * 4).to_float32_array()
	var rows := []
	for i in int(accessor.count):
		rows.append(Array(flat.slice(i * width, (i + 1) * width)))
	return rows


## One GLB animation in the shape of a v2 clip (tools/art/motion/v2_clips.py clip()).
func _clip(glb: Dictionary, animation: Dictionary) -> Dictionary:
	var tracks := {}
	var length := 0.0
	for channel: Dictionary in animation.channels:
		var sampler: Dictionary = animation.samplers[int(channel.sampler)]
		var times: Array = _floats(glb, int(sampler.input)).map(func(row: Array) -> float: return row[0])
		var values := _floats(glb, int(sampler.output))
		length = maxf(length, times[-1])
		var stepped: bool = sampler.interpolation == "STEP"
		if stepped and values.all(func(value: Array) -> bool: return value == values[0]):
			times = times.slice(0, 1)
			values = values.slice(0, 1)
		var bone: String = glb.doc.nodes[int(channel.target.node)].name
		if not tracks.has(bone):
			tracks[bone] = {}
		tracks[bone][channel.target.path] = {"times": times, "values": values, "stepped": stepped}
	return {"length": length, "tracks": tracks}
