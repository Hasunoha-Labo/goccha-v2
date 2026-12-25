extends RefCounted
## Turns drawn pictures into one video as they come. Compressing each to a PNG first takes three
## times as long as drawing it. The film is /out/film.mp4; with `--png` after `--` it is
## /out/frames/frame_*.png instead, for a comparison by pixel or for parts drawn side by side,
## which tools/offscreen/frames_to_video.sh then joins.
## To pass the way to what is filmed without drawing it, set RenderingServer.render_loop_enabled to
## false, and back to true before the first picture, or the film waits for ever. A run ends after 300 s:
## make the film shorter, never that limit longer.
## With two films in one script, finish the one begun later first, or both encoders wait for each other.
## Hand over every picture with add() and end with finish(), also after a failure: what was drawn
## until then can still be watched.

const OUT := "/out/film.mp4"
const FRAMES := "/out/frames"

## Pictures in the film so far.
var frames := 0
var _fps: int
var _png: bool
var _out: String
var _encoder: String
var _probe: String
var _size := Vector2i.ZERO
var _pipe := {}
var _failure := ""


## A test names its own programs and file.
func _init(fps: int, png := false, out := OUT, encoder := "ffmpeg", probe := "ffprobe") -> void:
	_fps = fps
	_png = png or OS.get_cmdline_user_args().has("--png")
	_out = out
	_encoder = encoder
	_probe = probe


## `number` is the picture's place in a film whose other parts are drawn elsewhere.
func add(image: Image, number := frames + 1) -> void:
	if _failure != "":
		return
	if _png:
		DirAccess.make_dir_recursive_absolute(FRAMES)
		if image.save_png("%s/frame_%04d.png" % [FRAMES, number]) != OK:
			_failure = "could not write frame %d" % number
			return
	else:
		if frames == 0:
			_start(image.get_size())
		elif image.get_size() != _size:
			_failure = "frame %d is %s, the film %s" % [number, image.get_size(), _size]
		if _failure != "":
			return
		image.convert(Image.FORMAT_RGB8)
		if not _pipe.stdio.store_buffer(image.get_data()):
			_failure = "the encoder stopped before frame %d" % number
			return
	frames += 1


## What went wrong first: `before`, what kept the script from playing on, or a picture that is
## not known to be in the film. "" when nothing did.
func finish(before := "") -> String:
	if not _pipe.is_empty():
		_pipe.stdio.close()
		while OS.is_process_running(_pipe.pid):
			OS.delay_msec(5)
		var code := OS.get_process_exit_code(_pipe.pid)
		var told: String = _pipe.stderr.get_as_text().strip_edges()
		_pipe = {}
		if code != 0 or told != "":
			_failure = "the encoder failed (%d): %s" % [code, told]
		elif _failure == "":
			_failure = _count()
	if _failure == "" and frames == 0:
		_failure = "nothing was filmed"
	return before if before != "" else _failure


func _start(size: Vector2i) -> void:
	_size = size
	# In fragments, so that a film whose game was stopped still plays. record.py waits for the last.
	_pipe = OS.execute_with_pipe(_encoder, ["-v", "error", "-xerror", "-f", "rawvideo", "-pix_fmt", "rgb24",
			"-s", "%dx%d" % [size.x, size.y], "-r", str(_fps), "-i", "pipe:0", "-c:v", "libx264", "-pix_fmt", "yuv420p",
			"-crf", "18", "-movflags", "+frag_keyframe+empty_moov", _out])
	if _pipe.is_empty():
		_failure = "could not start " + _encoder


func _count() -> String:
	var told := []
	var code := OS.execute(_probe, ["-v", "error", "-count_frames", "-select_streams", "v:0",
			"-show_entries", "stream=nb_read_frames", "-of", "csv=p=0", _out], told, true)
	var count: String = told[0].strip_edges() if not told.is_empty() else ""
	return "" if code == 0 and count == str(frames) else "%d frames filmed, but the film says '%s' (%d)" % [frames, count, code]
