// ============================================================================
//  雨和雪的公共部分
//  没有粒子模拟：每一滴的位置由编号直接算出来，整场雨只有一次绘制调用，处理器几乎不参与。
//  雨滴分布在跟随镜头的一个盒子里，出了一侧就从对面进来，看上去到处都在下。
// ============================================================================

uniform vec3 fallen;                 // 累计下落的位移（米）
uniform vec3 velocity = vec3(0.0, -8.0, 0.0);
uniform vec3 box = vec3(22.0, 14.0, 22.0);
uniform sampler2D ground_map : filter_linear, repeat_enable, hint_default_black;   // 镜头周围的地面和屋顶高度
uniform vec4 ground_window = vec4(0.0);      // 1/覆盖边长，基准高度，是否启用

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

// 该处最高的遮挡物（地面、屋顶、水面）的高度
float ground_at(vec2 xz) {
	if (ground_window.z < 0.5) {
		return -1e6;
	}
	vec2 uv = xz * ground_window.x;
	float n = float(textureSize(ground_map, 0).x);
	float here = textureLod(ground_map, (floor(uv * n) + 0.5) / n, 0.0).r;
	float smooth_here = textureLod(ground_map, uv, 0.0).r;      // 坡地上取插值；屋檐边缘不能插值，否则水花会浮在半空
	return (abs(here - smooth_here) > 0.35 ? here : smooth_here) + ground_window.y;
}

// 把 p 折回以 center 为中心的盒子里
vec3 wrap_box(vec3 p, vec3 center) {
	vec3 low = center - box * 0.5;
	return mod(p - low, box) + low;
}

// 盒子稍微偏向镜头前方，看不见的背后少放一些
vec3 box_center(vec3 cam, vec3 view_back) {
	vec2 ahead = -view_back.xz;
	float l = length(ahead);
	return cam + vec3(ahead.x, 0.0, ahead.y) / max(l, 1e-3) * box.x * 0.32 * smoothstep(0.1, 0.6, l);
}
