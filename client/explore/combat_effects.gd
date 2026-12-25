extends Node3D
## Non-text combat feedback after v1 (97d5acbc src/view/hit_feel.gd, zone_vfx_3d.gd
## ImpactFeedback, app_combat_vfx.gd _attack). A windup draws nothing on
## the ground (owner decision, #136): the body's own windup and its sound announce the blow.
## Every effect ages on the observed clock in ticks: a pause freezes it, a resumed
## clock continues it and a rewind clears it with the view. Nothing here reads rules.

const DUST := Color("c9a479")
## v1 FLASH_TIME is the white body flash after a connecting hit.
const FLASH_SECONDS := 0.12
## Spark tints: a wound burns warm, armour that turns a blow throws cold steel. A blow that comes
## through in part looks as far from one to the other as the share of it that did.
const LOOKS := {
	"hurt": {"tint": Color("ffcf6b"), "sparks": 5, "light": [0.96, 1.6, 0.13], "flash": Color(1, 1, 1, 0.7), "flash_scale": 1.0, "spread": 0.9, "speed": 2.4, "back": 1.0},
	"deflect": {"tint": Color("bfe6ff"), "sparks": 7, "light": [0.7, 1.35, 0.11], "flash": Color(0.66, 0.86, 1, 0.32), "flash_scale": 0.7, "spread": 0.45, "speed": 3.4, "back": 0.4},
	"kill": {"tint": Color("ffcf6b"), "sparks": 12, "light": [2.0, 2.4, 0.21], "flash": Color(1, 1, 1, 0.9), "flash_scale": 1.8, "spread": 1.2, "speed": 2.8, "back": 1.0},
}
const GRAVITY := 7.5
const SPARK_SECONDS := 0.32
## Where a body lands, after v1's knockback puff (zone_vfx_3d.gd spawn_knockback_puff): low puffs
## of dust from under it and a faint ring. Sizes are shares of the body's `breadth`.
const LAND_SECONDS := 0.36
const PUFFS := 9
const PUFF_SIZE := Vector2(0.12, 0.24)
const PUFF_ALPHA := 0.75
const RING_REACH := 1.15
const RING_ALPHA := 0.3

var _effects: Array[Dictionary] = []
var _flashes: Dictionary[int, Dictionary] = {}
var _overlays := {}


func clear() -> void:
	for effect in _effects:
		effect.node.free()
	_effects.clear()
	for id: int in _flashes.keys():
		_unflash(id)


func forget(id: int) -> void:
	_unflash(id)


## Takes the flash off a body that stays on screen, such as the player.
func _unflash(id: int) -> void:
	if _flashes.has(id) and is_instance_valid(_flashes[id].root):
		_paint(_flashes[id].root, Color(1, 1, 1, 0))
	_flashes.erase(id)


## Sparks and a short light at the contact point, plus a body flash on `body`.
## `direction` points from the striker toward the struck body, and `share` of the blow, from 0 to
## 1, came through to it.
func impact(killed: bool, share: float, at: Vector3, direction: Vector3, tick: float, id: int, body: Node3D) -> void:
	var look := look_of(killed, share)
	var flat := Vector3(direction.x, 0, direction.z)
	flat = flat.normalized() if flat.length_squared() > 0.0001 else Vector3.BACK
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([int(tick), id, killed, share])
	for i in look.sparks:
		var spark := MeshInstance3D.new()
		var mesh := BoxMesh.new()
		mesh.size = Vector3.ONE * rng.randf_range(0.07, 0.11)
		mesh.material = _lit(look.tint)
		spark.mesh = mesh
		add_child(spark)
		spark.position = at
		# Deflected sparks glance off sideways; wounds spray back past the body.
		var side := flat.cross(Vector3.UP) * rng.randf_range(-1, 1)
		var throw: Vector3 = (flat * look.back + side * look.spread * 2.0 + Vector3.UP * rng.randf_range(0.5, 1.3)).normalized()
		_effects.append({"node": spark, "kind": "spark", "tick": tick, "from": at,
			"velocity": throw * look.speed * rng.randf_range(0.7, 1.2), "seconds": SPARK_SECONDS * rng.randf_range(0.8, 1.2)})
	var light := OmniLight3D.new()
	light.light_color = look.tint.lerp(Color.WHITE, 0.27)
	light.omni_range = look.light[1]
	add_child(light)
	light.position = at + Vector3.UP * 0.23
	_effects.append({"node": light, "kind": "light", "tick": tick, "energy": look.light[0], "seconds": look.light[2]})
	if body:
		_flashes[id] = {"root": body, "tick": tick, "color": look.flash, "seconds": FLASH_SECONDS * look.flash_scale}


static func look_of(killed: bool, share: float) -> Dictionary:
	if killed:
		return LOOKS.kill
	var look := {}
	for part: String in LOOKS.hurt:
		var turned: Variant = LOOKS.deflect[part]
		var felt: Variant = LOOKS.hurt[part]
		if felt is Array:
			look[part] = range(felt.size()).map(func(i: int) -> float: return lerpf(turned[i], felt[i], share))
		else:
			look[part] = lerp(turned, felt, share)
	look.sparks = roundi(lerpf(LOOKS.deflect.sparks, LOOKS.hurt.sparks, share))
	return look


