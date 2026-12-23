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
