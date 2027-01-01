@tool
@icon("icons/weather_preset.svg")
class_name WeatherPreset
extends Resource
## 一种天气的全部参数。两种天气之间切换时，每个数值都平滑过渡。
## 想要自己的天气：新建一个 WeatherPreset，调好后交给 [method SkyWeather3D.set_preset]。

@export_group("云")
## 云量：0 无云，0.35 零星几朵，0.6 多云，1 满天。
@export_range(0.0, 1.0, 0.01) var cover := 0.35: set = _set_cover
## 云在天上分布得有多不均匀：大了一片密一片疏。
@export_range(0.0, 1.0, 0.01) var patchiness := 0.7: set = _set_patchiness
## 云的种类：0 薄而平的层云，0.5 蓬松的积云，1 高耸的积雨云。
@export_range(0.0, 1.0, 0.01) var tower := 0.5: set = _set_tower
## 边缘被风撕碎的程度。
@export_range(0.0, 1.0, 0.01) var wisps := 0.35: set = _set_wisps
## 云有多浓。越浓，底部越暗。
@export_range(2.0, 80.0, 0.5) var thickness := 26.0: set = _set_thickness
## 云底、云顶离地面的高度（千米）。
@export var slab := Vector2(1.2, 2.8): set = _set_slab
## 高空的卷云。
@export_range(0.0, 1.0, 0.01) var cirrus := 0.35: set = _set_cirrus

@export_group("空气")
## 霾：越大，天空越白、日落越红。1 是干净的空气。
@export_range(0.2, 12.0, 0.05) var haze := 1.0: set = _set_haze
## 雾的浓度（每千米的消光系数）：0.15 是晴天，2 时两公里外看不清，30 时百米外看不清。
@export_range(0.0, 60.0, 0.05) var fog := 0.4: set = _set_fog
## 阳光能透下来多少。阴雨天接近 0。
@export_range(0.0, 1.0, 0.01) var sunlight := 1.0: set = _set_sunlight
## 整体提亮多少倍。真实的雷雨天比晴天暗得多，但人的眼睛会适应；太暗了游戏也没法玩。
@export_range(0.3, 4.0, 0.01) var brightness := 1.0: set = _set_brightness

@export_group("降水")
@export_range(0.0, 1.0, 0.01) var rain := 0.0: set = _set_rain
@export_range(0.0, 1.0, 0.01) var snow := 0.0: set = _set_snow
## 平均每分钟几道闪电。
@export_range(0.0, 40.0, 0.5, "suffix:次/分") var lightning := 0.0: set = _set_lightning

@export_group("风")
## 风速（米/秒）：3 微风，8 树枝摇动，15 大风。
@export_range(0.0, 30.0, 0.1, "suffix:m/s") var wind := 3.0: set = _set_wind
## 阵风：越大，风一阵一阵的感觉越强。
@export_range(0.0, 1.0, 0.01) var gust := 0.5: set = _set_gust

const FIELDS: Array[StringName] = [&"cover", &"patchiness", &"tower", &"wisps", &"thickness", &"slab", &"cirrus", &"haze", &"fog", &"sunlight", &"brightness",
		&"rain", &"snow", &"lightning", &"wind", &"gust"]


static func make(values: Dictionary) -> WeatherPreset:
	var p := WeatherPreset.new()
	for key: StringName in values:
		p.set(key, values[key])
	return p


## 与 make() 相反：把所有数值交出来，存档用。
func get_values() -> Dictionary:
	var out := {}
	for key in FIELDS:
		out[key] = get(key)
	return out


## 把自己设成 a 和 b 之间的某个状态。雨雪和闪电等云聚起来才开始，转晴时先停。
func blend(a: WeatherPreset, b: WeatherPreset, t: float) -> void:
	set_block_signals(true)
	var ease_t := smoothstep(0.0, 1.0, t)
	for key in FIELDS:
		var k := ease_t
		if key in [&"rain", &"snow", &"lightning"]:
			k = smoothstep(0.45, 1.0, t) if b.get(key) > a.get(key) else smoothstep(0.0, 0.6, t)
		elif key == &"sunlight":
			k = smoothstep(0.0, 0.7, t) if b.sunlight < a.sunlight else smoothstep(0.3, 1.0, t)
		set(key, lerp(a.get(key), b.get(key), k))
	set_block_signals(false)


func _set_cover(v: float) -> void: cover = v; emit_changed()
func _set_patchiness(v: float) -> void: patchiness = v; emit_changed()
func _set_tower(v: float) -> void: tower = v; emit_changed()
func _set_wisps(v: float) -> void: wisps = v; emit_changed()
func _set_thickness(v: float) -> void: thickness = v; emit_changed()
func _set_slab(v: Vector2) -> void: slab = Vector2(maxf(v.x, 0.1), maxf(v.y, v.x + 0.2)); emit_changed()
func _set_cirrus(v: float) -> void: cirrus = v; emit_changed()
func _set_haze(v: float) -> void: haze = v; emit_changed()
func _set_fog(v: float) -> void: fog = v; emit_changed()
func _set_sunlight(v: float) -> void: sunlight = v; emit_changed()
func _set_brightness(v: float) -> void: brightness = v; emit_changed()
func _set_rain(v: float) -> void: rain = v; emit_changed()
func _set_snow(v: float) -> void: snow = v; emit_changed()
func _set_lightning(v: float) -> void: lightning = v; emit_changed()
func _set_wind(v: float) -> void: wind = v; emit_changed()
func _set_gust(v: float) -> void: gust = v; emit_changed()
