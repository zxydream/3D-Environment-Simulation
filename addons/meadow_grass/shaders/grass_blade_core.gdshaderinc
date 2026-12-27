// ============================================================================
//  草叶着色器
//  · 每根草是一条弯曲的几何条带（不用透明贴图，没有透明过度绘制）
//  · 弯曲按圆弧计算，长度守恒，风再大也不会被拉长
//  · 随距离连续变稀 + 变宽，切换 LOD 时看不到跳变
//  · 所有参数由 GrassField3D 自动写入，一般不需要手动改
//
//  网格顶点数据约定（见 grass_mesh_builder.gd）：
//    VERTEX  局部偏移（草叶：x = 半宽系数；花/穗：真实米数）
//    UV      草根在分块内的位置 (x, z)
//    UV2     (沿草叶的位置 t, 草叶编号)
//    COLOR   (LOD 优先级, 朝向角, 高度系数, 类型/4)   类型 0草叶 1穗 2花 3三叶草
// ============================================================================
#include "grass_common.gdshaderinc"

#if defined(LOOK_TOON) || defined(LOOK_LOW_POLY)
#define STYLIZED
#endif

group_uniforms blade_shape;
uniform float blade_height = 0.26;
uniform float height_variation = 0.45;
uniform float blade_width = 0.008;
uniform float droop = 0.75;
uniform float flexibility = 1.0;

group_uniforms look;
uniform float brightness = 1.0;
uniform vec3 color_root : source_color = vec3(0.12, 0.17, 0.06);
uniform vec3 color_mid : source_color = vec3(0.27, 0.40, 0.12);
uniform vec3 color_tip : source_color = vec3(0.52, 0.62, 0.24);
uniform vec3 color_dry : source_color = vec3(0.66, 0.56, 0.32);
uniform vec3 color_flower : source_color = vec3(0.96, 0.95, 0.90);
uniform float dry_ratio = 0.07;
uniform float color_variation = 0.5;
uniform vec3 translucency_color : source_color = vec3(0.75, 0.86, 0.25);
uniform float translucency = 1.0;
uniform float roughness : hint_range(0.0, 1.0) = 0.5;
uniform float specular : hint_range(0.0, 1.0) = 0.35;
uniform float canopy_density = 0.9;
uniform float canopy_ao = 1.0;                   // 草稀疏时，草根不再那么暗
uniform vec4 species_chance = vec4(1.0, 0.3, 0.3, 0.6);

group_uniforms patches;
uniform sampler2D noise_map : filter_linear_mipmap, repeat_enable, hint_default_white;
uniform float patch_scale = 0.11;
uniform float patch_strength = 0.6;

group_uniforms wind;
uniform vec2 wind_direction = vec2(1.0, 0.0);
uniform float wind_strength = 0.45;
uniform float wind_gust = 1.0;
uniform float wind_turbulence = 0.6;
uniform float wind_scale = 0.06;
uniform float wind_travel = 0.0;

group_uniforms weather;                          // 由天气插件写入，见 GrassField3D._on_weather
uniform float wetness : hint_range(0.0, 1.0) = 0.0;
uniform float rain : hint_range(0.0, 1.0) = 0.0;
uniform float snow_cover : hint_range(0.0, 1.0) = 0.0;

group_uniforms field;
uniform mat4 world_to_field;
uniform vec2 field_size = vec2(10.0);
uniform float tile_size = 1.25;
uniform float edge_softness = 0.0;
uniform float litter : hint_range(0.0, 1.0) = 0.0;       // 落叶多少。有些会挂在草尖上
uniform vec3 litter_a : source_color = vec3(0.78, 0.47, 0.10);
uniform vec3 litter_b : source_color = vec3(0.62, 0.17, 0.06);
uniform sampler2D terrain_map : filter_linear, repeat_disable, hint_default_white;
uniform vec4 terrain_uv = vec4(1.0, 1.0, 0.0, 0.0);
uniform vec2 terrain_range = vec2(0.0);
uniform sampler2D density_mask : filter_linear, repeat_disable, hint_default_white;

group_uniforms interaction;
uniform sampler2D interaction_map : filter_linear, repeat_disable, hint_default_black;
uniform vec4 interaction_window = vec4(0.0, 0.0, 0.1, 0.1);

