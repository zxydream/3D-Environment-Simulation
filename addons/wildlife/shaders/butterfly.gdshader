// 蝴蝶和飞蛾。一生就是从一朵花到另一朵花：飞过去、歇一会儿、再走。每只都由时间直接算出此刻在哪里
shader_type spatial;
render_mode cull_disabled, skip_vertex_transform;
#include "wildlife_common.gdshaderinc"

uniform bool moth = false;                 // 飞蛾：绕着火打转
uniform vec4 wing_main[8];                 // 翅的主色，w 大小
uniform vec4 wing_edge[8];                 // 镶边的颜色，w 镶边多宽
uniform vec4 wing_mark[8];                 // 斑点的颜色，w 花纹：0 素色 1 翅脉 2 眼斑 3 前翅尖的黑斑

varying vec3 v_wing;                       // 沿翅缘的位置，离翅缘多近，部位
varying flat ivec2 v_kind;                 // 种类，部位
varying float v_near;                      // 离得近才画细花纹

// 第 k 站：xz 离家多远，y 是随机数，小的那一半落下来歇脚
vec3 stop_at(float k, vec2 seed, float roam) {
	vec3 h = luck3(k, seed.x, seed.y * 1000.0);
	return vec3(on_disk(h.xy) * roam, h.z).xzy;
}

// 时刻 t 在哪里（相对家），w：1 在飞，0 歇着。low 是草尖离地多高，rest 是歇着时头朝哪
vec4 flight(float t, vec2 seed, float roam, float low, out vec2 rest) {
	float period = mix(6.5, 12.0, seed.x);
	float turn = t / period + seed.y * 37.0;
	float k = floor(turn);
	float f = turn - k;
	vec3 a = stop_at(k, seed, roam);
	vec3 b = stop_at(k + 1.0, seed, roam);
	float facing = fract((f < 0.5 ? a.y : b.y) * 57.0) * TAU;
	rest = vec2(cos(facing), sin(facing));
	bool rest_a = a.y < 0.55;
	bool rest_b = b.y < 0.55;
	float leave = rest_a ? 0.32 * fract(a.y * 17.0) + 0.05 : 0.0;       // 歇够了才走
	float u = sat((f - leave) / (1.0 - leave));
	float s = mix(u, u * u * (3.0 - 2.0 * u), 0.7);
	float air = sin(PI * u);
	float hop = smoothstep(0.0, 0.18, u) * smoothstep(0.0, 0.12, 1.0 - u);
	vec3 p = mix(a, b, s);
	p.y = mix(rest_a ? low : mix(0.7, 1.7, a.y), rest_b ? low : mix(0.7, 1.7, b.y), s);
	// 蝴蝶从不走直线：几个互不成比例的摆动叠在一起，两头收拢
	float w = t + seed.x * 91.0;
	p.xz += (vec2(sin(w * 1.13), cos(w * 0.91 + 2.0)) * 0.80 + vec2(sin(w * 2.6 + 1.0), sin(w * 3.1)) * 0.22) * air;
	p.y += (0.35 + 0.35 * sin(w * 0.9) + 0.20 * sin(w * 3.7) + 0.12 * sin(w * 6.1)) * hop;
	return vec4(p, (rest_a ? smoothstep(0.0, 0.02, f - leave) : 1.0) * (rest_b ? smoothstep(0.0, 0.015, 1.0 - f) : 1.0));
}

// 飞蛾绕着火：忽远忽近，转着圈往里扑
vec4 circling(float t, vec2 seed, float roam) {
	float w = t * mix(1.6, 2.6, seed.x) * (seed.y > 0.5 ? 1.0 : -1.0) + seed.y * 50.0;
	float r = roam * (0.42 + 0.30 * sin(t * 0.83 + seed.x * 40.0) + 0.16 * sin(t * 2.7 + seed.y * 20.0));
	return vec4(cos(w) * r, 0.75 + 0.45 * sin(t * 1.13 + seed.x * 9.0) + 0.16 * sin(t * 4.3 + seed.y * 9.0), sin(w + 0.5 * sin(t * 1.9)) * r, 1.0);
}

