extends SceneTree
## Whatever is worn, over whatever lattice (worn_piece.gd, look_surfaces.gd): every piece there is and the made-up
## ones of worn_samples.gd, alone and in every set that goes together, whole and broken. What must always hold:
##   the body under it is what tools/art/worn.py made the piece for, and nothing stands in one place twice;
##   the arms move out by what is widest beside the trunk and thickest inside an arm together;
##   all of a piece is drawn, and nothing of it from another piece;
##   it bends as the body does: a corner of it goes with the bones that the body has in that place, and all
##   over a face stays within GAP of where they take it. That is not nothing for the body's own faces either:
##   the graphics card shares the bones out over two triangles;
##   a piece breaks as its model on the floor does.
## The controls that must fail: a face laid over the elbow in one piece, and one that has the bones of a row beside.

const BrokenShape := preload("res://explore/broken_shape.gd")
const Figure := preload("res://actor/protagonist_figure.gd")
const PosedBody := preload("res://actor/tests/posed_body.gd")
const Runner := preload("res://explore/tests/case_runner.gd")
const SkinContract := preload("res://actor/skin_contract.gd")
const WornBody := preload("res://actor/worn_body.gd")
const WornPiece := preload("res://actor/worn_piece.gd")
const WornSamples := preload("res://actor/tests/worn_samples.gd")
const VOXEL := PosedBody.VOXEL
## In cells of the body, in a moment of any clip, and with every joint turned at random by up to half a radian more.
const GAP := {"clip": 0.1, "turned": 0.15}

var bodies := PosedBody.new()
var figure: Node3D
var rng := RandomNumberGenerator.new()


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	rng.seed = 138
	figure = Figure.new()
	figure.auto_advance = false
	root.add_child(figure)
	figure.teleport(Vector3.ZERO, 0.0)
	figure.advance(1.0 / 60.0)
	WornSamples.take()
	await Runner.run(self, [_the_body_under_it_is_the_tools, _a_set_moves_the_arms_and_stands_beside_itself,
			_all_of_it_is_drawn, _it_bends_as_the_body, _it_breaks_as_on_the_floor],
			func() -> void: pass, func(count: int) -> String: return "worn pieces: %d cases" % count)


static func _sets() -> Array[Array]:
	var out := WornSamples.sets()
	for key in WornPiece.keys():
		if not WornSamples.take().has(key):
			out.append_array([[[key, false]], [[key, true]]])
	return out


func _the_body_under_it_is_the_tools() -> String:
	var data := WornBody.data()
	for key in WornPiece.keys():
		var doc: Dictionary = WornSamples.take()[key] if WornSamples.take().has(key) \
			else JSON.parse_string(FileAccess.get_file_as_string(WornPiece.FOLDER + key + ".json"))
		for broken: bool in [false, true]:
			var lines := PackedStringArray()
			var under := WornBody.under("", [[key, broken]])
			for cell: Vector3i in under:
				lines.append("%d,%d,%d,%s,%s" % [cell.x, cell.y, cell.z, data.materials[under[cell][0]], data.regions[under[cell][1]]])
			lines.sort()
			var due: Array = doc["broken" if broken else "whole"].under
			if lines.size() != int(due[0]) or "\n".join(lines).sha256_text() != due[1]:
				return "%s%s leaves %d cells of the wanderer, by the tool %d or others" % ["broken " if broken else "", key, lines.size(), due[0]]
	return ""


func _a_set_moves_the_arms_and_stands_beside_itself() -> String:
	var bare := WornBody.cells("")
	for worn in _sets():
		var wide := Vector2.ZERO
		var inner := Vector2.ZERO
		for one: Array in worn:
			wide = wide.max(WornPiece.of(one[0]).wide)
			inner = inner.max(WornPiece.of(one[0]).inner)
		var room := WornPiece.room(worn)
		if Vector2(room) < wide + inner or room.x - wide.x - inner.x >= 1.0 or room.y - wide.y - inner.y >= 1.0:
			return "%s moves the arms by %s for %s and %s" % [worn, room, wide, inner]
		var under := WornBody.under("", worn)
		for one: Array in worn:
			var piece := WornPiece.of(one[0])
			var more := WornPiece.further(piece, room)
			for cell in piece.shape(one[1]).fills:
				var at := cell + (WornPiece._aside(cell.x, more) if piece.shape(one[1]).fills[cell] else Vector3i.ZERO)
				if under.has(at):
					return "%s: the body stands in %s at %s, %s" % [worn, one, at, under[at]]
		var body := 0
		for cell: Vector3i in under:
			body += int(under[cell][2] == WornPiece.Kind.BODY)
		if body < bare.values().filter(func(entry: Array) -> bool: return entry[2] == WornPiece.Kind.BODY).size():
			return "%s takes some of the body away" % [worn]
	return ""