group_uniforms lod;
uniform float lod_near = 1.6;
uniform vec4 lod_distance = vec4(2.6, 8.0, 20.0, 60.0);
uniform vec4 lod_keep = vec4(0.62, 0.34, 0.16, 0.0);
uniform float lod_band = 0.15;
uniform float density_scale = 1.0;
uniform float view_zoom = 1.0;                   // 画面放大倍率（窄视角 / 正交相机）
uniform float min_pixel_width = 1.1;
uniform float max_pixel_width = 3.4;
uniform float shadow_width = 2.2;
uniform float base_widen = 1.0;                  // 低画质密度低，用叶宽补足覆盖
uniform vec2 shadow_fade = vec2(7.0, 11.0);      // 真实投影在这段距离内淡出
uniform float self_shadow = 0.66;                // 淡出后用解析遮挡补偿，明暗保持一致

#ifdef STYLIZED
group_uniforms stylized;
uniform float tone_gradient = 1.0;               // 颜色沿草叶从根到尖的渐变比重
uniform float tone_patch = 0.35;                 // 大块色斑的比重
uniform float color_steps = 0.0;                 // 0 = 平滑；>1 = 分成几个色阶
uniform vec3 shadow_tint : source_color = vec3(0.35, 0.45, 0.60);
uniform float shade_softness = 0.4;
uniform vec3 sheen_color : source_color = vec3(0.95, 1.0, 0.70);
uniform float sheen = 0.5;                       // 阵风掠过时的亮纹
uniform vec3 glow_color : source_color = vec3(0.3, 0.9, 1.0);
uniform float glow = 0.0;
uniform float glow_touch = 0.0;
uniform float stiffness = 0.0;                   // 1 = 整根倾斜，不弯曲
uniform float splay = 0.12;                      // 从草丛中心向外张开
uniform float flower_size = 2.0;
varying vec4 v_s;      // 色调基值，亮纹，触碰强度，闪烁相位
#endif

varying vec4 v_a;      // 沿叶 t，跨叶 -1..1，冠层深度，法线朝上比例
varying vec4 v_b;      // 单株色调 rgb，枯黄程度（挂着落叶的草：落叶的颜色）
varying vec4 v_c;      // 叶宽方向（视图空间），是什么：0 草叶，1 挂在草尖的落叶，-4 花和草穗
varying float v_shade; // 远处代替投影的解析遮挡
varying float v_snow;  // 草叶上的积雪
varying vec2 v_fire;   // 烧焦的程度，火光

// 随距离保留的草叶比例（不含用户设置的密度）
float density_at(float d) {
	float k = mix(1.0, lod_keep.x, sat((d - lod_near) / max(lod_distance.x - lod_near, 0.01)));
	k = mix(k, lod_keep.y, sat((d - lod_distance.x) / (lod_distance.y - lod_distance.x)));
	k = mix(k, lod_keep.z, sat((d - lod_distance.y) / (lod_distance.z - lod_distance.y)));
	k = mix(k, lod_keep.w, sat((d - lod_distance.z) / (lod_distance.w - lod_distance.z)));
	return k;
}

