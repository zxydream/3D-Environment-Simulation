// 阳光穿过大气后还剩多少。只在雾霾程度改变时重算
shader_type texture_blit;
render_mode blend_disabled;
#include "sky_common.gdshaderinc"

uniform sampler2D blank : hint_blit_source0;
uniform float haze = 1.0;

void blit() {
	float h = sqrt(TOP_R * TOP_R - GROUND_R * GROUND_R);
	vec2 uv = (FRAGCOORD.xy - 0.5) / vec2(255.0, 63.0);
	float rho = h * uv.y;
	float r = sqrt(rho * rho + GROUND_R * GROUND_R);
	float lo = TOP_R - r;
	float d = lo + uv.x * (rho + h - lo);
	float mu = d < 1e-4 ? 1.0 : clamp((h * h - rho * rho - d * d) / (2.0 * r * d), -1.0, 1.0);
	vec3 depth = vec3(0.0);
	const int N = 40;
	float dt = d / float(N);
	for (int i = 0; i < N; i++) {
		float t = (float(i) + 0.5) * dt;
		depth += extinction(air_at(sqrt(max(r * r + t * t + 2.0 * r * mu * t, 0.0)) - GROUND_R, haze)) * dt;
	}
	COLOR0 = vec4(exp(-depth), 1.0);
}
