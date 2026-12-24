// 雨点落在地面、石头、屋顶上溅起的水花
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, shadows_disabled, specular_disabled, vertex_lighting;
#include "precipitation.gdshaderinc"

uniform float opacity = 0.5;
uniform vec3 flash = vec3(0.0);         // 闪电照亮的一瞬间
uniform float clock = 0.0;

varying float v_age;
varying float v_fade;
varying float v_seed;

void vertex() {
	vec3 r = hash_u3(uvec3(uint(INSTANCE_ID), 5u, 23u));
	float t = clock * mix(2.6, 4.2, r.x) + r.y * 7.0;
	v_age = fract(t);
	vec3 h = hash_u3(uvec3(uint(INSTANCE_ID), uint(int(floor(t))) & 1023u, 77u));     // 每次换一个新位置
	v_seed = h.z;
	vec3 cam = CAMERA_POSITION_WORLD;
	vec3 center = box_center(cam, INV_VIEW_MATRIX[2].xyz);
	vec3 p = wrap_box(vec3(h.x, 0.0, h.y) * box, center);
	p.y = ground_at(p.xz);
	float dist = distance(p, cam);
	v_fade = opacity * (1.0 - smoothstep(0.30, 0.48, distance(p.xz, center.xz) / box.x)) * (1.0 - v_age) * (1.0 - v_age);
	if (abs(p.y - cam.y) > box.y * 0.6 || v_fade < 0.003) {
		VERTEX = vec3(0.0, 0.0, 8.0);
	} else {
		float size = mix(0.022, 0.070, sqrt(v_age)) * mix(0.7, 1.35, h.z);
		vec3 side = normalize(vec3(INV_VIEW_MATRIX[0].x, 0.0, INV_VIEW_MATRIX[0].z) + vec3(1e-5, 0.0, 0.0));
		vec3 up = normalize(mix(vec3(0.0, 1.0, 0.0), INV_VIEW_MATRIX[1].xyz, 0.35));
		vec3 world = p + side * (UV.x - 0.5) * 2.0 * size + up * ((1.0 - UV.y) * size * 1.1 - size * 0.12);
		VERTEX = (VIEW_MATRIX * vec4(world, 1.0)).xyz;
	}
	NORMAL = vec3(0.0, 0.0, 1.0);
}

void fragment() {
	// 向外张开的水冠，加上几颗飞起来的水珠
	vec2 p = vec2(UV.x * 2.0 - 1.0, 1.0 - UV.y);
	float crown = smoothstep(0.24, 0.0, abs(p.y - (0.10 + 0.55 * p.x * p.x) * (0.5 + v_age))) * smoothstep(1.0, 0.75, abs(p.x));
	float drops = 0.0;
	for (int i = 0; i < 3; i++) {
		float k = fract(v_seed * (7.3 + float(i) * 13.7));
		vec2 c = vec2((k * 2.0 - 1.0) * (0.35 + 0.6 * v_age), 0.25 + sin(min(v_age * 2.2, 1.0) * PI) * (0.35 + 0.35 * k));
		drops += smoothstep(0.13, 0.03, length(p - c));
	}
	// 颜色来自环境光：白天亮、夜里暗，不用另外设置
	ALBEDO = vec3(1.10, 1.16, 1.20);
	EMISSION = flash;
	ROUGHNESS = 1.0;
	ALPHA = clamp(v_fade * min(crown * 0.8 + drops, 1.0), 0.0, 1.0);
}
