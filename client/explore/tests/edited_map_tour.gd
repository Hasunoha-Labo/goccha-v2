extends SceneTree
## Offscreen stills of a World Studio map in the game, with nothing drawn for the camera: the
## start, the walk over the edit, the fence, and the whole of it from the south.
## Run through tools/offscreen/run.sh; append -- --film to also film the walk as film.gd does.

const Driver := preload("res://explore/tests/driver.gd")
const Film := preload("res://explore/tests/film.gd")
const EditedMap := preload("res://explore/edited_map.gd")
const OUT := "/out"
const MAP := "res://explore/tests/maps/studio-land.json"
const LEGS := {
	"hill": Vector2(764.5, 748.5),
	"road": Vector2(759.5, 749.9),
	"fence": Vector2(759.5, 754.5),
	"west": Vector2(755.5, 753.0),
	"south": Vector2(755.5, 758.5),
	"overview": Vector2(756.5, 757.5),
}
## Steps of the wheel back for the last still, which shows what the studio's picture shows.
const BACK := 3

var drive: Driver
var failure := ""
var _film: Film


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var begun: Dictionary = EditedMap.open(MAP)
	if begun.has("error"):
		push_error(begun.error)
		quit(1)
		return
	print(begun.notice)
	if OS.get_cmdline_user_args().has("--film"):
		_film = Film.new(roundi(1.0 / Driver.DT))
	drive = Driver.new(self, begun.world)
	drive.frame()
	drive.face(Vector2.UP)
	await _still("0_start")
	for label: String in LEGS:
		var goal: Vector2 = LEGS[label]
		if not await _walk(goal) and label != "fence" and failure == "":
			failure = "did not reach %s at %s, stands at %s" % [label, goal, drive.here()]
		print("%s: stands at %s, %.2f m high" % [label, drive.here(), drive.view.player.position.y])
		drive.face(Vector2.UP)
		if label == "overview":
			for i in BACK:
				drive.wheel(MOUSE_BUTTON_WHEEL_DOWN)
			for i in 30:
				drive.frame()
		await _still(label)
	if _film != null:
		failure = _film.finish(failure)
		print("video frames: %d at %d fps" % [_film.frames, roundi(1.0 / Driver.DT)])
	await drive.dispose()
	if failure != "":
		push_error(failure)
		quit(1)
		return
	print("GOCCHA_EDITED_MAP_TOUR_OK")
	quit()


## Holds the way to `goal` until it is reached or the traveller has stood still for a second.
func _walk(goal: Vector2) -> bool:
	drive.hold(KEY_UP, true)
	var still := 0
	var last := drive.here()
	while drive.here().distance_to(goal) > Driver.ARRIVE and still < 30:
		drive.face(goal - drive.here())
		drive.frame()
		if _film != null:
			await _frame()
		still = still + 1 if drive.here().distance_to(last) < 0.005 else 0
		last = drive.here()
	drive.hold(KEY_UP, false)
	for settle in 6:
		drive.frame()
	return drive.here().distance_to(goal) <= 2.0 * Driver.ARRIVE


func _still(label: String) -> void:
	drive.frame()
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	if root.get_texture().get_image().save_png("%s/%s.png" % [OUT, label]) != OK and failure == "":
		failure = "could not save " + label


func _frame() -> void:
	await RenderingServer.frame_post_draw
	_film.add(root.get_texture().get_image())
