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
uniform sampler2D grow_map : filter_linear, repeat_disable, hint_default_white;  // G 通道：太陡、水里、石头上不长草，露出泥土；B 通道：头顶没有遮挡，超过 1 的部分是树下的落叶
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

group_uniforms weather;       // 由天气插件写入，见 GrassField3D._on_weather
uniform float wetness : hint_range(0.0, 1.0) = 0.0;
uniform float puddles : hint_range(0.0, 1.0) = 0.0;
uniform float rain : hint_range(0.0, 1.0) = 0.0;
uniform float snow_cover : hint_range(0.0, 1.0) = 0.0;

group_uniforms season;        // 由 GrassField3D 写入
uniform float litter : hint_range(0.0, 1.0) = 0.0;       // 树下铺了多少落叶
uniform vec3 litter_a : source_color = vec3(0.78, 0.47, 0.10);
uniform vec3 litter_b : source_color = vec3(0.62, 0.17, 0.06);

varying vec3 v_world;
varying vec3 v_normal;
varying vec2 v_field;
varying vec2 v_lit;      // 只在 fragment 里写：影子变淡多少，正对时的反射率

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_field = field_size.x > 0.0 ? (world_to_field * vec4(v_world, 1.0)).xz / field_size + 0.5 : vec2(0.5);
	v_normal = normalize(MODEL_NORMAL_MATRIX * NORMAL);
}

// 该处能不能长草。草地范围以外的地形当作都长着草，远看连成一片
float grows_at(vec2 field_uv) {
	vec2 off = abs(field_uv - 0.5);
	float inside = 1.0 - smoothstep(0.49, 0.50, max(off.x, off.y));
	return mix(1.0, smoothstep(0.15, 0.85, texture(grow_map, field_uv * grow_uv.xy + grow_uv.zw).g), inside);
}

// 该处能不能淋到雨雪：屋檐下、桥底下是 0
float open_sky(vec2 field_uv) {
	vec2 off = abs(field_uv - 0.5);
	return max(smoothstep(0.35, 0.75, texture(grow_map, field_uv * grow_uv.xy + grow_uv.zw).b), step(0.5, max(off.x, off.y)));
}

// 一片片落叶：每个小格子里最多一片，两层错开叠在一起。返回颜色和有没有叶子。
// blur 是一个像素有多宽（米），比叶子还宽时过渡到平均颜色，远看不会闪
vec4 fallen_leaves(vec2 p, float cover, float blur) {
	vec3 a = to_linear(litter_a, OUTPUT_IS_SRGB);
	vec3 b = to_linear(litter_b, OUTPUT_IS_SRGB);
	vec4 far = vec4(mix(a, b, 0.5) * 0.8, cover * 0.62);
	float near = 1.0 - smoothstep(0.02, 0.07, blur);
	if (near <= 0.0) {
		return far;
	}
	vec4 leaf = vec4(0.0);
	for (int i = 0; i < 2; i++) {
		vec2 q = (i == 0 ? p : mat2(vec2(0.77, 0.64), vec2(-0.64, 0.77)) * p + 3.7) * 9.0;
		vec2 cell = floor(q);
		vec3 h = hash_u3(uvec3(ivec3(ivec2(cell) + 100000, i)));
		vec2 at = q - cell - 0.5 - (h.xy - 0.5) * 0.35;
		float turn = h.x * 40.0;
		at = vec2(at.x * cos(turn) + at.y * sin(turn), at.y * cos(turn) - at.x * sin(turn));
		float edge = length(at * vec2(1.0, 1.8)) + abs(at.x) * 0.25;
		float on = step(h.z, cover) * smoothstep(0.46, 0.40 - blur * 6.0, edge);
		leaf.rgb = mix(leaf.rgb, mix(a, b, fract(h.z * 17.0)) * mix(0.55, 1.1, h.y) * (1.0 - 0.35 * smoothstep(0.05, 0.0, abs(at.y))), on);
		leaf.a = max(leaf.a, on);
	}
	return mix(far, vec4(leaf.a > 0.0 ? leaf.rgb / max(leaf.a, 0.3) * min(leaf.a, 1.0) : far.rgb, leaf.a), near);
}

