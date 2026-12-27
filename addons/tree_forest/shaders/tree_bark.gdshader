// 树皮：法线和沟壑来自一张可平铺贴图；白桦的横纹由噪声算出
shader_type spatial;
render_mode skip_vertex_transform, cull_back;
#include "tree_common.gdshaderinc"

uniform sampler2D bark_map : filter_linear_mipmap_anisotropic, repeat_enable, hint_default_white;   // RG 法线 B 沟壑 A 色调
uniform float birch = 0.0;
uniform int look = 0;          // 0 写实 1 卡通 2 低多边形
uniform vec3 shadow_tint : source_color = vec3(0.42, 0.50, 0.66);

varying vec4 v_rnd;
varying vec4 v_data;           // 遮蔽，粗细，近处细节，真实阴影比重
varying vec3 v_along;
varying float v_burn;

void vertex() {
	vec3 origin = MODEL_MATRIX[3].xyz;
	vec3 cam = MAIN_CAM_INV_VIEW_MATRIX[3].xyz;
	float dist = distance(cam, origin + MODEL_MATRIX[1].xyz * tree_height * 0.5);
	v_rnd = tree_random(origin);
	float foliage = tree_foliage(v_rnd, tree_bloom(v_rnd));
	float bare = 1.0 - smoothstep(0.5, 0.9, foliage);
	vec3 local = VERTEX;
	float thin = 0.0;          // 细到只剩一两个像素宽的程度
	if (bare > 0.0 || CUSTOM0.w > 0.5) {
		vec3 spoke = VERTEX - CUSTOM0.xyz;
		float pixel = 2.0 * (PROJECTION_MATRIX[3][3] > 0.5 ? 1.0 : dist) / (abs(PROJECTION_MATRIX[1][1]) * VIEWPORT_SIZE.y * length(MODEL_MATRIX[1].xyz));
		float across = max(length(spoke), 1e-4) / pixel;
		thin = bare * (1.0 - smoothstep(0.5, 1.3, across));
		if (CUSTOM0.w > 0.5) {
			// 藏在树冠里的小枝：有叶子时越远越细，直到消失。叶子落了就一直画，连着枝头的细枝才不会悬在半空；
			// 细于一个像素时加粗到一个像素，否则断成一截截
			float hidden = CUSTOM0.w > 1.5 ? 0.0 : 1.0 - smoothstep(lod_distance.x * 0.6, lod_distance.x * 0.97, dist);
			float shown = bare * (CUSTOM0.w > 1.5 ? step(lod_distance.y, dist) : 1.0);
			local = CUSTOM0.xyz + spoke * max(hidden, shown * max(1.0, 0.5 / across));
		}
	}
	vec3 world = (MODEL_MATRIX * vec4(local, 1.0)).xyz;
	vec2 bend = trunk_bend(origin, v_rnd, TIME);
	float h = max(CUSTOM0.y, 0.0) / tree_height;
	world += vec3(bend.x, -dot(bend, bend) * 0.5 / tree_height, bend.y) * h * h;
	world += limb_sway(COLOR.r, COLOR.g / 0.6, bend, TIME);
	v_burn = burn_age(origin) - max(CUSTOM0.y, 0.0) / tree_height * 5.0;
	v_data = vec4(mix(1.0, COLOR.b, 0.4 + 0.6 * foliage), COLOR.a, 1.0 - smoothstep(12.0, 26.0, dist), 1.0 - smoothstep(shadow_fade.x, shadow_fade.y, dist));
	NORMAL = normalize(mat3(VIEW_MATRIX) * mat3(MODEL_MATRIX) * NORMAL);
	if (thin > 0.0) {
		// 只有一两个像素宽的枝条，亮面和暗面会轮流落进像素，看着像一节节的虚线。改成整根朝着镜头，明暗就均匀了
		NORMAL = normalize(mix(NORMAL, normalize(vec3(0.0, 0.0, 1.0) + VIEW_MATRIX[1].xyz * 0.2), thin));
	}
	VERTEX = (VIEW_MATRIX * vec4(world, 1.0)).xyz;
}

void fragment() {
	vec4 tex = texture(bark_map, UV);
	float tone = sat(tex.b * 0.75 + (tex.a - 0.5) * 0.7 + 0.10);
	vec3 n = normalize(NORMAL);
	if (birch > 0.5) {
		float marks = texture(noise_map, UV * vec2(0.22, 1.9)).g * 0.6 + texture(noise_map, UV * vec2(0.5, 3.7) + 0.3).a * 0.4;
		float scar = smoothstep(0.66, 0.74, marks) + smoothstep(0.35, 0.05, v_data.y) * 0.7;
		tone = mix(0.92 + (tex.a - 0.5) * 0.25, 0.04, sat(scar));
	}
	if (look == 0 && v_data.z > 0.0) {
		// 用屏幕导数求切线，网格里不用存
		vec3 dx = dFdx(VERTEX);
		vec3 dy = dFdy(VERTEX);
		vec2 ux = dFdx(UV);
		vec2 uy = dFdy(UV);
		vec3 px = cross(dy, n);
		vec3 py = cross(n, dx);
		vec3 t = px * ux.x + py * uy.x;
		vec3 b = px * ux.y + py * uy.y;
		float m = inversesqrt(max(max(dot(t, t), dot(b, b)), 1e-12));
		n = normalize(n + (t * (tex.r * 2.0 - 1.0) - b * (tex.g * 2.0 - 1.0)) * m * v_data.z * (birch > 0.5 ? 0.25 : 1.0));
	} else if (look == 2) {
		n = normalize(cross(dFdy(VERTEX), dFdx(VERTEX)));
		tone = 0.55;
	}
	if (look == 1 && birch < 0.5) {
		tone = 0.45 + 0.35 * step(0.45, tex.b);
	}
	NORMAL = n;
	vec3 n_world = (INV_VIEW_MATRIX * vec4(n, 0.0)).xyz;
	vec3 c = to_linear(bark_color(0.0), OUTPUT_IS_SRGB);
	c = mix(c, to_linear(bark_color(1.0), OUTPUT_IS_SRGB), tone) * mix(0.85, 1.12, v_rnd.g) * brightness;
	c *= mix(1.0, 0.55, wetness);
	if (v_burn > 0.0) {
		c = mix(c, vec3(0.030, 0.026, 0.023) * (0.5 + tone), smoothstep(0.0, 6.0, v_burn));
		EMISSION = from_linear(ember_glow(v_burn, tex.a * 0.5 + (1.0 - tex.b) * 0.5), OUTPUT_IS_SRGB);
	}
	float snow = snow_on(n_world - vec3(0.0, 0.40, 0.0), v_data.x, tex.a);
	ALBEDO = from_linear(mix(c, snow_color(OUTPUT_IS_SRGB), snow), OUTPUT_IS_SRGB);
	ROUGHNESS = mix(mix(0.92, 0.45, wetness), 0.9, snow);
	SPECULAR = 0.3;
	AO = sat(v_data.x) * mix(0.55, 1.0, sat(tex.b * 1.6));
	AO_LIGHT_AFFECT = mix(0.55, 0.15, v_data.w);
}
