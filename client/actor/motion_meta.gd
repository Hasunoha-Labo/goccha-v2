extends RefCounted
## Reads a v1 motion_meta.json (schema 3): clip windows, events, loops, stride
## data, sockets and the skin contract's limb chains. Everything the figure
## times comes from here, so a rebuilt GLB only needs its matching meta file.
## Ported from v1 src/view/voxel_motion_schema.gd @ ba6af630.

var data: Dictionary
var fps := 30.0


static func open(path: String) -> RefCounted:
	var meta := new()
	meta.data = read(path)
	meta.fps = float(meta.data.fps)
	return meta


## A JSON document of the motion data: a motion meta, or the clips authored in v2, whose rows
## the rig adds to `actions` (rig.gd add_clips) so that they are read like any other.
static func read(path: String) -> Dictionary:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	assert(parsed is Dictionary, "motion data %s is not a JSON object" % path)
	return parsed


func entry(clip: String) -> Dictionary:
	var actions: Dictionary = data.get("actions", {})
	return actions.get(clip, {})


func has(clip: String) -> bool:
	return not entry(clip).is_empty()


func is_looping(clip: String) -> bool:
	return entry(clip).get("loop", false) == true


func is_grounded(clip: String) -> bool:
	return str(entry(clip).get("elevation_mode", "ground")) == "ground"


func playback_speed(clip: String) -> float:
	return float(entry(clip).get("playback_speed", 1.0))


func stride_cycles(clip: String) -> int:
	return maxi(1, int(entry(clip).get("stride_cycles", 1)))


func start_phases(clip: String) -> PackedFloat32Array:
	return PackedFloat32Array(entry(clip).get("start_phases", []))


func cycle_distances(clip: String) -> Array:
	var motion: Dictionary = entry(clip).get("locomotion", {})
	return motion.get("cycle_distances_m", [])


## (start, length) of the play range in seconds. A looping window includes the
## frame that closes the loop back to the first pose.
func play_range_seconds(clip: String, clip_seconds: float, looping: bool) -> Vector2:
	var play_range: Array = entry(clip).play_range
	var first: float = play_range[0]
	var last: float = float(play_range[1]) + (1.0 if looping else 0.0)
	var start := clampf(first / fps, 0.0, clip_seconds)
	var end := clampf(last / fps, start, clip_seconds)
	return Vector2(start, end - start)


## Events in time order as {name, frame, t, socket, fx}; t is seconds from the
## start of the play range at authored speed. Events outside the window drop.
func events(clip: String, window_seconds: float) -> Array[Dictionary]:
	var action := entry(clip)
	var first: float = action.play_range[0]
	var out: Array[Dictionary] = []
	for named in _event_items(action.get("events", {})):
		var frame: float = named.frame
		var t := (frame - first) / fps
		if t < -0.0005 or t > window_seconds + 0.0005:
			continue
		out.append({
			"name": str(named.name),
			"frame": frame,
			"t": clampf(t, 0.0, window_seconds),
			"socket": str(named.get("socket", "")),
			"fx": str(named.get("fx", "")),
		})
	out.sort_custom(event_before)
	return out


static func event_before(a: Dictionary, b: Dictionary) -> bool:
	if a.t != b.t:
		return a.t < b.t
	return a.name == "telegraph_hold" and b.name != "telegraph_hold"


static func _event_items(raw: Variant) -> Array[Dictionary]:
	var items: Array[Dictionary] = []
	if raw is Array:
		for item: Dictionary in raw:
			items.append(item)
		return items
	var by_name: Dictionary = raw
	for event_name: String in by_name:
		var value: Variant = by_name[event_name]
		var given: Dictionary = value if value is Dictionary else {"frame": value}
		items.append(given.merged({"name": event_name}, true))
	return items


## A runtime socket (weapon, offhand, ...) or, failing that, a VFX socket.
func socket(socket_name: String) -> Dictionary:
	for table: String in ["runtime_sockets", "vfx_sockets"]:
		var sockets: Dictionary = data.get(table, {})
		var found: Dictionary = sockets.get(socket_name, {})
		if found.has("bone"):
			return found
	return {}


func vfx_socket(socket_name: String) -> Dictionary:
	for table: String in ["vfx_sockets", "runtime_sockets"]:
		var sockets: Dictionary = data.get(table, {})
		var found: Dictionary = sockets.get(socket_name, {})
		if found.has("bone"):
			return found
	return {}


static func socket_transform(sock: Dictionary) -> Transform3D:
	var q: Array = sock.godot_quat_xyzw
	var p: Array = sock.godot_position
	return Transform3D(
		Basis(Quaternion(q[0], q[1], q[2], q[3]).normalized()), Vector3(p[0], p[1], p[2])
	)


func _rule(region: String) -> Dictionary:
	var contract: Dictionary = data.get("wearable_skin_contract", {})
	var rules: Dictionary = contract.get("rules", {})
	return rules.get(region, {})


## Foot, shin, thigh (and pelvis) of one leg.
func leg_chain(side: String) -> Array[String]:
	var chain: Array[String] = []
	chain.assign(_rule("leg_" + side).get("chain", []))
	return chain


## Forearm, upper arm of one arm.
func arm_bones(side: String) -> Array[String]:
	var bones: Array[String] = []
	bones.assign(_rule("arm_" + side).get("bones", []))
	return bones


func fist_bone(side: String) -> String:
	return str(_rule("arm_" + side).get("fist_bone", "hand_" + side))


func leg_extension_cells() -> float:
	var contract: Dictionary = data.get("wearable_skin_contract", {})
	return float(contract.get("leg_extension_cells", 0.0))


func mouth() -> Dictionary:
	return data.get("mouth", {})
