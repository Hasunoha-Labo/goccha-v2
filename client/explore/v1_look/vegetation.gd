extends RefCounted
## Adapted from v1 ba6af630 src/view/pine_3d.gd and src/view/meadow_3d.gd.
const Blocks := preload("res://explore/v1_look/blocks.gd")
const HEIGHTS := [43, 49, 54, 51]
const LOWEST := [9, 13, 20, 14]
const SPREAD := [11, 13, 11, 13]
const BARK := Color("634533")
const NEEDLES := [Color("35593f"), Color("426143"), Color("345746"), Color("415e39")]
const SHOOT := Color("92ad58")
## How much of a tree stays solid, its boughs too, when it stands before a body that has to be
## seen [m above the ground it is planted in]: what the plants of #264 are made for.
const FOOT := 0.3132
const LEAVES := [Color("94a954"), Color("799741"), Color("a7af54")]


## All of it, or only what lies between two heights [m].
static func pine(variant: int, from := -INF, to := INF) -> ArrayMesh:
	var tree := Blocks.new()
	tree.cut_below = from
	tree.cut_above = to
	var rng := RandomNumberGenerator.new()
	rng.seed = 8723 + variant
	var height: int = HEIGHTS[variant]
	var bottom: int = LOWEST[variant]
	var base: Color = NEEDLES[variant]
	_box(tree, Vector3.ZERO, 3, -4, 4, BARK.darkened(0.24))
	_box(tree, Vector3.ZERO, 2, 4, bottom + 9, BARK)
	_box(tree, Vector3.ZERO, 1.25, bottom + 9, height - 4, BARK.lightened(0.07))
	for i in 4:
		var root := Vector3.RIGHT.rotated(Vector3.UP, i * PI / 2)
		var tip := root * rng.randi_range(4, 6) + root.cross(Vector3.UP) * rng.randi_range(-1, 1)
		tree.voxel(Vector3.ZERO.min(tip) - Vector3(1, 4, 1),
				Vector3.ZERO.max(tip) + Vector3(1, 0.9 + i * 0.23, 1), BARK.darkened(0.13))
	var tiers := 3 if variant == 2 else 4
	for level in tiers:
		var fraction := float(level) / tiers
		var y := roundf(lerpf(bottom, height - 7, fraction))
		var reach := lerpf(SPREAD[variant], 4.0, fraction)
		var shade := base.lerp(SHOOT, fraction * 0.57)
		var count := 5 if level < 2 else 4
		for branch in count:
			var angle := TAU * branch / count + level * 0.88 + rng.randf_range(-0.21, 0.21)
			var dir := Vector3(cos(angle), 0, sin(angle))
			var length := reach * rng.randf_range(0.77, 1.03)
			var at := Vector3.UP * (y + rng.randi_range(-1, 1) + branch * 0.13)
			_bough(tree, at, dir, length, shade.lightened(rng.randf_range(0.0, 0.08)))
	_box(tree, Vector3.ZERO, 3.5, height - 10, height - 4, base.lerp(SHOOT, 0.52))
	_box(tree, Vector3.ZERO, 2, height - 4, height - 1, base.lerp(SHOOT, 0.76))
	_box(tree, Vector3.ZERO, 1, height - 1, height, SHOOT)
	return tree.mesh()


static func _box(
	tree: Blocks, center: Vector3, half: float, low: float, high: float, tone: Color
) -> void:
	tree.voxel(center + Vector3(-half, low, -half), center + Vector3(half, high, half), tone)


static func _bough(tree: Blocks, at: Vector3, dir: Vector3, length: float, tone: Color) -> void:
	var elbow := at + (dir * length * 0.5).round()
	var outer := at + (dir * length * 0.81).round()
	var breadth := clampf(length * 0.33, 2.5, 4.0)
	tree.voxel(
		at.min(elbow) - Vector3(0.8, 0.7, 0.8),
		at.max(elbow) + Vector3(0.8, 0.8, 0.8),
		BARK.darkened(0.23)
	)
	_box(tree, elbow, breadth, -0.5, 5.5, tone)
	_box(tree, outer, breadth * 0.83, -2.5, 2.5, tone.darkened(0.07))
	if dir.x > 0.0 or dir.z < 0.0:
		_box(tree, outer + dir * 1.25, breadth * 0.52, 2.5, 4.0, tone.lerp(SHOOT, 0.24))


static func meadow(variant: int) -> ArrayMesh:
	var blades := Blocks.new()
	var rng := RandomNumberGenerator.new()
	rng.seed = 45231 + variant
	for cluster in 4:
		var a := variant * 1.8 + cluster * 2.4
		var at := Vector3(cos(a), 0, sin(a)) * rng.randf_range(0.05, 0.36)
		for i in 5:
			var angle := i * 2.4 + rng.randf_range(-0.4, 0.4)
			var dir := Vector3(cos(angle), 0, sin(angle))
			var side := Vector3(-dir.z, 0, dir.x) * rng.randf_range(0.011, 0.024)
			var height := (0.11 + 0.05 * variant) * rng.randf_range(0.63, 1.1)
			var tip := at + Vector3.UP * height + dir * height * 0.58
			var foot := at + dir * 0.035 - Vector3.UP * 0.04
			var tone: Color = LEAVES[variant].lerp(Color("c4c974"), rng.randf_range(0.0, 0.31))
			blades.tri(foot - side, foot + side, tip, tone)
			blades.tri(foot + side, foot - side, tip, tone)
		if variant == 2 and cluster < 2:
			var head := at + Vector3.UP * 0.25
			blades.box(at - Vector3(0.012, 0.03, 0.012), head + Vector3(0.012, 0, 0.012), Color("59743b"))
			blades.box(head - Vector3(0.045, 0, 0.045), head + Vector3(0.045, 0.05, 0.045), Color("ecaa37"))
	return blades.mesh()
