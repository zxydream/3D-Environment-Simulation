@tool
@icon("icons/sky_weather.svg")
class_name SkyWeather3D
extends Node3D
## 天空、昼夜和天气。放进场景就有太阳、月亮、云和环境光，不需要另外添加灯光和 WorldEnvironment。
##
## [b]为什么不慢[/b][br]
## · 体积云不在屏幕上逐像素计算，而是分成小块画进一张天空贴图，几十帧画完一轮，屏幕上只查表[br]
## · 大气散射算成一张小表，太阳移动了才更新[br]
## · 天空反射大约每秒刷新一次，不会每帧重算[br]
## · 同一时刻只有一盏带阴影的灯：白天是太阳，夜里是月亮

## 开始变成另一种天气。
signal weather_changed(weather: Weather)
## 过了一个整点。
signal hour_passed(hour: int)
## 换季了：0 春，1 夏，2 秋，3 冬。
signal season_changed(season: int)
## 打闪了。distance 是假想的距离（米），visible_bolt 表示看得见闪电，而不只是云里发亮。
signal lightning_struck(distance: float, visible_bolt: bool)
## 雷声传到了，在这里播放音效。distance 越大，声音应该越闷、越轻。
signal thundered(distance: float)

enum Weather { CLEAR, CLOUDY, OVERCAST, RAIN, STORM, SNOW, FOG, CUSTOM }
enum Quality { LOW, MEDIUM, HIGH }
enum Style {
	REALISTIC,  ## 写实
	TOON,       ## 卡通：轮廓干脆、明暗分层的云，更鲜艳的天空，适合配卡通或低多边形的草地和河流
}

const WEATHER_NAMES: PackedStringArray = ["晴", "多云", "阴", "雨", "雷暴", "雪", "雾", "自定义"]
## 顺序与 Weather 一致。随脚本一起载入：运行中才读文件的话，慢的磁盘会让第一次换天气卡一下
const PRESETS: Array[WeatherPreset] = [
	preload("presets/clear.tres"), preload("presets/cloudy.tres"), preload("presets/overcast.tres"),
	preload("presets/rain.tres"), preload("presets/storm.tres"), preload("presets/snow.tres"),
	preload("presets/fog.tres"),
]
## 云图边长、视线步数、光照步数、天空反射边长、雨雪数量、远处雨幕的层数
const TIERS: Array[Dictionary] = [
	{map = 512, steps = 28, light = 4, radiance = Sky.RADIANCE_SIZE_64, drops = 0.4, sheets = 1, shadow = 2048},
	{map = 768, steps = 40, light = 6, radiance = Sky.RADIANCE_SIZE_128, drops = 0.75, sheets = 2, shadow = 2048},
	{map = 1024, steps = 56, light = 6, radiance = Sky.RADIANCE_SIZE_128, drops = 1.0, sheets = 2, shadow = 4096},
]
const TILES := 8                 # 云图每边分成几块
const SLICES := 8                # 画完后分几条抹平采样颗粒
const STEPS := TILES * TILES + SLICES
const CYCLE := 1.2               # 画完一轮云图大约用几秒
const AHEAD := 4                 # 为读档提前画云图时，每帧画几块
const SUN_POWER := 4.8           # 大气层外的阳光强度，对应 DirectionalLight3D 的 Energy
const MOON_POWER := 0.50
const MOON_TINT := Vector3(0.58, 0.76, 1.0)     # 人眼在暗处看到的月光偏蓝
const MOON_ON_GROUND := 1.7                     # 照到地面的月光再强一些，夜里才看得清影子
## 补光的强弱（太阳高度的度数, 亮度）。完全照物理算，阴天、黄昏和夜里的地面会黑成一片；
## 眼睛和相机到了暗处会自己适应，这里补上一层没有方向的光来代替。前一组用于晴天，后一组用于满天云
const FILL_CLEAR: PackedVector2Array = [Vector2(-10, 0.095), Vector2(-3, 0.13), Vector2(0, 0.11), Vector2(5, 0.07), Vector2(14, 0.0)]
const FILL_CLOUDY: PackedVector2Array = [Vector2(-9, 0.085), Vector2(-3, 0.165), Vector2(0, 0.165), Vector2(9, 0.20), Vector2(30, 0.25), Vector2(70, 0.29)]
const FILL_SHARE := 0.1                         # 环境光里留给补光的份额，其余来自天空
const RAYLEIGH := Vector3(5.802e-3, 13.558e-3, 33.1e-3)    # 以下与 sky_common.gdshaderinc 一致
const MIE_EXTINCTION := 4.44e-3
const OZONE := Vector3(0.650e-3, 1.881e-3, 0.085e-3)
const GROUND_R := 6360.0
const TOP_R := 6460.0
const SKY_SHADER := preload("shaders/sky_weather.gdshader")
const CLOUD_SHADER := preload("shaders/sky_clouds.gdshader")
const FILTER_SHADER := preload("shaders/sky_cloud_filter.gdshader")
const VIEW_SHADER := preload("shaders/sky_view.gdshader")
const TRANSMITTANCE_SHADER := preload("shaders/sky_transmittance.gdshader")
const SCATTER_SHADER := preload("shaders/sky_scatter.gdshader")
const COVER_SHADER := preload("shaders/weather_cover.gdshader")
## 自动换天气时，下一种可能是什么。写几次就有几倍的机会
const NEXT := {
	Weather.CLEAR: [Weather.CLOUDY, Weather.CLOUDY, Weather.CLOUDY, Weather.FOG],
	Weather.CLOUDY: [Weather.CLEAR, Weather.OVERCAST],
	Weather.OVERCAST: [Weather.CLOUDY, Weather.RAIN, Weather.RAIN],
	Weather.RAIN: [Weather.OVERCAST, Weather.CLOUDY, Weather.STORM],
	Weather.STORM: [Weather.RAIN],
	Weather.SNOW: [Weather.OVERCAST, Weather.CLOUDY],
	Weather.FOG: [Weather.CLEAR, Weather.CLOUDY],
	Weather.CUSTOM: [Weather.CLEAR],
}
## 各种天气在春、夏、秋、冬出现的机会，在 NEXT 的几个候选之间按它挑选。
const CHANCES := {
	Weather.CLEAR: [1.0, 1.3, 1.5, 0.9],
	Weather.CLOUDY: [1.0, 1.0, 1.0, 1.0],
	Weather.OVERCAST: [1.1, 0.7, 0.8, 1.4],
	Weather.RAIN: [1.4, 1.0, 0.8, 1.0],
	Weather.STORM: [0.6, 2.2, 0.3, 0.1],
	Weather.SNOW: [1.0, 1.0, 1.0, 1.0],
	Weather.FOG: [1.0, 0.3, 1.8, 1.2],
}
const Precipitation := preload("precipitation.gd")
const Lightning := preload("lightning.gd")
const Probe := preload("ground_probe.gd")
const FogColor := preload("fog_color.gd")
const NOISE := preload("textures/sky_noise.png")
const MOON := preload("textures/moon.jpg")
const VOLUME := preload("textures/cloud_noise.png")

@export_group("时间")
## 时刻（小时）。0 和 24 是午夜，12 是正午。
@export_range(0.0, 24.0, 0.01, "suffix:时") var time_of_day := 10.0: set = _set_time
## 游戏里的一天等于现实中的几分钟。0 = 时间不走。
@export_range(0.0, 120.0, 0.1, "or_greater", "suffix:分钟") var day_length := 0.0
## 一年中的第几天，决定白天的长短、太阳的高度、气温，以及草木的四季：80 春分，172 夏至，266 秋分，355 冬至。
@export_range(1.0, 365.0, 0.1) var day_of_year := 140.0: set = _set_day_of_year
## 一个季节有几个游戏日，日期跟着时间自己往前走。0 = 日期不变。要先让 Day Length 大于 0。
@export_range(0.0, 91.0, 0.1, "or_greater", "suffix:天") var season_days := 0.0
## 纬度：0 赤道，35 温带，67 以上有极昼极夜。
@export_range(-90.0, 90.0, 0.5, "degrees") var latitude := 35.0: set = _set_latitude
## 把东南西北整体转一个角度，让太阳从你想要的方向升起。默认 -Z 是北，+X 是东。
@export_range(-180.0, 180.0, 1.0, "degrees") var north := 0.0: set = _set_north
## 月相：0 新月，0.25 上弦月，0.5 满月，0.75 下弦月。时间流逝时会自己变化。
@export_range(0.0, 1.0, 0.01) var moon_phase := 0.45: set = _set_moon_phase

