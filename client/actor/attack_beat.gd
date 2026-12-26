extends RefCounted
## The one rule for the beat of every attack of the protagonist, and the moves it beats. Drawing back
## takes all the time the world gives. The body sinks, then hips, chest, arm and the end of the weapon
## set off one after the other; the front foot stands before the blow lands; the strike is quick and what
## follows is the slower the harder the weapon is to swing. tools/art/wildlife/blow.py beats the blows of
## the large animals by the same rule and gave it its words: raised, struck, leads, creeps.
##
## A blow is five stances: the one it is found in, raised, struck, through and home. To add a move, add a
## row to ONE_HANDED or BOTH_HANDED. Lengths are in metres and turns in degrees
## in the body's own frame, +Z ahead and +X to the side of the hand that holds the weapon. The stances
## were searched for: near to what is meant, they keep arms and weapon out of the body.

const Heft := preload("res://actor/weapon_heft.gd")
const Parts := preload("res://actor/weapon_parts.gd")

## How keen all blows are: 0 is mild, 1 is hard. It deepens the drawing back and shortens the strike.
const KEEN := 0.5
## How late a part is, from the hips (0) to the end of the weapon (1).
const HIPS := 0.0
const CHEST := 0.35
const ARM := 0.65
const END := 1.0
## The same for arms that both hold it: that leaves no wrist to have the end lag behind.
const HELD := {ARM: 0.5, END: 0.6}
## The last part sets off after so much of the time it has.
const LEADS := 0.3
## Most of the way back is gone after this part of the time for it. The rest it creeps on, by so much
## more, and never rests.
const QUICK := 0.6
const CREEPS := 0.12
## The body has sunk by this part of the drawing back.
const SINKS := 0.3
## One that keeps low is up by this part of it.
const RISES := 0.55
## The strike takes so much of the time before the blow lands, for the lightest and the heaviest.
const STRIKES := Vector2(0.36, 0.26)
## The front foot is set down after this part of the strike.
const STANDS := 0.55
## So much of what follows the weapon hangs where the blow left it, for the lightest and the heaviest.
const HANGS := Vector2(0.08, 0.4)
## It ends so much of the way home, on the side the blow went to: from there the next one is raised.
const HOME := 0.85

