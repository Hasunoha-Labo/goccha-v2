extends Node
## All that is seen and pressed of a talk, for the exploration view: the calls over people's heads, the
## view over the shoulder, the band with the words, and the keys and the pointer while it lasts. Below
## it, talk.gd holds what the world says of it.
##
## The world goes on meanwhile, as with a shop. The view's own bars are gone, so a blow or a wound
## ends the talk and brings them back at once: it would go unseen otherwise.

## A reply opened the window on what the other carries.
signal shows_load(partner_id: int)

const Actions := preload("res://explore/ui/actions.gd")
const Talk := preload("res://explore/talk/talk.gd")
const Shot := preload("res://explore/talk/shot.gd")
const Bubbles := preload("res://explore/talk/bubbles.gd")
const Band := preload("res://explore/talk/band.gd")
const SelfVitals := preload("res://explore/ui/self_vitals.gd")

## The band comes this long after the talk began, in this long, and goes in this long [s].
const BAND_AFTER := 0.5
const BAND_COMES := 0.2
const BAND_GOES := 0.15
## How much of the view over the shoulder there is when the last of the bars is gone.
const BARS_GONE := 0.45
## How quickly the two turn to each other, as the traveller's figure turns [1/s].
const TURNS := 20.0
const HURTS := ["hurt", "block", "fall"]
## Middle of a head above its joint, and below the top of what is drawn of a body [m].
const ABOVE_NECK := 0.17
const BELOW_TOP := 0.27

## What moves the view goes on to the camera in a talk (press_order.gd).
var passing: Array = Actions.LOOKS + [&"journey_save", &"journey_load"]
var talk: Talk
var shot: Shot
var bubbles := Bubbles.new()
var band: Band
## The exploration view. Its figures, camera and land are read where it keeps them.
var _view: Node3D
## Since the talk began, and how much of the band there is.
var _age := 0.0
var _band := 0.0
var _bars := 1.0
## The traveller's health when it was last looked at.
var _hp := -1
## The room for the two and the whole screen, [Rect2, Vector2], that the view was last made for.
var _framed: Array = []
## Calls answered by a talk, by who made them: they are not made again until they have ended.
var _answered: Dictionary[int, String] = {}
## The other's body as it was turned last: [observed id, yaw], or [] once it goes its own way again.
var _turned: Array = []


func _init(view: Node3D) -> void:
	name = "Talk"
	_view = view
	talk = Talk.new(view.port)
	talk.shows_load.connect(shows_load.emit)
	shot = Shot.new(_is_free, _between)
	band = Band.new(talk)
	# Before the world, under every window.
	for part: Array in [[0, bubbles], [1, band]]:
		var layer := CanvasLayer.new()
		layer.layer = part[0]
		layer.add_child(part[1])
		add_child(layer)


func active() -> bool:
	return talk.active()


## The resident `id` is within reach. Nothing happens where the world does not let the two talk.
func open(id: int) -> void:
	if _view.objects.shown(id) == null or not talk.open(id):
		return
	_age = 0.0
	_hp = _health()
	for row in Talk.rows(_view.port):
		if row.observed_id == id:
			_answered[id] = row.call
	_look()


## The view over the shoulder of the two as they stand now.
func _look() -> void:
	var other: Node3D = _view.objects.shown(talk.partner)
	if other == null:
		return
	var feet: Array[Vector3] = [_view.player.position, other.position]
	_framed = _room()
	shot.begin(_view.camera, feet, _heads(other), _view.motion.heading(), _framed[0], _framed[1])


func _room() -> Array:
	return [band.plan().clear, bubbles.get_viewport_rect().size]


func _heads(other: Node3D) -> Array[Vector3]:
	return [head_of(_view.player), head_of(other)]


func leave() -> void:
	talk.close()
	shot.end(_view.camera)


