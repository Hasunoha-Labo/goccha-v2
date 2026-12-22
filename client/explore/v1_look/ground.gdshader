// v1 ba6af630 assets/shaders/settlement_paths.gdshader and channel_water.gdshader.
// COLOR.rgba = road, dirt, rock, stone. UV = water, filtered road. Grass is the remainder.
shader_type spatial;

uniform sampler2D grass : source_color, filter_nearest, repeat_enable;
uniform sampler2D road : source_color, filter_nearest, repeat_enable;
uniform sampler2D dirt : source_color, filter_nearest, repeat_enable;
uniform sampler2D stone : source_color, filter_nearest, repeat_enable;
uniform sampler2D rock : source_color, filter_nearest, repeat_enable;
varying vec3 world;

void vertex() {
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

float glint(vec2 p) {
	return sin(p.y * 25.0 + sin(p.x * 5.8)) * sin(p.x * 7.2 - p.y * 3.0)
		+ 0.38 * sin(12.0 * p.x + 19.0 * p.y);
}

void fragment() {
	vec2 p = floor(world.xz * 32.0) / 32.0;
	float bend = sin(p.x * 4.1 + sin(p.y * 5.3)) + sin(p.y * 7.0 + p.x * 2.7);
	float edge = bend * 0.052 + sin(dot(p, vec2(23.0, 13.0))) * 0.029;
	vec3 soil = texture(dirt, p / 12.0).rgb;
	vec3 turf = texture(grass, p).rgb * (0.97 + 0.025 * bend + 0.045 * sin(p.x * 1.1 + sin(p.y * 1.6)));
	// Keep the verge below the paving threshold even at peak edge noise.
	float paving = UV.y + 0.2 * edge;
	vec3 path = mix(soil, texture(road, p).rgb, smoothstep(0.36, 0.54, paving));
	// A narrow dirt path and a road can each cover just 1/4 of their shared corners.
	float track = smoothstep(0.29, 0.405, COLOR.g + edge + min(COLOR.g, UV.y));
	vec3 land = mix(turf, path, max(track, smoothstep(0.35, 0.45, paving)));
	land = mix(land, texture(stone, p).rgb, smoothstep(0.33, 0.51, COLOR.a));
	vec3 face = normalize(cross(dFdx(world), dFdy(world)));
	vec2 rock_uv = world.xz + world.y * vec2(0.42, 0.87);
	vec3 slate = texture(rock, rock_uv / 12.0).rgb;
	float cliff = 1.0 - smoothstep(0.68, 0.91, abs(face.y));
	land = mix(land, slate, max(cliff, smoothstep(0.31, 0.60, COLOR.b + edge)));
	float channel = UV.x + edge;
	land = mix(land, soil * vec3(0.68, 0.73, 0.71), smoothstep(0.22, 0.42, channel));
	vec2 q = p + 0.085 * sin(p.yx * 2.9 + sin(p.xy * 2.1));
	float ripple = glint(q - vec2(TIME * 0.15, 0.0));
	float light = smoothstep(0.93, 1.38, ripple) * 0.22 + 0.015 * ripple;
	vec3 river = mix(vec3(0.18, 0.48, 0.44), vec3(0.10, 0.27, 0.34), smoothstep(0.38, 0.96, channel));
	float wet = smoothstep(0.37, 0.44, channel);
	ALBEDO = mix(land, river + vec3(0.45, 0.74, 0.79) * light, wet);
	ROUGHNESS = mix(0.95, 0.30, wet);
	SPECULAR = 0.28;
}
