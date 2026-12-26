// The grey over what is only remembered. With OWN_LOOK defined it lies on a plant, and moves as that does.
// Overlay only fragments of remembered geometry that pass the scene depth test.
// Sample the opaque pass, so neighbouring overlays never compound the filter.
uniform sampler2D scene : hint_screen_texture, filter_linear, repeat_disable;
uniform float memory : hint_range(0.0, 1.0) = 1.0;
// Linear light. It has to stay darker than what it covers, so daylight.gd names it by the hour.
uniform vec3 dusk = vec3(0.105, 0.112, 0.158);

#ifdef OWN_LOOK
#include "res://plants/plant.gdshaderinc"
/// True when the faces of the plant are sheets, seen from both sides.
uniform bool two_sided = false;

void vertex() {
	VERTEX = placed(VERTEX, CUSTOM0, CUSTOM1, CUSTOM2, MODEL_MATRIX);
}
#endif

void fragment() {
	// What hangs over from the ground (vertex alpha 0) stays un-dimmed, as the ground does.
	if (COLOR.a < 0.5) {
		discard;
	}
#ifdef OWN_LOOK
	if (!two_sided && !FRONT_FACING) {
		discard;
	}
#endif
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
	ALBEDO = mix(mix(vec3(value), softened, 0.35), dusk, 0.53);
	ALPHA = memory;
}