## The dust of a body that reaches `breadth` to a side, landing at `at`.
func land(at: Vector3, breadth: float, tick: float) -> void:
	var node := Node3D.new()
	add_child(node)
	node.position = at
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([int(tick), at.snappedf(0.01)])
	var ways: Array[Vector3] = []
	var turn := rng.randf() * TAU
	for i in PUFFS:
		var way := Vector3.BACK.rotated(Vector3.UP, turn + (i + rng.randf_range(-0.3, 0.3)) * TAU / PUFFS)
		var puff := MeshInstance3D.new()
		var mesh := BoxMesh.new()
		mesh.size = Vector3.ONE * breadth * rng.randf_range(PUFF_SIZE.x, PUFF_SIZE.y)
		mesh.material = _dusty()
		puff.mesh = mesh
		puff.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		puff.rotation = Vector3(rng.randf(), rng.randf(), rng.randf()) * TAU
		node.add_child(puff)
		ways.append(way)
	var circle := MeshInstance3D.new()
	var band := TorusMesh.new()
	band.inner_radius = 0.88
	band.outer_radius = 1.0
	band.rings = 24
	band.ring_segments = 6
	band.material = _dusty()
	circle.mesh = band
	circle.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	circle.position.y = 0.03
	node.add_child(circle)
	_effects.append({"node": node, "kind": "landing", "tick": tick, "seconds": LAND_SECONDS, "breadth": breadth,
		"ways": ways, "circle": circle})


func flash_strength(id: int) -> float:
	return _flashes[id].get("strength", 0.0) if _flashes.has(id) else 0.0


func update(clock: float, tps: float) -> void:
	var kept: Array[Dictionary] = []
	for effect in _effects:
		var age: float = (clock - effect.tick) / tps
		if age > effect.seconds:
			effect.node.free()
			continue
		var node: Node3D = effect.node
		node.visible = age >= 0
		var u := clampf(age / effect.seconds, 0, 1)
		match effect.kind:
			"spark":
				var t := maxf(age, 0)
				node.position = effect.from + effect.velocity * t + Vector3.DOWN * 0.5 * GRAVITY * t * t
				node.scale = Vector3.ONE * (1.0 - u * u)
			"light":
				(node as OmniLight3D).light_energy = effect.energy * (1.0 - u) * (1.0 - u)
			"landing":
				_spread(effect, 1.0 - (1.0 - u) * (1.0 - u), 1.0 - u)
		kept.append(effect)
	_effects = kept
	for id: int in _flashes.keys():
		var flash: Dictionary = _flashes[id]
		var root: Node = flash.root
		var age: float = (clock - flash.tick) / tps
		if not is_instance_valid(root) or age > flash.seconds:
			if is_instance_valid(root):
				_paint(root, Color(1, 1, 1, 0))
			_flashes.erase(id)
			continue
		var strength := 1.0 - clampf(age / flash.seconds, 0, 1)
		flash.strength = strength
		var tint: Color = flash.color
		_paint(root, Color(tint.r, tint.g, tint.b, tint.a * strength))


## Dust `out` of the way from under its body to where it settles, `left` of it still to be seen.
func _spread(effect: Dictionary, out: float, left: float) -> void:
	for i in effect.ways.size():
		var puff: MeshInstance3D = effect.node.get_child(i)
		puff.position = (effect.ways[i] * lerpf(0.55, 1.1, out) + Vector3.UP * lerpf(0.1, 0.35, out)) * effect.breadth
		puff.scale = Vector3.ONE * lerpf(1.0, 0.6, out)
		((puff.mesh as PrimitiveMesh).material as StandardMaterial3D).albedo_color.a = PUFF_ALPHA * left
	effect.circle.scale = Vector3(1, 0.05, 1) * effect.breadth * RING_REACH * lerpf(0.5, 1.0, out)
	((effect.circle.mesh as PrimitiveMesh).material as StandardMaterial3D).albedo_color.a = RING_ALPHA * left


## One overlay material per body, laid over every mesh beneath it.
func _paint(root: Node, tint: Color) -> void:
	var key := root.get_instance_id()
	if not _overlays.has(key):
		var material := StandardMaterial3D.new()
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_overlays[key] = material
	var overlay: StandardMaterial3D = _overlays[key]
	overlay.albedo_color = tint
	for mesh in root.find_children("*", "MeshInstance3D", true, false):
		(mesh as MeshInstance3D).material_overlay = overlay if tint.a > 0.001 else null


## Dust is as light as what it lies on: it does not shine in the dark.
static func _dusty() -> StandardMaterial3D:
	var material := _lit(DUST, true)
	material.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
	material.roughness = 1.0
	material.metallic_specular = 0.0
	return material


static func _lit(tint: Color, see_through := false) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = tint
	if see_through:
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		material.cull_mode = BaseMaterial3D.CULL_DISABLED
	return material
