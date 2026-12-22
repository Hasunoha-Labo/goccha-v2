extends RefCounted
## v1's combat cues (97d5acbc src/view/sound_engine.gd attack_swing_sounds and
## _attack_impact_cues), with each cue's level and pitch jitter from v1's
## assets/manifest/audio_manifest.json. Only the CC0 variants are staged; see
## assets/v1/audio/LICENSES.md. No item identity, target or damage enters a pick.
const DIR := "res://assets/v1/audio/combat/"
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
## v1 swung with the weapon's style; the bare-handed jab is light.
const SWINGS := {"sword": "slash", "spear": "thrust"}
## v1 struck with a blade's hit, a point's pierce, otherwise a plain hit.
## v1's own blade hit (hit_slash) is an Original recipe without staged rights.
const HITS := {"spear": "hit_pierce"}


static func paths(cue: String) -> Array[String]:
	var out: Array[String] = []
	for n: int in CUES[cue][2]:
		out.append("%s%s_%02d.wav" % [DIR, cue, n])
	return out


static func swing(weapon: String, beetle: bool) -> String:
	return "swing_heavy" if beetle else SWINGS.get(weapon, "swing_light")


static func hit(weapon: String) -> String:
	return HITS.get(weapon, "hit")
