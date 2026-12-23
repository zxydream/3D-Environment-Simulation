@tool
extends Node3D
## 太阳 + 天空 + 环境光的统一控制：只需要调"时刻"。

signal hour_changed(hour: float)

## 时刻（小时）。清晨 6.6 / 上午 9 / 正午 12 / 黄昏 17.4。
@export_range(5.5, 18.5, 0.01) var hour := 16.4: set = _set_hour
## 太阳的水平方位偏移（度）。
@export_range(-180.0, 180.0, 1.0) var azimuth := 0.0: set = _set_azimuth
## 云影：偶尔有云飘过，阳光自然明暗变化。
@export_range(0.0, 1.0, 0.01) var cloud_shadow := 0.35
@export var sun: DirectionalLight3D
@export var world: WorldEnvironment

## 整体氛围：与草地风格配套的天空、光照和色调。
enum Mood { REALISTIC, TOON, ANIME, LOW_POLY, NIGHT }
var mood := Mood.REALISTIC: set = _set_mood

# 写实之外的氛围。颜色仍随"时刻"变化：各数组与 ANGLE 对应
const MOODS := {
	Mood.TOON: {
		sun_energy = [0.75, 0.95, 1.02, 1.05, 1.05], sky_light = [0.34, 0.37, 0.40, 0.42, 0.42],
		zenith = [Color(0.24, 0.27, 0.56), Color(0.28, 0.43, 0.78), Color(0.20, 0.49, 0.88), Color(0.13, 0.45, 0.90), Color(0.11, 0.42, 0.88)],
		horizon = [Color(0.98, 0.60, 0.42), Color(1.0, 0.80, 0.60), Color(0.88, 0.92, 0.88), Color(0.70, 0.90, 0.98), Color(0.66, 0.88, 0.99)],
		glow = [1.3, 1.1, 0.6, 0.30, 0.22], cloud_edge = 0.95, cloud_cover = 0.45, cloud_scale = 1.15,
		tonemap = Environment.TONE_MAPPER_LINEAR, saturation = 1.04, contrast = 1.0, bloom = 0.22,
	},
	Mood.ANIME: {
		sun_energy = [0.75, 0.92, 1.0, 1.02, 1.02], sky_light = [0.38, 0.42, 0.46, 0.47, 0.47],
		zenith = [Color(0.36, 0.32, 0.60), Color(0.36, 0.50, 0.82), Color(0.26, 0.55, 0.90), Color(0.20, 0.52, 0.91), Color(0.17, 0.48, 0.90)],
		horizon = [Color(1.0, 0.66, 0.52), Color(1.0, 0.84, 0.70), Color(0.92, 0.94, 0.92), Color(0.78, 0.92, 0.98), Color(0.74, 0.90, 0.99)],
		glow = [1.2, 1.0, 0.5, 0.25, 0.2], cloud_edge = 0.85, cloud_cover = 0.50, cloud_scale = 0.85,
		tonemap = Environment.TONE_MAPPER_LINEAR, saturation = 1.0, contrast = 0.98, bloom = 0.30,
	},
	Mood.LOW_POLY: {
		sun_energy = [0.8, 1.0, 1.15, 1.2, 1.2], sky_light = [0.40, 0.44, 0.46, 0.46, 0.46],
		zenith = [Color(0.36, 0.38, 0.62), Color(0.42, 0.56, 0.78), Color(0.45, 0.70, 0.88), Color(0.44, 0.73, 0.90), Color(0.42, 0.71, 0.90)],
		horizon = [Color(0.98, 0.72, 0.58), Color(0.99, 0.86, 0.72), Color(0.95, 0.94, 0.88), Color(0.90, 0.95, 0.94), Color(0.88, 0.95, 0.96)],
		glow = [0.8, 0.7, 0.35, 0.15, 0.1], cloud_edge = 1.0, cloud_cover = 0.0, cloud_scale = 0.5,
		tonemap = Environment.TONE_MAPPER_LINEAR, saturation = 1.02, contrast = 1.0, bloom = 0.0,
	},
	Mood.NIGHT: {
		sun_energy = [0.16, 0.20, 0.24, 0.28, 0.30], sky_light = [0.9, 0.9, 0.9, 0.9, 0.9], sun_tint = Color(0.52, 0.66, 1.0),
		zenith = [Color(0.030, 0.045, 0.125), Color(0.030, 0.045, 0.125), Color(0.030, 0.045, 0.125), Color(0.030, 0.05, 0.13), Color(0.030, 0.05, 0.13)],
		horizon = [Color(0.095, 0.145, 0.27), Color(0.095, 0.145, 0.27), Color(0.09, 0.15, 0.27), Color(0.09, 0.15, 0.27), Color(0.09, 0.15, 0.27)],
		glow = [0.10, 0.10, 0.10, 0.10, 0.10], cloud_edge = 0.25, cloud_cover = 0.34, cloud_scale = 0.8, stars = 1.0, disc = 5.0,
		disc_size = Vector2(0.9991, 0.9993), tonemap = Environment.TONE_MAPPER_FILMIC, saturation = 1.08, contrast = 1.0, bloom = 0.75,
	},
}

