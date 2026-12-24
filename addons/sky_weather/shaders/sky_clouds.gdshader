// ============================================================================
//  云图：对整个天空做光线步进，每帧只画一小块，几十帧画完一轮
//    R 直射光，G 在云里多次散射的光，B 天光，A 透过率
//  颜色留到显示时再乘：太阳变色、闪电、日夜交替都能立刻反映，不用等下一轮
// ============================================================================
shader_type texture_blit;
render_mode blend_disabled;
#include "sky_cloud_shape.gdshaderinc"

uniform sampler2D blank : hint_blit_source0;
uniform float map_size = 768.0;
uniform vec3 light_direction = vec3(0.0, 1.0, 0.0);
uniform float thickness = 26.0;     // 消光系数（每千米）
uniform int steps = 44;
uniform int light_steps = 6;
uniform float jitter_seed = 0.0;

float light_depth(vec3 p, float r) {
	float reach = (slab.y - slab.x) * 0.055;
	float depth = 0.0;
	float t = 0.0;
	for (int i = 0; i < light_steps; i++) {
		float dt = reach * (1.0 + float(i) * float(i) * 0.55);
		vec3 q = p + light_direction * (t + dt * 0.5);
		t += dt;
		float lump;
		depth += cloud_density(q.xz, length(q) - GROUND_R, i < 2, lump) * dt;
	}
	return depth * thickness;
}

void blit() {
	vec3 dir = dome_direction(FRAGCOORD.xy / map_size);
	float r0 = GROUND_R + 0.2;
	float near = to_sphere(r0, dir.y, GROUND_R + slab.x);
	float far = to_sphere(r0, dir.y, GROUND_R + slab.y);
	// 地平线方向的云层极长，只算看得清的一段，更远处交给雾
	far = min(far, near + 26.0);
	vec3 acc = vec3(0.0);
	float through = 1.0;
	if (dir.y > 0.004 && near < 90.0) {
		float n = float(steps) * mix(1.6, 1.0, sat(dir.y * 2.2));
		float dt = (far - near) / n;
		float jitter = fract(52.9829189 * fract(dot(FRAGCOORD.xy + jitter_seed * 5.588, vec2(0.06711056, 0.00583715))));
		float t = near + dt * jitter;
		for (int i = 0; i < 96; i++) {
			if (t > far || through < 0.012) {
				break;
			}
			vec3 p = vec3(0.0, r0, 0.0) + dir * t;
			float r = length(p);
			float lump;
			float d = cloud_density(p.xz, r - GROUND_R, true, lump);
			if (d > 0.002) {
				float depth = light_depth(p, r);
				float hf = (r - GROUND_R - slab.x) / (slab.y - slab.x);
				// 单次散射衰减很快；多次散射的光能传到更深处
				float direct = exp(-depth);
				float soft = exp(-depth * 0.20) * 0.66 + exp(-depth * 0.05) * 0.16;
				float crease = 1.0 - exp(-d * 5.5);           // 边缘水滴少，回弹的光也少，轮廓才有层次
				float sky = mix(0.36, 1.0, hf) * mix(1.0, 0.72, d) * mix(1.0, mix(0.30, 1.75, lump), sat(1.0 - hf * 3.0));
				float step_through = exp(-d * thickness * dt);
				acc += through * (1.0 - step_through) * vec3(direct, soft * mix(0.55, 1.0, crease), sky);
				through *= step_through;
			}
			t += dt;
		}
	}
	// 开方保存，暗部才不会有色阶；加一点抖动
	float noise = fract(sin(dot(FRAGCOORD.xy + jitter_seed, vec2(12.9898, 78.233))) * 43758.5453) - 0.5;
	COLOR0 = vec4(sqrt(acc), through) + noise / 255.0;
}
