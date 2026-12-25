@tool
@icon("icons/ambient_sound.svg")
class_name AmbientSound3D
extends Node
## 环境声音：风、树叶、雨、雷、水、火。一个场景放一个，天气、河流、树林、火的插件会自动配合。
##
## 风雨声铺满四周；水声和火声从它们所在的地方传来，走近变响；雷声按距离分远近。站到屋檐下，外面的风雨会变闷。
## 没有天气插件时，直接设 wind 和 rain。自己的节点想发声，加入 sound_source 组并提供 get_sounds()，见 README。

const NEAREST := 3                 # 同一类声源最多同时响几个
const SILENT := 0.002              # 比它更轻就停掉，不占混音
const BUS := &"AmbientSound"       # 风雨声走的音轨，用来在屋檐下变闷
const ROOF_HEIGHT := 40.0

## 总音量。
@export_range(0.0, 2.0, 0.01) var volume := 1.0
@export_range(0.0, 2.0, 0.01) var wind_volume := 1.0
@export_range(0.0, 2.0, 0.01) var rain_volume := 1.0
@export_range(0.0, 2.0, 0.01) var thunder_volume := 1.0
@export_range(0.0, 2.0, 0.01) var river_volume := 1.0
@export_range(0.0, 2.0, 0.01) var fire_volume := 1.0
## 输出到哪条音轨。
@export var output_bus: StringName = &"Master"

@export_group("没有天气插件时")
## 风速（米/秒）。
@export_range(0.0, 20.0, 0.1, "suffix:m/s") var wind := 3.0
@export_range(0.0, 1.0, 0.01) var rain := 0.0

@export_group("屋檐")
## 头顶有遮挡时，风雨声变闷、变轻。依靠碰撞体检测。
@export var muffle_under_roof := true
@export_flags_3d_physics var roof_layers := 1

@export_group("换成自己的声音")
@export var wind_sound: AudioStream = preload("sounds/wind.ogg")
@export var leaves_sound: AudioStream = preload("sounds/leaves.ogg")
@export var light_rain_sound: AudioStream = preload("sounds/rain_light.ogg")
@export var heavy_rain_sound: AudioStream = preload("sounds/rain_heavy.ogg")
@export var river_sound: AudioStream = preload("sounds/river.ogg")
@export var fire_sound: AudioStream = preload("sounds/fire.ogg")
## 雷声每次随机挑一个。
@export var near_thunder_sounds: Array[AudioStream] = [preload("sounds/thunder_near_1.ogg"), preload("sounds/thunder_near_2.ogg")]
@export var far_thunder_sounds: Array[AudioStream] = [preload("sounds/thunder_far_1.ogg"), preload("sounds/thunder_far_2.ogg")]


## 一路持续的声音：音量和音高平滑地靠近目标，轻到听不见就停下。
class Voice:
	var player: Node                   # AudioStreamPlayer 或 AudioStreamPlayer3D
	var level := 0.0
	var goal := 0.0
	var pitch := 1.0
	var source := 0                    # 跟着哪个声源

	func follow(delta: float, speed: float) -> void:
		level = lerpf(level, goal, 1.0 - exp(-delta * speed))
		if level < SILENT and goal < SILENT:
			if player.playing:
				player.stop()
			return
		player.volume_linear = level
		player.pitch_scale = lerpf(player.pitch_scale, pitch, 1.0 - exp(-delta * speed))
		if not player.playing and player.stream:
			player.play(randf() * player.stream.get_length())     # 从随机位置开始，几处声源不会同步


var _beds := {}                        # 名称 -> Voice
var _spots := {}                       # 种类 -> Array[Voice]
var _thunder: AudioStreamPlayer
var _weather := {}
var _sky: Node
var _roof := 0.0
var _roof_goal := 0.0
var _filter: AudioEffectLowPassFilter
var _foliage := 0.0
var _slow := 0.0
var _slower := 0.0


