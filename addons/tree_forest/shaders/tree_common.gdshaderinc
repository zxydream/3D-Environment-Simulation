// ============================================================================
//  Tree Forest - 树皮、树叶、远景面片共用的参数和函数
//  所有参数由 TreeField3D 自动写入。三种材质用同一套风、天气、颜色，远近切换时才对得上
// ============================================================================

group_uniforms species;
uniform float tree_height = 9.0;
uniform vec3 leaf_dark : source_color = vec3(0.13, 0.20, 0.055);
uniform vec3 leaf_light : source_color = vec3(0.37, 0.48, 0.13);
uniform vec3 autumn_a : source_color = vec3(0.78, 0.47, 0.10);
uniform vec3 autumn_b : source_color = vec3(0.62, 0.17, 0.06);
uniform vec3 translucency_color : source_color = vec3(0.62, 0.78, 0.18);
uniform float translucency = 0.9;
uniform vec3 bark_dark : source_color = vec3(0.17, 0.135, 0.105);
uniform vec3 bark_light : source_color = vec3(0.47, 0.40, 0.33);
uniform vec3 blossom_color : source_color = vec3(0.95, 0.80, 0.84);
uniform float blossom_ratio : hint_range(0.0, 1.0) = 0.0;     // 每一百棵里有多少棵会开花
uniform float autumn : hint_range(0.0, 1.0) = 0.0;
uniform float spring : hint_range(0.0, 1.0) = 0.0;            // 1 = 刚长出来的嫩叶
uniform float bloom : hint_range(0.0, 1.0) = 0.0;             // 花开了多少
uniform float leaf_amount : hint_range(0.0, 1.0) = 1.0;
uniform float brightness = 1.0;
uniform sampler2D noise_map : filter_linear_mipmap, repeat_enable, hint_default_white;

group_uniforms wind;
uniform vec2 wind_direction = vec2(1.0, 0.0);
uniform float wind_strength = 0.35;
uniform float wind_gust = 0.6;
uniform float wind_travel = 0.0;

group_uniforms weather;
uniform float wetness : hint_range(0.0, 1.0) = 0.0;
uniform float rain : hint_range(0.0, 1.0) = 0.0;
uniform float snow_cover : hint_range(0.0, 1.0) = 0.0;

group_uniforms lod;
uniform vec4 lod_distance = vec4(16.0, 36.0, 62.0, 70.0);   // 0→1、1→2、远景面片开始出现、完全接手
uniform vec2 lod_keep = vec2(0.5, 0.24);
uniform vec2 shadow_fade = vec2(24.0, 30.0);                // 真实阴影在这段距离内淡出，之后用解析遮蔽

group_uniforms fire;          // 由 HeatField3D 写入，见 TreeField3D._on_heat
uniform sampler2D heat_map : filter_nearest, repeat_disable, hint_default_black;     // B = 树根所在的这一格什么时候点着
uniform vec4 heat_window = vec4(0.0);
uniform float heat_now = 0.0;

#define WIND_TILE 90.0       // 风浪贴图一格几米

float sat(float x) {
	return clamp(x, 0.0, 1.0);
}

vec3 to_linear(vec3 c, bool is_srgb) {
	return is_srgb ? mix(c / 12.92, pow((max(c, vec3(0.0)) + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), c)) : c;
}

vec3 from_linear(vec3 c, bool is_srgb) {
	return is_srgb ? mix(c * 12.92, 1.055 * pow(max(c, vec3(1e-6)), vec3(1.0 / 2.4)) - 0.055, step(vec3(0.0031308), c)) : c;
}

// 每棵树自己的随机数。从贴图里取，坐标有微小误差时结果也几乎不变，网格和远景面片才会同色
vec4 tree_random(vec3 origin) {
	return textureLod(noise_map, origin.xz * 0.0373 + 0.5, 0.0);
}

// 这棵树开了多少花
float tree_bloom(vec4 rnd) {
	return bloom > 0.0 ? bloom * step(fract(rnd.r * 5.0 + rnd.b * 9.0), blossom_ratio) : 0.0;
}

// 这棵树上还有多少叶子（开花时算上花）：每棵树发芽、落叶有早有晚，先变黄的先落
float tree_foliage(vec4 rnd, float bloomed) {
	return max(sat(leaf_amount * 1.5 - 0.5 * (1.0 - rnd.g)), bloomed * 0.92);
}

// 整棵树的弯曲：阵风从上风处一路推过来。返回树顶处的水平位移（米）
vec2 trunk_bend(vec3 origin, vec4 rnd, float time) {
	vec2 perp = vec2(-wind_direction.y, wind_direction.x);
	vec2 at = vec2(dot(origin.xz, wind_direction) - wind_travel, dot(origin.xz, perp) * 0.6) / WIND_TILE;
	float gust = smoothstep(0.25, 0.9, textureLod(noise_map, at, 0.0).r);
	float push = wind_strength * (0.35 + wind_gust * gust);
	float slow = sin(time * (0.75 + 0.35 * rnd.g) + rnd.b * TAU);
	float slow2 = sin(time * (1.10 + 0.40 * rnd.b) + rnd.g * TAU);
	return (wind_direction * push * (0.72 + 0.28 * slow) + perp * push * 0.20 * slow2) * tree_height * 0.055;
}

