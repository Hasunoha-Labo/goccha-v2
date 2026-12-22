extends RefCounted
## Which body shows each creature kind the world reports, and how its clips map to the observed
## combat phases. A body under assets/v1 is v1's own; one under assets/v2 is v1's with some clips
## drawn anew (tools/art/creatures), and what its row then has of its own is told beside it. The
## rest of a row repeats v1 src/view/voxel_anim_specs.gd @ ba6af630 (idle, move, attack, death,
## stride_cycles, move_stride_m, max_cadence_hz, idle_speed, layer_preserve as `planted`); clip
## timings and events come from each body's motion meta. A kind missing here is refused by the
## combat view, never guessed.
##
## `fall`: "clip" plays the death clip at its authored speed; "overturn" keeps only its eyes and
## throws the body onto its back the way it was struck (creature_overturn.gd); "drop" (v1's
## ragdoll bodies, which have no death clip) lowers the body from its hover onto the ground;
## "limp" lets go of the body, which then falls by the blow alone (fall_body.gd).
## `horn`: how far ahead of the body's middle its weapon, horn or fangs, is at the contact frame [m].
## `depth`: how far the hero's near side stands from its middle at the height that weapon strikes [m].
## The drawn body steps ahead of where the world has it by what these leave open of the reach that
## the world tells of its blow. One that is in no world yet has 0 for both and steps nowhere.
## `swing`: the cue its blow is heard by, heavy or light with the body behind it. v1 gave a
## monster's blow no such cue.
## `size`: only where a body is not drawn at v1's own size: how large, about its middle, so that a
## flyer keeps the height it flies at.
## `lies`: only for "limp": how high the body's middle is when it lies on its back [m].
## `weight`: how much of its weight going to and fro each part takes as the body sets off and stops
## (creature_weight.gd). `shift`: how far it goes ahead and back, `sink`: how far down [m];
## `lean`: how far each bone tips forward with it [rad], what lags having a minus; `squash`: how
## much flatter a soft body gets as it sinks; `carrier`: the bone that carries the body over its
## feet, where there is one; `legs`: upper, lower and end bone of each leg not in `planted`;
## `rears`: only where its legs let a blow tip it further than others (creature_weight.gd GIVES) [m].
## `struck`: how much of the blows it takes each part gives way to (struck_sway.gd), over the feet
## that `weight` tells of.
## `lids`: only where a kind's clips narrow a living body's eyes further than the limit every other
## kind is held to (creature_figure_test.gd): how far, 1 being shut.

