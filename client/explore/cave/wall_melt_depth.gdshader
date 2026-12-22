// The nearest faces of upper parts that are seen through claim the depth, so no wall shows
// through itself.
shader_type spatial;
render_mode unshaded, depth_draw_always;
#define MELTING
#include "res://explore/cave/wall.gdshaderinc"
#include "res://explore/see_through/depth.gdshaderinc"

void fragment() {
	DEPTH = claimed(FRAGCOORD.z);
	ALPHA = 0.0;
}
