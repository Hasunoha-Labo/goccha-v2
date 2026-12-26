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
## `gait`: true for a body that walks by the rule for many legs (many_legs.gd) and not on the feet of its
## clip. Its `planted` are listed front to back, the left ones and then the right ones, and the clips it
## stands and goes in keep every foot on the ground but for what a stand does with one.
## `notice`: the clip it notices somebody in. The world does not tell of that yet.
## `struck`: how much of the blows it takes each part gives way to (struck_sway.gd), over the feet
## that `weight` tells of.
## `attack_left`: of a swing level round in front (creature_sweep.gd), the clip that begins at its left where
## `attack` begins at its right; `reaches`: the least and the most its record may have it reach with that, from
## its middle [m]: with more, what it holds passes clear of somebody close whom the world has it hit; `pulled`: for each, how it comes home from the beginning of the blow, after
## a stone stopped it; `dragged`: how far each is drawn as it begins out of a walk; `jolts`: how far each
## bone goes on with the swing as it is stopped, or against it [rad];
## `listens`: how much of the way its head turns to a sound each bone makes (creature_listen.gd).
## `lids`: only where a kind's clips narrow a living body's eyes further than the limit every other
## kind is held to (creature_figure_test.gd): how far, 1 being shut.
## Of a body with knees as a person's, or with something in its hand, a row may have besides:
## in `weight`, `knees`: "ahead" where a straight leg bends forward and not back, as a hock does;
## `steps`: for each of the `legs` of its `weight`, 0 where it goes first in a lunge and 1 where it goes
## last. Without it the feet go along with the body;
## `rounds`: true where those feet stay where they stand as the world turns the body, and step after it one at a
## time (creature_steps.gd). Without it they turn on the ground with the body;
## `gear`: what it carries by the socket it hangs from (creature_gear.gd), and `tip`: the end of the held
## one that strikes, in that model's own frame [m]. Without it the blow is the head's;
## `creeps`: how much of its wind-up is left to go at an even pace until it rushes, so that a long one
## does not stand still at its hold.

