extends RefCounted
## How far each joint of the hero is turned in the pose shown, and how far that is beyond what a living one
## goes to. The measures and the ranges are those of the plan "person" in tools/art/joints (measure.py,
## plans.py), which looks at clips; this looks at poses worked out at run time.

## As trained people measure the same joint of one person apart [degrees].
const TOLERANCE := 5.0
## A joint bent by less tells no side that it bends to [degrees].
const STRAIGHT := 20.0
## Measure, bone, the one above it, the one after it, the least and the most [degrees]. {s} is l and r.
const RANGES := {
	"knee": ["fold", "shin_{s}", "leg_{s}", "foot_{s}", -7.2, 154.5],
	"knee, aside": ["spun", "shin_{s}", "leg_{s}", "foot_{s}", -45.0, 45.0],
	"ankle": ["nod", "foot_{s}", "shin_{s}", "", -44.2, 80.7],
	"hip, ahead": ["ahead", "leg_{s}", "pelvis", "shin_{s}", -31.3, 149.6],
	"hip, out": ["out", "leg_{s}", "pelvis", "shin_{s}", -30.0, 45.0],
	"elbow": ["unfold", "arm_{s}_lo", "arm_{s}_up", "hand_{s}", -14.3, 161.0],
	"shoulder, behind": ["behind", "arm_{s}_up", "chest", "arm_{s}_lo", -INF, 60.0],
	"wrist, bent": ["palm", "hand_{s}", "arm_{s}_lo", "", -70.0, 80.0],
	"wrist, aside": ["thumb", "hand_{s}", "arm_{s}_lo", "", -30.0, 20.0],
	"forearm": ["twist", "hand_{s}", "arm_{s}_lo", "", -107.6, 93.6],
	"back, bowed": ["bow", "chest", "pelvis", "", -30.0, 90.0],
	"back, aside": ["lean", "chest", "pelvis", "", -35.0, 35.0],
	"back, round": ["round", "chest", "pelvis", "", -45.0, 45.0],
	"neck, bowed": ["bow", "head", "chest", "", -75.0, 50.0],
	"neck, aside": ["lean", "head", "chest", "", -45.0, 45.0],
	"neck, round": ["round", "head", "chest", "", -80.0, 80.0],
}

var _sk: Skeleton3D
var _into: Transform3D
## For each row of a joint and a side: [name, measure, bone, above, after, least, most, side].
var _rows: Array[Array] = []


func _init(skeleton: Skeleton3D) -> void:
	_sk = skeleton
	_into = Transform3D.IDENTITY
	for joint: String in RANGES:
		var row: Array = RANGES[joint]
		for side: String in ["l", "r"] if "{s}" in row[1] else [""]:
			var bones := [1, 2, 3].map(func(i: int) -> int: return _sk.find_bone(str(row[i]).format({"s": side})))
			_rows.append(["%s %s" % [joint, side], row[0], bones[0], bones[1], bones[2], row[4], row[5], -1.0 if side == "l" else 1.0])


## [[joint, degrees, how far beyond its range]] for all.
func measure() -> Array[Array]:
	var out: Array[Array] = []
	var poses: Array[Transform3D] = []
	var turns: Array[Basis] = []
	for bone in _sk.get_bone_count():
		poses.append(_sk.get_bone_global_pose(bone))
		turns.append((poses[bone].basis * _rest(bone).basis.inverse()).orthonormalized())
	for row in _rows:
		var angle := _angle(row, poses, turns)
		out.append([row[0], angle, maxf(maxf(angle - row[6], row[5] - angle) - TOLERANCE, 0.0)])
	return out


func _rest(bone: int) -> Transform3D:
	return _sk.get_bone_global_rest(bone)


func _angle(row: Array, poses: Array[Transform3D], turns: Array[Basis]) -> float:
	var bone: int = row[2]
	var above: int = row[3]
	var side: float = row[7]
	var against := turns[above].inverse() * turns[bone]
	match row[1]:
		"fold", "unfold", "spun":
			var along := (poses[bone].origin - poses[above].origin).normalized()
			var on := (poses[row[4]].origin - poses[bone].origin).normalized()
			var over := (turns[above] * Vector3.RIGHT).cross(along).normalized()
			var out := rad_to_deg(asin(clampf(on.dot(along.cross(over)), -1.0, 1.0)))
			var part := clampf((absf(out) - 30.0) / 60.0, 0.0, 1.0)
			var own := rad_to_deg(atan2(on.dot(over), on.dot(along))) * (1.0 - part * part * (3.0 - 2.0 * part))
			if row[1] == "spun":
				return side * rad_to_deg(atan2(out, absf(own))) if Vector2(own, out).length() > STRAIGHT else 0.0
			own *= -1.0 if row[1] == "unfold" else 1.0
			var whole := rad_to_deg(along.angle_to(on))
			if own >= 0.0:
				return whole
			return -whole if absf(out) <= -own else whole * own / absf(out)
		"nod":
			var turn := against.get_rotation_quaternion()
			var size := Vector3(turn.x, turn.y, turn.z).length()
			return rad_to_deg(angle_difference(0.0, 2.0 * atan2(size, turn.w))) * turn.x / size if size > 1e-9 else 0.0
		"ahead", "out", "behind":
			var way := turns[above].inverse() * (poses[row[4]].origin - poses[bone].origin).normalized()
			if row[1] == "ahead":
				return rad_to_deg(atan2(way.z, -way.y))
			return rad_to_deg(asin(clampf(-way.z if row[1] == "behind" else way.x * side, -1.0, 1.0)))
	# Against the one above: about its own length, and how that leans.
	var along := Vector3.UP if row[1] in ["bow", "lean", "round"] else (_rest(bone).origin - _rest(above).origin).normalized()
	var turn := against.get_rotation_quaternion()
	var about := angle_difference(0.0, 2.0 * atan2(Vector3(turn.x, turn.y, turn.z).dot(along), turn.w))
	if row[1] in ["twist", "round"]:
		return rad_to_deg(about) * (side if row[1] == "twist" else 1.0)
	var length := (against * along).rotated(along, -about)
	var over := along.cross(Vector3.RIGHT).normalized()
	var ways := Vector2(length.dot(over), length.dot(over.cross(along)))
	var lean := rad_to_deg(atan2(ways.length(), length.dot(along)))
	var shares := ways / ways.length() * lean if ways.length() > 1e-9 else Vector2(lean, 0.0)
	match row[1]:
		"bow":
			return -shares.x
		"thumb":
			return shares.x
		"palm":
			return -shares.y * side
	return shares.y
