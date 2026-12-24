// 风化的木料：顺着木纹的裂缝和深浅，每根颜色略有不同。UV 以米为单位，x 顺着木纹
shader_type spatial;

uniform sampler2D noise_map : filter_linear_mipmap_anisotropic, repeat_enable, hint_default_white;
uniform vec3 fresh : source_color = vec3(0.60, 0.46, 0.31);
uniform vec3 aged : source_color = vec3(0.46, 0.43, 0.39);

void fragment() {
	float grain = texture(noise_map, UV * vec2(0.22, 4.2)).a;
	float fine = texture(noise_map, UV * vec2(0.9, 17.0) + 0.4).a;
	float blotch = texture(noise_map, UV * vec2(0.35, 0.8) + 0.7).b;
	vec3 c = mix(fresh, aged, clamp(COLOR.r * 0.7 + blotch * 0.5, 0.0, 1.0)) * mix(0.72, 1.12, COLOR.g);
	float crack = smoothstep(0.34, 0.22, grain * 0.6 + fine * 0.4);
	c *= mix(0.62, 1.18, grain * 0.55 + fine * 0.45) * (1.0 - 0.65 * crack);
	c = mix(c, c * 0.72, COLOR.b);            // 端头颜色深
	ALBEDO = c;
	ROUGHNESS = 0.86;
	SPECULAR = 0.3;
	AO = 1.0 - 0.5 * crack;
	AO_LIGHT_AFFECT = 0.5;
}
