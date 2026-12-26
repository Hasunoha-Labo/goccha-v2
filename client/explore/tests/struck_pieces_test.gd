extends "res://explore/tests/combat_view_test.gd"
## What flies off a struck body (#121), over every kind of piece and drawn blows, bodies and grounds:
## how many, for how long, where they come down, and that a blow which was stopped, one which came
## through in part and one which came through whole look different on every outside.
const StruckPieces := preload("res://explore/struck_pieces.gd")
const Blow := preload("res://actor/fall_blow.gd")
const TPS := 64.0
const KINDS: Array[String] = ["chips", "splinters", "drops", "sparks", "grains"]
const FORCES := [Blow.LEAST_FORCE, 1.0, 1.2, Blow.MOST_FORCE]
const THROWS := 60

var _rng := RandomNumberGenerator.new()


func _run() -> void:
	_rng.seed = 121
	world = Encounter.new(World.meadow(Vector2i(20, 20)), START)
	_reset_rows()
	drive = Driver.new(self, world)
	view = drive.view
	drive.frame(FRAME)
	await Cases.run(self, [_is_ready_for_the_first_blow, _grows, _fits_the_screen, _goes_away, _comes_down_on_the_ground, _keeps_to_the_clock, _told_apart, _shows_the_picture, _strikes_once],
			drive.dispose, func(count: int) -> String:
				print("GOCCHA_STRUCK_PIECES_TEST_OK")
				return "struck pieces: %d cases" % count)


## Both materials are drawn as the place is, so that the first blow need not wait for them, and what
## draws them then goes.
func _is_ready_for_the_first_blow() -> String:
	var pieces: Node3D = view.combat.effects.pieces
	var ahead := pieces.get_children().filter(func(one: Node) -> bool: return not one in [pieces._matte, pieces._glowing])
	var paints := ahead.map(func(one: MultiMeshInstance3D) -> Material: return one.multimesh.mesh.material)
	if not pieces._matte.multimesh.mesh.material in paints or not pieces._glowing.multimesh.mesh.material in paints:
		return "a material is first drawn at the first blow"
	if not ahead.all(func(one: MultiMeshInstance3D) -> bool: return one.visible and one.multimesh.instance_count == 1):
		return "what is drawn ahead is not drawn"
	await _drawn_once()
	return "" if pieces.get_child_count() == 2 else "what was drawn ahead stays"


## More for a harder blow, a kill and a larger part of the blow, and never more than one may throw.
func _grows() -> String:
	var pieces := StruckPieces.new()
	for kind in KINDS:
		for killed: bool in [false, true]:
			for i in FORCES.size():
				var last := -1
				for step in 21:
					var part := step / 20.0
					var count := pieces.count(kind, FORCES[i], part, killed)
					if count < last or count > StruckPieces.EACH:
						return "%s: %d pieces at %.2f after %d" % [kind, count, part, last]
					if i > 0 and count < pieces.count(kind, FORCES[i - 1], part, killed):
						return "%s: fewer for a harder blow" % kind
					if killed and count < pieces.count(kind, FORCES[i], part, false):
						return "%s: fewer for a kill" % kind
					last = count
				if last < 4:
					return "%s: hardly anything of a whole blow" % kind
	if pieces.count("", 1.0, 1.0, true) != 0 or pieces.count("grains", 1.0, 0.0, true) != 0:
		return "something comes off what sheds nothing"
	pieces.shows_grains = false
	if pieces.count("grains", 1.5, 1.0, true) != 0:
		return "grains fly although they are turned off"
	pieces.free()
	return ""


func _burst(kind: String, count: int, at: Vector3, floor_at: float) -> Dictionary:
	var along := Vector3(_rng.randf_range(-1, 1), _rng.randf_range(-1, 1), _rng.randf_range(-1, 1)).normalized()
	var out := Vector3(_rng.randf_range(-1, 1), 0, _rng.randf_range(-1, 1)).normalized()
	return {"kind": kind, "count": count, "at": at, "along": along, "out": out, "force": _rng.randf_range(Blow.LEAST_FORCE, Blow.MOST_FORCE),
		"shades": [Color.RED, Color.GREEN], "floor": floor_at}


