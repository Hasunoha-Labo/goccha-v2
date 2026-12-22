// One texel a cell, from cave_field.gd. Red: how lit. Green: how far the wall's upper part is
// gone. Blue: a wall stands here.
uniform sampler2D veil : filter_linear, repeat_disable, hint_default_black;
// How much of the dark lies over each point of the walls and of the floor, from darkness.gdshader.
uniform sampler2D darkness : filter_linear, repeat_disable, hint_default_black;
uniform vec3 dark_colour : source_color;

/// How much of the dark lies over walls (x) and over the floor and what stands on it (y).
vec2 dark_over(vec2 ground) {
	return texture(darkness, ground / vec2(textureSize(veil, 0))).rg;
}
