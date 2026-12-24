// 雪花：边飘边打转
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, shadows_disabled, specular_disabled, vertex_lighting;
#include "precipitation.gdshaderinc"

uniform float opacity = 0.9;
uniform float size = 0.015;
uniform vec3 flash = vec3(0.0);         // 闪电照亮的一瞬间
uniform float clock = 0.0;

varying float v_fade;
varying vec2 v_shape;

void vertex() {
	vec3 r = hash_u3(uvec3(uint(INSTANCE_ID), 29u, 61u));
	vec3 r2 = hash_u3(uvec3(uint(INSTANCE_ID), 3u, 37u));
	vec3 cam = CAMERA_POSITION_WORLD;
	float rate = (5.0 + floor(r2.x * 6.0)) / 8.0;
	vec3 center = box_center(cam, INV_VIEW_MATRIX[2].xyz);
	vec3 p = wrap_box(r * box + fallen * rate, center);
	float a = clock * mix(0.7, 1.9, r2.y) + r2.z * TAU;
	p += vec3(sin(a) + 0.5 * sin(a * 2.3 + 1.0), 0.35 * sin(a * 1.7), cos(a * 0.83)) * mix(0.06, 0.24, r2.y);
	float dist = distance(p, cam);
	bool ortho = PROJECTION_MATRIX[3][3] > 0.5;
	float pixel = 2.0 * (ortho ? 1.0 : dist) / (abs(PROJECTION_MATRIX[1][1]) * VIEWPORT_SIZE.y);
	float s = size * mix(0.5, 1.6, r2.z * r2.z);
	float wide = max(s, pixel * 0.95);
	v_fade = opacity * min(s * s / (wide * wide) * 1.8, 1.0) * smoothstep(0.25, 0.9, dist);
	vec2 rim = abs(p.xz - center.xz) / (box.xz * 0.5);
	v_fade *= 1.0 - smoothstep(0.75, 1.0, max(rim.x, rim.y));
	if (p.y < ground_at(p.xz) || v_fade < 0.003) {
		VERTEX = vec3(0.0, 0.0, 8.0);
	} else {
		float spin = a * 0.9;
		vec2 q = (UV - 0.5) * 2.0 * wide;
		q = vec2(q.x * cos(spin) - q.y * sin(spin), q.x * sin(spin) + q.y * cos(spin)) * vec2(1.0, mix(0.65, 1.0, abs(sin(a * 1.3))));
		VERTEX = (VIEW_MATRIX * vec4(p, 1.0)).xyz + vec3(q, 0.0);
	}
	v_shape = vec2(r.x * 9.0, step(0.006, wide / max(dist, 0.1)));
	NORMAL = vec3(0.0, 0.0, 1.0);
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	// 近处的大雪花边缘不规则，远处只是一个柔和的点
	float lobes = 1.0 - 0.10 * v_shape.y * (0.5 + 0.5 * cos(atan(p.y, p.x) * 5.0 + v_shape.x));
	// 颜色来自环境光：白天亮、夜里暗，不用另外设置
	ALBEDO = vec3(1.0);
	EMISSION = flash;
	ROUGHNESS = 1.0;
	ALPHA = clamp(v_fade * smoothstep(lobes, lobes * 0.15, r), 0.0, 1.0);
}
