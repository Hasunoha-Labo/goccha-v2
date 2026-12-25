// What comes into view or goes, grain by grain. With OWN_LOOK defined it is a plant, drawn as its own shader does.
#include "res://explore/dissolve.gdshaderinc"
uniform float roughness = 1.0;
#ifdef OWN_LOOK
#include "res://plants/plant.gdshaderinc"

varying vec3 turned;

void vertex() {
	tone = read_tone(COLOR.rgb, OUTPUT_IS_SRGB);
	turned = (MODELVIEW_MATRIX * vec4(NORMAL, 0.0)).xyz;
	VERTEX = placed(VERTEX, CUSTOM0, CUSTOM1, CUSTOM2, MODEL_MATRIX);
}
#else
uniform bool beacon = false;
#endif

void fragment() {
	if (dissolved(FRAGCOORD.xy)) {
		discard;
	}
#ifdef OWN_LOOK
	NORMAL = normalize(turned);
	ALBEDO = painted(UV, UV2.x, OUTPUT_IS_SRGB);
	EMISSION = tone * UV2.y;
#else
	ALBEDO = beacon ? vec3(0.969, 0.855, 0.580) : COLOR.rgb;
	EMISSION = beacon ? vec3(0.878, 0.686, 0.388) * 3.0 : vec3(0.0);
#endif
	ROUGHNESS = roughness;
}
