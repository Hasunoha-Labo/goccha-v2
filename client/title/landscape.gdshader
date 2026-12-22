shader_type canvas_item;
render_mode unshaded;

// R: sky, G: open water, B: cloud strips. Sprite sheet: 8 x 6 fire cels and one row of birds.
uniform sampler2D layers : filter_nearest, repeat_disable;
uniform sampler2D cels : source_color, filter_nearest, repeat_disable;
// 背景の動きを抑える設定。焚き火が最も大きい cel の瞬間で止め、鳥は出さない。
uniform bool still = false;
const float STILL_PHASE = 40.5 / 2880.0;

vec3 sky_light(vec3 base, ivec2 p, float t) {
	if (p.y < 85 && base.b > 0.55 && base.r > 0.5) {
		float pulse = sin(float(p.x * 5 + p.y * 3) + t * TAU * 43.0);
		if (pulse < -0.55) {
			base = vec3(0.42, 0.50, 0.62);
		} else if (pulse > 0.80) {
			base = vec3(1.0, 0.96, 0.75);
		}
	}
	int offset = int(t * (p.y < 97 ? 960.0 : 480.0));
	int u = (p.x + 960 - offset) % 480;
	float cloud = texelFetch(layers, ivec2(u, p.y), 0).b;
	if (cloud > 0.0) {
		base = cloud > 0.65 ? vec3(0.96, 0.69, 0.51) : vec3(0.72, 0.53, 0.57);
	}
	float flight = fract(t * 6.0 + 0.26);
	ivec2 flock = ivec2(int(512.0 - flight * 580.0), int(65.0 + 14.0 * sin(flight * TAU)));
	if (!still && abs(p.y - flock.y) < 18) {
		for (int i = 0; i < 3; i++) {
			int pose = (int(t * 1200.0) + 3 * i) % 8;
			ivec2 bird = flock + ivec2(i * 12, i == 0 ? 0 : (i == 1 ? 8 : -7));
			ivec2 pixel = p - bird + ivec2(5, 4);
			if (pixel.x >= 0 && pixel.x < 12 && pixel.y >= 0 && pixel.y < 8) {
				vec4 wing = texelFetch(cels, pixel + ivec2(12 * pose, 384), 0);
				if (wing.a > 0.5) {
					base = wing.rgb;
				}
			}
		}
	}
	return base;
}

vec3 lake(ivec2 p, float t) {
	float row = float(p.y);
	float swell = sin(float(p.x) * 0.14 + 7.8 * row + 31.0 * TAU * t);
	float glint = sin(float(p.x) * 0.33 - 2.3 * row - 54.0 * TAU * t) + swell;
	float band = abs(float(p.x - 329) + 6.0 * swell) + 4.0 * glint;
	if (band < 14.0) {
		if (glint > 0.60) {
			return vec3(1.0, 0.91, 0.62);
		}
		return glint > -0.5 ? vec3(0.99, 0.71, 0.48) : vec3(0.84, 0.45, 0.37);
	}
	if (band < 21.0) {
		return vec3(0.73, 0.48, 0.49);
	}
	if (glint > 1.0) {
		return vec3(0.60, 0.52, 0.60);
	}
	return glint < -0.75 ? vec3(0.29, 0.32, 0.45) : vec3(0.44, 0.42, 0.54);
}

vec3 bonfire(vec3 base, ivec2 p, int frame) {
	ivec2 pixel = p - ivec2(290, 174);
	if (pixel.x >= 0 && pixel.x < 64 && pixel.y >= 0 && pixel.y < 64) {
		ivec2 tile = ivec2(frame % 8, frame / 8);
		vec4 flame = texelFetch(cels, tile * 64 + pixel, 0);
		if (flame.a > 0.5) {
			return flame.rgb;
		}
	}
	ivec2 d = abs(p - ivec2(322, 223));
	int radius = max(d.x, d.y) + min(d.x, d.y) / 2;
	int light = 33 + int(2.0 * sin(float(frame / 2) * TAU / 12.0));
	int pattern = (p.x + p.y) % 2;
	int heat = clamp((light - radius + pattern * 3) / 7, 0, 4);
	return base + vec3(0.085, 0.034, 0.008) * float(heat);
}

void fragment() {
	ivec2 p = ivec2(floor(UV * vec2(480.0, 288.0)));
	float t = still ? STILL_PHASE : mod(TIME, 120.0) / 120.0;
	vec3 mask = texelFetch(layers, p, 0).rgb;
	vec3 color = texelFetch(TEXTURE, p, 0).rgb;
	if (mask.r > 0.5) {
		color = sky_light(color, p, t);
	} else if (mask.g > 0.5) {
		color = lake(p, t);
	}
	if (p.y >= 174 && abs(p.x - 322) < 40) {
		color = bonfire(color, p, int(t * 2880.0) % 48);
	}
	COLOR = vec4(color, 1.0);
}