## A blow goes round in one plane. A row tells where the weapon points as it lands, round from ahead
## towards +X and up from level; which way it goes there, round from +X over up; and how far it turns in
## that plane before it lands and after. So its edge can go ahead all the way without turning in the hands.
##
## The columns of a stance: how the chest is turned (round, forward and sideways), where the hand is from
## between the shoulders, where the hips are from between the feet, and how far up the elbows are, left and
## right, from by the body (0) to out at the height of the shoulders (1).
enum { CHEST_TURN, GRIP, HIPS_AT, ELBOWS }
## What one hand swings.
const ONE_HANDED := {
	"right": {
		"lands": Vector2(-2.0, 0.0), "goes": -166.0, "arc": Vector2(112.0, 105.0),
		"raised": [Vector3(32.0, -18.0, -19.0), Vector3(0.4, -0.05, -0.089), Vector3(0.015, 0.0, -0.014), Vector2(1.56, 0.04)],
		"struck": [Vector3(-49.0, 5.0, -17.0), Vector3(0.207, 0.002, 0.34), Vector3(0.02, 0.0, 0.045), Vector2(-0.05, 0.87)],
		"through": [Vector3(-48.0, -2.0, -10.0), Vector3(-0.027, -0.048, 0.362), Vector3(-0.021, 0.0, 0.025), Vector2(-0.17, 1.51)],
		"front": 0,
	},
	"left": {
		"lands": Vector2(-8.0, 0.0), "goes": -8.0, "arc": Vector2(101.0, 93.0),
		"raised": [Vector3(-58.0, -17.0, 3.0), Vector3(-0.046, 0.056, 0.269), Vector3(-0.009, 0.0, -0.045), Vector2(0.35, -0.27)],
		"struck": [Vector3(-37.0, 1.0, -14.0), Vector3(0.148, -0.036, 0.311), Vector3(-0.013, 0.0, 0.076), Vector2(0.51, 1.37)],
		"through": [Vector3(21.0, 8.0, -7.0), Vector3(0.358, -0.069, -0.124), Vector3(-0.022, 0.0, 0.048), Vector2(0.77, 1.42)],
		"front": 1,
	},
	"thrust": {
		"lands": Vector2(-14.0, 13.0), "goes": -76.0, "arc": Vector2(0.0, 0.0),
		"raised": [Vector3(54.0, -18.0, -11.0), Vector3(0.34, -0.113, -0.103), Vector3(-0.008, 0.0, -0.044), Vector2(0.18, 1.28)],
		"struck": [Vector3(-34.0, 14.0, -26.0), Vector3(0.234, 0.025, 0.357), Vector3(-0.02, 0.0, 0.019), Vector2(-0.53, 0.06)],
		"through": [Vector3(-50.0, -2.0, -5.0), Vector3(0.145, 0.008, 0.347), Vector3(0.004, 0.0, 0.014), Vector2(-0.54, -0.22)],
		"front": 0, "straight": true,
	},
}
## What both hold.
const BOTH_HANDED := {
	"right": {
		"lands": Vector2(30.0, 14.0), "goes": -148.0, "arc": Vector2(99.0, 45.0),
		"raised": [Vector3(63.0, 5.0, -16.0), Vector3(0.29, 0.091, -0.017), Vector3(-0.009, 0.0, 0.04), Vector2(1.51, -0.38)],
		"struck": [Vector3(-46.0, 13.0, -22.0), Vector3(0.017, -0.04, 0.356), Vector3(-0.018, 0.0, 0.052), Vector2(1.12, -0.15)],
		"through": [Vector3(-72.0, 22.0, 11.0), Vector3(-0.242, -0.17, 0.338), Vector3(-0.017, 0.0, 0.036), Vector2(1.58, -0.02)],
		"front": 0,
	},
	"left": {
		"lands": Vector2(30.0, 10.0), "goes": -27.0, "arc": Vector2(52.0, 62.0),
		"raised": [Vector3(-72.0, -8.0, -26.0), Vector3(-0.379, -0.077, 0.799), Vector3(0.01, 0.0, 0.03), Vector2(0.78, 0.22)],
		"struck": [Vector3(-58.0, 17.0, 4.0), Vector3(-0.115, -0.102, 0.799), Vector3(-0.011, 0.0, 0.07), Vector2(0.35, -0.23)],
		"through": [Vector3(13.0, -8.0, 25.0), Vector3(0.399, -0.154, 0.386), Vector3(-0.012, 0.0, -0.017), Vector2(1.6, -0.05)],
		"front": 1,
	},
	"down": {
		"lands": Vector2(24.0, 10.0), "goes": -125.0, "arc": Vector2(80.0, 22.0),
		"raised": [Vector3(40.0, 15.0, -26.0), Vector3(0.242, 0.132, 0.073), Vector3(0.03, 0.0, 0.018), Vector2(0.78, -0.5)],
		"struck": [Vector3(-45.0, 0.0, -21.0), Vector3(-0.05, -0.033, 0.353), Vector3(0.029, 0.0, 0.049), Vector2(1.54, 0.09)],
		"through": [Vector3(-64.0, 20.0, 7.0), Vector3(-0.219, -0.105, 0.316), Vector3(-0.011, 0.0, 0.041), Vector2(1.28, -0.31)],
		"front": 0,
	},
	"up": {
		"lands": Vector2(19.0, 14.0), "goes": 42.0, "arc": Vector2(30.0, 64.0),
		"raised": [Vector3(-72.0, 23.0, -3.0), Vector3(-0.213, -0.155, 0.283), Vector3(-0.006, 0.0, -0.02), Vector2(1.29, 0.19)],
		"struck": [Vector3(-48.0, 9.0, -22.0), Vector3(-0.03, -0.057, 0.385), Vector3(0.028, 0.0, 0.024), Vector2(1.21, -0.6)],
		"through": [Vector3(25.0, 24.0, -26.0), Vector3(0.348, 0.104, 0.175), Vector3(0.01, 0.0, -0.017), Vector2(0.95, 0.36)],
		"front": 1,
	},
}
## Each move begins on the side where the one before it in its table ends, and the first where the last
## does. This one is for what looks ahead.
const THRUST := "thrust"
## A body that has to turn this far to its target swings the way it turns [rad].
const TURNS := 0.6


## How a body stands and holds what is in its hand.
class Stance:
	## Of the hips: where they are, and how they are turned from rest.
	var hips := Vector3.ZERO
	var hips_turn := Quaternion.IDENTITY
	var chest := Quaternion.IDENTITY
	var head := Quaternion.IDENTITY
	## Where the hand is from between the shoulders, and which way the weapon points.
	var grip := Vector3.ZERO
	var points := Vector3.UP
	## Where the hand is however the shoulders go, in a thrust.
	var held := Vector3.INF
	## Where the weapon's own side is turned to while its edge goes ahead; zero while the hands have it.
	var side := Vector3.ZERO
	## How far each wrist is bent, round the weapon [left, right; rad].
	var bends := Vector2.ZERO
	## How far the weapon is turned over in the right hand, and in the left one through the blow [rad].
	var turned := Vector2.ZERO
	## How far the joints have come from how it was found to how a blow has them [0 to 1].
	var sets := 0.0
	## Which way each elbow is out [left, right].
	var elbows: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
	## The left hand where it holds nothing, from between the shoulders, and how it is turned.
	var loose := Vector3.ZERO
	var loose_turn := Quaternion.IDENTITY
	## How far the cloak flies out behind [rad].
	var cloak := 0.0
	## How far down the haft the left hand is.
	var apart := 0.0
	## [left, right]
	var feet: Array[Transform3D] = [Transform3D.IDENTITY, Transform3D.IDENTITY]

	## The stance `on` of the way from this one to `other`.
	func toward(other: Stance, on: float) -> Stance:
		var out := Stance.new()
		for part: String in ["hips", "grip", "bends", "turned", "sets", "loose", "cloak", "apart"]:
			out.set(part, lerp(get(part), other.get(part), on))
		for part: String in ["hips_turn", "chest", "head", "loose_turn"]:
			out.set(part, (get(part) as Quaternion).slerp(other.get(part), on))
		out.points = points.slerp(other.points, on)
		for side in 2:
			out.elbows[side] = elbows[side].slerp(other.elbows[side], on)
			out.feet[side] = feet[side].interpolate_with(other.feet[side], on)
		return out