@export_group("天气")
## 当前天气。改成另一种时，用 Transition Time 秒平滑过渡。
@export_enum("晴", "多云", "阴", "雨", "雷暴", "雪", "雾", "自定义") var weather: int = Weather.CLEAR: set = _set_weather
## 每隔几分钟自动换一种天气，0 = 不自动换。按常理衔接：晴、多云、阴、雨、雷暴逐级变化。
## 春天雨多，夏天多雷暴，秋天多晴天和雾，天冷时雨会变成雪。
@export_range(0.0, 60.0, 0.1, "or_greater", "suffix:分钟") var auto_change := 0.0
## 天气过渡的时间。
@export_range(0.0, 120.0, 0.5, "suffix:s") var transition_time := 12.0
## 风吹向的方向（度，绕 Y 轴；0 = +X 方向）。与草地插件的约定相同。
@export_range(0.0, 360.0, 1.0, "degrees") var wind_direction := 35.0
## 云从太阳前面飘过时，阳光变暗多少。0 = 不变暗。
@export_range(0.0, 1.0, 0.01) var cloud_shadow := 0.6
## 地面打湿、变干、积雪、化雪的快慢。1 时，大雨约 25 秒湿透，雪约 1 分钟盖住地面。
@export_range(0.0, 20.0, 0.1, "or_greater") var surface_speed := 1.0
## 气温由纬度、季节、昼夜和天气算出，这里整体加减几度。下雪时气温总会降到零下。
@export_range(-40.0, 40.0, 0.5, "suffix:℃") var temperature_offset := 0.0

@export_group("雨雪")
## 雨丝和雪花的数量倍率。
@export_range(0.0, 1.0, 0.01) var precipitation := 1.0
## 雨雪落到地面、屋顶和水面就消失，屋檐下不下雨，地上溅起水花。依靠碰撞体检测。
@export var collide := true
## 进入场景后，提前把雨、雪、闪电分几帧准备好，第一次下雨时不会卡一下。用不到雨雪的场景可以关掉，省约 2 MB 显存。
@export var prepare_effects := true
@export_flags_3d_physics var collide_layers := 1
## 闪电的亮度。对闪光敏感的玩家，应当能在设置里调低它。
@export_range(0.0, 2.0, 0.01) var lightning_brightness := 1.0

@export_group("画面")
@export var quality := Quality.MEDIUM: set = _set_quality
## 云和天空的画法。
@export_enum("写实", "卡通") var style: int = Style.REALISTIC
## 太阳光的强度倍率。
@export_range(0.0, 3.0, 0.01) var sun_energy := 1.0
## 夜晚的亮度：月光、星空和夜空一起变。
@export_range(0.0, 4.0, 0.01) var night_brightness := 1.0
@export_range(0.5, 6.0, 0.1) var sun_size := 1.6
@export_range(0.5, 8.0, 0.1) var moon_size := 3.0
## 雨后有太阳时出现彩虹。
@export_range(0.0, 2.0, 0.01) var rainbow := 1.0
## 自动创建的太阳光，阴影画到多远（米）。越近越清晰、越省；场景很大时可以加大。
@export_range(10.0, 400.0, 1.0, "or_greater", "suffix:m") var shadow_distance := 45.0: set = _set_shadow_distance
## 太阳阴影贴图的边长。越大影子边缘越锐利，树多的地方越费。自动 = 低、中画质 2048，高画质 4096。
## 整个游戏共用一张，运行时会盖过项目设置里的大小，离开场景时还原。
@export_enum("自动:0", "1024:1024", "2048:2048", "4096:4096", "8192:8192", "沿用项目设置:-1") var shadow_map_size := 0: set = _set_shadow_map_size

@export_group("关联")
## 用场景里已有的方向光当太阳和月亮。留空则自动创建一盏。
@export var sun_light: DirectionalLight3D: set = _set_sun_light
## 用场景里已有的 WorldEnvironment。只会改动它的天空、环境光和雾，其它设置保持不变。留空则自动创建。
@export var world_environment: WorldEnvironment: set = _set_world_environment

@export_group("编辑器")
## 在编辑器里让云飘动。关掉后只在改动参数时更新，编辑器更省电。
@export var preview_in_editor := true
@export_tool_button("立即刷新天空", "Reload") var _refresh_button: Callable = refresh

## 当前的天气参数（过渡途中是中间状态）。只读。
var state := WeatherPreset.new()
## 地面有多湿（0–1）。雨停后慢慢变干。可以直接改。
var wetness := 0.0
## 积水的多少（0–1），比 wetness 变化得慢。
var puddles := 0.0
## 积雪的厚度（0–1）。
var snow_cover := 0.0
## 此刻的气温（℃）。只读。零下时积雪不化，河流插件的河面会结冰。
var temperature := 18.0

var _from := WeatherPreset.new()
var _to: WeatherPreset
var _progress := 1.0
var _seconds := 12.0
var _light: DirectionalLight3D
var _world: WorldEnvironment
var _sky: Sky
var _sky_mat: ShaderMaterial
var _cloud_mat: ShaderMaterial
var _filter_mat: ShaderMaterial
var _view_mat: ShaderMaterial
var _air_mats: Array[ShaderMaterial] = []
var _transmittance: DrawableTexture2D
var _scatter: DrawableTexture2D
var _view: DrawableTexture2D
var _maps: Array[DrawableTexture2D] = []    # 当前、上一轮、正在画
var _raw: DrawableTexture2D                 # 刚画出来、还带着颗粒的云图
var _map_travel: Array[Vector2] = [Vector2.ZERO, Vector2.ZERO, Vector2.ZERO]
var _shape: ImageTexture3D
var _blank: ImageTexture
var _tile := 0
var _debt := 0.0
var _ahead := {}                            # 为读档提前画的云图，是按这些参数画的
var _ahead_done := false
var _ahead_age := 0.0
var _travel := Vector2.ZERO                 # 云随风走过的距离（千米）
var _evolve := 0.0
var _seed := 0
var _data := PackedFloat32Array()
var _data_tex: ImageTexture
var _sun_dir := Vector3.UP
var _season := -1
var _moon_dir := Vector3.DOWN
var _view_sun := Vector3.ZERO               # 天空表上次更新时的太阳方向
var _view_haze := -1.0
var _clock := 0.0
var _idle := 0.0
var _until_change := 0.0                    # 还有几分钟自动换天气
var _bow := 0.0                             # 彩虹此刻的浓淡
var _can_draw := false
var _compat := false                        # Compatibility 渲染器
var _own_fog := false                       # 雾的颜色由脚本算，见 fog_color.gd
var _drops: Precipitation
var _prepared := 0                         # 雨雪和闪电已经准备到第几步
var _shadow_map := 0                       # 正在用的阴影贴图边长，0 = 项目设置
var _bolt: Lightning
var _next_strike := 4.0
var _thunder := PackedVector2Array()        # (还有几秒传到, 距离)
var _gust := 1.0
var _sun_seen := 1.0                        # 太阳没有被云挡住的比例
var _sun_target := 1.0
var _sun_check := 0.0
var _voxels := PackedByteArray()
var _patches := PackedByteArray()
var _told := {}
var _listeners := 0
var _cover: ShaderMaterial                  # 蒙在 weather_surface 组的物体上的雨水和积雪
var _covering := false
var _cover_check := 0.0
var _heat := {}                             # 热力图，见 HeatField3D
var _movers := {}                           # 会动的物体上的积雪：MeshInstance3D -> {turn, cap, amount, sent}
var _caps := {}                             # 读档时带来的积雪：路径 -> [朝哪一面, 多少]


## 立刻重算整个天空，不等分帧更新。剧情里突然跳到另一个时间或天气时用。
func refresh() -> void:
	if not _can_draw:
		return
	_view_haze = -1.0
	_update_sun()
	_update_air()
	_update_light()
	var drawn := _ahead_fits()
	_drop_ahead()
	if drawn:
		_dress_sky()
		_show_map()
	else:
		_tile = 0
		_draw_tiles(STEPS)
	# 画面由前后两张云图混合而成，刚刷新时都用这一张，不必画两遍
	_map_travel[1] = _map_travel[0]
	_sky_mat.set_shader_parameter(&"cloud_before", _maps[0])
	_push_frame()     # 引擎马上要用这些数据重算天空反射
	# 天空反射、环境光、雾的颜色平时由引擎分十来帧慢慢重算。这里等不了：把材质摘下再装上，它就会在下一帧一次算完
	RenderingServer.sky_set_material(_sky.get_rid(), RID())
	RenderingServer.sky_set_material(_sky.get_rid(), _sky_mat.get_rid())


## 让天气在 seconds 秒内变成 preset。
func set_preset(preset: WeatherPreset, seconds := -1.0) -> void:
	_from.blend(state, state, 0.0)
	_to = preset
	_progress = 0.0
	_seconds = seconds if seconds >= 0.0 else transition_time
	if _seconds <= 0.0 or not is_node_ready():
		_progress = 1.0
		state.blend(_to, _to, 1.0)


