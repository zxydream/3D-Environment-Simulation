// 树叶的光照：近处的叶簇和远景面片共用。需要 v_light = (树冠遮蔽, 真实阴影的比重, 叶 1 / 树皮 0, 积雪)
void light() {
	float ao = sat(v_light.x);
	float ndl = dot(NORMAL, LIGHT);
	bool sun = LIGHT_IS_DIRECTIONAL;
	float shade = sun ? mix(crown_shade(ndl, ao), 1.0, v_light.y * 0.75) : 1.0;
	float leafy = v_light.z * (1.0 - v_light.w);
#ifdef LOOK_TOON
	// 两段式明暗，树冠像一团团的云
	float lit = smoothstep(-0.02, 0.22, ndl) * (sun ? smoothstep(0.25, 0.75, ATTENUATION) : ATTENUATION);
	DIFFUSE_LIGHT += mix(sun ? shadow_tint : vec3(0.0), vec3(1.0), lit) * LIGHT_COLOR / PI;
	DIFFUSE_LIGHT += BACKLIGHT * (pow(sat(dot(VIEW, -LIGHT)), 3.0) * 0.6 * leafy * ATTENUATION) * LIGHT_COLOR / PI;
#elif defined(LOOK_LOW_POLY)
	float lit = sat((ndl + 0.22) / 1.22) * ATTENUATION;
	DIFFUSE_LIGHT += mix(sun ? shadow_tint * 0.45 : vec3(0.0), vec3(1.0), lit) * LIGHT_COLOR / PI;
#else
	float light_in = ATTENUATION * shade;
	float diffuse = sat((ndl + 0.30 * leafy) / (1.0 + 0.30 * leafy));
	float back = sat((-ndl + 0.35) / 1.35);
	float toward_sun = pow(sat(dot(VIEW, -normalize(LIGHT + NORMAL * 0.25))), 4.0);
	vec3 through = BACKLIGHT * leafy * (back * 0.55 + toward_sun * 1.2);
	DIFFUSE_LIGHT += (vec3(diffuse * 0.92) + through) * light_in * LIGHT_COLOR / PI;
	vec3 half_v = normalize(VIEW + LIGHT);
	float a2 = pow(ROUGHNESS, 4.0);
	float ndh = sat(dot(NORMAL, half_v));
	float d = max(ndh * ndh * (a2 - 1.0) + 1.0, 1e-4);
	float fresnel = 0.04 + 0.96 * pow(sat(1.0 - dot(VIEW, half_v)), 5.0);
	SPECULAR_LIGHT += (a2 / (PI * d * d)) * fresnel * 0.25 * sat(ndl * 1.4 + 0.1) * light_in * LIGHT_COLOR * SPECULAR_AMOUNT * (0.35 + 1.3 * wetness * v_light.z);
#endif
}
