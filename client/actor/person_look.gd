extends RefCounted
## What somebody who is not the player is seen in, from the number and the calling the world tells
## of them: the same answer for the same person every time. The parts list says what is everyday, how
## often a slot stays bare and what a calling is known by (tools/art/parts, "People").
##
## Every choice goes to the one with the highest score of (number, its name), so a part added to
## the list later changes only those it wins, and nobody else's clothes.

const CharacterParts := preload("res://actor/character_parts.gd")
const BITS := 0xFFFFFFFF


## {parts: ids for character_parts.gd, the body first; colours: channel -> choice}.
static func of(number: int, calling: String) -> Dictionary:
	var people: Dictionary = CharacterParts.catalog().people
	var known_by: Dictionary = people.callings.get(calling, {"parts": [], "colours": {}})
	var rows := CharacterParts.rows()
	# What is settled comes first, and the rest is chosen to go with it.
	var taken := {"body": CharacterParts.catalog().body}
	for id: String in known_by.parts:
		taken[rows[id].slot] = id
	var everyday := {}
	for id: String in rows:
		if rows[id].has("everyday"):
			(everyday.get_or_add(rows[id].slot, []) as Array).append(id)
	for slot: Dictionary in CharacterParts.catalog().slots:
		if taken.has(slot.id) or not everyday.has(slot.id):
			continue
		if _score(number, "bare " + slot.id) % 100 < int(people.bare_percent.get(slot.id, 0)):
			continue
		var fits: Array = everyday[slot.id].filter(func(id: String) -> bool:
			return CharacterParts.refused(taken.values() + [id]) == "")
		if not fits.is_empty():
			taken[slot.id] = _best(number, "", fits)
	var colours := {}
	for channel: Dictionary in CharacterParts.catalog().channels:
		var name: String = channel.channel
		var choices: Array = people.colours.get(name, channel.choices.map(func(choice: Dictionary) -> String: return choice.id))
		colours[name] = known_by.colours.get(name, _best(number, name + "=", choices))
	return {"parts": taken.values(), "colours": colours}


static func _best(number: int, kind: String, names: Array) -> String:
	var best := ""
	var high := -1
	for name: String in names:
		var score := _score(number, kind + name)
		if score > high:
			best = name
			high = score
	return best


## An even spread over 32 bits (the finalizer of MurmurHash3), written out so that no engine
## version dresses people anew.
static func _score(number: int, name: String) -> int:
	var n := (number ^ (name.hash() * 0x9E3779B1)) & BITS
	n = ((n ^ (n >> 16)) * 0x85EBCA6B) & BITS
	n = ((n ^ (n >> 13)) * 0xC2B2AE35) & BITS
	return n ^ (n >> 16)
