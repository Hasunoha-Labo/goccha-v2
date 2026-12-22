// The floor below ground: v1_look/ground.gdshader's earth, stone and rock, whose weights and
// edges it keeps, under the dark. No grass, road or water lies here.
// COLOR.gba = dirt, rock, stone.
shader_type spatial;
#include "res://explore/cave/cave.gdshaderinc"

uniform sampler2D dirt : source_color, filter_nearest, repeat_enable;
uniform sampler2D stone : source_color, filter_nearest, repeat_enable;
uniform sampler2D rock : source_color, filter_nearest, repeat_enable;
varying vec3 world;

void vertex() {
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 p = floor(world.xz * 32.0) / 32.0;
	float bend = sin(p.x * 4.1 + sin(p.y * 5.3)) + sin(p.y * 7.0 + p.x * 2.7);
	float edge = bend * 0.052 + sin(dot(p, vec2(23.0, 13.0))) * 0.029;
	vec3 land = texture(dirt, p / 12.0).rgb;
	land = mix(land, texture(stone, p).rgb, smoothstep(0.33, 0.51, COLOR.a));
	land = mix(land, texture(rock, (world.xz + world.y * vec2(0.42, 0.87)) / 12.0).rgb, smoothstep(0.31, 0.60, COLOR.b + edge));
	float dark = dark_over(world.xz).y;
	ALBEDO = land * (1.0 - dark);
	EMISSION = dark_colour * dark;
	ROUGHNESS = 0.95;
	SPECULAR = 0.28 * (1.0 - dark);
}
