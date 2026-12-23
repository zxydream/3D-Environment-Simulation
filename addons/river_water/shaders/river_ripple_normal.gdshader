// 把模拟得到的高度换算成水面着色器要用的量，每个像素因此只需要采样一次：
//   RG 坡度  B 聚光程度（波峰像透镜一样把阳光聚到河底）  A 泡沫
shader_type texture_blit;
render_mode blend_disabled;

uniform sampler2D state : hint_blit_source0, filter_nearest, repeat_disable;
uniform vec2 window_size = vec2(4.0, 16.0);

void blit() {
	ivec2 res = textureSize(state, 0);
	ivec2 at = ivec2(UV * vec2(res));
	vec4 me = texelFetch(state, at, 0);
	vec4 l = texelFetch(state, max(at - ivec2(1, 0), ivec2(0)), 0);
	vec4 r = texelFetch(state, min(at + ivec2(1, 0), res - 1), 0);
	vec4 u = texelFetch(state, max(at - ivec2(0, 1), ivec2(0)), 0);
	vec4 d = texelFetch(state, min(at + ivec2(0, 1), res - 1), 0);
	vec2 cell = window_size / vec2(res);
	vec4 near = mix(vec4(me.r), vec4(l.r, r.r, u.r, d.r), vec4(l.a, r.a, u.a, d.a));
	vec2 slope = vec2(near.y - near.x, near.w - near.z) / (2.0 * cell);
	float focus = (2.0 * me.r - near.x - near.y) / (cell.x * cell.x) + (2.0 * me.r - near.z - near.w) / (cell.y * cell.y);
	COLOR0 = vec4(clamp(slope * 1.8, vec2(-1.2), vec2(1.2)), clamp(focus * 0.20, -0.65, 2.4), me.b) * me.a;
}
