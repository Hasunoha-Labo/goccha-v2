extends WorldEnvironment
## Light, sky and distance haze of the floor the player is on, worked out from what the world
## publishes: `snapshot.clock` and whether a stair leads back up. Nothing is remembered between
## readings and nothing here runs on real time, so the first frame, a resumed journey, a stair
## and a pause all show the light of the published minute. It sends no command and changes
## neither sight nor any creature's behaviour.
##
## The moods are v1's (goccha 97d5acbc src/view/zone_lighting_3d.gd PRESETS). v1 swapped them on
## the hour; here they pass into each other over the day. v1 also turned its sun for one fixed
## camera. The camera is free here and the compass names north (-Z), so the sun rises in the
## east, stands in the south and sets in the west, at v1's heights.

const MIST := preload("res://explore/mist.gdshader")
const FreeCamera := preload("res://explore/free_camera.gd")

## v1 presets: ambient, sun, lamp (v1 `player`), exposure and AgX white are its values. `sky` is
## the darker and the paler mist in linear light, `glow` the light low in the sky on the sun's
## side, also linear, `haze` the colour far land fades to and `memory` the linear tone remembered
## things fade towards, which must stay below shadowed surfaces at every hour or dark wood
## brightens as it is left behind. Those four, and all of `dawn` and `dusk`, are v2's own tuning;
## noon's sky, glow and haze are the ones main already drew.
const LOOKS := {
	"morning": {
		"ambient": Color("c8c4be"), "ambient_energy": 0.36, "sun": Color("ece6dc"), "sun_energy": 0.72,
		"lamp": Color("ffcf86"), "lamp_energy": 0.0, "lamp_range": 7.0, "exposure": 1.14, "white": 8.0,
		"sky": [Color(0.24, 0.29, 0.37), Color(0.45, 0.51, 0.55)], "glow": Color(0.12, 0.08, 0.04),
		"haze": Color(0.35, 0.41, 0.47), "memory": Color(0.105, 0.112, 0.158),
	},
	"noon": {
		"ambient": Color("aabbd1"), "ambient_energy": 0.39, "sun": Color("ffead0"), "sun_energy": 0.79,
		"lamp": Color("ffcf86"), "lamp_energy": 0.0, "lamp_range": 7.0, "exposure": 1.14, "white": 8.0,
		"sky": [Color(0.19, 0.26, 0.37), Color(0.36, 0.46, 0.55)], "glow": Color(0.0, 0.0, 0.0),
		"haze": Color(0.275, 0.36, 0.46), "memory": Color(0.105, 0.112, 0.158),
	},
	"evening": {
		"ambient": Color("9b9ec1"), "ambient_energy": 0.39, "sun": Color("ffc78d"), "sun_energy": 0.81,
		"lamp": Color("ffcf9e"), "lamp_energy": 0.48, "lamp_range": 7.0, "exposure": 1.16, "white": 8.0,
		"sky": [Color(0.22, 0.20, 0.27), Color(0.46, 0.35, 0.32)], "glow": Color(0.42, 0.18, 0.05),
		"haze": Color(0.42, 0.34, 0.35), "memory": Color(0.095, 0.102, 0.143),
	},
	"night": {
		"ambient": Color("536793"), "ambient_energy": 0.32, "sun": Color("7896ce"), "sun_energy": 0.34,
		"lamp": Color("ffb565"), "lamp_energy": 2.15, "lamp_range": 5.6, "exposure": 1.42, "white": 6.0,
		"sky": [Color(0.022, 0.032, 0.066), Color(0.05, 0.066, 0.12)], "glow": Color(0.0, 0.0, 0.0),
		"haze": Color(0.11, 0.14, 0.22), "memory": Color(0.059, 0.063, 0.088),
	},
	"dawn": {
		"ambient": Color("8f95b9"), "ambient_energy": 0.37, "sun": Color("ffc3a2"), "sun_energy": 0.52,
		"lamp": Color("ffc078"), "lamp_energy": 0.8, "lamp_range": 6.4, "exposure": 1.24, "white": 7.2,
		"sky": [Color(0.12, 0.14, 0.23), Color(0.31, 0.27, 0.33)], "glow": Color(0.34, 0.14, 0.08),
		"haze": Color(0.27, 0.27, 0.36), "memory": Color(0.059, 0.063, 0.088),
	},
	"dusk": {
		"ambient": Color("737cab"), "ambient_energy": 0.36, "sun": Color("d7a0a4"), "sun_energy": 0.44,
		"lamp": Color("ffbf7c"), "lamp_energy": 1.4, "lamp_range": 6.2, "exposure": 1.30, "white": 6.8,
		"sky": [Color(0.055, 0.065, 0.14), Color(0.17, 0.13, 0.20)], "glow": Color(0.24, 0.08, 0.05),
		"haze": Color(0.18, 0.17, 0.26), "memory": Color(0.070, 0.075, 0.105),
	},
	## The same at every hour: no sky, and a fill that only models the rock (v1 `dungeon`). v1's
	## fill was 0.39; the owner approved the picture with 0.8 (#118), since v2's dark lies on top.
	"dungeon": {
		"ambient": Color("677590"), "ambient_energy": 0.8, "sun": Color("859bc1"), "sun_energy": 0.34,
		"lamp": Color("ffc183"), "lamp_energy": 2.15, "lamp_range": 6.25, "exposure": 1.45, "white": 6.0,
		"sky": [Color(0.0, 0.0, 0.0), Color(0.0, 0.0, 0.0)], "glow": Color(0.0, 0.0, 0.0),
		"haze": Color("09080b"), "memory": Color(0.105, 0.112, 0.158),
	},
}
## Which look holds at which minute of the day; between two entries one passes into the other.
## v1 called it morning from 5 on its clock and from 6 in its light: the sky pales before 5, the
## sun is up before 6 and the morning is full at 7.
const HOURS := [
	[0, "night"], [4 * 60, "night"], [5 * 60 + 30, "dawn"], [7 * 60, "morning"], [9 * 60, "morning"],
	[11 * 60, "noon"], [15 * 60, "noon"], [17 * 60, "evening"], [18 * 60, "evening"],
	[18 * 60 + 50, "dusk"], [20 * 60, "night"], [24 * 60, "night"],
]
## Where the light comes from at which minute: degrees from south towards east, height in
## degrees, and how dark its shadows are. At night the moon stands still where v1 had it. While
## the one light changes between sun and moon it casts no shadow, so none is seen to swing.
const PATH := [
	[0, -30.0, 48.0, 1.0], [3 * 60 + 40, -30.0, 48.0, 1.0], [4 * 60 + 15, -30.0, 48.0, 0.0],
	[5 * 60 + 5, 84.0, 12.0, 0.0], [5 * 60 + 45, 80.0, 14.0, 0.5], [7 * 60, 68.0, 26.0, 0.9],
	[9 * 60, 46.0, 40.0, 1.0], [12 * 60, 10.0, 47.0, 0.84], [15 * 60, -42.0, 40.0, 0.84],
	[17 * 60 + 30, -74.0, 25.5, 0.78], [18 * 60 + 20, -84.0, 13.0, 0.55], [18 * 60 + 45, -86.0, 11.0, 0.0],
	[19 * 60 + 30, -30.0, 48.0, 0.0], [20 * 60 + 5, -30.0, 48.0, 1.0], [24 * 60, -30.0, 48.0, 1.0],
]
## v1's dungeon light, fixed: it is no sun and follows no clock.
const BELOW_FROM := [35.0, 56.0, 1.0]
## The share of their reach over which shadows fade at the normal distance, as the engine has it.
const FADE := 0.2
const MINUTES_PER_DAY := 24 * 60
## Shown when the world publishes no valid time.
const UNTIMED := 12 * 60
## v1 carried the light this far above the player's feet.
const LAMP_HEIGHT := 1.35

