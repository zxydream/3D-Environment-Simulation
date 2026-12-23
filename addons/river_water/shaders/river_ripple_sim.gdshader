// ============================================================================
//  涟漪模拟（GPU，texture_blit）
//  在河道坐标里解波动方程，所以涟漪会顺着河弯走、碰到岸和石头会弹回来。
//    R 高度  G 上升速度  B 泡沫  A 是否有水
//  水流带走涟漪用"整格平移"实现，不插值，波纹不会被抹糊。
// ============================================================================
shader_type texture_blit;
render_mode blend_disabled;

#define MAX_BODIES 16
#define MAX_DROPS 8

uniform sampler2D prev_state : hint_blit_source0, filter_nearest, repeat_disable;
uniform sampler2D river_map : filter_linear, repeat_disable;

uniform vec2 window_center;      // 河道坐标（米）
uniform vec2 window_size = vec2(4.0, 16.0);
uniform vec2 map_size = vec2(2.0, 10.0);      // 贴图半宽、河长
uniform ivec2 shift;             // 本步整体平移的格数
uniform float dt = 0.016;
uniform float wave_speed = 0.85;
uniform float calm = 0.55;        // 平息的快慢

uniform int body_count = 0;
uniform vec4 body_now[MAX_BODIES];     // 位置 xs，半径，排开的水
uniform vec4 body_was[MAX_BODIES];     // 上一步（已随水流移动）
uniform vec4 body_foam[MAX_BODIES];    // 相对水流的速度方向 xy，速度，-
uniform int drop_count = 0;
uniform vec4 drops[MAX_DROPS];         // 位置 xs，半径，强度

float wet(vec2 p) {
	return texture(river_map, vec2(p.x / map_size.x * 0.5 + 0.5, p.y / map_size.y)).b;
}

float bump(vec2 d, float r) {
	float k = max(1.0 - dot(d, d) / (r * r), 0.0);
	return k * k;
}

void blit() {
	ivec2 res = textureSize(prev_state, 0);
	ivec2 at = ivec2(UV * vec2(res)) + shift;
	vec2 cell = window_size / vec2(res);
	vec2 p = window_center + (UV - 0.5) * window_size;
	float deep = wet(p);
	if (deep <= 0.0 || p.y < 0.0 || p.y > map_size.y) {
		COLOR0 = vec4(0.0);
	} else {
		bool inside = all(greaterThanEqual(at, ivec2(0))) && all(lessThan(at, res));
		vec4 me = inside ? texelFetch(prev_state, at, 0) : vec4(0.0);
		float h = me.r;
		vec4 near = vec4(h);     // 左右上下。岸和石头不透波：用自己的高度代替，波就会反射
		vec4 near_v = vec4(me.g);
		const ivec2 dir[4] = { ivec2(-1, 0), ivec2(1, 0), ivec2(0, -1), ivec2(0, 1) };
		for (int i = 0; i < 4; i++) {
			ivec2 q = at + dir[i];
			if (all(greaterThanEqual(q, ivec2(0))) && all(lessThan(q, res)) && wet(p + vec2(dir[i]) * cell) > 0.0) {
				vec2 n = texelFetch(prev_state, q, 0).rg;
				near[i] = n.x;
				near_v[i] = n.y;
			}
		}
		// 水越浅波走得越慢
		float c2 = wave_speed * wave_speed * clamp(deep * 4.0, 0.25, 1.0);
		float pull = c2 * ((near.x + near.y - 2.0 * h) / (cell.x * cell.x) + (near.z + near.w - 2.0 * h) / (cell.y * cell.y));
		// 向四邻的平均值靠拢一点：只抹掉格子大小的锯齿波，看得见的波几乎不受影响
		float smoothing = 1.0 - exp(-4.0 * dt);
		float v = (mix(me.g, dot(near_v, vec4(0.25)), smoothing) + pull * dt) * exp(-calm * dt);
		h = (mix(h, dot(near, vec4(0.25)), smoothing * 0.5) + v * dt) * exp(-0.22 * dt);
		float foam = me.b * exp(-0.75 * dt);

		for (int i = 0; i < body_count; i++) {
			vec4 b = body_now[i];
			vec4 w = body_was[i];
			h += w.w * bump(p - w.xy, w.z) - b.w * bump(p - b.xy, b.z);
			// 迎水面堆起白沫，被水流拖向身后
			vec2 d = p - b.xy;
			float r = length(d);
			float k = (r - b.z * 0.95) / (b.z * 0.30 + 0.02);
			float ring = exp(-k * k);
			float front = 0.45 + 0.55 * dot(d / max(r, 1e-3), body_foam[i].xy);
			foam = max(foam, ring * front * min(body_foam[i].z * 0.9, 1.0) * min(b.w * 60.0, 1.0));
		}
		for (int i = 0; i < drop_count; i++) {
			float k = bump(p - drops[i].xy, drops[i].z);
			h -= k * drops[i].w * 0.05;
			foam = max(foam, k * min(drops[i].w * 0.35, 0.8));
		}
		foam = max(foam, clamp(abs(v) * 1.6 - 0.75, 0.0, 0.8));
		// 模拟窗口的边缘吸收波，不会从看不见的墙上弹回来
		vec2 e = smoothstep(vec2(0.5), vec2(0.46), abs(UV - 0.5));
		float hold = mix(0.86, 1.0, e.y);
		COLOR0 = vec4(clamp(h, -0.4, 0.4) * hold, clamp(v, -4.0, 4.0) * hold, foam, 1.0);
	}
}
