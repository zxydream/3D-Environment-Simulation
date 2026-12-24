// 多次散射：阳光在大气里来回反弹后，各高度、各太阳高度角下的平均亮度（Hillaire 2020 的做法）
shader_type texture_blit;
render_mode blend_disabled;
#include "sky_common.gdshaderinc"

uniform sampler2D blank : hint_blit_source0;
uniform sampler2D transmittance_lut : filter_linear, repeat_disable;
uniform float haze = 1.0;

vec3 sun_through(float r, float mu) {
	if (to_sphere(r, mu, GROUND_R) > 0.0 && mu < 0.0) {
		return vec3(0.0);
	}
	return textureLod(transmittance_lut, transmittance_uv(r, mu), 0.0).rgb;
}

void blit() {
	vec2 uv = (FRAGCOORD.xy - 0.5) / 31.0;
	float sun_y = uv.x * 2.0 - 1.0;
	vec3 sun = vec3(sqrt(1.0 - sun_y * sun_y), sun_y, 0.0);
	float r0 = GROUND_R + 0.01 + uv.y * (TOP_R - GROUND_R - 0.02);
	vec3 total = vec3(0.0);
	vec3 bounce = vec3(0.0);
	for (int k = 0; k < 64; k++) {
		float a = (float(k % 8) + 0.5) / 8.0 * TAU;
		float y = 1.0 - 2.0 * (float(k / 8) + 0.5) / 8.0;
		vec3 dir = vec3(sqrt(1.0 - y * y) * cos(a), y, sqrt(1.0 - y * y) * sin(a));
		float ground = dir.y < 0.0 ? to_sphere(r0, dir.y, GROUND_R) : -1.0;
		float len = ground > 0.0 ? ground : to_sphere(r0, dir.y, TOP_R);
		vec3 through = vec3(1.0);
		float dt = len / 20.0;
		for (int i = 0; i < 20; i++) {
			vec3 p = vec3(0.0, r0, 0.0) + dir * ((float(i) + 0.3) * dt);
			float r = length(p);
			vec3 air = air_at(r - GROUND_R, haze);
			vec3 scatter = RAYLEIGH * air.x + vec3(MIE * air.y);
			vec3 ext = extinction(air);
			vec3 step_through = exp(-ext * dt);
			vec3 part = (scatter - scatter * step_through) / max(ext, vec3(1e-7));
			total += through * part * sun_through(r, dot(p, sun) / r) * ISO_PHASE;
			bounce += through * part;
			through *= step_through;
		}
		if (ground > 0.0) {
			vec3 p = vec3(0.0, r0, 0.0) + dir * ground;
			float mu = dot(normalize(p), sun);
			total += through * sun_through(GROUND_R + 0.01, mu) * max(mu, 0.0) * 0.3 / PI;
		}
	}
	COLOR0 = vec4(total / 64.0 / (1.0 - bounce / 64.0), 1.0);
}
