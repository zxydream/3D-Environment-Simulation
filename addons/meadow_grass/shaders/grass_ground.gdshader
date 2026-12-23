// ============================================================================
//  草下地面：泥土 + 枯草层，颜色与草地噪声同步，草密处自动压暗，压痕处透亮
//  用在你的地形上即可（按世界坐标投影，不需要 UV）。
//  interaction_* 与 noise_map 由 GrassField3D.ground_material 自动写入。
// ============================================================================
shader_type spatial;

#include "grass_common.gdshaderinc"

uniform sampler2D soil_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable, hint_default_white;
uniform sampler2D soil_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float texture_scale = 0.62;
uniform float normal_depth = 1.0;
// 草根层：分辨率不足以画出的细密底草，用颜色补上，俯视和远看时不会露出大片泥土
uniform float undergrowth : hint_range(0.0, 1.0) = 0.8;

group_uniforms synced;
uniform float canopy_shade : hint_range(0.0, 1.0) = 0.5;   // 草层遮挡，随密度自动变化
uniform float undergrowth_near : hint_range(0.0, 1.0) = 0.45;  // 近处底草覆盖，草越稀补得越多
uniform vec3 undergrowth_color : source_color = vec3(0.21, 0.32, 0.085);
uniform vec3 canopy_color : source_color = vec3(0.36, 0.47, 0.15);   // 远处草面的平均颜色
uniform sampler2D noise_map : filter_linear_mipmap, repeat_enable, hint_default_white;
uniform float patch_scale = 0.11;
uniform float brightness = 1.0;
uniform float view_zoom = 1.0;
uniform sampler2D interaction_map : filter_linear, repeat_disable, hint_default_black;
uniform vec4 interaction_window = vec4(0.0, 0.0, 0.1, 0.1);
uniform sampler2D density_mask : filter_linear, repeat_disable, hint_default_white;  // 不长草的地方露出泥土
uniform sampler2D grow_map : filter_linear, repeat_disable, hint_default_white;  // G 通道：太陡、水里、石头上不长草，露出泥土
uniform vec4 grow_uv = vec4(1.0, 1.0, 0.0, 0.0);
uniform mat4 world_to_field;
uniform vec2 field_size = vec2(0.0);
uniform float grass_cover : hint_range(0.0, 1.0) = 1.0;    // 草的密度：越稀，露出的泥土越多

group_uniforms second_layer;  // 第二层地表（河滩、小路）：顶点色 R = 混合比例，G = 湿润（变暗），B = 在水下（湿但不反光）
uniform float layer_amount : hint_range(0.0, 1.0) = 0.0;
uniform sampler2D layer_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable, hint_default_white;
uniform sampler2D layer_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float layer_scale = 0.455;
uniform vec3 layer_tint : source_color = vec3(1.0);
uniform vec3 layer_color : source_color = vec3(0.80, 0.70, 0.50);   // 风格化时的颜色

group_uniforms stylized;      // 风格化画法，与草叶共用同一套配色
uniform int look = 0;         // 0 写实，1 卡通，2 低多边形
uniform vec3 color_root : source_color = vec3(0.10, 0.145, 0.045);
uniform vec3 color_mid : source_color = vec3(0.235, 0.355, 0.095);
uniform vec3 color_tip : source_color = vec3(0.47, 0.575, 0.205);
uniform vec3 soil_color : source_color = vec3(0.52, 0.41, 0.28);
uniform float tone_gradient = 1.0;
uniform float tone_patch = 0.35;
uniform float color_steps = 0.0;
uniform vec3 glow_color : source_color = vec3(0.3, 0.9, 1.0);
uniform float glow_touch = 0.0;

varying vec3 v_world;
varying vec3 v_normal;
varying vec2 v_field;

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_field = field_size.x > 0.0 ? (world_to_field * vec4(v_world, 1.0)).xz / field_size + 0.5 : vec2(0.5);
	v_normal = normalize(MODEL_NORMAL_MATRIX * NORMAL);
}

float grows_at(vec2 field_uv) {
	return smoothstep(0.15, 0.85, texture(grow_map, field_uv * grow_uv.xy + grow_uv.zw).g);
}