# 按太阳高度角（度）插值
const ANGLE: Array[float] = [0.0, 6.0, 16.0, 34.0, 62.0]
const SUN_COLOR: Array[Color] = [Color(1.0, 0.42, 0.18), Color(1.0, 0.62, 0.34), Color(1.0, 0.80, 0.58), Color(1.0, 0.92, 0.80), Color(1.0, 0.97, 0.92)]
const SUN_ENERGY: Array[float] = [1.1, 2.7, 3.7, 4.1, 4.2]
const ZENITH: Array[Color] = [Color(0.18, 0.24, 0.46), Color(0.20, 0.34, 0.62), Color(0.17, 0.40, 0.76), Color(0.13, 0.38, 0.79), Color(0.11, 0.35, 0.78)]
const HORIZON: Array[Color] = [Color(0.90, 0.48, 0.28), Color(0.96, 0.69, 0.46), Color(0.90, 0.82, 0.70), Color(0.72, 0.84, 0.95), Color(0.66, 0.81, 0.96)]
const BELOW: Array[Color] = [Color(0.36, 0.28, 0.30), Color(0.52, 0.42, 0.38), Color(0.58, 0.55, 0.50), Color(0.54, 0.61, 0.66), Color(0.52, 0.61, 0.69)]
const GLOW: Array[float] = [1.5, 1.35, 0.85, 0.45, 0.30]
const SKY_LIGHT: Array[float] = [0.60, 0.85, 1.05, 1.15, 1.2]

var _time := 0.0
var _base_energy := 1.0


func _ready() -> void:
	_apply()


func _process(delta: float) -> void:
	if sun == null or Engine.is_editor_hint():
		return
	_time += delta
	# 缓慢的云影：两个互质频率叠加，几乎不重复
	var cover := sin(_time * 0.23) * 0.6 + sin(_time * 0.091 + 1.7) * 0.4
	sun.light_energy = _base_energy * (1.0 - cloud_shadow * smoothstep(0.15, 0.85, cover) * (1.0 if mood == Mood.REALISTIC else 0.5))


func elevation() -> float:
	return maxf(sin((hour - 6.0) / 12.0 * PI) * 62.0, 0.6)


func _mix_f(a: Array[float], t: float, i: int) -> float:
	return lerpf(a[i], a[i + 1], t)


