extends RefCounted
## How the pelvis, the chest, the head, the hands and what they hold go to and fro as a figure walks on
## straight, over one stride.

const RigPose := preload("res://actor/rig_pose.gd")
const PARTS: Array[String] = ["pelvis", "chest", "head"]

## Frames looked at, and for each: {pelvis, chest, head: Vector3(pitch, yaw, roll) against the way it goes [deg],
## without what they look ahead by into a turn,
## tip, hand: where the weapon's end and the right hand are against the chest [m]}.
var frames: Array[Dictionary] = []
## Seconds of one stride, and between frames.
var stride := 0.0
var dt := 0.0
## Whether the world turns it, as it does the player, or it is handed where it goes, as everybody else.
var carried := true


## Walks `figure` for `settles` seconds and then looks at a stride.
func walk(figure: Node3D, speed: float, fps: float, settles: float) -> void:
	dt = 1.0 / fps
	for i in roundi(settles * fps):
		go(figure, speed)
	stride = 2.0 * float(figure.observe().step_length) / speed
	frames.clear()
	for i in ceili(stride * fps):
		go(figure, speed)
		frames.append(look(figure))


func go(figure: Node3D, speed: float) -> void:
	figure.off = 0.0 if carried else null
	figure.place(figure.position + Vector3(0.0, 0.0, speed * dt), 0.0, speed > 0.0)
	figure.advance(dt)


static func look(figure: Node3D) -> Dictionary:
	var sk: Skeleton3D = figure.skeleton()
	var into := RigPose.transform_under(sk, figure.body())
	var out := {}
	var turns := {}
	var looks := 0.0
	for part in PARTS:
		# The head goes with the chest.
		looks += float(figure._looks().get(part, 0.0))
		var bone := sk.find_bone(part)
		var turn := (into.basis * sk.get_bone_global_pose(bone).basis * sk.get_bone_global_rest(bone).basis.inverse() * into.basis.inverse()).orthonormalized()
		turns[part] = turn
		var ahead := turn * Vector3.BACK
		out[part] = Vector3(rad_to_deg(-asin(ahead.y)), rad_to_deg(atan2(ahead.x, ahead.z) - looks), rad_to_deg(asin((turn * Vector3.RIGHT).y)))
	var chest := Transform3D(turns.chest, into * sk.get_bone_global_pose(sk.find_bone("chest")).origin)
	out.hand = chest.affine_inverse() * (into * sk.get_bone_global_pose(sk.find_bone("hand_r")).origin)
	var held: MeshInstance3D = figure.weapon()
	var tip := into * sk.get_bone_global_pose(sk.find_bone("hand_r")).origin
	if held != null:
		var end := Vector3(0.0, held.mesh.get_aabb().end.y, 0.0)
		tip = figure.body().global_transform.affine_inverse() * (held.global_transform * end)
	out.tip = chest.affine_inverse() * tip
	return out


## The most between any two frames of what `of` tells of each, by axis.
func span(of: Callable) -> Vector3:
	var least := Vector3.INF
	var most := -Vector3.INF
	for frame in frames:
		var at: Vector3 = of.call(frame)
		least = least.min(at)
		most = most.max(at)
	return most - least


## The part of a yaw that comes once in a stride: [half its size, when it is greatest, as a share of the stride].
func yaw_wave(part: String) -> Array[float]:
	var sum := Vector2.ZERO
	for i in frames.size():
		var turn := TAU * i / frames.size()
		sum += Vector2(cos(turn), sin(turn)) * float(frames[i][part].y)
	return [sum.length() * 2.0 / frames.size(), fposmod(sum.angle() / TAU, 1.0)]


## How far behind the pelvis the chest turns: 0 as one, 180 against it [deg].
func chest_behind() -> float:
	return fposmod((yaw_wave("chest")[1] - yaw_wave("pelvis")[1]) * 360.0, 360.0)
