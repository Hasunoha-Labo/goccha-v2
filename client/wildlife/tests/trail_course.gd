extends RefCounted
## Whoever moves a line of parts in the trial of trail.gd (#265), in the film and in the check: it goes
## and stands by a list of orders, turns as tightly as the kind may, and can turn on the spot as the
## bodies of the game's fights do.

## How long it takes to its full speed and to its tightest turn [s].
const EASE := 0.25
## A line of parts closes into a ring no tighter than it is long, and a chain bends no more than this
## between two links beside its weave [rad].
const ROOM := 0.12
const BEND := deg_to_rad(17.0)

## Orders are ["go", seconds], ["stand", seconds], ["turn", degrees] while it goes, to its left above 0,
## and ["face", degrees], at once and on the spot.
const COURSES := {
	"winding": [["stand", 0.6], ["go", 0.5], ["turn", 60.0], ["turn", -120.0], ["turn", 120.0], ["turn", -60.0], ["go", 0.5], ["stand", 0.6]],
	"back": [["stand", 0.6], ["go", 0.8], ["turn", 180.0], ["go", 1.0], ["stand", 0.6]],
	"round": [["stand", 0.6], ["go", 0.4], ["turn", -400.0], ["go", 0.6], ["stand", 0.6]],
	"halts": [["stand", 0.6], ["go", 0.6], ["turn", 50.0], ["stand", 0.7], ["turn", 40.0], ["turn", -60.0], ["stand", 0.12], ["turn", -40.0], ["stand", 0.7], ["go", 0.7]],
	"spot": [["stand", 0.6], ["go", 0.9], ["stand", 0.8], ["face", 180.0], ["stand", 0.5], ["go", 2.4], ["stand", 1.6]],
	"darts": [["stand", 0.4], ["go", 0.6], ["face", 90.0], ["go", 0.8], ["face", -135.0], ["go", 0.8], ["face", 180.0], ["go", 1.4], ["stand", 1.6]],
}

var at := Vector3.ZERO
var heading := 0.0
var pace := 0.0
var speed := 0.0
var radius := 0.0
var goes := false
var _turning := 0.0
var _orders: Array
var _next := 0
var _left := 0.0
var _slow := 1.0


## The tightest bend of a body's own [m], from its row in the list.
static func tightest(row: Dictionary) -> float:
	var length: float = row.size_m[2]
	var ring := (length + ROOM) / TAU
	return ring if not row.loose.is_empty() else maxf(ring, length / (row.trunk as Array).size() / BEND)


## `slow` stretches the seconds of the orders for a kind that is slow.
func _init(row: Dictionary, orders: Array, slow := 1.0) -> void:
	speed = row.motions.move.speed_mps
	radius = tightest(row)
	_orders = orders
	_slow = slow
	_take()


func _take() -> void:
	while _next < _orders.size():
		var order: Array = _orders[_next]
		if order[0] != "face":
			_left = absf(deg_to_rad(order[1])) if order[0] == "turn" else float(order[1]) * _slow
			goes = order[0] != "stand"
			return
		heading += deg_to_rad(order[1])
		_next += 1


func order() -> String:
	return _orders[_next][0] if _next < _orders.size() else ""


func is_done() -> bool:
	return _next >= _orders.size()


func advance(delta: float) -> void:
	if is_done():
		return
	var turn: float = signf(_orders[_next][1]) if order() == "turn" else 0.0
	pace = move_toward(pace, speed if goes else 0.0, speed * delta / EASE)
	_turning = move_toward(_turning, turn, delta / EASE)
	var by := _turning * pace / radius * delta
	at += Vector3(sin(heading + by / 2.0), 0.0, cos(heading + by / 2.0)) * pace * delta
	heading += by
	_left -= absf(by) if order() == "turn" else delta
	if _left <= 0.0:
		_next += 1
		_take()
