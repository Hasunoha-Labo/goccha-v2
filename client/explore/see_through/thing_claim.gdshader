// The nearest faces of a thing claim the depth, so it does not show through itself. They claim it
// a hair behind themselves, as they are drawn next: moved straight away from the eye, not by
// writing a depth, which is one for a whole pixel and would let the edges behind bleed through.
shader_type spatial;
render_mode unshaded, depth_draw_always, cull_disabled;
#define HAIR 0.004
#include "res://explore/see_through/thing.gdshaderinc"

void fragment() {
	if ((!two_sided && !FRONT_FACING) || shows_nowhere(opacity())) {
		discard;
	}
	ALPHA = 0.0;
}