void vertex() {
	// 实例的变换里存的不是变换：X (活动半径, 坡度 xz)，Y (出场次序, 两个随机数)，Z (种类, 大小, 草尖离地多高)，原点是地面上的家
	vec3 home = MODEL_MATRIX[3].xyz;
	float roam = MODEL_MATRIX[0].x;
	vec2 slope = MODEL_MATRIX[0].yz;
	float rank = MODEL_MATRIX[1].x;
	vec2 seed = MODEL_MATRIX[1].yz;
	int kind = int(MODEL_MATRIX[2].x + 0.5);
	vec3 cam = MAIN_CAM_INV_VIEW_MATRIX[3].xyz;
	float dist = distance(home, cam);
	float here = roam > 0.0 ? smoothstep(rank, rank + 0.05, activity) * (1.0 - smoothstep(reach * 0.82, reach, dist)) : 0.0;
	if (here <= 0.0) {
		VERTEX = vec3(0.0, 0.0, 8.0);
		v_kind = ivec2(0);
	} else {
		const float STEP = 0.06;
		vec2 rest = vec2(1.0, 0.0);
		vec2 later;
		vec4 p = moth ? circling(clock, seed, roam) : flight(clock, seed, roam, MODEL_MATRIX[2].z, rest);
		vec4 q = moth ? circling(clock + STEP, seed, roam) : flight(clock + STEP, seed, roam, MODEL_MATRIX[2].z, later);
		vec4 scared = moth ? vec4(0.0) : dodge(home + p.xyz);
		float air = max(p.w, scared.w);
		vec3 at = home + p.xyz * vec3(1.0, mix(0.35, 1.0, here), 1.0) + scared.xyz;
		at.y += dot(slope, p.xz);
		at.xz += wind * 0.05 * air * sin(clock * 1.7 + seed.x * 30.0);

		// 扇翅：一阵快扇，偶尔滑一下；歇着时慢慢开合
		float beat = clock * mix(7.0, 9.0, seed.x) * TAU * (moth ? 1.6 : 1.0) + seed.y * 40.0;
		float glide = moth ? 0.0 : smoothstep(0.62, 0.80, sin(clock * 2.3 + seed.x * 60.0));
		float up = mix(0.42 + 0.98 * sin(beat), 0.30, glide * 0.85);
		float resting = moth ? 0.0 : mix(0.30, 1.42, smoothstep(-0.3, 0.6, sin(clock * mix(0.9, 1.6, seed.y) + seed.x * 20.0)));
		int part = int(UV2.x + 0.5);
		if (part >= 2) {
			up = mix(0.42 + 0.80 * sin(beat - 0.45), 0.25, glide * 0.85);      // 后翅慢半拍
		}
		float lift = mix(resting, up, air);
		at.y += 0.030 * sin(beat - 1.2) * air * (1.0 - glide);

		vec3 way = (q.xyz - p.xyz) / STEP;
		way.y += dot(slope, way.xz);
		vec3 ahead = normalize(vec3(way.x, clamp(way.y, -0.9, 0.9) * 0.6, way.z) + vec3(rest.x, 0.0, rest.y) * 0.05);
		ahead = normalize(mix(vec3(rest.x, 0.12, rest.y), ahead, air));
		vec3 right = normalize(cross(ahead, vec3(0.0, 1.0, 0.0)));
		vec3 above = cross(right, ahead);

		vec4 tint = wing_main[kind];
		float s = 0.084 * size * tint.w * MODEL_MATRIX[2].y * here;
		// 远处至少有几个像素大，免得一闪一闪
		s = max(s, pixel_at(distance(at, cam), PROJECTION_MATRIX, VIEWPORT_SIZE) * 1.1 * here);
		vec3 v = VERTEX;
		vec3 n = NORMAL;
		if (part > 0) {
			float side = UV2.y;
			if (part == 3 && abs(wing_mark[kind].w - 1.6) > 0.05) {
				v = vec3(0.6 * side, 0.0, 0.6);      // 只有凤蝶有尾突
			}
			float c = cos(lift);
			float d = sin(lift);
			v = vec3(v.x * c, v.y + abs(v.x) * d, v.z);
			n = vec3(-side * d, c, 0.0);
		}
		vec3 world = at + (right * v.x + above * v.y - ahead * v.z) * s;
		VERTEX = (VIEW_MATRIX * vec4(world, 1.0)).xyz;
		NORMAL = mat3(VIEW_MATRIX) * (right * n.x + above * n.y - ahead * n.z);
		v_wing = vec3(UV, float(part));
		v_kind = ivec2(kind, part);
		v_near = 1.0 - smoothstep(9.0, 20.0, distance(at, cam));
	}
}

