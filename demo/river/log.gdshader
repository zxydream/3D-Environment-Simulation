// 漂浮的原木：树皮纵向裂纹 + 两端的年轮
shader_type spatial;

uniform sampler2D noise_map : filter_linear_mipmap, repeat_enable;
uniform float half_length = 0.4;
uniform vec3 bark : source_color = vec3(0.42, 0.32, 0.23);
uniform vec3 wood : source_color = vec3(0.70, 0.52, 0.32);

varying vec3 v_local;
varying vec3 v_side;

void vertex() {
	v_local = VERTEX;
	v_side = NORMAL;
}

void fragment() {
	if (abs(v_side.y) > 0.7) {
		float r = length(v_local.xz) * (1.0 + 0.10 * texture(noise_map, v_local.xz * 2.0).a);
		float ring = 0.5 + 0.5 * sin(r * 420.0);
		ALBEDO = wood * mix(0.72, 1.0, ring) * mix(1.0, 0.55, smoothstep(0.072, 0.085, r));
		ROUGHNESS = 0.8;
	} else {
		float a = atan(v_local.z, v_local.x) / 6.2831853;
		float n = texture(noise_map, vec2(a * 3.0, v_local.y * 0.55)).a * 0.6 + texture(noise_map, vec2(a * 9.0, v_local.y * 1.3 + 0.3)).a * 0.4;
		n = smoothstep(0.25, 0.75, n);
		ALBEDO = bark * mix(0.38, 1.35, n);
		ROUGHNESS = 0.9;
		AO = mix(0.5, 1.0, n);
		AO_LIGHT_AFFECT = 0.4;
	}
	SPECULAR = 0.25;
}
