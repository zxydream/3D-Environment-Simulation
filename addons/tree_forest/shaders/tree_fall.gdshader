// 飘落的树叶和花瓣。每片叶子的一生都由时间算出：从树冠里某处松开，打着转往下飘，落进草里消失，再换个地方重来
shader_type spatial;
render_mode cull_disabled, skip_vertex_transform;
#include "tree_common.gdshaderinc"

uniform float amount = 0.0;        // 飘得多密
uniform bool petals = false;
uniform float reach = 26.0;        // 远到这里就看不见了

varying vec3 v_tint;

vec3 hash3(uvec3 q) {
	q = q * 1664525u + 1013904223u;
	q.x += q.y * q.z; q.y += q.z * q.x; q.z += q.x * q.y;
	q ^= q >> 16u;
	q.x += q.y * q.z; q.y += q.z * q.x; q.z += q.x * q.y;
	return vec3(q >> 8u) / 16777215.0;
}

void vertex() {
	// 实例的位置是树冠底部的中心，横轴长是树冠半径并顺着坡面倾斜，竖轴长是树冠高度，COLOR.a 是树冠底部离地多高
	vec3 origin = MODEL_MATRIX[3].xyz;
	vec4 rnd = tree_random(origin);
	float working = petals ? step(fract(rnd.r * 5.0 + rnd.b * 9.0), INSTANCE_CUSTOM.a) : smoothstep(0.0, 0.12, tree_foliage(rnd, 0.0));
	working *= amount * (0.45 + 0.8 * wind_strength) * step(burn_age(origin), 0.0);
	float dist = distance(origin, MAIN_CAM_INV_VIEW_MATRIX[3].xyz);
	float grow = step(UV2.y, working) * (1.0 - smoothstep(reach * 0.75, reach, dist));

	float period = mix(9.0, 16.0, UV.x);
	float turn = TIME / period + UV.y * 9.0;
	float age = fract(turn) * period;
	vec3 h = hash3(uvec3(uint(UV.x * 65535.0), uint(floor(turn)), uint(rnd.a * 255.0) + uint(UV2.y * 65535.0)));
	float out_there = sqrt(h.y) * 0.95;
	vec3 aside = mat3(MODEL_MATRIX) * vec3(cos(h.x * TAU) * out_there, 0.0, sin(h.x * TAU) * out_there);
	float radius = max(length(MODEL_MATRIX[0].xz), 0.01);
	vec2 slope = vec2(MODEL_MATRIX[0].y, MODEL_MATRIX[2].y) / radius;
	float high = COLOR.a + MODEL_MATRIX[1].y * mix(0.05, 0.9, h.z) * (1.0 - 0.5 * h.y);     // 从离地多高处松开
	high -= age * (petals ? 0.7 : 1.15) * mix(0.8, 1.25, UV2.x);
	grow *= smoothstep(0.0, 0.5, age) * smoothstep(0.02, 0.35, high);
	if (grow <= 0.0) {
		VERTEX = vec3(0.0, 0.0, 8.0);
	} else {
		float loose = 1.0 - exp(-age * 1.2);
		float p = UV2.x * TAU;
		vec2 drift = wind_direction * (wind_strength * 2.4 * age * mix(0.7, 1.2, UV2.x));
		drift += vec2(sin(age * 1.9 + p), cos(age * 1.5 + p * 2.0)) * (0.32 * loose);
		vec3 world = origin + aside + vec3(drift.x, dot(slope, drift) - COLOR.a + high + 0.10 * loose * sin(age * 3.8 + p), drift.y);
		vec3 axis = normalize(h - 0.5 + vec3(0.0, 0.02, 0.0));
		float a = p + age * mix(1.5, 4.0, h.z);
		float s = sin(a);
		float c = cos(a);
		float size = (petals ? 0.045 : 0.10) * mix(0.75, 1.25, UV2.x) * grow * (1.0 + 0.035 * dist);
		vec3 q = VERTEX * size;
		vec3 n = NORMAL;
		q = q * c + cross(axis, q) * s + axis * dot(axis, q) * (1.0 - c);
		n = n * c + cross(axis, n) * s + axis * dot(axis, n) * (1.0 - c);
		VERTEX = (VIEW_MATRIX * vec4(world + q, 1.0)).xyz;
		NORMAL = mat3(VIEW_MATRIX) * n;
		v_tint = mix(to_linear(COLOR.rgb, true), to_linear(INSTANCE_CUSTOM.rgb, true), sat(rnd.b * 1.3 - 0.25 + (h.x - 0.5) * 0.5)) * mix(0.65, 1.1, h.y) * brightness;
	}
}

void fragment() {
	ALBEDO = from_linear(v_tint * mix(1.0, 0.7, wetness), OUTPUT_IS_SRGB);
	BACKLIGHT = from_linear(v_tint * 0.6, OUTPUT_IS_SRGB);
	ROUGHNESS = 0.7;
	SPECULAR = 0.2;
}
