// 远景：每棵树只有一个朝向镜头的面片，画面来自预先从 6×6 个方向拍好的贴图（半球八面体排列）。
// 贴图里存的是深浅、遮蔽和法线，不是最终颜色，所以昼夜、四季、雨雪不需要重新拍。
// 会落叶的树另有一套光枝的照片：叶子一团一团地换成树枝。冬天只读光枝这一套，比夏天还省。
#include "tree_common.gdshaderinc"

#define FRAMES 6.0
#define CARD_TILT 0.42        // 这两个值与 tree_impostor_baker.gd 相同
#define WEIGHT_FLOOR 0.06

uniform sampler2DArray shot_map : filter_linear_mipmap, repeat_disable;       // R 深浅 G 是不是叶子 B 遮蔽 A 覆盖率（预乘）
uniform sampler2DArray shot_normal : filter_linear_mipmap, repeat_disable;    // RG 法线的球极投影（预乘）
uniform sampler2DArray shot_bare : filter_linear_mipmap, repeat_disable;      // 光枝：R 深浅 G 覆盖率（预乘）
uniform bool has_bare = false;
uniform float radius = 5.0;           // 包住整棵树的球
uniform vec3 shadow_tint : source_color = vec3(0.42, 0.50, 0.66);

varying vec4 v_light;                 // 只在 fragment 里写
varying flat float v_real;            // 真实阴影的比重
varying flat vec4 v_rnd;
varying flat vec3 v_weights;
varying flat vec4 v_which;            // 树的变体，出现程度，随机色调，在屏幕上有多少像素高（以 2 为底的对数）
varying vec4 v_q01;                   // 在三张照片里各自的位置，0..1 之外没有画面
varying vec2 v_q2;
varying flat vec4 v_cell;             // 第一张照片的格子，第二张相对它的偏移
varying vec2 v_burn;                  // 这棵树烧了几秒，离地高度占树高的比例
varying flat vec4 v_turn;             // 树的朝向（绕竖轴旋转），法线转回世界用

vec3 frame_direction(vec2 cell) {
	vec2 e = cell / (FRAMES - 1.0) * 2.0 - 1.0;
	vec2 p = vec2(e.x + e.y, e.x - e.y) * 0.5;
	return normalize(vec3(p.x, 1.0 - abs(p.x) - abs(p.y), p.y));
}

vec2 frame_uv(vec2 cell, vec3 from, vec3 ray) {
	vec3 d = frame_direction(cell);
	vec3 right = normalize(cross(vec3(0.0, 1.0, 0.0), d));
	vec3 up = cross(d, right);
	vec3 hit = from - ray * (dot(from, d) / min(dot(ray, d), -0.05));     // 视线与这一张照片所在平面的交点
	return vec2(dot(hit, right), -dot(hit, up)) / (radius * 2.0) + 0.5;
}

float inside(vec2 q) {
	vec2 e = step(vec2(0.012), q) * step(q, vec2(0.988));
	return e.x * e.y;
}

void vertex() {
	vec3 origin = MODEL_MATRIX[3].xyz;
	float grown = length(MODEL_MATRIX[1].xyz);
	vec3 middle = origin + MODEL_MATRIX[1].xyz * tree_height * 0.5;
	vec3 cam = MAIN_CAM_INV_VIEW_MATRIX[3].xyz;
	float dist = distance(cam, middle);
	float shown = smoothstep(lod_distance.z, mix(lod_distance.z, lod_distance.w, 0.6), dist);
	if (shown <= 0.0) {
		VERTEX = vec3(0.0, 0.0, 8.0);
	} else {
		v_rnd = tree_random(origin);
		mat3 turn = mat3(MODEL_MATRIX) / grown;
		bool ortho = PROJECTION_MATRIX[3][3] > 0.5;
		vec3 view = ortho ? INV_VIEW_MATRIX[2].xyz : normalize(cam - middle);
		vec3 right = normalize(cross(vec3(0.0, 1.0, 0.0), view) + vec3(1e-5, 0.0, 0.0));
		vec3 up = cross(view, right);
		// 接近平视时用按轮廓裁好的八边形，俯视时用整个正方形
		vec2 corner = abs(view.y) < CARD_TILT ? VERTEX.xy : UV;
		vec3 offset = (right * corner.x + up * corner.y) * radius * 2.0 * grown;

		// 挑出最接近视线方向的三张照片
		vec3 d = view * turn;
		d.y = max(d.y, 0.0);
		d /= abs(d.x) + d.y + abs(d.z);
		vec2 grid = clamp(vec2(d.x + d.z, d.x - d.z) * 0.5 + 0.5, 0.0, 1.0) * (FRAMES - 1.0);
		vec2 cell = min(floor(grid), FRAMES - 2.0);
		vec2 f = grid - cell;
		vec2 side = f.x > f.y ? vec2(1.0, 0.0) : vec2(0.0, 1.0);
		v_weights = vec3(1.0 - max(f.x, f.y), abs(f.x - f.y), min(f.x, f.y));
		// 比重很小的照片不参与，平视时大多只剩两张，少采样三分之一
		v_weights = max(v_weights - WEIGHT_FLOOR, 0.0);
		v_weights /= v_weights.x + v_weights.y + v_weights.z;
		vec3 from = offset * turn / grown;
		vec3 ray = ortho ? -view : normalize(middle + offset - cam);
		ray = ray * turn;
		v_q01 = vec4(frame_uv(cell, from, ray), frame_uv(cell + side, from, ray));
		v_q2 = frame_uv(cell + 1.0, from, ray);
		v_cell = vec4(cell, side);

		vec3 world = middle + offset;
		vec2 bend = trunk_bend(origin, v_rnd, TIME);
		float h = max(world.y - origin.y, 0.0) / (tree_height * grown);
		v_burn = vec2(burn_age(origin), h);
		world.xz += bend * h * h;
		// 往镜头方向挪一点，不会被自己脚下的坡挡住
		VERTEX = (VIEW_MATRIX * vec4(world, 1.0)).xyz;
		NORMAL = vec3(0.0, 0.0, 1.0);
		float tall = radius * grown * abs(PROJECTION_MATRIX[1][1]) * VIEWPORT_SIZE.y / (ortho ? 1.0 : dist);
		v_which = vec4(INSTANCE_CUSTOM.x, shown, INSTANCE_CUSTOM.y, log2(max(tall, 1.0)));
		v_turn = vec4(turn[0].x, turn[0].z, turn[2].x, turn[2].z);
		v_real = 1.0 - smoothstep(shadow_fade.x, shadow_fade.y, dist);
	}
}

