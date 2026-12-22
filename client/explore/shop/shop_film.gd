extends "shop_stage.gd"
## Offscreen film of a trade in the game's own village, by the mouse alone, at the game's own speed:
## to the shopkeeper, a piece dragged onto the shelf, one dragged into the bag, one dragged back that
## the purse cannot pay for, an unidentified one sold and bought back with the button, and one dearer
## than the shop's money, dragged onto the shelf and then paid for in goods. The
## walk is filmed at its start and its end only. The shop is given less money than the game gives
## it, so that the last of these can be shown; every price is the game's own.
## A test only: nothing here is part of the game. Writes the film as film.gd does and stills
## beside it. Through tools/offscreen/run.sh, with `--fixed-fps 30`, so that what fades does so in
## the film's time. `-- --part=1/4` draws every fourth stretch of the film alone, each frame as a
## PNG: four such runs side by side draw all of it.

const Film := preload("res://explore/tests/film.gd")
const OUT := "/out"
const FPS := 30
const SHOP_MONEY := 188
## Tiles from the shopkeeper at which the walk is filmed again.
const NEAR := 4.0
## Frames in one stretch.
const STRETCH := 40

var _shots := 0
var _film: Film
var _part := 0
var _parts := 1
var _cursor := Cursor.new()
var _at := Vector2(700, 700)


## The pointer, which no offscreen picture shows.
class Cursor extends Control:
	const SHAPE: PackedVector2Array = [Vector2(0, 0), Vector2(0, 22), Vector2(6, 17), Vector2(10, 26), Vector2(14, 24),
		Vector2(10, 16), Vector2(17, 16)]
	var down := false

	func _init() -> void:
		mouse_filter = MOUSE_FILTER_IGNORE

	func _draw() -> void:
		if down:
			draw_circle(Vector2.ZERO, 13, Color(1, 0.86, 0.45, 0.55))
		draw_colored_polygon(SHAPE, Color.WHITE)
		draw_polyline(SHAPE + PackedVector2Array([SHAPE[0]]), Color("1e1621"), 2.0)


func _run() -> void:
	root.size = Driver.game_window()
	pace = 1.0 / FPS
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--part="):
			_part = argument.trim_prefix("--part=").get_slice("/", 0).to_int() - 1
			_parts = argument.get_slice("/", 1).to_int()
	_film = Film.new(FPS, _parts > 1)
	var failure := Edited.put(dir.get_current_dir().path_join("content"), {"trade/shop": ['"money": 3000', '"money": %d' % SHOP_MONEY]})
	if failure == "":
		await _open("film")
		failure = await _play_out()
	failure = _film.finish(failure)
	await _leave()
	if failure != "":
		push_error(failure)
		quit(1)
		return
	print("video frames: %d at %d fps" % [_shots, FPS])
	print("GOCCHA_SHOP_FILM_OK")
	quit()


func _play_out() -> String:
	var layer := CanvasLayer.new()
	layer.layer = 100
	current_scene.add_child(layer)
	layer.add_child(_cursor)
	_cursor.position = _at
	var failure := await _begin_trade()
	if failure != "":
		return failure
	each = _shoot
	await _wait(1.5)
	await _still("nothing_selected")
	var shelf: Vector2 = drive.view.shop.window.get_global_rect().get_center() + Vector2(0, 60)
	var sword := _in_bag("鉄製の剣")
	await _carry(_bag_at(sword), shelf, "drag_to_shelf")
	await _carry(_shelf_at(_on_shelf("薬草軟膏")), _cell_at(Vector2i(5, 3)), "drag_to_bag")
	await _carry(_shelf_at(sword), _cell_at(Vector2i(7, 2)))
	await _wait(0.8)
	await _still("cannot_afford")
	var unknown := _in_bag("未鑑定の剣")
	await _go(_bag_at(unknown))
	await _wait(0.8)
	await _press_do()
	await _go(_shelf_at(unknown))
	await _wait(0.8)
	await _press_do()
	await _carry(_bag_at(_in_bag("鉄製の鱗鎧")), shelf)
	await _wait(1.0)
	await _still("shop_cannot_pay_after_drag")
	for name: String in ["鑑定の巻物", "鑑定の巻物", "砥石", "携帯食"]:
		var goods: Array[int] = drive.view.shop._goods
		for row: Dictionary in drive.view.visit.view.shop:
			if row.name == name and not goods.has(row.observed_id):
				await _go(_shelf_at(row.observed_id))
				break
		await _wait(0.4)
		if goods.size() == 2:
			await _go(shelf, false)
			await _wait(0.5)
			await _still("chosen_not_enough")
	await _go(shelf, false)
	await _wait(0.6)
	await _still("chosen_enough")
	await _press_do()
	if drive.view.port.issued[-1][0] != "exchange_action" or drive.view.port.issued[-1][2] != "":
		return "the exchange did not happen: %s, %s" % [drive.view.port.issued.slice(-3), _counter()]
	drive.tap(KEY_ESCAPE)
	await _wait(1.2)
	return ""


## The stage goes to the shopkeeper; here the pointer is seen to ask for it.
func _click_person(id: int) -> void:
	each = _shoot
	await _wait(0.7)
	await _go(_pixel(id), false)
	# They walk on while the pointer comes.
	_at = _pixel(id)
	_cursor.position = _at
	drive.click(MOUSE_BUTTON_LEFT, _at)
	await _wait(1.6)
	each = Callable()


func _walk() -> void:
	await super()
	var keeper := _keeper()
	if drive.view.orders.active() and keeper != 0 and not each.is_valid():
		var apart: Vector3 = drive.view.port.point(_person(keeper).position, 0) - drive.view.port.player_point()
		if Vector2(apart.x, apart.z).length() < NEAR and _person(keeper).velocity == Vector2.ZERO:
			each = _shoot


func _wait(seconds: float) -> void:
	await _steps(roundi(seconds * FPS))


func _press_do() -> void:
	await _go(_button_at(drive.view.shop._do))
	await _wait(1.3)


func _go(to: Vector2, press := true) -> void:
	var from := _at
	var frames := clampi(roundi(from.distance_to(to) / 45.0), 6, 18)
	for i in frames:
		_at = from.lerp(to, smoothstep(0.0, 1.0, (i + 1.0) / frames))
		_cursor.position = _at
		_point(_at)
		await _step()
	if press:
		for down in [true, false]:
			_press_down(down)
			await _steps(3)


## Picks the piece up, holds it for a while over where it goes, and lets go.
func _carry(from: Vector2, to: Vector2, still := "") -> void:
	await _go(from, false)
	await _wait(0.4)
	_press_down(true)
	await _steps(3)
	await _go(to, false)
	await _wait(0.7)
	if still != "":
		await _still(still)
	_press_down(false)
	await _wait(1.3)


func _press_down(down: bool) -> void:
	_cursor.down = down
	_cursor.queue_redraw()
	_button(_at, down)


func _still(name: String) -> void:
	if _part == 0:
		RenderingServer.render_loop_enabled = true
		await process_frame
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png("%s/%s.png" % [OUT, name])


func _shoot() -> void:
	RenderingServer.render_loop_enabled = _is_drawn(_shots)
	if _is_drawn(_shots):
		await RenderingServer.frame_post_draw
		_film.add(root.get_texture().get_image(), _shots + 1)
	_shots += 1


func _is_drawn(shot: int) -> bool:
	@warning_ignore("integer_division")
	return shot / STRETCH % _parts == _part
