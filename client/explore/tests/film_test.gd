extends SceneTree
## What film.gd promises the film scripts: every picture reaches the encoder whole and in order,
## and a film that may lack one is a failure. A stand-in plays the encoder, since not every
## machine that runs these tests has ffmpeg; the offscreen films use the real one.

const Film := preload("res://explore/tests/film.gd")
const CaseRunner := preload("res://explore/tests/case_runner.gd")
const SIZE := Vector2i(640, 360)

var _dir := DirAccess.create_temp("film_test")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	await CaseRunner.run(self, [_every_picture_arrives_in_order, _an_encoder_that_fails_is_told,
			_an_encoder_that_is_missing_is_told, _a_missing_frame_is_told, _a_picture_of_another_size_is_told,
			_an_empty_film_is_told, _the_first_failure_is_kept], func() -> void: _dir = null, func(ran: int) -> String: return "film: %d cases" % ran)


## A program in the encoder's or the prober's place; $film is the file it was given.
func _program(name: String, body: String) -> String:
	var path := _dir.get_current_dir().path_join(name)
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string("#!/bin/bash\nfilm=\"${@: -1}\"\n" + body + "\n")
	file.close()
	FileAccess.set_unix_permissions(path, 0x1C0)  # rwx for the owner
	return path


func _film(encoder: String, counted: String) -> Film:
	return Film.new(30, false, _path(), encoder, _program("probe", "echo " + counted))


func _path() -> String:
	return _dir.get_current_dir().path_join("film")


func _picture(color: Color, size := SIZE) -> Image:
	var image := Image.create_empty(size.x, size.y, false, Image.FORMAT_RGBA8)
	image.fill(color)
	image.set_pixel(size.x - 1, size.y - 1, Color.WHITE)
	return image


func _every_picture_arrives_in_order() -> String:
	var film := _film(_program("encoder", "cat > \"$film\""), "3")
	var wanted := PackedByteArray()
	for color: Color in [Color.RED, Color.GREEN, Color.BLUE]:
		var picture := _picture(color)
		film.add(picture)
		picture.convert(Image.FORMAT_RGB8)
		wanted.append_array(picture.get_data())
	var failure := film.finish()
	if failure != "":
		return failure
	return "" if FileAccess.get_file_as_bytes(_path()) == wanted and film.frames == 3 else "other bytes arrived"


func _an_encoder_that_fails_is_told() -> String:
	for body: String in ["cat > /dev/null; exit 3", "cat > /dev/null; echo broken >&2", "exit 3"]:
		var film := _film(_program("encoder", body), "20")
		for i in 20:
			film.add(_picture(Color.RED))
		if not film.finish().begins_with("the encoder"):
			return "'%s' passed as a film" % body
	return ""


func _an_encoder_that_is_missing_is_told() -> String:
	var film := _film(_dir.get_current_dir().path_join("nothing"), "2")
	for i in 2:
		film.add(_picture(Color.RED))
	return "" if film.finish() != "" else "a film without an encoder"


func _a_missing_frame_is_told() -> String:
	var film := _film(_program("encoder", "cat > \"$film\""), "1")
	for i in 2:
		film.add(_picture(Color.RED))
	return "" if film.finish().contains("2 frames filmed") else "a film of one frame passed for two"


func _a_picture_of_another_size_is_told() -> String:
	var film := _film(_program("encoder", "cat > \"$film\""), "1")
	film.add(_picture(Color.RED))
	film.add(_picture(Color.RED, SIZE / 2))
	return "" if film.finish().contains("frame 2") else "a picture of another size went into the film"


func _an_empty_film_is_told() -> String:
	return "" if _film("true", "0").finish() != "" else "an empty film passed"


func _the_first_failure_is_kept() -> String:
	var told: String = _film("true", "0").finish("stuck on the way")
	return "" if told == "stuck on the way" else "'%s' hides what stopped the script" % told