var sun := DirectionalLight3D.new()
## Light in the player's hand. Presentation only, as in v1: it stands for no item.
var lamp := OmniLight3D.new()
var minute := -1
var below := false
## Smooth daylight-to-cave mood blend in [0, 1] during cave mouth crossings, or -1 for instant switch.
var cave_blend := -1.0
var _applied_blend := -1.0
## The look now shown, for whoever draws remembered things.
var shown := {}
var _sky := ShaderMaterial.new()
var _eye: FreeCamera
var _reach := 32.0


func _init() -> void:
	name = "Daylight"
	environment = Environment.new()
	_sky.shader = MIST
	environment.sky = Sky.new()
	environment.sky.sky_material = _sky
	environment.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.tonemap_mode = Environment.TONE_MAPPER_AGX
	environment.tonemap_agx_contrast = 1.3
	environment.ssao_enabled = true
	environment.ssao_radius = 0.46
	# Measured on the birch of res://plants: at this no gap between its fine leaves turns fully black.
	# This renderer looks at twelve points about a pixel and does not blur, and darkens by twice this.
	environment.ssao_intensity = 1.0
	environment.glow_enabled = true
	environment.glow_blend_mode = Environment.GLOW_BLEND_MODE_SCREEN
	environment.glow_hdr_threshold = 1.25
	environment.glow_hdr_scale = 1.6
	environment.glow_intensity = 0.55

	sun.name = "Sun"
	sun.shadow_enabled = true
	sun.shadow_bias = 0.03
	sun.shadow_normal_bias = 1.4
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	sun.directional_shadow_max_distance = _reach

	lamp.name = "Lamp"
	lamp.position.y = LAMP_HEIGHT
	lamp.omni_attenuation = 1.4


