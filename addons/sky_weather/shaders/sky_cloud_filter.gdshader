// 抹平云图里的采样颗粒：步进的起点逐像素错开，相邻 3×3 个像素正好覆盖整个步长，取平均就互相抵消。
// 透明度差别大的地方少抹一些，云的轮廓保持清晰
shader_type texture_blit;
render_mode blend_disabled;

uniform sampler2D raw : hint_blit_source0, filter_nearest;

void blit() {
	ivec2 at = ivec2(FRAGCOORD.xy);
	ivec2 last = textureSize(raw, 0) - 1;
	vec4 here = texelFetch(raw, at, 0);
	vec4 sum = here;
	float total = 1.0;
	for (int i = 0; i < 9; i++) {
		if (i != 4) {
			vec4 n = texelFetch(raw, clamp(at + ivec2(i % 3 - 1, i / 3 - 1), ivec2(0), last), 0);
			float d = n.a - here.a;
			float w = exp(-d * d * 30.0);
			sum += n * w;
			total += w;
		}
	}
	float noise = fract(sin(dot(FRAGCOORD.xy, vec2(12.9898, 78.233))) * 43758.5453) - 0.5;
	COLOR0 = sum / total + noise / 255.0;
}