## Ends it with nothing left of it: another place is about to be shown.
func cut() -> void:
	talk.close()
	shot.cut(_view.camera)
	_answered.clear()
	_turned = []
	_band = 0.0
	_show_bars(1.0)


## A blow that reaches the traveller, parried or not.
func heed(event: Dictionary) -> void:
	if talk.active() and event.get("observed_id") == 0 and event.get("cue") in HURTS:
		_break_off()


func _break_off() -> void:
	leave()
	_band = 0.0
	_show_bars(1.0)


func _health() -> int:
	var health := SelfVitals.read(_view.port).health
	return health.hp if health != null else -1


## Called once per observation, before anything of it is drawn.
func refresh(delta: float) -> void:
	if not talk.active():
		return
	_age += delta
	var hp := _health()
	if hp < _hp:
		_break_off()
		return
	_hp = hp
	talk.refresh(delta)
	if not talk.active():
		leave()
		return
	var room := _room()
	var other: Node3D = _view.objects.shown(talk.partner)
	if room != _framed and other != null:
		shot.reframe(_view.camera, _heads(other), _framed, room[0], room[1])
		_framed = room


## Where the traveller's figure faces while they stand and talk. The world's `heading` is not changed
## by it, and counts again as soon as they do anything.
func facing(heading: float) -> float:
	var player: Dictionary = _view.port.snapshot.player
	var other: Node3D = _view.objects.shown(talk.partner) if talk.active() else null
	if other == null or player.move != Vector2.ZERO or player.get("destination") != null or not _is_idle(0):
		return heading
	var way: Vector3 = other.position - _view.player.position
	return heading if Vector2(way.x, way.z).length() < 0.05 else atan2(way.x, way.z)


func _is_idle(id: int) -> bool:
	for row: Variant in _view.port.objects.get("combatants", []):
		if row is Dictionary and row.get("observed_id") == id:
			return row.get("phase") == "idle"
	return true


## Called once the frame's bodies and the camera stand.
func draw(delta: float) -> void:
	_turn_other(delta)
	var open := talk.active()
	_band = move_toward(_band, 1.0 if open and _age >= BAND_AFTER else 0.0, delta / (BAND_COMES if open else BAND_GOES))
	band.refresh(_band, delta)
	if _bars < 1.0 or open:
		_show_bars(maxf(1.0 - smoothstep(0.0, BARS_GONE, shot.share), 0.0 if open or _view.camera.shot == shot else 1.0))
	_call_out(delta)


func _show_bars(amount: float) -> void:
	_bars = amount
	var hud: Control = _view.pickup.get_parent()
	hud.modulate.a = amount
	hud.visible = amount > 0.0


func _call_out(delta: float) -> void:
	var camera: Camera3D = _view.camera
	var screen := bubbles.get_viewport_rect()
	var callers: Array[Dictionary] = []
	var calling := {}
	for row in Talk.rows(_view.port):
		if row.call == "":
			continue
		calling[row.observed_id] = true
		if _answered.get(row.observed_id) == row.call and not talk.active():
			continue
		var body: Node3D = _view.objects.shown(row.observed_id)
		if body == null:
			continue
		var head := head_of(body)
		if camera.is_position_behind(head):
			continue
		var at := camera.unproject_position(head)
		if not screen.has_point(at):
			continue
		var metre := camera.unproject_position(head + camera.global_basis.x.normalized()).distance_to(at)
		callers.append({"id": row.observed_id, "words": row.call, "at": at, "cell": metre / Bubbles.CELLS,
				"far": body.position.distance_to(_view.player.position)})
	for id: int in _answered.keys():
		if not calling.has(id):
			_answered.erase(id)
	callers.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.far < b.far)
	var taken: Array[Rect2] = []
	if _view.status_panel.is_visible_in_tree():
		taken.append(_view.status_panel.get_global_rect())
	if _view.compass.is_visible_in_tree():
		taken.append_array(_view.compass.rooms())
	bubbles.refresh(callers, taken, talk.active(), delta)


