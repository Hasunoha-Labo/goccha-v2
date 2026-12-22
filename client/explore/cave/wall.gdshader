// Walls that stand, and the foot of those that do not.
shader_type spatial;
#include "res://explore/cave/wall.gdshaderinc"
#include "res://explore/cave/wall_skin.gdshaderinc"

void fragment() {
	NORMAL = flat_normal(VERTEX, VIEW);
	float dark = dark_on_wall(world.xz);
	ALBEDO = skin(world, (INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz) * (1.0 - dark);
	EMISSION = dark_colour * dark;
	ROUGHNESS = 0.95;
	SPECULAR = 0.25 * (1.0 - dark);
}
