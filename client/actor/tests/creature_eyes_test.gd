extends SceneTree
## However a creature dies, its lids shut and then its eyes are crosses, and no living pose shows
## them (tools/art/creatures/eyes.py puts both into the files, creature_figure.gd shows them where no death
## clip does). Which bodies have eyes is asked of the bodies: only those listed here have none.

const Creature := preload("res://actor/creature_figure.gd")
const Bodies := preload("res://actor/creature_bodies.gd")
const EnemyRecord := preload("res://actor/tests/enemy_record.gd")
const Fall := preload("res://actor/fall_body.gd")
const FallBlow := preload("res://actor/fall_blow.gd")
const FallGround := preload("res://actor/fall_ground.gd")

const ACTORS := "res://assets/v2/actors/"
const TICK := 1.0 / 64.0
const NO_EYES: Array[String] = ["lantern_wisp"]
const WAYS: Array[Vector3] = [Vector3.BACK, Vector3.FORWARD, Vector3.LEFT, Vector3.RIGHT]
const HIDDEN := 0.01


func _initialize() -> void:
	_run.call_deferred()


static func _open(_cell: Vector2i) -> Dictionary:
	return {"corners": Vector4.ZERO, "solid": false, "boxes": [] as Array[AABB]}


func _run() -> void:
	var faults: Array[String] = []
	var deaths := 0
	for kind: String in Bodies.ROWS:
		var body := _body(kind)
		var eyes: bool = body.bone_index.has("ko_eyes")
		body.free()
		if eyes == (kind in NO_EYES):
			faults.append("%s %s crosses for its eyes" % [kind, "has" if eyes else "has no"])
		if not eyes:
			continue
		faults.append_array(_living(kind))
		for way in _ways(kind):
			deaths += 1
			faults.append_array(_dying(kind, way))
	faults.append_array(_undriven())
	if faults.is_empty():
		faults.append_array(_rule_taken_out())
	if not faults.is_empty():
		for fault in faults:
			push_error(fault)
		quit(1)
		return
	print("creature_eyes: %d deaths end with crosses for eyes" % deaths)
	print("GOCCHA_TEST_OK")
	quit()


func _body(kind: String) -> Node3D:
	var body: Node3D = Creature.new(kind, 1)
	root.add_child(body)
	return body


## The ways a blow can throw it that make a difference, and none to be had.
func _ways(kind: String) -> Array[Vector3]:
	match Bodies.row(kind).fall:
		"overturn", "limp":
			return WAYS + ([Vector3.ZERO] as Array[Vector3])
	return [Vector3.ZERO]


func _show(body: Node3D, phase: String, seconds: float, span: float, hurt := {}) -> void:
	body.present(Vector3.ZERO, EnemyRecord.told({"phase": phase, "heading": 0.0}, body.kind), seconds / span, span, 100.0 + seconds, hurt)


static func _cross(body: Node3D) -> float:
	return body.skeleton.get_bone_pose_scale(body.bone_index.ko_eyes).x


## How far shut, by every lid it has. A bare skull has none.
static func _lids(body: Node3D) -> float:
	var shut := 1.0
	for lid: String in ["eyelids", "eyelid_tops"]:
		if body.bone_index.has(lid):
			var size: Vector3 = body.skeleton.get_bone_pose_scale(body.bone_index[lid])
			shut = minf(shut, size[size.min_axis_index()])
	return shut


## Every clip but a death, over its whole length.
func _living(kind: String) -> Array[String]:
	var out: Array[String] = []
	var body := _body(kind)
	for clip: String in body.anim_player.get_animation_list():
		if clip.begins_with("Death"):
			continue
		var worst := _alive_in(body, clip)
		if worst > HIDDEN:
			out.append("%s shows its crosses alive, in %s: %.3f" % [kind, clip, worst])
	body.free()
	return out


static func _alive_in(body: Node3D, clip: String) -> float:
	var length: float = body.anim_player.get_animation(clip).length
	var worst := 0.0
	for frame in ceili(length / TICK) + 1:
		body.anim_player.play(clip)
		body.anim_player.seek(minf(frame * TICK, length), true)
		worst = maxf(worst, _cross(body))
	return worst


