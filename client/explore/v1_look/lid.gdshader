// The ground of ground.gdshader over a stair mouth that is opening or closing.
shader_type spatial;
#include "res://explore/v1_look/land.gdshaderinc"
#include "res://explore/dissolve.gdshaderinc"
varying vec3 world;

void vertex() {
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	if (dissolved(FRAGCOORD.xy)) {
		discard;
	}
	ALBEDO = dry_land(world, COLOR, UV.y);
	ROUGHNESS = 0.95;
	SPECULAR = 0.28;
}
