// A thing on its way holds the depth it has not given back yet, also where one at rest stands
// before it and gave back all there was: or a ring behind both would come out before this one goes.
shader_type spatial;
render_mode unshaded, depth_draw_always, cull_disabled;
#define GIVE_BACK
#include "res://explore/see_through/thing.gdshaderinc"

void fragment() {
	if (!two_sided && !FRONT_FACING) {
		discard;
	}
	DEPTH = given_back(shown(gone), FRAGCOORD, VERTEX, PROJECTION_MATRIX);
	ALPHA = 0.0;
}
