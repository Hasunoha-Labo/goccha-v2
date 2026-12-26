extends RefCounted
## The made-up pieces of tools/art/worn_samples.py for a test, worked out as real ones are: a trunk, sleeves, a
## helmet and a suit of trunk and helmet, each on lattices of 32, 64 and 128 cells to the metre, and
## "thick_sleeves_128", which are too thick for an elbow. From take() on each can be worn by its key.

const WornPiece := preload("res://actor/worn_piece.gd")
const LATTICES: Array[int] = [32, 64, 128]

static var _docs := {}


## Key -> what the file of the piece would hold, and its "boxes" before the arms move out: place, size and region.
static func take() -> Dictionary:
	if _docs.is_empty():
		var python := OS.get_environment("GOCCHA_PYTHON")
		var out := []
		var root := ProjectSettings.globalize_path("res://").path_join("..")
		var run := "import runpy, sys; sys.path.insert(0, sys.argv[1]); runpy.run_module('tools.art.worn_samples', run_name='__main__')"
		var code := OS.execute(python, ["-B", "-c", run, root], out) if python != "" else -1
		if code != 0:
			# Once more for what it says: together with its errors its answer would be no JSON.
			var said := []
			if python != "":
				OS.execute(python, ["-B", "-c", run, root], said, true)
			push_error("WornSamples: tools/art/worn_samples.py with GOCCHA_PYTHON='%s' exits with %d:\n%s" % [python, code, "".join(said).right(4000)])
			return {}
		_docs = JSON.parse_string(out[0])
		for key: String in _docs:
			WornPiece.add(key, _docs[key])
	return _docs


## Everything one body can have on at once, as rig.gd put_on() takes it: of each lattice each of the pieces alone
## and all that go together, whole, broken, and each broken alone.
static func sets() -> Array[Array]:
	var out: Array[Array] = []
	for cells in LATTICES:
		for names: Array in [["trunk"], ["sleeves"], ["helmet"], ["suit"], ["trunk", "sleeves"], ["trunk", "helmet"], ["sleeves", "helmet"], ["trunk", "sleeves", "helmet"], ["suit", "sleeves"]]:
			for broken in 1 << names.size():
				out.append(range(names.size()).map(func(i: int) -> Array: return ["%s_%d" % [names[i], cells], broken >> i & 1 == 1]))
	return out
