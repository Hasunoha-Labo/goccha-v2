// A thing that is seen through gives back the depth it claimed.
shader_type spatial;
render_mode unshaded, depth_draw_always, depth_test_inverted, cull_disabled;
#define GIVE_BACK
#include "res://explore/see_through/thing.gdshaderinc"

void fragment() {
	if ((!two_sided && !FRONT_FACING) || shows_nowhere(shown(gone))) {
		discard;
	}
	DEPTH = given_back(shown(gone), FRAGCOORD, VERTEX, PROJECTION_MATRIX);
	ALPHA = 0.0;
}
