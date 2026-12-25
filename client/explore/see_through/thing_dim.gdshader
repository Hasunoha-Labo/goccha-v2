// The tone a thing that is only remembered fades towards. memory.gdshader lays it over the picture
// of the whole; over what is seen through it would dim what stands behind as well. So it is drawn
// under the faces, and they are drawn the thinner for it. It cannot be a light of the faces: the
// picture holds no light but its root, about, and there the two do not add up.
shader_type spatial;
render_mode unshaded, depth_draw_never, fog_disabled, cull_disabled;
#include "res://explore/see_through/thing.gdshaderinc"
uniform vec3 dusk;

void fragment() {
	if (!two_sided && !FRONT_FACING) {
		discard;
	}
	ALBEDO = dusk * DIM / (1.0 - (1.0 - DIM) * lift);
	// Tone and faces together hide as much of what stands behind as the faces of a thing in sight.
	ALPHA = 1.0 - (1.0 - opacity()) / (1.0 - opacity() * kept());
}
