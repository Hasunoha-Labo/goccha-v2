// Water that lies as a film on the floor below ground: a shine on the stone, under the same dark.
shader_type spatial;
render_mode depth_draw_never, shadows_disabled;
#include "res://explore/cave/cave.gdshaderinc"

uniform float rough;
uniform float film;
varying vec3 world;

void vertex() {
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float dark = dark_over(world.xz).y;
	ALBEDO = carried(COLOR.rgb);
	ROUGHNESS = rough;
	SPECULAR = 0.35;
	ALPHA = film * (1.0 - dark);
}