func _dying(kind: String, way: Vector3) -> Array[String]:
	var body := _body(kind)
	_show(body, "idle", 0.0, 1.0)
	var end: float = body.fall_seconds
	var hurt := {} if way == Vector3.ZERO else {"push": way}
	var run: Variant = null
	if body.falls_limp() and way != Vector3.ZERO:
		var blow := FallBlow.new()
		blow.motion = way
		blow.toward = way
		blow.at = Vector3.UP * body.chest - way * 0.15
		blow.force = 1.0
		run = body.fall_by(blow, FallGround.new(Vector3.ZERO, _open), Vector3.ZERO, 0.0)
	var out: Array[String] = []
	for tick in ceili(end / TICK) + 1:
		var seconds := minf(tick * TICK, end)
		if run != null:
			run.pose_at(seconds)
			hurt = {"fall": {"run": run, "seconds": seconds}}
		_show(body, "fallen", seconds, end, hurt)
		if out.is_empty() and _cross(body) > _lids(body) + HIDDEN and body.bone_index.has("eyelids"):
			out.append("%s has crosses over open eyes %.2f s into its death" % [kind, seconds])
	out.append_array(_dead(body, "%s thrown %s" % [kind, way]))
	_show(body, "idle", 0.5, 1.0)
	_show(body, "idle", 0.99, 1.0)
	if _cross(body) > HIDDEN:
		out.append("%s stands up again with crosses for eyes" % kind)
	body.free()
	return out


static func _dead(body: Node3D, what: String) -> Array[String]:
	var out: Array[String] = []
	if _lids(body) < 0.95:
		out.append("%s lies with open eyes: its lids are at %.2f" % [what, _lids(body)])
	if _cross(body) < 0.95:
		out.append("%s lies without crosses for eyes: %.4f" % [what, _cross(body)])
	return out


## Bodies that no clip of their own moves yet have both too, and they are out of sight until something shows them.
func _undriven() -> Array[String]:
	var out: Array[String] = []
	for file in ResourceLoader.list_directory(ACTORS):
		if not file.ends_with("_body.glb"):
			continue
		var model: Node3D = (load(ACTORS + file) as PackedScene).instantiate()
		var skeleton: Skeleton3D = model.find_children("*", "Skeleton3D", true, false)[0]
		var bone := skeleton.find_bone("ko_eyes")
		if bone < 0:
			out.append("%s has no crosses for its eyes" % file)
		elif skeleton.get_bone_pose_scale(bone).x > HIDDEN:
			out.append("%s shows its crosses as it stands" % file)
		model.free()
	return out


## What this test is worth: each body whose death clip keeps them hidden is caught, and so is one whose
## living clip shows them.
func _rule_taken_out() -> Array[String]:
	var out: Array[String] = []
	for kind: String in Bodies.ROWS:
		var row := Bodies.row(kind)
		if row.fall != "clip" or kind in NO_EYES:
			continue
		for clip: String in [row.death, row.idle]:
			var body := _body(kind)
			var animation: Animation = body.anim_player.get_animation(clip).duplicate()
			var track := animation.find_track(_track_of_crosses(animation), Animation.TYPE_SCALE_3D)
			for key in animation.track_get_key_count(track):
				animation.track_set_key_value(track, key, Vector3.ONE * (0.0005 if clip == row.death else 1.0))
			var library: AnimationLibrary = body.anim_player.get_animation_library("")
			library.remove_animation(clip)
			library.add_animation(clip, animation)
			var caught := _alive_in(body, clip) > HIDDEN
			if clip == row.death:
				_show(body, "idle", 0.0, 1.0)
				_show(body, "fallen", body.fall_seconds, body.fall_seconds)
				caught = not _dead(body, kind).is_empty()
			body.free()
			if not caught:
				out.append("%s passes with its crosses the wrong way round in %s" % [kind, clip])
	return out


static func _track_of_crosses(animation: Animation) -> NodePath:
	for track in animation.get_track_count():
		if str(animation.track_get_path(track)).ends_with(":ko_eyes"):
			return animation.track_get_path(track)
	return NodePath()