void vertex() {
	v_a = vec4(0.0);
	v_b = vec4(0.0);
	v_c = vec4(0.0);
	v_shade = 1.0;
	v_snow = 0.0;
	v_fire = vec2(0.0);
#ifdef STYLIZED
	v_s = vec4(0.0);
#endif
	int type = int(COLOR.a * 4.0 + 0.5);
	float t = UV2.x;
	vec3 root = (MODEL_MATRIX * vec4(UV.x, 0.0, UV.y, 1.0)).xyz;
	vec3 field_up = normalize(MODEL_MATRIX[1].xyz);

	// ---- 随机数：分块编号 + 草叶编号 ----
	vec2 tile_l = (world_to_field * vec4(MODEL_MATRIX[3].xyz, 1.0)).xz;
	ivec2 tile_id = ivec2(floor(tile_l / tile_size)) + ivec2(4096);
	uvec3 key = uvec3(uint(int(UV2.y + 0.5)), uint(tile_id.x), uint(tile_id.y));
	vec3 r1 = hash_u3(key);
	vec3 r2 = hash_u3(key + uvec3(7919u, 193u, 3571u));

	// ---- 地形高度与密度遮罩 ----
	vec2 fuv = (world_to_field * vec4(root, 1.0)).xz / field_size + 0.5;
	vec2 inside = step(vec2(0.0), fuv) * step(fuv, vec2(1.0));
	vec4 terrain = textureLod(terrain_map, fuv * terrain_uv.xy + terrain_uv.zw, 0.0);
	// 长草区的边界：草逐渐变稀，而不是一律缩短，否则石滩上会剩下一截截草尖
	float mask = smoothstep(r2.z * 0.7, r2.z * 0.7 + 0.3, terrain.g) * inside.x * inside.y;
	float planted = textureLod(density_mask, fuv, 0.0).r;
	mask *= smoothstep(r2.z * 0.6, r2.z * 0.6 + 0.4, planted);
	float crowd = smoothstep(0.45, 1.0, terrain.a) * smoothstep(0.1, 0.8, planted);     // 0 = 草丛边上，1 = 草丛深处
	if (edge_softness > 0.0) {
		// 越靠近边界，越多的草缩短、消失
		vec2 border = (0.5 - abs(fuv - 0.5)) * field_size;
		float e = min(border.x, border.y) / edge_softness;
		mask *= smoothstep(r2.z * 0.75, r2.z * 0.75 + 0.35, e);
	}
	root += field_up * (terrain_range.x + terrain.r * terrain_range.y);

	// ---- 连续 LOD：优先级低的草先缩回地面，剩下的变宽补足覆盖 ----
	vec3 cam = MAIN_CAM_INV_VIEW_MATRIX[3].xyz;
	float dist = distance(cam, root);
	float seen = dist / view_zoom;    // 换算到标准视角下的等效距离，只影响外观
	float keep = density_at(dist);
	float grow = sat((keep * density_scale * (1.0 + lod_band) - COLOR.r) / lod_band);

	float patch_a = textureLod(noise_map, root.xz * patch_scale, 0.0).b;
	float patch_b = textureLod(noise_map, root.zx * patch_scale * 2.63 + 0.31, 0.0).b;
	float patch_mix = patch_a * 0.65 + patch_b * 0.35;

	if (type > 0) {
		// 花、穗、三叶草成片出现，并打破分块重复
		float chance = type == 1 ? species_chance.y : (type == 2 ? species_chance.z : species_chance.w);
		float cluster = type == 2 ? smoothstep(0.35, 0.85, patch_b) * 2.0 : 0.5 + patch_a;
		grow *= step(r2.x, chance * cluster) * step(0.004, density_scale);
	}
	grow *= mask;
	vec2 heat = vec2(-1000.0, 0.0);
	if (heat_window.z > 0.0) {
		// 着火后先变黑，再从尖到根烧短，最后什么也不剩。每根草快慢不同
		vec4 w = textureLod(noise_map, root.xz * 0.31, 0.0);
		heat = heat_at(root.xz, w.ga - 0.5);
		heat.x -= r2.y * 0.9;
		grow *= 1.0 - smoothstep(0.5, 2.8, heat.x);
	}
	float shadow_near = 1.0 - smoothstep(shadow_fade.x, shadow_fade.y, dist);
	if (IN_SHADOW_PASS) {
		grow *= shadow_near;    // 投影代理逐渐缩短，阴影边界不会突然消失
	}

	if (grow > 0.001) {
		float h = blade_height * (1.0 + height_variation * (COLOR.b * 2.0 - 1.0));
		h *= mix(1.0, 0.68 + 0.62 * patch_mix, patch_strength) * grow;
		if (type == 1) {
			h = blade_height * (1.35 + 0.65 * r1.x) * grow;
		} else if (type == 2) {
			h = blade_height * (0.75 + 0.55 * r1.x) * grow;
		} else if (type == 3) {
			h = blade_height * (0.22 + 0.22 * r1.x) * grow;
		}
		// 积雪从零星几处开始，逐渐连成一片；草被压低
		float snowy = sat(snow_cover * (1.0 - heat.y) * 1.7 - (1.0 - patch_mix) * 0.7);
		h *= 1.0 - 0.34 * snowy * (0.5 + 0.5 * r1.y);
		float h_rel = h / max(blade_height, 1e-3);

		// ---- 压草状态 ----
		vec4 touch = textureLod(interaction_map, interaction_uv(root.xz, interaction_window), 0.0);
		float press = length(touch.rg);
		vec2 press_dir = press > 1e-3 ? touch.rg / press : vec2(1.0, 0.0);
		// 每根草弹起的快慢不同，压痕边缘参差自然；完全压住时一定压到底
		float lag = r2.y * 0.30;
		press = sat((press - lag) / (1.0 - lag));

		// ---- 自然下垂 ----
		float ang = COLOR.g * TAU + (r1.y - 0.5) * 0.9;
		vec3 face_w = normalize(mat3(MODEL_MATRIX) * vec3(cos(ang), 0.0, sin(ang)));
		vec2 face = face_w.xz;
		float stiff = type == 0 ? 1.0 : 0.35;
		vec2 curve = face * droop * (0.35 + 1.0 * r1.z) * stiff * mix(0.6, 1.15, COLOR.b);
#ifdef STYLIZED
		vec2 lean = face * splay * (0.25 + 0.95 * r2.x) * stiff;
#else
		vec2 lean = face * 0.16 * (r2.x - 0.25);
#endif

		// ---- 风：沿风向滚动的阵风锋面 + 小尺度湍流 + 每根草自己的摆动 ----
		vec2 perp = vec2(-wind_direction.y, wind_direction.x);
		vec2 wc = vec2(dot(root.xz, wind_direction), dot(root.xz, perp));
		vec2 guv = vec2((wc.x - wind_travel) * wind_scale, wc.y * wind_scale * 0.42);
		float gust = smoothstep(0.22, 0.92, textureLod(noise_map, guv, 0.0).r);
		vec2 tuv = vec2((wc.x - wind_travel * 1.25) * wind_scale * 2.0, wc.y * wind_scale * 2.0);
		float turb = textureLod(noise_map, tuv, 0.0).g - 0.5;
		float local_wind = wind_strength * (0.28 + wind_gust * gust);
		float flex = flexibility * mix(0.72, 1.28, r1.x) * mix(0.55, 1.1, sat(h_rel));
		float phase = r1.y * TAU;
		float sway = sin(TIME * (2.1 + 1.7 * r1.z) + phase) * 0.62 + sin(TIME * (4.7 + 2.3 * r1.x) + phase * 1.7) * 0.38;
		vec2 blow = wind_direction * (local_wind * (0.85 + 0.30 * sway));
		blow += perp * local_wind * (turb * 1.3 * wind_turbulence + 0.12 * sway);
		blow *= flex * (1.0 - 0.85 * press);

		// ---- 扰动后的抖动 ----
		float shake = touch.b * (1.0 - 0.7 * press);
		blow += (press_dir * 0.55 + face * 0.45) * shake * 0.42 * sin(TIME * (11.0 + 6.0 * r2.x) + phase);

		// ---- 雨点打在草叶上：猛地一沉，再弹几下；湿透的草更沉 ----
		if (rain > 0.0) {
			float beat = TIME * (0.9 + 1.5 * r1.x) + r2.y * 17.0;
			float since = fract(beat);
			float hit = step(fract(sin(floor(beat) * 12.9898 + r1.z * 78.233) * 43758.5453), rain * 0.8);
			lean += face * (hit * exp(-since * 7.0) * sin(since * 26.0) * 0.34 * (1.0 - press));
		}
		curve *= 1.0 + 0.30 * wetness + 0.45 * snowy;
		lean += face * (0.10 * wetness + 0.30 * snowy) * stiff;

#ifdef STYLIZED
		curve = curve * (1.0 - press) + blow * mix(0.95, 0.12, stiffness);
		lean = lean * (1.0 - press) + blow * mix(0.30, 0.72, stiffness);
#else
		curve = curve * (1.0 - press) + blow * 0.95;
		lean = lean * (1.0 - press) + blow * 0.30;
#endif
		lean += press_dir * acos(clamp(1.0 - press * 0.965, 0.0, 1.0));
		float curve_len = length(curve);
		curve *= min(1.0, 2.1 / max(curve_len, 1e-3));

		// ---- 圆弧：根部倾斜 + 均匀弯曲，长度守恒 ----
		float la = length(lean);
		vec2 ld = la > 1e-4 ? lean / la : vec2(1.0, 0.0);
		la = min(la, 1.52);
		vec3 axis = vec3(ld.x * sin(la), cos(la), ld.y * sin(la));
		float a = max(length(curve), 1e-3);
		vec3 cd = vec3(curve.x, 0.0, curve.y) / a;
		cd = normalize(cd - axis * dot(cd, axis) + vec3(0.0, 1e-3, 0.0));
		float th = a * t;
		float s = sin(th);
		float c = cos(th);
		vec3 pos = h * (axis * (s / a) + cd * ((1.0 - c) / a));
		vec3 tangent = axis * c + cd * s;

		// 叶尖高频颤动
		float flutter = sin(TIME * (9.0 + 5.0 * r2.x) + phase - t * 2.6) * local_wind * 0.045 * wind_turbulence;
		pos += vec3(perp.x, 0.0, perp.y) * (flutter * t * t * h * (1.0 - press));
		// 压平的草叶互相叠放，避免共面闪烁
		pos.y = max(pos.y, 0.0) + press * r2.z * 0.022 * t;

		// ---- 叶宽方向与法线 ----
		// 草叶总是沿扁平方向弯折：被压倒或被强风吹弯时，叶面会翻转朝上
		vec2 bend_dir = press_dir * press * 2.0 + wind_direction * local_wind * 0.55;
		face += bend_dir * (dot(face, bend_dir) < 0.0 ? -1.0 : 1.0);
		face = normalize(face + vec2(1e-4, 0.0));
		vec3 side = vec3(-face.y, 0.0, face.x);
		side = normalize(side - tangent * dot(side, tangent));
		vec3 nrm = cross(tangent, side);
		vec3 world = root + pos;
		bool ortho = PROJECTION_MATRIX[3][3] > 0.5;    // 正交相机：视线方向和像素尺寸都与距离无关
		vec3 to_cam = IN_SHADOW_PASS || ortho ? INV_VIEW_MATRIX[2].xyz : normalize(cam - world);

		// 变稀的同时变宽，保持覆盖率。加宽量按屏幕像素封顶：近处永远不会变成"阔叶"
		float widen = base_widen / max(min(keep, 1.0), 0.05);
		// 树下的落叶挂在草尖上：挑一些草叶，把上半截变宽、换成落叶的颜色
		float carries = litter > 0.0 && type == 0 ? step(r2.z, sat(terrain.b - 1.0) * litter * 0.20) : 0.0;
		float caught = carries * smoothstep(0.45, 0.62, t);
		if (type == 0) {
			float thin = blade_width * 0.5 * mix(0.72, 1.3, r2.y) * mix(0.6, 1.0, sat(h_rel * 1.3));
			float half_w = thin * widen;
			if (IN_SHADOW_PASS) {
				half_w = min(half_w, thin * 1.6) * shadow_width;
			} else {
				float pixel = 2.0 * (ortho ? 1.0 : dist) / (abs(PROJECTION_MATRIX[1][1]) * VIEWPORT_SIZE.y);
				half_w = min(half_w, max(thin * 1.3, pixel * max_pixel_width * 0.5));
				// 细于一个像素的草叶加宽到可采样，减少远处闪烁
				half_w = max(half_w, pixel * min_pixel_width * 0.5);
				half_w = mix(half_w, max(half_w, 0.022), caught);
			}
			// 侧对镜头的草叶略微转向镜头，草丛更饱满（Ghost of Tsushima 的做法）
			vec3 vside = normalize(cross(tangent, to_cam) + vec3(1e-4));
			vside *= dot(vside, side) < 0.0 ? -1.0 : 1.0;
			float edge_on = 1.0 - abs(dot(nrm, to_cam));
#ifdef LOOK_LOW_POLY
			// 折面草叶：中脊向外凸出，左右两个面受光不同
			world += side * (VERTEX.x * half_w) + nrm * (VERTEX.z * half_w * 0.62);
#else
			vec3 side_draw = normalize(mix(side, vside, IN_SHADOW_PASS ? 0.85 : edge_on * edge_on * 0.8));
			world += side_draw * (VERTEX.x * half_w);
#endif
			v_a.y = sign(VERTEX.x);
			v_c.w = caught;
		} else {
			float size = mix(0.8, 1.25, r2.y) * (1.0 + 0.06 * max(seen - 3.0, 0.0));
#ifdef STYLIZED
			size *= flower_size;
#endif
			world += (side * VERTEX.x + tangent * VERTEX.y + nrm * VERTEX.z) * size;
			vec2 off = VERTEX.xz;
			if (dot(off, off) > 4e-6) {
				nrm = normalize(tangent * (type == 1 ? 0.25 : 1.0) + (side * off.x + nrm * off.y) / length(off) * 0.55);
			}
			v_a.y = 0.0;
			v_c.w = -4.0;
		}

		// ---- 颜色 ----
		float hue = (r1.z - 0.5) * color_variation;
		vec3 tint = vec3(1.0 + hue * 0.42, 1.0 + hue * 0.16, 1.0 - hue * 0.28) * mix(1.0, 0.74 + 0.52 * r1.x, color_variation);
		float warm = (patch_mix - 0.5) * 2.0 * patch_strength;
		tint *= vec3(1.0 + 0.30 * warm, 1.0 + 0.06 * warm, 1.0 - 0.22 * warm);
		float dry = step(1.0 - dry_ratio * (0.4 + 1.2 * patch_a), r2.x) * (0.55 + 0.45 * r2.y);
		dry = max(dry, smoothstep(0.72, 1.0, t) * step(0.74, r2.y) * 0.6 * step(0.001, dry_ratio));
		vec3 mid = to_linear(color_mid, OUTPUT_IS_SRGB);
		if (type == 1) {
			// 草穗：茎偏绿，穗部麦黄
			tint = mix(mid, to_linear(color_dry, OUTPUT_IS_SRGB) * (0.8 + 0.4 * r1.y), smoothstep(0.35, 0.72, t));
		} else if (type == 2) {
			float rad = length(VERTEX.xz);
			vec3 flower = to_linear(color_flower, OUTPUT_IS_SRGB);
			vec3 petal = mix(flower, flower * vec3(1.0, 0.86, 0.95), r1.z);
			tint = t < 0.99 ? mid * 0.9 : (rad < 0.0042 ? vec3(0.78, 0.50, 0.05) : petal);
		} else if (type == 3) {
			tint = mid * vec3(0.72, 1.0, 0.8) * (0.7 + 0.5 * r1.y) * (0.55 + 0.45 * step(0.99, t));
		}
		// 阵风掠过时叶面翻转反光，形成可见的风浪
		tint *= 1.0 + gust * local_wind * 0.20 * smoothstep(0.2, 0.9, t);

#ifdef STYLIZED
		if (type == 0) {
			// 单株只保留很小的明暗差，颜色主要由大块色斑和渐变决定
			tint = vec3(1.0 + (r1.x - 0.5) * 0.18 * color_variation);
		} else if (type == 2) {
			tint = t < 0.99 ? mid : (length(VERTEX.xz) < 0.0042 ? vec3(0.95, 0.62, 0.05) : to_linear(color_flower, OUTPUT_IS_SRGB) * mix(0.88, 1.0, r1.z));
		}
		float shimmer = 0.5 + 0.5 * sin(TIME * (0.7 + 0.9 * r1.z) + phase);
		v_s.x = (patch_mix - 0.5) * tone_patch + (r1.z - 0.5) * 0.30 * color_variation - press * 0.16;
		v_s.y = sat(gust * local_wind * 1.7 - 0.12) * smoothstep(0.25, 1.0, t) * (1.0 - press);
		v_s.z = max(touch.b, press * 0.85);
		// 大多数草尖微亮，少数特别亮，像散落的萤火
		v_s.w = shimmer * (0.35 + 0.65 * gust) * mix(0.35, 3.4, r2.y * r2.y * r2.y * r2.y);
#endif

		// 冠层深度：越靠近地面、周围草越高，越暗；草被压平后重新透光
		float canopy = blade_height * mix(1.0, 0.68 + 0.62 * patch_mix, patch_strength) * (1.0 - 0.8 * press);
		float depth = sat(1.0 - dot(world - root, field_up) / max(canopy, 0.01));

		v_fire.x = smoothstep(-0.7 + 0.5 * (1.0 - t), 0.5 + 0.7 * (1.0 - t), heat.x);
		v_fire.y = smoothstep(-0.2, 0.5, heat.x) * (1.0 - smoothstep(1.2, 2.8, heat.x)) * smoothstep(0.25, 1.0, t) * (0.4 + 0.6 * r1.x);
		v_shade = mix(self_shadow, 1.0, shadow_near);
		v_snow = snowy * smoothstep(0.10, 0.62, t + (r2.x - 0.5) * 0.5 + snowy * 0.12) * (1.0 - press * 0.8);
		// 远处只看得到草冠，不再呈现草根的暗色，避免形成一条深色带
		float far = smoothstep(10.0, 42.0, seen);
		v_a.x = mix(t, 0.42 + 0.58 * t, max(far, 0.6 - 0.6 * crowd));
		v_a.z = depth * (1.0 - 0.65 * press) * mix(1.0, 0.3, far) * mix(0.25, 1.0, crowd);
		v_a.w = mix(0.28, 0.62, sat((seen - 2.0) / 14.0));
		v_b = vec4(tint, carries > 0.0 ? r1.x : dry);
		v_c.xyz = mat3(VIEW_MATRIX) * side;
		VERTEX = (VIEW_MATRIX * vec4(world, 1.0)).xyz;
		NORMAL = normalize(mat3(VIEW_MATRIX) * nrm);
	} else {
		// 收起的草：退化成一个点，光栅化阶段直接剔除
		VERTEX = vec3(0.0, 0.0, 8.0);
		NORMAL = vec3(0.0, 1.0, 0.0);
	}
}

