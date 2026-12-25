// The floor below ground: v1_look/ground.gdshader's earth, stone and rock, whose weights and
// edges it keeps, under the dark, and still water. No grass or road lies here.
// COLOR.gba = dirt, rock, stone.
shader_type spatial;
#include "res://explore/cave/cave.gdshaderinc"
#include "res://explore/v1_look/paving.gdshaderinc"

uniform sampler2D dirt : source_color, filter_nearest, repeat_enable;
uniform sampler2D stone : source_color, filter_nearest, repeat_enable;
uniform sampler2D rock : source_color, filter_nearest, repeat_enable;
uniform vec3 water : source_color;
varying vec3 world;

void vertex() {
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	lies = lies_of(CUSTOM0);
	within = within_of(CUSTOM0);
}

void fragment() {
	vec2 p = floor(world.xz * 32.0) / 32.0;
	float bend = sin(p.x * 4.1 + sin(p.y * 5.3)) + sin(p.y * 7.0 + p.x * 2.7);
	float edge = bend * 0.052 + sin(dot(p, vec2(23.0, 13.0))) * 0.029;
	vec3 land = texture(dirt, p / 12.0).rgb;
	float laid = smoothstep(0.33, 0.51, COLOR.a);
	if (lies.x > 2.5) {
		// The outer slabs end, chipped here and there, and stand a little above the earth.
		float near = nearest(texel_within(), int(lies.z + 0.5)) * 32.0;
		float chip = floor(fract(sin(dot(floor(world.xz * 8.0), vec2(12.9898, 78.233))) * 43758.5453) * 6.0) - 2.0;
		laid = lies.x < 3.5 ? step(chip, near) : 0.0;
		land *= lies.x < 3.5 || near < 2.0 ? 0.66 : 1.0;
	}
	land = mix(land, texture(stone, p).rgb, laid);
	land = mix(land, texture(rock, (world.xz + world.y * vec2(0.42, 0.87)) / 12.0).rgb, smoothstep(0.31, 0.60, COLOR.b + edge));
	float dark = dark_over(world.xz).y;
	float wet = water_at(world.xz);
	ALBEDO = mix(land, water, wet) * (1.0 - dark);
	EMISSION = dark_colour * dark;
	ROUGHNESS = mix(0.95, 0.4, wet);
	SPECULAR = mix(0.28, 0.35, wet) * (1.0 - dark);
}
