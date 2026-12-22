extends SceneTree
## Offscreen stills and film of a composed character (#229) in the game as a player starts
## it, on the grass beside the start, the camera wheeled in and tilted down as far as a player
## can: seen from eight sides, then from the front walking in eight directions and in the
## other colour choices. Moves go through the port, the zoom and the turns through wheel and
## drag. Attacks, the throw, a hurt and the collapse are not filmed: parts_test.gd measures them.
##
##   bash tools/offscreen/run.sh build/parts/<name> res://explore/tests/parts_film.gd -- \
##       [<part id>,<part id>...] [<channel>=<choice>,...] [--<option>=<value>...]
##   bash tools/offscreen/frames_to_video.sh build/parts/<name>/film build/parts/<name>.mp4 30 <frames>
##
## The video goes beside the folder: run.sh refuses to replace a folder something was added to.
##
## Without ids it shows the list's first round, the body with the first part of every slot
## that goes together; the body is added when the ids leave it out. Named ids are shown as
## given, also a part the list holds back or a pair it keeps apart: the run prints which. Writes /out/stills/*.png, /out/film/frame_NNNN.png and
## /out/film/log.tsv, and prints the frame count the second command needs.
##
## Options, for what the plain run does not show. Without them the run is what it always was.
##   --view=game      the camera as the game opens it, not wheeled in or tilted: the size a
##                    player sees the figure at. --view=near is the plain run's camera.
##   --face=<name>    the figure's expression (rig.gd EXPRESSIONS): tired holds the lids half
##                    shut, sleep and pain shut, surprised wide with no blink.
##   --lids=<0..1>    holds the blink at this closure: 1 is the shut frame of a blink, 0 keeps
##                    a blink from falling on a still. --each holds 0 unless this says more.
##   --sides=<deg,..> the side stills to take, of 0 45 .. 315 (225 the front, 45 the back);
##                    none takes none.
##   --from=<deg>     the side the walk and the colour stills are seen from (plain run: 225).
##   --set=<channel>=<choice>,..   one colour combination to show in place of the plain run's
##                    rounds; give the option again for each combination. Channels left out
##                    keep the run's own choice. <choice> all stands for every choice of the
##                    channel, and two channels with all for every pair.
##   --each=<category or slot>     a catalogue: every part of it in turn on the run's other
##                    ids (the bare body without ids): a few steps away and back seen from
##                    --from, then stills from the sides (front and back unless --sides says)
##                    in each --set; no walk in eight directions.
##   --slice=<a>-<b>  of --each, only the a-th to b-th part: a run is stopped after 300 s,
##                    which 14 parts from one side fit in.
##   --caption        writes the still's name into the still, under the figure.
##   --sheet=<n>      also writes /out/sheet.png: every still cut out round the figure with
##                    its name, n to a row. --sheet=<n>x<k> enlarges each k times, unsmoothed,
##                    for the small figure of --view=game.

const Driver := preload("res://explore/tests/driver.gd")
const CharacterParts := preload("res://actor/character_parts.gd")
const Rig := preload("res://actor/rig.gd")
const BlinkClock := preload("res://actor/blink_clock.gd")
const OUT := "/out"
const FPS := 30
## Pixels of right-drag that turn the camera an eighth of the way round, and tilt it down.
const EIGHTH := Vector2(45.0 / Driver.DEGREES_PER_PIXEL, 0.0)
const TILT := Vector2(0.0, -90.0)
## Eighths from the view the game starts with to the one that faces the standing figure.
const FRONT := 5
## The way out from between the houses of the start onto the grass, walked unfilmed: each leg's
## direction and frames. Between houses the camera, this low, sees the figure from two sides only.
const INTO_THE_OPEN := [[Vector2(0.0, -1.0), 60], [Vector2(1.0, 0.0), 130]]
## Wheel steps in for the near view.
const NEAR := 8
## The box round the figure's feet that a sheet tile shows, in metres: room for a tail, a
## pack and tall ears, and under it for the name.
const TILE_HALF := 0.6
const TILE_TOP := 1.15
const TILE_MIN := Vector2i(230, 0)
const CAPTION_LINES := 2
const CAPTION_SIZE := 13


