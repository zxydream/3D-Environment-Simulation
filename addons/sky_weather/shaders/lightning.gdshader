// 闪电：中心极亮，外圈是一层淡淡的辉光
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

uniform float power = 0.0;
uniform vec3 color = vec3(0.70, 0.80, 1.0);

varying float v_core;
varying float v_strength;

void vertex() {
	// VERTEX 是中心线上的点，NORMAL 是线段方向，UV.x 是左右，UV.y 是粗细，UV2.x 是亮度
	vec3 p = (MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 along = normalize((MODELVIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	vec3 side = normalize(cross(along, normalize(p)) + vec3(1e-5, 0.0, 0.0));
	float pixel = 2.0 * length(p) / (abs(PROJECTION_MATRIX[1][1]) * VIEWPORT_SIZE.y);
	float wide = pixel * (3.0 + 15.0 * UV.y);
	v_core = 1.6 / (3.0 + 15.0 * UV.y);
	v_strength = UV2.x;
	VERTEX = p + side * UV.x * wide;
	NORMAL = vec3(0.0, 0.0, 1.0);
}

void fragment() {
	float d = abs(UV.x);
	float glow = exp(-d * d * 7.0) * 0.055 * (1.0 - d);
	float core = smoothstep(v_core * 1.6, v_core * 0.4, d);
	ALBEDO = (color * glow + mix(color, vec3(1.0), 0.6) * core) * (power * v_strength);
}
