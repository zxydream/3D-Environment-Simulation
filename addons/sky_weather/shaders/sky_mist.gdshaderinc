// 云层底下空气的颜色：雾、雨幕、被云遮住的地平线都用它，彼此才融得进去。
// 需要先包含 sky_common.gdshaderinc。sky_lut、cloud_now 见 sky_weather.gdshader

struct Air {
	vec3 above;      // 头顶的天光，照亮云的背光面
	vec3 key;        // 照在云上的太阳光或月光
	vec4 mean;       // 整片天空的云的平均值
	float cast;      // 0 晴，1 满天云
	vec3 fog;        // 这个方向上雾的颜色
};

Air air_under_clouds(sampler2D lut, sampler2D clouds, vec2 uv, vec3 key, float mu) {
	Air a;
	a.above = textureLod(lut, vec2(0.5, 0.45), 0.0).rgb;
	// 云图最小的一级就是整片天空的平均值：有多少地方被云盖住，云整体有多亮
	a.mean = textureLod(clouds, vec2(0.5), 16.0);
	a.mean.rgb *= a.mean.rgb;
	a.cast = sat((1.0 - a.mean.a) * 1.25 - 0.25);
	// 满天云时，从云底漏下来的光已经被反复散射成灰白色
	a.above = mix(a.above, vec3(dot(a.above, vec3(0.25, 0.50, 0.25))) * vec3(0.94, 1.0, 1.07), a.cast * 0.85);
	a.key = mix(key, vec3(dot(key, vec3(0.30, 0.50, 0.20))) * vec3(0.98, 1.0, 1.03), a.cast * 0.7);
	vec3 around = mix(a.above, textureLod(lut, vec2(uv.x, 0.31), 0.0).rgb, 0.6 * (1.0 - a.cast));
	a.fog = around * (a.mean.a + a.mean.b * 0.9) + a.key * (a.mean.g * 0.085 + a.mean.r * 0.03 + a.mean.a * a.mean.a * (0.012 + 0.16 * hg_phase(mu, 0.70)));
	return a;
}