## A blink held at one closure for as long as the figure may blink.
class HeldBlink:
	extends BlinkClock
	var closure := 1.0

	func advance(_delta: float, allowed: bool) -> float:
		return closure if allowed else 0.0


var drive: Driver
var view: Node3D
var port: RefCounted
var ids: Array = []
var key := ""
var _log: FileAccess
## Of a catalogue, why the list would not offer a figure it showed.
var _refused: Array[String] = []
var _frames := 0
var _stills := 0
var _failure := ""
var near := true
var face := ""
var lids := -1.0
var sides: Array = []
var from := FRONT * 45
var sets: Array[Dictionary] = []
var each: Array = []
var slice := Vector2i(1, 0)
var caption := false
var sheet := 0
var enlarge := 1
var _turned := 0
var _label: Label
var _tiles: Array[Image] = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var chosen := {}
	var failure := _read_arguments(chosen)
	if failure != "":
		push_error(failure)
		quit(1)
		return
	for folder: String in ["/film", "/stills"]:
		DirAccess.make_dir_recursive_absolute(OUT + folder)
	_log = FileAccess.open(OUT + "/film/log.tsv", FileAccess.WRITE)
	_log.store_line("frame\tlabel\tclip\tphase\tat\tdrawn")
	view = load(Driver.SCENE).instantiate()
	root.add_child(view)
	view.set_process(false)
	drive = Driver.new(self, null, null, view)
	port = view.port
	drive.frame()
	if near:
		for i in NEAR:
			drive.wheel(MOUSE_BUTTON_WHEEL_UP)
		drive.drag(MOUSE_BUTTON_RIGHT, TILT)
	if face != "":
		view.player.expression = face
	if lids >= 0.0:
		var held := HeldBlink.new(0)
		held.closure = lids
		view.player._blink = held
	if caption:
		_add_caption()
	_show(chosen)
	for leg: Array in INTO_THE_OPEN:
		port.set_move(leg[0])
		for i: int in leg[1]:
			drive.frame()
	port.set_move(Vector2.ZERO)
	for i in 20:
		drive.frame()
	if each.is_empty():
		await _one_figure(chosen)
	else:
		await _catalogue(chosen)
	if sheet > 0:
		_write_sheet()
	await drive.dispose()
	if _failure != "":
		push_error(_failure)
		quit(1)
		return
	if each.is_empty():
		print("parts: %s" % ", ".join(PackedStringArray(ids)))
		if CharacterParts.refused(ids) != "":
			print("not offered to a player: %s" % CharacterParts.refused(ids))
	else:
		print("catalogue: %s" % ", ".join(PackedStringArray(each)))
		for line: String in _refused:
			print("not offered to a player: %s" % line)
	print("stills: %d" % _stills)
	print("video frames: %d at %d fps" % [_frames, FPS])
	print("GOCCHA_PARTS_FILM_OK")
	quit()


## The figure of the run from the sides, walking in eight directions, and in other colours.
func _one_figure(chosen: Dictionary) -> void:
	for i in 8:
		if i * 45 in sides:
			await _film("side_%d" % (i * 45), 3)
			await _still("side_%d" % (i * 45))
		drive.drag(MOUSE_BUTTON_RIGHT, EIGHTH)
	drive.drag(MOUSE_BUTTON_RIGHT, EIGHTH * (from / 45))
	for i in 8:
		port.set_move(Vector2.from_angle(i * PI / 4.0))
		await _film("walk_%d" % (i * 45), 10)
		port.set_move(Vector2.ZERO)
		await _film("stand_%d" % (i * 45), 8)
	if not sets.is_empty():
		# The walk left the figure turned: it faces again as it stood for the side stills.
		port.set_move(INTO_THE_OPEN[-1][0])
		await _film("turn", 4)
		port.set_move(Vector2.ZERO)
		await _film("stand", 8)
		for i in sets.size():
			_show(_over(chosen, sets[i]))
			await _film("set_%d" % (i + 1), 6)
			await _still("set_%d_%s" % [i + 1, _words(sets[i])])
		return
	var channels: Array = CharacterParts.catalog().channels
	var most := 0
	for channel: Dictionary in channels:
		most = maxi(most, (channel.choices as Array).size())
	for turn in range(1, most):
		var other := {}
		for channel: Dictionary in channels:
			other[channel.channel] = channel.choices[turn % (channel.choices as Array).size()].id
		_show(other)
		await _film("colours_%d" % turn, 6)
		await _still("colours_%d" % turn)