// 该处的积雪：平缓的地方先白，陡坡上存不住
float snow_at(float noise, float up, float cover) {
	return smoothstep(0.0, 0.22, cover * 1.25 - (1.0 - noise) * 0.95 * (1.0 - cover * 0.6)) * smoothstep(0.45, 0.80, up) * step(0.001, cover);
}

// 雪先积在哪里：近处看细节，远处只看大块的疏密。只用一种大小的噪声，远看会露出整齐的重复
float drifts(vec2 p, float detail, float dist) {
	float big = texture(noise_map, p * 0.0137 + 0.13).a * 0.55 + texture(noise_map, p.yx * 0.0431 + 0.57).a * 0.45;
	return sat(mix(detail, 0.5, smoothstep(8.0, 70.0, dist)) * 0.5 + (big - 0.5) * 0.9 + 0.25);
}

// 几乎贴着地面看过去时，看到的是一层层草尖，影子落在草缝里，被挡住大半。
// 不这样处理，远处的树影会被压成几条锯齿状的黑带
float shadow_lift(vec3 n, vec3 view, mat4 to_world, float dist) {
	float facing = dot(n, (to_world * vec4(view, 0.0)).xyz);
	return 0.85 * smoothstep(0.12, 0.03, facing) * smoothstep(5.0, 16.0, dist);
}

// 草烧过以后的地面：先是一层黑灰，里面有几点余烬，冷了以后泛白
// 两层方向、大小都不同的噪声叠在一起，看不出贴图在重复
float ash_grain(vec2 p, float strands) {
	float a = texture(noise_map, mat2(vec2(0.80, 0.60), vec2(-0.60, 0.80)) * p * 0.17).a;
	float b = texture(noise_map, mat2(vec2(0.28, 0.96), vec2(-0.96, 0.28)) * p * 0.61 + 0.4).a;
	return sat(a * 0.62 + b * 0.38 + strands);
}

vec3 ash_color(float grain, float age) {
	return mix(vec3(0.016, 0.014, 0.012), vec3(0.050, 0.047, 0.044), smoothstep(0.38, 0.95, grain) * smoothstep(3.0, 13.0, age));
}

vec3 embers(float grain, float age) {
	return vec3(2.2, 0.42, 0.04) * (smoothstep(0.62, 0.86, grain) * exp(-max(age, 0.0) * 0.42) * step(0.0, age));
}

