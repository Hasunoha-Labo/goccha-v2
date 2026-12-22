// Upper parts of walls that are seen through give back the depth they claimed.
shader_type spatial;
render_mode unshaded, depth_draw_always, depth_test_inverted;
#define MELTING
#define GIVE_BACK
#include "res://explore/cave/wall.gdshaderinc"
#include "res://explore/cave/wall_melt.gdshaderinc"

void fragment() {
	DEPTH = given_back(upper(world.xz, own), FRAGCOORD, VERTEX, PROJECTION_MATRIX);
	ALPHA = 0.0;
}
