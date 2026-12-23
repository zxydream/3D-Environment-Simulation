// 河流剖面：半透明的水体，越深颜色越浓，水面处有一条亮边
shader_type spatial;
render_mode cull_disabled, depth_draw_never, shadows_disabled;

uniform vec3 water_color : source_color = vec3(0.045, 0.17, 0.155);
uniform float clarity = 1.7;
uniform float glow = 0.0;
uniform vec3 glow_color : source_color = vec3(0.15, 0.85, 0.95);

void fragment() {
	float line = 1.0 - smoothstep(0.0, 0.012 + fwidth(UV.y), UV.y);
	ALBEDO = mix(water_color * 1.9, vec3(0.85, 0.93, 0.92), line * 0.55);
	EMISSION = glow_color * glow * line * 0.5;
	ROUGHNESS = 0.12;
	SPECULAR = 0.5;
	NORMAL = normalize((VIEW_MATRIX * vec4(sign(CAMERA_POSITION_WORLD.x), 0.0, 0.0, 0.0)).xyz);
	ALPHA = mix(0.55, 0.92, clamp(UV.y / clarity, 0.0, 1.0));
}
