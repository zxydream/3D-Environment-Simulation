// 远山：低处草坡，陡处岩石，高处积雪。下雪时雪线会降下来
shader_type spatial;

uniform sampler2D noise_map : filter_linear_mipmap, repeat_enable, hint_default_white;
uniform vec3 grass_color : source_color = vec3(0.30, 0.38, 0.15);
uniform vec3 forest_color : source_color = vec3(0.13, 0.19, 0.10);
uniform vec3 rock_color : source_color = vec3(0.42, 0.39, 0.36);
uniform float snow_line = 430.0;
uniform float snow_cover = 0.0;
uniform float wetness = 0.0;
uniform int look = 0;            // 0 写实，1 卡通

varying vec3 v_world;
varying vec3 v_normal;

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_normal = normalize(MODEL_NORMAL_MATRIX * NORMAL);
}

void fragment() {
	vec3 n = normalize(v_normal);
	float a = texture(noise_map, v_world.xz * 0.0021).a;
	float b = texture(noise_map, v_world.xz * 0.0093 + 0.3).a;
	float strata = texture(noise_map, vec2(v_world.x + v_world.z, v_world.y * 3.0) * 0.0035).a;
	// 用噪声给法线加上网格画不出的沟壑
	vec2 e = vec2(0.0016, 0.0);
	float h0 = texture(noise_map, v_world.xz * 0.0052).a;
	vec2 g = vec2(texture(noise_map, v_world.xz * 0.0052 + e.xy).a - h0, texture(noise_map, v_world.xz * 0.0052 + e.yx).a - h0);
	n = normalize(n - vec3(g.x, 0.0, g.y) * 3.2);
	float steep = smoothstep(0.86, 0.62, n.y + (b - 0.5) * 0.25);
	vec3 low = mix(grass_color, forest_color, smoothstep(0.42, 0.62, a * 0.6 + b * 0.4) * smoothstep(330.0, 180.0, v_world.y));
	vec3 rock = rock_color * mix(0.65, 1.25, strata);
	vec3 color = mix(low * mix(0.8, 1.2, b), rock, max(steep, smoothstep(230.0, 420.0, v_world.y + (a - 0.5) * 160.0)));
	color *= mix(1.0, 0.72, wetness);
	float line = mix(snow_line, -160.0, snow_cover);
	float snow = smoothstep(-70.0, 70.0, v_world.y - line + (a - 0.5) * 220.0 + (b - 0.5) * 120.0) * smoothstep(0.50, 0.74, n.y + (b - 0.5) * 0.3);
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	color = mix(color, vec3(0.90, 0.93, 0.97), snow);
#else
	color = mix(color, vec3(0.80, 0.85, 0.93), snow);
#endif
	if (look == 1) {
		vec3 flat_tone = mix(mix(grass_color * 1.25, forest_color * 1.5, step(0.52, a * 0.6 + b * 0.4) * step(v_world.y, 250.0)), rock_color * 1.15, smoothstep(0.45, 0.55, max(steep, smoothstep(230.0, 420.0, v_world.y))));
		color = mix(flat_tone, vec3(0.86, 0.91, 0.98), smoothstep(0.45, 0.55, snow));
		n = normalize(v_normal);
	}
	ALBEDO = color;
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
	ROUGHNESS = 0.95;
	SPECULAR = 0.15;
}
