extends Node
## 鞄と同じメッシュを透明な背景に並べ、更新したページだけを一度描く。
## 装備欄・ホットバー・調査カードは各区画の AtlasTexture を共有する。
## v1 src/view/item_previews.gd（ba6af630）を移した。鍵は ItemLook の模型と部位だけで、名前や観測番号は
## 使わない。外見キーと素材の数は限られるので区画は使い回さない。

const ItemLook := preload("res://explore/item_look.gd")
const SIDE := 4
const CELL := 96
const FILL := 0.88
## 台紙からカメラまで。照り返しは平行投影でも見る向きで変わるので、近いと同じ品の色が区画ごとに違う。
const AWAY := 200.0

var _pages: Array[SubViewport] = []
var _textures: Dictionary[Array, AtlasTexture] = {}


## 外見キーと、本人が知っている素材の絵。モデルの無い鍵（空・未登録）には null。
func texture(appearance: String, material: String, slot: String = "", broken := false) -> AtlasTexture:
	var mesh := ItemLook.mesh(appearance, material, broken)
	if mesh == null:
		return null
	var key := [mesh, slot]
	if not _textures.has(key):
		# A broken piece stands as large as when it was whole.
		_textures[key] = _place(mesh, ItemLook.mesh(appearance, material).get_aabb(), slot)
	return _textures[key]


func _place(mesh: Mesh, bounds: AABB, slot: String) -> AtlasTexture:
	var index := _textures.size()
	if index % (SIDE * SIDE) == 0:
		_pages.append(_new_page())
	var page := _pages[-1]
	var cell := Vector2(index % SIDE, floori(float(index) / SIDE) % SIDE)
	var center := Vector2.ONE * (SIDE - 1) * 0.5
	var instance := MeshInstance3D.new()
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	instance.mesh = mesh
	instance.transform = framing(bounds, slot)
	instance.position += Vector3(cell.x - center.x, center.y - cell.y, 0.0)
	page.add_child(instance)
	page.render_target_update_mode = SubViewport.UPDATE_ONCE
	var tile := AtlasTexture.new()
	tile.atlas = page.get_texture()
	tile.region = Rect2(cell * CELL, Vector2.ONE * CELL)
	tile.filter_clip = true
	return tile


## v1 framing。v1 の部位 weapon は v2 の hand、body・head はそのまま。
static func framing(bounds: AABB, slot: String) -> Transform3D:
	var pose := Vector3(20.0, -26.0, 0.0)
	if slot == "hand":
		pose = Vector3(10.0, -18.0, -42.0)
	elif slot in ["body", "head"]:
		pose = Vector3(9.0, -18.0, 0.0)
	elif bounds.size.y < bounds.size.z:
		pose = Vector3(38.0, -25.0, 0.0)
	var basis := Basis.from_euler(pose * (PI / 180.0), EULER_ORDER_ZXY)
	var projected := Transform3D(basis, Vector3.ZERO) * bounds
	var scale := FILL / maxf(0.001, maxf(projected.size.x, projected.size.y))
	return Transform3D(basis.scaled(Vector3.ONE * scale), -projected.get_center() * scale)


func _new_page() -> SubViewport:
	var page := SubViewport.new()
	page.size = Vector2i.ONE * SIDE * CELL
	page.own_world_3d = true
	page.transparent_bg = true
	page.gui_disable_input = true
	page.msaa_3d = Viewport.MSAA_2X
	page.render_target_update_mode = SubViewport.UPDATE_ONCE
	add_child(page)
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = SIDE
	camera.position.z = AWAY
	camera.near = AWAY - 2.0
	camera.far = AWAY + 2.0
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.84, 0.80, 0.76)
	env.ambient_light_energy = 0.42
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	camera.environment = env
	page.add_child(camera)
	_light(page, Vector3(0.46, -0.48, -0.75), Color(1.0, 0.96, 0.89), 0.85)
	_light(page, Vector3(-0.75, -0.4, 0.6), Color(0.68, 0.80, 0.96), 0.36)
	return page


func _light(page: SubViewport, direction: Vector3, color: Color, energy: float) -> void:
	var light := DirectionalLight3D.new()
	light.light_color = color
	light.light_energy = energy
	light.transform.basis = Basis.looking_at(direction.normalized(), Vector3.UP)
	page.add_child(light)
