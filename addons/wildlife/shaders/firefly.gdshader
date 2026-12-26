// 萤火虫。每个实例是一小群，每只是一张朝向镜头的小方片，只在发光的那一下才画，其余时间收成一个点
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled, skip_vertex_transform;
#include "wildlife_common.gdshaderinc"

uniform vec3 glow : source_color = vec3(0.62, 1.0, 0.16);
uniform float power = 1.0;
uniform float pace = 1.0;                  // 天越暖闪得越勤

varying vec2 v_corner;
varying flat vec3 v_light;                 // 亮度，暖一点还是绿一点，亮点占方片多大

void vertex() {
	// 实例的变换里存的是：X (活动半径, 坡度 xz)，Y (出场次序, 两个随机数)，Z (种类, 大小, 草有多高)，原点是地面上的中心
	vec3 home = MODEL_MATRIX[3].xyz;
	float roam = MODEL_MATRIX[0].x;
	vec2 slope = MODEL_MATRIX[0].yz;
	vec2 seed = MODEL_MATRIX[1].yz;
	v_corner = VERTEX.xy;
	float a = UV.x;
	float b = UV.y;
	float d = UV2.x;
	// 一群里先出来几只，再慢慢多起来
	float here = roam > 0.0 ? smoothstep(0.0, 0.06, activity - max(MODEL_MATRIX[1].x, UV2.y * 0.9)) : 0.0;

	// 亮一下、暗一会儿。每只有自己的节奏，有的连闪两下
	float period = mix(2.4, 5.2, fract(a * 7.3 + seed.x)) / pace;
	float turn = clock / period + fract(b * 5.1 + seed.y) * 9.0;
	float f = fract(turn) * period;
	float last = mix(0.7, 1.35, d);
	float lit = smoothstep(0.0, 0.16, f) * (1.0 - smoothstep(last * 0.35, last, f));
	if (fract(a * 13.7) > 0.72) {
		lit = max(lit, smoothstep(0.0, 0.12, f - last * 0.9) * (1.0 - smoothstep(0.1, 0.6, f - last * 0.9)) * 0.8);
	}
	lit *= here * (0.75 + 0.5 * fract(d * 3.7));

	if (lit < 0.004) {
		VERTEX = vec3(0.0, 0.0, 8.0);
	} else {
		vec2 spot = on_disk(vec2(a, fract(b * 3.0 + seed.x))) * roam;
		float w = clock * mix(0.35, 0.62, d) + a * 60.0 + seed.y * 20.0;
		vec3 p = vec3(spot.x, 0.0, spot.y);
		p.xz += vec2(sin(w) + 0.4 * sin(w * 2.3 + b * 9.0), cos(w * 0.87 + b * 7.0) + 0.4 * sin(w * 1.9)) * 0.75;
		float high = MODEL_MATRIX[2].z * 0.7 + mix(0.10, 1.35, fract(b * 11.0) * fract(b * 11.0)) + 0.18 * sin(w * 1.7 + a * 5.0);
		high += 0.22 * (smoothstep(0.0, last, f) - 0.5);      // 边亮边往上提，画出一道小钩
		p.y = dot(slope, p.xz) + max(high, 0.12) * mix(0.4, 1.0, here);
		vec3 at = home + p + dodge(home + p).xyz * 0.7;
		at.xz += wind * 0.06 * sin(w * 1.3);
		vec3 cam = INV_VIEW_MATRIX[3].xyz;
		float dist = distance(at, cam);
		lit *= 1.0 - smoothstep(reach * 0.8, reach, dist);
		vec3 to_cam = PROJECTION_MATRIX[3][3] > 0.5 ? INV_VIEW_MATRIX[2].xyz : (cam - at) / max(dist, 0.01);
		vec3 side = normalize(cross(vec3(0.0, 1.0, 0.0), to_cam) + vec3(1e-4, 0.0, 0.0));
		vec3 up = cross(to_cam, side);
		float s = 0.24 * size * sqrt(lit);
		float px = pixel_at(dist, PROJECTION_MATRIX, VIEWPORT_SIZE);
		s = max(s, px * 5.0);
		vec3 world = at + (side * v_corner.x + up * v_corner.y) * s + to_cam * min(0.10, dist * 0.2);
		VERTEX = (VIEW_MATRIX * vec4(world, 1.0)).xyz;
		v_light = vec3(lit * smoothstep(0.15, 0.6, dist), fract(a * 5.0 + b), max(0.011, px * 1.5) / s);      // 近看是米粒大的一点，远处至少一两个像素
	}
}

void fragment() {
	float r = length(v_corner);
	float halo = sat(1.0 - r);
	halo *= halo * halo;
	if (look == 1) {
		halo = 0.16 * (1.0 - smoothstep(0.80, 0.86, r)) + 0.34 * (1.0 - smoothstep(0.42, 0.48, r));      // 卡通：两圈色块
	}
	if (OUTPUT_IS_SRGB) {
		halo *= 0.4;            // Compatibility 渲染器直接把显示用的颜色相加，光晕会比别处亮得多
	}
	float core = 1.0 - smoothstep(v_light.z * 0.4, v_light.z * (look == 1 ? 1.6 : 1.0), r);
	vec3 tint = mix(to_linear(glow, OUTPUT_IS_SRGB), vec3(1.0, 0.86, 0.22), v_light.y * 0.35);
	vec3 c = tint * (halo * 0.55 + core * 5.0) + vec3(core * 1.6);
	ALBEDO = from_linear(c * v_light.x * power, OUTPUT_IS_SRGB);
}