void fragment() {
	float left = 1.0;                    // 剩多少叶子
	float bloomed = 0.0;                 // 开了多少花
	if (leaf_amount < 1.0) {             // 花只在叶子长齐之前开
		bloomed = tree_bloom(v_rnd);
		left = tree_foliage(v_rnd, bloomed);
	}
	vec3 at0 = vec3((v_cell.xy + v_q01.xy) / FRAMES, v_which.x);
	vec3 at1 = vec3((v_cell.xy + v_cell.zw + v_q01.zw) / FRAMES, v_which.x);
	vec3 at2 = vec3((v_cell.xy + 1.0 + v_q2) / FRAMES, v_which.x);
	vec3 w = v_weights * vec3(inside(v_q01.xy), inside(v_q01.zw), inside(v_q2));
	vec4 s = vec4(0.0);
	if (left > 0.0) {
		s = texture(shot_map, at0) * w.x + texture(shot_map, at1) * w.y;
		if (v_weights.z > 0.0) {
			s += texture(shot_map, at2) * w.z;
		}
	}
	float cover = s.a;
	float leafy = sat(s.g / max(s.a, 1e-3));
	float grain = 0.0;
	float burn = -1.0;
	float fallen = 0.0;                  // 这一小片叶子落了没有
	if (v_burn.x > 0.0) {
		grain = textureLod(noise_map, v_q01.xy * 2.3 + v_rnd.zw, 0.0).g;
		burn = v_burn.x - v_burn.y * 5.0 - grain * 3.0;
		fallen = step(3.5, burn) * step(0.5, leafy);
	}
	if (left <= 0.0) {
		fallen = 1.0;
	} else if (left < 1.0) {
		// 树冠前后有好几层叶子，落掉一半时，看上去大部分还遮着
		float clump = textureLod(noise_map, v_q01.xy * 2.1 + v_rnd.yz, clamp(9.0 - v_which.w, 0.0, 3.0)).b;
		fallen = max(fallen, leafy * smoothstep(-0.05, 0.05, clump - sqrt(left) * 1.1 + 0.05));
	}
	if (has_bare && fallen > 0.0) {
		// 三张照片不混合，每一小格按比重挑一张：细枝本来就碎，看不出差别，采样少一半多
		vec2 grid = floor(v_q01.xy * exp2(floor(v_which.w) - 1.0) + v_rnd.xy * 64.0);
		float luck = fract(52.9829189 * fract(dot(grid, vec2(0.06711056, 0.00583715))));
		vec4 pick = luck < v_weights.x ? vec4(at0, inside(v_q01.xy)) : (luck < v_weights.x + v_weights.y ? vec4(at1, inside(v_q01.zw)) : vec4(at2, inside(v_q2)));
		vec2 b = textureLod(shot_bare, pick.xyz, log2(float(textureSize(shot_bare, 0).x) / FRAMES) - v_which.w).rg * pick.w;
		if (b.g > 0.04) {
			// 细枝在远处不到一个像素宽：画成一小撮一小撮的，盖住的面积比覆盖率略小，树冠边缘疏、枝干实，不会糊成一团。
			// 一撮约三四个像素：再细就会闪，再粗就成了墨点。大小按 2 的倍数跳，走近时不会一直滑动
			float tufts = clamp(floor(v_which.w - 6.0 + v_rnd.g), -3.0, 3.0);
			float tuft = textureLod(noise_map, v_q01.xy * exp2(tufts) + v_rnd.xz, max(8.5 + tufts - v_which.w, 0.0)).g - 0.5;
			float gone = smoothstep(0.5, 3.5, burn);      // 着火以后细枝先烧光，只剩粗的枝干
			float thick = sat((pow(b.g, 1.35) - 0.5 + tuft * min((1.0 - b.g) * 4.0, 1.0) * (1.0 - gone) - 0.3 * gone) * 3.0 + 0.5);      // 边缘收紧，各种渲染器的粗细才一致
			b *= thick / b.g;
		}
		s = mix(s, vec4(b.r, 0.0, b.g * 0.85, b.g), fallen);
	} else {
		s *= 1.0 - fallen;
	}
	// 一小片一小片地长出来，斑块大小接近叶簇
	if (s.a < 0.26 || (v_which.y < 0.999 && textureLod(noise_map, v_q01.xy * 1.7 + v_rnd.xy, 0.0).g * 0.8 + 0.1 >= v_which.y)) {
		discard;
	}
	// 光枝没有拍法线：一根根圆枝条受光很平均，当作朝着镜头、略微朝上
	vec3 n = normalize(INV_VIEW_MATRIX[2].xyz * 0.6 + vec3(0.0, 0.7, 0.0));
	if (left > 0.0) {
		vec2 q = texture(shot_normal, at0).rg * w.x + texture(shot_normal, at1).rg * w.y;
		if (v_weights.z > 0.0) {
			q += texture(shot_normal, at2).rg * w.z;
		}
		q = (q / max(cover, 1e-3) * 2.0 - 1.0) * 1.8;
		float qq = dot(q, q);
		vec3 m = vec3(2.0 * q.x, 1.0 - qq, 2.0 * q.y) / (1.0 + qq);       // 球极投影：两个通道就能存下朝下的面，插值也平滑
		m = normalize(vec3(m.x * v_turn.x + m.z * v_turn.z, m.y, m.x * v_turn.y + m.z * v_turn.w));
		n = normalize(mix(m, n, fallen));
	}
	ALPHA = s.a;
	ALPHA_SCISSOR_THRESHOLD = 0.28;
	ALPHA_ANTIALIASING_EDGE = 0.22;
	ALPHA_TEXTURE_COORDINATE = vec2(0.0);
	s.rgb /= s.a;
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
	leafy = sat(s.g);
	float char = 0.0;
	if (v_burn.x > 0.0) {
		char = smoothstep(0.0, mix(6.0, 2.2, leafy), burn);
		EMISSION = from_linear(mix(ember_glow(burn, grain), vec3(0.95, 0.20, 0.018) * (smoothstep(0.3, 1.3, burn) * smoothstep(0.30, 0.75, grain)), leafy), OUTPUT_IS_SRGB);
	}
	float ao = sat(s.b);
#ifdef LOOK_TOON
	float tone = floor(sat(s.r * 0.35 + 0.25 + sat(n.y * 0.5 + 0.5) * 0.5) * 4.0 + 0.5) / 4.0;
	vec3 c = leaf_color(tone, v_rnd, mix(ao, 0.8, 0.6), 0.5, bloomed, OUTPUT_IS_SRGB) * 1.25;
#elif defined(LOOK_LOW_POLY)
	vec3 c = leaf_color(0.35 + 0.3 * sat(n.y), v_rnd, ao, 0.5, bloomed, OUTPUT_IS_SRGB) * 1.15;
#else
	vec3 c = leaf_color(s.r, v_rnd, ao, 0.5, bloomed, OUTPUT_IS_SRGB) * 0.91;
#endif
	c = mix(mix(to_linear(bark_dark, OUTPUT_IS_SRGB), to_linear(bark_light, OUTPUT_IS_SRGB), s.r) * mix(vec3(1.0), TWIG_TINT, fallen * sat(1.6 - s.r * 2.0)) * mix(0.85, 1.12, v_rnd.g) * brightness, c, leafy);
	c *= mix(vec3(1.0), vec3(0.64, 0.68, 0.60), wetness);
	c = mix(c, vec3(0.022, 0.018, 0.015), char);
	float snow = (1.0 - char * leafy) * mix(0.55, 1.0, leafy) * snow_on(n - vec3(0.0, 0.40 * (1.0 - leafy), 0.0), ao, sat(s.r * 0.7 + 0.15));
	ALBEDO = from_linear(mix(c, snow_color(OUTPUT_IS_SRGB), snow), OUTPUT_IS_SRGB);
	v_light = vec4(ao, v_real, leafy, snow);
	BACKLIGHT = leaf_through(c, bloomed, OUTPUT_IS_SRGB) * (translucency * mix(0.25, 1.0, ao) * 0.8 * leafy * (1.0 - snow) * (1.0 - char));
	ROUGHNESS = mix(mix(0.7, 0.4, wetness), 0.9, snow);
	SPECULAR = mix(0.14, 0.5, wetness) * ao;
	AO = mix(0.30, 1.0, ao) * 0.9;
	AO_LIGHT_AFFECT = 0.0;
}

#include "tree_leaf_light.gdshaderinc"
