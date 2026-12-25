extends RefCounted
## Forest pines from the plant collection (res://plants/plants.gd) and meadow tufts adapted from
## v1 ba6af630 src/view/meadow_3d.gd.
const Blocks := preload("res://explore/v1_look/blocks.gd")
const Plants := preload("res://plants/plants.gd")
## Heights and lowest boughs of the four forest pines in 1/32 m voxels, kept for approach boxes (picking.gd);
## chunk_test.gd verifies these stay aligned with the plant catalog and meshes.
const HEIGHTS := [43, 49, 54, 51]
const LOWEST := [9, 13, 20, 14]
const PINES := ["young", "grown", "old", "tall"]
const LEAVES := [Color("94a954"), Color("799741"), Color("a7af54")]


static func pine(variant: int) -> ArrayMesh:
	return Plants.mesh("pine", PINES[variant])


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
