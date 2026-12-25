shader_type spatial;

// Only the light's own raster runs this: the banks are never drawn. Grains of 1/32 m keep their
// place in the world, so walking or turning the camera moves none of them.
varying vec3 at;
varying flat float standing;

void vertex() {
	// Lower towards the end of which less is left, its foot where it was. The last of it is thin as
	// well, so that its shadow runs to a point.
	float left = mix(INSTANCE_CUSTOM.g, INSTANCE_CUSTOM.b, VERTEX.x + 0.5);
	VERTEX.y = (VERTEX.y + 0.5) * left - 0.5;
	VERTEX.z *= min(left * 2.0, 1.0);
	at = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	standing = INSTANCE_CUSTOM.r;
}

void fragment() {
	vec3 grain = floor(at * 32.0 + 0.01);
	if (fract(sin(dot(grain, vec3(12.9898, 78.233, 37.719))) * 43758.5453) >= standing) {
		discard;
	}
}
