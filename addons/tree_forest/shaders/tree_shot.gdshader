// 给远景面片拍照用：把深浅、遮蔽、法线直接写成颜色。由 TreeImpostorBaker 使用
shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled;

uniform sampler2D leaf_map : filter_linear_mipmap, repeat_disable, hint_default_white;
uniform sampler2D twig_map : filter_linear_mipmap, repeat_disable, hint_default_black;
uniform sampler2D bark_map : filter_linear_mipmap, repeat_enable, hint_default_white;
uniform sampler2D noise_map : filter_linear_mipmap, repeat_enable, hint_default_white;
uniform bool is_leaf = false;
uniform bool solid = false;       // 低多边形：没有镂空
uniform float birch = 0.0;
uniform int mode = 0;             // 0 深浅、叶子、遮蔽，1 法线，2 只拍树枝：深浅、覆盖率

varying vec3 v_n;

vec3 to_linear(vec3 c) {
	return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), c));
}

void vertex() {
	v_n = NORMAL;
	if (is_leaf && mode == 2 && (solid || CUSTOM0.w > 0.40)) {
		VERTEX = CUSTOM0.xyz;      // 与 tree_leaves_core 相同：光枝只用四成的叶簇，换成细枝
	}
}

void fragment() {
	vec3 c;
	if (is_leaf && mode == 2) {
		if (texture(twig_map, UV).r < 0.28) {
			discard;
		}
		c = vec3(0.30, 1.0, 0.0);      // 与 tree_common 的 TWIG_TONE 相同
	} else if (is_leaf) {
		vec4 t = solid ? vec4(0.5, 0.5, 1.0, 1.0) : texture(leaf_map, UV);
		if (t.a < 0.5) {
			discard;
		}
		c = vec3(clamp(t.r * mix(0.75, 1.0, t.b) + (COLOR.a - 0.5) * 0.4, 0.0, 1.0), 1.0, COLOR.b);
	} else {
		vec4 t = texture(bark_map, UV);
		float tone = clamp(t.b * 0.75 + (t.a - 0.5) * 0.7 + 0.10, 0.0, 1.0);
		if (birch > 0.5) {
			float marks = texture(noise_map, UV * vec2(0.22, 1.9)).g * 0.6 + texture(noise_map, UV * vec2(0.5, 3.7) + 0.3).a * 0.4;
			tone = mix(0.92 + (t.a - 0.5) * 0.25, 0.04, clamp(smoothstep(0.66, 0.74, marks) + smoothstep(0.35, 0.05, COLOR.a) * 0.7, 0.0, 1.0));
		}
		c = vec3(tone, mode == 2 ? 1.0 : 0.0, COLOR.b);
	}
	if (mode == 1) {
		vec3 n = normalize(v_n);
		vec2 p = n.xz / (1.0 + max(n.y, -0.45)) / 1.8;        // 球极投影，见 tree_impostor_core
		c = vec3(clamp(p, -1.0, 1.0), 0.0) * 0.5 + 0.5;
	}
	ALBEDO = OUTPUT_IS_SRGB ? c : to_linear(c);
}
