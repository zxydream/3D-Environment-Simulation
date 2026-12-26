// ============================================================================
//  所有的鸟，还有蝙蝠。几种飞法共用一套骨架动作：
//    0 停落  从一处飞到另一处，落下以后蹦跳、啄食、张望。脚本只在起飞那一刻写一次起点和终点
//    1 掠飞  贴着地面和水面来回穿梭（燕子、蝙蝠）
//    2 盘旋  绕着一处转圈（鹰、寒鸦）
//    3 列队  排成人字从天上飞过（雁）
//  位置都能由 clock 直接算出，朝向、侧倾从前后两个时刻的位置差求得
// ============================================================================
shader_type spatial;
render_mode cull_disabled, skip_vertex_transform;
#include "wildlife_common.gdshaderinc"

uniform int flight = 0;                    // 上面四种之一
uniform vec3 plumage[36];                  // 每个种类六种颜色：背、腹、翅、点缀、喙和腿、胸
uniform vec2 beat = vec2(9.0, 0.6);        // 每秒扇几下，扇幅（弧度）
uniform float glide = 0.0;                 // 滑翔的比例
uniform float dihedral = 0.12;             // 滑翔时翅膀上翘多少
uniform float stand = 0.046;               // 身体中心离脚底多高
uniform float chord = 0.05;                // 翅膀前后有多宽
uniform float presence = 1.0;              // 0 = 还在很远的地方，1 = 已经到了
uniform float arriving = 0.0;              // presence 每秒变多少
uniform vec4 center = vec4(0.0);           // 活动的中心，w 活动半径
uniform vec4 tempo = vec4(0.0);            // 掠飞、盘旋：(角速度, 左右乱晃或一群散得多开, 来去的方向, 来去多远)；列队：(速度, 起飞时刻, 一共飞多久, 0)
uniform vec3 heading = vec3(0.0, 0.0, 1.0);          // 列队时往哪飞
uniform vec2 height_range = vec2(1.0, 8.0);          // 最低、最高离地多少
uniform sampler2D ground_map : filter_linear, repeat_enable, hint_default_black;     // 附近地面（连同树冠）的高度
uniform float ground_tile = 144.0;

varying flat int v_species;
varying flat float v_part;
varying vec2 v_feather;                    // 沿翼展、离前缘。身体上是：胸前占多少
varying flat float v_shade;                // 停在枝头时周围的叶子挡掉一些天光

float ground_at(vec2 at) {
	return textureLod(ground_map, at / ground_tile, 0.0).r;
}

// ---- 0 停落 ----------------------------------------------------------------

// 落在地上时每隔一两秒蹦一下。返回 (xz 偏移, 离地, 朝向)
vec4 hop(float t, float seed) {
	float period = mix(1.3, 2.4, seed);
	float turn = t / period + seed * 61.0;
	float k = floor(turn);
	vec3 a = luck3(k, seed, 1.0);
	vec3 b = luck3(k + 1.0, seed, 1.0);
	float s = sat((turn - k) * period / 0.22);
	return vec4(mix(on_disk(a.xy), on_disk(b.xy), s) * 0.16, 0.05 * sin(PI * s), a.z * TAU);
}

vec3 between(float t, vec3 a, vec3 b, float last, float arc, vec3 aside, float seed) {
	const float A = 0.16;                  // 加速、匀速、减速
	float u = sat(t / last);
	float s = u < A ? u * u / (2.0 * A) : (u > 1.0 - A ? 1.0 - A - (1.0 - u) * (1.0 - u) / (2.0 * A) : u - A * 0.5);
	s /= 1.0 - A;
	vec3 p = mix(a, b, s) + aside * (4.0 * s * (1.0 - s));
	p.y += arc * sin(PI * pow(s, 0.72));
	p.y += 0.16 * sin(t * 6.2 + seed * 9.0) * sin(PI * u);        // 小鸟飞起来一浪一浪的
	return p;
}

// ---- 1 掠飞 ----------------------------------------------------------------

vec3 swoop(float t, vec3 seed) {
	float r = center.w * mix(0.6, 1.0, seed.x);
	float w = t * mix(0.85, 1.15, seed.y) * tempo.x + seed.z * 90.0;
	vec2 at = vec2(sin(w + seed.x * TAU) + 0.42 * sin(w * 2.17 + seed.y * 20.0), 0.85 * cos(w * 0.91 + seed.z * 7.0) + 0.38 * sin(w * 1.83 + seed.x * 11.0)) * r;
	at += vec2(sin(t * 5.3 + seed.x * 30.0), cos(t * 4.7 + seed.y * 30.0)) * tempo.y;      // 蝙蝠：忽左忽右
	vec2 spot = center.xz + at;
	vec2 along = vec2(cos(w + seed.x * TAU), -sin(w * 0.91 + seed.z * 7.0)) * 5.0;
	// 提前看前后的地面，遇到坡和树早早拉起来
	float g = max(ground_at(spot), max(ground_at(spot + along), ground_at(spot - along)) - 0.5);
	float wave = 0.5 + 0.5 * sin(w * 1.37 + seed.y * 40.0);
	return vec3(spot.x, g + mix(height_range.x, height_range.y, wave * wave) + 0.25 * sin(t * 2.1 + seed.z * 9.0), spot.y);
}

