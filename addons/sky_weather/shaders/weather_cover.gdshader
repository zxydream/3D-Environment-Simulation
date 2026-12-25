// 给任意物体蒙上一层雨水或积雪。由 SkyWeather3D 挂到 weather_surface 组里的物体上（Material Overlay），
// 不改动物体原来的材质；天气干燥时会自动摘掉，没有开销。
shader_type spatial;
render_mode blend_mix, depth_draw_never;

uniform sampler2D noise_map : filter_linear_mipmap, repeat_enable;      // G 细节，B 大块疏密
uniform float wetness = 0.0;
uniform float rain = 0.0;
uniform float snow_cover = 0.0;
uniform sampler2D ground_map : filter_linear, repeat_enable, hint_default_black;   // 镜头周围的屋顶高度、水面高度，与雨丝共用
uniform vec4 ground_window = vec4(0.0);
uniform sampler2D heat_map : filter_linear, repeat_disable, hint_default_black;    // G = 被火烤化了多少
uniform vec4 heat_window = vec4(0.0);
instance uniform vec4 snow_cap = vec4(0.0, 1.0, 0.0, 2.0);      // 会动的物体由脚本更新：xyz 积雪朝着的方向，w 还剩多少。不动的物体 w = 2

varying vec3 v_world;
varying vec3 v_normal;
varying vec3 v_local;

// 雨点打在平面上的涟漪，返回坡度
vec2 rings(vec2 p, float amount) {
	vec2 slope = vec2(0.0);
	for (int i = 0; i < 2; i++) {
		float k = float(i);
		vec2 q = p * (7.0 + k * 3.1) + vec2(3.7, 9.1) * k;
		vec2 id = floor(q);
		vec3 h = fract(id.xyx * vec3(0.1031, 0.1030, 0.0973));
		h += dot(h, h.yxz + 33.33);
		h = fract((h.xxy + h.yzz) * h.zyx);
		float beat = TIME * (1.3 + 0.9 * h.x) + h.y * 9.0;
		float age = fract(beat);
		vec3 g = fract(h.yzx * 57.3 + floor(beat) * vec3(0.317, 0.713, 0.529));
		vec2 d = q - id - 0.33 - 0.34 * g.xy;
		float l = length(d);
		float front = l - age * 0.32;
		slope += d / max(l, 1e-3) * (sin(front * 50.0) * exp(-front * front * 300.0) * (1.0 - age) * (1.0 - age) * step(g.z, amount));
	}
	return slope;
}

// 淋不淋得到：头顶有屋顶，或者泡在水面以下，就淋不到。只知道镜头附近十几米内的情况，再远就当作露天
float in_the_open(vec3 p, vec3 cam) {
	if (ground_window.z < 0.5) {
		return 1.0;
	}
	vec2 h = textureLod(ground_map, p.xz * ground_window.x, 0.0).rg + ground_window.y - p.y;
	float hidden = max(smoothstep(0.9, 1.4, h.x), smoothstep(-0.03, 0.04, h.y));
	return 1.0 - hidden * smoothstep(13.5, 11.0, distance(p.xz, cam.xz));
}

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_normal = normalize(MODEL_NORMAL_MATRIX * NORMAL);
	v_local = VERTEX;
}

void fragment() {
	vec3 n = normalize(v_normal) * (FRONT_FACING ? 1.0 : -1.0);
	// 会动的物体，雪的纹理粘在物体上，否则滚动时花纹会从表面滑过去
	vec3 p = snow_cap.w > 1.5 ? v_world : v_local;
	vec2 at = p.xz + p.y * vec2(0.31, 0.47);
	float grain = texture(noise_map, at * 0.55).g;
	float patches = grain * 0.6 + texture(noise_map, at * 0.13).b * 0.4;
	// 雪先落满朝上的面，斜面上只挂住一部分，竖直的面留不住
	float left = snow_cover;
	vec2 huv = (v_world.xz - heat_window.xy) * heat_window.zw;
	if (heat_window.z > 0.0 && all(greaterThan(huv, vec2(0.0))) && all(lessThan(huv, vec2(1.0)))) {
		left *= 1.0 - textureLod(heat_map, huv, 0.0).g;
	}
	float snow = left > 0.0 ? smoothstep(0.0, 0.16, left * 1.35 - (1.0 - patches) * 0.95 * (1.0 - left * 0.5)) * smoothstep(0.36, 0.62, dot(n, snow_cap.xyz) + (grain - 0.5) * 0.45) * smoothstep(0.0, 0.25, snow_cap.w - (1.0 - patches) * 0.75) : 0.0;
	float outside = in_the_open(v_world, CAMERA_POSITION_WORLD);
	snow *= outside;
	float film = wetness * (1.0 - snow) * outside;
	float dim = 0.26 * film;
	float cover = 1.0 - (1.0 - dim) * (1.0 - snow);
	vec3 bump = vec3(0.0);
	float flat_top = smoothstep(0.80, 0.97, n.y);
	float dist = length(VERTEX);
	if (film * rain > 0.0 && flat_top > 0.0 && dist < 12.0) {
		bump.xz = rings(v_world.xz, rain) * (flat_top * film * 0.7 * smoothstep(12.0, 5.0, dist));
	}
	NORMAL = normalize((VIEW_MATRIX * vec4(n + bump, 0.0)).xyz);
	vec3 white = vec3(0.80, 0.85, 0.93);
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	white = vec3(0.906, 0.931, 0.968);
#endif
	ALBEDO = white * (snow / max(cover, 1e-3));
	ROUGHNESS = mix(mix(0.42, 0.16, film * (0.4 + 0.6 * flat_top)), 0.85, snow);
	SPECULAR = mix(0.95, 0.3, snow);       // 水膜的反光按覆盖率打了折扣，这里补回来
	ALPHA = clamp(cover, 0.0, 1.0);
}