// 挂在草尖的落叶是什么颜色。在这里算，不能放在顶点上插值：远处的草叶比像素还细，
// 多重采样会插到叶子外面去，颜色变成负数，画面上就是一个个黑点
vec3 caught_leaf(float luck, bool is_srgb) {
	return mix(to_linear(litter_a, is_srgb), to_linear(litter_b, is_srgb), sat(luck)) * mix(0.7, 1.1, fract(luck * 7.0));
}

#ifdef STYLIZED

void fragment() {
	float t = sat(v_a.x);
	vec3 up = VIEW_MATRIX[1].xyz;
#ifdef LOOK_LOW_POLY
	// 平面着色：同一个三角形法线处处相同
	vec3 n = normalize(cross(dFdx(VERTEX), dFdy(VERTEX)) + vec3(0.0, 0.0, 1e-9));
	n *= dot(n, VIEW) < 0.0 ? -1.0 : 1.0;
	NORMAL = normalize(mix(n, up, v_a.w));
#else
	NORMAL = up;    // 所有草叶和地面朝向一致，整片草地受光均匀
#endif

	vec3 c;
	if (v_c.w > 0.5) {
		c = caught_leaf(v_b.w, OUTPUT_IS_SRGB);
	} else if (v_c.w < -2.0) {
		c = max(v_b.rgb, vec3(0.0));
	} else {
		float v = stylized_tone(t, v_s.x, tone_gradient);
		c = stylized_ramp(band_tone(v, color_steps, fwidth(v)), to_linear(color_root, OUTPUT_IS_SRGB), to_linear(color_mid, OUTPUT_IS_SRGB), to_linear(color_tip, OUTPUT_IS_SRGB)) * v_b.rgb;
		c = mix(c, to_linear(sheen_color, OUTPUT_IS_SRGB), sat(v_s.y * sheen));
	}
	c *= brightness * mix(1.0, 0.78, wetness);
	c = mix(c, vec3(0.022, 0.016, 0.011), sat(v_fire.x));
	float snow = sat(v_snow);
	ALBEDO = from_linear(mix(c, vec3(0.82, 0.88, 0.97), snow), OUTPUT_IS_SRGB);
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
	BACKLIGHT = to_linear(translucency_color, OUTPUT_IS_SRGB) * translucency * smoothstep(0.1, 1.0, t) * (1.0 - snow);
	if (glow + glow_touch > 0.0) {
		float body = v_c.w > 0.5 || v_c.w < -2.0 ? step(0.99, t) : t * t * t;
		vec3 e = to_linear(glow_color, OUTPUT_IS_SRGB) * (glow * body * (0.25 + v_s.w) + glow_touch * v_s.z * sqrt(v_s.z) * (0.12 + 0.88 * t));
		EMISSION = from_linear(e, OUTPUT_IS_SRGB);
	}
	if (v_fire.y > 0.0) {
		EMISSION += from_linear(vec3(1.9, 0.50, 0.06) * v_fire.y, OUTPUT_IS_SRGB);
	}
}