// ---- 2 盘旋 ----------------------------------------------------------------

vec3 circle(float t, vec3 seed) {
	float r = center.w * mix(0.55, 1.0, seed.x);
	float w = t * tempo.x + seed.z * tempo.y + 0.45 * sin(t * 0.13 + seed.y * 50.0);      // 时快时慢，但整群不会越转越散
	vec2 at = vec2(cos(w), sin(w)) * r;
	at += vec2(sin(t * 0.31 + seed.y * 60.0), cos(t * 0.27 + seed.x * 60.0)) * (r * 0.35 * min(tempo.y, 1.0));
	at += vec2(sin(t * 0.05), cos(t * 0.043)) * (center.w * 0.4);          // 整圈慢慢挪
	return vec3(center.x + at.x, center.y + mix(height_range.x, height_range.y, seed.y) + 2.0 * sin(t * 0.23 + seed.x * 30.0), center.z + at.y);
}

// ---- 3 列队 ----------------------------------------------------------------

vec3 vee(float t, vec3 seed, float place) {
	vec3 right = vec3(-heading.z, 0.0, heading.x);
	float back = ceil(place * 0.5);
	float side = mod(place, 2.0) < 0.5 ? 1.0 : -1.0;
	vec3 p = center.xyz + heading * ((t - tempo.y) * tempo.x);
	// 人字的两臂慢慢地张开、收拢
	p -= heading * (back * (2.3 + 0.3 * sin(t * 0.21 + back * 0.5)));
	p += right * (side * back * (1.9 + 0.3 * sin(t * 0.13 + side)));
	return p + vec3(sin(t * 0.7 + seed.x * 40.0), 0.6 * sin(t * 0.9 + seed.y * 40.0), cos(t * 0.6 + seed.z * 40.0)) * 0.28;
}

vec3 path(float t, vec3 seed, float place) {
	if (flight == 3) {
		return vee(t, seed, place);
	}
	vec3 p = flight == 1 ? swoop(t, seed) : circle(t, seed);
	// 来和去：从远处飞过来，走的时候散开飞远
	float gone = 1.0 - sat(presence + arriving * (t - clock));
	float a = tempo.z + (seed.y - 0.5) * 0.9;
	return p + vec3(cos(a), 0.10, sin(a)) * (gone * gone * tempo.w);
}

