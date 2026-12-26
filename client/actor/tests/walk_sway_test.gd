extends "res://actor/tests/one_hold_test.gd"
## How the body above the hips goes along with the steps, with every weapon and with things known by their
## definition alone, over generated speeds and frame rates:
##   1. In both hands: the chest turns against the hips and far less, the head swings no more than with empty
##      hands, and what is held gives way to the steps, late and smoothly: the heavier, the less at the hands.
##   2. In one hand: chest and head go as with empty hands.
##   3. The same at any frame rate.
##   4. Keeping low, chest and head go as with empty hands whatever is held, the chest against the hips, and what
##      both hands hold gives way as it does upright.
## All of it both for one whom the world turns, as the player, and for one who is handed where it goes.
## walk_turns_test.gd has it start, turn and stop.

const Sway := preload("res://actor/tests/body_sway.gd")
const SETTLES := 1.2
const RATES: Array[float] = [30.0, 60.0, 144.0]
const PACES := Vector2(0.5, 3.4)
## Speeds and rates tried with each thing.
const TRIES := 3
## The chest turns by no more than this much of what the hips do, and goes against them within so much [deg].
const CHEST_SHARE := 0.45
const AGAINST := 40.0
## What the head may swing beyond that of empty hands [deg].
const HEAD_OVER := 0.3
## How far the hands go against the chest, and the end of what they hold at most [m].
const HANDS := Vector2(0.008, 0.045)
const END_MOST := 0.20
## A sway of twice a stride goes no faster than this many times its span, for each radian of the stride.
const SMOOTH := 0.9
## The end of the name of a thing twice as heavy.
const HEAVIER := "_twice"
## Of a span, apart at two frame rates.
const SAME := 0.12
var _most := {}


func _run() -> void:
	var made := _install_generated_definitions(HEAVIER)
	var keys: Array = CombatGear.weapon_keys()
	for id in made:
		if not id in keys:
			keys.append(id)
	var rng := RandomNumberGenerator.new()
	rng.seed = 42802
	_look_at(keys, made, rng)
	MadeWeapons.restore()
	for what: String in _most:
		print("most %s: %.4f (%s)" % [what, _most[what][0], _most[what][1]])
	if not _failures.is_empty():
		push_error("%d failures:\n%s" % [_failures.size(), "\n".join(_failures.slice(0, 25))])
		quit(1)
		return
	print("GOCCHA_TEST_OK")
	quit()


func _look_at(keys: Array, made: Array[String], rng: RandomNumberGenerator) -> void:
	var compared := 0
	for key: String in keys:
		for turn in TRIES:
			var speed := rng.randf_range(PACES.x, PACES.y)
			for carried: bool in [true, false]:
				for posture: String in ["up", "low"]:
					_goes_with_the_steps(key, speed, RATES[(turn + keys.find(key)) % RATES.size()], carried, posture)
		var figure := _hero(key, "")
		if figure._gear.is_in_both_hands():
			var twice := _hero(key + HEAVIER, "") if key + HEAVIER in made else null
			if twice != null:
				if twice._gear.is_in_both_hands():
					compared += 1
					_goes_less(key, rng.randf_range(PACES.x, PACES.y))
				twice.free()
			_is_the_same_at_any_rate(key, rng.randf_range(PACES.x, PACES.y))
		figure.free()
	if compared == 0:
		_fail("nothing was compared with the same thing twice as heavy")


## Twice the weight goes less and later at the hands.
func _goes_less(key: String, speed: float) -> void:
	var one := _walked(key, speed, 60.0).span(_part("hand")).length()
	var two := _walked(key + HEAVIER, speed, 60.0).span(_part("hand")).length()
	_note("hands, twice as heavy by once", two / one, "%s at %.2f m/s" % [key, speed], 0.99)


func _note(what: String, much: float, who: String, limit := INF) -> void:
	if much > float(_most.get(what, [-INF])[0]):
		_most[what] = [much, who]
	if much > limit:
		_fail("%s: %s %.4f, at most %.4f" % [who, what, much, limit])


static func _part(name: String) -> Callable:
	return func(frame: Dictionary) -> Vector3: return frame[name]


func _walked(key: String, speed: float, fps: float, carried := true, posture := "up") -> Sway:
	var figure := _hero(key, "", posture)
	var sway := Sway.new()
	sway.carried = carried
	sway.walk(figure, speed * _paces(figure), fps, SETTLES)
	figure.free()
	return sway


func _goes_with_the_steps(key: String, speed: float, fps: float, carried: bool, posture: String) -> void:
	var who := "%s at %.2f m/s, %d fps%s, %s" % [key, speed, fps, "" if carried else ", handed", posture]
	var figure := _hero(key, "")
	var both: bool = figure._gear.is_in_both_hands()
	figure.free()
	var seen := _walked(key, speed, fps, carried, posture)
	var bare := _walked("", speed, fps, carried, posture)
	var head := seen.span(_part("head")) - bare.span(_part("head"))
	_note("head beyond empty hands", maxf(head.x, maxf(head.y, head.z)), who, HEAD_OVER)
	if not both or posture == "low":
		for i in seen.frames.size():
			for part: String in ["chest", "head"]:
				_note("%s off empty hands, one hand or low" % part, (seen.frames[i][part] as Vector3).distance_to(bare.frames[i][part]), who, 0.2)
	if not both:
		return
	_note("chest of hips", seen.span(_part("chest")).y / seen.span(_part("pelvis")).y, who, CHEST_SHARE)
	_note("chest off against", absf(seen.chest_behind() - 180.0), who, AGAINST)
	var hands := seen.span(_part("hand")).length()
	var end := seen.span(_part("tip")).length()
	_note("hands", hands, who, HANDS.y)
	_note("hands, least", -hands, who, -HANDS.x)
	_note("end", end, who, END_MOST)
	_note("hands beyond end", hands - end, who, 0.0)
	for part: String in ["hand", "tip"]:
		var span := seen.span(_part(part)).length()
		for i in range(1, seen.frames.size()):
			var pace: float = (seen.frames[i][part] as Vector3).distance_to(seen.frames[i - 1][part]) / seen.dt
			_note("%s pace by span" % part, pace / (span * TAU / seen.stride), who, SMOOTH)


func _is_the_same_at_any_rate(key: String, speed: float) -> void:
	var spans: Array[Dictionary] = []
	for fps in RATES:
		var sway := _walked(key, speed, fps)
		spans.append({"chest": sway.span(_part("chest")).y, "hand": sway.span(_part("hand")).length(), "tip": sway.span(_part("tip")).length()})
	for other in spans.slice(1):
		for part: String in other:
			_note("%s by frame rate" % part, absf(other[part] / spans[0][part] - 1.0), "%s at %.2f m/s" % [key, speed], SAME)
