extends "res://explore/tests/glass_shot.gd"
## Holds that nothing of what is seen through is left on a body once the view is as near as in a
## talk, whichever way it is turned: below ground, where the eye then stands in a wall, and behind a
## house and a tree. The picture of the player and of somebody beside them is the same to the last
## pixel as with the see-through parts taken away, in the light and with the finish of the game.
## Through tools/offscreen/run.sh.
## just pixels:

const Below := preload("res://explore/tests/below_world.gd")
const Wood := preload("res://explore/tests/wood_world.gd")
const PLACES: Array[String] = ["abandoned_mine", "crypt", "house", "tree"]
## The nearest a talk comes, where it begins, and up to where nothing shows. And where people play,
## at which something has to be on the bodies, or the check proves nothing.
const NEAR_VIEWS: Array[float] = [1.8, 2.75, 4.0, 4.9]
const PLAYED := 6.0
const TILTED := 15.0
## One pixel of so many is looked at.
const EVERY := 5
const PERSON := 34
const HERE := Vector2(13.2, 15.6)
const THERE := Vector2(14.3, 15.2)


func _check() -> void:
	for place in PLACES:
		var below := place in ["abandoned_mine", "crypt"]
		var on_bodies := 0
		var drive := _open(place, below)
		for turn: float in [-36.0, 10.0] if below else [15.0]:
			for far: float in NEAR_VIEWS + [PLAYED]:
				_look(drive, turn, far)
				var left: Array[int] = await _left_on_bodies(drive, "%s_%d_%s" % [place, int(turn), far])
				print("%s turned %d from %.2f m: %d of %d pixels of the bodies differ" % [place, int(turn), far, left[0], left[1]])
				if left[1] < COVERED * 20:
					failures.append("%s from %.2f m: only %d pixels of the bodies are in the picture" % [place, far, left[1]])
				if far == PLAYED:
					on_bodies += left[0]
				elif left[0] > 0:
					failures.append("%s turned %d from %.2f m: something is left on %d pixels of the bodies" % [place, int(turn), far, left[0]])
		if on_bodies < COVERED:
			failures.append("%s proves nothing: at %.1f m only %d pixels of the bodies are covered" % [place, PLAYED, on_bodies])
		await drive.dispose()


func _open(place: String, below: bool) -> Driver:
	var world: Object
	if below:
		world = Below.dug(Vector2i(32, 32), [Rect2i(12, 12, 6, 5), Rect2i(18, 14, 6, 1)], HERE, place)
	else:
		world = Wood.grown([], HERE)
		for cell: Vector2i in [Vector2i(13, 17), Vector2i(14, 17)]:
			world.truth[cell].feature = place
		world.look()
	world.people = [{"observed_id": PERSON, "name": "ミナ", "position": Vector2i(THERE * UNIT), "velocity": Vector2.ZERO,
		"visible": true, "last_seen_tick": 0}] as Array[Dictionary]
	var drive := Driver.new(self, world)
	for child in drive.view.get_children():
		if child is CanvasLayer:
			child.visible = false
	return drive


## The view of a talk: closer than the wheel goes, at both of them.
func _look(drive: Driver, turn: float, far: float) -> void:
	var camera: Camera3D = drive.view.camera
	camera.attached = false
	camera.look = Vector3((HERE.x + THERE.x) * 0.5, drive.view.player.position.y + 0.05, (HERE.y + THERE.y) * 0.5)
	camera.yaw = turn
	camera.pitch = TILTED
	camera.distance = far
	for i in 60:
		drive.frame()


## How many of the pixels looked at on the bodies the see-through parts change, and how many there are.
func _left_on_bodies(drive: Driver, title: String) -> Array[int]:
	# Hold wind still while taking the paired frames so a swaying tree's shadow cannot drift between them.
	Engine.time_scale = 0.0
	var with := await _shot()
	with.save_png("/out/%s.png" % title)
	_show(drive.view, false)
	var without := await _shot()
	# Without the bodies, but with the light the player carries.
	var parts: Array[Node] = []
	for body: Node3D in [drive.view.player, drive.view.objects.shown(PERSON)]:
		parts.append_array(body.find_children("*", "MeshInstance3D", true, false))
	for part: MeshInstance3D in parts:
		part.layers = 0
	var empty := await _shot()
	for part: MeshInstance3D in parts:
		part.layers = 1
	_show(drive.view, true)
	Engine.time_scale = 1.0
	var data: Array[PackedByteArray] = []
	for picture: Image in [with, without, empty]:
		picture.convert(Image.FORMAT_RGB8)
		data.append(picture.get_data())
	var left := 0
	var all := 0
	for i in range(0, data[0].size(), 3 * EVERY):
		var body := 0
		var other := 0
		for c in 3:
			body += absi(data[1][i + c] - data[2][i + c])
			other += absi(data[0][i + c] - data[1][i + c])
		all += int(body >= TOLD * 4)
		left += int(body >= TOLD * 4 and other > 0)
	return [left, all]


func _show(view: Node3D, shown: bool) -> void:
	for holder: Node3D in view.terrain.get_children() + view.land.get_children():
		for node in holder.get_children():
			if node.name == "Melting":
				node.visible = shown
			elif node.name.begins_with("Thin_"):
				node.get_node("Staying").visible = shown
