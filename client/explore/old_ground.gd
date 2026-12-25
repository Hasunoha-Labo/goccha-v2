extends MultiMeshInstance3D
## Draws what the ground keeps of those who lived here before, as the world reports it: low banks
## that throw a shadow while the sun is low and are not drawn themselves, so the land keeps its
## shape and its colour. As the sun climbs, more and more of each bank lets the light through in
## fine grains, until by nine nothing is left of any of them. It decides neither where a bank lies
## nor whether the character sees it. A bank that comes into sight or goes out of it gathers or
## scatters in the same grains, never at once (owner, #74).

const SIEVE := preload("res://explore/old_ground.gdshader")
## Height and width of a bank of which all is left [m], as the owner saw them in the film.
const HIGH := {"road": 0.2, "wall": 0.26, "partition": 0.2}
const WIDE := 0.26
## The bank reaches a little past its ends, so that it meets the next one round a bend.
const PAST := 0.02
## The minutes of the day between which the last grain of one bank or another goes, and how long
## before that the bank begins to thin.
const GONE := [8 * 60, 8 * 60 + 50]
const THINNING := 130.0
## How long a bank takes to gather or scatter as it comes into sight or goes out of it [s].
const DISSOLVE := 2.5

## One bank as it is drawn.
class Bank:
	var slot: int
	var lie: Transform3D
	## How much of its height is left where it begins and where it ends.
	var left: Vector2
	## The minute of the day its last grain goes.
	var gone: float
	## How much of it stands now, from 0 to 1.
	var stands := 0.0
	var in_sight := true


## By where each runs, in tiles: from (x, y) to (z, w).
var banks: Dictionary[Vector4, Bank] = {}
## Those that do not stand yet as they will at this minute.
var _unsettled: Dictionary[Vector4, Bank] = {}
var _free: Array[int] = []
var _asked := []


func _init() -> void:
	name = "OldGround"
	cast_shadow = SHADOW_CASTING_SETTING_SHADOWS_ONLY
	material_override = ShaderMaterial.new()
	material_override.shader = SIEVE
	multimesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_custom_data = true
	multimesh.mesh = BoxMesh.new()


## Takes the newest observation. The first shows the ground as it is; from then on it changes
## only bit by bit.
func refresh(port: RefCounted, terrain: Node3D, minute: int, delta: float) -> void:
	var first := _asked.is_empty()
	var asked := [Vector2i(port.snapshot.player.cell), minute]
	if asked != _asked:
		_asked = asked
		_take(port.old_ground(), terrain)
		_unsettled = banks.duplicate()
	for key: Vector4 in _unsettled.keys():
		var bank := banks[key]
		var goal := standing(bank.gone, minute) if bank.in_sight else 0.0
		bank.stands = goal if first else move_toward(bank.stands, goal, delta / DISSOLVE)
		_draw(bank)
		if bank.stands != goal:
			continue
		_unsettled.erase(key)
		if not bank.in_sight:
			_clear(bank.slot)
			banks.erase(key)
	visible = not banks.is_empty()


## How much of a bank that is gone at `gone` still stands at `minute`, from 1 down to 0.
static func standing(gone: float, minute: int) -> float:
	return 1.0 - smoothstep(gone - THINNING, gone, minute)


## When the bank from `a` to `b` is gone, by the lie of the land.
static func gone_at(a: Vector2, b: Vector2) -> float:
	return lerpf(GONE[0], GONE[1], lie((a + b) / 2.0))


## Where the ground lies low and where high, in dells of a few metres, from 0 to 1.
static func lie(at: Vector2) -> float:
	return 0.5 + 0.5 * sin(at.x * 0.9 + 1.3 * sin(at.y * 0.7)) * cos(at.y * 0.8 + 0.6 * at.x)


func _take(ground: Dictionary, terrain: Node3D) -> void:
	for bank: Bank in banks.values():
		bank.in_sight = false
	var ends: PackedVector2Array = ground.get("ends", PackedVector2Array())
	for i in ends.size() / 2:
		var a := ends[2 * i]
		var b := ends[2 * i + 1]
		var key := Vector4(a.x, a.y, b.x, b.y)
		if not banks.has(key):
			var bank := Bank.new()
			bank.lie = _along(a, b, HIGH[ground.kind_names[ground.kinds[i]]], terrain)
			bank.left = Vector2(ground.left[2 * i], ground.left[2 * i + 1]) / 100.0
			bank.gone = gone_at(a, b)
			bank.slot = _room()
			banks[key] = bank
			multimesh.set_instance_transform(bank.slot, bank.lie)
			_draw(bank)
		banks[key].in_sight = true


## Along the ground from `a` to `b`, on whatever slope that is.
static func _along(a: Vector2, b: Vector2, high: float, terrain: Node3D) -> Transform3D:
	var from := Vector3(a.x, terrain.height(Vector3(a.x, 0.0, a.y)), a.y)
	var to := Vector3(b.x, terrain.height(Vector3(b.x, 0.0, b.y)), b.y)
	var along := to - from
	var across := along.cross(Vector3.UP).normalized() * WIDE
	var up := Vector3.UP * high
	return Transform3D(Basis(along * (1.0 + 2.0 * PAST / along.length()), up, across), (from + to + up) / 2.0)


## A slot nothing is drawn in. Growing empties them all, so what lies there is put back.
func _room() -> int:
	if _free.is_empty():
		var had := multimesh.instance_count
		multimesh.instance_count = maxi(had * 2, 128)
		for slot in range(had, multimesh.instance_count):
			_clear(slot)
		for bank: Bank in banks.values():
			multimesh.set_instance_transform(bank.slot, bank.lie)
			_draw(bank)
	return _free.pop_back()


func _draw(bank: Bank) -> void:
	multimesh.set_instance_custom_data(bank.slot, Color(bank.stands, bank.left.x, bank.left.y))


func _clear(slot: int) -> void:
	multimesh.set_instance_transform(slot, Transform3D(Basis.from_scale(Vector3.ZERO), Vector3.ZERO))
	_free.append(slot)
