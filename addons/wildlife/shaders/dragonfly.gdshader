// 蜻蜓：在一处悬停，忽然直直地窜到另一处，再停住。秋天多是红的
shader_type spatial;
render_mode cull_disabled, depth_draw_always, skip_vertex_transform;
#include "wildlife_common.gdshaderinc"

uniform vec3 tints[4];                     // 几种身体颜色

varying vec2 v_wing;
varying flat vec2 v_part;                  // 部位，颜色
varying float v_along;
varying flat float v_layer;

vec3 stop_at(float k, vec2 seed, float roam) {
	vec3 h = luck3(k, seed.x, seed.y * 1000.0);
	return vec3(on_disk(h.xy) * roam, mix(0.25, 1.25, h.z * h.z)).xzy;
}

vec3 flight(float t, vec2 seed, float roam) {
	float period = mix(1.7, 3.4, seed.x);
	float turn = t / period + seed.y * 53.0;
	float k = floor(turn);
	float f = (turn - k) * period;
	vec3 a = stop_at(k, seed, roam);
	vec3 b = stop_at(k + 1.0, seed, roam);
	float s = smoothstep(0.0, mix(0.35, 0.8, sat(distance(a, b) / 6.0)), f);
	float w = t + seed.x * 70.0;
	return mix(a, b, s) + vec3(sin(w * 3.1), sin(w * 4.3 + 1.0), cos(w * 2.7)) * 0.018;
}

void vertex() {
	// 变换里存的内容与蝴蝶相同；Z.z 是水面或草尖离地多高
	vec3 home = MODEL_MATRIX[3].xyz;
	float roam = MODEL_MATRIX[0].x;
	vec2 slope = MODEL_MATRIX[0].yz;
	float rank = MODEL_MATRIX[1].x;
	vec2 seed = MODEL_MATRIX[1].yz;
	vec3 cam = MAIN_CAM_INV_VIEW_MATRIX[3].xyz;
	float dist = distance(home, cam);
	float here = roam > 0.0 ? smoothstep(rank, rank + 0.05, activity) * (1.0 - smoothstep(reach * 0.82, reach, dist)) : 0.0;
	if (here <= 0.0) {
		VERTEX = vec3(0.0, 0.0, 8.0);
	} else {
		vec3 p = flight(clock, seed, roam);
		vec4 scared = dodge(home + p);
		vec3 at = home + p + scared.xyz;
		at.y += dot(slope, p.xz) + MODEL_MATRIX[2].z;

		// 头朝刚才窜过来的方向，悬停时慢慢转一点
		float period = mix(1.7, 3.4, seed.x);
		float turn = clock / period + seed.y * 53.0;
		float k = floor(turn);
		vec3 was = stop_at(k, seed, roam) - stop_at(k - 1.0, seed, roam);
		vec3 now = stop_at(k + 1.0, seed, roam) - stop_at(k, seed, roam);
		float quick = smoothstep(0.0, 0.16, (turn - k) * period);
		vec2 way = normalize(mix(normalize(was.xz + 1e-4), normalize(now.xz + 1e-4), quick) + 1e-4);
		float yaw = 0.35 * sin(clock * 0.8 + seed.y * 30.0) * smoothstep(0.5, 1.2, (turn - k) * period);
		way = vec2(way.x * cos(yaw) - way.y * sin(yaw), way.x * sin(yaw) + way.y * cos(yaw));
		float rush = (1.0 - smoothstep(0.25, 0.6, (turn - k) * period));
		vec3 ahead = normalize(vec3(way.x, 0.10 - 0.22 * rush, way.y));
		vec3 right = normalize(cross(ahead, vec3(0.0, 1.0, 0.0)));
		vec3 above = cross(right, ahead);

		float s = 0.115 * size * MODEL_MATRIX[2].y * here;
		float px = pixel_at(distance(at, cam), PROJECTION_MATRIX, VIEWPORT_SIZE);
		vec3 v = VERTEX;
		vec3 n = NORMAL;
		if (UV2.x > 0.5) {
			float beat = 0.32 * UV2.y + 0.10 * sin(clock * 47.0 + seed.x * 9.0);     // 每一层代表扇动的一个位置
			n = vec3(-sign(v.x) * sin(beat), cos(beat), 0.0);
			v = vec3(v.x * cos(beat), v.y + abs(v.x) * sin(beat), v.z);
		} else {
			v.xy *= max(1.0, px * 0.8 / (s * 0.05));      // 身子再细也有一个多像素
		}
		vec3 world = at + (right * v.x + above * v.y - ahead * v.z) * s;
		VERTEX = (VIEW_MATRIX * vec4(world, 1.0)).xyz;
		NORMAL = mat3(VIEW_MATRIX) * (right * n.x + above * n.y - ahead * n.z);
		v_wing = UV;
		v_part = vec2(UV2.x, MODEL_MATRIX[2].x);
		v_along = UV.y;
		v_layer = UV2.y;
	}
}

void fragment() {
	vec3 tint = to_linear(tints[int(v_part.y + 0.5)], true);
	if (v_part.x > 0.5) {
		float vein = look == 0 ? smoothstep(0.75, 1.0, abs(fract(v_wing.x * 7.0) - 0.5) * 2.0) * 0.25 : 0.0;
		float tip = smoothstep(0.84, 0.86, v_wing.x) * (1.0 - smoothstep(0.93, 0.95, v_wing.x)) * step(v_wing.y, 0.3);      // 翅痣
		ALBEDO = from_linear(mix(vec3(0.6, 0.68, 0.74), tint * 0.5, max(vein, tip)), OUTPUT_IS_SRGB);
		ALPHA = (0.20 + vein * 0.5 + tip * 0.6) * (1.0 - 0.5 * abs(v_layer));
		ROUGHNESS = 0.12;
		SPECULAR = 0.9;
		BACKLIGHT = vec3(0.4);
	} else {
		float ring = look == 0 && v_along > 0.10 ? smoothstep(0.55, 0.95, abs(fract(v_along * 13.0) - 0.5) * 2.0) : 0.0;
		ALBEDO = from_linear(tint * mix(1.0, 0.35, ring) * (v_along < -0.20 ? 0.55 : 1.0), OUTPUT_IS_SRGB);
		ALPHA = 1.0;
		ROUGHNESS = 0.35;
		SPECULAR = 0.6;
	}
}
