// 站在地面看到的整片天空（不含云）。太阳移动时才重算，屏幕上每个像素只查一次表
shader_type texture_blit;
render_mode blend_disabled;
#include "sky_common.gdshaderinc"

uniform sampler2D blank : hint_blit_source0;
uniform sampler2D transmittance_lut : filter_linear, repeat_disable;
uniform sampler2D scatter_lut : filter_linear, repeat_disable;
uniform float haze = 1.0;
uniform vec3 sun_direction = vec3(0.0, 1.0, 0.0);
uniform vec3 moon_direction = vec3(0.0, -1.0, 0.0);
uniform vec3 sun_light = vec3(15.0);
uniform vec3 moon_light = vec3(0.0);
uniform vec3 ground_color = vec3(0.10, 0.12, 0.08);
uniform bool moon_leads = false;     // 光晕算在谁身上

vec3 light_through(float r, float mu) {
	// 太阳落到地平线以下时，被地球挡住的部分逐渐变暗，而不是突然消失
	float horizon = -sqrt(max(1.0 - (GROUND_R / r) * (GROUND_R / r), 0.0));
	return textureLod(transmittance_lut, transmittance_uv(r, max(mu, horizon)), 0.0).rgb * smoothstep(-0.008, 0.008, mu - horizon);
}

vec3 bounced(float r, float mu) {
	return textureLod(scatter_lut, (vec2(mu * 0.5 + 0.5, (r - GROUND_R) / (TOP_R - GROUND_R)) * 31.0 + 0.5) / 32.0, 0.0).rgb;
}

void blit() {
	float part = step(SKY_ROWS, FRAGCOORD.y);
	vec3 dir = sky_direction(vec2(FRAGCOORD.x / 256.0, (FRAGCOORD.y - part * SKY_ROWS) / SKY_ROWS));
	float r0 = GROUND_R + 0.3;
	float ground = to_sphere(r0, dir.y, GROUND_R);
	bool hits = dir.y < 0.0 && ground > 0.0;
	float len = hits ? ground : to_sphere(r0, dir.y, TOP_R);
	float sun_phase = rayleigh_phase(dot(dir, sun_direction));
	float moon_phase = rayleigh_phase(dot(dir, moon_direction));
	vec3 light = vec3(0.0);
	vec3 glow = vec3(0.0);
	vec3 through = vec3(1.0);
	const int N = 32;
	float before = 0.0;
	for (int i = 0; i < N; i++) {
		// 近处步长小、远处步长大
		float x = (float(i) + 1.0) / float(N);
		float t = len * x * x;
		float dt = t - before;
		vec3 p = vec3(0.0, r0, 0.0) + dir * (before + dt * 0.4);
		before = t;
		float r = length(p);
		vec3 air = air_at(r - GROUND_R, haze);
		vec3 ray = RAYLEIGH * air.x;
		float mie = MIE * air.y;
		vec3 ext = extinction(air);
		vec3 step_through = exp(-ext * dt);
		vec3 gain = through * (vec3(1.0) - step_through) / max(ext, vec3(1e-7));
		float sun_mu = dot(p, sun_direction) / r;
		float moon_mu = dot(p, moon_direction) / r;
		vec3 sun_in = sun_light * light_through(r, sun_mu);
		vec3 moon_in = moon_light * light_through(r, moon_mu);
		light += gain * (ray * (sun_in * sun_phase + moon_in * moon_phase) + (ray + vec3(mie)) * (sun_light * bounced(r, sun_mu) + moon_light * bounced(r, moon_mu)));
		glow += gain * mie * (moon_leads ? moon_in : sun_in);
		through *= step_through;
	}
	if (hits) {
		vec3 up = normalize(vec3(0.0, r0, 0.0) + dir * ground);
		float a = dot(up, sun_direction);
		float b = dot(up, moon_direction);
		vec3 lit = sun_light * (light_through(GROUND_R + 0.01, a) * max(a, 0.0) / PI + bounced(GROUND_R + 0.01, a));
		lit += moon_light * (light_through(GROUND_R + 0.01, b) * max(b, 0.0) / PI + bounced(GROUND_R + 0.01, b));
		light += through * lit * ground_color;
	}
	COLOR0 = vec4(part < 0.5 ? light : glow, 1.0);
}