// 枝条的摆动：每根主枝有自己的相位
vec3 limb_sway(float phase, float amount, vec2 bend, float time) {
	float push = length(bend) / (tree_height * 0.055) + 0.04;
	float a = time * (1.7 + 0.9 * phase) + phase * 41.0;
	return vec3(wind_direction.x, 0.0, wind_direction.y) * (sin(a) * amount * push * 0.42)
			+ vec3(0.0, 1.0, 0.0) * (sin(a * 1.31 + 1.0) * amount * push * 0.30);
}

// 这棵树烧了几秒。没着火时是很大的负数
float burn_age(vec3 origin) {
	vec2 uv = (origin.xz - heat_window.xy) * heat_window.zw;
	if (heat_window.z <= 0.0 || any(lessThan(uv, vec2(0.0))) || any(greaterThanEqual(uv, vec2(1.0)))) {
		return -1000.0;
	}
	ivec2 size = textureSize(heat_map, 0);
	return heat_now - texelFetch(heat_map, min(ivec2(uv * vec2(size)), size - 1), 0).b;
}

// 焦黑里的暗红余烬，慢慢冷下去
vec3 ember_glow(float t, float grain) {
	return vec3(2.0, 0.40, 0.04) * (smoothstep(0.0, 1.5, t) * (1.0 - smoothstep(6.0, 20.0, t)) * smoothstep(0.55, 0.80, grain));
}

const float TWIG_TONE = 0.30;                          // 细枝的深浅，tree_shot 里用同一个值
const vec3 TWIG_TINT = vec3(1.06, 1.00, 0.84);         // 细枝比树干偏暖，否则在蓝天下白桦的枝头会发紫

vec3 bark_color(float tone) {
	return mix(bark_dark, bark_light, tone);
}

// tone 单片叶子的深浅，rnd 整棵树的差异，ao 藏在树冠里的程度，bloomed 这棵树开了多少花
vec3 leaf_color(float tone, vec4 rnd, float ao, float cluster, float bloomed, bool is_srgb) {
	float v = sat(tone * 0.62 + (cluster - 0.5) * 0.26 + (rnd.a - 0.5) * 0.35 + (ao - 0.6) * 0.45 + 0.12);
	vec3 c = mix(to_linear(leaf_dark, is_srgb), to_linear(leaf_light, is_srgb), v);
	c *= vec3(1.0 + (rnd.r - 0.5) * 0.40, 1.0 + (rnd.r - 0.5) * 0.10, 1.0 - (rnd.r - 0.5) * 0.30);
	c *= mix(vec3(1.0), vec3(1.50, 1.36, 1.05), spring);       // 嫩叶薄，颜色浅而偏黄
	if (autumn > 0.0) {
		// 每棵树变色有早有晚，同一棵树上也是外层先变
		float turned = smoothstep(0.0, 0.35, autumn * 1.6 - rnd.g * 0.75 - (1.0 - ao) * 0.25 - cluster * 0.15);
		vec3 warm = mix(to_linear(autumn_a, is_srgb), to_linear(autumn_b, is_srgb), sat(rnd.b * 1.3 - 0.25 + (cluster - 0.5) * 0.5));
		c = mix(c, warm * (0.42 + 0.68 * v), turned);
	}
	if (bloomed > 0.0) {
		c = mix(c, to_linear(blossom_color, is_srgb) * (0.60 + 0.60 * v), smoothstep(0.0, 0.3, bloomed * 1.3 - cluster));
	}
	return c * brightness;
}

// 透过叶子的光是什么颜色
vec3 leaf_through(vec3 c, float bloomed, bool is_srgb) {
	return mix(to_linear(translucency_color, is_srgb) * mix(vec3(1.0), c * 4.0, sat(autumn)), c * 1.2, bloomed);
}

// 朝上、露在外面的地方先积雪
float snow_on(vec3 n_world, float ao, float grain) {
	return snow_cover > 0.0 ? smoothstep(0.0, 0.40, snow_cover * 1.25 - (1.0 - grain) * 0.7 * (1.0 - 0.6 * snow_cover)) * smoothstep(-0.40, 0.70, n_world.y + (grain - 0.5) * 1.7) * smoothstep(0.15, 0.70, ao) : 0.0;
}

vec3 snow_color(bool is_srgb) {
	return vec3(0.80, 0.85, 0.93);
}

// 没有真实阴影的地方，树冠自己挡住多少光
float crown_shade(float ndl, float ao) {
	return smoothstep(-0.65, 0.55, ndl) * mix(0.42, 1.0, ao * ao);
}
