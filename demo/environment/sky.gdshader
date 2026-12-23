// 演示用天空：昼夜渐变 + 太阳光晕 + 静态云层
// 太阳方向由 day_light.gd 传入，且不使用 TIME / LIGHT0_*：
// 天空反射贴图只在"时刻"变化时重算，平时零开销
shader_type sky;

uniform vec3 zenith : source_color = vec3(0.16, 0.36, 0.72);
uniform vec3 horizon : source_color = vec3(0.70, 0.80, 0.90);
uniform vec3 below : source_color = vec3(0.45, 0.50, 0.52);
uniform vec3 sun_direction = vec3(0.0, 1.0, 0.0);
uniform vec3 glow : source_color = vec3(1.0, 0.85, 0.65);
uniform float glow_strength = 0.5;
uniform vec3 cloud_lit : source_color = vec3(1.0, 0.98, 0.95);
uniform vec3 cloud_dark : source_color = vec3(0.62, 0.68, 0.76);
uniform float cloud_cover : hint_range(0.0, 1.0) = 0.52;
uniform float cloud_edge : hint_range(0.0, 1.0) = 0.0;   // 0 = 写实的薄云，1 = 卡通云：边缘干脆、明暗分两档
uniform float cloud_scale = 1.0;
uniform float stars : hint_range(0.0, 1.0) = 0.0;
uniform float disc = 14.0;                               // 太阳 / 月亮圆面的亮度
uniform vec2 disc_size = vec2(0.99965, 0.99985);
uniform float exposure = 1.0;
uniform sampler2D noise_map : filter_linear_mipmap, repeat_enable;

float hash3(vec3 p) {
	uvec3 q = uvec3(ivec3(floor(p * 8.0)) + ivec3(65536));
	uint n = q.x * 1597334677u ^ q.y * 3812015801u ^ q.z * 2798796415u;
	n = (n ^ (n >> 15u)) * 2246822519u;
	n = (n ^ (n >> 13u)) * 3266489917u;
	return float(n >> 8u) / 16777215.0;
}

void sky() {
	vec3 dir = EYEDIR;
	vec3 sun = sun_direction;
	float h = dir.y;
	float mu = max(dot(dir, sun), 0.0);

	// 地平线两侧都平滑过渡，不留接缝
	float up = max(h + 0.03, 0.0);
	vec3 c = mix(horizon, zenith, 1.0 - exp(-pow(up, 1.25) * 6.5));
	c = mix(c, below, smoothstep(0.05, -0.8, h));
	// 太阳附近的大气散射，地平线处更宽
	float haze = exp(-max(h, 0.0) * 5.0);
	c += glow * glow_strength * (pow(mu, 6.0) * 0.35 * (0.4 + haze) + pow(mu, 42.0) * 0.55);

	if (stars > 0.0 && h > 0.0) {
		// 把天球切成小格，每格最多一颗星，位置在格内随机
		vec3 id = floor(dir * 64.0);
		float r = hash3(id + 0.5);
		vec3 at = normalize(id + 0.5 + (vec3(hash3(id + 11.3), hash3(id + 27.1), hash3(id + 43.7)) - 0.5) * 0.5);
		float size = mix(0.0011, 0.0030, hash3(id + 7.0));
		float star = smoothstep(size, size * 0.25, length(dir - at)) * step(0.93, r);
		c += vec3(0.80, 0.90, 1.0) * star * stars * mix(0.5, 2.4, hash3(id + 3.0)) * smoothstep(0.02, 0.30, h);
	}

	if (h > 0.015 && cloud_cover > 0.0) {
		vec2 uv = (dir.xz / (h + 0.16) * 0.125 + vec2(0.13, 0.41)) * cloud_scale;
		float n = textureLod(noise_map, uv, 0.0).a * 0.62 + textureLod(noise_map, uv * 2.7 + 0.2, 0.0).a * 0.26 + textureLod(noise_map, uv * 7.1, 0.0).a * 0.12;
		// 卡通云只用大轮廓，去掉细碎的边缘
		n = mix(n, textureLod(noise_map, uv * 0.8, 1.5).a * 0.80 + textureLod(noise_map, uv * 2.3 + 0.2, 1.0).a * 0.20, cloud_edge);
		float edge = 1.0 - cloud_cover;
		float d = smoothstep(edge, edge + mix(0.32, 0.035, cloud_edge), n) * smoothstep(0.01, 0.11, h);
		vec2 toward = normalize(sun.xz - dir.xz + 1e-4) * 0.012;
		float n2 = textureLod(noise_map, uv + toward, 0.0).a * 0.62 + textureLod(noise_map, (uv + toward) * 2.7 + 0.2, 0.0).a * 0.38;
		float light = clamp(0.62 + (n - n2) * 2.6, 0.0, 1.0);
		light = mix(light, smoothstep(0.56, 0.62, light - (n - edge) * 0.35 + 0.10), cloud_edge);
		vec3 cloud = mix(cloud_dark, cloud_lit, light);
		cloud += glow * glow_strength * pow(mu, 10.0) * (1.0 - d * 0.6) * 0.9;
		c = mix(c, cloud, d * mix(0.88, 0.97, cloud_edge));
	}
	if (!AT_CUBEMAP_PASS) {
		c += glow * smoothstep(disc_size.x, disc_size.y, mu) * disc * step(0.0, h);
	}
	COLOR = c * exposure;
}