## The moves of what strikes with `parts`, in the order they follow one another: those it has a part for
## that looks the way they go.
static func moves(parts: Array[Parts.Part], both: bool) -> Array:
	var table := BOTH_HANDED if both else ONE_HANDED
	var out := table.keys().filter(func(move: String) -> bool:
		return not Parts.leading(parts, is_straight(move, both)).is_empty())
	return table.keys() if out.is_empty() else out


## The move that begins a fight, by what the weapon is made to strike with, by where its weight lies, and
## by how far the target is `round` to the side of the hand that holds it [rad].
static func first(parts: Array[Parts.Part], heft: Heft, both: bool, round_to := 0.0) -> String:
	if THRUST in moves(parts, both) and parts[0].is_ahead():
		return THRUST
	if absf(round_to) > TURNS:
		return "left" if round_to > 0.0 else "right"
	return "down" if both and heft.is_top_heavy() else "right"


static func next(move: String, among: Array) -> String:
	return among[(among.find(move) + 1) % among.size()]


static func is_straight(move: String, both: bool) -> bool:
	return (BOTH_HANDED if both else ONE_HANDED)[move].get("straight", false)


## How far a weapon is drawn back, for the lightest and the heaviest.
static func deep(heft: float) -> float:
	return lerpf(0.9, 1.1, heft) * lerpf(0.8, 1.2, KEEN)


## Where the weapon points in the move of `row`, on its way from raised (0) past struck (1) to through (2).
static func points(row: Dictionary, on: float, heft: float) -> Vector3:
	var round_by := deg_to_rad((row.lands as Vector2).x)
	var up := deg_to_rad((row.lands as Vector2).y)
	var lands := Vector3(sin(round_by) * cos(up), sin(up), cos(round_by) * cos(up))
	var level := Vector3.UP.cross(lands).normalized()
	var goes := level * cos(deg_to_rad(row.goes)) + lands.cross(level) * sin(deg_to_rad(row.goes))
	var arc: Vector2 = row.arc
	return lands.rotated(lands.cross(goes), deg_to_rad((on - 1.0) * (arc.x * deep(heft) if on < 1.0 else arc.y)))


## How much of the time before the blow lands is the strike.
static func strike_of(heft: float) -> float:
	return lerpf(STRIKES.x, STRIKES.y, heft) * lerpf(1.25, 0.75, KEEN)


## How far a part that is so `late` has been drawn back after this part of the time before the blow.
static func drawn(progress: float, late: float, heft: float) -> float:
	var ends := 1.0 - strike_of(heft)
	var set_off := late * LEADS * 0.5 * ends
	var at := clampf((progress - set_off) / (ends - set_off), 0.0, 1.0)
	return _drawn(at) / _drawn(1.0)


static func _drawn(at: float) -> float:
	return smoothstep(0.0, QUICK, at) + CREEPS * at


## How far it has come from raised to struck.
static func struck(progress: float, late: float, heft: float) -> float:
	var begins := 1.0 - strike_of(heft)
	var at := clampf((progress - begins) / (1.0 - begins), 0.0, 1.0)
	at = maxf(at - late * LEADS, 0.0) / (1.0 - late * LEADS)
	return pow(at, lerpf(1.4, 2.0, KEEN))


## How far it has gone on from struck, and after the strike how far it has come home.
static func through(progress: float) -> float:
	return 1.0 - (1.0 - progress) * (1.0 - progress)


static func home(progress: float, late: float, heft: float) -> float:
	var hangs := lerpf(HANGS.x, HANGS.y, heft)
	var from := hangs * lerpf(0.6, 1.0, late)
	return smoothstep(0.0, 1.0, clampf((progress - from) / (lerpf(0.9, 1.0, late) - from), 0.0, 1.0))


## How far a foot has come in a step from `lifts` to `lands`, and how high it is [0 to 1]: it goes along
## only while it is up.
static func step(progress: float, lifts: float, lands: float) -> Vector2:
	var at := clampf((progress - lifts) / (lands - lifts), 0.0, 1.0)
	return Vector2(smoothstep(0.1, 0.9, at), sin(PI * at))
