// ============================================================================
//  天空：把算好的几张表合成到屏幕上，每个像素只有十来次采样
//  每帧都变的数据放在 frame_data 贴图里，而不是材质参数：改材质参数会让引擎重算整张
//  天空反射，改贴图内容不会。反射的刷新由脚本按需触发，大约每秒一次。
// ============================================================================
shader_type sky;
#include "sky_common.gdshaderinc"
#include "sky_mist.gdshaderinc"

uniform sampler2D frame_data : filter_nearest, repeat_disable;
uniform sampler2D sky_lut : filter_linear, repeat_enable;
uniform sampler2D cloud_now : filter_linear_mipmap, repeat_disable;
uniform sampler2D cloud_before : filter_linear_mipmap, repeat_disable;
uniform sampler2D sky_noise : filter_linear_mipmap, repeat_enable;
uniform sampler2D moon_map : filter_linear_mipmap, repeat_disable;
uniform vec2 slab = vec2(1.2, 2.8);          // 云底、云顶高度（千米）
uniform float cirrus = 0.3;                  // 高空卷云
uniform vec2 cirrus_drift;
uniform float mist = 0.0;                    // 地平线上的雾
uniform float sun_size = 1.0;
uniform float moon_size = 2.6;
uniform int look = 0;                        // 0 写实，1 卡通

// 彩虹：太阳对面 42 度的一圈，外红内紫；外面还有一道淡淡的、颜色相反的霓
vec3 rainbow_at(float mu) {
	float a = degrees(acos(clamp(-mu, -1.0, 1.0)));
	float t = (a - 40.2) / 2.4;
	float u = (53.8 - a) / 3.6;
	vec3 bow = vec3(smoothstep(0.45, 0.85, t) + 0.35 * smoothstep(0.22, 0.05, abs(t - 0.06)), smoothstep(0.42, 0.0, abs(t - 0.52)), smoothstep(0.42, 0.0, abs(t - 0.20)));
	bow *= smoothstep(-0.15, 0.10, t) * smoothstep(1.25, 0.92, t);
	vec3 second = vec3(smoothstep(0.45, 0.85, u), smoothstep(0.42, 0.0, abs(u - 0.52)), smoothstep(0.42, 0.0, abs(u - 0.20))) * smoothstep(-0.15, 0.10, u) * smoothstep(1.25, 0.92, u);
	return bow + second * 0.28 + vec3(0.16) * smoothstep(41.0, 36.0, a);      // 虹的里面比外面亮
}

vec3 turn(vec4 q, vec3 v) {
	return v + 2.0 * cross(q.xyz, cross(q.xyz, v) + q.w * v);
}

float cell_hash(vec3 p) {
	uvec3 q = uvec3(ivec3(p) + ivec3(65536));
	uint n = q.x * 1597334677u ^ q.y * 3812015801u ^ q.z * 2798796415u;
	n = (n ^ (n >> 15u)) * 2246822519u;
	n = (n ^ (n >> 13u)) * 3266489917u;
	return float(n >> 8u) / 16777215.0;
}

// 把天球切成小格，每格最多一颗星。星点不小于一个像素，太暗的按面积变淡，转动镜头时不闪
vec3 star_layer(vec3 d, float grid, float chance, float pixel, float time) {
	vec3 id = floor(d * grid);
	float r = cell_hash(id);
	if (r > chance) {
		return vec3(0.0);
	}
	vec3 jitter = vec3(cell_hash(id + 11.0), cell_hash(id + 27.0), cell_hash(id + 43.0));
	vec3 at = normalize(id + 0.5 + (jitter - 0.5) * 0.4);
	float power = pow(cell_hash(id + 3.0), 7.0);
	float size = max(0.00075 * (1.0 + power * 0.9), pixel * 0.85);
	float spot = exp(-dot(d - at, d - at) / (size * size) * 2.2) * (0.00075 / size) * (0.00075 / size) * 2.0;
	float twinkle = 0.78 + 0.22 * sin(time * (2.0 + 5.0 * jitter.x) + jitter.y * 40.0);
	vec3 tint = mix(vec3(1.0, 0.80, 0.62), vec3(0.72, 0.84, 1.0), jitter.z);
	return tint * (spot * (0.10 + 3.2 * power) * twinkle);
}

// 云随风飘：显示时把云图反向平移，看起来每一帧都在动，其实一轮才算一次
vec4 dome(sampler2D map, vec3 dir, vec2 shift, float height, float blur) {
	vec3 d = normalize(vec3(dir.xz * height - shift * dir.y, dir.y * height).xzy);
	return textureLod(map, dome_uv(d), blur);
}

