extends RefCounted
## A thing whose material draws in a way of its own, as a plant does with its bark, its wind and its
## leaves of one sheet, has to be drawn the very same by all that is laid over it or drawn in its place:
## the passes of form.gd, the grey of what is only remembered and the grain in which it comes into view.
##
## The passes include res://plants/plant.gdshaderinc and are told by `own_look` to draw that way, and by
## `two_sided` that a face is seen from behind too; the foot is drawn by the whole's shader, told of the `cut`.
## So the same few shaders draw every thing. The grey and the grain have shaders of their own for a plant.

const REVEAL := preload("res://explore/reveal.gdshader")
const REVEAL_PLANT := preload("res://explore/reveal_plant.gdshader")
const REVEAL_SHEETS := preload("res://explore/reveal_sheets.gdshader")
const MEMORY := preload("res://explore/memory.gdshader")
const MEMORY_PLANT := preload("res://explore/memory_plant.gdshader")

## How finely the wind dies down.
const STEPS := 255

## By [material, step, whether of the foot].
static var _calmed := {}


static func has(source: Material) -> bool:
	if not source is ShaderMaterial:
		return false
	var code := (source as ShaderMaterial).shader.code
	return "#include" in code and "blown(" in code


## Whether a face of it is a sheet seen from both sides.
static func is_of_sheets(source: Material) -> bool:
	return has(source) and "cull_disabled" in (source as ShaderMaterial).shader.code


## What draws a thing of this material as it comes into view or goes.
static func reveal(source: Material) -> Shader:
	return REVEAL_SHEETS if is_of_sheets(source) else REVEAL_PLANT if has(source) else REVEAL


## What lies over a thing of this material that is only remembered.
static func memory(source: Material) -> Shader:
	return MEMORY_PLANT if has(source) else MEMORY


## The material with a look of its own that draws `mesh`, or null.
static func of(mesh: Mesh) -> ShaderMaterial:
	var source := mesh.surface_get_material(0) if mesh != null and mesh.get_surface_count() > 0 else null
	return source if has(source) else null


## Tells a pass, or a copy, the numbers of the look. `calm` is how far the wind has died down, up to 1.
static func dress(step: ShaderMaterial, source: Material, calm := 0.0) -> void:
	if not has(source):
		return
	var own := source as ShaderMaterial
	if step.shader != own.shader:
		step.set_shader_parameter("own_look", true)
		step.set_shader_parameter("two_sided", is_of_sheets(own))
	for uniform: Dictionary in own.shader.get_shader_uniform_list():
		if uniform.name == "cut":
			continue
		var value: Variant = own.get_shader_parameter(uniform.name)
		if value != null:
			step.set_shader_parameter(uniform.name, value * (1.0 - calm) if uniform.name == "wind" else value)


## The material of the whole in a wind that has died down so far, or null where that is the material as
## it is; of its foot, as that is drawn once it is cut off. Reuses the whole's shader directly.
static func calmed(source: Material, calm: float, foot := false) -> ShaderMaterial:
	var step := roundi(calm * STEPS)
	if not has(source) or (step == 0 and not foot):
		return null
	var key := [source, step, foot]
	if not _calmed.has(key):
		var made := ShaderMaterial.new()
		made.shader = (source as ShaderMaterial).shader
		dress(made, source, float(step) / STEPS)
		if foot:
			made.set_shader_parameter("cut", true)
		_calmed[key] = made
	return _calmed[key]


## Lets the wind in the whole, or the foot, that `node` draws die down as it is remembered.
static func calm(node: GeometryInstance3D, memory: float, foot := false) -> void:
	if node is MultiMeshInstance3D:
		var mesh: Mesh = node.multimesh.mesh if node.multimesh != null else null
		var source := of(mesh)
		if source != null:
			node.material_override = calmed(source, memory, foot)
	elif node is MeshInstance3D and of(node.mesh) != null:
		for i in node.mesh.get_surface_count():
			node.set_surface_override_material(i, calmed(node.mesh.surface_get_material(i), memory, foot))
