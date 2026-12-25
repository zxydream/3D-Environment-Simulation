// ============================================================================
//  火焰、烟、火星：全部是朝向镜头的面片，同一处火场合成一次绘制。
//  每张面片只记下“什么时候点着、烧多久”，其余的动作都在这里按时间算，脚本不用逐帧更新。
//  · 预乘混合：同一次绘制里，火焰偏向叠加发光，烟偏向遮挡
//  · 越远张数越少、每张越宽，屏幕上的重叠层数有上限
//  INSTANCE_CUSTOM  x 点着的时刻，y 烧多久（秒，0 = 一直烧），z 随机数，w 种类（0 火焰 1 烟 2 火星）
// ============================================================================
shader_type spatial;
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled, skip_vertex_transform;

uniform sampler2D noise_map : filter_linear_mipmap, repeat_enable, hint_default_white;
uniform float now = 0.0;           // 与 INSTANCE_CUSTOM.x 同一个时钟
uniform float power = 1.0;         // 整体火势：被雨浇灭时降到 0
uniform vec2 wind = vec2(0.0);     // 风的方向 × 强度
uniform vec2 thin_out = vec2(14.0, 60.0);    // 从多远开始减少张数、到多远最少
uniform float far = 160.0;
uniform float smoke_light = 0.5;   // 天光的亮度，夜里的烟是黑的
uniform float gain = 1.45;
uniform int look = 0;              // 0 写实 1 卡通

varying flat vec4 v_kind;          // 种类，随机数，浓淡，时间
varying vec2 v_uv;

vec3 from_linear(vec3 c, bool is_srgb) {
	return is_srgb ? mix(c * 12.92, 1.055 * pow(max(c, vec3(1e-6)), vec3(1.0 / 2.4)) - 0.055, step(vec3(0.0031308), c)) : c;
}

void vertex() {
	float kind = INSTANCE_CUSTOM.w;
	float seed = INSTANCE_CUSTOM.z;
	float life = INSTANCE_CUSTOM.y;
	float age = now - INSTANCE_CUSTOM.x;
	vec3 base = MODEL_MATRIX[3].xyz;
	vec3 cam = INV_VIEW_MATRIX[3].xyz;
	float dist = distance(cam, base);
	float keep = mix(1.0, 0.28, smoothstep(thin_out.x, thin_out.y, dist)) * (1.0 - smoothstep(far * 0.8, far, dist));
	float strong = life > 0.0 ? smoothstep(0.0, 0.16 * life, age) * (1.0 - smoothstep(0.55 * life, life, age)) : 1.0;
	strong *= power * smoothstep(keep, keep - 0.12, fract(seed * 7.13));
	if (strong < 0.01 || age < 0.0 || (kind > 1.5 && dist > 30.0)) {
		VERTEX = vec3(0.0, 0.0, 8.0);      // 收成一个点，光栅化之前就被剔除
	} else {
		float wide = length(MODEL_MATRIX[0].xyz) * inversesqrt(max(keep, 0.05));
		float tall = length(MODEL_MATRIX[1].xyz);
		float t = TIME + seed * 31.0;
		vec3 blow = vec3(wind.x, 0.0, wind.y);
		vec3 to_cam = normalize(cam - base + vec3(1e-4, 0.0, 0.0));
		vec3 side = normalize(cross(vec3(0.0, 1.0, 0.0), to_cam));
		vec3 world;
		if (kind < 0.5) {
			// 火焰：根部不动，尖端顺风倒，忽高忽低
			float h = tall * strong * (0.82 + 0.16 * sin(t * 7.3) + 0.10 * sin(t * 12.7 + 1.0));
			float y = VERTEX.y;
			world = base + side * (VERTEX.x * wide * mix(0.6, 1.0, strong)) + vec3(0.0, y * h, 0.0) + blow * (y * y * h * 0.55);
			world += side * (sin(t * 5.1 + y * 3.0) * 0.07 * y * h);
			world += to_cam * (wide * 0.35);      // 往镜头方向挪一点，不会被自己烧着的叶子挡住
			v_kind = vec4(0.0, seed, smoothstep(0.0, 0.35, strong), t);
		} else if (kind < 1.5) {
			// 烟：一团一团往上升，越升越大、越淡
			float rise = fract(t * 0.16);
			float s = wide * (0.8 + 2.2 * rise);
			vec3 up = cross(to_cam, side);
			world = base + vec3(0.0, tall * rise, 0.0) + blow * (rise * tall * 0.8);
			world += (side * VERTEX.x + up * (VERTEX.y - 0.5)) * s;
			v_kind = vec4(1.0, seed + floor(t * 0.16) * 0.37, strong * smoothstep(0.0, 0.10, rise) * (1.0 - rise) * smoothstep(1.0, 5.0, dist), t);
		} else {
			// 火星：打着旋往上飘
			float rise = fract(t * 0.45);
			float turn = t * 2.3 + seed * 40.0;
			world = base + vec3(sin(turn) * 0.25, rise * tall, cos(turn * 0.8) * 0.25) * vec3(1.0 + rise, 1.0, 1.0 + rise) + blow * (rise * tall * 0.9);
			vec3 up = cross(to_cam, side);
			world += (side * VERTEX.x + up * (VERTEX.y - 0.5)) * (0.018 + 0.0012 * dist);
			v_kind = vec4(2.0, seed, strong * (1.0 - rise), t);
		}
		VERTEX = (VIEW_MATRIX * vec4(world, 1.0)).xyz;
	}
	v_uv = UV;
	NORMAL = vec3(0.0, 0.0, 1.0);
}

