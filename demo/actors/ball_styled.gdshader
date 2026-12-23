// 小球的风格化版本：卡通两段明暗，或低多边形平面着色。参数名与 ball.gdshader 相同，可直接互换
shader_type spatial;

uniform vec3 color_a : source_color = vec3(0.78, 0.20, 0.10);
uniform vec3 color_b : source_color = vec3(0.84, 0.80, 0.72);
uniform bool flat_shaded = false;
uniform vec3 shadow_tint : source_color = vec3(0.42, 0.50, 0.66);
uniform vec3 emission : source_color = vec3(0.0);
uniform float vivid = 1.25;

varying vec3 v_local;

void vertex() {
	v_local = VERTEX;
}

void fragment() {
	vec3 p = normalize(v_local);
	vec3 n = NORMAL;
	if (flat_shaded) {
		n = normalize(cross(dFdx(VERTEX), dFdy(VERTEX)));
		n *= dot(n, VIEW) < 0.0 ? -1.0 : 1.0;
		// 条纹也按面取色，边界正好落在棱上
		vec3 f = normalize((inverse(MODEL_MATRIX) * INV_VIEW_MATRIX * vec4(n, 0.0)).xyz);
		p = f;
	}
	float band = abs(p.y);
	float w = flat_shaded ? 1e-4 : fwidth(band) * 0.8 + 1e-4;
	float stripe = smoothstep(0.30 - w, 0.30 + w, band) - smoothstep(0.80 - w, 0.80 + w, band);
	NORMAL = n;
	ALBEDO = mix(color_b, color_a, stripe) * vivid;
	EMISSION = emission * mix(0.25, 1.0, stripe);
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
	RIM = flat_shaded ? 0.0 : 0.25;
}

void light() {
	float ndl = dot(NORMAL, LIGHT);
	float lit = flat_shaded ? clamp((ndl + 0.15) / 1.15, 0.0, 1.0) : smoothstep(-0.02, 0.10, ndl);
	DIFFUSE_LIGHT += mix(shadow_tint * 0.6, vec3(1.0), lit * ATTENUATION) * LIGHT_COLOR / PI;
}
