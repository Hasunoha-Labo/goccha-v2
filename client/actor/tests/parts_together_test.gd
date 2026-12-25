extends "res://actor/tests/parts_test.gd"
## Hair, back piece and tail worn TOGETHER, as they walk, run, turn about, stop and are pushed (#229):
## parts_test.gd moves each on the bare body and cannot see a tail that sinks into the hair as the
## head is thrown back. None may lose more of its seen faces in the others than plain cloth loses in
## the body.
##
## Every tail with HAIRS_EACH hairs, and under BACKS_EACH back pieces with a hair, each back piece at
## least once. GOCCHA_PARTS=<id>,.. measures these with every partner of the list instead, a hair of it
## under every back piece, and GOCCHA_SHARD=<a>/<n> the a-th of n shares.

const HAIRS_EACH := 2
const BACKS_EACH := 2


func _run() -> void:
	bodies.contract = PartsContract.bound(bodies.contract)
	body_id = CharacterParts.catalog().body
	bare = _samples([body_id], "")
	_yardstick()
	var worn := _figures()
	var most := {"tail": 0.0, "hair": 0.0, "back": 0.0, "tail on": 0.0, "hair on": 0.0, "back on": 0.0}
	for ids: Array in worn:
		var worst := _worst(_together(ids))
		var told := PackedStringArray()
		for kind: String in worst:
			var share: float = worst[kind][0]
			most[kind] = maxf(most[kind], share)
			if share > 0.03:
				told.append("%s %.1f%% (%s)" % [kind, share * 100.0, worst[kind][1]])
			if share > through_max[kind.ends_with(" on")]:
				failures.append("%s: %.1f%% of the %s sinks in at %s" % [ids.slice(1), share * 100.0, kind.get_slice(" ", 0), worst[kind][1]])
		print("%s: %s" % ["+".join(PackedStringArray(ids.slice(1))), ", ".join(told)])
	print("together: %d figures; at most %.1f%% of a tail, %.1f%% of a hair, %.1f%% of a back piece sinks in, running on %.1f%%, %.1f%%, %.1f%%" % [worn.size(), most.tail * 100.0, most.hair * 100.0, most.back * 100.0, most["tail on"] * 100.0, most["hair on"] * 100.0, most["back on"] * 100.0])
	if worn.is_empty():
		failures.append("no figure was measured")
	if not failures.is_empty():
		push_error("%d figures sink into each other:\n%s" % [failures.size(), "\n".join(failures)])
		quit(1)
		return
	print("GOCCHA_TEST_OK")
	quit()


## The figures to measure: a tail with a hair, and with a back piece over it.
func _figures() -> Array:
	var of := {"tail": [], "back": [], "hair": []}
	for id: String in CharacterParts.rows():
		var slot: String = CharacterParts.rows()[id].slot
		if of.has(slot) and not CharacterParts.rows()[id].has("held"):
			of[slot].append(id)
	var only := OS.get_environment("GOCCHA_PARTS").split(",", false)
	var out := []
	for t: int in of.tail.size():
		for h: int in of.hair.size():
			# With each tail a few hairs, the next tail beginning where this one ended.
			var ids: Array = [body_id, of.tail[t], of.hair[h]]
			if _wanted(ids, only, posmod(h - t * HAIRS_EACH, of.hair.size()) < HAIRS_EACH):
				out.append(ids)
		for b: int in of.back.size():
			# Under each pair one hair, in turn, or every one that is asked for.
			var asked: Array = of.hair.filter(func(id: String) -> bool: return id in only)
			for h: int in (asked if not asked.is_empty() else of.hair).size():
				var hair: String = asked[h] if not asked.is_empty() else of.hair[(h + t * of.back.size() + b) % of.hair.size()]
				var ids: Array = [body_id, of.tail[t], of.back[b], hair]
				if CharacterParts.refused(ids) != "":
					continue
				if _wanted(ids, only, posmod(b - t * BACKS_EACH, of.back.size()) < BACKS_EACH):
					out.append(ids)
				if asked.is_empty():
					break
	var shard := OS.get_environment("GOCCHA_SHARD")
	if shard != "":
		var place := shard.get_slice("/", 0).to_int()
		var of_all := shard.get_slice("/", 1).to_int()
		out = range(place - 1, out.size(), of_all).map(func(i: int) -> Array: return out[i])
	return out


