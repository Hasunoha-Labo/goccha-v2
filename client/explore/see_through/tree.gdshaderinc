// What every pass of a tree that is seen through shares. All passes have to put a point in the
// very same place, or the tree shows through itself: whatever moves a tree belongs in here.
#include "res://explore/see_through/depth.gdshaderinc"

/// How far the whole tree has gone from whole, 0, to seen through, 1.
instance uniform float gone = 1.0;
varying vec3 tone;

void vertex() {
	// As StandardMaterial3D reads the vertex colours of v1_look/blocks.gd, which are sRGB.
	tone = COLOR.rgb;
	if (!OUTPUT_IS_SRGB) {
		tone = mix(pow((tone + 0.055) / 1.055, vec3(2.4)), tone / 12.92, lessThan(tone, vec3(0.04045)));
	}
#ifdef HAIR
	vec3 from_eye = VERTEX - inverse(MODELVIEW_MATRIX)[3].xyz;
	VERTEX += normalize(from_eye) * HAIR;
#endif
}
