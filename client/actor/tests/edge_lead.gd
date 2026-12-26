extends RefCounted
## How far the part that strikes looks away from where it goes, out of nothing but where the weapon was
## drawn: an edge or a face against its way across the weapon, a point against its whole way.

const Beat := preload("res://actor/attack_beat.gd")
const Parts := preload("res://actor/weapon_parts.gd")

## Slower than this part of its greatest speed in the strike, nobody sees which way it goes.
const FAST := 0.1


## `places` are where the weapon is in the frame the body stands in, and `times` when [s], from the start
## of the strike to the end of what follows. Of parts alike, the one that leads best is the one meant.
## {worst [degrees], at (its index), landing [degrees], seen (the share that was fast enough), part}
static func measure(places: Array[Transform3D], times: PackedFloat64Array, parts: Array[Parts.Part], ahead: bool, lands: int) -> Dictionary:
	var best := {}
	for part in Parts.leading(parts, ahead):
		var out := {"worst": 0.0, "at": 0, "landing": 0.0, "seen": 0.0, "part": part}
		var ways := PackedVector3Array()
		var most := 0.0
		for i in range(1, places.size() - 1):
			var way := (places[i + 1] * part.middle() - places[i - 1] * part.middle()) / float(times[i + 1] - times[i - 1])
			ways.append(way if ahead else way.slide(places[i].basis.y.normalized()))
			most = maxf(most, ways[-1].length())
		for i in ways.size():
			if ways[i].length() < FAST * most:
				continue
			out.seen += 1.0 / ways.size()
			var off := 0.0 if part.looks == Vector3.ZERO else rad_to_deg((places[i + 1].basis * part.looks).angle_to(ways[i]))
			if off > out.worst:
				out.worst = off
				out.at = i + 1
			if i + 1 == lands:
				out.landing = off
		if best.is_empty() or out.worst < best.worst:
			best = out
	return best