static func _wanted(ids: Array, only: PackedStringArray, usual: bool) -> bool:
	if CharacterParts.refused(ids) != "":
		return false
	return usual if only.is_empty() else ids.any(func(id: String) -> bool: return id in only)


## The seen faces of `ids`' tail inside any other body region and those of the hair and the back
## piece inside the tail, each as a share of the part's seen faces, in every sample:
## [{label, tail, hair, back}].
func _together(ids: Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var figure := _figure(CharacterParts.look(ids))
	var plan := _pair_plan(figure, ids)
	_play(figure, func(label: String) -> void:
		var row := _meet(figure, plan)
		row.label = label
		out.append(row))
	figure.free()
	return out


## The samples of parts_test.gd, and an about-face from standing and from a run.
func _play(figure: Node3D, seen: Callable) -> void:
	var at := Vector3.ZERO
	for pace: Array in PACES:
		for i: int in pace[2]:
			at += Vector3(0, 0, 1) * float(pace[1]) * DT
			figure.place(at, 0.0)
			_move(figure)
			if i % int(pace[3]) == int(pace[3]) - 1:
				seen.call("%s %d" % [pace[0], i])
	for way: float in [-1.0, 1.0]:
		for i in 24:
			at += Vector3(0, 0, way) * RUN_ON * DT
			figure.place(at, PI if way < 0.0 else 0.0)
			_move(figure)
			if i % 3 == 2:
				seen.call("turn %d" % i)
	for i in 30:
		_move(figure)
		if i % 6 == 5:
			seen.call("stop %d" % i)
	_sway(figure, seen)
	_sway(figure, seen, true)


func _pair_plan(figure: Node3D, ids: Array) -> Dictionary:
	var rows := CharacterParts.rows()
	var composed := CharacterParts.compose(ids)
	var drawn := WornBody.cells(figure.body().drawn)
	var slots: Array[String] = []
	var faces := {"tail": 0, "hair": 0, "back": 0}
	var plan := {"lattice": [] as Array[Vector3i], "regions": PackedInt32Array(), "open": PackedByteArray(), "points": {},
		"binds": WornBody.binds(figure.body_mesh().skin, figure.skeleton())}
	for cell: Vector3i in drawn:
		var slot: String = CharacterParts.part(composed[cell][2]).slot
		var mask := 0
		for way in SIDES.size():
			if not drawn.has(cell + SIDES[way]):
				mask |= 1 << way
				if faces.has(slot):
					faces[slot] += 1
		plan.lattice.append(cell)
		plan.regions.append(drawn[cell][1])
		plan.open.append(mask)
		slots.append(slot)
	plan.slots = slots
	plan.faces = faces
	return plan


func _meet(figure: Node3D, plan: Dictionary) -> Dictionary:
	var cells := bodies.cells(figure)
	var posed := PosedBody._skinning(figure.body_mesh().skin, figure.skeleton())
	var grid := {}
	for i in cells.size():
		if plan.slots[i] != "tail":
			(grid.get_or_add(Vector3i(((cells[i][2] as Vector3) / PosedBody.VOXEL).floor()), []) as Array).append(i)
	var sunk := {"tail": {}, "hair": {}, "back": {}}
	var reach := (0.5 + SWALLOW) * PosedBody.VOXEL
	for i in cells.size():
		if plan.slots[i] != "tail":
			continue
		var at: Vector3 = cells[i][2]
		var key := Vector3i((at / PosedBody.VOXEL).floor())
		for x in range(-1, 2):
			for y in range(-1, 2):
				for z in range(-1, 2):
					for other: int in grid.get(key + Vector3i(x, y, z), []):
						if (cells[other][2] as Vector3).distance_to(at) >= reach:
							continue
						_swallowed(plan, posed, i, cells[other][2], sunk.tail)
						if sunk.has(plan.slots[other]):
							_swallowed(plan, posed, other, at, sunk[plan.slots[other]])
	var out := {}
	for slot: String in sunk:
		out[slot] = float((sunk[slot] as Dictionary).size()) / maxi(plan.faces[slot], 1)
	return out


## The worst of each measure, as measure -> [share, label], apart for a struck body that runs on.
static func _worst(samples: Array[Dictionary]) -> Dictionary:
	var out := {}
	for sample in samples:
		for slot: String in ["tail", "hair", "back"]:
			var kind := slot + (" on" if sample.label.begins_with(RUNS_ON) else "")
			if sample[slot] > out.get(kind, [-1.0])[0]:
				out[kind] = [sample[slot], sample.label]
	return out
