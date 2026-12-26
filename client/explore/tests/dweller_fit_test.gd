extends SceneTree
## Holds every (place, enemy) pair in content/dungeons/dwellers.json to a physical fit rule:
## a creature's real animated width in its model (legs included) must not exceed the narrowest
## passage of any place it lives in. Everything is read from the definitions and models, never
## decided by a creature or place name.

const Creature := preload("res://actor/creature_figure.gd")
const Bodies := preload("res://actor/creature_bodies.gd")
const Probe := preload("res://actor/tests/body_probe.gd")

const LAYOUTS := "../content/dungeons/layouts.tsv"
const DWELLERS := "../content/dungeons/dwellers.json"
const SAMPLES := 16
const STEP_S := 0.1
const MOVE_MPS := 1.2


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var failure := _check_all_dwellers_fit()
	if failure == "":
		failure = _wide_body_fails_narrow_passage()
	if failure != "":
		push_error(failure)
		quit(1)
		return
	print("GOCCHA_TEST_OK")
	quit()


## The widest round body [m] that gets through each kind of place, by the tiles its passages have in
## content/dungeons/layouts.tsv: where one of two tiles steps aside by one, its corners are the root of two
## apart. That the dug floors leave as much, crates/sim/src/explore/dungeon/tests.rs holds. A place dug from
## a file of its own has one tile there, and no way on its grid can be narrower.
static func _corridors() -> Dictionary:
	var path := ProjectSettings.globalize_path("res://").path_join(LAYOUTS)
	var out := {}
	for line: String in FileAccess.get_file_as_string(path).split("\n"):
		if not line.begins_with("style\t"):
			continue
		var cols := line.split("\t")
		# Column 1 is kind, column 10 is corridor width in tiles.
		out[cols[1]] = Vector2(1.0, int(cols[10]) - 1).length()
	return out


## Real horizontal span across rest, idle, and move poses, legs and appendages included [m].
func _animated_width(kind: String) -> float:
	var body: Node3D = Creature.new(kind, 1)
	root.add_child(body)
	var widest := 0.0
	for phase: String in ["idle", "move"]:
		for i in SAMPLES:
			var clock := i * STEP_S
			var at := Vector3(0.0, 0.0, clock * MOVE_MPS) if phase == "move" else Vector3.ZERO
			body.present(at, {"phase": phase, "heading": 0.0, "phase_start_tick": 0}, 0.0, 0.0, clock)
			var min_x := INF
			var max_x := -INF
			for pt: Vector3 in Probe.points(body.skeleton):
				min_x = minf(min_x, pt.x)
				max_x = maxf(max_x, pt.x)
			widest = maxf(widest, max_x - min_x)
	body.free()
	return widest


static func _fits(width_m: float, passage_m: float) -> bool:
	return width_m <= passage_m


func _check_all_dwellers_fit() -> String:
	var corridors := _corridors()
	if corridors.is_empty():
		return "no corridor widths read from layouts.tsv"
	var path := ProjectSettings.globalize_path("res://").path_join(DWELLERS)
	var places: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path)).places
	var widths := {}
	var checked := 0
	for place: String in places:
		if not corridors.has(place):
			return "place %s has no row in layouts.tsv" % place
		var passage: float = corridors[place]
		for entry: Dictionary in places[place]:
			var enemy: String = entry.enemy
			if not widths.has(enemy):
				widths[enemy] = _animated_width(enemy)
			var w: float = widths[enemy]
			print("fit: %s in %s -> body %.3f m <= passage %.2f m" % [enemy, place, w, passage])
			if not _fits(w, passage):
				return "%s is %.3f m wide (legs included), wider than %s's %.2f m passage" % [enemy, w, place, passage]
			checked += 1
	if checked == 0:
		return "no dweller pairs found in dwellers.json"
	print("dweller fit: %d (place, enemy) pairs fit within narrowest passage" % checked)
	return ""


## Negative control: find any body wider than the narrowest shipped corridor and verify _fits rejects it.
func _wide_body_fails_narrow_passage() -> String:
	var corridors := _corridors()
	var narrowest := INF
	for place: String in corridors:
		narrowest = minf(narrowest, float(corridors[place]))
	for kind: String in Bodies.ROWS:
		var w := _animated_width(kind)
		if w > narrowest:
			if _fits(w, narrowest):
				return "fit rule accepted %.3f m body (%s) in %.2f m passage" % [w, kind, narrowest]
			print("control: %.3f m body (%s) rejected in %.2f m passage" % [w, kind, narrowest])
			return ""
	return "no body in creature_bodies.gd exceeds %.1f m for negative control" % narrowest
