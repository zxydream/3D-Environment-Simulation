// ============================================================================
//  压草模拟（GPU，texture_blit）
//  每帧在一张小贴图上推进一步，草叶着色器直接采样结果：
//    RG = 倒伏方向 × 倒伏程度(0..1)，世界 XZ 方向
//    B  = 扰动能量（被碰过之后的抖动）
//  物体用"带圆角的矩形足印 + 底面高度"描述，草只会被压到物体底面以下，
//  所以球底边缘压得浅、正下方压得平，抬高的物体不会压到草。
// ============================================================================
shader_type texture_blit;
render_mode blend_disabled;

#include "grass_common.gdshaderinc"

uniform sampler2D prev_state : hint_blit_source0, filter_linear, repeat_disable;

uniform vec2 window_center;
uniform vec2 window_size = vec2(10.0);
uniform vec2 scroll_uv;            // 窗口跟随移动时的偏移
uniform float dt = 0.008;
uniform float grass_height = 0.25;
uniform float recover_fast = 3.0;  // 弹性回弹速率 (1/s)
uniform float recover_slow = 0.2;  // 残留压痕恢复速率 (1/s)
uniform float residue = 0.5;       // 快速回弹后剩余的压痕比例
uniform float agitation_decay = 1.8;

uniform int body_count = 0;
uniform vec4 body_path[MAX_BODIES];   // 上一帧 xz，当前 xz
uniform vec4 body_foot[MAX_BODIES];   // 核心矩形半长 xy，朝向 cos sin
uniform vec4 body_shape[MAX_BODIES];  // 圆角半径，底面离地高度，圆度，力度
uniform vec4 body_motion[MAX_BODIES]; // 速度方向 xy，速度，气流尾迹半径

uniform int wave_count = 0;
uniform vec4 wave_a[MAX_WAVES];       // 中心 xz，当前半径，环宽
uniform vec4 wave_b[MAX_WAVES];       // 强度

void blit() {
	vec2 uv = UV + scroll_uv;
	vec4 state = texture(prev_state, uv);
	if (any(lessThan(uv, vec2(0.0))) || any(greaterThan(uv, vec2(1.0)))) {
		state = vec4(0.0);             // 刚进窗口的地方还没有压痕
	}

	vec2 p = window_center + (UV - 0.5) * window_size;
	vec2 bend = state.rg;
	float agitation = state.b * exp(-agitation_decay * dt);

	// ---- 恢复：先快速弹起，再缓慢站直 ----
	float amount = length(bend);
	vec2 dir = amount > 1e-4 ? bend / amount : vec2(0.0);
	// 压痕先保持一段时间，变浅后加速消失（真实的草也是这样）
	float slow = recover_slow * mix(2.0, 0.55, smoothstep(0.12, max(residue, 0.13), amount));
	float rate = mix(slow, recover_fast, smoothstep(residue * 0.92, min(residue * 0.92 + 0.35, 1.0), amount));
	amount = max(amount * exp(-rate * dt) - 0.004 * dt, 0.0);

	// ---- 物体 ----
	for (int i = 0; i < body_count; i++) {
		vec4 path = body_path[i];
		vec4 foot = body_foot[i];
		vec4 shape = body_shape[i];
		vec4 motion = body_motion[i];

		// 到"上一帧 -> 当前帧"线段的最近点，快速移动也不会断开
		vec2 seg = path.zw - path.xy;
		float h = sat(dot(p - path.xy, seg) / max(dot(seg, seg), 1e-8));
		vec2 rel = p - (path.xy + seg * h);

		// 旋转到物体足印的局部空间
		vec2 q = vec2(dot(rel, foot.zw), dot(rel, vec2(-foot.w, foot.z)));
		vec2 e = q - clamp(q, -foot.xy, foot.xy);
		float d = length(e);
		float reach = max(shape.x, 1e-3);

		if (d < reach) {
			float k = d / reach;
			float lift = shape.y + shape.x * shape.z * (1.0 - sqrt(max(1.0 - k * k, 0.0)));
			float target = sat((1.0 - lift / grass_height) * shape.w);
			target *= smoothstep(0.0, 0.12, 1.0 - k);
			if (target > amount) {
				vec2 out_l = d > 1e-4 ? e / d : q / max(length(q), 1e-4);
				vec2 radial = vec2(out_l.x * foot.z - out_l.y * foot.w, out_l.x * foot.w + out_l.y * foot.z);
				vec2 want = radial + motion.xy * min(motion.z * 0.55, 1.6);
				want += dir * 0.35;
				dir = want / max(length(want), 1e-4);
				// 柔和逼近，避免瞬间跳变
				amount = mix(amount, target, 1.0 - exp(-26.0 * dt));
				agitation = max(agitation, sat(0.25 + motion.z * 0.5) * target);
			}
		}

		// ---- 气流尾迹：快速经过时带动周围的草 ----
		if (motion.w > 0.0) {
			float w = sat(1.0 - max(d - reach, 0.0) / motion.w);
			float near_ground = sat(1.5 - shape.y / grass_height);
			agitation = max(agitation, w * w * sat(motion.z * 0.22) * near_ground);
		}
	}
	bend = dir * amount;

	// ---- 冲击波（落地 / 爆炸 / 技能）----
	for (int i = 0; i < wave_count; i++) {
		vec2 rel = p - wave_a[i].xy;
		float d = length(rel);
		float k = (d - wave_a[i].z) / max(wave_a[i].w, 1e-3);
		float ring = exp(-k * k);      // 不用 pow：底数为负时结果没有定义
		float push = ring * wave_b[i].x;
		if (push > length(bend)) {
			bend = mix(bend, rel / max(d, 1e-3) * min(push, 1.0), 1.0 - exp(-30.0 * dt));
		}
		agitation = max(agitation, sat(push * 1.4));
	}

	COLOR0 = vec4(bend, agitation, 1.0);
}