func _apply() -> void:
	if not is_node_ready() or sun == null or world == null:
		return
	var e := elevation()
	var i := 0
	while i < ANGLE.size() - 2 and e > ANGLE[i + 1]:
		i += 1
	var t := clampf((e - ANGLE[i]) / (ANGLE[i + 1] - ANGLE[i]), 0.0, 1.0)
	var az := lerpf(-105.0, 105.0, (hour - 6.0) / 12.0) + azimuth
	sun.rotation = Vector3(deg_to_rad(-e), deg_to_rad(az), 0.0)
	sun.light_color = SUN_COLOR[i].lerp(SUN_COLOR[i + 1], t)
	_base_energy = _mix_f(SUN_ENERGY, t, i)
	sun.light_energy = _base_energy
	# 太阳只照亮场景，不参与天空着色：云影让亮度每帧变化时，不会触发天空反射重算
	sun.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY

	var env := world.environment
	var mat := env.sky.sky_material as ShaderMaterial
	if mood != Mood.REALISTIC:
		_apply_mood(env, mat, MOODS[mood], t, i)
		hour_changed.emit(hour)
		return
	_apply_grading(env, mat, {})
	var zenith := ZENITH[i].lerp(ZENITH[i + 1], t)
	var horizon := HORIZON[i].lerp(HORIZON[i + 1], t)
	mat.set_shader_parameter(&"sun_direction", sun.basis.z.normalized())
	mat.set_shader_parameter(&"zenith", zenith)
	mat.set_shader_parameter(&"horizon", horizon)
	mat.set_shader_parameter(&"below", BELOW[i].lerp(BELOW[i + 1], t))
	mat.set_shader_parameter(&"glow", sun.light_color)
	mat.set_shader_parameter(&"glow_strength", _mix_f(GLOW, t, i))
	mat.set_shader_parameter(&"cloud_lit", Color.WHITE.lerp(sun.light_color, 0.55 if e < 16.0 else 0.15))
	mat.set_shader_parameter(&"cloud_dark", zenith.lerp(horizon, 0.62).darkened(0.12))
	env.background_energy_multiplier = _mix_f(SKY_LIGHT, t, i)
	env.fog_light_color = horizon
	hour_changed.emit(hour)


func _apply_mood(env: Environment, mat: ShaderMaterial, m: Dictionary, t: float, i: int) -> void:
	var zenith: Color = m.zenith[i].lerp(m.zenith[i + 1], t)
	var horizon: Color = m.horizon[i].lerp(m.horizon[i + 1], t)
	sun.light_color = m.get("sun_tint", sun.light_color.lerp(Color.WHITE, 0.25))
	_base_energy = lerpf(m.sun_energy[i], m.sun_energy[i + 1], t)
	sun.light_energy = _base_energy
	mat.set_shader_parameter(&"sun_direction", sun.basis.z.normalized())
	mat.set_shader_parameter(&"zenith", zenith)
	mat.set_shader_parameter(&"horizon", horizon)
	mat.set_shader_parameter(&"below", horizon.lerp(zenith, 0.35).darkened(0.12))
	mat.set_shader_parameter(&"glow", sun.light_color)
	mat.set_shader_parameter(&"glow_strength", lerpf(m.glow[i], m.glow[i + 1], t))
	mat.set_shader_parameter(&"cloud_lit", Color.WHITE.lerp(sun.light_color, 0.25) if mood != Mood.NIGHT else horizon.lightened(0.12))
	mat.set_shader_parameter(&"cloud_dark", zenith.lerp(horizon, 0.72).lightened(0.12) if mood != Mood.NIGHT else zenith.lerp(horizon, 0.5))
	_apply_grading(env, mat, m)
	env.background_energy_multiplier = 1.0
	env.ambient_light_energy = lerpf(m.sky_light[i], m.sky_light[i + 1], t)
	env.fog_light_color = horizon


## 色调映射、饱和度、泛光和云的画法；空字典 = 写实。
func _apply_grading(env: Environment, mat: ShaderMaterial, m: Dictionary) -> void:
	env.ambient_light_energy = 1.0
	env.tonemap_mode = m.get("tonemap", Environment.TONE_MAPPER_AGX)
	env.adjustment_saturation = m.get("saturation", 1.2)
	env.adjustment_contrast = m.get("contrast", 1.0)
	env.glow_intensity = m.get("bloom", 0.28)
	env.glow_hdr_threshold = 1.5 if mood != Mood.NIGHT else 0.7
	mat.set_shader_parameter(&"cloud_edge", m.get("cloud_edge", 0.0))
	mat.set_shader_parameter(&"cloud_cover", m.get("cloud_cover", 0.52))
	mat.set_shader_parameter(&"cloud_scale", m.get("cloud_scale", 1.0))
	mat.set_shader_parameter(&"stars", m.get("stars", 0.0))
	mat.set_shader_parameter(&"disc", m.get("disc", 14.0 if mood == Mood.REALISTIC else 4.0))
	mat.set_shader_parameter(&"disc_size", m.get("disc_size", Vector2(0.99965, 0.99985) if mood == Mood.REALISTIC else Vector2(0.9988, 0.9990)))


func _set_mood(v: Mood) -> void:
	mood = v
	_apply()


func _set_hour(v: float) -> void:
	hour = v
	_apply()


func _set_azimuth(v: float) -> void:
	azimuth = v
	_apply()
