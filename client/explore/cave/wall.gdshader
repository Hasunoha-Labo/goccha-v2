// Walls that stand, and the foot of those that do not.
shader_type spatial;
#include "res://explore/cave/wall.gdshaderinc"
#include "res://explore/cave/wall_skin.gdshaderinc"

void fragment() {
	NORMAL = rock ? normalize(NORMAL) : flat_normal(VERTEX, VIEW);
	float dark = dark_on_wall(world.xz);
	vec3 outward = (INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz;
	vec3 stone = skin(world, outward) * (1.0 - dark);
	float left = crack_light(world, outward);
	ALBEDO = stone * left;
	EMISSION = dark_colour * dark + stone * shows_by_itself(left);
	ROUGHNESS = 0.95;
	SPECULAR = 0.25 * (1.0 - dark);
	if (rock && own > 0.0) {
		// The foot of a wall that is seen through takes the light like its top: a notch in its far
		// rim would else stand there as a dark speck.
		NORMAL = normalize(mix(NORMAL, (VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz, 0.8));
	}
}
