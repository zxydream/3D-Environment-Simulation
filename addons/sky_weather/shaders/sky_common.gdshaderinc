// ============================================================================
//  Sky Weather - 公共函数（查找表、云图、天空着色器共用）。长度单位：千米
// ============================================================================

const float GROUND_R = 6360.0;                                  // 地面半径
const float TOP_R = 6460.0;                                     // 大气顶
const vec3 RAYLEIGH = vec3(5.802e-3, 13.558e-3, 33.1e-3);       // 空气分子散射
const float MIE = 3.996e-3;                                     // 气溶胶（灰尘、水汽）散射
const float MIE_EXTINCTION = 4.44e-3;
const vec3 OZONE = vec3(0.650e-3, 1.881e-3, 0.085e-3);          // 臭氧吸收：黄昏的蓝紫色来自它
const float ISO_PHASE = 0.0795775;                              // 1 / 4π

float sat(float x) {
	return clamp(x, 0.0, 1.0);
}

float remap(float v, float a, float b, float c, float d) {
	return c + (v - a) / (b - a) * (d - c);
}

// 高度 h 处的（分子, 气溶胶, 臭氧）相对浓度
vec3 air_at(float h, float haze) {
	return vec3(exp(-h / 8.0), haze * exp(-h / 1.2), max(1.0 - abs(h - 25.0) / 15.0, 0.0));
}

vec3 extinction(vec3 air) {
	return RAYLEIGH * air.x + vec3(MIE_EXTINCTION * air.y) + OZONE * air.z;
}

// 射线与球面的交点距离，没有交点时返回 -1。r 是起点到地心的距离，mu 是射线与天顶夹角的余弦
float to_sphere(float r, float mu, float radius) {
	float d = r * r * (mu * mu - 1.0) + radius * radius;
	if (d < 0.0) {
		return -1.0;
	}
	float s = sqrt(d);
	float near = -r * mu - s;
	return near > 0.0 ? near : -r * mu + s;
}

float rayleigh_phase(float mu) {
	return 0.0596831 * (1.0 + mu * mu);
}

// 气溶胶的前向散射（Cornette-Shanks）
float mie_phase(float mu, float g) {
	float k = 0.1193662 * (1.0 - g * g) / (2.0 + g * g);
	return k * (1.0 + mu * mu) / pow(max(1.0 + g * g - 2.0 * g * mu, 1e-4), 1.5);
}

float hg_phase(float mu, float g) {
	return ISO_PHASE * (1.0 - g * g) / pow(max(1.0 + g * g - 2.0 * g * mu, 1e-4), 1.5);
}

// ---- 透射率表：横向是方向，纵向是高度 ----
vec2 transmittance_uv(float r, float mu) {
	float h = sqrt(TOP_R * TOP_R - GROUND_R * GROUND_R);
	float rho = sqrt(max(r * r - GROUND_R * GROUND_R, 0.0));
	float d = max(-r * mu + sqrt(max(r * r * (mu * mu - 1.0) + TOP_R * TOP_R, 0.0)), 0.0);
	float lo = TOP_R - r;
	return vec2((d - lo) / max(rho + h - lo, 1e-4), rho / h);
}

// ---- 天空表：横向是方位角，纵向是仰角，地平线附近更密。上半张是天空本身，下半张是光源周围的光晕 ----
const float SKY_ROWS = 128.0;

vec2 sky_uv(vec3 d) {
	float e = asin(clamp(d.y, -1.0, 1.0)) / (PI * 0.5);
	return vec2(atan(d.z, d.x) / TAU + 0.5, 0.5 + 0.5 * sign(e) * sqrt(abs(e)));
}

vec3 sky_direction(vec2 uv) {
	float v = uv.y * 2.0 - 1.0;
	float e = sign(v) * v * v * PI * 0.5;
	float a = (uv.x - 0.5) * TAU;
	return vec3(cos(e) * cos(a), sin(e), cos(e) * sin(a));
}

vec2 sky_half(vec2 uv, float part) {
	return vec2(uv.x, (clamp(uv.y * SKY_ROWS, 0.5, SKY_ROWS - 0.5) + part * SKY_ROWS) / (2.0 * SKY_ROWS));
}

// ---- 云图：半球展开成正方形（八面体映射的上半部分），各方向的清晰度接近 ----
vec2 dome_uv(vec3 d) {
	vec2 p = d.xz / (abs(d.x) + abs(d.y) + abs(d.z));
	return vec2(p.x + p.y, p.x - p.y) * 0.5 + 0.5;
}

vec3 dome_direction(vec2 uv) {
	vec2 q = uv * 2.0 - 1.0;
	vec2 p = vec2(q.x + q.y, q.x - q.y) * 0.5;
	return normalize(vec3(p.x, 1.0 - abs(p.x) - abs(p.y), p.y));
}
