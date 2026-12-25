// ============================================================================
//  River Water - 水面着色器主体
//  外层 .gdshader 只负责选档：
//    RIVER_LEVEL     0 低 / 1 中 / 2 高
//    RIVER_TOON      卡通
//    RIVER_LOW_POLY  低多边形
//    RIVER_SOLID     不透明层，只画深水处（低档专用）
//
//  低、中档不读取屏幕画面，也不读取深度缓冲：水深、流向、泡沫位置都来自载入时
//  烘焙好的 river_map，河底由着色器按折射光线自己画出来。只有高档才做屏幕空间
//  折射和倒影。
//
//  低档把河面拆成两层：深水处不透明，岸边和石头周围一圈半透明。不透明的水面直接
//  代替了河底的着色，所以整条河几乎不增加 GPU 开销。
//
//  远处的河段由脚本换成低档。中、高档在换档距离以内就逐渐变成低档的画面（far 从 0 到 1），
//  换档的那一刻两者逐像素相同，看不出切换。改动任何一档的公式时，要保证 far = 1 时仍然一致。
// ============================================================================
#include "river_common.gdshaderinc"

const float MEAN_FLOW = 0.8;     // 整体平移占流速的比例，与脚本一致
const mat2 TURN = mat2(vec2(0.79, 0.61), vec2(-0.61, 0.79));

group_uniforms runtime;
uniform sampler2D river_map : filter_linear, repeat_disable;       // RG 流向倍率，B 水深（米），A 泡沫
uniform sampler2D ripple_tex : filter_linear_mipmap, repeat_enable;        // RG 坡度，B 高度，A 泡沫花纹
uniform sampler2D caustic_tex : filter_linear_mipmap, repeat_enable;
uniform sampler2D bed_tex : source_color, filter_linear_mipmap, repeat_enable;
#if RIVER_LEVEL == 1
// 各向异性过滤只用在近处的河底（斜着看时卵石更清楚）。波纹不用：循环交界处的坐标会突变，开了只会白白变慢
uniform sampler2D bed_sharp : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
#endif
uniform sampler2D touch_tex : filter_linear, repeat_disable;       // 物体激起的涟漪：RG 坡度，B 聚光，A 泡沫
uniform vec4 touch_window;       // 中心 x、中心 s、1/宽、1/长；全 0 = 没有涟漪
uniform float river_length = 10.0;
uniform float map_reach = 2.0;   // river_map 覆盖的半宽
uniform vec4 drift;              // 两层波纹的整体平移（贴图单位）
uniform float cycle;             // 流动贴图的循环进度 0..1
uniform float swing = 2.0;       // 一个循环里水流走过的距离（米）
uniform vec3 wave_phase;
uniform float see_through = 0.0; // 浅水处透出真实河底的程度
uniform float see_deep = 0.0;    // 深水处透出水下真实物体的程度
uniform float shoal = 0.14;      // 由浅水过渡到深水的水深
uniform float edge_fade = 0.03;  // 岸线处由透明到不透明的水深
uniform float rim = 1e9;         // 两层的分界水深。中、高档只有一层，分界在无穷远
uniform vec2 lod_fade = vec2(1e8, 2e8);    // 从多远开始过渡到低档、到多远完全变成低档

group_uniforms weather;           // 由天气插件写入，见 River3D._on_weather。不下雨时雨圈的计算全部跳过
uniform float rain = 0.0;        // 雨势 0..1
uniform float rain_drift = 0.0;  // 雨圈随水流走过的距离（米）
uniform float rise = 0.0;        // 水位上涨（米）
uniform float murk = 0.0;        // 被雨水冲浑的程度
uniform float snow_cover = 0.0;  // 岸上的积雪

group_uniforms ice;               // 见 River3D._update_ice。没有结冰时整段跳过
uniform float ice = 0.0;         // 0 没有冰，1 整条河封冻，再往上冰越来越厚
uniform sampler2D heat_map : filter_linear, repeat_disable, hint_default_black;    // G = 被火烤化了多少，由 HeatField3D 写入
uniform vec4 heat_window = vec4(0.0);

