// What everything that is drawn see-through shares; see_through.gd says in which order.

// What still shows of what has gone all the way, from how far off it is seen now: see_through.gd.
global uniform float see_through_rest;

/// How much shows of what has gone so far, from 0, whole, to 1.
float shown(float gone_here) {
	return mix(1.0, see_through_rest, smoothstep(0.05, 0.95, gone_here));
}

/// Whether so little of a face shows that nobody sees it. It then leaves no depth either, or the
/// engine would darken edges by what is not there.
bool shows_nowhere(float showing) {
	return showing < 0.004;
}

/// The depth the nearest faces claim: a hair behind themselves, as they are drawn next.
float claimed(float z) {
	return z - fwidth(z);
}

#ifdef GIVE_BACK
// After the faces are drawn, the depth they claimed moves back as they thin, at most to what is
// solid behind them. So a ring, a flash or dust drawn later comes out behind them as they do, and
// is all there once they rest.
uniform sampler2D solid : hint_depth_texture, filter_nearest, repeat_disable;
/// How far back the depth has moved once a thing is halfway to rest [m]. There is no end to it at
/// rest: from low down the floor behind it lies far behind it.
const float HALFWAY = 4.0;

/// The depth of what is solid at `at`, and as much further as it falls away within a pixel: the
/// picture holds one depth for all the samples of a pixel, and what is laid on a slanting face
/// has to pass at each of them. Of the two sides of a pixel the flatter one tells the slant, as
/// the other may lie past an edge.
float behind(ivec2 at) {
	float here = texelFetch(solid, at, 0).r;
	float back = here;
	for (int i = 0; i < 2; i++) {
		ivec2 way = i == 0 ? ivec2(1, 0) : ivec2(0, 1);
		float one = abs(texelFetch(solid, at + way, 0).r - here);
		float other = abs(texelFetch(solid, at - way, 0).r - here);
		back -= min(one, other);
	}
	return back;
}

/// The depth of a face at `vertex` [view space], of which `showing` still shows.
float given_back(float showing, vec4 coord, vec3 vertex, mat4 projection) {
	float left = smoothstep(see_through_rest, 0.95, showing);
	float push = HALFWAY * (1.0 - left) / max(left, 0.0001);
	vec4 here = projection * vec4(vertex, 1.0);
	vec4 there = projection * vec4(vertex * (1.0 + push / length(vertex)), 1.0);
	float back = claimed(coord.z) + (there.z / there.w - here.z / here.w) * 0.5;
	return max(back, behind(ivec2(coord.xy)));
}
#endif