func _ready() -> void:
	if Engine.is_editor_hint():
		set_process(false)
		set_physics_process(false)
		return
	add_to_group(&"weather_listener")
	_make_bus()        # 要在播放器之前建好
	for id: StringName in [&"wind", &"leaves", &"rain_light", &"rain_heavy"]:
		var player := AudioStreamPlayer.new()
		player.bus = BUS
		_beds[id] = _voice(player, {wind = wind_sound, leaves = leaves_sound, rain_light = light_rain_sound, rain_heavy = heavy_rain_sound}[String(id)])
	for kind: StringName in [&"river", &"fire"]:
		var list: Array[Voice] = []
		for i in NEAREST:
			var player := AudioStreamPlayer3D.new()
			player.bus = output_bus
			player.attenuation_model = AudioStreamPlayer3D.ATTENUATION_DISABLED     # 距离衰减自己算，见 _place()
			player.attenuation_filter_cutoff_hz = 20500.0
			list.append(_voice(player, river_sound if kind == &"river" else fire_sound))
		_spots[kind] = list
	_thunder = AudioStreamPlayer.new()
	_thunder.bus = BUS
	_thunder.max_polyphony = 3
	add_child(_thunder, false, INTERNAL_MODE_BACK)


func _exit_tree() -> void:
	var i := AudioServer.get_bus_index(BUS)
	if i > 0 and _filter:
		AudioServer.remove_bus(i)
	_filter = null


func _voice(player: Node, stream: AudioStream) -> Voice:
	var v := Voice.new()
	v.player = player
	player.stream = stream
	add_child(player, false, INTERNAL_MODE_BACK)
	return v


func _make_bus() -> void:
	if AudioServer.get_bus_index(BUS) >= 0:
		return
	AudioServer.add_bus()
	var i := AudioServer.bus_count - 1
	AudioServer.set_bus_name(i, BUS)
	AudioServer.set_bus_send(i, output_bus)
	_filter = AudioEffectLowPassFilter.new()
	AudioServer.add_bus_effect(i, _filter)
	AudioServer.set_bus_effect_enabled(i, 0, false)
	AudioServer.add_bus_effect(i, AudioEffectHardLimiter.new())      # 狂风、暴雨、惊雷叠在一起时不会爆音


## 天气插件每次有变化都会调用。
func _on_weather(weather: Dictionary) -> void:
	_weather = weather


## 打雷。distance 是闪电的距离（米）。天气插件会在雷声传到时自动调用。
func play_thunder(distance: float) -> void:
	var near := distance < 1300.0
	var list := near_thunder_sounds if near else far_thunder_sounds
	if list.is_empty() or volume * thunder_volume <= 0.0:
		return
	_thunder.stream = list.pick_random()
	_thunder.pitch_scale = randf_range(0.88, 1.08)
	_thunder.volume_linear = volume * thunder_volume * clampf(900.0 / maxf(distance, 300.0), 0.22, 1.6) * (1.0 if near else 1.9)
	_thunder.play()


func _process(delta: float) -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var here := cam.global_position
	_slow -= delta
	if _slow <= 0.0:
		_slow = 0.1
		_listen_to_weather()
		_find_spots(here)
	_slower -= delta
	if _slower <= 0.0:
		_slower = 0.7
		_look_around(here)
	for v: Voice in _beds.values():
		v.follow(delta, 2.5)
	for list: Array[Voice] in _spots.values():
		for v in list:
			v.follow(delta, 6.0)
	_roof = lerpf(_roof, _roof_goal, 1.0 - exp(-delta * 4.0))
	if _filter:
		var i := AudioServer.get_bus_index(BUS)
		if i > 0:
			AudioServer.set_bus_effect_enabled(i, 0, _roof > 0.02)
			_filter.cutoff_hz = 18000.0 * pow(0.07, _roof)
			AudioServer.set_bus_volume_linear(i, lerpf(1.0, 0.6, _roof))


func _physics_process(_delta: float) -> void:
	if not muffle_under_roof:
		_roof_goal = 0.0
		return
	if Engine.get_physics_frames() % 15 != 0:
		return
	var cam := get_viewport().get_camera_3d()
	if cam:
		var eye := cam.global_position
		_roof_goal = 1.0 if cam.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(eye, eye + Vector3.UP * ROOF_HEIGHT, roof_layers)) else 0.0


