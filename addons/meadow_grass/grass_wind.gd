@tool
@icon("icons/grass_wind.svg")
class_name GrassWind
extends Resource
## 风场。多块草地共用同一个 GrassWind 资源时，风浪会连续地从一块吹到另一块。
## 运行时直接改属性即可实现"起风 / 风停"，相位是累积的，不会跳变。

## 风吹向的方向（度，绕 Y 轴；0 = +X 方向）。
@export_range(0.0, 360.0, 0.5, "degrees") var direction := 35.0: set = _set_direction
## 风力：0 无风，0.4 微风，0.9 大风，1.5 暴风。
@export_range(0.0, 2.0, 0.01) var strength := 0.42: set = _set_strength
## 阵风强度：越大，一浪一浪的感觉越明显。
@export_range(0.0, 2.0, 0.01) var gust := 1.0: set = _set_gust
## 风浪波长（米）。
@export_range(0.5, 40.0, 0.1, "suffix:m") var wave_length := 4.5: set = _set_wave_length
## 风浪移动速度（米/秒）。
@export_range(0.0, 15.0, 0.05, "suffix:m/s") var speed := 2.8: set = _set_speed
## 小尺度湍流与叶尖颤动。
@export_range(0.0, 2.0, 0.01) var turbulence := 0.6: set = _set_turbulence

## 由天气插件写入，优先于上面的设置；strength < 0 时不起作用。不会保存到资源里。
var weather := {strength = -1.0}

var travel := 0.0
var _last_frame := -1


## 每帧推进一次（多块草地共用时只会推进一次）。
func advance(delta: float) -> void:
	var frame := Engine.get_process_frames()
	if frame == _last_frame:
		return
	_last_frame = frame
	# 在两层噪声周期的公倍数处回绕：画面无缝，又不会因为数值越来越大而丢失精度
	travel = fposmod(travel + (weather.speed if weather.strength >= 0.0 else speed) * delta, 20.0 / noise_scale())


func noise_scale() -> float:
	return 1.0 / (wave_length * 3.6)


func direction_vector() -> Vector2:
	return Vector2.from_angle(deg_to_rad(weather.direction if weather.strength >= 0.0 else direction))


func apply_to(material: ShaderMaterial) -> void:
	material.set_shader_parameter(&"wind_direction", direction_vector())
	var blown: bool = weather.strength >= 0.0
	material.set_shader_parameter(&"wind_strength", weather.strength if blown else strength)
	material.set_shader_parameter(&"wind_gust", weather.gust if blown else gust)
	material.set_shader_parameter(&"wind_turbulence", turbulence)
	material.set_shader_parameter(&"wind_scale", noise_scale())
	material.set_shader_parameter(&"wind_travel", travel)


func _set_direction(v: float) -> void: direction = v; emit_changed()
func _set_strength(v: float) -> void: strength = v; emit_changed()
func _set_gust(v: float) -> void: gust = v; emit_changed()
func _set_wave_length(v: float) -> void: wave_length = maxf(v, 0.1); emit_changed()
func _set_speed(v: float) -> void: speed = v; emit_changed()
func _set_turbulence(v: float) -> void: turbulence = v; emit_changed()
