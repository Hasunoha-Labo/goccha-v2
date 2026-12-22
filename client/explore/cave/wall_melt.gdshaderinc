#include "res://explore/see_through/depth.gdshaderinc"

/// How much of the upper part shows at a point. It goes over the half cell on the low wall's own
/// side of a joint, so a wall that stays is never thinned and no border shows a step.
float upper(vec2 ground, float gone_here) {
	vec2 level = texture(veil, ground / vec2(textureSize(veil, 0))).gb;
	float between = level.x / max(level.y, 0.004);
	return shown(min(gone_here, 2.0 * between - gone_here));
}
