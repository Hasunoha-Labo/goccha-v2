shader_type spatial;
render_mode skip_vertex_transform, cull_disabled, specular_disabled;
// The trees of a square of land, each placed by its cell: only those on the map stand in the tray.
#include "res://explore/chart/chart_ground.gdshaderinc"

uniform float tall = 1.0;

const int TREE = 2;

varying vec3 colour;

void vertex() {
	ivec2 cell = ivec2(floor(MODEL_MATRIX[3].xz));
	float luck = chance(cell);
	vec2 foot = (vec2(cell) + 0.5 - middle) * size;
	vec2 left = min(foot - room.xy, room.zw - foot);
	float grown = tall * (0.85 + 0.35 * luck) * clamp((min(left.x, left.y) - 0.8 * tall) * 0.8, 0.0, 1.0);
	ivec2 block = cell / stride * stride;
	int feature = byte_at(known, cell);
	bool stands = grown > 0.0 && whole(block) && byte_at(natural, cell) == tree && (feature == 0 || feature == TREE);
	vec3 place = vec3(0.0, deep - 2.0, 0.0);
	if (stands) {
		float squat = mix(LOW, 1.0, smoothstep(clearing * 0.6, clearing, distance(foot, hero)));
		place = VERTEX * grown * vec3(1.0, squat, 1.0) + vec3(foot.x, height_at(block), foot.y);
		colour = seen(cell) ? COLOR.rgb : bare(COLOR.rgb);
	}
	VERTEX = (VIEW_MATRIX * vec4(place, 1.0)).xyz;
	NORMAL = (VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz;
}

void fragment() {
	ALBEDO = lit_as(colour, OUTPUT_IS_SRGB);
	ROUGHNESS = 1.0;
}
