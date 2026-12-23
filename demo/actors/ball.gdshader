// 演示用小球：双色条纹，滚动方向一眼可见
shader_type spatial;

uniform vec3 color_a : source_color = vec3(0.78, 0.20, 0.10);
uniform vec3 color_b : source_color = vec3(0.84, 0.80, 0.72);
uniform float roughness : hint_range(0.0, 1.0) = 0.32;

varying vec3 v_local;

void vertex() {
	v_local = normalize(VERTEX);
}

void fragment() {
	vec3 p = normalize(v_local);
	float band = abs(p.y);
	float w = fwidth(band) * 0.8;
	float stripe = smoothstep(0.30 - w, 0.30 + w, band) - smoothstep(0.80 - w, 0.80 + w, band);
	float seam = 1.0 - smoothstep(0.0, 0.012 + fwidth(p.x), abs(p.x)) * smoothstep(0.0, 0.012 + fwidth(p.z), abs(p.z));
	vec3 c = mix(color_b, color_a, stripe);
	ALBEDO = c * (1.0 - 0.45 * seam);
	ROUGHNESS = mix(roughness, 0.7, seam);
	SPECULAR = 0.5;
	CLEARCOAT = 0.35;
	CLEARCOAT_ROUGHNESS = 0.12;
}
