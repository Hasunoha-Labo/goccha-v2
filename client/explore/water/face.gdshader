// The water's face, a thin clear sheet over the dug bed. It shows what the water mirrors (the hour's
// sky, the land and the trees over it), the ripples and the broken water. What lies below it is
// coloured by its own depth, so this sheet reads neither the picture nor the depth behind it.
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_back, shadows_disabled;
#include "res://explore/water/water.gdshaderinc"
/// Height of the land and of the trees on it, a texel a tile corner, and 1 where it is a tree.
uniform sampler2D tops : filter_linear, repeat_disable;
/// Tiles `tops` reaches further than the other pictures.
uniform float further = 4.0;
/// The highest that `tops` holds: a ray that has risen above it meets nothing more.
uniform float highest = 1000.0;
varying vec3 world;
varying float steep;

void vertex() {
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	steep = 1.0 - NORMAL.y;
}

/// Quiet water: short dashes that lie across the wind, come and go.
float dashes(vec2 at, float time) {
	vec2 p = mat2(vec2(0.86, 0.5), vec2(-0.5, 0.86)) * at;
	float a = cloud(p * vec2(1.2, 9.0) + vec2(time * 0.16, time * 0.10));
	float b = cloud(p * vec2(1.9, 12.0) + vec2(-time * 0.13, time * 0.17) + 57.0);
	return a * b * 1.9;
}

/// Broken water: a collar where the current meets a stone and a tail that thins out behind it.
float wake(vec2 at, vec4 stream, float running, float time) {
	vec2 way = stream.zw / max(length(stream.zw), 0.001);
	float here = texture(stones, (at - corner) / side).r;
	float close = here;
	for (int i = 1; i <= 4; i++) {
		close = min(close, texture(stones, (at - way * 0.17 * float(i) - corner) / side).r + 0.028 * float(i));
	}
	float strong = (1.0 - smoothstep(0.0, 0.13, close)) * running;
	if (strong < 0.02) {
		return 0.0;
	}
	float churn = streaks(stream, vec2(5.0, 15.0), time);
	return max(step(0.82 - 0.32 * strong, churn), step(here, 0.022) * step(0.42, churn) * running);
}

/// What the ray `way` from the water at `from` meets: the land or a tree on it, or the sky.
vec4 mirrored(vec3 from, vec3 way, vec3 sky) {
	for (int i = 1; i <= 9; i++) {
		vec3 on = from + way * 0.45 * float(i);
		if (on.y > highest) {
			break;
		}
		vec2 there = texture(tops, (on.xz - corner + further + 0.5) / (side + 2.0 * further + 1.0)).rg;
		if (there.r > on.y) {
			return vec4(mix(sky, there.g > 0.35 ? vec3(0.07, 0.14, 0.07) : vec3(0.20, 0.21, 0.17), 0.55), 1.0);
		}
	}
	return vec4(sky, 0.0);
}

void fragment() {
	vec2 at = texel(world.xz);
	vec4 stream = texture(run, (at - corner) / side);
	float speed = length(stream.zw);
	vec2 live = seen(at);
	float time = clock(live);
	// Ripples finer than a pixel would only glitter.
	vec2 pixel = fwidth(world.xz);
	float fine_enough = 1.0 - smoothstep(0.05, 0.14, max(pixel.x, pixel.y));
	float shown = (live.x + live.y) * fine_enough;
	float running = smoothstep(0.10, 0.42, speed);
	float broad = running > 0.0 ? mix(0.5, streaks(stream, vec2(0.8, 4.5), time), running) : 0.5;
	float fine = running > 0.0 ? mix(0.5, streaks(stream, vec2(1.7, 11.0), time + 9.0), running) : 0.5;
	float quiet = dashes(at, time);
	vec3 from = vec3(at.x, world.y, at.y);
	vec3 to_eye = normalize(CAMERA_POSITION_WORLD - from);
	// Ripples tilt the mirror a little, in steps, so the edge of a reflection breaks into dashes.
	float wave = mix((quiet - 0.45) * 0.10, (fine - 0.5) * 0.16 + (broad - 0.5) * 0.12, running) * shown;
	wave = floor(wave * 24.0 + 0.5) / 24.0;
	vec3 up = normalize(vec3(wave, 1.0, -wave));
	float mirror = 0.05 + 0.95 * pow(1.0 - clamp(dot(up, to_eye), 0.0, 1.0), 4.0);
	vec3 sky = mix(sky_low, sky_high, 0.5 + 0.5 * cloud(at * 0.35 + 4.0)) * (mix(3.0, 1.25, day) + 0.9 * low_sun);
	vec4 image = mirrored(from, reflect(-to_eye, up), sky);
	float crest = smoothstep(0.64, 0.68, fine) * 0.5 + smoothstep(0.74, 0.78, fine) * 0.5;
	crest = max(crest * smoothstep(0.32, 0.60, speed), smoothstep(0.80, 0.88, quiet) * 0.40 * (1.0 - running));
	// Where the bed falls away the water breaks.
	crest = max(crest, smoothstep(0.03, 0.30, steep) * step(0.42, fine)) * live.x * fine_enough;
	float breath = 0.030 + 0.022 * sin(time * 1.3 + stream.x * 2.0 + cloud(at * 1.7) * 5.0);
	float lap = step(shore_at(at), breath + 0.05 * cloud(at * 5.0)) * step(0.52, cloud(at * 3.1 + vec2(time * 0.12, 0.0)));
	float froth = stony ? wake(at, stream, running, time) : 0.0;
	float white = max(lap * 0.40, froth * 0.8) * live.x + max(lap, froth) * 0.25 * live.y;
	float sheen = clamp(mirror * 1.5 + image.a * 0.03 + (broad - 0.5) * 0.12 * running * shown, 0.0, 0.8);
	vec3 tone = mix(image.rgb, vec3(0.62, 0.84, 0.82), clamp(crest * 0.65, 0.0, 1.0));
	float cover = clamp(sheen + crest * 0.34, 0.0, 0.85);
	ALBEDO = mix(tone, vec3(0.82, 0.93, 0.88), white);
	ALPHA = max(cover, white * 0.9);
	ROUGHNESS = 0.35;
	SPECULAR = 0.3;
}