## Draws shadows up to `reach` [m] from `eye` where it stands at its normal distance or nearer, or
## none at 0. The sun counts as a light with shadows even then and only loses what casts them: this
## renderer adds the light of such a sun to the picture in sRGB and that of any other in linear
## light, which comes out darker, by another share at every pixel.
func cast_shadows(reach: float, eye: FreeCamera) -> void:
	_reach = reach
	_eye = eye
	sun.shadow_caster_mask = 0xffffffff if reach > 0.0 else 0
	_follow_eye()


## Pulled back farther, the eye takes its shadows along: they begin to fade as far behind what it
## looks at as they do at the normal distance, and fade over the same few metres. Nearer they stay
## as they are, so none gets coarser.
func _follow_eye() -> void:
	if _eye == null:
		return
	var reach := _reach + maxf(_eye.distance - FreeCamera.QUARTER_DISTANCE, 0.0)
	sun.directional_shadow_max_distance = reach
	sun.directional_shadow_fade_start = 1.0 - FADE * _reach / reach if reach > 0.0 else 1.0


## Takes the newest observation. The shadows follow the view every time; the light is worked out only
## when the published minute, floor or smooth cave blend changes.
func refresh(port: RefCounted) -> void:
	_follow_eye()
	var now := minute_of(port.snapshot)
	var under: bool = port.is_below()
	var blend := -1.0 if cave_blend < 0.0 else clampf(cave_blend, 0.0, 1.0)
	if now == minute and under == below and is_equal_approx(blend, _applied_blend):
		return
	minute = now
	below = under
	_applied_blend = blend
	if blend < 0.0:
		_apply(look(now, under))
	else:
		_apply(blended_look(now, under, blend))


## Smooth transition look between outdoor daylight (t = 0) and dungeon mood (t = 1).
## Keeps outdoor sky/haze above ground and dark cavern surround below ground so no blue void flashes.
static func blended_look(at: int, under: bool, t: float) -> Dictionary:
	var outside := look(at, false)
	var inside := look(at, true)
	var mixed := {}
	for key: String in outside:
		mixed[key] = _mix(outside[key], inside[key], t)
	# Keep each floor's sun direction fixed so surface and cave shadows never swing mid-step.
	mixed.from = inside.from if under else outside.from
	if under:
		mixed.haze = inside.haze
		mixed.sky = inside.sky
		mixed.glow = inside.glow
		# Keep exposure near outdoor daytime under the sunlit opening and let CaveStair's localized
		# DaylightSpot carry the sunlight shaft (never stacking global outdoor sun + dungeon ambient
		# + carried torchlamp on the hero's head).
		mixed.exposure = lerpf(float(outside.exposure), float(inside.exposure), smoothstep(0.15, 1.0, t))
		mixed.ambient_energy = lerpf(minf(float(outside.ambient_energy), 0.34), float(inside.ambient_energy), smoothstep(0.25, 1.0, t))
		mixed.sun_energy = lerpf(minf(float(outside.sun_energy), 0.36), float(inside.sun_energy), t)
		var lamp_t := smoothstep(0.55, 1.0, t)
		mixed.lamp_energy = lerpf(float(outside.lamp_energy), float(inside.lamp_energy), lamp_t)
	else:
		# Above ground, gently shade into the cool overhang as the hero steps under the rock
		# without raising exposure, ambient fill or turning on the underground torchlamp in daylight.
		var shade := t * 0.45
		mixed.sky = _mix(outside.sky, inside.sky, shade)
		mixed.haze = _mix(outside.haze, inside.haze, shade)
		mixed.glow = _mix(outside.glow, inside.glow, shade)
		mixed.exposure = float(outside.exposure)
		mixed.ambient_energy = lerpf(float(outside.ambient_energy), float(outside.ambient_energy) * 0.85, t)
		mixed.sun_energy = lerpf(float(outside.sun_energy), float(outside.sun_energy) * 0.72, t)
		mixed.lamp_energy = float(outside.lamp_energy)
	return mixed


