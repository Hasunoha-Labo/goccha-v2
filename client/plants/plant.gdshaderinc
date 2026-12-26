// What every finish of a plant shares: the bark and the wind.
// COLOR.rgb: the colour in sRGB. UV: the place in the bark in squares of it. UV2.x: which bark,
// below 0 for none; UV2.y: the light it gives. plants.gd writes them; the contract is the docstring
// of tools/art/plants.

uniform sampler2D bark : filter_nearest, repeat_disable;
uniform float even = 128.0;

/// 0 holds a plant still, as land that is only remembered has to be.
uniform float wind = 0.0;
uniform vec2 toward = vec2(1.0, 0.0);
/// The wind's own clock [s], driven by the view rather than real time.
global uniform float wind_time;

varying vec3 tone;

/// How strong the gust is that passes over a place, 0 between two of them: fronts some 20 m apart that
/// bend, cross the land with the wind at 3.2 m/s and are now strong, now hardly there. v1 ba6af630
/// environment_wind.gdshaderinc.
float gust_at(vec2 place) {
	float ahead = dot(place, toward) - wind_time * 3.2;
	float across = dot(place, vec2(-toward.y, toward.x));
	float front = sin(ahead * 0.31 + 1.7 * sin(across * 0.17 + wind_time * 0.21));
	float swell = sin(ahead * 0.12 + across * 0.07 + 0.8);
	return smoothstep(0.2, 0.95, front * 0.65 + swell * 0.35 + 0.15);
}

/// v1 ba6af630 vegetation_wind.gdshaderinc, without parting, and what lies on water wanders about its place. How far a
/// corner goes the mesh says (CUSTOM0, plants.gd): give.x the metres a strong gust bends it, half as much again at
/// the height of its waves, give.y how high it is above where the plant is held, give.z how far it wanders on water, give.w how far it rises.
vec3 blown(vec3 at, vec4 give, mat4 model) {
	vec2 place = (model * vec4(at, 1.0)).xz;
	float wave = (sin(dot(place, vec2(1.2, 0.58)) - wind_time * 2.15) + 0.35 * sin(dot(place, vec2(-0.72, 1.3)) - wind_time * 3.1)) / 1.35;
	float gust = gust_at(place);
	float shift = wind * give.x * (0.2 * wave + gust * (0.75 + 0.55 * wave));
	vec3 moved = vec3(toward.x * shift, -min(0.5 * shift * shift / max(give.y, 0.03), 0.7 * give.y), toward.y * shift);
	float east = 0.7 * sin(dot(place, vec2(1.9, -2.6)) + wind_time * 0.83) + 0.3 * sin(dot(place, vec2(4.3, 1.7)) - wind_time * 1.31);
	float south = 0.7 * sin(dot(place, vec2(2.4, 1.6)) - wind_time * 0.71) + 0.3 * sin(dot(place, vec2(-1.3, 4.7)) + wind_time * 1.13);
	float heave = 0.5 + 0.35 * sin(dot(place, vec2(3.1, 2.2)) - wind_time * 1.57) + 0.15 * sin(dot(place, vec2(-5.1, 3.7)) + wind_time * 2.3);
	vec3 wandered = wind * vec3(give.z * (0.6 * east + 0.7 * toward.x * gust), give.w * heave, give.z * (0.6 * south + 0.7 * toward.y * gust));
	return at + inverse(mat3(model)) * (moved + wandered);
}

/// Where the wind has a corner, by the numbers `give` that the look reads there. One made by a cut
/// (see_through/form.gd) stays on the straight edge it was cut from: `cut` is that edge from end to
/// end, and how far along it the corner is; `give` is then of its first end and `other` of the other.
/// No other corner has an edge, and a mesh that was never cut has neither: what the engine then puts
/// in their place is not zero but (0, 0, 0, 1).
vec3 placed(vec3 at, vec4 give, vec4 cut_edge, vec4 other, mat4 model) {
	if (cut_edge.xyz == vec3(0.0)) {
		return blown(at, give, model);
	}
	return mix(blown(at - cut_edge.w * cut_edge.xyz, give, model), blown(at + (1.0 - cut_edge.w) * cut_edge.xyz, other, model), cut_edge.w);
}

/// As StandardMaterial3D reads vertex colours that are sRGB: the renderer of this game wants them so.
vec3 read_tone(vec3 stored, bool output_is_srgb) {
	return output_is_srgb ? stored : mix(pow((stored + 0.055) / 1.055, vec3(2.4)), stored / 12.92, lessThan(stored, vec3(0.04045)));
}

/// How light the bark is at a place, 1 as it is without one.
float shade(vec2 at, float row) {
	if (row < -0.5) {
		return 1.0;
	}
	int size = textureSize(bark, 0).x;
	ivec2 pixel = clamp(ivec2(fract(at) * float(size)), ivec2(0), ivec2(size - 1));
	pixel.y = int(row + 0.5) * size + size - 1 - pixel.y;
	return texelFetch(bark, pixel, 0).r * 255.0 / even;
}

/// The colour with its bark. Bark finer than the screen's pixels would only shimmer.
vec3 painted(vec2 at, float row, bool output_is_srgb) {
	vec2 rate = fwidth(at) * float(textureSize(bark, 0).x);
	float light = shade(at, row);
	if (output_is_srgb) {
		light = pow(light, 1.0 / 2.2);
	}
	return tone * mix(light, 1.0, smoothstep(0.7, 1.6, max(rate.x, rate.y)));
}