## Every part of `each` in turn on the run's other ids: seen from `from` a few steps away and
## back, which leaves it facing as it stood, then from the sides in each colour set.
func _catalogue(chosen: Dictionary) -> void:
	var base := ids.duplicate()
	var combinations: Array[Dictionary] = [{}]
	if not sets.is_empty():
		combinations = sets
	var start := drive.here()
	var ahead: Vector2 = INTO_THE_OPEN[-1][0]
	for id: String in each:
		ids = base.filter(func(other: String) -> bool: return CharacterParts.rows()[other].slot != CharacterParts.rows()[id].slot)
		ids.append(id)
		if CharacterParts.refused(ids) != "":
			_refused.append(CharacterParts.refused(ids))
		_show(chosen)
		_turn_to(from)
		for step: Vector2 in [-ahead, ahead]:
			port.set_move(step)
			await _film("%s_walk" % id, 12)
		port.set_move(Vector2.ZERO)
		await _film("%s_stand" % id, 6)
		if drive.here().distance_to(start) > 0.5 and _failure == "":
			_failure = "%s: the figure stands %.2f tiles from where the catalogue began" % [id, drive.here().distance_to(start)]
		for colours in combinations:
			_show(_over(chosen, colours))
			var name := id if colours.is_empty() else "%s_%s" % [id, _words(colours)]
			for side: int in sides:
				_turn_to(side)
				await _film("%s_side_%d" % [name, side], 3)
				await _still("%s_side_%d" % [name, side])


## Turns the camera to the side still `side` degrees, by whole eighths.
func _turn_to(side: int) -> void:
	var eighths := posmod((side - _turned) / 45, 8)
	if eighths > 0:
		drive.drag(MOUSE_BUTTON_RIGHT, EIGHTH * eighths)
	_turned = side


static func _over(chosen: Dictionary, colours: Dictionary) -> Dictionary:
	var out := chosen.duplicate()
	out.merge(colours, true)
	return out


static func _words(colours: Dictionary) -> String:
	var out := PackedStringArray()
	for channel: String in colours:
		out.append("%s-%s" % [channel, colours[channel]])
	return "_".join(out)


func _choices(channel: String) -> Array:
	var known := []
	for row: Dictionary in CharacterParts.catalog().channels:
		if row.channel == channel:
			for choice: Dictionary in row.choices:
				known.append(choice.id)
	return known


