// v1 ba6af630 assets/shaders/settlement_paths.gdshader: what dry land is painted with, for the
// ground (ground.gdshader) and for the ground beside water (water/shore.gdshader). Both have to
// tell `lies` and `within` in their vertex().
#include "res://explore/v1_look/paving.gdshaderinc"

uniform sampler2D grass : source_color, filter_nearest, repeat_enable;
uniform sampler2D road : source_color, filter_nearest, repeat_enable;
uniform sampler2D dirt : source_color, filter_nearest, repeat_enable;
uniform sampler2D stone : source_color, filter_nearest, repeat_enable;
uniform sampler2D rock : source_color, filter_nearest, repeat_enable;
uniform sampler2D cartway : source_color, filter_nearest, repeat_enable;
uniform sampler2D footway : source_color, filter_nearest, repeat_enable;

float bend_at(vec2 p) {
	return sin(p.x * 4.1 + sin(p.y * 5.3)) + sin(p.y * 7.0 + p.x * 2.7);
}

/// How far the edge between two grounds strays at `p`.
float edge_at(vec2 p) {
	return bend_at(p) * 0.052 + sin(dot(p, vec2(23.0, 13.0))) * 0.029;
}

/// The stones of a paved cell at `p`, and the soil they are laid in where the paving ends.
vec3 laid(vec2 p, vec2 at, float edge, vec3 soil) {
	bool turned = lies.y > 0.5;
	int sides = int(lies.z + 0.5);
	// The middle of a texel: on its edge the nearest one is either.
	vec2 along = (turned ? p.yx : p) + 1.0 / 64.0;
	if (nearest(at, sides >> 4) < 0.05 + 0.3 * edge) {
		return soil;
	}
	if (lies.x > 1.5) {
		return texture(footway, along / 4.0).rgb;
	}
	float kerb = nearest(at, sides & 15);
	bool middle = lies.w > 0.5;
	float off = middle ? abs((turned ? at.x : at.y) - 0.5) : abs(kerb - 0.14);
	if (off > 0.14) {
		return texture(cartway, along / 4.0).rgb;
	}
	// A row of flat stones, sunk between its two rims.
	bool level = middle ? !turned : nearest(at, sides & 12) <= nearest(at, sides & 3);
	float run = level ? p.x : p.y;
	float joint = step(0.94, fract(run * 1.6));
	float tone = 0.94 + 0.12 * fract(sin(floor(run * 1.6) * 12.9898) * 43758.5453);
	return vec3(0.33, 0.305, 0.27) * tone * (1.0 - 0.35 * max(joint, step(0.11, off)));
}

/// `weights` are road, dirt, rock and stone, `paved` the filtered road. Grass is the remainder.
vec3 dry_land(vec3 world, vec4 weights, float paved) {
	vec2 p = floor(world.xz * 32.0) / 32.0;
	float bend = bend_at(p);
	float edge = edge_at(p);
	vec3 soil = texture(dirt, p / 12.0).rgb;
	vec3 turf = texture(grass, p).rgb * (0.97 + 0.025 * bend + 0.045 * sin(p.x * 1.1 + sin(p.y * 1.6)));
	// Keep the verge below the paving threshold even at peak edge noise.
	float paving = paved + 0.2 * edge;
	vec3 path = mix(soil, texture(road, p).rgb, smoothstep(0.36, 0.54, paving));
	// A narrow dirt path and a road can each cover just 1/4 of their shared corners.
	float track = smoothstep(0.29, 0.405, weights.g + edge + min(weights.g, paved));
	// No grass grows between a road and the rock beside it.
	turf = mix(turf, soil, smoothstep(0.02, 0.1, min(weights.a, paved)));
	vec3 land = mix(turf, path, max(track, smoothstep(0.35, 0.45, paving)));
	// A road one cell wide shares half of its corners with the rock it crosses, and stays whole.
	float bare = weights.a + edge - 0.5 * paved;
	land = mix(land, texture(stone, (p + 1.0 / 64.0) / 12.0).rgb, smoothstep(0.31, 0.45, bare));
	if (lies.x > 0.5) {
		land = laid(p, texel_within(), edge, soil);
	}
	vec3 face = normalize(cross(dFdx(world), dFdy(world)));
	vec2 rock_uv = world.xz + world.y * vec2(0.42, 0.87);
	vec3 slate = texture(rock, rock_uv / 12.0).rgb;
	float cliff = 1.0 - smoothstep(0.68, 0.91, abs(face.y));
	return mix(land, slate, max(cliff, smoothstep(0.31, 0.60, weights.b + edge)));
}
