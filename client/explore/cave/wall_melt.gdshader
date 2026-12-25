// Upper parts of walls that are seen through, or on their way to or from it.
shader_type spatial;
render_mode depth_draw_never;
#define MELTING
#include "res://explore/cave/wall.gdshaderinc"
#include "res://explore/cave/wall_skin.gdshaderinc"
#include "res://explore/cave/wall_melt.gdshaderinc"

void fragment() {
	NORMAL = rock ? normalize(NORMAL) : flat_normal(VERTEX, VIEW);
	float dark = dark_on_wall(world.xz);
	vec3 outward = (INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz;
	vec3 stone = skin(world, outward) * (1.0 - dark);
	float left = crack_light(world, outward);
	ALBEDO = stone * left;
	EMISSION = dark_colour * dark + stone * shows_by_itself(left);
	ROUGHNESS = 0.95;
	SPECULAR = 0.25 * (1.0 - dark);
	ALPHA = upper(world.xz, own);
}