## 立刻变成某种天气，不过渡；地面的干湿和积雪也直接到位。读档、切换场景时用。
func jump_to(w: Weather) -> void:
	weather = w
	set_preset(_load_weather(w), 0.0)
	wetness = 1.0 if state.rain > 0.0 else 0.0
	puddles = clampf(state.rain * 1.6, 0.0, 1.0)
	snow_cover = 1.0 if state.snow > 0.0 else 0.0
	refresh()
	temperature = _air_temperature()


## 各种天气的显示名称，顺序与 Weather 一致，方便做菜单。最后一项"自定义"不包含在内。
static func weather_names() -> PackedStringArray:
	return WEATHER_NAMES.slice(0, Weather.CUSTOM)


## 太阳的方向（从地面指向太阳）。
func get_sun_direction() -> Vector3:
	return _sun_dir


func get_moon_direction() -> Vector3:
	return _moon_dir


func is_night() -> bool:
	return _sun_dir.y < -0.05


## 现在的季节：0 初春（3 月 1 日），1 初夏，2 初秋，3 初冬，接近 4 时又到初春。2.5 就是秋天过了一半。
## 南半球相反；赤道附近一年到头都是夏天。
func get_season() -> float:
	if absf(latitude) < 15.0:
		return 1.3
	return fposmod((day_of_year - 60.0) / 365.0 * 4.0 + (0.0 if latitude >= 0.0 else 2.0), 4.0)


## 把日期换到某个季节，数值与 get_season() 相同。
func set_season(season: float) -> void:
	day_of_year = 60.0 + fposmod(season - (0.0 if latitude >= 0.0 else 2.0), 4.0) / 4.0 * 365.0


## 是不是冬天（南北半球相反）。
func is_winter() -> bool:
	return get_season() >= 3.0


## 这个时节的平均气温：热带常年炎热，纬度越高四季越分明。
func _season_temperature() -> float:
	var far := absf(latitude)
	var season := sin(TAU * (day_of_year - 110.0) / 365.0) * (1.0 if latitude >= 0.0 else -1.0)
	return 27.0 - far * 0.42 + far * 0.32 * season


## 气温应该是多少度：午后最热，黎明前最冷；晴天的昼夜温差更大。
func _air_temperature() -> float:
	var t := _season_temperature() + (2.0 + 3.5 * state.sunlight) * cos(TAU * (time_of_day - 15.0) / 24.0) - 3.0 * state.rain
	# 下雪说明来了一股冷空气，不管什么季节都降到零下
	return lerpf(t, minf(t, -4.0 - 4.0 * state.snow), smoothstep(0.0, 0.25, state.snow)) + temperature_offset


## 自动变化时，接下来是什么天气：按常理衔接，再看季节；够冷的话，雨就成了雪。
func _next_weather() -> Weather:
	var season := get_season()
	var next := Weather.CLEAR
	var total := 0.0
	for w: Weather in NEXT[weather]:
		var by: Array = CHANCES[w]
		# 数值是各季中间的，往前后两季平滑过渡
		var chance := lerpf(by[int(season + 3.5) % 4], by[int(season + 0.5) % 4], fposmod(season - 0.5, 1.0))
		total += chance
		if randf() * total < chance:
			next = w
	if next in [Weather.RAIN, Weather.STORM] and randf() < smoothstep(7.0, 3.0, _season_temperature() + temperature_offset):
		return Weather.SNOW
	return next


## 天有多亮（0–1）。没有自发光的烟、灰尘用它来调亮度。
func _daylight() -> float:
	return 0.03 + 0.97 * smoothstep(-6.0, 12.0, _sun_height()) * (0.4 + 0.6 * state.sunlight)


## 此刻的风（含阵风），单位米/秒。
func get_wind() -> Vector3:
	var d := Vector2.from_angle(deg_to_rad(wind_direction)) * (state.wind * _gust)
	return Vector3(d.x, 0.0, d.y)


## 立刻打一道闪。away 是距离（米），小于 0 时随机。
func strike_lightning(away := -1.0, visible_bolt := true) -> void:
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	if cam == null or _bolt == null:
		return
	if away < 0.0:
		away = lerpf(500.0, 3600.0, pow(randf(), 1.4))
	# 多数落在镜头看得见的方向
	var ahead := -cam.global_basis.z
	var angle := atan2(ahead.z, ahead.x) + (randf_range(-0.6, 0.6) if randf() < 0.7 else randf_range(-PI, PI))
	_bolt.strike(cam.global_position, Vector2.from_angle(angle), away, state.slab.x * 1000.0, visible_bolt, cam.far)
	_thunder.append(Vector2(away / 340.0, away))
	lightning_struck.emit(away, visible_bolt)


## 直接设定地面的干湿和积雪，不等它慢慢变化。
func set_surface(wet: float, snow := 0.0) -> void:
	wetness = clampf(wet, 0.0, 1.0)
	puddles = wetness
	snow_cover = clampf(snow, 0.0, 1.0)


## 交出会随时间变化的状态：时刻、日期、天气（正在过渡也算）、地面的干湿和积雪、云飘到了哪里。
## 场景里设好的东西不在内，例如画质、风格、一天有多长。
## 场景里有存档插件（WorldSave）时会自动用上，也可以放进你自己的存档。
func save_state() -> Dictionary:
	var caps := {}
	for mesh: Variant in _movers:
		if is_instance_valid(mesh) and mesh.is_inside_tree():
			caps[str(get_path_to(mesh))] = [_movers[mesh].cap, _movers[mesh].amount]
	var known := PRESETS.find(_to)      # 自带的天气记编号就够了，自定义的记下全部数值
	return {
		time = time_of_day, day = day_of_year, moon = moon_phase, wind_direction = wind_direction,
		weather = weather, to = known if known >= 0 else _to.get_values(), from = _from.get_values() if _progress < 1.0 else {},
		progress = _progress, seconds = _seconds, until_change = _until_change, next_strike = _next_strike,
		wetness = wetness, puddles = puddles, snow_cover = snow_cover, temperature = temperature, caps = caps,
		travel = _travel, evolve = _evolve, spot = _spot(), clock = _clock, bow = _bow, sun_seen = _sun_seen,
	}


## 快要读档时先调用它：把存档那一刻的云图提前画好，分成十几帧，眼前的画面不变。画好以前 is_building() 是 true。
## 接着调用 load_state()，那一帧直接换上，不会卡。不先调用也能读，只是要在那一帧里把整张云图画完。
func prepare_state(from: Dictionary) -> void:
	if not _can_draw or not is_inside_tree():
		return
	var ends := _saved_presets(from)
	var then := WeatherPreset.new()
	then.blend(ends[0], ends[1], from.get("progress", 1.0))
	var lights := _sun_and_moon(from.get("day", day_of_year), from.get("time", time_of_day), from.get("moon", moon_phase))
	var travel: Vector2 = from.get("travel", _travel)
	var plan := _plan(then, lights[0], lights[1], travel, from.get("evolve", _evolve), from.get("spot", _spot()))
	_ahead = plan
	_ahead_done = false
	_ahead_age = 0.0
	_map_travel[2] = travel
	_aim_clouds(plan)
	for i in STEPS:
		_draw_tile(i)
		if i % AHEAD == AHEAD - 1:
			await get_tree().process_frame      # 暂停的时候也有这个信号
			if not is_same(_ahead, plan):       # 半路上换了画质，或者离开了场景
				return
	_ahead_done = true


## 正在为读档提前画云图。
func is_building() -> bool:
	return not _ahead.is_empty() and not _ahead_done


## 恢复 save_state() 交出的状态，立刻到位，不过渡。
func load_state(from: Dictionary) -> void:
	time_of_day = from.get("time", time_of_day)
	day_of_year = from.get("day", day_of_year)
	moon_phase = from.get("moon", moon_phase)
	wind_direction = from.get("wind_direction", wind_direction)
	weather = from.get("weather", weather)
	var ends := _saved_presets(from)
	_from = ends[0]
	_to = ends[1]
	_progress = from.get("progress", 1.0)
	_seconds = maxf(from.get("seconds", transition_time), 0.01)
	state.blend(_from, _to, _progress)
	_until_change = from.get("until_change", _until_change)
	_next_strike = from.get("next_strike", _next_strike)
	wetness = from.get("wetness", 0.0)
	puddles = from.get("puddles", 0.0)
	snow_cover = from.get("snow_cover", 0.0)
	_travel = from.get("travel", _travel)
	_evolve = from.get("evolve", _evolve)
	_clock = from.get("clock", _clock)
	_bow = from.get("bow", 0.0)
	_sun_seen = from.get("sun_seen", 1.0)
	_sun_check = 0.0
	_thunder.clear()
	_update_sun()
	temperature = from.get("temperature", _air_temperature())
	_tell_listeners()
	_movers.clear()
	_caps = from.get("caps", {})
	_catch_up.call_deferred()