group_uniforms look;
uniform vec3 water_color : source_color = vec3(0.045, 0.17, 0.155);
uniform vec3 shallow_color : source_color = vec3(0.42, 0.78, 0.72);
uniform float clarity = 1.7;
uniform float ripple_strength = 0.62;
uniform float ripple_size = 2.4;
uniform float wave_height = 0.014;
uniform float refraction = 1.0;
uniform float reflection = 1.0;
uniform float sparkle = 1.0;
uniform float bank_height = 0.45;
uniform vec3 bank_color : source_color = vec3(0.16, 0.24, 0.08);
uniform float foam_amount = 0.85;
uniform vec3 foam_color : source_color = vec3(0.93, 0.96, 0.95);
uniform float caustics = 1.0;
uniform vec3 bed_tint : source_color = vec3(1.0);
uniform float bed_size = 2.2;
uniform float glow = 0.0;
uniform vec3 glow_color : source_color = vec3(0.15, 0.85, 0.95);

varying vec2 v_river;            // 河道坐标（米）：x 横向，y 顺流
varying float v_half;            // 河宽的一半
varying vec3 v_wave;             // 起伏高度，起伏坡度
varying vec2 v_vary;             // 循环相位偏移，波纹强弱分布
#ifdef RIVER_LOW_POLY
varying flat vec4 v_face;        // 每个折面一个取值：水深、泡沫……
varying flat vec3 v_eye;         // 每个折面一个视线方向，面内颜色才是均匀的
#endif
// 片元 -> 光照
varying vec3 v_up;
varying vec3 v_sun;              // 直射光对水体的增益（焦散）
varying vec2 v_gloss;            // 高光粗糙度、强度
#if RIVER_LEVEL == 2
varying vec3 v_seen;             // 屏幕折射取到的河底，已经带光照
#endif

// 物体激起的涟漪：xy 坡度，z 聚光，w 泡沫。模拟窗口的边缘淡出
vec4 touch_at(vec2 p) {
	if (touch_window.w <= 0.0) {
		return vec4(0.0);
	}
	vec2 q = (p - touch_window.xy) * touch_window.zw;
	vec2 e = smoothstep(vec2(0.5), vec2(0.45), abs(q));
	return texture(touch_tex, q + 0.5) * (e.x * e.y);
}

// 雨点落在水面激起的一圈圈涟漪：xy 坡度，z 波峰（风格化水面用它画白圈）。
// 几层大小不同的格子叠加，每格每个周期落一滴，格子随水流漂走。
// 小到看不清的圈先淡出，由更大的粗糙度代替，远处不会闪烁。
#if defined(RIVER_TOON) || defined(RIVER_LOW_POLY)
const int RAIN_LAYERS = 2;
const float RAIN_CELL = 0.95;
#else
const int RAIN_LAYERS = 2 + RIVER_LEVEL;
const float RAIN_CELL = 0.44 + 0.08 * float(RIVER_LEVEL);
#endif

vec3 rain_rings(vec2 p, float pixel) {
	vec3 sum = vec3(0.0);
	p.y -= rain_drift;
	float cell = RAIN_CELL;
	for (int i = 0; i < RAIN_LAYERS; i++) {
		float len = 0.085 * cell + 0.012;                    // 波长（米）
		float clear = 1.0 - smoothstep(0.20, 0.50, pixel / len);
		vec2 q = p / cell + vec2(3.7, 9.1) * float(i);
		q.x += 0.5 * mod(floor(q.y), 2.0);                   // 隔行错开，看不出格子
		vec2 id = floor(q);
		vec3 h = fract(id.xyx * vec3(0.1031, 0.1030, 0.0973));
		h += dot(h, h.yxz + 33.33);
		h = fract((h.xxy + h.yzz) * h.zyx);
		float beat = TIME * (0.95 + 0.6 * h.x) + h.y * 9.0;
		float n = floor(beat);
		float age = beat - n;
		vec3 g = fract(h.yzx * 57.3 + n * vec3(0.317, 0.713, 0.529));     // 每个周期换一个落点
		vec2 d = q - id - 0.33 - 0.34 * g.xy;
#ifdef RIVER_LOW_POLY
		float l = max(abs(d.x) * 0.866 + abs(d.y) * 0.5, abs(d.y));       // 低多边形里是六边形的圈
#else
		float l = length(d);
#endif
		float x = (l - age * 0.33) * cell / len;             // 离波前几个波长：圈外干脆，圈内拖着几道余波
		float envelope = exp(-x * x * (x > 0.0 ? 3.2 : 0.55)) * (1.0 - age) * (1.0 - age) * smoothstep(0.0, 0.06, age) * step(g.z, rain) * clear;
		sum += vec3(d / max(l, 1e-3) * -sin(x * TAU), cos(x * TAU)) * envelope;
		cell *= 0.66;
	}
	return sum;
}