## The person who is spoken to turns to the traveller while they stand. Once they walk the body goes
## its own way again, from where it was turned.
func _turn_other(delta: float) -> void:
	var id: int = talk.partner if talk.active() else _turned[0] if not _turned.is_empty() else 0
	var body: Node3D = _view.objects.shown(id) if id != 0 else null
	if body == null:
		_turned = []
		return
	var walks: bool = Talk.person(_view.port, id).velocity != Vector2.ZERO
	if _turned.is_empty() or _turned[0] != id:
		_turned = [id, body.rotation.y]
	var goal := body.rotation.y
	if not walks:
		if not talk.active():
			_turned = []
			return
		var way: Vector3 = _view.player.position - body.position
		goal = atan2(way.x, way.z) if Vector2(way.x, way.z).length() >= 0.05 else goal
	_turned[1] = lerp_angle(_turned[1], goal, 1.0 - exp(-TURNS * delta))
	if walks and absf(angle_difference(_turned[1], goal)) < 0.01:
		_turned = []
		return
	body.rotation.y = _turned[1]


## The middle of the head of what is drawn of a person: at the head's joint where the body has one,
## else a little below its top.
static func head_of(body: Node3D) -> Vector3:
	for part: Node in body.find_children("*", "Skeleton3D", true, false):
		var bones := part as Skeleton3D
		var head := bones.find_bone("head")
		if head >= 0:
			return (bones.global_transform * bones.get_bone_global_pose(head)).origin + Vector3.UP * ABOVE_NECK
	var top := -INF
	for part: Node in body.find_children("*", "MeshInstance3D", true, false):
		var mesh := part as MeshInstance3D
		top = maxf(top, (mesh.global_transform * mesh.get_aabb()).end.y)
	return Vector3(body.global_position.x, top - BELOW_TOP if top > -INF else body.global_position.y, body.global_position.z)


## Whether an eye at `at` is in nothing: not in the ground and not in what is drawn standing on it.
func _is_free(at: Vector3) -> bool:
	var ground: float = _view.terrain.height(at)
	if ground != INF and at.y < ground + Shot.OFF_GROUND:
		return false
	var cell := Vector2i(floori(at.x), floori(at.z))
	for x in range(-1, 2):
		for y in range(-1, 2):
			for box: AABB in _view.land.standing_in(cell + Vector2i(x, y)):
				if box.grow(Shot.OFF_THINGS).has_point(at):
					return false
	return true


func _between(from: Vector3, to: Vector3) -> int:
	var met: Dictionary = _view.pointer.land_between(from, to)
	if met.is_empty():
		return 0
	return 2 if met.thing.is_empty() else 1


## The keys and the pointer are the talk's while it lasts, but for what moves the view. What is let go
## goes on to whoever heard the press.
func _input(event: InputEvent) -> void:
	if not talk.active():
		return
	if event is InputEventMouseMotion:
		var under := band.reply_under(event.position)
		if under >= 0 and talk.replies[under].refusal == "":
			talk.chosen = under
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		_take()
		var under := band.reply_under(event.position)
		if under >= 0:
			talk.give(under)
		elif not talk.can_answer():
			talk.go_on()
		_heed_end()


func keeps_keys() -> bool:
	return talk.active()


func use(given: Array) -> bool:
	if not talk.active():
		return false
	if &"ui_up" in given:
		talk.choose(-1)
	elif &"ui_down" in given:
		talk.choose(1)
	elif &"explore_camera_reset" in given:
		_look()
	elif &"ui_cancel" in given:
		leave()
	elif &"ui_accept" in given:
		talk.go_on()
		_heed_end()
	else:
		return false
	return true


## A reply may have ended the talk.
func _heed_end() -> void:
	if not talk.active():
		leave()


func _take() -> void:
	get_viewport().set_input_as_handled()
