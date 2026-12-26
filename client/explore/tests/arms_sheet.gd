extends SceneTree
## Hand-held weapons beside the hero, all to one scale, under the game's own light. Nothing here is
## part of the game. Run through tools/offscreen/run.sh; user arguments are the weapons' looks, then
##   --materials=<id>,<id>   a row for each (iron,mithril)
##   --held                  each in the hero's hand instead
##   --blow                  the same as its blow lands
##   --walk                  the same in the middle of a walk
##   --twist                 the same with the chest turned as far as somebody looks round
##   --body=<look>           what the hero wears with it
##   --turn=<degrees>        which way each faces: 0 to the eye, 90 to the right (45)
## Writes /out/arms.png, and says of every blow where the other hand is along the weapon.

const Daylight := preload("res://explore/daylight.gd")
const ItemLook := preload("res://explore/item_look.gd")
const PERSON := preload("res://actor/protagonist_figure.tscn")
const FONT := preload("res://assets/MPLUSRounded1c-Medium.ttf")
const NOON := 12 * 60
const GROUND := Color("6d7a4f")
const HEAD := 0.84375
const GAP := 0.09
## Between two rows on the ground, so that nothing in front hides what is behind.
const ROWS := 2.7
const COLUMNS := 5
const WALK := 2.4
const TWIST := 0.33

var _looks: PackedStringArray = []
var _materials: PackedStringArray = ["iron", "mithril"]
var _held := false
var _blow := false
var _walk := false
var _twist := false
var _turn := PI * 0.25
var _body := ""


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--materials="):
			_materials = argument.get_slice("=", 1).split(",")
		elif argument.begins_with("--body="):
			_body = argument.get_slice("=", 1)
		elif argument.begins_with("--turn="):
			_turn = deg_to_rad(float(argument.get_slice("=", 1)))
		elif argument == "--held":
			_held = true
		elif argument in ["--blow", "--walk", "--twist"]:
			_held = true
			_blow = argument == "--blow"
			_walk = argument == "--walk"
			_twist = argument == "--twist"
		elif not argument.begins_with("--"):
			_looks.append(argument)
	for look in _looks:
		if not ItemLook.has_model(look):
			push_error("no model %s" % look)
			quit(1)
			return
	var light := Daylight.new()
	root.add_child(light)
	root.add_child(light.sun)
	light._apply(Daylight.look(NOON, false))
	var ground := MeshInstance3D.new()
	var flat := PlaneMesh.new()
	flat.size = Vector2(40, 40)
	ground.mesh = flat
	var grass := StandardMaterial3D.new()
	grass.albedo_color = GROUND
	ground.material_override = grass
	root.add_child(ground)
	var wide := _hold() if _held else _lay()
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.keep_aspect = Camera3D.KEEP_WIDTH
	const TALL := 1.2
	var rows := ceili(float(_looks.size()) / COLUMNS) if _held else _materials.size()
	var shape := Vector2(root.size)
	camera.size = maxf(wide + 2.0 * GAP, TALL * rows * shape.x / shape.y)
	camera.rotation_degrees.x = -24.0
	root.add_child(camera)
	camera.position = Vector3(wide / 2.0, 0.5, 0.0) + camera.basis.z * 6.0
	camera.make_current()
	for _frame in 6:
		await process_frame
	await RenderingServer.frame_post_draw
	var saved := root.get_texture().get_image().save_png("/out/arms.png")
	light.lamp.free()
	for node: Node in root.get_children():
		node.queue_free()
	await process_frame
	if saved != OK:
		quit(1)
		return
	print("GOCCHA_ARMS_SHEET_OK")
	quit()


## The weapons upright on the ground, a row for each material, the hero at the left end of every row.
func _lay() -> float:
	var wide := 0.0
	for row in _materials.size():
		var back := ((_materials.size() - 1) * 0.5 - row) * -ROWS
		var person: Node3D = PERSON.instantiate()
		root.add_child(person)
		person.place(Vector3(0.22, 0.0, back), 0.0)
		var x := 0.5
		for look in _looks:
			var piece := MeshInstance3D.new()
			piece.mesh = ItemLook.mesh(look, _materials[row])
			var box := piece.mesh.get_aabb()
			piece.position = Vector3(x + GAP - box.position.x, -box.position.y, back)
			root.add_child(piece)
			x += maxf(box.size.x, 0.2) + 2.0 * GAP
			_say("%s\n%d cm" % [look, roundi(box.size.y / HEAD * 170.0)], Vector3(x - GAP - maxf(box.size.x, 0.2) * 0.5, 0.02, back + 0.32))
		wide = maxf(wide, x)
	return wide


## The hero with each, in as many rows as they need: ready, or with --blow as the blow lands.
func _hold() -> float:
	const APART := 1.25
	var rows := ceili(float(_looks.size()) / COLUMNS)
	for index in _looks.size():
		var look := _looks[index]
		var person: Node3D = PERSON.instantiate()
		root.add_child(person)
		var at := Vector3((index % COLUMNS + 0.4) * APART, 0.0, (index / COLUMNS - (rows - 1) * 0.5) * ROWS)
		person.wear({"hand": look, "body": _body, "hand_material": _materials[0], "body_material": "iron"})
		person.place(at, _turn)
		if _blow:
			# It would go on to its stance before the picture is taken.
			person.auto_advance = false
			person.present_combat({"phase": "strike", "position": at, "heading": _turn}, 0.0, true)
			var weapon: MeshInstance3D = person.weapon()
			var bones: Skeleton3D = person.skeleton()
			var other := bones.global_transform * bones.get_bone_global_pose(bones.find_bone("hand_l"))
			print("%s: the other hand is at cell %s of it" % [look, weapon.global_transform.affine_inverse() * other.origin * 128.0])
		elif _walk or _twist:
			person.auto_advance = false
			for i in 60:
				if _walk:
					person.place(at + Vector3(sin(_turn), 0.0, cos(_turn)) * (i - 59) * WALK / 60.0, _turn, true)
				person.advance(1.0 / 60.0)
			if _twist:
				person._rig.pose.rotate_model_space({"chest": Quaternion(Vector3.UP, TWIST)}, PackedStringArray())
				person._hold_haft(1.0) if person._gear.is_in_both_hands() else null
				person._rig.sync_attachments()
		_say(look, at + Vector3(0.0, 0.02, 0.4))
	return minf(_looks.size(), COLUMNS) * APART


func _say(text: String, at: Vector3) -> void:
	var label := Label3D.new()
	label.text = text
	label.font = FONT
	label.font_size = 40
	label.pixel_size = 0.0011
	label.outline_size = 14
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = true
	label.position = at
	root.add_child(label)