void light() {
	float ndl = dot(NORMAL, LIGHT);
#ifdef LOOK_LOW_POLY
	float lit = sat((ndl + 0.18) / 1.18);
	float shadow = ATTENUATION * (LIGHT_IS_DIRECTIONAL ? v_shade : 1.0);
	DIFFUSE_LIGHT += mix(LIGHT_IS_DIRECTIONAL ? shadow_tint * 0.5 : vec3(0.0), vec3(1.0), lit * shadow) * LIGHT_COLOR / PI;
#else
	// 两段式明暗：受光面均匀明亮，阴影有清楚的边界和统一的颜色
	float lit = smoothstep(-0.04, 0.06 + shade_softness, ndl);
	float half_soft = 0.08 + 0.42 * shade_softness;
	float shadow = LIGHT_IS_DIRECTIONAL ? smoothstep(0.5 - half_soft, 0.5 + half_soft, ATTENUATION) : ATTENUATION;
	DIFFUSE_LIGHT += mix(LIGHT_IS_DIRECTIONAL ? shadow_tint : vec3(0.0), vec3(1.0), lit * shadow) * LIGHT_COLOR / PI;
	// 逆光时叶尖透亮
	float toward_sun = pow(sat(dot(VIEW, -LIGHT)), 3.0);
	DIFFUSE_LIGHT += BACKLIGHT * toward_sun * shadow * LIGHT_COLOR / PI;
#endif
}

