// One mesh holds every wall of a piece of floor at its full height; which form of a cell a pass
// draws is read from the veil, so a wall that goes or comes back builds nothing.
// UV: the wall's cell. UV2.x: 1 for a face towards another wall, 2 for what closes rock where it is
// cut, else 0. UV2.y: height of the ground under the wall. CUSTOM0: the cracks over the cell, from
// cave_cracks.gd.
// Below zero in CUSTOM0 is a piece that stands in place of the wall, from cave_set_in.gd: its
// middle is the cell's. -1 is the piece, -1.25 the wall that is left behind it, -2 what closes it
// where it is cut.
// COLOR: how light the stone is, on every corner of stone; the piece's own colour only at -1.
// MELTING: the passes of upper parts that are seen through. SHADOW: the pass that only casts.
#include "res://explore/cave/cave.gdshaderinc"

/// The walls are of rock, else of masonry.
uniform bool rock;
/// The faces bear the marks of a pick.
uniform bool picked;
uniform float jag;
uniform float low;
uniform float tall;
varying vec3 world;
varying flat float own;
varying flat vec2 middle;
varying flat vec4 cracks;
/// How far below the brim of the wall as this pass draws it [m].
varying float fall;
/// The piece's own colour, or how light the stone is.
varying vec3 paint;

/// How far the wall of `cell` is gone, or `other` where none stands.
float gone(ivec2 cell, float other) {
	if (any(lessThan(cell, ivec2(0))) || any(greaterThanEqual(cell, textureSize(veil, 0)))) {
		return other;
	}
	vec4 here = texelFetch(veil, cell, 0);
	return here.b > 0.5 ? here.g : other;
}

/// Where a corner strays to, from its place alone, so walls that meet stay joined. In integers,
/// so that cave_walls.gd stray() finds the very same place for the pointer.
vec3 stray(vec3 at, float height) {
	ivec3 q = ivec3(floor(at * 24.0 + 0.37));
	uint n = uint(q.x) * 73856093u ^ uint(q.y) * 19349663u ^ uint(q.z) * 83492791u;
	n = (n ^ (n >> 13u)) * 1274126177u;
	n ^= n >> 16u;
	vec3 toss = vec3(float(n & 1023u), float((n >> 10u) & 1023u), float((n >> 20u) & 1023u)) / 1023.0 - 0.5;
	return toss * jag * vec3(1.0, height > 0.1 ? 0.9 : 0.0, 1.0);
}

void vertex() {
	bool set_in = CUSTOM0.x < 0.0;
	ivec2 cell = set_in ? ivec2(floor(MODEL_MATRIX[3].xz)) : ivec2(UV + 0.5);
	own = gone(cell, 0.0);
	middle = vec2(cell) + 0.5;
	paint = COLOR.rgb;
	cracks = CUSTOM0;
	bool drawn = true;
	float height = VERTEX.y - UV2.y;
	float brim = tall;
#ifdef MELTING
	// Seen through, a face towards the next wall would show; there the parts simply join.
	drawn = own > 0.0 && UV2.x < 0.5;
#endif
#if !defined(MELTING) && !defined(SHADOW)
	float cut = tall * low;
	if (set_in && own > 0.0 && height > cut) {
		// Cut across, not pressed flat: what lies level goes, what stands ends there.
		drawn = abs(NORMAL.y) < 0.999;
		height = cut - (abs(NORMAL.y) < 0.001 ? 0.0 : 0.01);
	} else if (!set_in && own > 0.0) {
		// cave_walls.gd lowered() and stays().
		drawn = !rock || NORMAL.y < 0.5 || height < cut + 0.001;
		height = rock ? min(height, cut) : height > 0.0 ? height * low : height;
		// Apply cut to below-ground foot vertices too so `fall = brim - height` stays linear to the floor.
		brim = cut;
		if (rock && !picked) {
			// Beds that dip end in the far rim of the foot. In the shade of their depth the steps
			// between them would stand there as black specks.
			paint = mix(paint, vec3(1.0), own);
		}
	}
#endif
	bool lid = CUSTOM0.x < -1.5 || UV2.x > 1.5;
#if defined(MELTING) || defined(SHADOW)
	drawn = drawn && !lid;
#else
	drawn = drawn && (!lid || own > 0.0);
#endif
	fall = brim - height;
	vec3 from = (MODEL_MATRIX * vec4(VERTEX.x, UV2.y + height, VERTEX.z, 1.0)).xyz;
	world = set_in ? from : from + stray(from, height);
	// Every corner of what this pass does not draw falls on one point, which covers nothing.
	VERTEX = drawn ? (inverse(MODEL_MATRIX) * vec4(world, 1.0)).xyz : vec3(0.0);
}
