// One mesh holds every wall of a piece of floor at its full height; which form of a cell a pass
// draws is read from the veil, so a wall that goes or comes back builds nothing.
// UV: the wall's cell. UV2.x: 1 for a face towards another wall, else 0. UV2.y: height of the
// ground under the wall.
// MELTING: the passes of upper parts that are seen through. SHADOW: the pass that only casts.
#include "res://explore/cave/cave.gdshaderinc"

uniform float jag;
uniform float low;
varying vec3 world;
varying flat float own;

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
	ivec2 cell = ivec2(UV + 0.5);
	own = gone(cell, 0.0);
	bool drawn = true;
	float height = VERTEX.y - UV2.y;
#ifdef MELTING
	// Seen through, a face towards the next wall would show; there the parts simply join.
	drawn = own > 0.0 && UV2.x < 0.5;
#endif
#if !defined(MELTING) && !defined(SHADOW)
	if (own > 0.0 && height > 0.0) {
		height *= low;
	}
#endif
	vec3 from = (MODEL_MATRIX * vec4(VERTEX.x, UV2.y + height, VERTEX.z, 1.0)).xyz;
	world = from + stray(from, height);
	// Every corner of what this pass does not draw falls on one point, which covers nothing.
	VERTEX = drawn ? (inverse(MODEL_MATRIX) * vec4(world, 1.0)).xyz : vec3(0.0);
}
