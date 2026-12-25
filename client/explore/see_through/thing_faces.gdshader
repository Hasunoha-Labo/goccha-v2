// The faces of a thing that is seen through, at rest or on their way. A thing on its way is drawn
// twice: what is still to go of it, and over that what will stay. Together they show as much as
// shown() says. Lit as the StandardMaterial3D of the whole is, or it would darken as it begins to go.
shader_type spatial;
render_mode depth_draw_never, cull_disabled;
#include "res://explore/see_through/thing.gdshaderinc"
// Of the material of the whole.
uniform vec4 paint : source_color = vec4(1.0);
uniform bool by_vertex = true;
uniform float roughness = 1.0;
uniform float shine = 0.5;
uniform vec4 glow : source_color = vec4(0.0, 0.0, 0.0, 1.0);
uniform float glow_strength = 1.0;

/// The colour of the light now shown.
uniform vec3 tint = vec3(1.0);

/// Greys what is only remembered as memory.gdshader does. That one greys what the light has coloured
/// already, so the `light` still to come is reckoned in and taken off again.
vec3 greyed(vec3 colour, vec3 light) {
	return mix(colour, mix(dot(colour * light, vec3(0.2126, 0.7152, 0.0722)) / light, colour, 0.35), memory);
}

void fragment() {
	if (!two_sided && !FRONT_FACING) {
		discard;
	}
	vec3 colour;
	vec3 shines;
	if (own_look) {
		if (two_sided) {
			NORMAL = normalize(turned);
		}
		colour = painted(UV, UV2.x, OUTPUT_IS_SRGB);
		shines = tone * UV2.y;
	} else {
		shines = glow.rgb * glow_strength;
		colour = paint.rgb;
		if (by_vertex) {
			// The vertex colours of v1_look/blocks.gd are sRGB.
			colour *= OUTPUT_IS_SRGB ? COLOR.rgb : mix(pow((COLOR.rgb + 0.055) / 1.055, vec3(2.4)), COLOR.rgb / 12.92, lessThan(COLOR.rgb, vec3(0.04045)));
		}
	}
	ALBEDO = greyed(colour, tint);
	EMISSION = greyed(shines, vec3(1.0));
	ROUGHNESS = roughness;
	SPECULAR = shine;
	ALPHA = opacity() * kept();
}

float schlick_fresnel(float u) {
	float m = 1.0 - u;
	float m2 = m * m;
	return m2 * m2 * m;
}

// Match StandardMaterial3D (Burley diffuse) when !own_look and plant.gdshader / plant_fine.gdshader
// (default Lambert diffuse) when own_look, both with Schlick-GGX specular, in one shared shader.
void light() {
	float cNdotL = max(dot(NORMAL, LIGHT), 0.0);
	float cNdotV = max(dot(NORMAL, VIEW), 1e-4);
	vec3 H = normalize(VIEW + LIGHT);
	float cNdotH = clamp(dot(NORMAL, H), 0.0, 1.0);
	float cLdotH = clamp(dot(LIGHT, H), 0.0, 1.0);
	float diffuse_brdf_NL;
	if (own_look) {
		diffuse_brdf_NL = cNdotL * (1.0 / PI);
	} else {
		float fd90_minus_1 = 2.0 * cLdotH * cLdotH * ROUGHNESS - 0.5;
		float fdv = 1.0 + fd90_minus_1 * schlick_fresnel(cNdotV);
		float fdl = 1.0 + fd90_minus_1 * schlick_fresnel(cNdotL);
		diffuse_brdf_NL = (1.0 / PI) * fdv * fdl * cNdotL;
	}
	DIFFUSE_LIGHT += LIGHT_COLOR * diffuse_brdf_NL * ATTENUATION;
	if (ROUGHNESS > 0.0) {
		float alpha_ggx = ROUGHNESS * ROUGHNESS;
		float a = cNdotH * alpha_ggx;
		float k = alpha_ggx / (1.0 - cNdotH * cNdotH + a * a);
		float D = k * k * (1.0 / PI);
		float G = 0.5 / mix(2.0 * cNdotL * cNdotV, cNdotL + cNdotV, alpha_ggx);
		float f0 = 0.16 * shine * shine;
		float f90 = clamp(50.0 * f0, 0.0, 1.0);
		float F = f0 + (f90 - f0) * schlick_fresnel(cLdotH);
		SPECULAR_LIGHT += (cNdotL * D * F * G) * LIGHT_COLOR * ATTENUATION * SPECULAR_AMOUNT;
	}
}
