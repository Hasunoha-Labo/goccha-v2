extends RefCounted
## Human-relative sizes for public appearance keys (#138). The data, its reference
## figure and its tolerance live only in res://assets/human_scale.json, which
## tools/art/human_scale.py derives from the rendered rig and checks.
##
## Each row has a physical size beside the protagonist and an optional display
## multiplier (owner decision: small items show larger, at most 3x). target() is the
## displayed longest side, physical() the size in the world. factor() takes the raw,
## unrotated AABB size of the mesh that will be shown, in world units, and returns
## the uniform scale that makes its longest side the displayed target. A mesh already
## within tolerance gets exactly 1.0, so apply the factor once, where the shared mesh
## is made, and never again downstream.

const DATA := "res://assets/human_scale.json"

static var _targets: Dictionary[String, float] = {}
static var _displays: Dictionary[String, float] = {}
static var _tolerance := -1.0


## Whether `appearance` has a registered human-relative size.
static func has(appearance: String) -> bool:
	return _load() and _targets.has(appearance)


## The displayed longest side in world units, or 0.0 when unregistered.
static func target(appearance: String) -> float:
	return _targets.get(appearance, 0.0) if _load() else 0.0


## The longest side beside the protagonist, before display enlargement; 0.0 when unregistered.
static func physical(appearance: String) -> float:
	return target(appearance) / _displays[appearance] if has(appearance) else 0.0


## Why factor() would fall back to 1.0 for these arguments, or "" when it would not.
static func problem(appearance: String, source_size: Vector3) -> String:
	if not _load():
		return "unreadable %s" % DATA
	if not _targets.has(appearance):
		return "unregistered appearance '%s'" % appearance
	for axis in 3:
		if not is_finite(source_size[axis]) or source_size[axis] < 0.0:
			return "invalid source size %s" % source_size
	if _longest(source_size) <= 0.0:
		return "empty source size %s" % source_size
	return ""


## The positive uniform scale for a raw mesh of `source_size`. Unregistered keys and
## invalid sizes leave the mesh unscaled (1.0) with a warning; check problem() first.
static func factor(appearance: String, source_size: Vector3) -> float:
	var failure := problem(appearance, source_size)
	if failure != "":
		push_warning("human_scale: " + failure)
		return 1.0
	var ratio: float = _targets[appearance] / _longest(source_size)
	return 1.0 if absf(1.0 / ratio - 1.0) <= _tolerance else ratio


static func _longest(size: Vector3) -> float:
	return maxf(size.x, maxf(size.y, size.z))


static func _load() -> bool:
	if _tolerance >= 0.0:
		return true
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(DATA))
	if not parsed is Dictionary or parsed.get("schema") != "goccha.human_scale" or parsed.get("version") != 1.0:
		push_error("human_scale: %s is not goccha.human_scale version 1" % DATA)
		return false
	var height: Variant = parsed.get("reference", {}).get("standing_height")
	var tolerance: Variant = parsed.get("tolerance")
	var rows: Variant = parsed.get("appearances")
	if not (height is float and height > 0.0 and tolerance is float and tolerance >= 0.0 and tolerance < 0.5 and rows is Dictionary):
		push_error("human_scale: %s has no valid reference, tolerance or appearances" % DATA)
		return false
	var targets: Dictionary[String, float] = {}
	var displays: Dictionary[String, float] = {}
	for key: Variant in rows:
		var row: Dictionary = rows[key] if rows[key] is Dictionary else {}
		var ratio: Variant = row.get("ratio")
		var display: Variant = row.get("display", 1.0)
		if not (key is String and ratio is float and is_finite(ratio) and ratio > 0.0
				and display is float and is_finite(display) and display >= 1.0):
			push_error("human_scale: %s has an invalid row '%s'" % [DATA, key])
			return false
		targets[key] = ratio * display * height
		displays[key] = display
	_targets = targets
	_displays = displays
	_tolerance = tolerance
	return true
