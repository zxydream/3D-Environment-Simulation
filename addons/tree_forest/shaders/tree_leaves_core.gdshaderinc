// 树叶：带镂空的八边形叶簇，走不透明管线（没有半透明排序和过度混合）
#include "tree_common.gdshaderinc"

uniform sampler2D leaf_map : filter_linear_mipmap_anisotropic, repeat_disable, hint_default_white;   // R 深浅 G 叶面朝向 B 互相遮挡 A 轮廓（距离场）
uniform sampler2D twig_map : filter_linear_mipmap, repeat_disable, hint_default_black;  // 叶子落光后露出来的细枝（距离场）
uniform vec3 shadow_tint : source_color = vec3(0.42, 0.50, 0.66);

varying vec4 v_light;     // 只在 fragment 里写，见 tree_leaf_light
varying vec2 v_base;      // 树冠遮蔽，真实阴影的比重
varying flat vec4 v_rnd;
varying vec4 v_misc;      // 叶簇随机色调，阵风亮度，细节强度，这一簇还剩多少叶子（画阴影时加 2）
varying float v_burn;     // 这簇叶子烧了几秒
varying vec3 v_side;      // 叶簇横向（视图空间），给每片叶子单独的朝向

void vertex() {
	vec3 origin = MODEL_MATRIX[3].xyz;
	vec3 cam = MAIN_CAM_INV_VIEW_MATRIX[3].xyz;
	vec3 middle = origin + MODEL_MATRIX[1].xyz * tree_height * 0.5;
	float dist = distance(cam, middle);
	v_rnd = tree_random(origin);
	float left = tree_foliage(v_rnd, tree_bloom(v_rnd));
	// 叶子一簇一簇地长出来、落下去
	float own = left < 1.0 ? smoothstep(0.0, 0.3, left * 1.3 - fract(COLOR.a * 7.3 + COLOR.r * 3.1)) : 1.0;

	// ---- 连续 LOD：不重要的叶簇缩小，剩下的长大补足覆盖 ----
	float order = CUSTOM0.w;
	float k = mix(1.0, lod_keep.x, smoothstep(lod_distance.x * 0.5, lod_distance.x * 0.97, dist));
	k = mix(k, lod_keep.y, smoothstep(mix(lod_distance.x, lod_distance.y, 0.25), lod_distance.y * 0.97, dist));
	if (IN_SHADOW_PASS) {
		k = lod_keep.y;       // 投影固定用最省的一级
	}
	float grow = order > 0.0 ? sat((k * 1.12 - order) / (0.12 * k + 1e-4)) : 1.0;
	grow *= inversesqrt(clamp(k, 0.05, 1.0));
	if (own < 0.3) {
		// 细枝用不着那么多簇，冬天只画四成。远一些时减得比叶子慢，否则一棵树只剩十来簇，东一块西一块
		float keep = 0.40 * sqrt(k);
		grow = mix(sat((keep * 1.12 - order) / (0.12 * keep)) * pow(k, -0.25), grow, smoothstep(0.0, 0.3, own));
	}
#ifdef LOOK_LOW_POLY
	grow = own;
#endif
	if (IN_SHADOW_PASS) {
		grow *= step(0.001, own);      // 细枝的影子细到可以不画
	} else {
		// 交给远景面片：叶簇一簇一簇地收起，看不到规则的网点
		float gone = smoothstep(mix(lod_distance.z, lod_distance.w, 0.45), lod_distance.w, dist);
		grow *= sat(((1.0 - gone) * 1.3 - COLOR.a) / 0.3);
	}
	// 火从树根往上烧，每簇叶子早晚不同：先焦黑，再缩没
	float burn = burn_age(origin) - max(CUSTOM0.y, 0.0) / tree_height * 5.0 - COLOR.a * 3.0;
	v_burn = burn;
	grow *= 1.0 - smoothstep(2.0, 5.5, burn);
	if (grow < 0.01) {
		VERTEX = vec3(0.0, 0.0, 8.0);      // 收起的叶簇退化成一个点
	} else {
		vec3 offset = (VERTEX - CUSTOM0.xyz) * grow;
		vec3 world = (MODEL_MATRIX * vec4(CUSTOM0.xyz, 1.0)).xyz;
		vec3 arm = mat3(MODEL_MATRIX) * offset;
		vec2 bend = trunk_bend(origin, v_rnd, TIME);
		float h = CUSTOM0.y / tree_height;
		world += vec3(bend.x, -dot(bend, bend) * 0.5 / tree_height, bend.y) * h * h;
		world += limb_sway(COLOR.r, COLOR.g / 0.6, bend, TIME);
		float force = length(bend) / (tree_height * 0.055);
#ifndef LOOK_LOW_POLY
		if (!IN_SHADOW_PASS && dist < lod_distance.y) {
			// 叶簇自己的抖动；雨点打上去猛地一沉
			float p = COLOR.a * 47.0 + COLOR.r * 13.0;
			float t = TIME * (4.2 + 2.6 * COLOR.a);
			vec3 axis = normalize(vec3(sin(p), 0.35, cos(p)));
			float a = (sin(t + p) * 0.6 + sin(t * 1.73 + p * 2.0) * 0.4) * (0.03 + force * 0.20);
			if (rain > 0.0) {
				float beat = TIME * (1.1 + COLOR.a) + p;
				float hit = step(fract(sin(floor(beat) * 12.9898 + p) * 43758.5453), rain * 0.7);
				a += hit * exp(-fract(beat) * 6.0) * sin(fract(beat) * 22.0) * 0.16;
			}
			a *= 1.0 - smoothstep(lod_distance.x, lod_distance.y, dist);
			arm += cross(axis, arm) * a;
		}
		// 叶子被雨雪压低一点。光枝不会，否则就和连着它的小枝错开了
		world.y -= COLOR.g * (0.10 * wetness + 0.28 * snow_cover) * own;
#endif
		world += arm;
		vec3 n = normalize(mat3(MODEL_MATRIX) * NORMAL);
		v_side = normalize(mat3(VIEW_MATRIX) * cross(n, arm + vec3(1e-4, 0.0, 0.0)));
		VERTEX = (VIEW_MATRIX * vec4(world, 1.0)).xyz;
		NORMAL = mat3(VIEW_MATRIX) * n;
		v_misc.y = force;
	}
	float real = 1.0 - smoothstep(shadow_fade.x, shadow_fade.y, dist);
	v_base = vec2(COLOR.b, real);
	v_misc.x = COLOR.a;
	v_misc.z = 1.0 - smoothstep(lod_distance.x * 0.6, lod_distance.y, dist);
	v_misc.w = IN_SHADOW_PASS ? own + 2.0 : own;
}