// 这个像素归另一层画。用静止时的水深来分，脚本切分网格时才能用同一个标准
bool other_layer(float still_depth) {
#ifdef RIVER_SOLID
	return still_depth < rim;
#else
	return still_depth >= rim;
#endif
}

// 到两层的分界处平滑地变为 0，两层的颜色才接得上
float fade_out(float still_depth, float limit) {
#ifdef RIVER_SOLID
	return 0.0;
#else
	return 1.0 - smoothstep(limit * 0.35, limit, still_depth);
#endif
}

// 这里要冷到什么程度才结冰：岸边的浅水最先，水深的地方其次，急流最后
float ice_need(vec2 p, vec4 m) {
	float drift_noise = textureLod(ripple_tex, p * 0.061, 0.0).b + 0.5 * textureLod(ripple_tex, p.yx * 0.17 + 0.3, 0.0).b;
	return clamp(0.05 + 0.60 * smoothstep(0.0, 1.1, m.b) + 0.22 * sat(m.a) + (drift_noise - 0.75) * 0.30, 0.02, 0.92);
}

// 0 = 所选的画质，1 = 与低档完全一样
float far_at(vec3 view_pos) {
	return smoothstep(lod_fade.x, lod_fade.y, length(view_pos));
}

vec2 map_uv(vec2 p) {
	return vec2(p.x / map_reach * 0.5 + 0.5, p.y / river_length);
}

// 岸边和浅滩没有起伏的空间，急流处起伏更大
float wave_room(vec4 m) {
	return wave_height * smoothstep(0.0, 0.3, m.b) * (1.0 + 2.0 * m.a);
}

#ifndef RIVER_LOW_POLY
// 该像素处水面起伏的高度和坡度。近处直接用顶点上算好的；远处网格稀疏，改为逐像素计算，
// 并滤掉比像素还小的波，不会闪烁
vec3 wave_here(vec3 from_mesh, vec2 p, vec4 m, float pixel, float far) {
	if (far <= 0.0) {
		return from_mesh;
	}
	vec3 share = WAVE_SHARE * (1.0 - smoothstep(vec3(0.8), vec3(2.6), WAVE_K * pixel));
	return mix(from_mesh, river_wave(p, wave_phase, share) * wave_room(m), far);
}
#endif

