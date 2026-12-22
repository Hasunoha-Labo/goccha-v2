// Laid over creatures and things: the dark of the floor they stand on, but for the share of
// their own light that `kept` leaves them.
shader_type spatial;
render_mode unshaded, shadows_disabled, depth_draw_never;
#include "res://explore/cave/cave.gdshaderinc"
uniform float kept;
varying vec3 world;

void vertex() {
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	ALBEDO = dark_colour;
	ALPHA = min(dark_over(world.xz).y, 1.0 - kept);
}
