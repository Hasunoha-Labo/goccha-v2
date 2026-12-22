// v1 97d5acbc assets/shaders/fog_of_war.gdshader: the three levels of sight as one soft
// surface. Drawn once for each change of sight, not for every pixel of the view.
// Red is the dark over walls, green that over the floor. Both are full where what is known ends,
// so its edge never shows the steps of the cells.
shader_type canvas_item;

uniform sampler2D veil : filter_linear, repeat_disable;
uniform float blur;
uniform float remembered_dark;
uniform vec2 floor_edge;
uniform float wall_edge;

/// How far a point lies from the nearest cell nothing is known of, up to one cell.
float to_unknown(vec2 at) {
	ivec2 here = ivec2(floor(at));
	float least = 1.0;
	for (int i = 0; i < 9; i++) {
		ivec2 cell = here + ivec2(i % 3 - 1, i / 3 - 1);
		bool inside = all(greaterThanEqual(cell, ivec2(0))) && all(lessThan(cell, textureSize(veil, 0)));
		if (!inside || texelFetch(veil, cell, 0).a < 0.5) {
			least = min(least, length(max(abs(at - vec2(cell) - 0.5) - 0.5, 0.0)));
		}
	}
	return least;
}

void fragment() {
	vec2 cell = 1.0 / vec2(textureSize(veil, 0));
	vec2 px = blur * cell;
	float s = texture(veil, UV).r * 0.22;
	s += texture(veil, UV + vec2(px.x, 0.0)).r * 0.11;
	s += texture(veil, UV - vec2(px.x, 0.0)).r * 0.11;
	s += texture(veil, UV + vec2(0.0, px.y)).r * 0.11;
	s += texture(veil, UV - vec2(0.0, px.y)).r * 0.11;
	s += texture(veil, UV + px * 0.72).r * 0.065;
	s += texture(veil, UV - px * 0.72).r * 0.065;
	s += texture(veil, UV + vec2(px.x, -px.y) * 0.72).r * 0.065;
	s += texture(veil, UV + vec2(-px.x, px.y) * 0.72).r * 0.065;
	// The blur never lights ground whose own corner nothing has been seen of.
	vec2 rim = 0.5 * cell;
	float near = texture(veil, UV + rim).r + texture(veil, UV - rim).r
			+ texture(veil, UV + vec2(rim.x, -rim.y)).r + texture(veil, UV + vec2(-rim.x, rim.y)).r;
	float reveal = smoothstep(0.035, 0.965, clamp(min(s + near * 0.02, near), 0.0, 1.0));
	// 1 where unseen, `remembered_dark` half way, 0 in sight.
	float dark = (1.0 - reveal) * (1.0 + (4.0 * remembered_dark - 2.0) * reveal);
	float known = texture(veil, UV).a + texture(veil, UV + vec2(rim.x, 0.0)).a + texture(veil, UV - vec2(rim.x, 0.0)).a
			+ texture(veil, UV + vec2(0.0, rim.y)).a + texture(veil, UV - vec2(0.0, rim.y)).a;
	float walls = max(dark, 1.0 - smoothstep(0.0, wall_edge, to_unknown(UV / cell)));
	COLOR = vec4(walls, max(dark, 1.0 - smoothstep(floor_edge.x, floor_edge.y, known / 5.0)), 0.0, 1.0);
}
