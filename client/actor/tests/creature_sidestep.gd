extends "res://actor/tests/creature_figure_test.gd"
## Measures the horn and head against a hero who has gone aside within reach, where #120's own
## tests end a blow (combat/tests/horn.rs at 85e30ba). A test extends this and names its places:
## how far ahead of the creature and across its aim the target is [Pos], whether the rules land
## the blow, and how fast the creature came [m/s].


func _checks() -> Array[Callable]:
	return [_a_sidestep_in_reach_clears_the_horn]


func _places() -> Array[Array]:
	return []


func _strides() -> Array[Array]:
	var strides: Array[Array] = []
	for i in 6:
		strides.append([_hero_at("Run_Forward", i * 0.2), PI / 2.0])
	return strides


## In reach the rules still miss a hero off the horn's line. Seen from the side it must be as
## clear as a miss out of reach, and a hero still struck beside the aim must be seen touched.
func _a_sidestep_in_reach_clears_the_horn() -> String:
	if _places().is_empty():
		return "no place to measure"
	var standing := _hero_at("Idle_Ready", 0.0)
	var strides := _strides()
	for place in _places():
		# It has turned back to the creature, or still faces the way it went.
		var facing := PI + atan2(place[2], place[1])
		var still := _nearest(place, true, [[standing, facing], [standing, PI / 2.0]])
		var running := _nearest(place, false, strides)
		print("in reach, %s %d/%d: rules %s at %.3f m; horn and head %.3f to %.3f m from a hero who has stopped (lunge %.3f m), %.3f to %.3f m from one still running and drawn a tick late (lunge %.3f m)" % [
			place[0], place[1], place[2], "hit" if place[3] else "miss", still.range, still.near, still.far, still.lunge,
			running.near, running.far, running.lunge])
		if still.range > REACH_M or running.range > REACH_M:
			return "%s is not within reach" % place[0]
		for seen: Dictionary in [still, running]:
			if place[3] and seen.far > TOUCH:
				return "%s is a hit, yet the horn ends %.3f m from the hero" % [place[0], seen.far]
			if not place[3] and seen.near <= TOUCH:
				return "%s is a miss, yet the horn ends %.3f m from the hero" % [place[0], seen.near]
	return ""
