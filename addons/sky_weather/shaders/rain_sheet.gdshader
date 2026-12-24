// 远处的雨幕和雪幕：两层套在镜头外面的圆筒，各贴一张向下滚动的雨丝（雪花）贴图。
// 颜色、浓淡、倾斜都在顶点上算好，每个像素只查一次表：它几乎铺满整个画面，这里省一点就是省很多
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_front, unshaded, fog_disabled, shadows_disabled;
#include "sky_common.gdshaderinc"
#include "sky_mist.gdshaderinc"

uniform sampler2D fall_map : filter_linear_mipmap, repeat_enable;     // L 雨丝，A 雪花
uniform float fallen = 0.0;          // 累计下落（米）
uniform float period = 112.0;        // 下落多少米循环一次
uniform vec3 velocity = vec3(0.0, -8.0, 0.0);
uniform float opacity = 0.2;
uniform float clock = 0.0;
uniform float flakes = 0.0;          // 0 雨，1 雪
uniform vec3 flash = vec3(0.0);
uniform float layers = 2.0;          // 画几层
uniform sampler2D ground_map : filter_linear, repeat_enable, hint_default_black;   // 与雨丝共用，见 precipitation.gdshaderinc
uniform vec4 ground_window = vec4(0.0);
uniform sampler2D frame_data : filter_nearest, repeat_disable;       // 以下三张与天空共用，见 sky_weather.gdshader
uniform sampler2D sky_lut : filter_linear, repeat_enable;
uniform sampler2D cloud_now : filter_linear_mipmap, repeat_disable;

varying vec3 v_fall;                 // 贴图坐标，浓度
varying vec3 v_color;

const float REPEATS = 17.0;          // 一圈贴几张

void vertex() {
	vec2 flat_dir = VERTEX.xz;
	float radius = 14.0 * pow(1.9, UV2.x);
	vec3 at = VERTEX * radius;
	if (ground_window.z > 0.5 && VERTEX.y < 0.0) {
		// 下端正好在地面上淡完，否则平地上会看到一道弧线。地面高度只知道附近十几米内的，更远的一层借用同一方向上的
		float ground = textureLod(ground_map, (CAMERA_POSITION_WORLD.xz + flat_dir * 13.0) * ground_window.x, 0.0).r + ground_window.y - CAMERA_POSITION_WORLD.y;
		at.y = clamp(ground, -0.7 * radius, 0.35 * radius) + (UV.y > 0.5 ? 0.16 * radius : 0.0);
	}
	vec3 world = at + CAMERA_POSITION_WORLD;
	float tile = period / round(period / (radius * TAU / REPEATS));       // 竖直方向要整除循环长度，滚动才没有接缝
	float lean = dot(velocity.xz, vec2(-VERTEX.z, VERTEX.x)) / -velocity.y;      // 顺着风倾斜
	float around = UV.x * TAU;
	v_fall.x = UV.x * REPEATS + UV2.x * 0.37 + world.y * lean / (radius * TAU / REPEATS);
	v_fall.y = (fallen - world.y) / tile + UV2.x * 0.61;
	// 一阵一阵扫过来的疏密变化；上下两端淡出
	float sweep = 0.72 + 0.28 * sin(around * 3.0 + clock * 0.9 + UV2.x) * sin(around * 7.0 - clock * 0.6 + UV2.x * 2.4);
	v_fall.z = opacity * UV.y * sweep;
	VERTEX = UV2.x < layers - 0.5 ? (VIEW_MATRIX * vec4(world, 1.0)).xyz : vec3(0.0, 0.0, 8.0);
	NORMAL = vec3(0.0, 0.0, 1.0);
	// 雨幕和雾是同一种颜色，只稍微亮一点
	vec4 sun = texelFetch(frame_data, ivec2(2, 0), 0);
	vec4 moon = texelFetch(frame_data, ivec2(3, 0), 0);
	vec4 key = texelFetch(frame_data, ivec2(4, 0), 0);
	vec3 dir = normalize(vec3(flat_dir.x, 0.04, flat_dir.y));
	Air low = air_under_clouds(sky_lut, cloud_now, sky_uv(dir), key.rgb, dot(dir, key.w > 0.5 ? moon.xyz : sun.xyz));
	v_color = low.fog * texelFetch(frame_data, ivec2(7, 0), 0).x * 1.22 + flash * 0.12;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	v_color = mix(v_color * 12.92, 1.055 * pow(max(v_color, vec3(1e-6)), vec3(1.0 / 2.4)) - 0.055, step(vec3(0.0031308), v_color));
#endif
}

void fragment() {
	vec4 t = texture(fall_map, v_fall.xy);
	ALBEDO = v_color;
	ALPHA = clamp(v_fall.z * (mix(t.r, t.a, flakes) + 0.10), 0.0, 1.0);
}
