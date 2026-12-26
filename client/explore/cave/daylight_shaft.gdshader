// Soft shaft of daylight falling down into a cave's entry steps from above.
// Fades gently toward its edges (view-angle Fresnel) and both vertical ends so no polygon edge reads.
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, blend_add, shadows_disabled;

uniform vec3 tint : source_color = vec3(1.0, 0.94, 0.82);
uniform float strength = 0.14;

void fragment() {
	// UV.y = 0 at the cave floor end, 1 at the upper opening.
	float along = smoothstep(0.0, 0.28, UV.y) * (1.0 - smoothstep(0.68, 1.0, UV.y));
	float edge = pow(abs(dot(normalize(NORMAL), normalize(VIEW))), 1.7);
	float glow = along * edge * strength;
	ALBEDO = tint * glow;
	ALPHA = clamp(glow, 0.0, 1.0);
}
