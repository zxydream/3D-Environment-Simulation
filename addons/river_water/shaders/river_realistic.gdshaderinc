// ---- 写实水面 ---------------------------------------------------------------

const float SLOPE = 0.42;        // 贴图坡度 1.0 对应的真实坡度

// 河底的光斑：一张网随波纹扭动，中高档再叠一层缓慢移动的明暗，亮线会闪烁。平均值为 0，不改变整体亮度
float caustic_light(vec2 bed_pos, vec2 slope, float far) {
	vec2 q = bed_pos * (2.0 / ripple_size);
	float c = texture(caustic_tex, q + slope * 0.10 - vec2(0.0, drift.y)).r;
	c *= c;
#if RIVER_LEVEL > 0
	c *= mix(0.45 + 3.3 * texture(caustic_tex, (q * 0.63).yx + slope * 0.05 + vec2(-drift.y, drift.y), 2.5).r, 1.0, far);
#endif
	return c * 3.2 - 0.28;
}

void fragment() {
	vec4 map = texture(river_map, map_uv(v_river));
	float pixel = max(length(dFdx(v_river)), length(dFdy(v_river)));     // 一个像素覆盖多少米
	float far = far_at(VERTEX);
	vec3 wave = wave_here(v_wave, v_river, map, pixel, far);
	vec3 frozen = ice > 0.0 ? ice_here(v_river, map, VERTEX, INV_VIEW_MATRIX) : vec3(0.0);
	wave *= 1.0 - frozen.x;
	float depth = map.b + wave.x + rise;
	if (depth <= 0.0 || other_layer(map.b)) {
		discard;
	}
	vec3 T = normalize(TANGENT);
	vec3 B = normalize(BINORMAL);
	vec3 N = normalize(NORMAL);
	vec3 V = vec3(dot(VIEW, T), dot(VIEW, B), dot(VIEW, N));     // 河道空间的视线：x 横向，y 顺流，z 向上
	V.z = max(V.z, 0.02);

	if (frozen.x < 0.995) {      // 完全结冰的地方不用算水，比平时还省
		// ---- 波纹：急流和浅滩更碎，缓流更平
		Ripple r = flow_ripple(v_river, map.rg, v_vary.x, far);
		vec4 touch = touch_at(v_river);
		float choppy = mix(0.45, 1.2, v_vary.y) * mix(0.5, 1.15, sat(length(map.rg))) + map.a * 0.5;
		float height = ripple_strength * SLOPE * choppy;
		vec2 slope = r.slope * height + wave.yz + touch.xy;
		vec2 lens = r.broad * height + wave.yz + touch.xy;
		float rings = 0.0;
		if (rain > 0.0) {
			vec3 drops = rain_rings(v_river, pixel) * (1.0 - far);
			slope += drops.xy * 0.95;
			lens += drops.xy * 0.22;
			rings = drops.z;
		}
		vec3 n = normalize(vec3(-slope, 1.0));
		n = normalize(n + V * max(0.03 - dot(n, V), 0.0));           // 掠射角下背向镜头的波面翻回来
		float fresnel = 0.02 + 0.98 * pow(sat(1.0 - dot(n, V)), 5.0);

		// 远处的波纹小于一个像素，坡度被平均掉了，用更大的粗糙度补回来，不闪烁也不会变成镜面
		float texel = pixel * 512.0 / ripple_size;
		float rough = mix(0.09, 0.32, sat(log2(max(texel, 1.0)) / 6.0) * min(ripple_strength * 1.4, 1.0));
		rough = mix(rough, 0.40, rain * smoothstep(0.004, 0.03, pixel) * 0.8);

		// ---- 折射光线落在河底的位置
		vec3 ray = refract(-V, normalize(vec3(-lens * refraction, 1.0)), 0.752);
		vec2 lean = ray.xy / max(-ray.z, 0.35);
		float path = 1.0 + length(vec3(lean, 1.0));      // 阳光射入加上反射回来，在水里走过的路程与水深之比
		float bottom = depth;
#if RIVER_LEVEL == 1
		bottom = mix(depth, max(texture(river_map, map_uv(v_river + lean * depth)).b, 0.0), 0.7 * (1.0 - far));
#endif
		vec3 absorb;
		vec3 water = to_linear(water_color, OUTPUT_IS_SRGB);
		water = mix(water, vec3(0.105, 0.088, 0.052), murk);         // 雨水带进来的泥沙
		absorb = (1.6 - 1.1 * water / max(max(water.r, water.g), max(water.b, 1e-4))) * ((1.15 + 2.6 * murk) / clarity);
		vec3 seen = vec3(0.0);       // 已经带光照的颜色（仅高档）
		vec3 bed = vec3(0.0);
#if RIVER_LEVEL == 2
		float here = -VERTEX.z;
		if (far < 1.0) {             // 远处与低档相同，屏幕空间的步骤全部跳过
			float along = length(VERTEX) / here;
			float straight = scene_distance(SCREEN_UV, INV_PROJECTION_MATRIX);
			float under = min(max(straight - here, 0.0) * along * V.z, depth * 1.5 + 0.2);
			// 屏幕折射以波纹造成的扭动为主，整体偏折只保留一小部分：完整的偏折在近处会让采样点落到岸上或画面外，处处是接缝
			vec3 calm = refract(-V, vec3(0.0, 0.0, 1.0), 0.752);
			vec2 twist = lean + (-V.xy / V.z - calm.xy / max(-calm.z, 0.35)) * 0.8;
			vec2 at = stay_on_screen(SCREEN_UV, to_screen(VERTEX + (T * twist.x + B * twist.y - N) * under, PROJECTION_MATRIX));
			float bent = scene_distance(at, INV_PROJECTION_MATRIX);
			// 物体边缘的像素混有前景的颜色，连同四周一起检查，否则旁边会留下一圈虚线轮廓
			vec2 px = 1.0 / VIEWPORT_SIZE;
			float front = min(
					min(scene_distance(at + px, INV_PROJECTION_MATRIX), scene_distance(at - px, INV_PROJECTION_MATRIX)),
					min(scene_distance(at + vec2(px.x, -px.y), INV_PROJECTION_MATRIX), scene_distance(at - vec2(px.x, -px.y), INV_PROJECTION_MATRIX)));
			if (min(bent, front) < here) {
				at = SCREEN_UV;      // 偏移后碰到了水面前方的物体，退回原位置
				bent = straight;
			}
			under = clamp((bent - here) * along * V.z, 0.0, 40.0);   // 多重采样的边缘上，深度可能属于前面的物体
			seen = to_linear(textureLod(screen_tex, at, 0.0).rgb, OUTPUT_IS_SRGB) * (1.0 - far);
			bottom = mix(under, depth, far);
			lean = mix(twist, lean, far);
		}
#endif
		vec2 hit = v_river + lean * bottom;
		vec3 through = exp(-absorb * bottom * path);
		float light_net = (caustic_light(hit, lens, far) * caustics + touch.z) * smoothstep(0.0, 0.22, bottom) * exp(-bottom * 0.45);
		vec2 bed_uv = hit / bed_size;
#if RIVER_LEVEL == 1 && CURRENT_RENDERER == RENDERER_COMPATIBILITY
		// 兼容渲染器里，同一张贴图不能同时用两种过滤方式。横竖梯度给成一样大，各向异性就不起作用，与低档一致
		float grain = max(length(dFdx(bed_uv)), length(dFdy(bed_uv)));
		bed = textureGrad(bed_sharp, bed_uv, vec2(grain, 0.0), vec2(0.0, grain)).rgb;
#else
		bed = texture(bed_tex, bed_uv).rgb;
#endif
#if RIVER_LEVEL == 1
		bed = mix(texture(bed_sharp, bed_uv).rgb, bed, far);
#endif
		bed = to_linear(bed, OUTPUT_IS_SRGB) * to_linear(bed_tint, OUTPUT_IS_SRGB) * 0.86;    // 湿的石头颜色更深
#if RIVER_LEVEL == 2
		bed *= far;                  // 高档的河底来自屏幕，只有远处才用自己画的
#endif

		// ---- 岸边倒影：反射光线从岸上植物的顶端之下穿过时，映出的是岸而不是天空
		vec3 mirror = reflect(-V, n);
		float side = mirror.x > 0.0 ? v_half - v_river.x : v_half + v_river.x;
		float run = max(side, 0.02) / max(abs(mirror.x), 1e-3);
		float where = v_river.y + mirror.y * run;
		float tips = bank_height * (0.72 + 0.16 * sin(where * 5.3) + 0.12 * sin(where * 17.0 + mirror.x * 3.0));
		float bank = 1.0 - smoothstep(tips * 0.55, tips * 1.1 + 0.02, max(mirror.z, 0.0) * run);
		vec3 mirrored = mix(to_linear(bank_color, OUTPUT_IS_SRGB) * 0.8, vec3(0.62, 0.66, 0.72), snow_cover * 0.85);
		vec3 found = vec3(0.0);      // 屏幕空间倒影（仅高档）
		float hits = 0.0;
#if RIVER_LEVEL == 2
		vec3 mirror_view = T * mirror.x + B * mirror.y + N * max(mirror.z, 0.01);
		float pace = 0.10 + here * 0.012;
		vec3 pos = VERTEX + mirror_view * pace * (0.4 + 0.6 * fract(52.9829189 * fract(dot(FRAGCOORD.xy, vec2(0.06711056, 0.00583715)))));
		for (int i = 0; i < 14 && far < 1.0; i++) {
			vec2 s = to_screen(pos, PROJECTION_MATRIX);
			if (pos.z > -0.05 || s.x < 0.0 || s.x > 1.0 || s.y < 0.0 || s.y > 1.0) {
				break;
			}
			if (-pos.z > scene_distance(s, INV_PROJECTION_MATRIX)) {
				// 越过了某个表面：折半逼近交点，再判断是真的碰到，还是只从它背后经过
				vec3 near = pos - mirror_view * pace;
				vec3 past = pos;
				for (int k = 0; k < 4; k++) {
					vec3 mid = (near + past) * 0.5;
					if (-mid.z > scene_distance(to_screen(mid, PROJECTION_MATRIX), INV_PROJECTION_MATRIX)) {
						past = mid;
					} else {
						near = mid;
					}
				}
				s = to_screen(past, PROJECTION_MATRIX);
				if (-past.z - scene_distance(s, INV_PROJECTION_MATRIX) < 0.12 + 0.03 * here) {
					vec2 m = smoothstep(vec2(0.0), vec2(0.14), s) * smoothstep(vec2(1.0), vec2(0.86), s);
					// 漂在水面上的落叶之类几乎没有高度，照不出倒影
					hits = m.x * m.y * smoothstep(0.02, 0.07, dot(past - VERTEX, N));
					found = min(to_linear(textureLod(screen_tex, s, 0.0).rgb, OUTPUT_IS_SRGB), vec3(4.0));
					break;
				}
			}
			pace *= 1.32;
			pos += mirror_view * pace;
		}
#endif
		hits *= 1.0 - far;
		bank *= 1.0 - hits;

		// ---- 泡沫
		float cover = map.a * foam_amount + touch.w;
		float limit = 1.0 - cover * 1.05;
		float foam = smoothstep(limit, limit + 0.38, r.foam) * smoothstep(0.0, 0.03, depth);
		foam *= 0.55 + 0.45 * foam;  // 薄处半透明
		foam = max(foam, sat(rings * 0.9 - 0.12) * 0.32);            // 雨圈的波峰带一点白
		vec3 white = to_linear(foam_color, OUTPUT_IS_SRGB) * 0.86;
		water = mix(water, white * 0.45, sat(cover * 0.35 + rain * 0.10));         // 气泡让水变浑、变亮

		// ---- 合成
		float t = dot(through, vec3(0.3, 0.5, 0.2));
#if RIVER_LEVEL == 2
		float see = see_through * fade_out(map.b, shoal) * far;
#else
		float see = mix(see_deep * (1.0 - far), see_through, fade_out(map.b, shoal));
#endif
		float show = see * t * (1.0 - fresnel) * (1.0 - foam);
		float solid = 1.0 - show;    // 透出水下真实物体的部分留给混合
		vec3 clear = through * bed * (1.0 - see);
		vec3 deep = water * (1.0 - through);
		vec3 shade = mirrored * (bank * fresnel * reflection);
		vec3 ambient = mix((clear + deep) * (1.0 - fresnel) + shade, white, foam) / solid;
		vec3 sunlit = mix((clear * (1.0 + light_net) + deep) * (1.0 - fresnel) + shade, white, foam) / solid;
		v_sun = sunlit / max(ambient, vec3(1e-3));
		v_up = N;
		v_gloss = vec2(rough * rough * rough * rough, sparkle * (1.0 - foam) / solid);

		vec3 glows = to_linear(glow_color, OUTPUT_IS_SRGB) * glow * (foam * 0.8 + sat(length(touch.xy) * 2.2) + max(light_net, 0.0) * 0.22 * t);
#if RIVER_LEVEL == 2
		v_seen = seen * through * ((1.0 - fresnel) * (1.0 - foam)) * max(light_net, -0.6);
		glows += seen * through * ((1.0 - fresnel) * (1.0 - foam)) + found * (hits * fresnel * reflection * (1.0 - foam));
#endif

		NORMAL = normalize(T * n.x + B * n.y + N * n.z);
		ALBEDO = from_linear(ambient, OUTPUT_IS_SRGB);
		EMISSION = from_linear(glows, OUTPUT_IS_SRGB);
		ROUGHNESS = mix(rough, 0.7, foam);
		// 天空反射由引擎计算；F0 与 SPECULAR 的平方成正比，借此按比例遮掉被岸和泡沫挡住的部分
		SPECULAR = 0.3536 * sqrt(max(reflection * (1.0 - bank) * (1.0 - hits) * (1.0 - foam) / solid, 0.0));
#ifndef RIVER_SOLID
		ALPHA = solid * smoothstep(0.0, edge_fade, depth);
#endif
	}
	if (frozen.x > 0.0) {
		vec3 under = to_linear(water_color, OUTPUT_IS_SRGB);
		Ice cap = ice_look(v_river, frozen, under, texture(ripple_tex, v_river * 0.37).b * 0.6 + texture(ripple_tex, v_river.yx * 0.09).b * 0.4);
		float k = frozen.x;
		vec3 n = normalize(T * -cap.slope.x + B * -cap.slope.y + N);
		if (k >= 0.995) {
			NORMAL = n;
			ALBEDO = from_linear(cap.color, OUTPUT_IS_SRGB);
			EMISSION = vec3(0.0);
			ROUGHNESS = cap.rough;
			SPECULAR = cap.shine;
			v_sun = vec3(1.0);
			v_up = N;
			v_gloss = vec2(cap.rough * cap.rough * cap.rough * cap.rough, cap.shine);
#if RIVER_LEVEL == 2
			v_seen = vec3(0.0);
#endif
#ifndef RIVER_SOLID
			ALPHA = smoothstep(0.0, edge_fade, depth);
#endif
		} else {
			NORMAL = normalize(mix(NORMAL, n, k));
			ALBEDO = mix(ALBEDO, from_linear(cap.color, OUTPUT_IS_SRGB), k);
			EMISSION *= 1.0 - k;
			ROUGHNESS = mix(ROUGHNESS, cap.rough, k);
			SPECULAR = mix(SPECULAR, cap.shine, k);
			v_sun = mix(v_sun, vec3(1.0), k);
			v_gloss = mix(v_gloss, vec2(cap.rough * cap.rough * cap.rough * cap.rough, cap.shine), k);
#if RIVER_LEVEL == 2
			v_seen *= 1.0 - k;
#endif
#ifndef RIVER_SOLID
			ALPHA = mix(ALPHA, smoothstep(0.0, edge_fade, depth), k);
#endif
		}
	}
}

void light() {
	vec3 sun = LIGHT_COLOR * ATTENUATION;
	float up = max(dot(mix(v_up, NORMAL, 1.6), LIGHT), 0.0);      // 迎光的波面更亮，浑水里也看得出波纹
	DIFFUSE_LIGHT += sun * v_sun * (up / PI);
#if RIVER_LEVEL == 2
	if (LIGHT_IS_DIRECTIONAL) {
		SPECULAR_LIGHT += v_seen * (ATTENUATION * up);
	}
#endif
	// 太阳碎光（GGX）
	vec3 h = normalize(LIGHT + VIEW);
	float nh = max(dot(NORMAL, h), 0.0);
	float lh = max(dot(LIGHT, h), 0.0);
	float d = nh * nh * (v_gloss.x - 1.0) + 1.0;
	float f = 0.02 + 0.98 * pow(sat(1.0 - lh), 5.0);
	float glint = v_gloss.x / (PI * d * d) * f * max(dot(NORMAL, LIGHT), 0.0) * 0.25 / max(lh * lh, 0.1);
	SPECULAR_LIGHT += sun * (min(glint, 12.0) * v_gloss.y * SPECULAR_AMOUNT);
}