## However many are struck in one tick or in quick succession, the screen never holds more than its
## room, and of the last tick everybody shows something.
func _fits_the_screen() -> String:
	var pieces := StruckPieces.new()
	for turn in 20:
		var bursts: Array[Dictionary] = []
		var wanted := {}
		for i in _rng.randi_range(1, 40):
			var at := Vector3(i * 10.0, 0.5, 0.0)
			bursts.append(_burst(KINDS[_rng.randi() % KINDS.size()], _rng.randi_range(1, StruckPieces.EACH), at, 0.0))
			wanted[i] = true
		pieces.throw(bursts, turn * 3.0)
		pieces.show_at(turn * 3.0 + 1.0, TPS)
		if pieces._ring.size() > StruckPieces.ROOM or pieces.shown.size() > StruckPieces.ROOM:
			return "%d pieces at once" % pieces._ring.size()
		for piece in pieces._ring:
			if piece.tick == turn * 3.0:
				wanted.erase(roundi(piece.arcs[0][1].x / 10.0))
		if not wanted.is_empty():
			return "%d of %d struck bodies shed nothing" % [wanted.size(), bursts.size()]
	pieces.free()
	return ""


func _goes_away() -> String:
	var pieces := StruckPieces.new()
	for turn in THROWS:
		var kind := KINDS[turn % KINDS.size()]
		pieces.throw([_burst(kind, 12, Vector3(0, _rng.randf_range(0.05, 4.0), 0), 0.0)] as Array[Dictionary], 0.0)
		for piece in pieces._ring:
			if piece.ends > (1.0 if kind == "grains" else StruckPieces.GONE):
				return "%s last %.2f s" % [kind, piece.ends]
		pieces.show_at(StruckPieces.GONE * TPS, TPS)
		if not pieces._ring.is_empty() or pieces._matte.visible or pieces._glowing.visible:
			return "%s are still there after %.1f s" % [kind, StruckPieces.GONE]
	pieces.free()
	return ""


## On level ground, slopes and steps, up and down: what lies, lies on the ground, nothing goes under a
## level or falling ground, and the red grains never lie.
func _comes_down_on_the_ground() -> String:
	var lies := 0
	for turn in THROWS * 3:
		var pieces := StruckPieces.new()
		var slope := _rng.randf_range(-0.6, 0.6) if turn % 3 else 0.0
		var step := _rng.randf_range(-0.5, 0.5) if turn % 3 == 2 else 0.0
		var height := func(x: float) -> float: return 3.0 + slope * x + (step if x > 0.4 else 0.0)
		pieces.ground = func(point: Vector3) -> Vector3: return Vector3(point.x, height.call(point.x), point.z)
		var kind := KINDS[turn % KINDS.size()]
		pieces.throw([_burst(kind, 12, Vector3(0, _rng.randf_range(3.1, 4.5), 0), 3.0)] as Array[Dictionary], 0.0)
		for piece in pieces._ring:
			for arc: Array in piece.arcs:
				if arc[2] == StruckPieces.RESTS:
					lies += 1
					if kind == "grains":
						return "a grain lies on the ground"
					if absf(arc[1].y - piece.size.y * 0.5 - height.call(arc[1].x)) > 0.001:
						return "%s lie %.3f m off the ground" % [kind, arc[1].y - height.call(arc[1].x)]
			if turn % 3:
				continue
			var age := 0.0
			while age < piece.ends:
				var i: int = piece.arcs.size() - 1
				while piece.arcs[i][0] > age:
					i -= 1
				if piece.arcs[i][2] != StruckPieces.RESTS:
					var at := StruckPieces._at(StruckPieces.FLIGHT[kind], piece.arcs[i], age - piece.arcs[i][0])
					if at.y < 3.0 - 0.02:
						return "%s fly %.3f m under the ground" % [kind, 3.0 - at.y]
				age += 0.01
		pieces.free()
	return "" if lies > 200 else "only %d pieces came to lie" % lies


## The same clock gives the same picture, whatever was shown between.
func _keeps_to_the_clock() -> String:
	var pieces := StruckPieces.new()
	for turn in 10:
		pieces.clear()
		if pieces._matte.visible or pieces._glowing.visible or not pieces._ring.is_empty():
			return "clear() leaves pieces"
		var bursts: Array[Dictionary] = []
		for kind in KINDS:
			bursts.append(_burst(kind, 8, Vector3(0, 1, 0), 0.0))
		pieces.throw(bursts, 100.0)
		var clock := 100.0 + _rng.randf_range(1.0, 15.0)
		pieces.show_at(clock, TPS)
		var before := pieces.shown.duplicate()
		if before.size() != pieces._ring.size():
			return "%d of %d pieces fly %.1f ticks after the blow" % [before.size(), pieces._ring.size(), clock - 100.0]
		pieces.show_at(clock + 1.0, TPS)
		if range(before.size()).any(func(i: int) -> bool: return pieces.shown[i] == before[i]):
			return "a piece stands still in the air"
		pieces.show_at(clock, TPS)
		if pieces.shown != before:
			return "the same moment looks different the second time"
	pieces.free()
	return ""


