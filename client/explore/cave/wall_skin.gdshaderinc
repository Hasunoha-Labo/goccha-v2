uniform sampler2D side_picture : source_color, filter_nearest, repeat_enable;
uniform sampler2D top_picture : source_color, filter_nearest, repeat_enable;
uniform vec2 side_metres;
uniform vec2 top_metres;
uniform vec3 side_tint : source_color;
uniform vec3 top_tint : source_color;
uniform bool grey;
uniform float dark_from;

/// The wall's colour at a point of a face that looks towards `outward`.
vec3 skin(vec3 at, vec3 outward) {
	vec3 lean = abs(outward);
	bool top = lean.y > 0.62;
	vec2 along = vec2(lean.x > lean.z ? at.z : at.x, -at.y);
	vec3 painted = top ? texture(top_picture, at.xz / top_metres).rgb : texture(side_picture, along / side_metres).rgb;
	vec3 tint = top ? top_tint : side_tint;
	return grey ? tint * min(dot(painted, vec3(0.3, 0.59, 0.11)) * 1.9, 0.9) : painted * tint;
}

/// A wall stays readable a little further into the dark than the floor.
float dark_on_wall(vec2 ground) {
	return smoothstep(dark_from, 1.0, dark_over(ground).x);
}

vec3 flat_normal(vec3 at, vec3 to_eye) {
	vec3 face = normalize(cross(dFdx(at), dFdy(at)));
	return dot(face, to_eye) < 0.0 ? -face : face;
}
