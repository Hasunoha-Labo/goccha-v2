extends RefCounted
## Judges how a body sways with a blow by how it moves: the level lean away from standing on each
## frame, from the frame the blow lands until it is over (struck_sway.gd LASTS).

## A spring swings back past where it stood by this much of its furthest at the most.
const BACK := 0.2


## What is wrong with `track` for a blow that drove the body along `away`, which must lean it
## by `least` at its most, the body standing not quite still but moving by `stirs`; "" when it reads as a blow met, yielded to and recovered from.
static func problem(track: Array, away: Vector3, least: float, stirs := 0.0) -> String:
	var leans: Array = track.map(func(lean: Vector3) -> float: return lean.length())
	var most: float = leans.max()
	var top := leans.find(most)
	if leans[0] > least * 0.1:
		return "already leans %.3f on the frame the blow lands" % leans[0]
	if most < least:
		return "leans only %.3f, not %.3f" % [most, least]
	if track[top].normalized().dot(away) < 0.95:
		return "leans %s for a blow along %s" % [track[top], away]
	if top < 2:
		return "jumps to its furthest in %d frame" % top
	var along: Array = track.map(func(lean: Vector3) -> float: return lean.dot(track[top].normalized()))
	for i in range(1, along.size()):
		if (along[i] - along[i - 1]) * (1.0 if i <= top else -1.0) < -most * 0.02 - stirs and along[i - 1] > 0.0:
			return "goes back and forth: %s" % [along]
	if along.min() < -most * BACK:
		return "swings back past where it stood: %s" % [along]
	if leans[-1] > most * 0.05 + stirs:
		return "ends the sway still leaning %.3f of %.3f" % [leans[-1], most]
	return ""
