// ---- 风格化水面：卡通 / 低多边形 ---------------------------------------------

float bands(float v, float steps, float aa) {
	float s = sat(v) * steps;
	float k = floor(s) + smoothstep(1.0 - clamp(aa * steps, 0.03, 0.5), 1.0, fract(s));
	return sat(k / steps);
}

void fragment() {
	vec4 map = texture(river_map, map_uv(v_river));
	float aa = max(length(dFdx(v_river)), length(dFdy(v_river)));
	float far = far_at(VERTEX);
	vec3 wave = v_wave;
#ifndef RIVER_LOW_POLY
	wave = wave_here(wave, v_river, map, aa, far);
#endif
	vec3 flat_up = normalize(NORMAL);
	vec3 frozen = ice > 0.0 ? ice_here(v_river, map, VERTEX, INV_VIEW_MATRIX) : vec3(0.0);
	wave *= 1.0 - frozen.x;
	float depth = map.b + wave.x + rise;
	if (depth <= 0.0 || other_layer(map.b)) {
		discard;
	}
	if (frozen.x < 0.995) {      // 完全结冰的地方不用算水，比平时还省
		vec3 shallow = to_linear(shallow_color, OUTPUT_IS_SRGB);
		vec3 deep = to_linear(water_color, OUTPUT_IS_SRGB);
		vec3 white = to_linear(foam_color, OUTPUT_IS_SRGB);
		vec4 touch = touch_at(v_river);
		vec3 drops = rain > 0.0 ? rain_rings(v_river, aa) * (1.0 - far) : vec3(0.0);
		deep = mix(deep, vec3(dot(deep, vec3(0.3, 0.5, 0.2))) * vec3(1.05, 0.98, 0.80), murk * 0.6);

#ifdef RIVER_LOW_POLY
		// 每个折面一个颜色、一个法线
		vec3 n = normalize(cross(dFdx(VERTEX), dFdy(VERTEX)) + vec3(0.0, 0.0, 1e-9));
		n = dot(n, VIEW) < 0.0 ? -n : n;
		float d = sat(v_face.b / clarity);
		float fresnel = pow(sat(1.0 - dot(n, normalize(v_eye))), 4.0);
		vec3 color = mix(shallow, deep, d);
		float facet = dot(n, TANGENT) * 2.2 + dot(n, BINORMAL) * 3.0;
		color *= 1.0 + clamp(facet, -0.35, 0.55);
		float line = 0.030 + 0.025 * v_vary.y + 0.5 * wave.x;      // 岸线
		float w = max(fwidth(depth), 0.0006);
		float foam = max(1.0 - smoothstep(line, line + w, depth), smoothstep(0.62, 0.66, v_face.a * foam_amount * 1.25));
		foam = max(foam, max(smoothstep(0.45, 0.50, touch.w), smoothstep(0.16, 0.20, touch.z)));    // 涟漪画成干脆的白圈
		foam = max(foam, smoothstep(0.16, 0.24, drops.z) * 0.8);
		NORMAL = n;
		ROUGHNESS = 0.22;
		SPECULAR = 0.26 * sqrt(max(reflection, 0.0)) * (1.0 - foam);
		color = mix(color, mix(shallow, white, 0.5), fresnel * 0.45);
		float solid = mix(0.78, 0.97, sat(d + fresnel));
#else
		Ripple r = flow_ripple(v_river, map.rg, v_vary.x, far);
		vec2 slope = r.slope * (ripple_strength * 0.42) + wave.yz + touch.xy + drops.xy * 0.2;
		vec3 n = normalize(TANGENT * -slope.x + BINORMAL * -slope.y + NORMAL);
		n = normalize(n + VIEW * max(0.03 - dot(n, VIEW), 0.0));
		float fresnel = pow(sat(1.0 - dot(n, VIEW)), 5.0);
		// 水色：由浅到深分三层，边界随波纹轻轻晃动
		float d = sat(depth / clarity + slope.y * 0.25);
		vec3 color = mix(shallow, deep, bands(d, 3.0, aa / clarity * 0.6));
		// 顺流而下的亮纹
		float net = texture(caustic_tex, v_river * (1.35 / ripple_size) + slope * 0.22 - vec2(0.0, drift.y)).r;
		float soft = clamp(aa * 0.7, 0.02, 0.4);
		float streak = smoothstep(0.60 - soft, 0.60 + soft, net) * caustics;
		color = mix(color, mix(shallow, white, 0.45), streak * mix(0.42, 0.14, d));
		// 泡沫：紧贴岸线一条实边，外面一条随波进退的虚边
		float edge = map.a * foam_amount;
		float shore = edge + touch.w;
		float sway = 0.10 * sin(v_river.y * 2.1 + wave_phase.x) + 0.06 * sin(v_river.y * 5.7 - wave_phase.y);
		float solid_edge = smoothstep(0.50 - soft, 0.50 + soft, edge + sway + (r.foam - 0.5) * 0.18);
		// 物体激起的泡沫：越淡越碎，慢慢散成小块，不会是一整片白
		float splash = smoothstep(0.50 - soft, 0.50 + soft, touch.w * 0.75 + (r.foam - 0.5) * 1.3) * smoothstep(0.03, 0.15, touch.w);
		float thin = abs(shore - 0.30 - sway * 0.8) - 0.035 * smoothstep(0.25, 0.65, r.foam);
		float outer = (1.0 - smoothstep(0.0, soft, thin)) * smoothstep(0.30, 0.45, r.foam);
		float ring = max(smoothstep(0.22 - soft, 0.22 + soft, touch.z) * 0.75, smoothstep(0.14, 0.24, drops.z) * 0.8);
		float foam = max(max(solid_edge, splash), max(outer * 0.85, ring));
		NORMAL = n;
		ROUGHNESS = 0.14;
		SPECULAR = 0.35 * sqrt(max(reflection, 0.0)) * (1.0 - foam);
		float solid = mix(0.70, 0.96, sat(d * 1.3 + fresnel));
#endif
		color = mix(color, white, foam);
		v_up = NORMAL;
		v_sun = vec3(1.0);
		v_gloss = vec2(0.0, sparkle * (1.0 - foam));
		ALBEDO = from_linear(color, OUTPUT_IS_SRGB);
		EMISSION = from_linear(to_linear(glow_color, OUTPUT_IS_SRGB) * (glow * (foam * 0.8 + sat(length(touch.xy) * 2.2))), OUTPUT_IS_SRGB);
#ifndef RIVER_SOLID
		solid = mix(1.0, solid, mix(fade_out(map.b, rim), fade_out(map.b, shoal), far));
		ALPHA = max(solid, foam) * smoothstep(0.0, max(fwidth(depth) * 1.2, 0.0006), depth);      // 岸线干脆，只留抗锯齿
#endif
	}
	if (frozen.x > 0.0) {
		Ice cap = ice_look(v_river, frozen, to_linear(water_color, OUTPUT_IS_SRGB), texture(ripple_tex, v_river * 0.12).b);
		float k = frozen.x < 0.995 ? step(0.5, frozen.x) : 1.0;      // 风格化的冰边缘干脆
		ALBEDO = mix(ALBEDO, from_linear(cap.color, OUTPUT_IS_SRGB), k);
		NORMAL = k > 0.5 ? flat_up : NORMAL;
		EMISSION *= 1.0 - k;
		ROUGHNESS = mix(ROUGHNESS, 0.35, k);
		SPECULAR = mix(SPECULAR, cap.shine, k);
		v_up = NORMAL;
		v_sun = vec3(1.0);
		v_gloss = vec2(0.0, k > 0.5 ? sparkle * 0.5 : v_gloss.y);
#ifndef RIVER_SOLID
		ALPHA = mix(ALPHA, smoothstep(0.0, max(fwidth(depth) * 1.2, 0.0006), depth), k);
#endif
	}
}

void light() {
	float nl = max(dot(NORMAL, LIGHT), 0.0);
	vec3 sun = LIGHT_COLOR * ATTENUATION;
	DIFFUSE_LIGHT += sun * (nl / PI);
	// 高光只有"有"和"没有"两种
#ifdef RIVER_LOW_POLY
	vec3 h = normalize(LIGHT + normalize(v_eye));
	float glint = smoothstep(0.970, 0.985, dot(NORMAL, h)) * 0.35;
#else
	vec3 h = normalize(LIGHT + VIEW);
	float glint = smoothstep(0.9965, 0.9980, dot(NORMAL, h)) * 0.9;
#endif
	SPECULAR_LIGHT += sun * (glint * v_gloss.y * SPECULAR_AMOUNT / PI);
}