## 存档那一刻，天气正从哪一种变成哪一种。
func _saved_presets(from: Dictionary) -> Array[WeatherPreset]:
	var to: Variant = from.get("to", clampi(from.get("weather", weather), 0, PRESETS.size() - 1))
	return [WeatherPreset.make(from.get("from", {})), WeatherPreset.make(to) if to is Dictionary else PRESETS[to]]


## 读档的后半步：等镜头和物体都回到原位，再在这一帧画出来之前重画云，并把雪贴回物体上原来的那一面。
func _catch_up() -> void:
	refresh()
	if not ProjectSettings.get_setting("physics/3d/run_on_separate_thread", false):      # 开了这一项，就只有物理帧里能发射线
		_probe_ground(true)
	_cover_check = 0.0
	_process(0.0)      # 雨雪、灯光也立刻跟上。游戏暂停着的时候，_process 不会自己执行
	_caps = {}


func get_statistics() -> Dictionary:
	return {map = TIERS[quality].map, tile = _tile, sun = rad_to_deg(asin(_sun_dir.y)), light = _light.light_energy if _light else 0.0}


# ------------------------------------------------------------------ 生命周期

func _notification(what: int) -> void:
	match what:
		NOTIFICATION_READY:
			_can_draw = DisplayServer.get_name() != "headless"
			_compat = RenderingServer.get_current_rendering_method() == "gl_compatibility"
			_own_fog = RenderingServer.get_current_rendering_method() != "forward_plus"
			_data.resize(16 * 4)
			if _to == null:
				_to = _load_weather(weather as Weather)
			state.blend(_to, _to, 1.0)
			_build()
			temperature = _air_temperature()
			add_to_group(&"heat_listener")
			add_to_group(&"weather_source")
			add_to_group(&"saveable")
			set_process(true)
		NOTIFICATION_ENTER_TREE:
			_apply_shadow_map_size()
		NOTIFICATION_EXIT_TREE:
			_cover_surfaces(false)
			_use_shadow_map(0)
			_drop_ahead()
		NOTIFICATION_PREDELETE:
			_maps.clear()


func _get_configuration_warnings() -> PackedStringArray:
	var out: PackedStringArray = []
	var top := owner if owner else self
	for node in top.find_children("*", "WorldEnvironment", true, false):
		if node != world_environment and node != _world:
			out.append("场景里还有别的 WorldEnvironment（%s），同时只有一个能起作用。\n把它填到“关联 → World Environment”，或者删掉它。" % node.name)
			break
	for node in top.find_children("*", "DirectionalLight3D", true, false):
		if node != sun_light and node != _light and (node as Light3D).visible:
			out.append("场景里还有别的方向光（%s），地面会被两个太阳照亮。\n把它填到“关联 → Sun Light”，或者删掉它。" % node.name)
			break
	for node in top.find_children("*", "SkyWeather3D", true, false):
		if node != self:
			out.append("一个场景里只需要一个 SkyWeather3D。")
			break
	return out


func _process(delta: float) -> void:
	if Engine.is_editor_hint() and not preview_in_editor:
		_idle += delta
		if _idle < 0.4:
			return
		_idle = 0.0
		delta = 0.0
	_clock += delta
	if day_length > 0.0 and not Engine.is_editor_hint():
		var before := time_of_day
		var hours := delta * 24.0 / (day_length * 60.0)
		moon_phase = fposmod(moon_phase + hours / 24.0 / 29.53, 1.0)
		time_of_day = fposmod(time_of_day + hours, 24.0)
		if season_days > 0.0:
			day_of_year += hours / 24.0 * 91.25 / season_days
		if int(before) != int(time_of_day):
			hour_passed.emit(int(time_of_day))
	var season := int(get_season())
	if season != _season:
		if _season >= 0:
			season_changed.emit(season)
		_season = season
	if auto_change > 0.0 and not Engine.is_editor_hint():
		_until_change -= delta / 60.0
		if _until_change <= 0.0:
			weather = _next_weather()
	if _progress < 1.0:
		_progress = minf(_progress + delta / _seconds, 1.0)
		state.blend(_from, _to, _progress)
	# 高空的风比地面快得多
	_travel += Vector2.from_angle(deg_to_rad(wind_direction)) * (state.wind * 1.8 + 3.0) * delta * 0.001
	_evolve = fposmod(_evolve + delta * 0.0016, 1.0)
	# 阵风：几个互不成比例的周期叠加，不会听出规律
	_gust = 1.0 + state.gust * (0.32 * sin(_clock * 0.71) + 0.24 * sin(_clock * 1.63 + 1.3) + 0.16 * sin(_clock * 3.1 + 4.0))
	_update_sun()
	_update_surface(delta)
	_update_storm(delta)
	_update_sun_seen(delta)
	if _can_draw:
		_update_air()
		_update_clouds(delta)
		_push_frame()
		_drops.advance(delta, state.rain, state.snow, get_wind(), precipitation, TIERS[quality].drops, collide and not Engine.is_editor_hint(),
				Vector3(0.55, 0.66, 0.90) * (_bolt.level * _flash_power() * 0.5), TIERS[quality].sheets)
	_update_light()
	_tell_listeners()
	_update_cover(delta)
	if _can_draw:
		_prepare_effects()


## 每隔几帧准备一样，把建缓冲、编译着色器的开销摊开。
func _prepare_effects() -> void:
	const GAP := 6
	const PARTS := 6
	if not prepare_effects or _prepared > PARTS * GAP or Engine.is_editor_hint():
		return
	if _prepared % GAP == 0:
		@warning_ignore("integer_division")
		var part := _prepared / GAP
		if part < 4:
			_drops.prepare(part)
		elif part == 4 and not _bolt.is_active():
			_bolt.prepare()
		elif part == 5 and not _covering:
			_cover_surfaces(true)      # 这时又干又没有雪，蒙上也看不见；下一帧 _update_cover() 会摘掉
	_prepared += 1


func _physics_process(_delta: float) -> void:
	_probe_ground(false)


## 看看镜头周围的地面和屋顶有多高。all = false 时每次只看一小部分。
func _probe_ground(all: bool) -> void:
	if not collide or not _can_draw or _drops == null or (state.rain <= 0.0 and state.snow <= 0.0 and not _is_covered()) or Engine.is_editor_hint():
		return
	var cam := get_viewport().get_camera_3d()
	if cam:
		_drops.probe.update(get_world_3d().direct_space_state, cam.global_position, collide_layers, get_tree().get_nodes_in_group(&"water_surface"), all)


# ------------------------------------------------------------------ 搭建

func _build() -> void:
	_blank = ImageTexture.create_from_image(Image.create_empty(1, 1, false, Image.FORMAT_RGBA8))
	if _can_draw:
		_shape = _make_volume()
		_transmittance = _drawable(256, 64, DrawableTexture2D.DRAWABLE_FORMAT_RGBAH)
		_scatter = _drawable(32, 32, DrawableTexture2D.DRAWABLE_FORMAT_RGBAH)
		_view = _drawable(256, 256, DrawableTexture2D.DRAWABLE_FORMAT_RGBAH)
		_air_mats = [_material(TRANSMITTANCE_SHADER), _material(SCATTER_SHADER)]
		_view_mat = _material(VIEW_SHADER)
		_air_mats[1].set_shader_parameter(&"transmittance_lut", _transmittance)
		_view_mat.set_shader_parameter(&"transmittance_lut", _transmittance)
		_view_mat.set_shader_parameter(&"scatter_lut", _scatter)
		_cloud_mat = _material(CLOUD_SHADER)
		_filter_mat = _material(FILTER_SHADER)
		_cloud_mat.set_shader_parameter(&"shape_noise", _shape)
		_cloud_mat.set_shader_parameter(&"sky_noise", NOISE)
		_data_tex = ImageTexture.create_from_image(Image.create_from_data(16, 1, false, Image.FORMAT_RGBAF, _data.to_byte_array()))
	_sky_mat = _material(SKY_SHADER)
	_sky_mat.set_shader_parameter(&"frame_data", _data_tex)
	_sky_mat.set_shader_parameter(&"sky_lut", _view)
	_sky_mat.set_shader_parameter(&"sky_noise", NOISE)
	_sky_mat.set_shader_parameter(&"moon_map", MOON)
	_sky = Sky.new()
	_sky.sky_material = _sky_mat
	_sky.process_mode = Sky.PROCESS_MODE_INCREMENTAL
	_link_nodes()
	_drops = Precipitation.new()
	add_child(_drops, false, INTERNAL_MODE_BACK)
	_drops.share_sky(&"frame_data", _data_tex)
	_drops.share_sky(&"sky_lut", _view)
	_bolt = Lightning.new()
	add_child(_bolt, false, INTERNAL_MODE_BACK)
	_voxels = VOLUME.get_data()
	var small := NOISE.get_image()
	if small and not small.is_empty():
		small.decompress()
		small.resize(64, 64, Image.INTERPOLATE_BILINEAR)
		small.convert(Image.FORMAT_RGBA8)
		_patches = small.get_data()
	_build_maps()
	_update_sun()
	_update_light()
	refresh()