#else    // ---------------- 写实 ----------------

void fragment() {
	// 多重采样会让插值略微越界，先夹紧再使用
	float t = sat(v_a.x);
	float across = clamp(v_a.y, -1.0, 1.0);
	float depth = sat(v_a.z);
	float dry = sat(v_b.w);
	vec3 up = VIEW_MATRIX[1].xyz;

	// 截面法线外翻 -> 平面条带看起来像有厚度的弧面；再向上融合，让整片草受光柔和
	vec3 n = normalize(NORMAL + v_c.xyz * across * 0.6);
	n = normalize(mix(n, up, v_a.w));
	NORMAL = n;

	vec3 c;
	if (v_c.w > 0.5) {
		c = caught_leaf(v_b.w, OUTPUT_IS_SRGB);
	} else if (v_c.w < -2.0) {
		c = max(v_b.rgb, vec3(0.0));
	} else {
		c = mix(to_linear(color_root, OUTPUT_IS_SRGB), to_linear(color_mid, OUTPUT_IS_SRGB), smoothstep(0.0, 0.5, t));
		c = mix(c, to_linear(color_tip, OUTPUT_IS_SRGB), smoothstep(0.42, 1.0, t));
		c = mix(c, to_linear(color_dry, OUTPUT_IS_SRGB) * (0.45 + 0.55 * t), dry) * max(v_b.rgb, vec3(0.0));
		// 中脉与纵向叶脉，只在近处出现，避免远处噪点
		float near_detail = sat(1.0 - fwidth(across) * 2.2);
		float rib = 1.0 - smoothstep(0.0, 0.26, abs(across));
		float veins = sin(across * 17.0) * 0.5 + 0.5;
		c *= 1.0 + near_detail * (rib * 0.24 - veins * 0.10);
	}
	// 湿草颜色更深、更亮滑；雪盖住叶面后不再透光
	float snow = sat(v_snow);
	c *= brightness * mix(vec3(1.0), vec3(0.70, 0.76, 0.66), wetness);
	c = mix(c, vec3(0.022, 0.016, 0.011), sat(v_fire.x));
	ALBEDO = from_linear(mix(c, vec3(0.80, 0.85, 0.93), snow), OUTPUT_IS_SRGB);
	ROUGHNESS = mix(mix(mix(roughness, 0.26, wetness), 0.85, sat(depth + dry * 0.5)), 0.9, snow);
	SPECULAR = mix(specular, 0.55, wetness * (1.0 - snow));
	BACKLIGHT = to_linear(translucency_color, OUTPUT_IS_SRGB) * translucency * (1.0 - 0.55 * dry) * mix(1.0, 0.4, depth) * (1.0 - snow) * (1.0 - sat(v_fire.x));
	if (v_fire.y > 0.0) {
		EMISSION = from_linear(vec3(1.9, 0.50, 0.06) * v_fire.y, OUTPUT_IS_SRGB);
	}
	AO = mix(1.0, 0.22, depth * sqrt(depth) * canopy_ao);
	AO_LIGHT_AFFECT = 0.0;
}