void fragment() {
	vec4 body = wing_main[v_kind.x];
	vec4 edge = wing_edge[v_kind.x];
	vec4 mark = wing_mark[v_kind.x];
	vec3 c = to_linear(body.rgb, true);
	vec3 rim = to_linear(edge.rgb, true);
	vec3 dot_ = to_linear(mark.rgb, true);
	if (v_kind.y == 0) {
		c = mix(rim, c, 0.25) * 0.6;
		BACKLIGHT = vec3(0.0);
	} else {
		float along = v_wing.x;
		float near_edge = v_wing.y;
		float fore = v_kind.y == 1 ? 1.0 : 0.0;
		float soft = mix(0.10, 0.03, v_near);
		c *= mix(0.72, 1.0, smoothstep(0.0, 0.45, near_edge));                       // 翅根暗一些
		float border = smoothstep(1.0 - edge.w - soft, 1.0 - edge.w + soft, near_edge);
		float style = mark.w;
		if (look == 0 && style > 0.5 && style < 1.9) {
			float vein = abs(fract(along * 8.0) - 0.5) * 2.0;                        // 从翅根散开的翅脉
			border = max(border, smoothstep(0.80, 0.97, vein) * smoothstep(0.15, 0.4, near_edge) * v_near * 0.8);
		}
		if (style > 2.5) {
			border = max(border, fore * smoothstep(0.62, 0.86, near_edge) * smoothstep(0.30, 0.42, along) * (1.0 - smoothstep(0.62, 0.72, along)));      // 前翅尖的黑斑
		}
		c = mix(c, rim, border);
		// 镶边里的一圈浅斑，或者翅面上的眼斑
		vec2 cell = vec2(fract(along * 9.0) - 0.5, (near_edge - (1.0 - edge.w * 0.45)) * 5.0);
		float spot = 1.0 - smoothstep(0.20, 0.34, length(cell));
		if (style > 1.9 && style < 2.5) {
			cell = vec2((along - (fore > 0.5 ? 0.40 : 0.60)) * 11.0, (near_edge - 0.76) * 5.5);
			spot = 1.0 - smoothstep(0.55, 0.72, length(cell));
			dot_ = mix(rim * 0.5, dot_, smoothstep(0.20, 0.34, length(cell)));          // 眼斑中间有深色的瞳
		} else if (style > 2.5) {
			cell = vec2((along - 0.62) * 8.0, (near_edge - 0.55) * 4.0);
			spot = 1.0 - smoothstep(0.35, 0.5, length(cell));
		}
		c = mix(c, dot_, spot * (look == 2 ? 0.0 : 1.0) * mix(0.35, 1.0, v_near) * step(0.5, style));
		if (!FRONT_FACING) {
			c = mix(c, vec3(dot(c, vec3(0.3, 0.6, 0.1))) * vec3(1.05, 0.98, 0.82), 0.35);      // 翅的反面颜色淡一些
		}
		BACKLIGHT = from_linear(c * 0.55, OUTPUT_IS_SRGB);
	}
	ALBEDO = from_linear(c, OUTPUT_IS_SRGB);
	ROUGHNESS = 0.75;
	SPECULAR = 0.25;
}
