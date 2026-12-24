// 雨丝
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, shadows_disabled, specular_disabled, vertex_lighting;
#include "precipitation.gdshaderinc"

uniform float opacity = 0.5;
uniform float thickness = 0.0035;
uniform float shutter = 0.034;       // 曝光时间（秒）：决定雨丝的长短
uniform vec3 flash = vec3(0.0);         // 闪电照亮的一瞬间

varying float v_fade;

void vertex() {
	vec3 r = hash_u3(uvec3(uint(INSTANCE_ID), 17u, 91u));
	vec3 r2 = hash_u3(uvec3(uint(INSTANCE_ID), 53u, 7u));
	vec3 cam = CAMERA_POSITION_WORLD;
	// 大雨点落得快。倍率取八分之几，位移才能无缝循环
	float rate = (7.0 + floor(r2.x * 4.0)) / 8.0;
	vec3 p = wrap_box(r * box + fallen * rate, box_center(cam, INV_VIEW_MATRIX[2].xyz));
	vec3 v = velocity * rate;
	float len = length(v) * shutter * mix(0.7, 1.25, r2.y);
	vec3 along = normalize(v);
	vec3 to_cam = cam - p;
	float dist = length(to_cam);
	bool ortho = PROJECTION_MATRIX[3][3] > 0.5;
	float pixel = 2.0 * (ortho ? 1.0 : dist) / (abs(PROJECTION_MATRIX[1][1]) * VIEWPORT_SIZE.y);
	float wide = max(thickness * mix(0.7, 1.3, r2.z), pixel * 0.9);
	v_fade = opacity * min(thickness / wide * 1.6, 1.0) * smoothstep(0.6, 2.2, dist);
	vec2 rim = abs(p.xz - box_center(cam, INV_VIEW_MATRIX[2].xyz).xz) / (box.xz * 0.5);
	v_fade *= 1.0 - smoothstep(0.75, 1.0, max(rim.x, rim.y));
	if (p.y < ground_at(p.xz) || v_fade < 0.002) {
		VERTEX = vec3(0.0, 0.0, 8.0);      // 落到地面或屋顶上：收成一个点，不再绘制
	} else {
		vec3 side = normalize(cross(along, to_cam) + vec3(1e-5, 0.0, 0.0));
		vec3 world = p + along * (UV.y - 0.5) * len + side * (UV.x - 0.5) * wide * 2.0;
		VERTEX = (VIEW_MATRIX * vec4(world, 1.0)).xyz;
	}
	NORMAL = vec3(0.0, 0.0, 1.0);
}

void fragment() {
	float across = 1.0 - abs(UV.x * 2.0 - 1.0);
	float ends = smoothstep(0.0, 0.35, UV.y) * smoothstep(1.0, 0.75, UV.y);
	// 颜色来自环境光：白天亮、夜里暗，不用另外设置
	ALBEDO = vec3(1.05, 1.12, 1.18);
	EMISSION = flash;
	ROUGHNESS = 1.0;
	ALPHA = clamp(v_fade * across * ends, 0.0, 1.0);     // 极细的线在多重采样下会插值越界
}
