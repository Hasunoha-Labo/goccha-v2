// The ground where no water lies near; water/shore.gdshader draws it where some does.
// COLOR.rgba = road, dirt, rock, stone. UV.y = filtered road. Grass is the remainder.
shader_type spatial;
#include "res://explore/v1_look/land.gdshaderinc"
varying vec3 world;

void vertex() {
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	lies = lies_of(CUSTOM0);
	within = within_of(CUSTOM0);
}

void fragment() {
	ALBEDO = dry_land(world, COLOR, UV.y);
	ROUGHNESS = 0.95;
	SPECULAR = 0.28;
}
