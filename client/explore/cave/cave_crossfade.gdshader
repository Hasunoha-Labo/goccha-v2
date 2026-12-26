// Depth-driven translucent surroundings blend across a stepped passage (#291).
// Draws on CanvasLayer(layer = 0), strictly below HUD (layer = 1):
//   screen_tex = live new floor surroundings + native hero (exact lighting/tonemap)
//   TEXTURE    = live old floor surroundings + old-ground hero shadow (aligned 3D camera)
//   hero_tex   = transparent hero-only alpha mask keeping the hero whole and opaque
shader_type canvas_item;

uniform sampler2D screen_tex : hint_screen_texture, filter_nearest;
uniform sampler2D hero_tex : filter_nearest;
uniform float old_alpha : hint_range(0.0, 1.0) = 0.0;

void fragment() {
	vec3 new_with_hero = texture(screen_tex, SCREEN_UV).rgb;
	vec3 old_bg = texture(TEXTURE, UV).rgb;
	float hero_a = texture(hero_tex, UV).a;
	COLOR = vec4(mix(new_with_hero, old_bg, old_alpha * (1.0 - hero_a)), 1.0);
}
