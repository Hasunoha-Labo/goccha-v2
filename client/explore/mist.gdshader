shader_type sky;

// Stationary banks of mist in screen space. No depth, world position or running clock: the
// colours are the published hour's (daylight.gd), and only the glow knows a direction, the
// sun's, which is the same over known and unknown land.
uniform vec3 low = vec3(0.19, 0.26, 0.37);
uniform vec3 high = vec3(0.36, 0.46, 0.55);
uniform vec3 glow = vec3(0.0);
uniform vec2 sunward = vec2(0.0, 1.0);

float haze(vec2 p) {
	vec2 i = floor(p);
	vec2 f = smoothstep(vec2(0.0), vec2(1.0), fract(p));
	vec4 v = dot(i, vec2(37.0, 19.0)) + vec4(0.0, 37.0, 19.0, 56.0);
	vec4 h = fract(sin(v) * 1317.0);
	return mix(mix(h.x, h.y, f.x), mix(h.z, h.w, f.x), f.y);
}

void sky() {
	vec2 p = SCREEN_UV * vec2(6.0, 7.0);
	float density = 0.55 * haze(p) + 0.30 * haze(p * 2.4) + 0.15 * haze(p * 5.3);
	float facing = max(dot(EYEDIR.xz, sunward), 0.0);
	COLOR = mix(low, high, density) + glow * facing * facing * facing;
}
