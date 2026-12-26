@tool
@icon("icons/grass_profile.svg")
class_name GrassProfile
extends Resource
## 草的"品种"：形态、颜色、混生植物。做成资源，可在多块草地、多个项目间复用。

## 整体外观：决定草叶形状、着色方式和地面画法。
enum Look {
	REALISTIC,  ## 写实：细叶、叶脉、透光、草层自遮挡
	TOON,       ## 卡通：宽叶、干净的渐变、统一受光（旷野卡通、动漫手绘、夜光都用它）
	LOW_POLY,   ## 低多边形：折面草叶、平面着色
}

## 来自哪个自带风格（文件名）。复制并修改后仍会记住，供 GrassField3D.style 显示。
@export_storage var preset: StringName = &""

@export_group("风格")
@export var look := Look.REALISTIC: set = _set_look
## 颜色沿草叶渐变的比重：1 = 根深尖亮，0 = 整根同色。
@export_range(0.0, 1.0, 0.01) var tone_gradient := 1.0: set = _set_tone_gradient
## 大块色斑的比重。
@export_range(0.0, 2.0, 0.01) var tone_patch := 0.35: set = _set_tone_patch
## 色阶数：0 = 平滑渐变，3–5 = 手绘 / 赛璐璐式的分块颜色。
@export_range(0, 8, 1) var color_steps := 0: set = _set_color_steps
## 阴影的颜色（不是纯黑，才有插画感）。
@export var shadow_tint := Color(0.36, 0.47, 0.62): set = _set_shadow_tint
## 明暗交界的柔和度：0 = 干脆的分界。
@export_range(0.0, 1.0, 0.01) var shade_softness := 0.4: set = _set_shade_softness
## 阵风掠过时的亮纹。
@export_range(0.0, 1.0, 0.01) var sheen := 0.5: set = _set_sheen
@export var sheen_color := Color(0.95, 1.0, 0.70): set = _set_sheen_color
## 直挺程度：0 = 柔软弯曲，1 = 整根倾斜。
@export_range(0.0, 1.0, 0.01) var stiffness := 0.0: set = _set_stiffness
## 从草丛中心向外张开的程度。
@export_range(0.0, 1.0, 0.01) var splay := 0.12: set = _set_splay
## 花的大小倍率。
@export_range(0.5, 6.0, 0.05) var flower_size := 2.0: set = _set_flower_size
## 不长草的地方露出的泥土颜色。
@export var soil_color := Color(0.52, 0.41, 0.28): set = _set_soil_color
## 草尖自发光。
@export_range(0.0, 8.0, 0.01) var glow := 0.0: set = _set_glow
## 被物体碰到时额外发光，随压痕慢慢熄灭。
@export_range(0.0, 8.0, 0.01) var glow_touch := 0.0: set = _set_glow_touch
@export var glow_color := Color(0.30, 0.90, 1.0): set = _set_glow_color
## 草是否投影。画面干净的卡通风格通常关闭，还能省性能。
@export var cast_shadow := true: set = _set_cast_shadow

@export_group("形态")
## 平均草高（米）。
@export_range(0.03, 1.5, 0.005, "suffix:m") var blade_height := 0.26: set = _set_blade_height
## 高矮参差程度。0 = 像修剪过一样齐。
@export_range(0.0, 0.9, 0.01) var height_variation := 0.45: set = _set_height_variation
## 单根草叶宽度（米）。
@export_range(0.001, 0.05, 0.0005, "suffix:m") var blade_width := 0.008: set = _set_blade_width
## 每平方米草叶数（"高"画质下的数值，其它画质按比例缩放）。
@export_range(50, 4000, 10, "suffix:/m²") var blades_per_m2 := 1100: set = _set_blades_per_m2
## 自然下垂弧度。
@export_range(0.0, 1.6, 0.01) var droop := 0.75: set = _set_droop
## 柔韧度：越大越容易被风吹弯。
@export_range(0.1, 2.5, 0.01) var flexibility := 1.0: set = _set_flexibility
## 每平方米草丛簇数量。
@export_range(1.0, 60.0, 0.5, "suffix:/m²") var clumps_per_m2 := 15.0: set = _set_clumps
## 成簇程度：0 = 均匀分布，1 = 明显一丛一丛。
@export_range(0.0, 1.0, 0.01) var clumpiness := 0.6: set = _set_clumpiness

