// What stands or lies on the floor below ground, under the same dark as the floor.
// COLOR: its own, in sRGB, times that of the instance.
shader_type spatial;
#include "res://explore/cave/cave.gdshaderinc"

uniform float metal;
uniform float rough = 0.95;
uniform float shine;
uniform float glow;
varying vec3 world;

void vertex() {
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 own = carried(COLOR.rgb);
	float dark = dark_over(world.xz).y;
	ALBEDO = own * (1.0 - dark);
	EMISSION = dark_colour * dark + own * glow * (1.0 - dark);
	METALLIC = metal;
	ROUGHNESS = rough;
	SPECULAR = shine * (1.0 - dark);
}
