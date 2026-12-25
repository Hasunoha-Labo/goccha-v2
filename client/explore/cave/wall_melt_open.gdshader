// Upper parts of walls that are seen through give back the depth they claimed.
shader_type spatial;
render_mode unshaded, depth_draw_always, depth_test_inverted;
#define MELTING
#define GIVE_BACK
#include "res://explore/cave/wall.gdshaderinc"
#include "res://explore/cave/wall_melt.gdshaderinc"

void fragment() {
	float showing = upper(world.xz, own);
	if (shows_nowhere(showing)) {
		discard;
	}
	DEPTH = given_back(showing, FRAGCOORD, VERTEX, PROJECTION_MATRIX);
	ALPHA = 0.0;
}