func _build_maps() -> void:
	_sky.radiance_size = TIERS[quality].radiance
	if not _can_draw:
		return
	var n: int = TIERS[quality].map
	_maps.clear()
	_raw = _drawable(n, n, DrawableTexture2D.DRAWABLE_FORMAT_RGBA8)
	for i in 3:
		_maps.append(_drawable(n, n, DrawableTexture2D.DRAWABLE_FORMAT_RGBA8, true))
	_cloud_mat.set_shader_parameter(&"map_size", float(n))
	_cloud_mat.set_shader_parameter(&"steps", TIERS[quality].steps)
	_cloud_mat.set_shader_parameter(&"light_steps", TIERS[quality].light)
	_drop_ahead()
	_tile = 0


func _link_nodes() -> void:
	if _sky == null:
		return
	if sun_light:
		if _light and _light != sun_light and _light.get_parent() == self:
			_light.queue_free()
		_light = sun_light
	elif _light == null or _light.get_parent() != self:
		_light = DirectionalLight3D.new()
		_light.shadow_enabled = true
		_light.shadow_blur = 1.2
		# 两级阴影比四级省将近一半，配合较短的距离，近处一样清晰
		_light.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
		_light.directional_shadow_split_1 = 0.22
		_light.directional_shadow_max_distance = shadow_distance
		_light.directional_shadow_blend_splits = true
		add_child(_light, false, INTERNAL_MODE_BACK)
	# 天空由着色器自己画，灯光不参与，亮度变化时才不会触发反射重算
	_light.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY
	# 方向每帧都由这里直接给，再插值的话，跳时间、打闪的那一刻影子会先从旧方向扫过来
	_light.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	if world_environment:
		if _world and _world != world_environment and _world.get_parent() == self:
			_world.queue_free()
		_world = world_environment
		if _world.environment == null:
			_world.environment = Environment.new()
	elif _world == null or _world.get_parent() != self:
		_world = WorldEnvironment.new()
		var env := Environment.new()
		env.tonemap_mode = Environment.TONE_MAPPER_AGX
		env.tonemap_agx_contrast = 1.45
		env.tonemap_exposure = 0.92
		env.adjustment_enabled = true
		env.adjustment_saturation = 1.22
		env.glow_enabled = true
		env.glow_intensity = 0.30
		env.glow_strength = 0.85
		env.glow_hdr_threshold = 1.5
		_world.environment = env
		add_child(_world, false, INTERNAL_MODE_BACK)
	var e := _world.environment
	e.background_mode = Environment.BG_SKY
	e.sky = _sky
	e.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	e.ambient_light_sky_contribution = 1.0 - FILL_SHARE     # 等于 1 时，引擎会忽略环境光的颜色和强度
	e.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	e.fog_enabled = true
	e.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	e.fog_aerial_perspective = 0.0 if _own_fog else 1.0     # 1 = 雾的颜色取自天空
	e.fog_sky_affect = 0.0
	e.fog_sun_scatter = 0.0


func _material(shader: Shader) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = shader
	return m


func _drawable(w: int, h: int, format: DrawableTexture2D.DrawableFormat, mipmaps := false) -> DrawableTexture2D:
	var t := DrawableTexture2D.new()
	t.setup(w, h, format, Color(0, 0, 0, 1), mipmaps)
	return t


## 噪声存成一张平铺的图片，载入时拼成三维贴图；处理器上算云影也用同一份数据。
func _make_volume() -> ImageTexture3D:
	var atlas: Image = VOLUME
	var slices: Array[Image] = []
	for i in 64:
		@warning_ignore("integer_division")
		slices.append(atlas.get_region(Rect2i((i % 8) * 128, (i / 8) * 128, 128, 128)))
	var t := ImageTexture3D.new()
	t.create(slices[0].get_format(), 128, 128, 64, false, slices)
	return t


# ------------------------------------------------------------------ 太阳与月亮

## 天球上的方向：赤纬 dec、时角 h（弧度，正午为 0，下午为正）。
func _celestial(dec: float, h: float) -> Vector3:
	var lat := deg_to_rad(latitude)
	var east := -cos(dec) * sin(h)
	var up := sin(lat) * sin(dec) + cos(lat) * cos(dec) * cos(h)
	var to_north := cos(lat) * sin(dec) - sin(lat) * cos(dec) * cos(h)
	return Vector3(east, up, -to_north).rotated(Vector3.UP, deg_to_rad(-north))


func _update_sun() -> void:
	var both := _sun_and_moon(day_of_year, time_of_day, moon_phase)
	_sun_dir = both[0]
	_moon_dir = both[1]


## 某一天、某个时刻，太阳和月亮的方向。
func _sun_and_moon(day: float, time: float, moon: float) -> PackedVector3Array:
	var tilt := deg_to_rad(23.44) * sin(TAU * (day - 81.0) / 365.0)
	var h := (time - 12.0) / 24.0 * TAU
	# 月亮每天比太阳晚一点升起，满月时正好与太阳相对，所以整夜可见
	var age := moon * TAU
	return [_celestial(tilt, h), _celestial(tilt * cos(age) + deg_to_rad(5.0) * sin(age), h - age)]


## 从离地 h 千米处看向 dir，阳光穿过大气后剩下的比例。
func _transmit(h: float, up: float, haze: float) -> Vector3:
	var r := GROUND_R + h
	# 低于地平线的太阳按擦过地面计算，变暗交给调用者
	var horizon := -sqrt(maxf(1.0 - (GROUND_R / r) * (GROUND_R / r), 0.0))
	var mu := maxf(up, horizon + 1e-4)
	var length := -r * mu + sqrt(maxf(r * r * (mu * mu - 1.0) + TOP_R * TOP_R, 0.0))
	var depth := Vector3.ZERO
	var last := 0.0
	for i in 16:
		var x := (i + 1.0) / 16.0
		var t := length * x * x
		var dt := t - last
		var at := last + dt * 0.5
		last = t
		var alt := sqrt(r * r + at * at + 2.0 * r * mu * at) - GROUND_R
		depth += (RAYLEIGH * exp(-alt / 8.0) + Vector3.ONE * (MIE_EXTINCTION * haze * exp(-alt / 1.2)) + OZONE * maxf(1.0 - absf(alt - 25.0) / 15.0, 0.0)) * dt
	return Vector3(exp(-depth.x), exp(-depth.y), exp(-depth.z))


## 月光的强弱：满月最亮，新月没有。
func _moon_power() -> float:
	return MOON_POWER * night_brightness * pow(0.5 - 0.5 * cos(moon_phase * TAU), 0.8)


## 太阳高出地平线多少度。
func _sun_height() -> float:
	return rad_to_deg(asin(clampf(_sun_dir.y, -1.0, 1.0)))


## 夜里又没有月光的时候，把阴云提亮一些。
func _dark_boost() -> float:
	return 1.8 * smoothstep(-3.0, -10.0, _sun_height()) * (1.0 - state.sunlight) * night_brightness


## 眼睛的适应：阴雨天按预设提亮，黄昏和黎明时天光迅速变暗，也跟着提亮一些，免得日落后突然漆黑一片。
func _exposure() -> float:
	var low := _sun_height()
	var dusk := smoothstep(3.0, -3.0, low) * (1.0 - smoothstep(-5.0, -10.0, low))
	# 太阳刚下去、月亮还没升高的时候，云层下面最暗
	var gloom := (1.0 - state.sunlight) * smoothstep(-0.5, -3.5, low) * (1.0 - smoothstep(-5.0, -8.5, low))
	return state.brightness * (1.0 + 2.2 * dusk + _dark_boost()) * (1.0 + 1.1 * gloom)


## 补光的颜色和亮度（线性）。
func _fill_light() -> Vector3:
	var low := _sun_height()
	var night := smoothstep(1.0, -7.0, low)
	var amount := lerpf(_along(FILL_CLEAR, low), _along(FILL_CLOUDY, low), 1.0 - state.sunlight) * lerpf(1.0, night_brightness, night)
	return Vector3(0.96, 1.0, 1.08).lerp(Vector3(0.70, 1.0, 1.50), night * (0.55 + 0.45 * state.sunlight)) * amount


static func _along(points: PackedVector2Array, x: float) -> float:
	for i in range(1, points.size()):
		if x < points[i].x:
			return lerpf(points[i - 1].y, points[i].y, smoothstep(points[i - 1].x, points[i].x, x))
	return points[-1].y


## 贴着地平线的阳光只剩下红光。眼睛会部分抵消这种偏色，完全照物理算反而红得不真实。
func _soften(c: Vector3) -> Vector3:
	var gray := c.dot(Vector3(0.45, 0.40, 0.15))
	return c.lerp(Vector3(gray * 1.05, gray * 0.90, gray * 0.80), 0.34 * smoothstep(0.16, -0.01, _sun_dir.y))