void light() {
	float depth = sat(v_a.z);
	float sun_h = max(dot(LIGHT, VIEW_MATRIX[1].xyz), 0.0);
	float ndl = dot(NORMAL, LIGHT);

	// 冠层自遮挡：光线穿过越厚的草层越暗，低角度阳光只照亮草尖
	float reach = LIGHT_IS_DIRECTIONAL ? exp(-depth * canopy_density / (sun_h + 0.25)) : 1.0 - 0.6 * depth;
	float light_in = ATTENUATION * reach * (LIGHT_IS_DIRECTIONAL ? v_shade : 1.0);

	float diffuse = sat((ndl + 0.28) / 1.28);
	// 透光：背面受光 + 逆光时朝向太阳的强烈透亮
	float back = sat((-ndl + 0.30) / 1.30);
	float toward_sun = pow(sat(dot(VIEW, -normalize(LIGHT + NORMAL * 0.25))), 4.0);
	vec3 through = BACKLIGHT * (back * 0.75 + toward_sun * 1.35);
	DIFFUSE_LIGHT += (vec3(diffuse * 0.88) + through) * light_in * LIGHT_COLOR / PI;

	// 蜡质叶面高光 (GGX)
	vec3 half_v = normalize(VIEW + LIGHT);
	float a = ROUGHNESS * ROUGHNESS;
	float a2 = a * a;
	float ndh = sat(dot(NORMAL, half_v));
	float d = max(ndh * ndh * (a2 - 1.0) + 1.0, 1e-4);
	float ggx = a2 / (PI * d * d);
	float fresnel = 0.04 + 0.96 * pow(sat(1.0 - dot(VIEW, half_v)), 5.0);
	SPECULAR_LIGHT += ggx * fresnel * 0.25 * sat(ndl * 1.4 + 0.1) * light_in * LIGHT_COLOR * SPECULAR_AMOUNT * specular * (2.0 + 3.0 * wetness);
}

#endif
