extends RefCounted
## How far a felled hero, with what is in the hand, still is from where it comes to lie.

const Fall := preload("res://actor/fall_body.gd")
const Probe := preload("res://actor/tests/body_probe.gd")
## How long the world goes on after the fall (rescue.rs REST_TICKS): rescue_test.gd and
## fall_rest_test.gd hold it to the world's own.
const TICKS := 135
## No part of it may have further to go once the world stands still [m].
const LEFT := 0.001


## The furthest any corner of the body or of what it holds has to go [m]. The next frame of
## the scene shows again what this frame did.
static func left(view: Node3D) -> float:
	var shown := points(view.player)
	var fall: Dictionary = view.combat._falls.get(0, {})
	view.player.present_combat(view.combat._visible[0], 1.0, false,
			{} if fall.is_empty() else {"run": fall.run, "seconds": Fall.END})
	return apart(shown, points(view.player))


static func points(player: Node3D) -> PackedVector3Array:
	var out := Probe.points(player.skeleton())
	var held: MeshInstance3D = player.weapon()
	if held != null:
		for corner in 8:
			out.append(held.global_transform * held.mesh.get_aabb().get_endpoint(corner))
	return out


static func apart(one: PackedVector3Array, other: PackedVector3Array) -> float:
	var most := 0.0 if one.size() == other.size() else INF
	for i in mini(one.size(), other.size()):
		most = maxf(most, one[i].distance_to(other[i]))
	return most