@export_group("颜色")
## 整体亮度。目标项目的光照比演示场景暗或亮时，用它一次对齐，不必逐个调颜色。
@export_range(0.2, 4.0, 0.01) var brightness := 1.0: set = _set_brightness
@export var color_root := Color(0.10, 0.145, 0.045): set = _set_color_root
@export var color_mid := Color(0.235, 0.355, 0.095): set = _set_color_mid
@export var color_tip := Color(0.47, 0.575, 0.205): set = _set_color_tip
@export var color_dry := Color(0.64, 0.545, 0.31): set = _set_color_dry
## 颜色、高矮和花跟着季节变化多少：1 = 春天返青、冬天枯黄，0 = 四季不变。
@export_range(0.0, 1.0, 0.01) var season_strength := 1.0: set = _set_season_strength
## 枯叶比例。
@export_range(0.0, 1.0, 0.01) var dry_ratio := 0.08: set = _set_dry_ratio
## 单株之间的明暗/色相差异。
@export_range(0.0, 1.0, 0.01) var color_variation := 0.5: set = _set_color_variation
## 大块色斑强度（更绿/更黄、更高/更矮的区域）。
@export_range(0.0, 1.0, 0.01) var patch_strength := 0.6: set = _set_patch_strength
## 色斑尺寸（米）。
@export_range(0.5, 40.0, 0.1, "suffix:m") var patch_size := 3.0: set = _set_patch_size

@export_group("光照")
@export var translucency_color := Color(0.74, 0.86, 0.26): set = _set_translucency_color
## 透光强度：逆光时草叶发亮的程度。
@export_range(0.0, 3.0, 0.01) var translucency := 1.0: set = _set_translucency
@export_range(0.05, 1.0, 0.01) var roughness := 0.5: set = _set_roughness
@export_range(0.0, 1.0, 0.01) var specular := 0.35: set = _set_specular
## 草层自遮挡：越大，草根越暗、低角度阳光越只照亮草尖。
@export_range(0.0, 3.0, 0.01) var canopy_density := 0.9: set = _set_canopy_density

@export_group("混生植物")
## 每平方米草穗数量。
@export_range(0.0, 40.0, 0.5, "suffix:/m²") var seed_heads_per_m2 := 5.0: set = _set_seed_heads
## 每平方米小花数量（会成片聚集）。
@export_range(0.0, 60.0, 0.5, "suffix:/m²") var flowers_per_m2 := 4.0: set = _set_flowers
@export var color_flower := Color(0.96, 0.95, 0.90): set = _set_color_flower
## 每平方米三叶草数量。
@export_range(0.0, 200.0, 1.0, "suffix:/m²") var clover_per_m2 := 40.0: set = _set_clover


## 影响网格的参数（变化时需要重建分块网格，其余参数只更新材质）。
func structure_key() -> Array:
	return [look, cast_shadow, blades_per_m2, clumps_per_m2, clumpiness, seed_heads_per_m2 > 0.0, flowers_per_m2 > 0.0,
			clover_per_m2 > 0.0, seed_heads_per_m2, flowers_per_m2, clover_per_m2]