void fragment() {
	float x = v_uv.x * 2.0 - 1.0;
	float y = 1.0 - v_uv.y;
	float seed = v_kind.y;
	vec3 color;
	float cover;
	if (v_kind.x < 0.5) {
		float t = v_kind.w;
		vec2 p = vec2(x * 0.24 + seed * 3.7, y * 0.42);
		float n = texture(noise_map, p + vec2(0.0, t * 0.62)).r * 0.62 + texture(noise_map, p * 2.1 + vec2(seed, t * 1.05)).g * 0.38;
		// 下宽上尖，边缘被噪声撕成火舌
		float body = 1.0 - x * x * (1.15 + 2.6 * y * y);
		float v = body * (1.05 - y * 0.95) + (n - 0.52) * (0.55 + 1.75 * y) - 0.06;
		float foot = 1.0 - smoothstep(0.02, 0.34, y - x * x * 0.22 + (n - 0.5) * 0.30);      // 底边由噪声撕开并渐渐淡出，看不到面片的下沿
		v -= foot * 1.25;
		v -= smoothstep(0.70, 1.0, y) * 0.7 + smoothstep(0.75, 1.0, abs(x)) * 0.5;      // 火舌不能碰到面片的边
		if (look == 1) {
			cover = step(0.22, v) * step(0.2, v_kind.z);
			color = mix(vec3(1.0, 0.20, 0.02), mix(vec3(1.0, 0.52, 0.05), vec3(1.0, 0.88, 0.42), step(0.72, v)), step(0.42, v)) * gain * 0.5;
			color *= cover;
			cover *= 0.9;
		} else {
			cover = smoothstep(0.12, 0.44, v) * v_kind.z;
			float hot = smoothstep(0.25, 1.05, v);
			color = mix(vec3(1.0, 0.20, 0.015), vec3(1.0, 0.42, 0.06), smoothstep(0.0, 0.45, hot));
			color = mix(color, vec3(1.0, 0.70, 0.25), smoothstep(0.45, 1.0, hot));
			color *= gain * mix(0.62, 1.0, smoke_light) * (0.50 + 0.65 * hot) * cover;      // 夜里压暗一些，否则中心一片白
			cover *= 0.90;      // 盖住身后的大半，重叠再多也不会一片白
		}
	} else if (v_kind.x < 1.5) {
		float r = length(vec2(x, y * 2.0 - 1.0));
		float n = texture(noise_map, vec2(x, y * 2.0) * 0.16 + seed).r * 0.6 + texture(noise_map, vec2(x, y * 2.0) * 0.41 - seed).g * 0.4;
		cover = smoothstep(0.0, 0.7, 1.0 - r + (n - 0.5) * 0.9) * v_kind.z * 0.42;
		color = mix(vec3(0.06, 0.055, 0.05), vec3(0.34, 0.33, 0.32), n) * smoke_light * cover;
	} else {
		cover = (1.0 - smoothstep(0.2, 1.0, length(vec2(x, y * 2.0 - 1.0)))) * v_kind.z;
		color = vec3(1.0, 0.45, 0.10) * gain * 1.6 * cover;
		cover *= 0.2;
	}
	if (cover < 0.004) {
		discard;
	}
	// 烟先除掉浓淡再换算，否则在兼容渲染器里会发白
	ALBEDO = v_kind.x > 0.5 && v_kind.x < 1.5 ? from_linear(color / cover, OUTPUT_IS_SRGB) * cover : from_linear(color, OUTPUT_IS_SRGB);
	ALPHA = cover;
}
