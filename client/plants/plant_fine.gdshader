// The finish of a plant with fine parts: opaque and matte as plant.gdshader, but a leaf is one sheet
// seen from both sides, and it takes the light by the way its place on the plant looks. The stored
// normal says that way, so it is not turned over on the side that looks away.
shader_type spatial;
render_mode cull_disabled;
#include "res://plants/plant.gdshaderinc"

/// True on a cut foot mesh whose corners along the cut carry their edge in CUSTOM1 and CUSTOM2.
uniform bool cut = false;

varying vec3 way;

void vertex() {
	tone = read_tone(COLOR.rgb, OUTPUT_IS_SRGB);
	VERTEX = cut ? placed(VERTEX, CUSTOM0, CUSTOM1, CUSTOM2, MODEL_MATRIX) : blown(VERTEX, CUSTOM0, MODEL_MATRIX);
	way = (MODELVIEW_MATRIX * vec4(NORMAL, 0.0)).xyz;
}

void fragment() {
	NORMAL = normalize(way);
	ALBEDO = painted(UV, UV2.x, OUTPUT_IS_SRGB);
	EMISSION = tone * UV2.y;
}