func _update_light() -> void:
	if _light == null:
		return
	var day := _soften(_transmit(0.2, _sun_dir.y, state.haze)) * (SUN_POWER * sun_energy * smoothstep(-0.012, 0.022, _sun_dir.y))
	var night := _transmit(0.2, _moon_dir.y, state.haze) * MOON_TINT * (_moon_power() * smoothstep(0.0, 0.10, _moon_dir.y) * smoothstep(-0.03, -0.13, _sun_dir.y))
	var by_moon := _sun_dir.y < -0.012
	var color := night if by_moon else day
	var peak := maxf(maxf(color.x, color.y), maxf(color.z, 1e-5))
	var dir := _moon_dir if by_moon else _sun_dir
	if dir.y > -0.02:
		_light.global_basis = Basis.looking_at(-dir, Vector3.UP if absf(dir.y) < 0.99 else Vector3.RIGHT)
	_light.light_color = Color(color.x / peak, color.y / peak, color.z / peak).linear_to_srgb()
	# 月光不随黄昏的提亮变化，否则月亮刚升起时反而比深夜更亮
	var gain := MOON_ON_GROUND * state.brightness * (1.0 + _dark_boost()) if by_moon else _exposure()
	_light.light_energy = peak * state.sunlight * gain * lerpf(1.0, _sun_seen, cloud_shadow)
	if style == Style.TOON:
		_light.light_energy *= 0.72     # 卡通材质没有高光和细节，同样的阳光会显得过曝
	if _compat:
		# 兼容渲染器把带阴影的灯光换算成屏幕颜色之后才叠加上去，会比另外两种渲染器亮得多，这里按比例减弱
		_light.light_energy *= lerpf(0.30, 0.50, smoothstep(0.0, 0.6, state.sunlight)) * (1.05 if by_moon else 1.0)
	_light.light_specular = state.sunlight * _sun_seen
	# 闪电借用同一盏灯：雷雨天的阳光本来就几乎看不见，不必为几帧闪光再多一套阴影
	var flash := _bolt.level * _flash_power() if _bolt else 0.0
	if flash > _light.light_energy and _bolt.direction.y > 0.02:
		_light.global_basis = Basis.looking_at(-_bolt.direction, Vector3.UP if absf(_bolt.direction.y) < 0.99 else Vector3.RIGHT)
		_light.light_color = Color(0.74, 0.83, 1.0)
		_light.light_energy = flash
	_light.visible = _light.light_energy > 0.0005
	_light.shadow_opacity = lerpf(0.55, 1.0, smoothstep(0.1, 0.6, state.sunlight))
	var env := _world.environment
	var fill := _fill_light() + Vector3(0.62, 0.74, 1.0) * (flash * 0.3)
	if _world != world_environment:
		env.adjustment_saturation = lerpf(1.22, 0.86, smoothstep(1.0, -9.0, _sun_height()))     # 人眼在暗处看不出多少颜色
	var top := maxf(maxf(fill.x, fill.y), maxf(fill.z, 1e-5))
	env.ambient_light_color = Color(fill.x / top, fill.y / top, fill.z / top).linear_to_srgb()
	env.ambient_light_energy = top / FILL_SHARE
	var density := state.fog * 0.001
	if not is_equal_approx(env.fog_density, density):
		env.fog_density = density


# ------------------------------------------------------------------ 大气

func _update_air() -> void:
	var rect := Rect2i(0, 0, 256, 64)
	if absf(state.haze - _view_haze) > 0.02:
		_view_haze = state.haze
		for m in _air_mats:
			m.set_shader_parameter(&"haze", state.haze)
		_view_mat.set_shader_parameter(&"haze", state.haze)
		_transmittance.blit_rect(rect, _blank, Color.WHITE, 0, _air_mats[0])
		_scatter.blit_rect(Rect2i(0, 0, 32, 32), _blank, Color.WHITE, 0, _air_mats[1])
		_view_sun = Vector3.ZERO
	if _view_sun.dot(_sun_dir) < 0.9999995:     # 移动超过 0.06 度
		_view_sun = _sun_dir
		_view_mat.set_shader_parameter(&"sun_direction", _sun_dir)
		_view_mat.set_shader_parameter(&"moon_direction", _moon_dir)
		_view_mat.set_shader_parameter(&"sun_light", Vector3.ONE * (SUN_POWER * PI * sun_energy))
		_view_mat.set_shader_parameter(&"moon_light", MOON_TINT * (_moon_power() * PI))
		_view_mat.set_shader_parameter(&"moon_leads", _sun_dir.y < -0.11)
		_view.blit_rect(Rect2i(0, 0, 256, 256), _blank, Color.WHITE, 0, _view_mat)


# ------------------------------------------------------------------ 云

func _update_clouds(delta: float) -> void:
	if _ahead:      # 正在画的那一轮先停下，眼前还是原来那两张
		if _ahead_done:
			_ahead_age += delta
		if _ahead_age < 1.0:
			return
		_drop_ahead()      # 画好一秒了，也没有来读档
	# 按时间分配，帧率高低都是大约 CYCLE 秒一轮
	_debt = minf(_debt + delta / CYCLE * STEPS, STEPS)
	var n := int(_debt)
	_debt -= n
	_draw_tiles(n)


func _draw_tiles(count: int) -> void:
	for i in count:
		if _tile == 0:
			_begin_cycle()
		_draw_tile(_tile)
		_tile += 1
		if _tile == STEPS:
			_show_map()


## 画一轮云图里的第几块。前面是一块一块的云，最后几条把采样的颗粒抹平。
func _draw_tile(i: int) -> void:
	@warning_ignore("integer_division")
	var size: int = TIERS[quality].map / TILES
	if i < TILES * TILES:
		@warning_ignore("integer_division")
		_raw.blit_rect(Rect2i((i % TILES) * size, (i / TILES) * size, size, size), _blank, Color.WHITE, 0, _cloud_mat)
	else:
		_maps[2].blit_rect(Rect2i(0, (i - TILES * TILES) * size, size * TILES, size), _raw, Color.WHITE, 0, _filter_mat)
	if i == STEPS - 1:
		_maps[2].generate_mipmaps()


## 一轮画完，换上新的云图，原来的那张当“上一轮”。
func _show_map() -> void:
	_tile = 0
	_maps = [_maps[2], _maps[0], _maps[1]]
	_map_travel = [_map_travel[2], _map_travel[0], _map_travel[1]]
	# 换上新云图的同时，引擎会顺便刷新天空反射
	_sky_mat.set_shader_parameter(&"cloud_now", _maps[0])
	_sky_mat.set_shader_parameter(&"cloud_before", _maps[1])
	_drops.share_sky(&"cloud_now", _maps[0])


func _begin_cycle() -> void:
	_map_travel[2] = _travel
	_aim_clouds(_plan(state, _sun_dir, _moon_dir, _travel, _evolve, _spot()))
	_dress_sky()


## 云图是围着镜头画的，这是镜头的位置（千米）。
func _spot() -> Vector2:
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	return Vector2(cam.global_position.x, cam.global_position.z) * 0.001 if cam else Vector2.ZERO


## 画一轮云图要用的参数，名字和着色器里的一样。
func _plan(weather_then: WeatherPreset, sun: Vector3, moon: Vector3, travel: Vector2, evolve: float, spot: Vector2) -> Dictionary:
	var out := {drift = spot - travel, evolve = evolve, light_direction = sun if sun.y > -0.09 else moon}
	for id: String in ["cover", "patchiness", "tower", "wisps", "thickness", "slab"]:
		out[id] = weather_then.get(id)
	return out


## 一轮云图用同一组参数画完，块与块之间才没有接缝。
func _aim_clouds(plan: Dictionary) -> void:
	_seed = (_seed + 1) % 64
	_cloud_mat.set_shader_parameter(&"jitter_seed", float(_seed))
	for id: String in plan:
		_cloud_mat.set_shader_parameter(id, plan[id])


## 天空着色器里跟着天气变、但不用每帧更新的参数。
func _dress_sky() -> void:
	_sky_mat.set_shader_parameter(&"slab", state.slab)
	_sky_mat.set_shader_parameter(&"cirrus", state.cirrus)
	_sky_mat.set_shader_parameter(&"sun_size", sun_size)
	_sky_mat.set_shader_parameter(&"moon_size", moon_size)
	_sky_mat.set_shader_parameter(&"mist", state.fog * 0.06)
	_sky_mat.set_shader_parameter(&"look", style)


