extends SceneTree
## What people are seen in, over many numbers: everyday parts that go together, the calling's own
## clothes on whoever has it and on nobody else, neighbours told apart, and the same every time.

const PersonLook := preload("res://actor/person_look.gd")
const CharacterParts := preload("res://actor/character_parts.gd")
const PEOPLE := 4000
## Those who stand about together: a street full.
const STREET := 24
## Of so many pairs of neighbours one may share all that tells people apart from afar.
const RARELY := 5000


func _initialize() -> void:
	var failure := _check()
	if failure != "":
		push_error(failure)
		quit(1)
		return
	print("GOCCHA_TEST_OK")
	quit()


func _check() -> String:
	var rows := CharacterParts.rows()
	var people: Dictionary = CharacterParts.catalog().people
	var random := RandomNumberGenerator.new()
	random.seed = 115
	var worn := {}
	var bare := {}
	for calling: String in [""] + people.callings.keys():
		var own: Array = people.callings.get(calling, {"parts": []}).parts
		var street: Array[Array] = []
		var pairs := 0
		var alike := 0
		for i in PEOPLE:
			# Numbers side by side as well as far apart.
			var number := i if i % 2 == 0 else random.randi()
			var look := PersonLook.of(number, calling)
			if look != PersonLook.of(number, calling):
				return "%d is seen in something else the second time" % number
			var refused := CharacterParts.refused(look.parts)
			if refused != "":
				return "%d of calling '%s': %s" % [number, calling, refused]
			var slots := {}
			for id: String in look.parts:
				if slots.has(rows[id].slot):
					return "%d has two parts in the %s slot" % [number, rows[id].slot]
				slots[rows[id].slot] = id
				if not (rows[id].has("everyday") or id in own or id == CharacterParts.catalog().body):
					return "%d of calling '%s' is seen in %s" % [number, calling, id]
				worn[id] = worn.get(id, 0) + 1
			if not slots.has_all(["body", "outfit", "eyes", "hair"]) or not own.all(func(id: String) -> bool: return id in look.parts):
				return "%d of calling '%s' wears only %s" % [number, calling, look.parts]
			for channel: String in people.colours:
				if not look.colours[channel] in people.colours[channel]:
					return "%d has %s %s" % [number, look.colours[channel], channel]
			for slot: String in people.bare_percent if calling == "" else {}:
				bare[slot] = bare.get(slot, 0) + int(not slots.has(slot))
			# The eyes are eight cells: too few to tell anyone by from across the street.
			var seen := [slots.outfit, slots.hair, look.colours.hair, look.colours.cloth, look.colours.skin]
			pairs += street.size()
			alike += street.count(seen)
			street.append(seen)
			if street.size() == STREET:
				street.pop_front()
		print("calling '%s': %d of %d pairs of neighbours are alike from afar" % [calling, alike, pairs])
		# Those of one calling share its clothes, and two of it rarely meet.
		if calling == "" and alike * RARELY > pairs:
			return "too many neighbours look the same"
	for id: String in rows:
		if rows[id].has("everyday") and not worn.has(id):
			return "%s is everyday and nobody wears it" % id
	for slot: String in people.bare_percent:
		if absf(100.0 * bare[slot] / PEOPLE - people.bare_percent[slot]) > 4.0:
			return "the %s slot is bare on %d of %d" % [slot, bare[slot], PEOPLE]
	return ""