void fragment() {
	float ao = sat(v_base.x);
	float leafy = 1.0;        // 这个像素是叶子还是细枝
	bool in_shadow = v_misc.w > 1.5;
	float bloomed = tree_bloom(v_rnd);
#ifdef LOOK_LOW_POLY
	vec4 tex = vec4(0.5, 0.5, 1.0, 1.0);
#else
	// 投影取模糊的一级，叶簇连成一团：单片叶子的影子比阴影贴图的像素还小，只会变成碎条
	vec4 tex = vec4(0.5, 0.5, 0.8, 0.0);
	if (in_shadow) {
		tex = textureLod(leaf_map, UV, 4.5);
	} else if (v_misc.w > 0.0) {      // 叶子落光的簇只剩细枝
		tex = texture(leaf_map, UV);
	}
	if (leaf_amount < 1.0) {
		// 叶子从边缘往里缩，露出底下的细枝
		float leaf = in_shadow ? tex.a - (3.0 - v_misc.w) * 0.75 : tex.a - (1.0 - v_misc.w) * 0.75;
		float texel = max(length(fwidth(UV)) * 180.0, 0.5);      // 一个屏幕像素盖住几个贴图像素
		float twig = 0.0;
		if (!in_shadow && leaf < 0.40) {
			// 贴图里存的是到枝条边缘的距离。比像素还细时加粗一点，远看才不会断成一截截。
			// Compatibility 渲染器不做下面的边缘平滑，剔除的界线低 0.14，这里扣掉，粗细才一致
			twig = sat((OUTPUT_IS_SRGB ? 0.29 : 0.43) + ((textureLod(twig_map, UV, log2(max(texel, 1.0))).r - 0.36) * 20.0 + min(texel * 0.32, 2.0)) / texel);
		}
		leafy = smoothstep(0.28, 0.36, leaf);
		tex.a = max(leaf, twig);
		ao = mix(1.0, ao, max(leafy, 0.3));       // 叶子落了，枝条就不再被树冠遮着
	}
	// 几乎侧对镜头的叶簇会被拉成一条条，让它淡出
	vec3 flat_n = cross(dFdx(VERTEX), dFdy(VERTEX));
	float facing = abs(dot(flat_n, in_shadow ? vec3(0.0, 0.0, 1.0) : VIEW)) * inversesqrt(max(dot(flat_n, flat_n), 1e-20));
	// 只有一次剔除测试，边缘交给 MSAA 平滑
	ALPHA = tex.a * smoothstep(0.04, 0.26, facing);
	ALPHA_SCISSOR_THRESHOLD = 0.36;
	ALPHA_ANTIALIASING_EDGE = 0.14;
	ALPHA_TEXTURE_COORDINATE = vec2(0.0);
#endif
	// 引擎会把背面的法线翻过来；叶簇的法线代表整团树冠的朝向，不分正反面
	vec3 n = normalize(FRONT_FACING ? NORMAL : -NORMAL);
#if !defined(LOOK_TOON) && !defined(LOOK_LOW_POLY)
	n = normalize(n + v_side * ((tex.g - 0.5) * 1.1 * mix(0.35, 1.0, v_misc.z)));
#endif
	if (leaf_amount < 1.0) {
		// 一根根圆枝条受光很平均，不能像树冠那样一侧亮一侧黑。和远景面片用同样的法线
		n = normalize(mix(normalize(vec3(0.0, 0.0, 0.6) + VIEW_MATRIX[1].xyz * 0.7), n, leafy));
	}
	NORMAL = n;
	vec3 n_world = (INV_VIEW_MATRIX * vec4(n, 0.0)).xyz;
	float occ = mix(0.80, tex.b, mix(0.45, 1.0, v_misc.z));
#ifdef LOOK_TOON
	float tone = floor(sat(tex.r * 0.35 + 0.25 + sat(n_world.y * 0.5 + 0.5) * 0.5) * 4.0 + 0.5) / 4.0;
	vec3 c = leaf_color(tone, v_rnd, mix(ao, 0.8, 0.6), 0.5, bloomed, OUTPUT_IS_SRGB) * 1.25;
#elif defined(LOOK_LOW_POLY)
	vec3 c = leaf_color(0.35 + 0.3 * sat(n_world.y), v_rnd, ao, v_misc.x, bloomed, OUTPUT_IS_SRGB) * 1.15;
#else
	vec3 c = leaf_color(tex.r, v_rnd, ao, v_misc.x, bloomed, OUTPUT_IS_SRGB) * mix(0.55, 1.0, occ);
	c *= 1.0 + 0.10 * v_misc.y;
#endif
	if (leaf_amount < 1.0) {
		c = mix(mix(to_linear(bark_dark, OUTPUT_IS_SRGB), to_linear(bark_light, OUTPUT_IS_SRGB), TWIG_TONE) * TWIG_TINT * brightness, c, leafy);
	}
	c *= mix(vec3(1.0), vec3(0.66, 0.72, 0.62), wetness);
	float char = smoothstep(0.0, 2.2, v_burn);
	c = mix(c, vec3(0.020, 0.015, 0.011), char);
	if (char > 0.0 && v_burn < 7.0) {
		EMISSION = from_linear(vec3(0.95, 0.20, 0.018) * (smoothstep(0.3, 1.3, v_burn) * (1.0 - smoothstep(2.5, 5.5, v_burn)) * smoothstep(0.45, 0.85, v_misc.x * 0.6 + tex.r * 0.4)), OUTPUT_IS_SRGB);
	}
	float snow = (1.0 - char) * mix(0.55, 1.0, leafy) * snow_on(n_world, ao, sat(v_misc.x * 0.20 + tex.r * 0.75 + tex.b * 0.25 - 0.10));
	ALBEDO = from_linear(mix(c, snow_color(OUTPUT_IS_SRGB), snow), OUTPUT_IS_SRGB);
	v_light = vec4(ao, v_base.y, leafy, snow);
	BACKLIGHT = leaf_through(c, bloomed, OUTPUT_IS_SRGB) * (translucency * mix(0.25, 1.0, ao) * occ * leafy * (1.0 - snow) * (1.0 - char));
	ROUGHNESS = mix(mix(0.62, 0.30, wetness), 0.9, snow);
	SPECULAR = mix(0.14, 0.5, wetness) * ao;
	AO = mix(0.30, 1.0, ao) * mix(1.0, occ, 0.5);
	AO_LIGHT_AFFECT = 0.0;
}

#include "tree_leaf_light.gdshaderinc"