## The minute of the day the world publishes, or UNTIMED for a missing or malformed one.
static func minute_of(snapshot: Dictionary) -> int:
	var clock: Variant = snapshot.get("clock")
	if not clock is Dictionary:
		return UNTIMED
	var hour: Variant = clock.get("hour")
	var part: Variant = clock.get("minute")
	if typeof(hour) != TYPE_INT or typeof(part) != TYPE_INT or hour < 0 or hour > 23 or part < 0 or part > 59:
		return UNTIMED
	return hour * 60 + part


## Everything that is drawn at `at` minutes past midnight: a look's keys, and `from` as
## [degrees from south towards east, height, shadow]. Below ground the hour changes nothing.
static func look(at: int, under: bool) -> Dictionary:
	if under:
		return LOOKS.dungeon.merged({"from": BELOW_FROM})
	var hours := span(HOURS, at)
	var before: Dictionary = LOOKS[hours[0][1]]
	var after: Dictionary = LOOKS[hours[1][1]]
	var mixed := {}
	for key: String in before:
		mixed[key] = _mix(before[key], after[key], hours[2])
	var path := span(PATH, at)
	mixed.from = _mix(path[0].slice(1), path[1].slice(1), path[2])
	return mixed


## The entries of `table` around a minute of the day, and how far it is between them.
static func span(table: Array, at: int) -> Array:
	var time := posmod(at, MINUTES_PER_DAY)
	var i := 1
	while table[i][0] <= time:
		i += 1
	return [table[i - 1], table[i], inverse_lerp(table[i - 1][0], table[i][0], time)]


static func _mix(a: Variant, b: Variant, weight: float) -> Variant:
	if a is Array:
		return range(a.size()).map(func(i: int) -> Variant: return lerp(a[i], b[i], weight))
	return lerp(a, b, weight)


func _apply(now: Dictionary) -> void:
	shown = now
	environment.background_mode = Environment.BG_COLOR if below else Environment.BG_SKY
	environment.background_color = shown.haze
	environment.ambient_light_color = shown.ambient
	environment.ambient_light_energy = shown.ambient_energy
	environment.tonemap_exposure = shown.exposure
	environment.tonemap_agx_white = shown.white
	environment.fog_light_color = shown.haze
	sun.light_color = shown.sun
	sun.light_energy = shown.sun_energy
	sun.rotation_degrees = Vector3(-shown.from[1], shown.from[0], 0.0)
	sun.shadow_opacity = shown.from[2]
	lamp.light_color = shown.lamp
	lamp.light_energy = shown.lamp_energy
	lamp.omni_range = shown.lamp_range
	lamp.visible = shown.lamp_energy > 0.0
	for uniform: Array in [["low", shown.sky[0]], ["high", shown.sky[1]], ["glow", shown.glow]]:
		var tone: Color = uniform[1]
		_sky.set_shader_parameter(uniform[0], Vector3(tone.r, tone.g, tone.b))
	_sky.set_shader_parameter("sunward", Vector2(sun.basis.z.x, sun.basis.z.z).normalized())
