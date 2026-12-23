// ============================================================================
//  River Water - 公共函数
// ============================================================================

float sat(float x) {
	return clamp(x, 0.0, 1.0);
}

// Compatibility 渲染器里颜色参数和颜色贴图是 sRGB 值，其它渲染器是线性值。
// 先换到线性空间调色，输出前再换回去，三种渲染器的画面才一致。
// 参数传内置常量 OUTPUT_IS_SRGB：Forward+ / Mobile 下编译时就被消掉，没有开销。
vec3 to_linear(vec3 c, bool is_srgb) {
	return is_srgb ? mix(c / 12.92, pow((max(c, vec3(0.0)) + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), c)) : c;
}

vec3 from_linear(vec3 c, bool is_srgb) {
	return is_srgb ? mix(c * 12.92, 1.055 * pow(max(c, vec3(1e-6)), vec3(1.0 / 2.4)) - 0.055, step(vec3(0.0031308), c)) : c;
}

// 水面起伏：三列方向不同的小波。返回 (高度, 横向坡度, 顺流坡度)，振幅为 1。
// 相位由脚本累加，浮力计算用的是同一组数值，漂浮物才会贴着水面起伏。
const vec2 WAVE_A = vec2(0.92, 3.58);
const vec2 WAVE_B = vec2(-2.99, 5.18);
const vec2 WAVE_C = vec2(7.18, 5.39);
const vec3 WAVE_K = vec3(3.70, 5.98, 8.98);          // 各列波的 2π / 波长
const vec3 WAVE_SHARE = vec3(0.50, 0.32, 0.18);

// share 是三列波各自的比例。
vec3 river_wave(vec2 p, vec3 phase, vec3 share) {
	vec3 q = vec3(dot(p, WAVE_A), dot(p, WAVE_B), dot(p, WAVE_C)) - phase;
	vec3 s = sin(q) * share;
	vec3 c = cos(q) * share;
	return vec3(s.x + s.y + s.z, c.x * WAVE_A + c.y * WAVE_B + c.z * WAVE_C);
}