void fragment() {
	vec3 gn = normalize(v_normal);
	vec2 heat = vec2(-1000.0, 0.0);
	float charred = 0.0;
	if (heat_window.z > 0.0) {
		vec4 w = textureLod(noise_map, v_world.xz * 0.31, 0.0);
		heat = heat_at(v_world.xz, w.ga - 0.5);
		charred = smoothstep(-0.3, 1.0, heat.x) * smoothstep(0.35, 0.6, gn.y);
	}
	float snow_here = snow_cover * (1.0 - heat.y);
	if (look > 0) {
		// ---- 卡通与低多边形：颜色直接取草根的颜色，草和地面连成一片 ----
		float dist = length(VERTEX) / view_zoom;
		float planted = smoothstep(0.05, 0.75, texture(density_mask, v_field).r) * grass_cover * smoothstep(0.55, 0.80, gn.y) * grows_at(v_field);
		float burnt = charred * smoothstep(0.02, 0.25, planted);
		planted *= 1.0 - burnt;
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
		vec3 glow = vec3(0.0);
		if (burnt > 0.0) {
			float ash = ash_grain(v_world.xz, 0.0);
			surface = mix(surface, ash_color(ash, heat.x) * 1.6, burnt);
			glow = embers(ash, heat.x) * burnt;
		}
		if (litter > 0.0) {
			float under = sat(texture(grow_map, v_field * grow_uv.xy + grow_uv.zw).b - 1.0) * (1.0 - COLOR.r * layer_amount) * (1.0 - burnt);
			if (under > 0.0) {
				vec4 leaf = fallen_leaves(v_world.xz, under * litter, length(fwidth(v_world.xz)));
				surface = mix(surface, leaf.rgb, leaf.a);
			}
		}
		if (wetness + snow_cover > 0.0) {
			float open_air = open_sky(v_field);
			surface *= mix(1.0, 0.74, wetness * open_air);
			surface = mix(surface, vec3(0.82, 0.88, 0.97), snow_at(drifts(v_world.xz, grain, dist), gn.y, snow_here) * (1.0 - COLOR.b * layer_amount) * open_air);
		}
		ALBEDO = from_linear(surface, OUTPUT_IS_SRGB);
		vec3 normal = look == 2 ? normalize(cross(dFdx(VERTEX), dFdy(VERTEX)) + vec3(0.0, 0.0, 1e-9)) : normalize((VIEW_MATRIX * vec4(gn, 0.0)).xyz);
		normal *= dot(normal, VIEW) < 0.0 ? -1.0 : 1.0;
		v_lit = vec2(shadow_lift(gn, VIEW, INV_VIEW_MATRIX, dist), 0.0);
		if (look == 2) {
			// 地形起伏通常很缓，放大每个面的倾斜，折面才看得出来
			vec3 up = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
			normal = normalize(up + (normal - up) * 2.6);
		}
		NORMAL = normal;
		EMISSION = from_linear(to_linear(glow_color, OUTPUT_IS_SRGB) * (glow_touch * open * 0.12) + glow, OUTPUT_IS_SRGB);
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
		float burnt = charred * smoothstep(0.02, 0.25, planted);
		planted *= 1.0 - burnt;
		// 越远越看不到草缝深处，地面逐渐接近草面的平均亮度
		float shade = canopy_shade * planted * (1.0 - 0.6 * open) * mix(1.0, 0.45, smoothstep(3.0, 13.0, dist));

		float cover = undergrowth * mix(undergrowth_near, 1.0, smoothstep(1.5, 9.0, dist)) * (1.0 - 0.45 * open) * (1.0 - 0.85 * steep) * planted;
		float strands = dot(albedo, vec3(0.45, 0.45, 0.1));
		vec3 green = to_linear(undergrowth_color, OUTPUT_IS_SRGB) * brightness * (0.40 + 6.5 * strands) * mix(0.78, 1.22, patch_a);
		albedo = mix(albedo, green, sat(cover * mix(0.7, 1.15, fbm)));

		// 远到单根草已经看不清时，地面直接呈现草冠的平均颜色，草的淡出距离之外也不会露馅
		float far = smoothstep(12.0, 48.0, dist) * undergrowth * (1.0 - steep) * planted;
		float tuft = texture(noise_map, v_world.xz * 0.83 + 0.2).a;
		albedo = mix(albedo, to_linear(canopy_color, OUTPUT_IS_SRGB) * brightness * mix(0.82, 1.18, patch_a) * mix(0.9, 1.1, fbm) * mix(0.70, 1.30, tuft), far);
		shade *= 1.0 - far;
		if (burnt > 0.0) {
			float grain = ash_grain(v_world.xz, (strands - 0.25) * 0.5);
			albedo = mix(albedo, ash_color(grain, heat.x), burnt * mix(0.80, 1.0, fbm));
			EMISSION = from_linear(embers(grain, heat.x) * burnt, OUTPUT_IS_SRGB);
		}

		if (litter > 0.0) {
			float under = sat(texture(grow_map, v_field * grow_uv.xy + grow_uv.zw).b - 1.0) * (1.0 - burnt);
			if (under > 0.0) {
				vec4 leaf = fallen_leaves(v_world.xz, under * litter, length(fwidth(v_world.xz)));
				albedo = mix(albedo, leaf.rgb, leaf.a);
				shade *= 1.0 - 0.5 * leaf.a;
			}
		}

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

		// ---- 天气：湿土发暗发亮，低洼处积水，雪盖住一切 ----
		float rough = mix(0.95, 0.38, wet);
		float shine = mix(0.2, 0.45, wet);
		float bumpy = normal_depth * (1.0 - far);
		vec2 ripple = vec2(0.0);
		float exposed = (1.0 - COLOR.b * layer_amount) * (wetness + snow_cover > 0.0 ? open_sky(v_field) : 1.0);     // 河面以下、屋檐下不受影响
		if (wetness > 0.0) {
			float soak = wetness * exposed;
			albedo *= mix(vec3(1.0), vec3(0.52, 0.53, 0.55), soak * (1.0 - wet * 0.7));
			rough = mix(rough, 0.46, soak * (1.0 - far));
			shine = mix(shine, 0.45, soak);
			float low = texture(noise_map, v_world.xz * 0.17 + 0.37).a * 0.65 + (1.0 - strands * 2.0) * 0.22 + fbm * 0.13;
			float pool = smoothstep(0.0, 0.07, puddles * 0.50 - low + 0.06) * smoothstep(0.93, 0.988, gn.y) * (1.0 - 0.7 * planted) * (1.0 - far) * exposed;
			if (pool > 0.0) {
				albedo *= mix(1.0, 0.45, pool);
				rough = mix(rough, 0.05, pool);
				shine = mix(shine, 0.5, pool);
				bumpy *= 1.0 - pool;
				if (rain > 0.0 && dist < 14.0) {
					ripple = rain_rings(v_world.xz, TIME, rain) * (pool * 0.55 * smoothstep(14.0, 6.0, dist));
				}
			}
		}
		if (snow_cover > 0.0) {
			// 雪化开的地方，泥土是湿的
			float thaw = heat.y * snow_cover * exposed;
			albedo *= 1.0 - 0.42 * thaw;
			rough = mix(rough, 0.45, thaw * 0.8);
			float snow = snow_at(drifts(v_world.xz, fbm * 0.6 + strands * 0.8, dist), gn.y + bump.y, snow_here) * exposed;
			albedo = mix(albedo, vec3(0.80, 0.85, 0.93), snow);
			rough = mix(rough, 0.82, snow);
			shine = mix(shine, 0.35, snow);
			bumpy *= 1.0 - 0.75 * snow;
			shade *= 1.0 - 0.6 * snow;
		}

		vec3 n = normalize(gn + bump * bumpy + vec3(ripple.x, 0.0, ripple.y));
		NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
		ALBEDO = from_linear(albedo * (1.0 - shade * 0.25), OUTPUT_IS_SRGB);
		ROUGHNESS = rough;
		SPECULAR = shine;
		v_lit = vec2(shadow_lift(gn, VIEW, INV_VIEW_MATRIX, dist), 0.16 * shine * shine);
		AO = 1.0 - shade;
		AO_LIGHT_AFFECT = 0.7;
	}
}

// 与引擎默认的光照相同，只多了一步：平视时影子变淡
void light() {
	float ndl = dot(NORMAL, LIGHT);
	if (ndl > 0.0) {
		float lit = LIGHT_IS_DIRECTIONAL ? mix(ATTENUATION, 1.0, v_lit.x) : ATTENUATION;
		DIFFUSE_LIGHT += LIGHT_COLOR * (ndl * lit / PI);
		if (v_lit.y > 0.0) {
			vec3 h = normalize(VIEW + LIGHT);
			float a = ROUGHNESS * ROUGHNESS;
			float ndv = max(dot(NORMAL, VIEW), 1e-4);
			float ndh = sat(dot(NORMAL, h));
			float d = ndh * ndh * (a * a - 1.0) + 1.0;
			float spread = a * a / max(PI * d * d, 1e-7);
			float fresnel = v_lit.y + (sat(50.0 * v_lit.y) - v_lit.y) * pow(1.0 - sat(dot(LIGHT, h)), 5.0);
			SPECULAR_LIGHT += LIGHT_COLOR * (ndl * ATTENUATION * SPECULAR_AMOUNT * fresnel * spread * 0.5 / max(mix(2.0 * ndl * ndv, ndl + ndv, a), 1e-4));
		}
	}
}
