shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled;

// How far each cell round the traveller is for a sound [m], from `corner` on; below 0 where it
// does not go.
uniform sampler2D away : filter_nearest, repeat_disable;
uniform vec2 corner;
uniform vec2 here;
uniform float reach;
uniform float strength;
// How far each step's ripple has run [m], below 0 for none.
uniform float ripples[3];
uniform vec3 tint : source_color = vec3(0.84, 0.90, 0.98);

varying vec3 at;

void vertex() {
	at = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

// Between the middles of the cells, leaving out those it does not go to.
float distance_at(vec2 place) {
	vec2 p = place - corner - 0.5;
	ivec2 cell = ivec2(floor(p));
	vec2 part = fract(p);
	float sum = 0.0;
	float weights = 0.0;
	for (int i = 0; i < 4; i++) {
		ivec2 off = ivec2(i & 1, i >> 1);
		float far = texelFetch(away, cell + off, 0).r;
		vec2 by = mix(1.0 - part, part, vec2(off));
		float weight = far < 0.0 ? 0.0 : by.x * by.y;
		sum += far * weight;
		weights += weight;
	}
	float by_cells = weights > 0.0 ? sum / weights : 1000.0;
	// The world counts from the middle of a cell. Close by it is from the feet.
	float straight = length(place - here);
	return mix(straight, by_cells, smoothstep(0.5, 1.6, straight));
}

void fragment() {
	// In grains of the size the world is made of.
	vec2 grain = (floor(at.xz * 18.0) + 0.5) / 18.0;
	float far = distance_at(grain);
	float inside = step(far, reach);
	float seen = inside * (0.035 + 0.05 * smoothstep(reach - 1.2, reach, far));
	// The last grains before the end. A cell shut in by others is all as far, and has no line.
	vec2 next = vec2(1.0 / 18.0, 0.0);
	float beyond = max(max(distance_at(grain + next), distance_at(grain - next)),
			max(distance_at(grain + next.yx), distance_at(grain - next.yx)));
	seen += inside * 0.30 * (1.0 - step(beyond, reach));
	for (int i = 0; i < 3; i++) {
		float behind = ripples[i] - far;
		float ring = ripples[i] < 0.0 || behind < 0.0 ? 0.0 : 1.0 - smoothstep(0.0, 0.28, behind);
		seen += inside * ring * 0.18 * (1.0 - 0.75 * far / max(reach, 0.01));
	}
	ALBEDO = tint;
	ALPHA = seen * strength;
}