## 提前画好的云图，现在是不是正好用得上。镜头差几十米看不出来，下一轮就会对准。
func _ahead_fits() -> bool:
	if _ahead.is_empty() or is_building():
		return false
	var want := _plan(state, _sun_dir, _moon_dir, _travel, _evolve, _spot())
	var off: Vector2 = want.drift - _ahead.drift
	want.drift = _ahead.drift
	return want == _ahead and off.length() < 0.1


## 不用提前画的那张了。平常的那一轮只画了一半，草稿又被盖掉了，要从头画。
func _drop_ahead() -> void:
	if _ahead:
		_ahead = {}
		_tile = 0


func _put(slot: int, a: float, b: float, c: float, d: float) -> void:
	var i := slot * 4
	_data[i] = a
	_data[i + 1] = b
	_data[i + 2] = c
	_data[i + 3] = d


## 每帧都变的数据，见 sky_weather.gdshader。
func _push_frame() -> void:
	var dusk := smoothstep(-0.02, -0.22, _sun_dir.y)      # 0 白天，1 夜晚
	var now := _travel - _map_travel[0]
	var before := _travel - _map_travel[1]
	_put(0, now.x, now.y, float(_tile) / STEPS, fposmod(_clock, 3600.0))
	_put(1, before.x, before.y, dusk * night_brightness, 1.0)
	_put(2, _sun_dir.x, _sun_dir.y, _sun_dir.z, 60.0 * smoothstep(-0.03, 0.0, _sun_dir.y))
	_put(3, _moon_dir.x, _moon_dir.y, _moon_dir.z, lerpf(0.55, 1.1, dusk) * night_brightness)
	# 云比地面高，日落后还能照到一会儿太阳
	var by_moon := _sun_dir.y <= -0.09
	var key := _moon_dir if by_moon else _sun_dir
	var c := _transmit(state.slab.x + 0.6, key.y, state.haze)
	if by_moon:
		c *= MOON_TINT * (_moon_power() * PI * smoothstep(0.0, 0.10, _moon_dir.y) * smoothstep(-0.09, -0.16, _sun_dir.y))
	else:
		c = _soften(c) * (SUN_POWER * PI * sun_energy * smoothstep(-0.055, -0.005, _sun_dir.y))
	_put(4, c.x, c.y, c.z, 1.0 if by_moon else 0.0)
	if _own_fog:
		_color_fog(c, key)
	# 星空绕天极旋转
	var pole := _celestial(PI * 0.5, 0.0)
	var q := Quaternion(pole, (time_of_day / 24.0 + day_of_year / 365.25) * TAU) * Quaternion(Vector3.UP, pole)
	q = q.inverse()
	_put(5, q.x, q.y, q.z, q.w)
	_put(6, _bolt.direction.x, _bolt.direction.y, _bolt.direction.z, _bolt.level * _flash_power())
	_put(7, _exposure(), _bow, 0.0, 0.0)
	_data_tex.update(Image.create_from_data(16, 1, false, Image.FORMAT_RGBAF, _data.to_byte_array()))


func _color_fog(key: Vector3, key_dir: Vector3) -> void:
	var cam := get_viewport().get_camera_3d()
	var look := -cam.global_basis.z if cam else Vector3.FORWARD
	look = Vector3(look.x, 0.06, look.z).normalized()
	var fog := FogColor.color_at(look, _sun_dir, Vector3.ONE * (SUN_POWER * PI * sun_energy), _moon_dir, MOON_TINT * (_moon_power() * PI), key, key_dir, state)
	fog = fog * _exposure() + Vector3(0.62, 0.72, 1.0) * (_bolt.level * _flash_power() * 0.05)
	var top := maxf(maxf(fog.x, fog.y), maxf(fog.z, 1e-5))
	_world.environment.fog_light_color = Color(fog.x / top, fog.y / top, fog.z / top).linear_to_srgb()
	_world.environment.fog_light_energy = top


# ------------------------------------------------------------------ 雷电、地面、云影

func _flash_power() -> float:
	return 2.6 * lightning_brightness / (1.0 + pow(_bolt.distance / 1600.0, 2.0))


func _update_storm(delta: float) -> void:
	_bolt.advance(delta)
	if state.lightning > 0.0 and not Engine.is_editor_hint():
		_next_strike -= delta * state.lightning / 60.0
		if _next_strike <= 0.0:
			_next_strike = -log(maxf(randf(), 1e-4))
			strike_lightning(-1.0, randf() < 0.45)
	for i in range(_thunder.size() - 1, -1, -1):
		var t := _thunder[i]
		t.x -= delta
		if t.x <= 0.0:
			_thunder.remove_at(i)
			thundered.emit(t.y)
		else:
			_thunder[i] = t


func _update_surface(delta: float) -> void:
	# 彩虹：空气里还有水汽，太阳已经出来，而且不能太高
	var bow := rainbow * smoothstep(0.15, 0.6, puddles) * (1.0 - smoothstep(0.05, 0.4, state.rain)) * smoothstep(0.3, 0.8, state.sunlight) * smoothstep(0.02, 0.12, _sun_dir.y) * smoothstep(0.66, 0.5, _sun_dir.y)
	_bow = lerpf(_bow, bow * _sun_seen, 1.0 - exp(-delta * 0.4))
	var k := delta * surface_speed
	var drying := 0.25 + 0.75 * state.sunlight * maxf(_sun_dir.y, 0.0)
	temperature = lerpf(temperature, _air_temperature(), 1.0 - exp(-k / 14.0))
	if state.rain > 0.0:
		wetness = minf(wetness + k * (0.01 + state.rain) / 25.0, 1.0)
		puddles = minf(puddles + k * state.rain / 45.0, 1.0)
		snow_cover = maxf(snow_cover - k * state.rain / 30.0, 0.0)
	else:
		puddles = maxf(puddles - k * drying / 90.0, 0.0)
		if snow_cover <= 0.0:
			wetness = maxf(wetness - k * drying / 60.0, 0.0)
	if state.snow > 0.0:
		snow_cover = minf(snow_cover + k * state.snow / 60.0, 1.0)
	elif snow_cover > 0.0:
		var melting := k * (0.2 + drying) / 100.0 * smoothstep(-2.0, 3.0, temperature)      # 零下时雪不化
		snow_cover = maxf(snow_cover - melting, 0.0)
		wetness = minf(wetness + melting * 2.0, 1.0)      # 雪化成水


## 沿着阳光的方向穿过云层，估算太阳被挡住了多少。每秒只算几次，再慢慢过渡。
func _update_sun_seen(delta: float) -> void:
	_sun_check -= delta
	if _sun_check <= 0.0:
		_sun_check = 0.15
		var key := _sun_dir if _sun_dir.y > -0.012 else _moon_dir
		var depth := 0.0
		if key.y > 0.03 and cloud_shadow > 0.0:
			var side := Vector2(key.x, key.z) / key.y
			var dh := (state.slab.y - state.slab.x) / 8.0
			for i in 8:
				var h := state.slab.x + (i + 0.5) * dh
				depth += _cloud_density(side * h - _travel, h) * dh
			depth *= state.thickness / maxf(key.y, 0.25)
		_sun_target = exp(-depth * 0.35)
	_sun_seen = lerpf(_sun_seen, _sun_target, 1.0 - exp(-delta * 0.9))


## 与 sky_cloud_shape.gdshaderinc 里的 cloud_density 相同，省去边缘细节。
func _cloud_density(q: Vector2, h: float) -> float:
	var hf := (h - state.slab.x) / (state.slab.y - state.slab.x)
	var amount := state.cover
	if not _patches.is_empty():
		var u := posmod(int(floorf(q.x * 0.021 * 64.0)), 64)
		var v := posmod(int(floorf(q.y * 0.021 * 64.0)), 64)
		amount += (_patches[(v * 64 + u) * 4 + 2] / 255.0 - 0.5) * state.patchiness
	amount = clampf(amount, 0.0, 1.0)
	if amount <= 0.01:
		return 0.0
	var flat_layer := smoothstep(0.0, 0.10, hf) * smoothstep(0.55, 0.22, hf)
	var puffy := smoothstep(0.0, 0.12, hf) * smoothstep(1.0, 0.25, hf)
	var storm := smoothstep(0.0, 0.06, hf) * smoothstep(1.0, 0.72, hf)
	var outline := lerpf(flat_layer, puffy, state.tower * 2.0) if state.tower < 0.5 else lerpf(puffy, storm, state.tower * 2.0 - 1.0)
	var base := _voxel(q.x * 0.115 * 128.0 - 0.5, q.y * 0.115 * 128.0 - 0.5, (h * 0.23 + _evolve) * 64.0 - 0.5) * outline
	return clampf((base - (1.0 - amount) * 0.86) / (amount * 0.80 + 0.06), 0.0, 1.0)


