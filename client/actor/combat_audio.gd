extends RefCounted
## Combat cues (level and pitch jitter from v1's audio_manifest.json; CC0 variants staged in
## assets/v1/audio/LICENSES.md). Swing and impact sounds follow strictly from the striking part
## (weapon_parts.gd) and how hard the weapon is to swing (weapon_heft.gd), never from a weapon or
## species table.

const Heft := preload("res://actor/weapon_heft.gd")
const Parts := preload("res://actor/weapon_parts.gd")
const DIR := "res://assets/v1/audio/combat/"
## The heft of the least that takes both hands: from there on a swing sounds heavy.
const HEAVY_HEFT := 0.5
## Cue: [volume_db, pitch_jitter, variant numbers].
const CUES := {
	"slash": [-9.0, 0.06, [1, 2, 3, 4, 5]],
	"thrust": [-9.5, 0.06, [1, 2, 3]],
	"swing_light": [-10.0, 0.07, [1, 2, 3, 4]],
	"swing_heavy": [-7.5, 0.04, [1, 2]],
	"hit": [-8.0, 0.05, [1, 2, 3]],
	"hit_pierce": [-7.5, 0.05, [1, 2]],
	"miss": [-10.0, 0.06, [1, 2, 3]],
	"hurt": [-7.0, 0.04, [1, 2, 3]],
	"block_shield": [-6.5, 0.05, [1, 2, 4]],
	"kill": [-6.0, 0.02, [1, 2]],
	"monster_growl": [-6.5, 0.05, [3, 4]],
}


static func paths(cue: String) -> Array[String]:
	var out: Array[String] = []
	for n: int in CUES[cue][2]:
		out.append("%s%s_%02d.wav" % [DIR, cue, n])
	return out


## Swing sound from striking parts and swing heft [0, 1].
static func swing_for(parts: Array[Parts.Part], heft_value: float) -> String:
	if not parts.is_empty() and parts[0].kind == "point" and parts[0].is_ahead():
		return "thrust"
	if heft_value >= HEAVY_HEFT:
		return "swing_heavy"
	if not parts.is_empty() and parts[0].kind == "edge":
		return "slash"
	return "swing_light"


## Impact sound from striking parts (v1's blade hit is not staged; pointed thrusts pierce).
static func hit_for(parts: Array[Parts.Part]) -> String:
	if not parts.is_empty() and parts[0].kind == "point" and parts[0].is_ahead():
		return "hit_pierce"
	return "hit"


static func swing(weapon: String, heavy := false, material := "") -> String:
	if heavy:
		return "swing_heavy"
	if weapon == "" or not Parts.has(weapon):
		return "swing_light"
	var heft_val: float = Heft.of_key(weapon, material).heft()
	return swing_for(Parts.raw_parts(weapon), heft_val)


static func hit(weapon: String) -> String:
	if weapon == "" or not Parts.has(weapon):
		return "hit"
	return hit_for(Parts.raw_parts(weapon))