## Every face the file has, as far out as the arms are, in a surface of its own piece.
func _all_of_it_is_drawn() -> String:
	for worn in _sets():
		figure.body().put_on(worn, true)
		var mesh: ArrayMesh = figure.body_mesh().mesh
		var drawn := {}
		var surfaces := {}
		for surface in mesh.get_surface_count():
			var name := mesh.surface_get_name(surface)
			var key := WornBody.piece_of(name)
			surfaces[key] = surfaces.get(key, 0) + 1
			var faces := mesh.surface_get_arrays(surface)
			for i in range(0, faces[Mesh.ARRAY_INDEX].size(), 3):
				var a: Vector3 = faces[Mesh.ARRAY_VERTEX][faces[Mesh.ARRAY_INDEX][i]]
				var b: Vector3 = faces[Mesh.ARRAY_VERTEX][faces[Mesh.ARRAY_INDEX][i + 1]]
				var c: Vector3 = faces[Mesh.ARRAY_VERTEX][faces[Mesh.ARRAY_INDEX][i + 2]]
				var out := (b - a).cross(c - a) * 0.5
				if out.dot(faces[Mesh.ARRAY_NORMAL][faces[Mesh.ARRAY_INDEX][i]]) >= 0.0:
					return "%s: a face of %s looks inwards" % [worn, name]
				drawn[key] = drawn.get(key, 0.0) + (absf(out.x) + absf(out.z) if absf(out.y) < 1e-9 else absf(out.y))
		for one: Array in worn:
			var piece := WornPiece.of(one[0])
			var area := 0.0
			var faces := piece.shape(one[1]).faces
			for i in range(0, faces.size(), 8):
				var high := float(faces[i + 5])
				var wide := float(faces[i + 4])
				# The arms and the legs are longer than their cells are high.
				var low := float(faces[i + 3] if faces[i] < 2 else faces[i + 2]) / piece.ratio
				var tall := (high if faces[i] < 2 else wide) / piece.ratio
				if faces[i] >= 4:
					area += wide * high / piece.ratio ** 2
				else:
					area += (wide if faces[i] < 2 else high) / piece.ratio * (_height(low + tall, faces[i + 7]) - _height(low, faces[i + 7]))
			if absf(drawn.get(one[0], 0.0) / VOXEL ** 2 - area) > area * 1e-3:
				return "%s: %.2f cells of %s are drawn, not %.2f" % [worn, drawn.get(one[0], 0.0) / VOXEL ** 2, one, area]
			if surfaces.get(one[0], 0) > piece.surfaces.size():
				return "%s: %s is drawn in %d surfaces" % [worn, one, surfaces[one[0]]]
			drawn.erase(one[0])
		drawn.erase("")
		if not drawn.is_empty():
			return "%s: %s is drawn as well" % [worn, drawn.keys()]
	figure.body().put_on([], true)
	return ""


## The height of a place between two rows, as the body has it.
func _height(z: float, region: int) -> float:
	return lerpf(bodies.contract.fitted_height(floorf(z), region), bodies.contract.fitted_height(ceilf(z), region), z - floorf(z))


func _row(height: float, region: int) -> int:
	var row := 0
	while _height(row + 1, region) * VOXEL <= height:
		row += 1
	return row


func _it_bends_as_the_body() -> String:
	var skeleton: Skeleton3D = figure.skeleton()
	var most := {"clip": 0.0, "turned": 0.0}
	var tried := 0
	for worn in _sets():
		# Which pieces go together changes nothing of the bones, so the sets of one and the fullest do.
		if worn.size() == 2:
			continue
		figure.body().put_on(worn, true)
		var points: Array[Array] = []
		for face in bodies.worn_faces(figure):
			for at: Vector2 in [Vector2.ZERO, Vector2(1, 0), Vector2(1, 1), Vector2(0, 1), Vector2(rng.randf(), rng.randf()), Vector2(rng.randf(), rng.randf())]:
				var point := _as_drawn(face, at)
				points.append([point, _as_the_body(face, point[0]), at.x in [0.0, 1.0] and at.y in [0.0, 1.0]])
		for i in 3:
			var posed := _pose(skeleton, i)
			var kind := "turned" if i == 0 else "clip"
			for point in points:
				var off := _taken(posed, point[0][0], point[0][1]).distance_to(_taken(posed, point[0][0], point[1])) / VOXEL
				most[kind] = maxf(most[kind], off)
				tried += 1
				if off > (1e-3 if point[2] else GAP[kind]):
					return "%s: at %s it is %.3f cells from where the body has it" % [worn, point[0][0], off]
	print("points of what is worn: %d, off where the body has them by at most %.3f cells in a clip, %.3f turned" % [tried, most.clip, most.turned])
	figure.body().put_on([["sleeves_128", false]], true)
	var faces := bodies.worn_faces(figure).filter(func(face: PosedBody.Face) -> bool: return absf(face.normal.y) < 0.5)
	var caught := {"a face over six rows": 0, "the bones of the row above": 0}
	for face: PosedBody.Face in faces:
		for control: String in caught:
			var off := PosedBody.Face.new()
			var up := Vector3.UP * VOXEL * (5.0 if control == caught.keys()[0] else 0.0)
			var middle := (face.at[0].y + face.at[2].y) / 2.0
			for at in face.at:
				off.at.append(at + up if at.y > middle else at)
			off.region = face.region
			off.normal = face.normal
			for at in off.at:
				off.skins.append(_as_the_body(off, at if up != Vector3.ZERO else at + Vector3.UP * VOXEL))
			var point := off.point(0.5, 0.3)
			var posed := _pose(skeleton, 0)
			caught[control] += int(_taken(posed, point[0], point[1]).distance_to(_taken(posed, point[0], _as_the_body(off, point[0]))) / VOXEL > GAP.turned)
	figure.body().put_on([], true)
	print("controls caught of %d faces: %s" % [faces.size(), caught])
	return "" if caught.values().min() > 0 else "control: not caught: %s" % caught


