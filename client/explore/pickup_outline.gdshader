// v1 assets/shaders/pickup_outline.gdshader (ba6af630): around the silhouettes in the mask, a
// warm pale gold rim `radius` pixels wide and a one-pixel dark edge outside it, the rim pale
// where the item is out of the hand's reach. Drawn in the
// scene over the land and under the panels, and only where nothing stands in front: a mask
// pixel counts where the scene there is no nearer than its item's nearest point, and a rim
// pixel shows where the scene is no nearer either, so roofs, walls and people cut the rim.
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, depth_test_disabled, cull_disabled, shadows_disabled, fog_disabled;

// Item numbers 1..215 as three digits 0..5, evenly spaced over each colour channel; transparent
// where no item is.
uniform sampler2D mask : filter_nearest, repeat_disable;
uniform sampler2D depth_texture : hint_depth_texture, filter_nearest, repeat_disable;
// Each item's nearest view depth in metres, by number.
uniform float nearest[216];
// 1 for the items the hand reaches now, by number.
uniform float at_hand[216];
uniform float radius = 2.0;
uniform float slack = 0.05;
// v1 drew gold (255, 236, 148) and edge (41, 23, 10) after tonemapping. This pass is drawn
// before it, so these are the linear inputs that explore.gd's AgX settings (exposure 1.14,
// contrast 1.3, white 8) turn into the nearest it reaches: (228, 216, 137) and (39, 22, 0),
// measured on the offscreen capture. Change them with those settings.
uniform vec3 gold = vec3(1.22, 1.11, 0.0);
uniform vec3 pale = vec3(0.85, 1.05, 1.25);
uniform vec3 edge = vec3(0.18, 0.135, 0.05);

void vertex() {
	POSITION = vec4(VERTEX.xy, 0.0, 1.0);
}

int item(vec2 uv) {
	vec4 m = texture(mask, uv);
	if (m.a < 0.5) {
		return 0;
	}
	return int(round(m.r * 5.0)) + 6 * (int(round(m.g * 5.0)) + 6 * int(round(m.b * 5.0)));
}

float scene(vec2 uv, mat4 inverse_projection) {
	float d = texture(depth_texture, uv).r;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec3 ndc = vec3(uv, d) * 2.0 - 1.0;
#else
	vec3 ndc = vec3(uv * 2.0 - 1.0, d);
#endif
	vec4 view = inverse_projection * vec4(ndc, 1.0);
	return -view.z / view.w;
}

void fragment() {
	if (item(SCREEN_UV) != 0) {
		discard;
	}
	vec2 px = 1.0 / VIEWPORT_SIZE;
	float here = scene(SCREEN_UV, INV_PROJECTION_MATRIX);
	float rim = 0.0;
	float border = 0.0;
	float reached = 0.0;
	for (int i = 0; i < 16; i++) {
		float angle = float(i) * TAU / 16.0;
		vec2 direction = vec2(cos(angle), sin(angle)) * px;
		vec2 near_uv = SCREEN_UV + direction * radius;
		vec2 far_uv = SCREEN_UV + direction * (radius + 1.0);
		int a = item(near_uv);
		if (a != 0 && scene(near_uv, INV_PROJECTION_MATRIX) >= nearest[a] - slack && here >= nearest[a] - slack) {
			rim = 1.0;
			reached = max(reached, at_hand[a]);
		}
		int b = item(far_uv);
		if (b != 0 && scene(far_uv, INV_PROJECTION_MATRIX) >= nearest[b] - slack && here >= nearest[b] - slack) {
			border = 1.0;
		}
	}
	float cover = max(rim, border);
	if (cover <= 0.0) {
		discard;
	}
	ALBEDO = mix(edge, mix(pale, gold, reached), rim);
	ALPHA = cover;
}
