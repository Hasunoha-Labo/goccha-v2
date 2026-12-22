// A tree that is seen through gives back the depth it claimed.
shader_type spatial;
render_mode unshaded, depth_draw_always, depth_test_inverted;
#define GIVE_BACK
#include "res://explore/see_through/tree.gdshaderinc"

void fragment() {
	DEPTH = given_back(shown(gone), FRAGCOORD, VERTEX, PROJECTION_MATRIX);
	ALPHA = 0.0;
}