void vertex() {
	v_river = UV;
	v_half = UV2.x;
	vec4 m = textureLod(river_map, map_uv(UV), 0.0);
	float far = far_at((MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz);
	v_wave = river_wave(UV, wave_phase, WAVE_SHARE) * wave_room(m);
	if (ice > 0.0) {
		float need = ice_need(UV, m);
		v_wave *= 1.0 - smoothstep(need - 0.05, need + 0.03, ice);      // 冰底下的水不再起伏
	}
#ifdef RIVER_LOW_POLY
	VERTEX += NORMAL * (v_wave.x + rise);
#else
	VERTEX += NORMAL * (v_wave.x * (1.0 - far) + rise);   // 远处只保留明暗上的起伏，见 wave_here
#endif
	vec2 q = UV * vec2(0.9, 0.55);
	v_vary = vec2(
			0.5 * sin(q.x + 1.7 * q.y) + 0.37 * sin(1.9 * q.y - 1.3 * q.x + 2.0),
			0.5 + 0.28 * sin(1.1 * q.x + 1.6 * q.y - wave_phase.x * 0.23) + 0.22 * sin(2.3 * q.y - 1.9 * q.x + 1.0));
	// 远处换成平缓得多的分布，稀疏的网格也能准确插值
	v_vary = mix(v_vary, vec2(0.8 * sin(0.18 * UV.x + 0.26 * UV.y), 0.5 + 0.35 * sin(0.31 * UV.y - 0.22 * UV.x + 1.0)), far);
#ifdef RIVER_LOW_POLY
	v_face = m;
	v_eye = -(MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
#endif
}

// 顺着水流移动的贴图。两组交替淡入淡出，图案不会被越拉越长；
// 整体平移已经在 drift 里，这里只处理各处流速与平均值的差别，所以几乎看不出循环。
struct Ripple {
	vec2 slope;
	vec2 broad;      // 只含较大的波，用来折射：细碎的波会把河底搅成毛刺
	float foam;
};

Ripple flow_ripple(vec2 p, vec2 flow, float phase, float far) {
	vec2 rest = (flow - vec2(0.0, MEAN_FLOW)) * swing;
	float c0 = fract(cycle + phase);
	float c1 = fract(c0 + 0.5);
	float w = abs(c0 * 2.0 - 1.0);
	float keep = inversesqrt(w * w + (1.0 - w) * (1.0 - w));     // 混合时不丢失波纹强度
	vec2 p0 = p - rest * (c0 - 0.5);
	vec2 p1 = p - rest * (c1 - 0.5);
	float k = 1.0 / ripple_size;
	vec4 a = mix(texture(ripple_tex, p0 * k - drift.xy), texture(ripple_tex, p1 * k - drift.xy + vec2(0.43, 0.27)), w);
	Ripple r;
	r.slope = (a.rg * 2.0 - 1.0) * keep;
	k *= 2.63;
#if RIVER_LEVEL == 0
	vec4 b = texture(ripple_tex, TURN * p * k - drift.zw);
	b.rg = b.rg * 2.0 - 1.0;
#else
	float v = w * (1.0 - far);    // far = 1 时只剩低档的那一次采样
	vec4 b = mix(texture(ripple_tex, TURN * mix(p0, p, far) * k - drift.zw), texture(ripple_tex, TURN * p1 * k - drift.zw + vec2(0.31, 0.71)), v);
	b.rg = (b.rg * 2.0 - 1.0) * inversesqrt(v * v + (1.0 - v) * (1.0 - v));
#endif
	b.rg = b.rg * TURN;
	r.broad = r.slope * 0.80 + b.rg * 0.12;
	r.slope = r.slope * 0.78 + b.rg * (0.55 + 0.45 * rain);        // 雨点把水面打得更碎
	// 泡沫花纹：大块分布 × 细小气泡。混合会让数值向中间集中，按混合程度拉开，泡沫量才不会忽多忽少
	float f = mix(a.a, b.a, 0.55);
	float mixed = 0.55 + 1.5 * w * (1.0 - w);
	r.foam = mix(f, f < 0.5 ? 2.0 * f * f : 1.0 - 2.0 * (1.0 - f) * (1.0 - f), mixed);
	return r;
}

#if RIVER_LEVEL == 2
uniform sampler2D screen_tex : hint_screen_texture, filter_linear, repeat_disable;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;

// 该像素处不透明物体离相机多远（沿视线轴）
float scene_distance(vec2 uv, mat4 inv_projection) {
	float z = textureLod(depth_tex, uv, 0.0).r;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	z = z * 2.0 - 1.0;
#endif
	vec4 v = inv_projection * vec4(uv * 2.0 - 1.0, z, 1.0);
	return -v.z / v.w;
}

vec2 to_screen(vec3 view_pos, mat4 projection) {
	vec4 c = projection * vec4(view_pos, 1.0);
	return c.xy / c.w * 0.5 + 0.5;
}

// 从 from 偏移到 to，但不越出屏幕：离边缘越近，偏移收得越小，画面边上既没有硬边也不会拉成条纹
vec2 stay_on_screen(vec2 from, vec2 to) {
	vec2 shift = to - from;
	vec2 room = 0.5 * max(mix(from, 1.0 - from, step(0.0, shift)), 1e-4);
	vec2 x = abs(shift) / room;
	return from + sign(shift) * room * mix(x, 1.0 - 0.5 * exp(1.0 - 2.0 * x), step(0.5, x));
}
#endif

// ---- 冰 ----------------------------------------------------------------------
// 返回：x 这里有没有冰（0..1），y 冰的厚度（0..1），z 冰的边缘
vec3 ice_here(vec2 p, vec4 m, vec3 view_pos, mat4 to_world) {
	float cold = ice;
	if (heat_window.z > 0.0) {
		vec2 uv = ((to_world * vec4(view_pos, 1.0)).xz - heat_window.xy) * heat_window.zw;
		if (all(greaterThan(uv, vec2(0.0))) && all(lessThan(uv, vec2(1.0)))) {
			cold *= 1.0 - textureLod(heat_map, uv, 0.0).g;
		}
	}
	float over = cold - ice_need(p, m);
	float aa = max(fwidth(over), 0.004);
	return vec3(smoothstep(0.0, aa * 1.5 + 0.012, over), sat(over * 2.2), smoothstep(0.0, 0.01, over) * (1.0 - smoothstep(0.015, 0.05, over)));
}

struct Ice {
	vec3 color;      // 线性
	vec2 slope;
	float rough;
	float shine;
};

// 薄冰发暗、透着水色；越厚越白，出现裂纹，雪在上面积起来
Ice ice_look(vec2 p, vec3 layer, vec3 water, float snow_noise) {
	Ice r;
	float cloud = texture(ripple_tex, p * 0.13).b;
	float web = texture(caustic_tex, p * 0.115 + cloud * 0.05).r;
	float fine = texture(caustic_tex, p.yx * 0.31 + 0.4).r;
	float crack = smoothstep(0.50, 0.80, web) * 0.75 + smoothstep(0.58, 0.85, fine) * 0.35;
	float thick = layer.y;
	float swept = smoothstep(0.42, 0.70, texture(ripple_tex, p * vec2(0.031, 0.047) + 0.3).b);      // 风把雪吹开，露出几片冰
	float snow = smoothstep(0.0, 0.25, snow_cover * smoothstep(0.10, 0.85, thick) * 1.30 - (1.0 - snow_noise) * 0.75 - swept * 0.95);
#if defined(RIVER_TOON) || defined(RIVER_LOW_POLY)
	r.color = mix(mix(water, vec3(0.42, 0.68, 0.82), 0.55), vec3(0.66, 0.85, 0.94), step(0.35, thick));
	r.color = mix(r.color, vec3(0.88, 0.95, 1.0), step(0.55, crack) * step(0.2, thick) * 0.8);
	snow = step(0.5, snow);
	r.slope = vec2(0.0);
#else
	r.color = mix(water * 0.75 + vec3(0.020, 0.034, 0.040), vec3(0.36, 0.49, 0.55), sat(thick * (0.55 + 0.75 * cloud)));
	r.color = mix(r.color, vec3(0.70, 0.79, 0.84), sat(crack) * smoothstep(0.05, 0.6, thick) * 0.55);
	r.slope = (texture(ripple_tex, p * 0.21 + 0.17).rg * 2.0 - 1.0) * 0.035;
#endif
	r.color = mix(r.color, vec3(0.72, 0.80, 0.86), layer.z * 0.6);
	r.color = mix(r.color, vec3(0.80, 0.85, 0.93), snow);
	r.rough = mix(mix(0.10, 0.26, thick), 0.85, snow);
	r.shine = mix(0.5, 0.25, snow);
	return r;
}

#if defined(RIVER_TOON) || defined(RIVER_LOW_POLY)
#include "river_stylized.gdshaderinc"
#else
#include "river_realistic.gdshaderinc"
#endif
