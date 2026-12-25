// The ground beside water, open where the water lies below it. Its verge is bare, wet earth.
shader_type spatial;
#include "res://explore/v1_look/land.gdshaderinc"
#include "res://explore/water/water.gdshaderinc"
#include "res://explore/dissolve.gdshaderinc"
varying vec3 world;

void vertex() {
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	lies = lies_of(CUSTOM0);
	within = within_of(CUSTOM0);
}

void fragment() {
	vec2 at = texel(world.xz);
	float away = shore_at(at) + 0.03 * (hash(ivec2(floor(at * 16.0))) - 0.5);
	if (away > 0.0 || dissolved(FRAGCOORD.xy)) {
		discard;
	}
	vec3 bare = texture(dirt, at / 12.0).rgb * vec3(0.84, 0.82, 0.78);
	ALBEDO = mix(dry_land(world, COLOR, UV.y), bare, smoothstep(-0.16, -0.10, away + 0.7 * edge_at(at)));
	ROUGHNESS = 0.95;
	SPECULAR = 0.28;
}
