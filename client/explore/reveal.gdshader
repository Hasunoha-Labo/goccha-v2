shader_type spatial;

// Interleaved gradient noise in both the camera and light rasters. The same
// threshold at every depth keeps stacked faces from filling the holes early.
uniform bool retiring = false;
uniform float coverage = 1.0;
uniform float roughness = 1.0;
uniform bool beacon = false;

void fragment() {
	float rank = fract(52.982 * fract(dot(floor(FRAGCOORD.xy), vec2(0.06711056, 0.00583715))));
	if ((rank >= coverage) != retiring) {
		discard;
	}
	ALBEDO = beacon ? vec3(0.969, 0.855, 0.580) : COLOR.rgb;
	EMISSION = beacon ? vec3(0.878, 0.686, 0.388) * 3.0 : vec3(0.0);
	ROUGHNESS = roughness;
}
