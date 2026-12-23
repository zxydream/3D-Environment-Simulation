// 溪石：岩石纹理由噪声生成，朝上的面长青苔，水线以下和水线附近是湿的
shader_type spatial;

uniform sampler2D noise_map : filter_linear_mipmap, repeat_enable;
uniform vec3 stone : source_color = vec3(0.40, 0.385, 0.36);
uniform vec3 moss : source_color = vec3(0.20, 0.27, 0.08);
uniform float moss_amount = 0.55;
uniform float water_level = -1000.0;
uniform int look = 0;            // 0 写实，1 卡通，2 低多边形

varying vec3 v_world;
varying vec3 v_normal;
varying vec3 v_local;

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_normal = normalize(MODEL_NORMAL_MATRIX * NORMAL);
	v_local = VERTEX;
}

vec4 tri(vec3 p, vec3 w) {
	return texture(noise_map, p.yz) * w.x + texture(noise_map, p.xz) * w.y + texture(noise_map, p.xy) * w.z;
}

void fragment() {
	vec3 n = normalize(v_normal);
	float level = v_world.y - water_level;
	if (look > 0) {
		if (look == 2) {
			vec3 f = normalize(cross(dFdx(VERTEX), dFdy(VERTEX)));
			NORMAL = f * (dot(f, VIEW) < 0.0 ? -1.0 : 1.0);
			n = (INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz;
		}
		vec3 c = mix(stone * 1.35, moss * 1.9, smoothstep(0.80, look == 2 ? 0.81 : 0.86, n.y + (look == 2 ? 0.0 : (texture(noise_map, v_world.xz * 0.9).a - 0.5) * 0.35)) * step(0.05, moss_amount));
		ALBEDO = mix(c, c * 0.62, 1.0 - smoothstep(0.035, 0.05, level));
		ROUGHNESS = 1.0;
		SPECULAR = 0.0;
	} else {
		vec3 w = pow(abs(n), vec3(4.0));
		w /= w.x + w.y + w.z;
		vec4 a = tri(v_world * 0.45, w);
		vec4 b = tri(v_world * 1.7 + 0.37, w);
		float grain = a.a * 0.55 + b.a * 0.45;
		vec3 c = stone * mix(0.62, 1.30, grain) * mix(vec3(1.06, 1.0, 0.92), vec3(0.94, 1.0, 1.05), a.b);
		float grown = smoothstep(0.30, 0.75, n.y + (b.a - 0.5) * 1.1 + (a.b - 0.5) * 0.6) * moss_amount * smoothstep(0.06, 0.16, level);
		c = mix(c, moss * mix(0.55, 1.35, b.a), grown);
		float wet = 1.0 - smoothstep(0.02, 0.09 + 0.05 * a.a, level);
		c *= mix(1.0, 0.50, wet);
		float e = 0.012;
		vec3 g = vec3(
				tri((v_world + vec3(e, 0.0, 0.0)) * 1.7 + 0.37, w).a,
				tri((v_world + vec3(0.0, e, 0.0)) * 1.7 + 0.37, w).a,
				tri((v_world + vec3(0.0, 0.0, e)) * 1.7 + 0.37, w).a) - b.a;
		n = normalize(n - (g - n * dot(g, n)) * 1.6);
		NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
		ALBEDO = c;
		ROUGHNESS = mix(0.88, 0.28, wet * (1.0 - grown));
		SPECULAR = 0.4;
		AO = mix(0.55, 1.0, grain);
	}
}