## 这种草在某个季节的样子（0 初春，1 初夏，2 初秋，3 初冬）。返回调整过的副本；与原来没有差别时返回自己。
## 只动材质参数，不影响网格，所以换季不用重建草地。
func in_season(season: float) -> GrassProfile:
	var dormant := season_dormancy(season) * season_strength
	var fresh := smoothstep(0.10, 0.45, season) * (1.0 - smoothstep(0.55, 0.86, season)) * season_strength
	if dormant < 0.002 and fresh < 0.002:
		return self
	# 秋天的枯草是金黄的，经过一冬褪成灰褐色
	var faded := smoothstep(2.75, 3.4, season) if season >= 2.0 else 1.0
	var straw := Color(0.62, 0.50, 0.25).lerp(Color(0.50, 0.43, 0.31), faded)
	var out: GrassProfile = duplicate()
	for key: StringName in [&"color_root", &"color_mid", &"color_tip", &"sheen_color", &"translucency_color"]:
		var c: Color = get(key)
		var light := c.get_luminance() * lerpf(1.18, 1.10, faded) / straw.get_luminance()
		c = c.lerp(Color(c.r * 1.08, c.g * 1.10, c.b * 0.88), fresh)
		out.set(key, c.lerp(Color(straw.r * light, straw.g * light, straw.b * light).clamp(), dormant))
	out.dry_ratio = minf(dry_ratio + 0.30 * dormant, 1.0)
	# 老草倒伏变矮，春天从矮处重新长起
	var low := smoothstep(2.6, 3.4, season) if season >= 2.0 else 1.0 - smoothstep(0.15, 0.80, season)
	out.blade_height = blade_height * (1.0 - 0.30 * low * season_strength)
	return out


## 草枯了多少：3 月起返青，5 月全绿，9 月中旬开始发黄，11 月底枯透。
static func season_dormancy(season: float) -> float:
	return 0.88 * (smoothstep(2.1, 2.85, season) if season >= 2.0 else 1.0 - smoothstep(0.05, 0.62, season))


## 草穗、小花、三叶草各有平时的多少倍。花在晚春最多，入秋就谢了。
func season_growth(season: float) -> Vector3:
	var flowers := smoothstep(0.18, 0.50, season) * lerpf(lerpf(1.9, 1.0, smoothstep(0.62, 0.86, season)), 0.0, smoothstep(1.6, 2.6, season))
	var ears := smoothstep(0.45, 0.86, season)
	return Vector3.ONE.lerp(Vector3(ears, flowers, 1.0 - 0.8 * season_dormancy(season)), season_strength)


func apply_to(material: ShaderMaterial) -> void:
	material.set_shader_parameter(&"blade_height", blade_height)
	material.set_shader_parameter(&"height_variation", height_variation)
	material.set_shader_parameter(&"blade_width", blade_width)
	material.set_shader_parameter(&"droop", droop)
	material.set_shader_parameter(&"flexibility", flexibility)
	material.set_shader_parameter(&"brightness", brightness)
	material.set_shader_parameter(&"color_root", color_root)
	material.set_shader_parameter(&"color_mid", color_mid)
	material.set_shader_parameter(&"color_tip", color_tip)
	material.set_shader_parameter(&"color_dry", color_dry)
	material.set_shader_parameter(&"color_flower", color_flower)
	material.set_shader_parameter(&"dry_ratio", dry_ratio)
	material.set_shader_parameter(&"color_variation", color_variation)
	material.set_shader_parameter(&"patch_strength", patch_strength)
	material.set_shader_parameter(&"patch_scale", 1.0 / (patch_size * 3.0))
	material.set_shader_parameter(&"translucency_color", translucency_color)
	material.set_shader_parameter(&"translucency", translucency)
	material.set_shader_parameter(&"roughness", roughness)
	material.set_shader_parameter(&"specular", specular)
	material.set_shader_parameter(&"canopy_density", canopy_density)
	if look == Look.REALISTIC:
		return
	material.set_shader_parameter(&"tone_gradient", tone_gradient)
	material.set_shader_parameter(&"tone_patch", tone_patch)
	material.set_shader_parameter(&"color_steps", float(color_steps))
	material.set_shader_parameter(&"shadow_tint", shadow_tint)
	material.set_shader_parameter(&"shade_softness", shade_softness)
	material.set_shader_parameter(&"sheen", sheen)
	material.set_shader_parameter(&"sheen_color", sheen_color)
	material.set_shader_parameter(&"stiffness", stiffness)
	material.set_shader_parameter(&"splay", splay)
	material.set_shader_parameter(&"flower_size", flower_size)
	material.set_shader_parameter(&"glow", glow)
	material.set_shader_parameter(&"glow_touch", glow_touch)
	material.set_shader_parameter(&"glow_color", glow_color)


