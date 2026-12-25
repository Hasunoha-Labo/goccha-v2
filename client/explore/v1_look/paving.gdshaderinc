// How the cell drawn lies, as paving.gd tells it at each of its vertices in CUSTOM0, and where in
// that cell a pixel is. The last byte also says which corner a vertex is, from its second bit on.
varying vec4 lies;
varying vec2 within;

vec4 lies_of(vec4 told) {
	return vec4(floor(told.xyz * 255.0 + 0.5), float(int(told.w * 255.0 + 0.5) & 1));
}

vec2 within_of(vec4 told) {
	int corner = int(told.w * 255.0 + 0.5) >> 1;
	return corner == 4 ? vec2(0.5) : vec2(float(corner & 1), float(corner >> 1));
}

// The middle of the texel in the cell. A pixel on the cell's edge may belong to the next one by
// its place in the world.
vec2 texel_within() {
	return (clamp(floor(within * 32.0), 0.0, 31.0) + 0.5) / 32.0;
}

// How near `at` lies to the nearest of the cell's sides in `bits`, or 1.
float nearest(vec2 at, int bits) {
	vec4 to = vec4(at.x, 1.0 - at.x, at.y, 1.0 - at.y);
	float near = 1.0;
	for (int i = 0; i < 4; i++) {
		near = (bits >> i & 1) == 1 ? min(near, to[i]) : near;
	}
	return near;
}