void sky() {
	vec4 f0 = texelFetch(frame_data, ivec2(0, 0), 0);     // 当前云图的位移，两轮之间的混合比例，时间
	vec4 f1 = texelFetch(frame_data, ivec2(1, 0), 0);     // 上一轮云图的位移，星空亮度，天光倍率
	vec4 sun = texelFetch(frame_data, ivec2(2, 0), 0);
	vec4 moon = texelFetch(frame_data, ivec2(3, 0), 0);
	vec4 key = texelFetch(frame_data, ivec2(4, 0), 0);    // 照在云上的光；w > 0 = 月亮
	vec4 flash = texelFetch(frame_data, ivec2(6, 0), 0);  // 闪电方向，强度
	vec2 tone = texelFetch(frame_data, ivec2(7, 0), 0).xy;      // 整体提亮倍数，彩虹浓淡
	vec3 eye = normalize(EYEDIR);
	vec3 dir = normalize(vec3(eye.x, max(eye.y, 0.002), eye.z));
	vec3 key_dir = key.w > 0.5 ? moon.xyz : sun.xyz;
	float mu = dot(dir, key_dir);

	// ---- 大气 ----
	vec2 uv = sky_uv(dir);
	vec3 air = textureLod(sky_lut, sky_half(uv, 0.0), 0.0).rgb;
	vec3 halo = textureLod(sky_lut, sky_half(uv, 1.0), 0.0).rgb;
	air += halo * mie_phase(mu, 0.80);
	Air low = air_under_clouds(sky_lut, cloud_now, uv, key.rgb, mu);
	vec3 above = low.above;
	vec4 mean = low.mean;
	vec3 fog = low.fog;
	key.rgb = low.key;
	vec3 veil_air = mix(air, fog, low.cast);                     // 云层下面的空气晒不到太阳

	// ---- 星空、太阳、月亮。它们都在云的后面 ----
	vec3 space = vec3(0.0);
	if (!AT_CUBEMAP_PASS) {
		float pixel = length(fwidth(eye)) * 0.7;
		if (f1.z > 0.001 && eye.y > -0.02) {
			vec4 q = texelFetch(frame_data, ivec2(5, 0), 0);
			vec3 d = turn(q, eye);
			vec3 stars = star_layer(d, 46.0, 0.10, pixel, f0.w) + star_layer(d.yzx, 83.0, 0.12, pixel, f0.w) * 0.55;
			// 银河：沿一个大圆的光带
			float band = exp(-d.y * d.y * 14.0);
			if (band > 0.02) {
				vec2 mw = vec2(atan(d.z, d.x) * 0.48, d.y * 0.9);
				float cloud = textureLod(sky_noise, mw, 0.0).a * 0.65 + textureLod(sky_noise, mw * 2.7 + 0.3, 0.0).a * 0.35;
				float dust = smoothstep(0.35, 0.75, textureLod(sky_noise, mw * vec2(1.3, 1.8) + 0.61, 0.0).a) * exp(-d.y * d.y * 90.0);
				stars += mix(vec3(0.42, 0.52, 0.80), vec3(0.85, 0.72, 0.60), exp(-d.y * d.y * 60.0)) * (band * cloud * cloud * (1.0 - dust * 0.75) * 0.045);
			}
			space += stars * f1.z * smoothstep(-0.02, 0.22, eye.y);
		}
		float sun_mu = dot(eye, sun.xyz);
		if (sun.w > 0.0 && sun_mu > 0.99) {
			float x = acos(min(sun_mu, 1.0)) / (0.00465 * sun_size);
			float edge = max(pixel / (0.00465 * sun_size), 0.06);
			// 边缘比中心暗，是太阳本身的特点
			space += vec3(1.0, 0.94, 0.88) * (sun.w * smoothstep(1.0 + edge, 1.0 - edge, x) * mix(1.0, 0.55, sat(x) * sat(x)));
		}
		float moon_mu = dot(eye, moon.xyz);
		if (moon.w > 0.0 && moon_mu > 0.98) {
			vec3 side = normalize(cross(vec3(0.0, 1.0, 0.0), moon.xyz));
			vec3 top = cross(moon.xyz, side);
			vec2 p = vec2(dot(eye, side), dot(eye, top)) / (0.0045 * moon_size);
			float r2 = dot(p, p);
			float edge = max(pixel / (0.0045 * moon_size), 0.02);
			float disc = smoothstep(1.0 + edge, 1.0 - edge, sqrt(r2));
			if (disc > 0.0) {
				float z = sqrt(max(1.0 - r2, 0.0));
				vec3 n = normalize(side * p.x + top * p.y - moon.xyz * z);
				float lit = smoothstep(-0.03, 0.22, dot(n, sun.xyz));         // 月相由太阳的真实方向决定
				vec3 face = vec3(1.0, 0.97, 0.90) * textureLod(moon_map, vec2(p.x, -p.y) * 0.5 + 0.5, 0.0).r;
				// 月面挡住后面的星星
				space = mix(space, face * (moon.w * (lit + 0.012)), disc);
			}
		}
	}

	if (look == 1) {
		air = max(mix(vec3(dot(air, vec3(0.3, 0.5, 0.2))), air, 1.28), vec3(0.0));
	}
	vec3 color = air + space * smoothstep(-0.01, 0.02, eye.y);

	// ---- 高空卷云：很薄，逆光时最亮 ----
	float open = smoothstep(0.0, 0.10, dir.y);
	if (cirrus > 0.0 && dir.y > 0.01) {
		vec2 q = dir.xz / (dir.y + 0.10) * 0.20 + cirrus_drift;
		float veil = textureLod(sky_noise, q, 0.0).r * 0.72 + textureLod(sky_noise, q * 2.7 + 0.4, 0.0).r * 0.28;
		veil = sat(veil * cirrus * 1.5) * open;
		if (look == 1) {
			veil = smoothstep(0.24, 0.32, veil) * 0.55 * open;
		}
		color = mix(color, key.rgb * (hg_phase(mu, 0.62) * 0.55 + 0.075) * 2.2 + above * 0.55, veil * 0.62);
	}

	// ---- 体积云 ----
	float height = mix(slab.x, slab.y, 0.35);
	float blur = look == 1 ? 1.6 : 0.0;
	vec4 a = dome(cloud_now, dir, f0.xy, height, blur);
	vec4 b = dome(cloud_before, dir, f1.xy, height, blur);
	vec4 c = mix(b, a, f0.z);
	c.rgb *= c.rgb;
	float hidden = 1.0 - c.a;
	if (hidden > 0.003 || open < 1.0) {
		if (look == 1) {
			// 卡通：圆润干脆的轮廓，云面只分亮、中、暗三层
			float w = 0.03 + 0.05 * (1.0 - open);
			float solid = smoothstep(0.52 - w, 0.52 + w, hidden);
			vec3 per = c.rgb / max(hidden, 1e-3);
			float t = per.r * 0.45 + per.g * 1.1;
			w += 0.22 * low.cast;       // 满天云时改用柔和的过渡，否则较亮的地方会像孤零零的白斑
			t = 0.26 + (0.30 * smoothstep(0.30 - w, 0.30 + w, t) + 0.44 * smoothstep(0.62 - w, 0.62 + w, t)) * mix(1.0, 0.6, low.cast);
			t = mix(t, t * 0.65 + 0.42, smoothstep(0.30, 0.02, key_dir.y));     // 太阳低的时候，云底也被染上暖色
			c.rgb = vec3(t * 0.30, t * 0.85, 0.80) * solid;
			hidden = solid;
		} else if (!AT_CUBEMAP_PASS) {
			// 云图比屏幕粗，用细节噪声把边缘重新勾勒清楚
			vec2 q = dir.xz / (dir.y + 0.12) * 1.15 + f0.xy * 0.3;
			float n = textureLod(sky_noise, q, 0.0).g;
			float edge = hidden * c.a * 4.0;
			float sharp = sat(hidden + (n - 0.66) * edge * 0.20);
			c.rgb *= sharp / max(hidden, 1e-3);
			hidden = sharp;
		}
		// 单次散射在逆光时形成银边；多次散射各个方向接近均匀
		float rim = mix(hg_phase(mu, 0.78), hg_phase(mu, -0.18), 0.36) + hg_phase(mu, 0.35) * 0.25;
		vec3 lit = key.rgb * (c.r * rim + c.g * ISO_PHASE * 1.9 * (0.86 + 0.22 * mu)) * 0.92 + above * (c.b * f1.w);
		// 越远的云越接近空气本身的颜色，融进天际；但仍然挡得住后面的太阳
		float away = exp(-height / (dir.y + 0.012) * 0.021);
		vec3 shown = mix(veil_air, lit / max(hidden, 1e-3), away * open);
		color = mix(color, shown, mix(1.0 - mean.a, hidden, open));
	}

	// ---- 闪电从云里透出来。不画进反射：反射约一秒才刷新一次，闪光会滞留在远山和水面上 ----
	if (flash.w > 0.0 && !AT_CUBEMAP_PASS) {
		float d = max(dot(dir, flash.xyz), 0.0);
		color += vec3(0.62, 0.72, 1.0) * (flash.w * (pow(d, 26.0) * 1.3 + pow(d, 5.0) * 0.30 + 0.035) * (0.10 + c.b * 0.5 + c.g * 0.9));
	}

	// ---- 地平线上的雾，以及地平线以下 ----
	float thick = 1.0 - exp(-mist / (dir.y + 0.035));
	color = mix(color, fog, thick);
	if (eye.y < 0.0) {
		vec3 ground = textureLod(sky_lut, sky_half(sky_uv(eye), 0.0), 0.0).rgb * mix(0.35, 1.0, mean.a);
		color = mix(color, mix(ground, fog, sat(0.25 + mist * 4.0)), smoothstep(0.0, -0.40, eye.y));
	}
	if (tone.y > 0.001 && !AT_CUBEMAP_PASS) {
		color += rainbow_at(dot(dir, sun.xyz)) * key.rgb * (tone.y * 0.11 * smoothstep(0.0, 0.06, eye.y));
	}
	COLOR = max(color, vec3(0.0)) * tone.x;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	COLOR = mix(COLOR * 12.92, 1.055 * pow(max(COLOR, vec3(1e-6)), vec3(1.0 / 2.4)) - 0.055, step(vec3(0.0031308), COLOR));
#endif
}