func _set_look(v: Look) -> void: look = v; emit_changed()
func _set_tone_gradient(v: float) -> void: tone_gradient = v; emit_changed()
func _set_tone_patch(v: float) -> void: tone_patch = v; emit_changed()
func _set_color_steps(v: int) -> void: color_steps = v; emit_changed()
func _set_shadow_tint(v: Color) -> void: shadow_tint = v; emit_changed()
func _set_shade_softness(v: float) -> void: shade_softness = v; emit_changed()
func _set_sheen(v: float) -> void: sheen = v; emit_changed()
func _set_sheen_color(v: Color) -> void: sheen_color = v; emit_changed()
func _set_stiffness(v: float) -> void: stiffness = v; emit_changed()
func _set_splay(v: float) -> void: splay = v; emit_changed()
func _set_flower_size(v: float) -> void: flower_size = v; emit_changed()
func _set_soil_color(v: Color) -> void: soil_color = v; emit_changed()
func _set_glow(v: float) -> void: glow = v; emit_changed()
func _set_glow_touch(v: float) -> void: glow_touch = v; emit_changed()
func _set_glow_color(v: Color) -> void: glow_color = v; emit_changed()
func _set_cast_shadow(v: bool) -> void: cast_shadow = v; emit_changed()
func _set_blade_height(v: float) -> void: blade_height = v; emit_changed()
func _set_height_variation(v: float) -> void: height_variation = v; emit_changed()
func _set_blade_width(v: float) -> void: blade_width = v; emit_changed()
func _set_blades_per_m2(v: int) -> void: blades_per_m2 = v; emit_changed()
func _set_droop(v: float) -> void: droop = v; emit_changed()
func _set_flexibility(v: float) -> void: flexibility = v; emit_changed()
func _set_clumps(v: float) -> void: clumps_per_m2 = v; emit_changed()
func _set_clumpiness(v: float) -> void: clumpiness = v; emit_changed()
func _set_brightness(v: float) -> void: brightness = v; emit_changed()
func _set_color_root(v: Color) -> void: color_root = v; emit_changed()
func _set_color_mid(v: Color) -> void: color_mid = v; emit_changed()
func _set_color_tip(v: Color) -> void: color_tip = v; emit_changed()
func _set_color_dry(v: Color) -> void: color_dry = v; emit_changed()
func _set_season_strength(v: float) -> void: season_strength = v; emit_changed()
func _set_dry_ratio(v: float) -> void: dry_ratio = v; emit_changed()
func _set_color_variation(v: float) -> void: color_variation = v; emit_changed()
func _set_patch_strength(v: float) -> void: patch_strength = v; emit_changed()
func _set_patch_size(v: float) -> void: patch_size = v; emit_changed()
func _set_translucency_color(v: Color) -> void: translucency_color = v; emit_changed()
func _set_translucency(v: float) -> void: translucency = v; emit_changed()
func _set_roughness(v: float) -> void: roughness = v; emit_changed()
func _set_specular(v: float) -> void: specular = v; emit_changed()
func _set_canopy_density(v: float) -> void: canopy_density = v; emit_changed()
func _set_seed_heads(v: float) -> void: seed_heads_per_m2 = v; emit_changed()
func _set_flowers(v: float) -> void: flowers_per_m2 = v; emit_changed()
func _set_color_flower(v: Color) -> void: color_flower = v; emit_changed()
func _set_clover(v: float) -> void: clover_per_m2 = v; emit_changed()