void fragment() {
	vec3 gn = normalize(v_normal);
	if (look > 0) {
		// ---- 卡通与低多边形：颜色直接取草根的颜色，草和地面连成一片 ----
		float dist = length(VERTEX) / view_zoom;
		float planted = smoothstep(0.05, 0.75, texture(density_mask, v_field).r) * grass_cover * smoothstep(0.55, 0.80, gn.y) * grows_at(v_field);
		float patch_a = textureLod(noise_map, v_world.xz * patch_scale, 0.0).b;
		float patch_b = textureLod(noise_map, v_world.zx * patch_scale * 2.63 + 0.31, 0.0).b;
		float offset = (patch_a * 0.65 + patch_b * 0.35 - 0.5) * tone_patch;
		float open = 0.0;
		vec2 iuv = interaction_uv(v_world.xz, interaction_window);
		if (all(greaterThan(iuv, vec2(0.0))) && all(lessThan(iuv, vec2(1.0)))) {
			vec4 touch = texture(interaction_map, iuv);
			open = max(length(touch.rg), touch.b);
		}
		// 近处是草根的颜色；远处草叶看不清了，过渡到整株草的平均颜色
		float t = mix(0.04, 0.55, smoothstep(3.0, 30.0, dist));
		float v = stylized_tone(t, offset, tone_gradient);
		vec3 green = stylized_ramp(band_tone(v, color_steps, fwidth(v)), to_linear(color_root, OUTPUT_IS_SRGB), to_linear(color_mid, OUTPUT_IS_SRGB), to_linear(color_tip, OUTPUT_IS_SRGB)) * brightness;
		float grain = textureLod(noise_map, v_world.xz * 0.9, 0.0).a;
		vec3 soil = to_linear(soil_color, OUTPUT_IS_SRGB) * mix(0.82, 1.12, band_tone(grain, 3.0, fwidth(grain)));
		// 草越稀越先从零星的斑块开始露土，而不是整体变淡
		float cover = smoothstep(0.0, 0.18, planted - (1.0 - planted) * grain * 0.9);
		vec3 surface = mix(soil, green, sat(cover));
		if (layer_amount > 0.0) {
			float beach = COLOR.r * layer_amount;
			surface = mix(surface, to_linear(layer_color, OUTPUT_IS_SRGB) * mix(0.90, 1.08, band_tone(grain, 3.0, fwidth(grain))), smoothstep(0.46, 0.54, beach));
			surface *= mix(1.0, 0.72, smoothstep(0.46, 0.54, COLOR.g * layer_amount));
		}
		ALBEDO = from_linear(surface, OUTPUT_IS_SRGB);
		vec3 normal = look == 2 ? normalize(cross(dFdx(VERTEX), dFdy(VERTEX)) + vec3(0.0, 0.0, 1e-9)) : normalize((VIEW_MATRIX * vec4(gn, 0.0)).xyz);
		normal *= dot(normal, VIEW) < 0.0 ? -1.0 : 1.0;
		if (look == 2) {
			// 地形起伏通常很缓，放大每个面的倾斜，折面才看得出来
			vec3 up = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
			normal = normalize(up + (normal - up) * 2.6);
		}
		NORMAL = normal;
		EMISSION = from_linear(to_linear(glow_color, OUTPUT_IS_SRGB) * (glow_touch * open * 0.12), OUTPUT_IS_SRGB);
		ROUGHNESS = 1.0;
		SPECULAR = 0.0;
	} else {
		// ---- 写实 ----
		vec2 uv = v_world.xz * texture_scale;
		vec3 albedo = texture(soil_albedo, uv).rgb;
		vec2 nm = texture(soil_normal, uv).xy * 2.0 - 1.0;
		vec3 bump = vec3(nm.x, 0.0, -nm.y);
		float steep = smoothstep(0.80, 0.55, gn.y);
		if (steep > 0.0) {
			// 陡坡 / 侧壁改用侧向投影，避免贴图被拉成条纹
			bool x_side = abs(gn.x) > abs(gn.z);
			vec2 suv = (x_side ? vec2(v_world.z, -v_world.y) : vec2(v_world.x, -v_world.y)) * texture_scale;
			vec2 dx = dFdx(v_world.xz) * texture_scale + dFdx(v_world.y) * texture_scale;
			vec2 dy = dFdy(v_world.xz) * texture_scale + dFdy(v_world.y) * texture_scale;
			albedo = mix(albedo, textureGrad(soil_albedo, suv, dx, dy).rgb, steep);
			vec2 sm = textureGrad(soil_normal, suv, dx, dy).xy * 2.0 - 1.0;
			bump = mix(bump, x_side ? vec3(0.0, sm.y, sm.x) : vec3(sm.x, sm.y, 0.0), steep);
		}
		albedo = to_linear(albedo, OUTPUT_IS_SRGB);
		float fbm = texture(noise_map, v_world.xz * patch_scale * 2.0).a;
		float patch_a = texture(noise_map, v_world.xz * patch_scale).b;

		float open = 0.0;
		vec2 iuv = interaction_uv(v_world.xz, interaction_window);
		if (all(greaterThan(iuv, vec2(0.0))) && all(lessThan(iuv, vec2(1.0)))) {
			open = length(texture(interaction_map, iuv).rg);
		}
		float dist = length(VERTEX) / view_zoom;
		float planted = smoothstep(0.05, 0.75, texture(density_mask, v_field).r) * grass_cover * grows_at(v_field);
		// 越远越看不到草缝深处，地面逐渐接近草面的平均亮度
		float shade = canopy_shade * planted * (1.0 - 0.6 * open) * mix(1.0, 0.45, smoothstep(3.0, 13.0, dist));

		float cover = undergrowth * mix(undergrowth_near, 1.0, smoothstep(1.5, 9.0, dist)) * (1.0 - 0.45 * open) * (1.0 - 0.85 * steep) * planted;
		float strands = dot(albedo, vec3(0.45, 0.45, 0.1));
		vec3 green = to_linear(undergrowth_color, OUTPUT_IS_SRGB) * brightness * (0.40 + 6.5 * strands) * mix(0.78, 1.22, patch_a);
		albedo = mix(albedo, green, sat(cover * mix(0.7, 1.15, fbm)));

		// 远到单根草已经看不清时，地面直接呈现草冠的平均颜色，草的淡出距离之外也不会露馅
		float far = smoothstep(12.0, 48.0, dist) * undergrowth * (1.0 - steep) * planted;
		albedo = mix(albedo, to_linear(canopy_color, OUTPUT_IS_SRGB) * brightness * mix(0.82, 1.18, patch_a) * mix(0.9, 1.1, fbm), far);
		shade *= 1.0 - far;

		float wet = 0.0;
		if (layer_amount > 0.0) {
			// 第二层地表：石头从泥土里一颗颗露出来，而不是整片淡入
			vec3 stones = to_linear(texture(layer_albedo, v_world.xz * layer_scale).rgb, OUTPUT_IS_SRGB) * to_linear(layer_tint, OUTPUT_IS_SRGB);
			float part = COLOR.r * layer_amount;
			float show = smoothstep(0.42, 0.58, part + (dot(stones, vec3(0.33)) - 0.24) * 3.6 * part * (1.0 - part));
			vec2 sn = texture(layer_normal, v_world.xz * layer_scale).xy * 2.0 - 1.0;
			albedo = mix(albedo, stones, show);
			bump = mix(bump, vec3(sn.x, 0.0, -sn.y), show);
			shade *= 1.0 - show;
			albedo *= mix(1.0, 0.52, COLOR.g * layer_amount);
			wet = COLOR.g * (1.0 - COLOR.b) * layer_amount;
		}

		vec3 n = normalize(gn + bump * normal_depth * (1.0 - far));
		NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
		ALBEDO = from_linear(albedo * (1.0 - shade * 0.25), OUTPUT_IS_SRGB);
		ROUGHNESS = mix(0.95, 0.38, wet);
		SPECULAR = mix(0.2, 0.45, wet);
		AO = 1.0 - shade;
		AO_LIGHT_AFFECT = 0.7;
	}
}
