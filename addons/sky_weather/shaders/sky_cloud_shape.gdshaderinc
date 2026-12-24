// ============================================================================
//  云的形状：云图和云影共用同一个函数，地上的影子才会和天上的云对得上
// ============================================================================
#include "sky_common.gdshaderinc"

uniform sampler3D shape_noise : filter_linear, repeat_enable;       // R 团块，A 细碎的边缘
uniform sampler2D sky_noise : filter_linear_mipmap, repeat_enable;  // R 卷云，G 细节，B 云量分布，A 银河
uniform vec2 drift;                 // 云已经飘过的距离（千米）
uniform float evolve = 0.0;         // 云的形状随时间缓慢变化
uniform float cover = 0.4;          // 云量
uniform float patchiness = 0.5;     // 云量在天上的不均匀程度
uniform float tower = 0.5;          // 0 层云，0.5 积云，1 积雨云
uniform float wisps = 0.35;         // 边缘被风撕碎的程度
uniform vec2 slab = vec2(1.2, 2.8); // 云底、云顶高度

// 高度比例 hf 处的轮廓：层云薄而平，积云底平顶圆，积雨云一直冲到顶
float cloud_profile(float hf) {
	float flat_layer = smoothstep(0.0, 0.10, hf) * smoothstep(0.55, 0.22, hf);
	float puffy = smoothstep(0.0, 0.12, hf) * smoothstep(1.0, 0.25, hf);
	float storm = smoothstep(0.0, 0.06, hf) * smoothstep(1.0, 0.72, hf);
	return tower < 0.5 ? mix(flat_layer, puffy, tower * 2.0) : mix(puffy, storm, tower * 2.0 - 1.0);
}

// p 是水平位置，h 是离地高度（千米）。detail = false 时省掉边缘细节，用于算光照。
// lump 是大团块的起伏，云底的明暗层次来自它
float cloud_density(vec2 p, float h, bool detail, out float lump) {
	lump = 0.5;
	float hf = (h - slab.x) / (slab.y - slab.x);
	if (hf <= 0.0 || hf >= 1.0) {
		return 0.0;
	}
	vec2 q = p + drift;
	float amount = sat(cover + (textureLod(sky_noise, q * 0.021, 0.0).b - 0.5) * patchiness);
	if (amount <= 0.01) {
		return 0.0;
	}
	// 高处的风更快：云顶向下风处倾斜
	vec3 at = vec3(q * 0.115, h * 0.23 + evolve);
	float base = textureLod(shape_noise, at, 0.0).r * cloud_profile(hf);
	float d = sat((base - (1.0 - amount) * 0.86) / (amount * 0.80 + 0.06));
	if (d > 0.0 && detail) {
		// 大小两层团块。云底是丝缕，往上变成菜花状
		lump = textureLod(shape_noise, vec3(q * 0.33 + 0.17, h * 0.66 + evolve * 2.0), 0.0).a;
		float e = lump * 0.62 + textureLod(shape_noise, vec3(q * 1.12, h * 2.24 + evolve * 4.0), 0.0).a * 0.38;
		e = mix(e, 1.0 - e, sat(hf * 5.0));
		d = sat(remap(d, e * wisps, 1.0, 0.0, 1.0) * 1.5);
	}
	return d * mix(0.5, 1.0, sat(hf * 2.0));
}
