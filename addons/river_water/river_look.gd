@tool
@icon("icons/river_look.svg")
class_name RiverLook
extends Resource
## 水的外观：颜色、清澈度、波纹、泡沫、河床。做成资源，可在多条河、多个项目间复用。

enum Shading {
	REALISTIC,  ## 写实：折射、焦散、菲涅尔反射、碎光
	TOON,       ## 卡通：分层水色、流动亮纹、干脆的泡沫边
	LOW_POLY,   ## 低多边形：折面水面
}

## 来自哪个自带风格（文件名），供 River3D.style 显示。
@export_storage var preset: StringName = &""
@export var shading := Shading.REALISTIC: set = _set_shading

@export_group("水色")
## 深水处呈现的颜色。
@export var water_color := Color(0.045, 0.17, 0.155): set = _set_water_color
## 清澈度：水深多少米时，河底基本看不清。
@export_range(0.05, 20.0, 0.05, "suffix:m") var clarity := 1.7: set = _set_clarity
## 浅水颜色（卡通、低多边形使用）。
@export var shallow_color := Color(0.42, 0.78, 0.72): set = _set_shallow_color

@export_group("波纹")
## 波纹强弱。
@export_range(0.0, 2.0, 0.01) var ripple_strength := 0.62: set = _set_ripple_strength
## 波纹大小（一张纹理铺多少米）。
@export_range(0.3, 20.0, 0.05, "suffix:m") var ripple_size := 2.4: set = _set_ripple_size
## 水面真实起伏的高度。
@export_range(0.0, 0.5, 0.001, "suffix:m") var wave_height := 0.014: set = _set_wave_height
## 折射：河底随波纹晃动的程度。
@export_range(0.0, 3.0, 0.01) var refraction := 1.0: set = _set_refraction

@export_group("反射")
@export_range(0.0, 1.5, 0.01) var reflection := 1.0: set = _set_reflection
## 太阳碎光。
@export_range(0.0, 3.0, 0.01) var sparkle := 1.0: set = _set_sparkle
## 岸边植物的高度：水面近岸处会映出这么高的倒影。0 = 只映天空。
@export_range(0.0, 20.0, 0.05, "suffix:m") var bank_height := 0.45: set = _set_bank_height
@export var bank_color := Color(0.16, 0.24, 0.08): set = _set_bank_color

@export_group("泡沫")
@export_range(0.0, 2.0, 0.01) var foam := 0.85: set = _set_foam
@export var foam_color := Color(0.93, 0.96, 0.95): set = _set_foam_color
## 岸边泡沫带的宽度。
@export_range(0.0, 3.0, 0.01, "suffix:m") var shore_foam := 0.22: set = _set_shore_foam

@export_group("河床")
## 河底光斑（焦散）。
@export_range(0.0, 3.0, 0.01) var caustics := 1.0: set = _set_caustics
@export var bed_texture: Texture2D: set = _set_bed_texture
@export var bed_tint := Color(1.0, 1.0, 1.0): set = _set_bed_tint
## 河床纹理一张铺多少米。
@export_range(0.2, 20.0, 0.05, "suffix:m") var bed_size := 2.2: set = _set_bed_size

@export_group("发光")
## 泡沫和涟漪自发光，适合夜景。
@export_range(0.0, 8.0, 0.01) var glow := 0.0: set = _set_glow
@export var glow_color := Color(0.15, 0.85, 0.95): set = _set_glow_color


func apply_to(m: ShaderMaterial) -> void:
	m.set_shader_parameter(&"water_color", water_color)
	m.set_shader_parameter(&"shallow_color", shallow_color)
	m.set_shader_parameter(&"clarity", clarity)
	m.set_shader_parameter(&"ripple_strength", ripple_strength)
	m.set_shader_parameter(&"ripple_size", ripple_size)
	m.set_shader_parameter(&"wave_height", wave_height)
	m.set_shader_parameter(&"refraction", refraction)
	m.set_shader_parameter(&"reflection", reflection)
	m.set_shader_parameter(&"sparkle", sparkle)
	m.set_shader_parameter(&"bank_height", bank_height)
	m.set_shader_parameter(&"bank_color", bank_color)
	m.set_shader_parameter(&"foam_amount", foam)
	m.set_shader_parameter(&"foam_color", foam_color)
	m.set_shader_parameter(&"caustics", caustics)
	m.set_shader_parameter(&"bed_tint", bed_tint)
	m.set_shader_parameter(&"bed_size", bed_size)
	m.set_shader_parameter(&"glow", glow)
	m.set_shader_parameter(&"glow_color", glow_color)


func _set_shading(v: Shading) -> void: shading = v; emit_changed()
func _set_water_color(v: Color) -> void: water_color = v; emit_changed()
func _set_shallow_color(v: Color) -> void: shallow_color = v; emit_changed()
func _set_clarity(v: float) -> void: clarity = v; emit_changed()
func _set_ripple_strength(v: float) -> void: ripple_strength = v; emit_changed()
func _set_ripple_size(v: float) -> void: ripple_size = v; emit_changed()
func _set_wave_height(v: float) -> void: wave_height = v; emit_changed()
func _set_refraction(v: float) -> void: refraction = v; emit_changed()
func _set_reflection(v: float) -> void: reflection = v; emit_changed()
func _set_sparkle(v: float) -> void: sparkle = v; emit_changed()
func _set_bank_height(v: float) -> void: bank_height = v; emit_changed()
func _set_bank_color(v: Color) -> void: bank_color = v; emit_changed()
func _set_foam(v: float) -> void: foam = v; emit_changed()
func _set_foam_color(v: Color) -> void: foam_color = v; emit_changed()
func _set_shore_foam(v: float) -> void: shore_foam = v; emit_changed()
func _set_caustics(v: float) -> void: caustics = v; emit_changed()
func _set_bed_texture(v: Texture2D) -> void: bed_texture = v; emit_changed()
func _set_bed_tint(v: Color) -> void: bed_tint = v; emit_changed()
func _set_bed_size(v: float) -> void: bed_size = v; emit_changed()
func _set_glow(v: float) -> void: glow = v; emit_changed()
func _set_glow_color(v: Color) -> void: glow_color = v; emit_changed()
