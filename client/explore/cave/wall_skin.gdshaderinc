uniform sampler2D side_picture : source_color, filter_nearest, repeat_enable;
uniform sampler2D top_picture : source_color, filter_nearest, repeat_enable;
uniform sampler2D crack_picture : filter_nearest, repeat_disable;
uniform vec2 side_metres;
uniform vec2 top_metres;
uniform vec3 side_tint : source_color;
uniform vec3 top_tint : source_color;
uniform bool grey;
uniform float dark_from;
/// How much more of the light cracks take than their picture says: 1 is just that.
uniform float crack_depth;

/// tools/art/terrain/cracks.py: pixels in a metre, the size of one crack, and the share that is 1.
const float CELL = 32.0;
const vec2 CRACK = vec2(160.0, 67.0);
const float WHOLE = 160.0 / 255.0;
/// Of the stone's colour that a crack takes, this much shows by itself. Where no lamp falls the
/// tone mapping would else turn the crack to plain black: so it is as dark as a joint there.
const float SHADED = 0.4;
/// What rock shows of its colour by itself: so its beds and joints read where no lamp falls.
const float ROCK_SHOWS = 0.14;

/// What the cracks over this cell leave of the light. Each is drawn for the top of the wall, from
/// its far side to the brim, and the face below, so it goes on over the edge between them.
float crack_light(vec3 at, vec3 outward) {
	float light = 1.0;
	vec2 off = at.xz - middle;
	bool top = outward.y > 0.62 && fall < 0.05;
	for (int i = 0; i < 4; i++) {
		// cave_cracks.gd _packed()
		int code = int(cracks[i] + 0.5) - 1;
		if (code < 0) {
			break;
		}
		int side = (code >> 8) & 3;
		vec2 out_there = side == 0 ? vec2(0.0, -1.0) : side == 1 ? vec2(1.0, 0.0) : side == 2 ? vec2(0.0, 1.0) : vec2(-1.0, 0.0);
		float to_brim = dot(off, out_there);
		// Blocks stand back further than masonry does.
		if (!top && (to_brim < (rock && outward.y < 0.62 ? 0.05 : 0.3) || dot(outward.xz, out_there) < 0.7 && outward.y < 0.62)) {
			continue;
		}
		float along = dot(off, vec2(-out_there.y, out_there.x)) + float((code >> 10) - 2);
		vec2 on = vec2((((code >> 7) & 1) == 1 ? -along : along) * CELL + CRACK.x * 0.5,
				top ? (0.5 + to_brim) * CELL : CELL + fall * CELL);
		if (all(greaterThanEqual(on, vec2(0.0))) && all(lessThan(on, CRACK))) {
			vec2 from = vec2(float(code & 15), float((code >> 4) & 7)) * CRACK;
			float share = texelFetch(crack_picture, ivec2(from + on), 0).r / WHOLE;
			// Where two cross it is no darker than in the deeper one.
			light = share < light || light == 1.0 ? share : light;
		}
	}
	return light < 1.0 ? pow(light, crack_depth) : light;
}

float tossed(vec2 p) {
	return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453);
}

/// Strokes of a pick, slanting down in bands as high as an arm works, in the picture's pixels.
float pick(float along, float up) {
	vec2 p = floor(vec2(along, up) * 32.0);
	float column = floor(p.x / 29.0);
	float band = floor((p.y + 5.0 * floor(tossed(vec2(column, 5.0)) * 3.0)) / 13.0);
	float slant = tossed(vec2(band, column)) > 0.25 ? 0.34 : -0.34;
	float across = p.x + floor(p.y * slant);
	float stroke = floor(across / 6.0);
	float in_it = mod(across, 6.0);
	if (tossed(vec2(stroke, band)) < 0.45) {
		return 1.0;
	}
	return in_it < 2.0 ? 0.87 : in_it < 3.0 ? 1.07 : 1.0;
}

/// The wall's colour at a point of a face that looks towards `outward`.
vec3 skin(vec3 at, vec3 outward) {
	if (cracks.x < 0.0 && cracks.x > -1.1) {
		return carried(paint);
	}
	vec3 lean = abs(outward);
	bool top = lean.y > 0.62;
	vec2 on = top ? at.xz / top_metres : vec2(lean.x > lean.z ? at.z : at.x, -at.y) / side_metres;
	vec3 painted = top ? texture(top_picture, on).rgb : texture(side_picture, on).rgb;
	vec3 tint = top ? top_tint : side_tint;
	vec3 stone = grey ? tint * min(dot(painted, vec3(0.3, 0.59, 0.11)) * 1.9, 0.9) : painted * tint;
	return stone * paint * (picked && !top ? pick(lean.x > lean.z ? at.z : at.x, at.y) : 1.0);
}

/// A wall stays readable a little further into the dark than the floor.
float dark_on_wall(vec2 ground) {
	return smoothstep(dark_from, 1.0, dark_over(ground).x);
}

/// What shows of the stone without light, where cracks leave `left` of it.
float shows_by_itself(float left) {
	return max(1.0 - left, 0.0) * SHADED / crack_depth + (rock ? ROCK_SHOWS : 0.0);
}

vec3 flat_normal(vec3 at, vec3 to_eye) {
	vec3 face = normalize(cross(dFdx(at), dFdy(at)));
	return dot(face, to_eye) < 0.0 ? -face : face;
}