## What one blow shows: how many of each kind fly, the flash on the body and how far it sways.
func _look(share: int, outside: String, worn: Variant) -> Dictionary:
	var blow := Blow.unseen(0.0, 0.2, 0.5)
	var met := {}
	if share < 100:
		met.block = {"outside": outside}
		if worn != null:
			met.block = {"outside": worn, "worn": "vest"}
	if share > 0:
		met.hurt = {"outside": outside}
	var counts := {}
	for burst: Dictionary in view.combat._bursts(7, blow, share / 100.0, false, met):
		counts[burst.kind] = counts.get(burst.kind, 0) + burst.count
	var flash: Dictionary = view.combat.effects.flash_of(false, share / 100.0)
	return {"counts": counts, "flash": flash.tint}


## Stopped, half through and through, on every outside, bare and under every material a piece is of:
## either other pieces fly, or half as many again. Where nothing flies, or the grains are turned off,
## the flash alone tells them apart.
func _told_apart() -> String:
	var sheds: Dictionary = view.combat._sheds
	if sheds.size() < 20:
		return "only %d outsides" % sheds.size()
	for grains: bool in [true, false]:
		view.combat.effects.pieces.shows_grains = grains
		for outside: String in sheds:
			for worn: Variant in [null, ""] + sheds.keys():
				var looks := [0, 50, 100].map(func(share: int) -> Dictionary: return _look(share, outside, worn))
				for i in 2:
					var one: Dictionary = looks[i]
					var other: Dictionary = looks[i + 1]
					var tint: Color = one.flash
					if other.flash.a - tint.a < 0.15 or other.flash.r - tint.r < 0.1:
						return "the flash is alike on %s" % outside
					var apart: bool = not grains or one.counts.is_empty() and other.counts.is_empty()
					for kind: String in KINDS:
						var few: int = mini(one.counts.get(kind, 0), other.counts.get(kind, 0))
						var many: int = maxi(one.counts.get(kind, 0), other.counts.get(kind, 0))
						apart = apart or (many >= few * 1.5 and many - few >= 2)
					if not apart:
						return "%s under %s: %s looks like %s" % [outside, worn, one, other]
	view.combat.effects.pieces.shows_grains = StruckPieces.SHOWS_GRAINS
	return ""


## Armour nobody told the material of throws what its picture is of, whatever it is.
func _shows_the_picture() -> String:
	for look: String in ["vest", "scale_armor"]:
		var blow := Blow.unseen(0.0, 0.2, 0.5)
		var unknown: Array = view.combat._bursts(0, blow, 0.3, false, {"block": {"outside": "", "worn": look}})
		var iron: Array = view.combat._bursts(0, blow, 0.3, false, {"block": {"outside": "iron", "worn": look}})
		if unknown.is_empty() or unknown != iron:
			return "an unknown %s gives itself away: %s, not %s" % [look, unknown, iron]
	return ""


## Through the view itself: pierced mail throws sparks and grains, a stopped blow sparks alone, a
## bare hit grains alone, and a pause holds them where they are.
func _strikes_once() -> String:
	for given: Array in [[["block"], 0, ["sparks"]], [["block", "hurt"], 50, ["grains", "sparks"]], [["hurt"], 100, ["grains"]]]:
		world.through = given[1]
		world.pose(7, "strike", 6, ["swing", "hit"] if given[1] else ["swing"])
		world.pose(0, "hurt" if given[1] else "idle", 10 if given[1] else 0, given[0])
		drive.frame(DT)
		var kinds := {}
		for piece in _pieces():
			kinds[piece.kind] = true
		var found := kinds.keys()
		found.sort()
		if found != given[2]:
			return "%s throws %s" % [given[0], found]
		drive.frame(DT * 3)
		drive.tap(KEY_SPACE)
		drive.frame(0)
		var held: Array[Transform3D] = view.combat.effects.pieces.shown.duplicate()
		drive.frame(0.5)
		if view.combat.effects.pieces.shown != held or held.is_empty():
			return "a pause lets the pieces fly on"
		drive.tap(KEY_SPACE)
		drive.frame(DT * 2)
		if view.combat.effects.pieces.shown == held:
			return "the pieces do not fly on after a pause"
		for i in 40:
			drive.frame(FRAME)
		if not _pieces().is_empty():
			return "pieces stayed"
		_settle()
	world.pose(7, "strike", 6, ["swing", "hit"])
	world.pose(0, "hurt", 10, ["hurt"])
	drive.frame(DT)
	world.floor_id += 1
	drive.frame(DT)
	return "" if _pieces().is_empty() else "pieces stay when the place changes"
