// 泥土剖面：按世界坐标投影，上深下浅的土层 + 草根
shader_type spatial;

uniform sampler2D soil_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D soil_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D noise_map : filter_linear_mipmap, repeat_enable;
uniform float texture_scale = 0.75;
uniform vec3 top_soil : source_color = vec3(0.50, 0.45, 0.40);
uniform vec3 sub_soil : source_color = vec3(0.84, 0.77, 0.67);
uniform float thickness = 0.85;
uniform float fill = 0.05;   // 背光面的补光，避免剖面死黑
uniform int look = 0;     // 0 写实，1 卡通，2 低多边形
uniform vec3 band_top : source_color = vec3(0.50, 0.38, 0.27);
uniform vec3 band_mid : source_color = vec3(0.62, 0.48, 0.34);
uniform vec3 band_low : source_color = vec3(0.70, 0.57, 0.43);

varying vec3 v_world;
varying vec3 v_normal;

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_normal = normalize(MODEL_NORMAL_MATRIX * NORMAL);
}

void fragment() {
	bool x_side = abs(v_normal.x) > abs(v_normal.z);
	if (look > 0) {
		// 三层纯色土壤，分界线略有起伏
		vec2 q = x_side ? vec2(v_world.z, -v_world.y) : vec2(v_world.x, -v_world.y);
		float w = look == 1 ? texture(noise_map, vec2(q.x * 0.11, 0.37)).a * 0.7 + texture(noise_map, vec2(q.x * 0.43, 0.71)).a * 0.3 - 0.5 : 0.0;
		float d = clamp(-v_world.y / thickness, 0.0, 1.0) + w * 0.34;
		float aa = fwidth(d);
		vec3 k = mix(band_top, band_mid, smoothstep(0.24 - aa, 0.24 + aa, d));
		k = mix(k, band_low, smoothstep(0.62 - aa, 0.62 + aa, d));
		if (look == 2) {
			vec3 f = normalize(cross(dFdx(VERTEX), dFdy(VERTEX)));
			NORMAL = f * (dot(f, VIEW) < 0.0 ? -1.0 : 1.0);
		}
		ALBEDO = k;
		ROUGHNESS = 1.0;
		SPECULAR = 0.0;
	} else {
	vec2 p = x_side ? vec2(v_world.z, -v_world.y) : vec2(v_world.x, -v_world.y);
	vec2 uv = p * texture_scale;
	vec3 tex = texture(soil_albedo, uv).rgb;
	vec3 nm = texture(soil_normal, uv).xyz * 2.0 - 1.0;
	float wave = texture(noise_map, vec2(p.x * 0.16, 0.37)).a * 0.7 + texture(noise_map, p * vec2(0.5, 1.6)).a * 0.3;
	float depth = clamp(-v_world.y / thickness, 0.0, 1.0);
	float layer = smoothstep(0.18, 0.62, depth + (wave - 0.5) * 0.45);
	float strata = sin((depth * 9.0 + wave * 3.0) * 3.1416) * 0.5 + 0.5;
	tex = mix(vec3(dot(tex, vec3(0.3, 0.55, 0.15))), tex, 0.72);    // 泥土偏灰，避免过于橙红
	vec3 c = tex * mix(top_soil, sub_soil, layer) * 2.0;
	c *= mix(1.0, 0.82 + 0.25 * strata, layer);
	vec3 tangent = x_side ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0);
	vec3 n = normalize(v_normal + tangent * nm.x * 0.9 + vec3(0.0, nm.y, 0.0) * 0.9);
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
	ALBEDO = c;
	EMISSION = c * fill;
	ROUGHNESS = 0.96;
	SPECULAR = 0.15;
	// 草檐下方与底部略暗
	AO = mix(0.45, 1.0, smoothstep(0.0, 0.16, depth)) * mix(1.0, 0.6, smoothstep(0.7, 1.0, depth));
	AO_LIGHT_AFFECT = 0.4;
	}
}
