extends MultiMeshInstance3D
## Ink, blush and tear blocks drawn on the face for the expressions that need
## them, hung from the head bone. Ported from v1 src/view/voxel_face_details.gd @ ba6af630.

const INK := Color("422328")
const BLUSH := Color("ff7872")
const LIGHT := Color("fffbdf")
const TEAR := Color("65cef5")
const UNIT := 1.0 / 32.0
const DETAILS := [
	"surprised",
	"earnest",
	"pain",
	"proud",
	"confused",
	"annoyed",
	"sad",
	"relieved",
	"curious",
	"sinister",
	"shy"
]
const LIP := Color("a44945")
const MAX_BLOCKS := 14
static var _box: BoxMesh
var _count := 0
var _current := ""
var _weight := 0.0
var _mouth := Vector4.ZERO


func mount(bones: Skeleton3D, head_rise_cells: float) -> void:
	var anchor := BoneAttachment3D.new()
	anchor.bone_name = "head"
	bones.add_child(anchor)
	anchor.add_child(self)
	var head := bones.get_bone_global_rest(bones.find_bone("head"))
	transform = head.affine_inverse().translated_local(Vector3.UP * head_rise_cells * UNIT)
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	visible = false


func display(expr: String, strength: float, mouth: Vector4) -> void:
	if expr == _current and strength == _weight and mouth == _mouth:
		return
	_current = expr
	_weight = strength
	_mouth = mouth
	visible = (not expr.is_empty() and strength > 0.001) or mouth.x > 0.01
	if not visible:
		return
	if multimesh == null:
		_allocate()
	_count = 0
	if strength > 0.001:
		_marks(expr)
	if mouth.x > 0.01:
		_draw_mouth(mouth)
	multimesh.visible_instance_count = _count


func _allocate() -> void:
	if _box == null:
		_box = BoxMesh.new()
		var mat := StandardMaterial3D.new()
		mat.vertex_color_use_as_albedo = true
		mat.vertex_color_is_srgb = true
		mat.roughness = 1.0
		_box.material = mat
	multimesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = true
	multimesh.mesh = _box
	multimesh.instance_count = MAX_BLOCKS


func _draw_mouth(shape: Vector4) -> void:
	var y := 14.14 - shape.z * 0.60
	_cube(0.0, y, shape.x, shape.y, INK, 4.56)
	for side: int in [-1, 1]:
		var bend := shape.z + side * shape.w
		if absf(bend) > 0.001:
			var width := minf(shape.x * 0.36, absf(bend) * 2.2)
			_cube((shape.x * 0.48 + width * 0.38) * side, y + bend, width, shape.y, INK, 4.56)
	if shape.y > 0.60:
		_cube(0.0, y - shape.y * 0.18, shape.x * 0.6, (shape.y - 0.60) * 0.66, LIP, 4.72)


func _marks(expr: String) -> void:
	match expr:
		"surprised":
			for sign_x: int in [-1, 1]:
				_block(2.0 * sign_x, 17.48, 1.5, 0.33)
		"earnest":
			# Brows drawn down to the open eyes, lowest at the nose.
			for side: int in [-1, 1]:
				_block(1.35 * side, 16.95, 0.75, 0.5)
				_block(2.05 * side, 17.2, 0.75, 0.5)
				_block(2.75 * side, 17.45, 0.75, 0.5)
		"pain":
			for side: int in [-1, 1]:
				_block(1.55 * side, 16, 0.7, 0.51)
				for dy: int in [-1, 1]:
					_block(2.1 * side, 16 + 0.32 * dy, 0.62, 0.44)
					_block(2.6 * side, 16 + 0.58 * dy, 0.52, 0.45)
		"proud", "confused":
			_block(-2.1, 17.46, 1.85, 0.38)
			_block(1.65, 16.68, 1.12, 0.43)
			_block(2.56, 16.91, 0.76, 0.43)
			if expr == "confused":
				_block(3.64, 16.5, 0.38, 0.8, TEAR)
				_block(3.64, 15.89, 0.66, 0.62, TEAR)
		"annoyed":
			for side: int in [-1, 1]:
				_block(2 * side, 16.04, 2.18, 0.37)
		"sad":
			_block(2.71, 14.71, 0.39, 0.92, TEAR)
			_block(2.71, 14.22, 0.62, 0.5, TEAR)
		"relieved":
			for side: int in [-1, 1]:
				_curve(2 * side, 15.76)
		"curious":
			for side: int in [-1, 1]:
				var x := 2.0 * side
				_block(x, 16.05, 1.51, 0.39, LIGHT)
				_block(x, 16.05, 0.41, 1.61, LIGHT, 4.98)
		"sinister":
			for side: int in [-1, 1]:
				_block(1.73 * side, 15.55, 0.69, 0.53, Color("ff4934"))
		"shy":
			for side: int in [-1, 1]:
				for x: float in [2.13, 2.72, 3.31]:
					_block(x * side, 14.55, 0.38, 0.7, BLUSH)


func _curve(x: float, y: float) -> void:
	_block(x, y, 1.3, 0.37)
	for side: int in [-1, 1]:
		_block(x + 0.85 * side, y + 0.26, 0.47, 0.42)


func _block(x: float, y: float, w: float, h: float, color: Color = INK, z: float = 0.0) -> void:
	var depth := z if z > 0 else (4.89 if y >= 15.0 else 4.56)
	_cube(x, y, w * _weight, h * _weight, color, depth)


func _cube(x: float, y: float, w: float, h: float, color: Color, depth: float) -> void:
	var size := Vector3(w, h, 0.12) * UNIT
	var center := Vector3(x, y, depth) * UNIT
	multimesh.set_instance_transform(_count, Transform3D(Basis.from_scale(size), center))
	multimesh.set_instance_color(_count, color)
	_count += 1