## One --option=value; "" or what is wrong with it.
func _read_option(name: String, value: String) -> String:
	var rows := CharacterParts.rows()
	match name:
		"view":
			if value not in ["near", "game"]:
				return "--view is near or game, not %s" % value
			near = value == "near"
		"face":
			if value not in Rig.EXPRESSIONS:
				return "--face=%s is no expression; rig.gd has %s" % [value, ", ".join(Rig.EXPRESSIONS)]
			face = value
		"lids":
			if not value.is_valid_float() or value.to_float() < 0.0 or value.to_float() > 1.0:
				return "--lids is a closure from 0 to 1, not %s" % value
			lids = value.to_float()
		"sides", "from":
			var turns := []
			for word in value.split(",", false):
				if word == "none" and name == "sides":
					continue
				if not word.is_valid_int() or word.to_int() % 45 != 0 or word.to_int() < 0 or word.to_int() >= 360:
					return "--%s takes 0, 45 .. 315, not %s" % [name, word]
				turns.append(word.to_int())
			if name == "sides":
				sides = turns if not turns.is_empty() else [-1]
			elif turns.size() != 1:
				return "--from takes one side"
			else:
				from = turns[0]
		"set":
			var grown: Array[Dictionary] = [{}]
			for word in value.split(",", false):
				var channel := word.get_slice("=", 0)
				var known := _choices(channel)
				var wanted: Array = known if word.get_slice("=", 1) == "all" else [word.get_slice("=", 1)]
				if known.is_empty() or wanted.any(func(choice: String) -> bool: return choice not in known):
					return "no %s in --set; the list has %s" % [word, known if not known.is_empty() else CharacterParts.catalog().channels.map(func(row: Dictionary) -> String: return row.channel)]
				var next: Array[Dictionary] = []
				for combination in grown:
					for choice: String in wanted:
						next.append(_over(combination, {channel: choice}))
				grown = next
			sets.append_array(grown)
		"each":
			for id: String in rows:
				if id != CharacterParts.catalog().body and value in [rows[id].category, rows[id].slot]:
					each.append(id)
			if each.is_empty():
				return "--each=%s: the list has no part of that category or slot" % value
		"slice":
			if not value.get_slice("-", 0).is_valid_int() or not value.get_slice("-", 1).is_valid_int():
				return "--slice is <first>-<last>, not %s" % value
			slice = Vector2i(value.get_slice("-", 0).to_int(), value.get_slice("-", 1).to_int())
		"caption":
			caption = true
		"sheet":
			var row := value.get_slice("x", 0)
			var times := value.get_slice("x", 1) if "x" in value else "1"
			if not row.is_valid_int() or row.to_int() < 1 or not times.is_valid_int() or times.to_int() < 1 or times.to_int() > 8:
				return "--sheet is the number of stills to a row, or <row>x<times enlarged up to 8>, not %s" % value
			sheet = row.to_int()
			enlarge = times.to_int()
			caption = true
		_:
			return "no option --%s; see the head of parts_film.gd" % name
	return ""


## The ids, colour choices and options after `--`; a wrong one is named with what the list has.
func _read_arguments(chosen: Dictionary) -> String:
	var rows := CharacterParts.rows()
	var catalog := CharacterParts.catalog()
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--"):
			# run.sh adds --capture to every run.
			if argument != "--capture":
				var wrong := _read_option(argument.trim_prefix("--").get_slice("=", 0), argument.substr(argument.find("=") + 1) if "=" in argument else "")
				if wrong != "":
					return wrong
			continue
		for word in argument.split(",", false):
			if "=" in word:
				chosen[word.get_slice("=", 0)] = word.get_slice("=", 1)
			elif not rows.has(word):
				return "no part %s in the list; it has %s" % [word, ", ".join(PackedStringArray(rows.keys()))]
			else:
				ids.append(word)
	for channel: String in chosen:
		var known := []
		for row: Dictionary in catalog.channels:
			if row.channel == channel:
				for choice: Dictionary in row.choices:
					known.append(choice.id)
		if not chosen[channel] in known:
			return "no %s=%s; the list has %s" % [channel, chosen[channel], known]
	if ids.is_empty() and each.is_empty():
		# The list's first round: the first part of every slot, where the list wears those together.
		ids = Array(catalog.rounds[0].parts).duplicate()
	if not catalog.body in ids:
		ids.append(catalog.body)
	if not each.is_empty() and lids < 0.0:
		lids = 0.0
	if sides.is_empty():
		sides = range(0, 360, 45) if each.is_empty() else [FRONT * 45, (FRONT * 45 + 180) % 360]
	sides.erase(-1)
	if slice.y > 0:
		if each.is_empty() or slice.x < 1 or slice.x > slice.y or slice.x > each.size():
			return "--slice=%d-%d does not fit the %d parts of --each" % [slice.x, slice.y, each.size()]
		each = each.slice(slice.x - 1, slice.y)
	return ""


func _show(chosen: Dictionary) -> void:
	key = CharacterParts.look(ids, chosen)
	view.player.body().show_character(key)


