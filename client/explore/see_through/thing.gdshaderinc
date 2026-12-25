// What every pass of a standing thing that is seen through shares. All passes have to put a point
// in the very same place, or the thing shows through itself: whatever moves it belongs in here.
// Shared across standard materials, coarse plants and fine plants so thinning a plant compiles no
// shader variant of its own.
#include "res://explore/see_through/depth.gdshaderinc"
#include "res://plants/plant.gdshaderinc"

/// How far the whole thing has gone from whole, 0, to seen through, 1.
instance uniform float gone = 1.0;
/// How much of it is only remembered.
instance uniform float memory = 0.0;
/// Whether this draws what is still to go of a thing on its way, or what will stay.
uniform bool leaving = false;
/// By how much the exposure lifts what is laid over the picture, which is exposed already.
uniform float lift = 1.0;
/// True for a plant whose bark, colour and wind come from plant.gdshaderinc.
uniform bool own_look = false;
/// True when single-sheet faces are drawn from both sides (fine plants).
uniform bool two_sided = false;

varying vec3 turned;

/// How thickly the faces are drawn.
float opacity() {
	return leaving ? (shown(gone) - see_through_rest) / (1.0 - see_through_rest) : see_through_rest;
}

/// How far what is remembered fades towards its tone, as in memory.gdshader.
const float DIM = 0.53;

/// How much of the faces is left beside that tone.
float kept() {
	return mix(1.0, (1.0 - DIM) * lift, memory);
}

void vertex() {
	tone = vec3(0.0);
	turned = vec3(0.0, 1.0, 0.0);
	if (own_look) {
		tone = read_tone(COLOR.rgb, OUTPUT_IS_SRGB);
		turned = (MODELVIEW_MATRIX * vec4(NORMAL, 0.0)).xyz;
		// The wind dies down in what is only remembered.
		VERTEX = mix(placed(VERTEX, CUSTOM0, CUSTOM1, CUSTOM2, MODEL_MATRIX), VERTEX, memory);
	}
#ifdef HAIR
	vec3 from_eye = VERTEX - inverse(MODELVIEW_MATRIX)[3].xyz;
	VERTEX += normalize(from_eye) * HAIR;
#endif
}
