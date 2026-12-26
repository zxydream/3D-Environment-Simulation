// ============================================================================
//  Wildlife - 所有小生物共用的参数和函数，参数由 Wildlife3D 写入。
//  飞到哪里、翅膀什么姿势，全部由 clock 直接算出来，脚本不用逐帧逐只更新
// ============================================================================

uniform float clock = 0.0;                 // 秒，和脚本同一个时钟
uniform int look = 0;                      // 0 写实 1 卡通 2 低多边形
uniform float activity = 1.0;              // 此时此地该有多少只（0–1）
uniform vec2 wind = vec2(0.0);             // 风，米/秒
uniform vec4 threats[4];                   // 正在靠近的东西：位置，半径
uniform int threat_count = 0;
uniform float size = 1.0;
uniform float reach = 26.0;                // 远到这里就看不见了

float sat(float x) {
	return clamp(x, 0.0, 1.0);
}

vec3 from_linear(vec3 c, bool is_srgb) {
	return is_srgb ? mix(c * 12.92, 1.055 * pow(max(c, vec3(1e-6)), vec3(1.0 / 2.4)) - 0.055, step(vec3(0.0031308), c)) : c;
}

vec3 to_linear(vec3 c, bool is_srgb) {
	return is_srgb ? mix(c / 12.92, pow((max(c, vec3(0.0)) + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), c)) : c;
}

// 三个随机数（0–1）。同样的输入总得到同样的结果，生物的行程全靠它
vec3 luck3(float a, float b, float d) {
	uvec3 q = uvec3(uint(int(floor(a)) + 32768), uint(int(b * 65535.0) + 7), uint(int(floor(d)) + 991));
	q = q * 1664525u + 1013904223u;
	q.x += q.y * q.z; q.y += q.z * q.x; q.z += q.x * q.y;
	q ^= q >> 16u;
	q.x += q.y * q.z; q.y += q.z * q.x; q.z += q.x * q.y;
	return vec3(q >> 8u) / 16777215.0;
}

vec2 on_disk(vec2 h) {
	return vec2(cos(h.x * TAU), sin(h.x * TAU)) * sqrt(h.y);
}

vec3 turn_about(vec3 p, vec3 axis, float a) {
	float s = sin(a);
	float c = cos(a);
	return p * c + cross(axis, p) * s + axis * dot(axis, p) * (1.0 - c);
}

// 躲开靠近的东西：往旁边和上面让。返回 (位移, 有多慌张)
vec4 dodge(vec3 p) {
	vec4 out_ = vec4(0.0);
	for (int i = 0; i < threat_count; i++) {
		vec3 d = p - threats[i].xyz;
		float near = 1.0 - smoothstep(threats[i].w * 0.35, threats[i].w, length(d));
		vec2 away = d.xz / max(length(d.xz), 0.05);
		out_.xyz += vec3(away.x * 0.8, 0.7, away.y * 0.8) * (near * threats[i].w * 0.45);
		out_.w = max(out_.w, near);
	}
	return out_;
}

// 一个像素在这个距离上有多大（米）。细小的东西至少画这么粗，远处才不会一闪一闪
float pixel_at(float dist, mat4 projection, vec2 viewport) {
	return 2.0 * (projection[3][3] > 0.5 ? 1.0 : dist) / (abs(projection[1][1]) * viewport.y);      // 正交镜头、阳光的阴影图里与远近无关
}
