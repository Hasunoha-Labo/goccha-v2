extends RefCounted
## Walks a road with a living creature on it the way a player does. The creature comes to
## meet the walker and its body cannot be walked through, so when it is seen to raise its
## blow the walker steps out of the line of the blow and goes on past it.

const Driver := preload("res://explore/tests/driver.gd")
const UNIT := GocchaExplore.UNITS_PER_TILE
const ASIDE := 1.2
const _RAISED := "a blow is raised"


## "" when the walker stands at `to` without having been struck, or what went wrong.
static func walk(drive: Driver, to: Vector2) -> String:
	var hp: int = drive.view.port.objects.combatants[0].hp
	var failed := drive.walk_to(to, func() -> String: return "" if raised(drive).is_empty() else _RAISED)
	if failed == _RAISED:
		failed = pass_by(drive, raised(drive), to)
	if failed == "" and drive.view.port.objects.combatants[0].hp < hp:
		return "struck on the road to %s" % to
	return failed


## Steps to the side of `creature`, then goes on to `to`.
static func pass_by(drive: Driver, creature: Dictionary, to: Vector2) -> String:
	var towards := (Vector2(creature.position) / UNIT - drive.here()).normalized()
	var failed := drive.walk_to(drive.here() + towards.orthogonal() * ASIDE, func() -> String: return "")
	if failed == "":
		failed = drive.walk_to(to, func() -> String: return "")
	return failed


## The creature in view that is raising its blow, or {}.
static func raised(drive: Driver) -> Dictionary:
	for row: Dictionary in drive.view.port.objects.combatants:
		if row.observed_id != 0 and row.phase == "windup":
			return row
	return {}