func _listen_to_weather() -> void:
	var blow := wind
	var wet := rain
	var snow := 0.0
	if not _weather.is_empty():
		blow = _weather.get("wind_speed", wind)
		wet = _weather.get("rain", rain)
		snow = _weather.get("snow_cover", 0.0)
	if is_instance_valid(_sky):
		blow = (_sky.get_wind() as Vector3).length()     # 含阵风，和草木的摆动同步
	var force := clampf(blow / 13.0, 0.0, 1.2)
	var v: Voice = _beds.wind
	v.goal = volume * wind_volume * 0.95 * pow(force, 1.25)
	v.pitch = 0.82 + 0.34 * force
	v = _beds.leaves
	v.goal = volume * wind_volume * 1.3 * _foliage * pow(force, 0.85) * (1.0 - 0.75 * snow)      # 积雪压住草叶，沙沙声就没了
	v.pitch = 0.92 + 0.12 * force
	# 小雨和大雨两种声音按等功率过渡，总响度平稳
	var heavy := smoothstep(0.25, 0.9, wet)
	var loud := volume * rain_volume * sqrt(clampf(wet, 0.0, 1.0)) * 0.68
	(_beds.rain_light as Voice).goal = loud * cos(heavy * PI * 0.5) if wet > 0.0 else 0.0
	(_beds.rain_heavy as Voice).goal = loud * sin(heavy * PI * 0.5)


## 周围有多少草和树，决定沙沙声的大小；顺便找天气插件。
func _look_around(here: Vector3) -> void:
	_make_bus()        # 项目换了音轨布局，或者节点换过父节点，音轨会丢，这里补上
	if not is_instance_valid(_sky):
		_sky = get_tree().get_first_node_in_group(&"weather_source")
		if _sky and _sky.has_signal(&"thundered") and not _sky.thundered.is_connected(play_thunder):
			_sky.thundered.connect(play_thunder)
	var trees := 0.0
	for field in get_tree().get_nodes_in_group(&"tree_field"):
		if field.is_visible_in_tree() and field.has_method(&"get_trees_near"):
			trees += field.get_trees_near(here, 28.0).size() * (field.get_leaf_amount() if field.has_method(&"get_leaf_amount") else 1.0)
	var grass := 0.0
	for field in get_tree().get_nodes_in_group(&"grass_field"):
		if field.is_visible_in_tree() and field.has_method(&"get_fuel_at"):
			grass = maxf(grass, field.get_fuel_at(here))
	_foliage = clampf(0.10 + 0.25 * grass + 0.75 * (1.0 - exp(-trees / 9.0)), 0.0, 1.0)


## 每一类取最响的几处，分给几个播放器。
func _find_spots(here: Vector3) -> void:
	var found := {&"river": [], &"fire": []}
	for node in get_tree().get_nodes_in_group(&"sound_source"):
		for s: Dictionary in node.get_sounds(here):
			if found.has(s.kind):
				var away := here.distance_to(s.position)
				s.loud = float(s.strength) / (1.0 + pow(away / maxf(s.size, 0.1), 1.6)) * (1.0 - smoothstep(s.reach * 0.6, s.reach, away))
				if s.loud > SILENT:
					found[s.kind].append(s)
	for kind: StringName in found:
		var list: Array = found[kind]
		list.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.loud > b.loud)
		_place(kind, list.slice(0, NEAREST), here)


func _place(kind: StringName, list: Array, here: Vector3) -> void:
	var gain := volume * (river_volume if kind == &"river" else fire_volume)
	var voices: Array[Voice] = _spots[kind]
	var free := voices.duplicate()
	var rest: Array[Dictionary] = []
	for s: Dictionary in list:             # 先让原来的播放器继续跟着同一处，声音不会跳来跳去
		var kept := false
		for v: Voice in free:
			if v.source == s.id:
				_tune(v, s, gain, here)
				free.erase(v)
				kept = true
				break
		if not kept:
			rest.append(s)
	for s in rest:
		var best: Voice = null
		for v: Voice in free:
			if v.level < 0.02 and best == null:
				best = v
		if best:
			best.source = s.id
			_tune(best, s, gain, here)
			free.erase(best)
	for v: Voice in free:
		v.goal = 0.0


func _tune(v: Voice, s: Dictionary, gain: float, here: Vector3) -> void:
	v.goal = gain * float(s.loud)
	v.pitch = s.get("pitch", 1.0)
	var player := v.player as AudioStreamPlayer3D
	player.global_position = s.position
	# 站在水边、火边时声音从四面包过来，走远了才听得出方向
	player.panning_strength = smoothstep(0.0, 1.0, here.distance_to(s.position) / maxf(float(s.size) * 1.5, 0.1))


## 正在响的声音，调试用：名称 -> 音量。
func get_statistics() -> Dictionary:
	var out := {roof = _roof, foliage = _foliage}
	for id: StringName in _beds:
		out[id] = (_beds[id] as Voice).level
	for kind: StringName in _spots:
		out[kind] = (_spots[kind] as Array[Voice]).map(func(v: Voice) -> float: return v.level)
	return out
