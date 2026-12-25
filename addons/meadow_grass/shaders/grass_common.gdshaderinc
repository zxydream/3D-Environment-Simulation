// ============================================================================
//  Meadow Grass - 公共函数（草叶 / 地面 / 压草模拟 三个着色器共用）
// ============================================================================

#define MAX_BODIES 24   // 同时影响草地的物体上限（每块草地各自计算，超出时取离镜头最近的）
#define MAX_WAVES 4     // 同时存在的冲击波上限

float sat(float x) {
	return clamp(x, 0.0, 1.0);
}

// Compatibility 渲染器里颜色参数和颜色贴图是 sRGB 值，其它渲染器是线性值。
// 所有调色都先换到线性空间计算，输出前再换回去，三种渲染器的画面才会一致。
// 参数传内置常量 OUTPUT_IS_SRGB：Forward+ / Mobile 下编译时就被消掉，没有开销。
vec3 to_linear(vec3 c, bool is_srgb) {
	return is_srgb ? mix(c / 12.92, pow((max(c, vec3(0.0)) + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), c)) : c;
}

vec3 from_linear(vec3 c, bool is_srgb) {
	return is_srgb ? mix(c * 12.92, 1.055 * pow(max(c, vec3(1e-6)), vec3(1.0 / 2.4)) - 0.055, step(vec3(0.0031308), c)) : c;
}

// ---- 火和热 ----
// 由 HeatField3D 写入，见 GrassField3D._on_heat。贴图里 R 是这里什么时候点着，G 是雪化了多少
uniform sampler2D heat_map : filter_linear, repeat_disable, hint_default_black;
uniform vec4 heat_window = vec4(0.0);        // 左上角 x、z，1/长，1/宽。全 0 = 场景里没有火
uniform float heat_now = 0.0;

// x = 已经烧了几秒（没着火时是很大的负数），y = 雪化了多少。
// wobble 是 -0.5..0.5 的噪声：把取样点推歪一点，火线和焦土的边缘才不会沿着格子走
vec2 heat_at(vec2 p, vec2 wobble) {
	vec2 uv = (p + wobble * 0.9 - heat_window.xy) * heat_window.zw;
	if (heat_window.z <= 0.0 || any(lessThan(uv, vec2(0.0))) || any(greaterThan(uv, vec2(1.0)))) {
		return vec2(-1000.0, 0.0);
	}
	vec2 h = textureLod(heat_map, uv, 0.0).rg;
	return vec2(heat_now - h.x, h.y);
}

// 整数哈希：同一根草在不同渲染通道、不同 LOD 下得到完全一致的随机数（不会闪烁/错位）
vec3 hash_u3(uvec3 v) {
	v = v * uvec3(1664525u) + uvec3(1013904223u);
	v.x += v.y * v.z;
	v.y += v.z * v.x;
	v.z += v.x * v.y;
	v = v ^ (v >> uvec3(16u));
	v.x += v.y * v.z;
	v.y += v.z * v.x;
	v.z += v.x * v.y;
	return vec3(v >> uvec3(8u)) * (1.0 / 16777215.0);
}

// 世界坐标 -> 压草贴图 UV。window = (中心.x, 中心.z, 1/边长, 1/边长)
vec2 interaction_uv(vec2 world_xz, vec4 window) {
	return (world_xz - window.xy) * window.zw + 0.5;
}

// 雨点落在水洼里的涟漪，返回水面坡度。每个小格子每个周期落一滴，三层错开叠加
vec2 rain_rings(vec2 p, float time, float amount) {
	vec2 slope = vec2(0.0);
	for (int i = 0; i < 3; i++) {
		float k = float(i);
		vec2 q = p * (5.5 + k * 1.9) + vec2(3.7, 9.1) * k;
		vec2 id = floor(q);
		vec3 h = fract(sin(vec3(dot(id, vec2(127.1, 311.7)), dot(id, vec2(269.5, 183.3)), dot(id, vec2(419.2, 371.9))) + k) * 43758.5453);
		float beat = time * (1.1 + 0.8 * h.x) + h.y * 9.0;
		float n = floor(beat);
		float age = beat - n;
		vec3 g = fract(h.yzx * 57.3 + n * vec3(0.317, 0.713, 0.529));      // 每个周期换一个位置
		vec2 d = q - id - 0.32 - 0.36 * g.xy;
		float l = length(d);
		float front = l - age * 0.31;
		slope += d / max(l, 1e-3) * (sin(front * 58.0) * exp(-front * front * 380.0) * (1.0 - age) * (1.0 - age) * step(g.z, amount));
	}
	return slope;
}

// ---- 风格化配色（草叶和地面共用同一套函数，草根才能无缝融进地面）----

// 色调 0..1：大块色斑 + 沿草叶的渐变
float stylized_tone(float t, float offset, float gradient) {
	return 0.5 * (1.0 - gradient) + gradient * t + offset;
}

// 分成几个色阶，交界处只留一个像素的过渡
float band_tone(float v, float steps, float aa) {
	if (steps < 1.5) {
		return sat(v);
	}
	float s = sat(v) * steps;
	float w = clamp(aa * steps, 0.02, 0.5);
	float k = floor(s - 0.5) + smoothstep(0.5 - w, 0.5 + w, fract(s - 0.5));
	return sat(k / (steps - 1.0));
}

// 三色渐变：根 -> 中 -> 尖
vec3 stylized_ramp(float v, vec3 root, vec3 mid, vec3 tip) {
	return v < 0.5 ? mix(root, mid, v * 2.0) : mix(mid, tip, v * 2.0 - 1.0);
}
