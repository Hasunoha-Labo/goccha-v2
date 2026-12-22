shader_type spatial;
render_mode unshaded, depth_draw_never, fog_disabled;

// Overlay only fragments of remembered geometry that pass the scene depth test.
// Sample the opaque pass, so neighbouring overlays never compound the filter.
uniform sampler2D scene : hint_screen_texture, filter_linear, repeat_disable;
uniform float memory : hint_range(0.0, 1.0) = 1.0;
// Linear light. It has to stay darker than what it covers, so daylight.gd names it by the hour.
uniform vec3 tone = vec3(0.14, 0.15, 0.21);

void fragment() {
	// Compatibility does not reliably supply screen mipmaps. Nine bilinear
	// taps approximate a five-pixel Gaussian in both directions.
	vec2 step_uv = vec2(1.33) / vec2(textureSize(scene, 0));
	vec3 softened = vec3(0.0);
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			float weight = (x == 0 ? 0.4 : 0.3) * (y == 0 ? 0.4 : 0.3);
			softened += weight * texture(scene, SCREEN_UV + vec2(float(x), float(y)) * step_uv).rgb;
		}
	}
	float value = dot(softened, vec3(0.2126, 0.7152, 0.0722));
	ALBEDO = mix(mix(vec3(value), softened, 0.35), tone, 0.53);
	ALPHA = memory;
}