void vertex() {
	const float STEP = 0.05;
	vec3 seed;
	vec3 at;
	vec3 fore;                // 头朝哪
	float flap = 1.0;         // 扇得多用力
	float fold = 0.0;         // 1 = 翅膀收拢
	float roll = 0.0;
	float pitch = 0.0;
	float legs = 0.0;
	float fan = 0.0;          // 尾羽张开多少
	float s = size;
	bool shown;
	v_species = 0;
	v_shade = 1.0;

	if (flight == 0) {
		// 变换里存的是：X 起点，Y 终点，Z (起飞时刻, 飞多久, 弧高)，原点是弧线往旁边弯多少
		// INSTANCE_CUSTOM (随机数, 起点朝向, 终点朝向, 种类 × 100 + 起点 × 10 + 终点)，起点和终点：0 看不见 1 地上 2 枝头
		vec3 a = MODEL_MATRIX[0].xyz;
		vec3 b = MODEL_MATRIX[1].xyz;
		vec3 aside = MODEL_MATRIX[3].xyz;
		float age = clock - MODEL_MATRIX[2].x;
		float last = MODEL_MATRIX[2].y;
		float arc = MODEL_MATRIX[2].z;
		float rnd = INSTANCE_CUSTOM.x;
		seed = vec3(rnd, fract(rnd * 7.31), fract(rnd * 13.7));
		int code = int(INSTANCE_CUSTOM.w + 0.5);
		int to = code % 10;
		int from = (code / 10) % 10;
		v_species = code / 100;
		bool waiting = age < 0.0;
		shown = last > 0.0 && (to > 0 || age < last) && (from > 0 || !waiting);

		vec4 ha = from == 1 ? hop(min(clock, MODEL_MATRIX[2].x), rnd) : vec4(0.0);
		vec4 hb = to == 1 ? hop(clock, rnd) : vec4(0.0);
		vec3 step_off = vec3(ha.x, ha.z, ha.y) * (1.0 - smoothstep(0.0, 0.35, age)) + vec3(hb.x, hb.z, hb.y) * smoothstep(last, last + 0.3, age);
		vec3 here = between(age, a, b, last, arc, aside, rnd);
		vec3 next = between(age + STEP, a, b, last, arc, aside, rnd);
		vec3 prev = between(age - STEP, a, b, last, arc, aside, rnd);
		at = here + step_off;
		vec3 way = (next - prev) / (2.0 * STEP);
		float down = smoothstep(last - 0.10, last + 0.05, age);
		float flying = smoothstep(0.0, 0.10, age) * (1.0 - down);

		// 停着的时候：张望，在地上还会啄食
		bool on_ground = (waiting ? from : to) == 1;
		float tick = clock / mix(0.9, 1.7, seed.y) + seed.z * 31.0;
		float k = floor(tick);
		float glance = mix(luck3(k - 1.0, rnd, 5.0).x, luck3(k, rnd, 5.0).x, smoothstep(0.0, 0.08, tick - k)) - 0.5;
		float yaw = (age < last * 0.5 ? INSTANCE_CUSTOM.y : INSTANCE_CUSTOM.z) + (on_ground ? (waiting ? ha.w : hb.w) + glance * 0.7 : glance * 1.6);
		vec3 rest = vec3(cos(yaw), 0.0, sin(yaw));
		float peck = on_ground && luck3(k, rnd, 9.0).y > 0.45 ? pow(sat(sin((tick - k) * TAU * 2.0)), 0.6) : 0.0;
		fore = normalize(mix(rest, normalize(vec3(way.x, way.y * 0.7, way.z) + rest * 0.02), flying));

		// 起飞猛扇，路上扇几下、收一下翅膀，落地前仰起身子刹住
		float burst = 1.0 - smoothstep(0.5, 0.9, age);
		float brake = smoothstep(last - 0.55, last - 0.15, age) * (1.0 - down);
		float bound = fract(age * 1.35 + rnd * 5.0);
		bound = smoothstep(0.55, 0.70, bound) * (1.0 - smoothstep(0.92, 1.0, bound));
		flap = mix(1.0, 1.45, max(burst, brake));
		fold = max(1.0 - flying, bound * (1.0 - max(burst, brake)) * 0.92);
		pitch = (brake * 0.75 + burst * 0.25) * flying + (0.10 - 0.80 * peck) * (1.0 - flying);
		legs = max(1.0 - flying, brake);
		fan = max(brake, burst * 0.6) * flying;
		vec3 r = normalize(cross(fore, vec3(0.0, 1.0, 0.0)) + vec3(1e-5, 0.0, 0.0));
		roll = clamp(dot(next + prev - 2.0 * here, r) / (STEP * STEP * 12.0), -0.9, 0.9) * flying;
		s *= mix(0.92, 1.08, seed.z);
		at.y += stand * s;
		v_shade = (waiting ? from : to) == 2 ? mix(0.65, 1.0, flying) : 1.0;
	} else {
		// 变换里存的是：X 三个随机数，Y (队里第几个, 出场次序, 种类)
		seed = MODEL_MATRIX[0].xyz;
		float place = MODEL_MATRIX[1].x;
		v_species = int(MODEL_MATRIX[1].z + 0.5);
		shown = activity > MODEL_MATRIX[1].y && presence > 0.002;
		at = path(clock, seed, place);
		vec3 next = path(clock + STEP * 2.0, seed, place);
		vec3 prev = path(clock - STEP * 2.0, seed, place);
		vec3 way = (next - prev) / (4.0 * STEP);
		fore = normalize(vec3(way.x, way.y * 0.8, way.z) + vec3(1e-4, 0.0, 0.0));
		vec3 r = normalize(cross(fore, vec3(0.0, 1.0, 0.0)) + vec3(1e-5, 0.0, 0.0));
		roll = clamp(atan(dot(next + prev - 2.0 * at, r) / (4.0 * STEP * STEP * 9.8)), -1.1, 1.1);
		// 往上飞要扇，往下和平飞时可以滑翔
		float lazy = glide > 0.0 ? smoothstep(1.0 - glide, 1.15 - glide, 0.5 + 0.5 * sin(clock * mix(0.7, 1.1, seed.x) + seed.y * 50.0)) : 0.0;
		flap = 1.0 - lazy * (1.0 - smoothstep(0.8, 2.5, way.y));
		s *= mix(0.92, 1.08, seed.y);
		if (flight == 3) {
			float gone = clock - tempo.y;
			s *= smoothstep(0.0, 5.0, gone) * (1.0 - smoothstep(tempo.z - 5.0, tempo.z, gone));
		}
	}

	if (!shown) {
		VERTEX = vec3(0.0, 0.0, 8.0);
	} else {
		// 远处画大一点点，翅膀不至于细得断开
		float px = pixel_at(distance(at, MAIN_CAM_INV_VIEW_MATRIX[3].xyz), PROJECTION_MATRIX, VIEWPORT_SIZE);
		s *= clamp(px * 1.3 / (chord * max(s, 0.05)), 1.0, 1.7);
		float phase = clock * beat.x * mix(0.92, 1.08, seed.x) * TAU + seed.z * 70.0;
		float part = CUSTOM0.w;
		vec3 v = VERTEX;
		vec3 n = NORMAL;
		if (part > 0.5 && part < 1.5) {
			// 翅膀分两节：内侧跟着肩转，外侧再多转一点，慢半拍
			float side = UV2.x;
			float out_ = abs(v.x) - UV2.y;
			float inner = UV.x > 0.45 ? out_ * 0.45 / UV.x : out_;
			float a1 = beat.y * flap * sin(phase) + dihedral;
			float a2 = beat.y * flap * (0.9 * sin(phase - 1.0) - 0.12) - 0.3 * dihedral;
			vec2 along = vec2(cos(a1), sin(a1)) * inner + vec2(cos(a1 + a2), sin(a1 + a2)) * (out_ - inner);
			float tilt = a1 + (UV.x > 0.45 ? a2 : 0.0);
			vec3 spread = vec3((UV2.y + along.x) * side, v.y + along.y, v.z);
			// 上抬时半收着翅膀
			float tucked = max(fold, flight == 2 ? 0.0 : 0.34 * min(flap, 1.0) * smoothstep(0.2, 1.0, cos(phase)));
			v = mix(spread, CUSTOM0.xyz, tucked);
			n = normalize(mix(vec3(-side * sin(tilt), cos(tilt), 0.0), normalize(vec3(CUSTOM0.x, 0.004, 0.0)), fold * 0.8));
		} else if (part > 1.5 && part < 2.5) {
			v.x *= 1.0 + 1.6 * fan + (flight == 2 ? 0.5 : 0.0);
			v.y -= UV.y * 0.018 * fan;
		} else if (part > 2.5) {
			v = mix(vec3(v.x, 0.0, 0.03), v, legs);
		}
		if (part < 2.5) {
			float c = cos(pitch);
			float d = sin(pitch);
			v.yz = vec2(v.y * c - v.z * d, v.y * d + v.z * c);
			n.yz = vec2(n.y * c - n.z * d, n.y * d + n.z * c);
		}
		vec3 right = normalize(cross(fore, vec3(0.0, 1.0, 0.0)) + vec3(1e-5, 0.0, 0.0));
		vec3 above = cross(right, fore);
		right = turn_about(right, fore, roll);
		above = turn_about(above, fore, roll);
		VERTEX = (VIEW_MATRIX * vec4(at + (right * v.x + above * v.y - fore * v.z) * s, 1.0)).xyz;
		NORMAL = mat3(VIEW_MATRIX) * (right * n.x + above * n.y - fore * n.z);
		v_part = part;
		v_feather = UV;
	}
}

