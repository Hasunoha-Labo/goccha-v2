// The bed, the banks' faces and the stones in the water. UV2.x tells which: 0 bed, 1 bank, 2 stone;
// UV2.y is a stone's own tone. UV.x is how high the water stands there over the node's own height.
shader_type spatial;
#include "res://explore/water/water.gdshaderinc"
uniform sampler2D dirt : source_color, filter_nearest, repeat_enable;
varying vec3 world;
varying float level;

void vertex() {
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	level = UV.x + MODEL_MATRIX[3].y;
}

vec3 pebbles(vec2 at, float deep, float crisp) {
	vec2 p = at * 6.0;
	ivec2 i = ivec2(floor(p));
	float nearest = 9.0;
	float tone = 0.0;
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			ivec2 c = i + ivec2(x, y);
			vec2 m = vec2(c) + 0.5 + 0.6 * (vec2(hash(c), hash(c + 91)) - 0.5);
			float d = max(abs(p.x - m.x), abs(p.y - m.y) * 1.2) + 0.3 * hash(c + 17);
			if (d < nearest) {
				nearest = d;
				tone = hash(c + 43);
			}
		}
	}
	float grain = 0.88 + 0.24 * mix(0.5, hash(ivec2(floor(at * 32.0))), crisp);
	vec3 silt = mix(lin(150.0, 134.0, 98.0), lin(98.0, 96.0, 74.0), smoothstep(0.35, 0.9, deep)) * grain;
	vec3 pebble = mix(lin(120.0, 116.0, 106.0), lin(182.0, 166.0, 134.0), mix(0.33, tone * tone, 0.5 + 0.5 * crisp)) * (0.94 + 0.06 * grain);
	float many = step(0.35, cloud(at * 1.3)) * (1.0 - 0.5 * smoothstep(0.4, 1.0, deep));
	return mix(silt, pebble, many * (1.0 - smoothstep(0.40, 0.46, nearest)));
}

/// The net of light the ripples throw on the bed.
float net(vec2 at, float time) {
	vec2 p = at * 2.6;
	vec2 bend = vec2(cloud(p * 0.8 + time * 0.23), cloud(p * 0.8 + 40.0 - time * 0.19)) * 1.5;
	float a = abs(cloud(p + bend + vec2(time * 0.21, 0.0)) - 0.5);
	float b = abs(cloud(p * 1.4 - bend + vec2(9.0, time * 0.25)) - 0.5);
	return (1.0 - smoothstep(0.015, 0.075, min(a, b)));
}

void fragment() {
	bool wall = UV2.x > 0.5 && UV2.x < 1.5;
	bool boulder = UV2.x > 1.5;
	vec2 at = texel(world.xz);
	float under = level - world.y;
	// Grains finer than a pixel would only glitter as the view turns.
	vec2 pixel = fwidth(world.xz);
	float crisp = 1.0 - smoothstep(0.012, 0.035, max(pixel.x, pixel.y));
	vec3 tone;
	if (wall) {
		// Turf roots at the top, then soil in uneven layers with a stone here and there.
		vec2 p = vec2(at.x + at.y * 0.73, floor(world.y * 32.0) / 32.0);
		tone = texture(dirt, vec2(p.x, p.y * 1.6) / 6.0).rgb * 1.15;
		tone *= 0.80 + 0.30 * cloud(vec2(p.x * 1.3, p.y * 22.0));
		float knob = step(0.80, cloud(vec2(p.x * 9.0, p.y * 14.0)));
		tone = mix(tone, vec3(0.30, 0.27, 0.22), knob);
		tone *= mix(1.0, 0.55, smoothstep(-0.045, 0.0, under));
	} else if (boulder) {
		tone = mix(vec3(0.17, 0.165, 0.15), vec3(0.42, 0.37, 0.28), UV2.y) * (0.92 + 0.16 * hash(ivec2(floor(world.xz * 32.0)) + ivec2(0, 97 * int(floor(world.y * 32.0)))));
	} else {
		tone = pebbles(at, under, crisp);
	}
	if (under > 0.0) {
		vec2 live = seen(at);
		if (!wall && live.x * day > 0.0) {
			float light = net(at, clock(live));
			tone *= 1.0 + light * 0.95 * live.x * day * smoothstep(0.02, 0.2, under) * exp(-under * 0.9);
		}
		vec3 shine;
		tone = sunk(tone, under, normalize(CAMERA_POSITION_WORLD - world), shine);
		EMISSION = shine;
	}
	ALBEDO = tone;
	ROUGHNESS = 0.9;
	SPECULAR = 0.2;
}