func _film(label: String, frames: int) -> void:
	for i in frames:
		drive.frame()
		await RenderingServer.frame_post_draw
		_frames += 1
		_save("%s/film/frame_%04d.png" % [OUT, _frames])
		var shown: Dictionary = view.player.observe()
		_log.store_line("\t".join([str(_frames), label, shown.clip, "%.3f" % shown.phase,
			"%.2f,%.2f" % [drive.here().x, drive.here().y], view.player.body().drawn]))
		if view.player.body().drawn != key and _failure == "":
			_failure = "frame %d drew %s" % [_frames, view.player.body().drawn]


func _still(label: String) -> void:
	_stills += 1
	var path := "%s/stills/%02d_%s.png" % [OUT, _stills, label]
	if not caption:
		_save(path)
		return
	# The name is drawn over the same picture: the game does not move for it.
	var tile := _tile()
	_label.text = "%02d %s" % [_stills, label]
	_label.position = Vector2(tile.position.x, tile.end.y - _label.size.y)
	_label.size.x = tile.size.x
	_label.visible = true
	await RenderingServer.frame_post_draw
	_save(path)
	_label.visible = false
	if sheet > 0:
		_tiles.append(root.get_texture().get_image().get_region(tile))


func _add_caption() -> void:
	var layer := CanvasLayer.new()
	root.add_child(layer)
	_label = Label.new()
	_label.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
	_label.max_lines_visible = CAPTION_LINES
	_label.add_theme_font_size_override("font_size", CAPTION_SIZE)
	_label.add_theme_color_override("font_color", Color.WHITE)
	var back := StyleBoxFlat.new()
	back.bg_color = Color(0.0, 0.0, 0.0, 0.8)
	_label.add_theme_stylebox_override("normal", back)
	_label.custom_minimum_size.y = (CAPTION_SIZE + 5) * CAPTION_LINES
	_label.size.y = _label.custom_minimum_size.y
	_label.visible = false
	layer.add_child(_label)


## The part of the picture a sheet shows for the figure where it stands: the box round it as
## the camera sees it, with the name's lines under it.
func _tile() -> Rect2i:
	var feet: Vector3 = view.player.global_position
	var seen := Rect2(view.camera.unproject_position(feet), Vector2.ZERO)
	for x: float in [-TILE_HALF, TILE_HALF]:
		for y: float in [0.0, TILE_TOP]:
			for z: float in [-TILE_HALF, TILE_HALF]:
				seen = seen.expand(view.camera.unproject_position(feet + Vector3(x, y, z)))
	var tile := Rect2i(seen)
	tile = tile.grow_individual(maxi(0, (TILE_MIN.x - tile.size.x) / 2), 0, maxi(0, (TILE_MIN.x - tile.size.x + 1) / 2), int(_label.size.y))
	return tile.intersection(Rect2i(Vector2i.ZERO, root.get_texture().get_size()))


func _write_sheet() -> void:
	var cell := Vector2i.ZERO
	for tile in _tiles:
		cell = cell.max(tile.get_size())
	if _tiles.is_empty():
		return
	var rows := ceili(float(_tiles.size()) / sheet)
	var page := Image.create(cell.x * mini(sheet, _tiles.size()), cell.y * rows, false, _tiles[0].get_format())
	page.fill(Color.BLACK)
	for i in _tiles.size():
		var tile := _tiles[i]
		# Tiles stand on one line: the name is the bottom of each.
		page.blit_rect(tile, Rect2i(Vector2i.ZERO, tile.get_size()),
			Vector2i(i % sheet * cell.x + (cell.x - tile.get_width()) / 2, i / sheet * cell.y + cell.y - tile.get_height()))
	if enlarge > 1:
		page.resize(page.get_width() * enlarge, page.get_height() * enlarge, Image.INTERPOLATE_NEAREST)
	if page.save_png(OUT + "/sheet.png") != OK and _failure == "":
		_failure = "could not write the sheet"
	print("sheet: %d stills, %d to a row, %dx%d" % [_tiles.size(), sheet, page.get_width(), page.get_height()])


func _save(path: String) -> void:
	if root.get_texture().get_image().save_png(path) != OK and _failure == "":
		_failure = "could not write " + path