void fragment() {
	// 顶点色是四种羽色各占多少，剩下的是喙和腿
	int row = v_species * 6;
	vec4 t = COLOR;
	vec3 belly = to_linear(plumage[row + 1], true);
	if (v_part < 0.5) {
		belly = mix(belly, to_linear(plumage[row + 5], true), v_feather.x);
	}
	vec3 c = to_linear(plumage[row], true) * t.r + belly * t.g + to_linear(plumage[row + 2], true) * t.b + to_linear(plumage[row + 3], true) * t.a;
	c += to_linear(plumage[row + 4], true) * max(1.0 - t.r - t.g - t.b - t.a, 0.0);
	if (v_part > 0.5 && v_part < 2.5) {
		if (look == 0) {
			float quill = abs(fract(v_feather.x * (v_part < 1.5 ? 9.0 : 4.0)) - 0.5) * 2.0;       // 一根根飞羽
			c *= mix(1.0, 0.72, smoothstep(0.7, 1.0, quill) * smoothstep(0.35, 0.7, v_feather.y));
		}
		if (!FRONT_FACING) {
			c = mix(c, belly, 0.35) * 0.9;
		}
		BACKLIGHT = from_linear(c * 0.35, OUTPUT_IS_SRGB);
	}
	if (look == 2) {
		vec3 face = normalize(cross(dFdx(VERTEX), dFdy(VERTEX)));      // 低多边形：一面一面的
		NORMAL = face * (dot(face, VIEW) < 0.0 ? -1.0 : 1.0);
	}
	ALBEDO = from_linear(c, OUTPUT_IS_SRGB);
	AO = v_shade;
	ROUGHNESS = 0.8;
	SPECULAR = 0.2;
}