const ROWS := {
	"iron_beetle": {
		"glb": "res://assets/v1/actors/actor_mon_iron_beetle_anim.glb",
		"meta": "res://assets/v1/actors/actor_mon_iron_beetle_motion_meta.json",
		"idle": "Idle_Scan",
		"move": "Walk_Tripod",
		"notice": "Alert_Notice",
		"attack": "Attack_HornToss",
		"fall": "overturn",
		"death": "Death_Flip",
		"idle_speed": 1.0,
		"gait": true,
		"stride_cycles": 2,
		"move_stride_m": 0.448,
		"max_cadence_hz": 4.0,
		"planted": ["leg_l0_femur", "leg_l1_femur", "leg_l2_femur", "leg_r0_femur", "leg_r1_femur", "leg_r2_femur"],
		"weight": {"carrier": "body", "shift": 0.054, "sink": 0.045, "rears": 0.25, "lean": {"body": 0.153, "head": -0.108}},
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
		"horn": 0.556,
		"depth": 0.141,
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
			"knees": "ahead",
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
	"cave_spider": {
		"glb": "res://assets/v2/actors/cave_spider_anim.glb",
		"meta": "res://assets/v2/actors/cave_spider_motion_meta.json",
		"idle": "Idle_Stalk",
		"move": "Walk_Tetrapod",
		"notice": "Alert_Notice",
		"attack": "Attack_FangBite",
		"fall": "clip",
		"death": "Death_Curl",
		"idle_speed": 1.0,
		"gait": true,
		"stride_cycles": 10,
		"move_stride_m": 0.4,
		"max_cadence_hz": 5.0,
		"planted": ["leg_l0_femur", "leg_l1_femur", "leg_l2_femur", "leg_l3_femur",
			"leg_r0_femur", "leg_r1_femur", "leg_r2_femur", "leg_r3_femur"],
		"weight": {"carrier": "body", "shift": 0.07, "sink": 0.07, "rears": 0.2, "lean": {"body": 0.16, "abdomen": -0.22}},
		"struck": {
			"shift": 0.11, "sink": 0.07, "omega": 13.0, "zeta": 0.55,
			"lean": {"body": 0.3}, "twist": {"body": 0.3}, "whip": {},
			"trail": {"abdomen": 0.5, "palp_l": 0.5, "palp_r": 0.5},
		},
		"horn": 0.585,
		"depth": 0.141,
		"swing": "swing_light",
	},
	"dune_scorpion": {
		"glb": "res://assets/v2/actors/dune_scorpion_anim.glb",
		"meta": "res://assets/v2/actors/dune_scorpion_motion_meta.json",
		"idle": "Idle_Guard",
		"move": "Walk_Tetrapod",
		"notice": "Threat_Display",
		"attack": "Attack_StingerLash",
		"fall": "clip",
		"death": "Death_Flip",
		"idle_speed": 1.0,
		"gait": true,
		"stride_cycles": 10,
		"move_stride_m": 0.35,
		"max_cadence_hz": 4.0,
		"planted": ["leg_l0_femur", "leg_l1_femur", "leg_l2_femur", "leg_l3_femur",
			"leg_r0_femur", "leg_r1_femur", "leg_r2_femur", "leg_r3_femur"],
		"weight": {
			"carrier": "body", "shift": 0.05, "sink": 0.05, "rears": 0.2,
			"lean": {"body": 0.14, "tail_0": -0.16, "tail_1": -0.12, "tail_2": -0.1},
		},
		"struck": {
			"shift": 0.1, "sink": 0.05, "omega": 11.0, "zeta": 0.55,
			"lean": {"body": 0.24}, "twist": {"body": 0.24}, "whip": {},
			"trail": {"tail_0": 0.2, "tail_1": 0.17, "tail_2": 0.12, "arm_l": 0.4, "arm_r": 0.4},
		},
		"horn": 0.0,
		"depth": 0.0,
		"swing": "swing_light",
	},
	"reef_crab": {
		"glb": "res://assets/v2/actors/reef_crab_anim.glb",
		"meta": "res://assets/v2/actors/reef_crab_motion_meta.json",
		"idle": "Idle_Rock",
		"move": "Scuttle_Sideways",
		"notice": "Threat_Display",
		"attack": "Attack_CrusherSlam",
		"fall": "clip",
		"death": "Death_Flip",
		"idle_speed": 1.0,
		"gait": true,
		"stride_cycles": 10,
		"move_stride_m": 0.33,
		"max_cadence_hz": 4.0,
		"planted": ["leg_l0_femur", "leg_l1_femur", "leg_l2_femur", "leg_l3_femur",
			"leg_r0_femur", "leg_r1_femur", "leg_r2_femur", "leg_r3_femur"],
		"weight": {"carrier": "body", "shift": 0.04, "sink": 0.04, "rears": 0.2, "lean": {"body": 0.13, "arm_l": -0.1, "arm_r": -0.08}},
		# It is heavy, and stands too wide to tip far: it is turned rather.
		"struck": {
			"shift": 0.05, "sink": 0.02, "omega": 10.0, "zeta": 0.58,
			"lean": {"body": 0.12}, "twist": {"body": 0.24}, "whip": {}, "trail": {"arm_l": 0.6, "arm_r": 0.7},
		},
		"horn": 0.0,
		"depth": 0.0,
		"swing": "swing_heavy",
	},
	"crypt_guardian": {
		"glb": "res://assets/v2/actors/crypt_guardian_anim.glb",
		"meta": "res://assets/v2/actors/crypt_guardian_motion_meta.json",
		"idle": "Wait_Still",
		"move": "Walk_Dragging",
		"attack": "Sweep_From_Right",
		"attack_left": "Sweep_From_Left",
		"pulled": ["Pulled_Back_Right", "Pulled_Back_Left"],
		"dragged": [0.55, 0.0],
		"reaches": Vector2(1.65, 1.85),
		"jolts": {"chest": 0.2, "arm_up_r": -0.25, "head": 0.16},
		"listens": {"neck": 0.35, "head": 0.65},
		"fall": "limp",
		"death": "",
		"idle_speed": 1.0,
		"lies": 0.14,
		"stride_cycles": 2,
		"move_stride_m": 0.86,
		"max_cadence_hz": 1.4,
		"planted": [],
		"weight": {
			"carrier": "root",
			"legs": [["thigh_l", "shin_l", "foot_l"], ["thigh_r", "shin_r", "foot_r"]],
			"knees": "ahead",
			"shift": 0.05,
			"sink": 0.05,
			"lean": {"spine": 0.1, "chest": 0.12, "head": -0.1, "cape_b": -0.2, "cape_c": -0.3},
		},
		# He is heavy: a blow that throws a hound back has him sway.
		"struck": {
			"shift": 0.03, "sink": 0.01, "omega": 8.5, "zeta": 0.55,
			"lean": {"spine": 0.05, "chest": 0.07}, "twist": {"spine": 0.05, "chest": 0.08}, "whip": {"head": 0.22},
			"trail": {"cape_b": 0.3, "cape_c": 0.4, "hem_b": 0.3},
		},
		"steps": [0, 1],
		"gear": {
			"weapon": {"model": "res://assets/v2/props/tomb_great_sword.glb", "held": true},
			"breast": {"model": "res://assets/v2/props/tomb_disc.glb", "grip": Vector3(0.015625, 0.140625, -0.03125)},
		},
		"tip": Vector3(0.0, 1.0, 0.0),
		"creeps": 0.5,
		"horn": 0.0,
		"depth": 0.0,
		"swing": "swing_heavy",
	},
	"frost_golem": {
		"glb": "res://assets/v2/actors/frost_golem_anim.glb",
		"meta": "res://assets/v2/actors/frost_golem_motion_meta.json",
		"idle": "Idle_Glacier",
		"move": "Walk_Heavy",
		"run": {"clip": "Run_Lumber", "stride_m": 0.72, "stride_cycles": 2, "at": Vector2(0.55, 0.72)},
		"notice": "Alert_Notice",
		"attack": "Attack_FrostCleave",
		"fall": "clip",
		"death": "Death_Collapse",
		"idle_speed": 1.0,
		"stride_cycles": 2,
		"move_stride_m": 0.60,
		"max_cadence_hz": 2.2,
		"inertia": 1.55,
		"planted": [],
		"weight": {
			"carrier": "root",
			"legs": [["thigh_l", "shin_l", "foot_l"], ["thigh_r", "shin_r", "foot_r"]],
			"knees": "ahead",
			"shift": 0.05,
			"sink": 0.028,
			"lean": {"spine": 0.04, "chest": 0.12, "head": -0.08, "arm_up_l": -0.14, "arm_up_r": -0.12},
		},
		"struck": {
			"shift": 0.04, "sink": 0.012, "omega": 8.5, "zeta": 0.58,
			"lean": {"spine": 0.06, "chest": 0.09}, "twist": {"spine": 0.06, "chest": 0.09}, "whip": {"head": 0.25},
			"trail": {"arm_up_l": 0.25, "arm_up_r": 0.25},
		},
		"steps": [0, 1],
		"rounds": true,
		"creeps": 0.5,
		"horn": 0.0,
		"depth": 0.0,
		"swing": "swing_heavy",
	},
	"thorn_spriggan": {
		"glb": "res://assets/v2/actors/thorn_spriggan_anim.glb",
		"meta": "res://assets/v2/actors/thorn_spriggan_motion_meta.json",
		"idle": "Idle_Thicket",
		"move": "Walk_Stalk",
		"run": {"clip": "Run_Rush", "stride_m": 0.98, "stride_cycles": 2, "at": Vector2(1.00, 1.45)},
		"notice": "Alert_Notice",
		"attack": "Attack_ThornLash",
		"fall": "clip",
		"death": "Death_Collapse",
		"idle_speed": 1.0,
		"stride_cycles": 2,
		"move_stride_m": 0.66,
		"max_cadence_hz": 0.0,
		"inertia": 0.95,
		"planted": [],
		"weight": {
			"carrier": "root",
			"legs": [["thigh_l", "shin_l", "foot_l"], ["thigh_r", "shin_r", "foot_r"]],
			"knees": "ahead",
			"shift": 0.065,
			"sink": 0.036,
			"lean": {"spine": 0.04, "chest": 0.08, "head": -0.10, "cane_l": -0.14, "cane_r": -0.14},
		},
		"struck": {
			"shift": 0.055, "sink": 0.015, "omega": 12.5, "zeta": 0.55,
			"lean": {"spine": 0.09, "chest": 0.16}, "twist": {"spine": 0.10, "chest": 0.18}, "whip": {"head": 0.42},
			"trail": {"cane_l": 0.20, "cane_r": 0.20, "arm_up_l": 0.28, "arm_up_r": 0.28},
		},
		"steps": [0, 1],
		"rounds": true,
		"creeps": 0.35,
		"horn": 0.0,
		"depth": 0.0,
		"swing": "swing_light",
	},
	"steppe_harpy": {
		"glb": "res://assets/v2/actors/steppe_harpy_anim.glb",
		"meta": "res://assets/v2/actors/steppe_harpy_motion_meta.json",
		"idle": "Idle_Watch",
		"move": "Walk_Strider",
		"run": {"clip": "Run_Chase", "stride_m": 1.04, "stride_cycles": 2, "at": Vector2(1.15, 1.60)},
		"notice": "Alert_Notice",
		"attack": "Attack_StompKick",
		"fall": "clip",
		"death": "Death_Collapse",
		"idle_speed": 1.0,
		"stride_cycles": 2,
		"move_stride_m": 0.72,
		"max_cadence_hz": 0.0,
		"inertia": 0.85,
		"planted": [],
		"weight": {
			"carrier": "root",
			"legs": [["thigh_l", "shin_l", "foot_l"], ["thigh_r", "shin_r", "foot_r"]],
			"shift": 0.07,
			"sink": 0.032,
			"lean": {"root": 0.09, "neck": 0.09, "head": -0.18, "tail": -0.20, "crest": -0.16},
		},
		"struck": {
			"shift": 0.055, "sink": 0.02, "omega": 11.5, "zeta": 0.58,
			"lean": {"root": 0.10, "neck": 0.28}, "twist": {"root": 0.10, "neck": 0.28}, "whip": {"head": 0.48},
			"trail": {"crest": 0.40, "tail": 0.38},
		},
		"steps": [0, 1],
		"rounds": true,
		"creeps": 0.3,
		"horn": 0.0,
		"depth": 0.0,
		"swing": "swing_light",
	},
	"chest_mimic": {
		"glb": "res://assets/v2/actors/chest_mimic_anim.glb",
		"meta": "res://assets/v2/actors/chest_mimic_motion_meta.json",
		"still": "Idle_Shut",
		"open": "Alert_Open",
		"idle": "Idle_Lurk",
		"move": "Walk_Scuttle",
		"notice": "Alert_Notice",
		"attack": "Attack_Slash",
		"creeps": 0.3,
		"fall": "clip",
		"death": "Death_Collapse",
		"idle_speed": 1.0,
		"gait": true,
		"stride_cycles": 6,
		"move_stride_m": 0.30,
		"max_cadence_hz": 3.5,
		"planted": ["claw_up_l", "leg_up_l", "claw_up_r", "leg_up_r"],
		"gear": {
			"chest_body": {"model": "res://assets/v2/props/chest_body.glb", "grip": Vector3.ZERO},
			"chest_lid": {"model": "res://assets/v2/props/chest_lid.glb", "grip": Vector3.ZERO},
		},
		"weight": {
			"carrier": "root", "shift": 0.045, "sink": 0.03, "rears": 0.18,
			"lean": {"root": 0.10, "core": -0.05},
		},
		"struck": {
			"shift": 0.06, "sink": 0.02, "omega": 11.0, "zeta": 0.58,
			"lean": {"root": 0.16}, "twist": {"root": 0.22}, "whip": {},
			"trail": {"mouth_l": 0.2, "mouth_r": 0.2, "lid": -0.10},
		},
		"horn": 0.0,
		"depth": 0.0,
		"swing": "swing_heavy",
	},
}


static func has(kind: String) -> bool:
	return ROWS.has(kind)


static func row(kind: String) -> Dictionary:
	return ROWS[kind]
