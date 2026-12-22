// The faces of a tree that is seen through, at rest or on their way. A tree on its way is drawn
// twice: what is still to go of it, and over that what will stay. Together they show as much as
// shown() says. Lit as StandardMaterial3D is, or a tree would darken as it begins to go.
shader_type spatial;
render_mode depth_draw_never, diffuse_burley, specular_schlick_ggx;
#include "res://explore/see_through/tree.gdshaderinc"
uniform bool leaving = false;

void fragment() {
	ALBEDO = tone;
	ALPHA = leaving ? (shown(gone) - rest) / (1.0 - rest) : rest;
}
