extends RefCounted
## Cell-local geometry, clockwise like v2 voxel_kit.gd. Shared opaque materials
## keep perceived features compatible with LandView's discovery overrides.

static var _lit: StandardMaterial3D
static var _glow: StandardMaterial3D
var _tools := {}
var base := 0.0
## Only what lies between these heights is made, of boxes.
var cut_below := -INF
var cut_above := INF


func _tool(glow: bool) -> SurfaceTool:
	if not _tools.has(glow):
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		_tools[glow] = st
	return _tools[glow]


func tri(a: Vector3, b: Vector3, c: Vector3, color: Color, glow := false) -> void:
	var st := _tool(glow)
	st.set_normal((c - a).cross(b - a).normalized())
	st.set_color(color)
	var offset := Vector3.UP * base
	st.add_vertex(a + offset)
	st.add_vertex(b + offset)
	st.add_vertex(c + offset)


func mesh() -> ArrayMesh:
	if not _lit:
		_lit = StandardMaterial3D.new()
		_lit.vertex_color_use_as_albedo = true
		_lit.vertex_color_is_srgb = true
		_glow = StandardMaterial3D.new()
		_glow.albedo_color = Color("f7da94")
		_glow.emission_enabled = true
		_glow.emission = Color("e0af63")
		_glow.emission_energy_multiplier = 3.0
	var result := ArrayMesh.new()
	for glow: bool in _tools:
		var st: SurfaceTool = _tools[glow]
		st.index()
		st.commit(result)
		result.surface_set_material(result.get_surface_count() - 1, _glow if glow else _lit)
	return result


func box(a: Vector3, d: Vector3, color: Color, glow := false) -> void:
	a.y = maxf(a.y, cut_below)
	d.y = minf(d.y, cut_above)
	if a.y >= d.y:
		return
	var top := Vector3(a.x, d.y, a.z)
	var bottom := Vector3(d.x, a.y, d.z)
	var east := Vector3(d.x, a.y, a.z)
	var south := Vector3(a.x, a.y, d.z)
	var ne := Vector3(d.x, d.y, a.z)
	var sw := Vector3(a.x, d.y, d.z)
	_quad(top, ne, d, sw, color, glow)
	_quad(a, south, bottom, east, color, glow)
	_quad(a, east, ne, top, color, glow)
	_quad(south, sw, d, bottom, color, glow)
	_quad(a, top, sw, south, color, glow)
	_quad(east, bottom, d, ne, color, glow)


func _quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, color: Color, glow: bool) -> void:
	tri(a, b, c, color, glow)
	tri(a, c, d, color, glow)


func voxel(a: Vector3, d: Vector3, color: Color) -> void:
	box(a / 32.0, d / 32.0, color)