## A place on a face and the bones it is drawn with: the graphics card shares them out over two triangles.
static func _as_drawn(face: PosedBody.Face, at: Vector2) -> Array:
	var shares := [1.0 - at.x, at.x - at.y, at.y, 0.0] if at.x >= at.y else [1.0 - at.y, 0.0, at.x, at.y - at.x]
	var place := Vector3.ZERO
	var held := {}
	for k in 4:
		place += face.at[k] * shares[k]
		for bone: int in face.skins[k]:
			held[bone] = held.get(bone, 0.0) + face.skins[k][bone] * shares[k]
	return [place, held]


## The bones the body has at a place: those of the points of its lattice about it, each by how near it is.
func _as_the_body(face: PosedBody.Face, at: Vector3) -> Dictionary:
	var binds := WornBody.binds(figure.body_mesh().skin, figure.skeleton())
	var pivot: Array = WornBody.data().pivot
	var region := face.region
	# Whether it is of a fist or of the arm above it, the middle of the face says, a little under it.
	var row := _row((face.at[0].y + face.at[2].y) / 2.0 - face.normal.y * VOXEL * 0.1, region)
	var low := _row(at.y - 1e-5, region)
	var where := Vector3(at.x / VOXEL + pivot[0], pivot[1] - at.z / VOXEL,
		low + (at.y / VOXEL - _height(low, region)) / (_height(low + 1, region) - _height(low, region)))
	var out := {}
	for i in 8:
		var step := Vector3(i & 1, i >> 1 & 1, i >> 2)
		var corner := where.snappedf(1e-4).floor() + step
		var share := 1.0
		for axis in 3:
			share *= maxf(0.0, 1.0 - absf(where[axis] - corner[axis]))
		if share > 0.0:
			var skin: Array = bodies.contract.vertex_skin(corner, row, region, binds)
			for k in 4:
				if skin[1][k] > 0.0:
					out[skin[0][k]] = out.get(skin[0][k], 0.0) + skin[1][k] * share
	return out


## The bones of some moment of some movement, or turned at random about every joint.
func _pose(skeleton: Skeleton3D, which: int) -> Array[Transform3D]:
	var rig: Node3D = figure.body()
	var clips: PackedStringArray = rig.anim_player.get_animation_list()
	var clip := clips[rng.randi() % clips.size()]
	rig.seek_action(clip, rng.randf() * rig.action_length(clip, false), false)
	if which == 0:
		for bone in skeleton.get_bone_count():
			skeleton.set_bone_pose_rotation(bone, skeleton.get_bone_pose_rotation(bone) * Quaternion.from_euler(
				Vector3(rng.randf_range(-0.5, 0.5), rng.randf_range(-0.5, 0.5), rng.randf_range(-0.5, 0.5))))
	return PosedBody._skinning(figure.body_mesh().skin, skeleton)


static func _taken(posed: Array[Transform3D], at: Vector3, held: Dictionary) -> Vector3:
	var out := Vector3.ZERO
	for bone: int in held:
		out += posed[bone] * at * held[bone]
	return out


## By the rule of broken_shape.gd: the tool has its own copy of that.
func _it_breaks_as_on_the_floor() -> String:
	var tried := 0
	for key: String in WornSamples.take():
		if key.contains("sleeves"):
			continue
		var piece := WornPiece.of(key)
		var stood: Array[Vector3] = []
		var boxes: Array = WornSamples.take()[key].boxes
		var box := AABB()
		for i in range(0, boxes.size(), 7):
			for x in range(boxes[i], boxes[i] + boxes[i + 3]):
				for y in range(boxes[i + 1], boxes[i + 1] + boxes[i + 4]):
					for z in range(boxes[i + 2], boxes[i + 2] + boxes[i + 5]):
						var cell := AABB(Vector3(x, z, -y - 1) / piece.ratio, Vector3.ONE / piece.ratio)
						box = cell if stood.is_empty() else box.merge(cell)
						stood.append(cell.get_center())
		var left := {}
		for at in stood:
			if not BrokenShape.lost(at, box):
				left[Vector3i(floori(at.x), floori(-at.z), floori(at.y))] = true
		tried += left.size()
		if left.size() != piece.broken.fills.size() or not left.has_all(piece.broken.fills.keys()):
			return "%s keeps %d cells of the body's, by the rule of the floor %d" % [key, piece.broken.fills.size(), left.size()]
	return "" if tried > 0 else "nothing was broken"
