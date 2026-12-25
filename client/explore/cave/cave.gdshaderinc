// One texel a cell, from cave_field.gd. Red: how lit. Green: how far the wall's upper part is
// gone. Blue: a wall stands here. Alpha: 0 for what nobody saw, 1 for the rest, a hair less for water.
uniform sampler2D veil : filter_linear, repeat_disable, hint_default_black;
// How much of the dark lies over each point of the walls and of the floor, from darkness.gdshader.
uniform sampler2D darkness : filter_linear, repeat_disable, hint_default_black;
uniform vec3 dark_colour : source_color;

/// How much of the dark lies over walls (x) and over the floor and what stands on it (y).
vec2 dark_over(vec2 ground) {
	return texture(darkness, ground / vec2(textureSize(veil, 0))).rg;
}

/// 1 where water stands: whole cells of it, whose edges are those of its channel.
float water_at(vec2 ground) {
	float known = texelFetch(veil, clamp(ivec2(floor(ground)), ivec2(0), textureSize(veil, 0) - 1), 0).a;
	return float(known > 0.99 && known < 0.998);
}

/// A colour that a mesh carries, which is in sRGB, as the renderer reckons with colours.
vec3 carried(vec3 colour) {
	return OUTPUT_IS_SRGB ? colour : mix(colour / 12.92, pow((colour + 0.055) / 1.055, vec3(2.4)), step(0.04045, colour));
}