const ROWS := {
	"iron_beetle": {
		"glb": "res://assets/v1/actors/actor_mon_iron_beetle_anim.glb",
		"meta": "res://assets/v1/actors/actor_mon_iron_beetle_motion_meta.json",
		"idle": "Idle_Scan",
		"move": "Walk_Tripod",
		"attack": "Attack_HornToss",
		"fall": "overturn",
		"death": "Death_Flip",
		"idle_speed": 1.0,
		"stride_cycles": 2,
		"move_stride_m": 0.448,
		"max_cadence_hz": 4.0,
		"planted": ["leg_l0_femur", "leg_l1_femur", "leg_l2_femur", "leg_r0_femur", "leg_r1_femur", "leg_r2_femur"],
		"weight": {"carrier": "body", "shift": 0.108, "sink": 0.09, "rears": 0.25, "lean": {"body": 0.306, "head": -0.216}},
		"struck": {
			"shift": 0.15, "sink": 0.07, "omega": 14.0, "zeta": 0.6,
			"lean": {"body": 0.4}, "twist": {"body": 0.35}, "whip": {"head": 0.5}, "trail": {},
		},
		"horn": 0.566,
		"depth": 0.154,
		"swing": "swing_heavy",
	},
	"cave_bat": {
		"glb": "res://assets/v1/actors/actor_mon_cave_bat_anim.glb",
		"meta": "res://assets/v1/actors/actor_mon_cave_bat_motion_meta.json",
		"idle": "Idle_Hover",
		"move": "Fly_Forward",
		"attack": "Attack_FangDive",
		"fall": "limp",
		"death": "",
		"idle_speed": 1.8,
		"size": 0.5,
		"lies": 0.067,
		"stride_cycles": 6,
		"move_stride_m": 0.3,
		"max_cadence_hz": 0.0,
		"planted": [],
		"weight": {"shift": 0.09, "sink": 0.09, "lean": {"body": 0.9, "head": -0.54}},
		"struck": {
			"shift": 0.3, "sink": 0.2, "omega": 9.0, "zeta": 0.6,
			"lean": {"body": 0.75}, "twist": {"body": 0.5}, "whip": {"head": 0.5},
			"trail": {"wing_l_in": 0.7, "wing_r_in": 0.7, "wing_l_out": 0.5, "wing_r_out": 0.5},
		},
		"horn": 0.309,
		"depth": 0.203,
		"swing": "swing_light",
	},
	"shadow_hound": {
		"glb": "res://assets/v2/actors/shadow_hound_anim.glb",
		"meta": "res://assets/v2/actors/shadow_hound_motion_meta.json",
		"idle": "Idle_Prowl",
		"move": "Run_Trot",
		"attack": "Attack_BiteLunge",
		"fall": "drop",
		"death": "",
		"idle_speed": 1.0,
		"stride_cycles": 2,
		"move_stride_m": 0.5434,
		"max_cadence_hz": 0.0,
		"planted": [],
		"weight": {
			"carrier": "pelvis",
			"legs": [["leg_bl_upper", "leg_bl_lower", "leg_bl_paw"], ["leg_br_upper", "leg_br_lower", "leg_br_paw"],
				["leg_fl_upper", "leg_fl_lower", "leg_fl_paw"], ["leg_fr_upper", "leg_fr_lower", "leg_fr_paw"]],
			"shift": 0.126,
			"sink": 0.108,
			"lean": {"pelvis": 0.18, "neck": 0.18, "head": -0.36, "tail_0": -0.63, "tail_1": -0.45},
		},
		"struck": {
			"shift": 0.08, "sink": 0.07, "omega": 14.0, "zeta": 0.6,
			"lean": {"spine": 0.1, "chest": 0.12, "neck": 0.3}, "twist": {"spine": 0.15, "chest": 0.15, "neck": 0.25},
			"whip": {"head": 0.6}, "trail": {"tail_0": 0.5, "tail_1": 0.5},
		},
		"horn": 0.0,
		"depth": 0.0,
		"swing": "swing_light",
		"lids": 0.7,
	},
	"slime": {
		"glb": "res://assets/v1/actors/mon_slime_v2_anim.glb",
		"meta": "res://assets/v1/actors/mon_slime_v2_motion_meta.json",
		"idle": "Idle_Jiggle",
		"move": "Hop_Forward",
		"attack": "Attack_Tackle",
		"fall": "clip",
		"death": "Death_Deflate",
		"idle_speed": 1.0,
		"stride_cycles": 2,
		"move_stride_m": 0.95,
		"max_cadence_hz": 0.0,
		"planted": [],
		"weight": {"shift": 0.072, "sink": 0.0, "squash": 0.432, "lean": {"body_top": 0.126, "crown_tip": -0.36}},
		"struck": {
			"shift": 0.07, "sink": 0.0, "squash": 0.2, "omega": 12.0, "zeta": 0.4,
			"lean": {"body_top": 0.16}, "twist": {"body_top": 0.3}, "whip": {"crown_tip": 0.6}, "trail": {},
		},
		"horn": 0.0,
		"depth": 0.0,
		"swing": "swing_light",
		"lids": 0.47,
	},
	"lantern_wisp": {
		"glb": "res://assets/v1/actors/mon_lantern_wisp_anim.glb",
		"meta": "res://assets/v1/actors/mon_lantern_wisp_motion_meta.json",
		"idle": "Idle_Sway",
		"move": "Drift",
		"attack": "Attack_FlashBurst",
		"fall": "clip",
		"death": "Death_Dissipate",
		"idle_speed": 1.0,
		"stride_cycles": 2,
		"move_stride_m": 0.6,
		"max_cadence_hz": 0.0,
		"planted": [],
		"weight": {"shift": 0.072, "sink": 0.054, "lean": {"lantern": 0.324, "tail_1": -0.63, "tail_2": -0.63}},
		"struck": {
			"shift": 0.18, "sink": 0.1, "omega": 9.0, "zeta": 0.5,
			"lean": {"lantern": 0.3}, "twist": {"lantern": 0.15}, "whip": {},
			"trail": {"tail_1": 0.5, "tail_2": 0.5, "orbit_a": 0.4, "orbit_b": 0.4},
		},
		"horn": 0.0,
		"depth": 0.0,
		"swing": "swing_light",
	},
	"lizard_lancer": {
		"glb": "res://assets/v2/actors/lizard_lancer_anim.glb",
		"meta": "res://assets/v2/actors/lizard_lancer_motion_meta.json",
		"idle": "Idle_Ready",
		"move": "Walk_Forward",
		"attack": "Attack_Thrust",
		"fall": "clip",
		"death": "Death_Collapse",
		"idle_speed": 1.0,
		"stride_cycles": 3,
		# Of the run drawn for v2; v1's walk had 1.03.
		"move_stride_m": 0.7,
		"max_cadence_hz": 0.0,
		"planted": [],
		"weight": {
			"carrier": "pelvis",
			"legs": [["leg_l", "shin_l", "foot_l"], ["leg_r", "shin_r", "foot_r"]],
			"shift": 0.108,
			"sink": 0.09,
			"lean": {"pelvis": 0.162, "chest": 0.36, "head": -0.324, "tail_0": -0.45, "tail_1": -0.36, "arm_r_up": -0.522},
		},
		"struck": {
			"shift": 0.07, "sink": 0.0, "omega": 13.0, "zeta": 0.62,
			"lean": {"pelvis": 0.06, "chest": 0.34}, "twist": {"pelvis": 0.1, "chest": 0.2}, "whip": {"head": 0.5},
			"trail": {"arm_r_up": 0.9, "tail_0": 0.1, "tail_1": 0.1},
		},
		"horn": 0.0,
		"depth": 0.0,
		"swing": "swing_light",
	},
}


static func has(kind: String) -> bool:
	return ROWS.has(kind)


static func row(kind: String) -> Dictionary:
	return ROWS[kind]