func _voxel(x: float, y: float, z: float) -> float:
	var ix := floori(x)
	var iy := floori(y)
	var iz := posmod(roundi(z), 64)
	var fx := x - ix
	var fy := y - iy
	@warning_ignore("integer_division")
	var tile := Vector2i(iz % 8, iz / 8) * 128
	var x0 := posmod(ix, 128) + tile.x
	var x1 := posmod(ix + 1, 128) + tile.x
	var y0 := (posmod(iy, 128) + tile.y) * 1024
	var y1 := (posmod(iy + 1, 128) + tile.y) * 1024
	var a := lerpf(_voxels[(y0 + x0) * 2], _voxels[(y0 + x1) * 2], fx)
	var b := lerpf(_voxels[(y1 + x0) * 2], _voxels[(y1 + x1) * 2], fx)
	return lerpf(a, b, fy) / 255.0


# ------------------------------------------------------------------ 通知其它节点

## 把天气告诉所有加入 weather_listener 组的节点。草地和河流插件已经接好；你自己的节点加入这个组、
## 写一个 _on_weather(weather: Dictionary) 函数就能收到。
func _tell_listeners() -> void:
	var now := {
		rain = state.rain, snow = state.snow, wetness = wetness, puddles = puddles, snow_cover = snow_cover,
		wind_direction = wind_direction, wind_speed = state.wind, gust = state.gust,
		temperature = snappedf(temperature, 0.1), daylight = snappedf(_daylight(), 0.02),
		season = snappedf(get_season(), 0.004), hour = snappedf(time_of_day, 0.1), sun_height = roundf(rad_to_deg(asin(clampf(_sun_dir.y, -1.0, 1.0)))),
	}
	var count := get_tree().get_node_count_in_group(&"weather_listener")
	var fresh := count != _listeners    # 刚加进来的节点也要知道现在的天气
	for key: String in now:
		fresh = fresh or absf(now[key] - float(_told.get(key, -1000.0))) > 0.003
	if fresh:
		_told = now
		_listeners = count
		get_tree().call_group(&"weather_listener", &"_on_weather", now)


## 物体上有没有雨水或积雪。
func _is_covered() -> bool:
	return wetness > 0.01 or snow_cover > 0.005


## weather_surface 组里的物体（以及它们的子节点）会被打湿、积雪，用的是 Material Overlay，不碰原来的材质。
func _update_cover(delta: float) -> void:
	if Engine.is_editor_hint() or not _can_draw:
		return    # 编辑器里不挂，免得被存进场景文件
	var on := _is_covered()
	_cover_check -= delta
	if on != _covering or (on and _cover_check <= 0.0):
		_cover_check = 1.0      # 后来才加进组里的物体，一秒内也会蒙上
		_cover_surfaces(on)
	if on:
		_cover.set_shader_parameter(&"wetness", wetness)
		_cover.set_shader_parameter(&"rain", state.rain)
		_cover.set_shader_parameter(&"snow_cover", snow_cover)
		_cover.set_shader_parameter(&"ground_window", _drops.probe.window if collide else Vector4.ZERO)
		_turn_snow(delta)


## 会滚动的物体：雪粘在原来那一面，跟着一起转，转着转着就掉光；停下来以后，新的雪再从顶上积起来。
func _turn_snow(delta: float) -> void:
	for mesh: Variant in _movers.keys():
		if not is_instance_valid(mesh) or not mesh.is_inside_tree():
			_movers.erase(mesh)
			continue
		var m: Dictionary = _movers[mesh]
		var turn: Basis = mesh.global_basis.orthonormalized()
		var cap: Vector3 = (turn * (m.turn as Basis).inverse() * (m.cap as Vector3)).normalized()
		var speed := cap.angle_to(m.cap) / maxf(delta, 1e-4)
		m.turn = turn
		if m.amount > 0.0:
			m.amount -= maxf(speed - 0.2, 0.0) * delta * 0.28      # 大约滚半圈掉光
			if cap.y < 0.9:
				m.amount -= delta * 0.15      # 歪到侧面的雪挂不住
			m.cap = cap
		if m.amount <= 0.0:
			m.amount = 0.0
			m.cap = Vector3.UP
		if speed < 0.2 and m.cap.y >= 0.9:
			m.amount = minf(m.amount + delta * surface_speed * state.snow / 12.0, 1.0)
		var now := Vector4(m.cap.x, m.cap.y, m.cap.z, m.amount)
		if not now.is_equal_approx(m.sent):
			m.sent = now
			mesh.set_instance_shader_parameter(&"snow_cap", now)


## 由 HeatField3D 调用：火烤化的地方，物体上的雪也化掉。
func _on_heat(heat: Dictionary) -> void:
	_heat = heat
	_push_heat()


func _push_heat() -> void:
	if _cover:
		_cover.set_shader_parameter(&"heat_map", _heat.get("map"))
		_cover.set_shader_parameter(&"heat_window", _heat.get("window", Vector4.ZERO))


func _track_snow(mesh: GeometryInstance3D) -> void:
	if _movers.has(mesh):
		return
	var up: Node = mesh
	while up and not (up is RigidBody3D or up is CharacterBody3D or up is AnimatableBody3D):
		up = up.get_parent()
	if up:
		var kept: Array = _caps.get(str(get_path_to(mesh)), [Vector3.UP, 1.0])
		_movers[mesh] = {turn = mesh.global_basis.orthonormalized(), cap = kept[0], amount = kept[1], sent = Vector4.ZERO}


func _cover_surfaces(on: bool) -> void:
	if not on and not _covering:
		return
	_covering = on
	if not on:
		_movers.clear()
	if _cover == null:
		_cover = _material(COVER_SHADER)
		_cover.render_priority = -20      # 先于水面绘制：没在水里的部分才不会浮到水面上来
		_cover.set_shader_parameter(&"noise_map", NOISE)
		_cover.set_shader_parameter(&"ground_map", _drops.probe.texture)
		_push_heat()
	var waters := get_tree().get_nodes_in_group(&"water_surface")
	for node in get_tree().get_nodes_in_group(&"weather_surface"):
		var parts := node.find_children("*", "GeometryInstance3D", true, false)
		parts.append(node)
		for part in parts:
			if not (part is MeshInstance3D or part is MultiMeshInstance3D or part is CSGShape3D):
				continue
			var mesh := part as GeometryInstance3D
			if mesh.material_overlay != null and mesh.material_overlay != _cover:
				continue
			var covered := on
			if on and not waters.is_empty():      # 完全沉在水里的物体不会积雪；漂在水面上的，随波浪起伏也不受影响
				var box := mesh.global_transform * mesh.get_aabb()
				covered = box.end.y > Probe.surface_at(waters, box.get_center()) - 0.1
			mesh.material_overlay = _cover if covered else null
			if covered:
				_track_snow(mesh)


# ------------------------------------------------------------------ 属性

func _load_weather(w: Weather) -> WeatherPreset:
	if w == Weather.CUSTOM:
		return _to if _to else WeatherPreset.new()
	return PRESETS[w]


func _set_time(v: float) -> void:
	time_of_day = fposmod(v, 24.0) if v != 24.0 else 24.0


func _set_weather(v: int) -> void:
	if v == weather and _to != null:
		return
	weather = v
	_until_change = auto_change * randf_range(0.6, 1.5)
	set_preset(_load_weather(v as Weather))
	weather_changed.emit(v)


func _set_quality(v: Quality) -> void:
	quality = v
	_apply_shadow_map_size()
	if _sky:
		_build_maps()
		refresh()


func _set_shadow_distance(v: float) -> void:
	shadow_distance = v
	if _light and _light != sun_light:
		_light.directional_shadow_max_distance = v


func _set_shadow_map_size(v: int) -> void:
	shadow_map_size = v
	_apply_shadow_map_size()


func _apply_shadow_map_size() -> void:
	if is_inside_tree() and not Engine.is_editor_hint():
		_use_shadow_map(TIERS[quality].shadow if shadow_map_size == 0 else maxi(shadow_map_size, 0))


## 太阳阴影贴图是全局的。pixels = 0 时还原成项目设置里的大小。
func _use_shadow_map(pixels: int) -> void:
	if pixels == _shadow_map:
		return
	_shadow_map = pixels
	if pixels == 0:
		pixels = ProjectSettings.get_setting_with_override(&"rendering/lights_and_shadows/directional_shadow/size")
	RenderingServer.directional_shadow_atlas_set_size(pixels, ProjectSettings.get_setting_with_override(&"rendering/lights_and_shadows/directional_shadow/16_bits"))


func _set_day_of_year(v: float) -> void: day_of_year = fposmod(v - 1.0, 365.0) + 1.0
func _set_latitude(v: float) -> void: latitude = v
func _set_north(v: float) -> void: north = v
func _set_moon_phase(v: float) -> void: moon_phase = v


func _set_sun_light(v: DirectionalLight3D) -> void:
	sun_light = v
	_link_nodes()


func _set_world_environment(v: WorldEnvironment) -> void:
	world_environment = v
	_link_nodes()
