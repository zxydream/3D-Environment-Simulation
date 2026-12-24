// 远处树下的暗影。太阳阴影只画到几十米，更远处用这个接上，树才不会像浮在地上
shader_type spatial;
render_mode skip_vertex_transform, blend_mix, depth_draw_never, unshaded, shadows_disabled, cull_disabled;

uniform vec2 shadow_fade = vec2(24.0, 30.0);
uniform float strength = 0.5;
uniform float leaf_amount = 1.0;
uniform float far = 300.0;

varying float v_dark;

void vertex() {
	vec3 world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float dist = distance(world, MAIN_CAM_INV_VIEW_MATRIX[3].xyz);
	v_dark = strength * smoothstep(shadow_fade.x, shadow_fade.y, dist) * (1.0 - smoothstep(far * 0.7, far, dist)) * mix(0.3, 1.0, leaf_amount);
	if (v_dark <= 0.0) {
		VERTEX = vec3(0.0, 0.0, 8.0);
	} else {
		// 沿视线挪近一点：画面位置不变，但不会被地面的小起伏挡住
		vec3 v = (VIEW_MATRIX * vec4(world, 1.0)).xyz;
		VERTEX = v * (1.0 - min(1.4 / max(length(v), 0.1), 0.2));
	}
	NORMAL = vec3(0.0, 0.0, 1.0);
}

void fragment() {
	float r = length(UV);
	ALBEDO = vec3(0.012, 0.018, 0.012);
	ALPHA = v_dark * smoothstep(1.0, 0.15, r);
	FOG = vec4(0.0);
}
