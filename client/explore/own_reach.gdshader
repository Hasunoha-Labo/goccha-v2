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

// Between the middles of the cells, leaving out those a sound does not go to from the cell of this
// place: it goes slantwise only between two that are open (sound.rs).
float distance_at(vec2 place) {
	vec2 p = place - corner - 0.5;
	ivec2 cell = ivec2(floor(p));
	vec2 part = fract(p);
	ivec2 own = ivec2(floor(place - corner));
	bool within = texelFetch(away, own, 0).r >= 0.0;
	float sum = 0.0;
	float weights = 0.0;
	for (int i = 0; i < 4; i++) {
		ivec2 to = cell + ivec2(i & 1, i >> 1);
		float far = texelFetch(away, to, 0).r;
		vec2 by = mix(1.0 - part, part, vec2(to - cell));
		bool goes = far >= 0.0 && (!within || texelFetch(away, ivec2(own.x, to.y), 0).r >= 0.0
				&& texelFetch(away, ivec2(to.x, own.y), 0).r >= 0.0);
		float weight = goes ? by.x * by.y : 0.0;
		sum += far * weight;
		weights += weight;
	}
	float by_cells = weights > 0.0 ? sum / weights : 1000.0;
	// The world counts from the middle of a cell. Close by it is from the feet, but not through rock,
	// round which the way is longer than counting it by cells makes it.
	float straight = length(place - here);
	return by_cells > straight + 1.5 ? by_cells : mix(straight, by_cells, smoothstep(0.5, 1.6, straight));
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
