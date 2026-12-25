// How much of a thing is drawn while it comes, or, `retiring`, while it leaves. What comes and what
// leaves share out the pixels: at the same coverage each is drawn by exactly one of them.
uniform bool retiring = false;
uniform float coverage = 1.0;

// Interleaved gradient noise in both the camera and light rasters. The same
// threshold at every depth keeps stacked faces from filling the holes early.
bool dissolved(vec2 raster) {
	float rank = fract(52.982 * fract(dot(floor(raster), vec2(0.06711056, 0.00583715))));
	return (rank >= coverage) != retiring;
}
