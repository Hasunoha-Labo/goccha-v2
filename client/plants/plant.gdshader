// The finish of a plant: opaque and matte, as today's pine and grass.
shader_type spatial;
#include "res://plants/plant.gdshaderinc"

/// True on a cut foot mesh whose corners along the cut carry their edge in CUSTOM1 and CUSTOM2.
uniform bool cut = false;

void vertex() {
	tone = read_tone(COLOR.rgb, OUTPUT_IS_SRGB);
	VERTEX = cut ? placed(VERTEX, CUSTOM0, CUSTOM1, CUSTOM2, MODEL_MATRIX) : blown(VERTEX, CUSTOM0, MODEL_MATRIX);
}

void fragment() {
	ALBEDO = painted(UV, UV2.x, OUTPUT_IS_SRGB);
	EMISSION = tone * UV2.y;
}
