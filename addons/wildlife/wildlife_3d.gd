@tool
@icon("icons/wildlife.svg")
class_name Wildlife3D
extends Node3D
## 小生物：蝴蝶、蜻蜓、萤火虫、飞蛾、林间小鸟、燕子、鹰、寒鸦、雁群、蝙蝠，还有鸟鸣和虫鸣。一个场景放一个，跟着镜头走。
##
## 各自只在该出现的季节、时辰和天气里出现、鸣叫，见 wildlife_calendar.gd。草地、树林、河流、天气、火、声音的插件会自动配合。
##
## [b]为什么不慢[/b][br]
## · 每种合成一次绘制，不该出现的种类整个隐藏，没有开销[br]
## · 飞到哪里、翅膀什么姿势全在着色器里由时间直接算出，脚本不逐只更新[br]
## · 找落脚点、测地面高度的射线分摊到很多帧[br]
## · 叫声有数量上限，每 0.1 秒才安排一次

## 一群小鸟被惊飞了。
signal startled(world_position: Vector3, count: int)

enum Quality { LOW, MEDIUM, HIGH }
enum Style { REALISTIC, TOON, LOW_POLY }

const STYLE_NAMES: PackedStringArray = ["写实", "旷野卡通", "低多边形"]
const Calendar := preload("wildlife_calendar.gd")
const Species := preload("species.gd")
const Meshes := preload("creature_meshes.gd")
const Swarm := preload("insect_swarm.gd")
const Moths := preload("fire_moths.gd")
const SmallBirds := preload("small_birds.gd")
const SkyBirds := preload("sky_birds.gd")
const GroundMap := preload("ground_map.gd")
const Calls := preload("calls.gd")
const BUTTERFLY := preload("shaders/butterfly.gdshader")
const DRAGONFLY := preload("shaders/dragonfly.gdshader")
const FIREFLY := preload("shaders/firefly.gdshader")
const BIRD := preload("shaders/bird.gdshader")
## 每种大约多少只。萤火虫是多少小群、每群几只；小鸟是几群，每群六只
const TIERS: Array[Dictionary] = [
	{butterfly = 40, dragonfly = 12, firefly = 50, glows = 12, small_bird = 2, swallow = 3, hawk = 1, crow = 9, goose = 9, bat = 3},
	{butterfly = 75, dragonfly = 20, firefly = 90, glows = 16, small_bird = 3, swallow = 5, hawk = 1, crow = 15, goose = 13, bat = 5},
	{butterfly = 110, dragonfly = 32, firefly = 130, glows = 20, small_bird = 5, swallow = 8, hawk = 2, crow = 24, goose = 17, bat = 7},
]
const SPECIES := {&"butterfly": Species.BUTTERFLIES, &"dragonfly": Species.DRAGONFLIES, &"small_bird": Species.SMALL_BIRDS}
const WARM_FRAMES := 8               # 载入后先画几帧看不见的，提前编译好着色器
const SKIP := 0.1                    # 0.1 秒里走过这么多小时（或七分之一这么多个季节）就算快进
const WRAP := 3600.0                 # 时钟走到这里就回到零点，数值太大着色器里会丢精度

@export var quality := Quality.MEDIUM: set = _set_quality
@export var style := Style.REALISTIC: set = _set_style
## 总数量的倍率。
@export_range(0.0, 1.5, 0.01) var amount := 1.0: set = _set_amount

@export_group("种类")
## 每种的数量倍率，0 = 不要这一种。
@export_range(0.0, 1.5, 0.01) var butterflies := 1.0: set = _set_butterflies
@export_range(0.0, 1.5, 0.01) var dragonflies := 1.0: set = _set_dragonflies
@export_range(0.0, 1.5, 0.01) var fireflies := 1.0: set = _set_fireflies
## 夜里绕着火飞的飞蛾。
@export_range(0.0, 1.5, 0.01) var moths := 1.0
## 在树上、地上、石头和屋顶之间来回的小鸟，有东西靠近会惊飞。
@export_range(0.0, 1.0, 0.01) var small_birds := 1.0
@export_range(0.0, 1.5, 0.01) var swallows := 1.0
@export_range(0.0, 1.5, 0.01) var hawks := 1.0
@export_range(0.0, 1.5, 0.01) var crows := 1.0
## 春天北上、秋天南下的雁群。
@export_range(0.0, 1.5, 0.01) var geese := 1.0
@export_range(0.0, 1.5, 0.01) var bats := 1.0

@export_group("叫声")
## 鸟鸣的音量，0 = 不要。
@export_range(0.0, 2.0, 0.01) var bird_calls := 1.0
## 虫鸣的音量，0 = 不要。
@export_range(0.0, 2.0, 0.01) var insect_calls := 1.0
## 走哪条音轨。默认跟着环境声音插件的风雨声走，进屋会一起变闷。没有这条音轨时走主音轨。
@export var calls_bus: StringName = &"AmbientSound": set = _set_calls_bus
## 换成自己的录音：名字写“大山雀”“知了”这样的，见 wildlife_calendar.gd 里的 CALLERS。一种有好几段就用 AudioStreamRandomizer。
@export var own_calls: Dictionary[String, AudioStream] = {}: set = _set_own_calls

@export_group("没有天气插件时")
## 季节：0 初春，1 初夏，2 初秋，3 初冬。场景里有天气插件（SkyWeather3D）时跟着它走，不用设。
@export_range(0.0, 4.0, 0.01) var season := 1.3
@export_range(0.0, 24.0, 0.1, "suffix:时") var time_of_day := 10.0
@export_range(-30.0, 45.0, 0.5, "suffix:℃") var temperature := 22.0
@export_range(0.0, 20.0, 0.1, "suffix:m/s") var wind_speed := 2.0

@export_group("场地")
## 地面所在的碰撞层，用来找落脚的地方。
@export_flags_3d_physics var ground_layers := 1
## 昆虫和小鸟只在这个范围里出现（以本节点为中心，米）。0 = 不限，跟着镜头走到哪里都有。天上飞的不受限。
@export var area := Vector2.ZERO

@export_group("受惊")
## 会动的东西离小鸟多近会把它们惊飞（米）。走得越快，越远就会惊动；停着不动时鸟不太怕。
@export_range(0.0, 20.0, 0.1, "suffix:m") var scare_distance := 4.0

## 以下供本插件的其它脚本读取
var clock := 0.0
var eye := Vector3.ZERO
var look_way := Vector2(0.0, -1.0)            # 镜头朝向（水平）
var migration := 0.0                          # 雁群往哪边飞：1 向南，-1 向北
var is_rough := false                         # 风大雨大，小鸟只待在树里
var ground: GroundMap
var scares: Array[Vector4] = []               # 会吓到小鸟的东西：位置，多近
var fires: Array[Dictionary] = []             # 附近的火：{id, position, size}
var perches: PackedVector3Array = []          # 附近石头、屋顶、桥这些可以落脚的地方

static var _meshes := {}                      # 各实例共用

var _swarms: Array[Swarm] = []
var _sky_birds: Array[SkyBirds] = []
var _birds: SmallBirds
var _moths: Moths
var _calls: Calls
var _materials: Array[ShaderMaterial] = []
var _nodes: Array[MultiMeshInstance3D] = []
var _weather := {}
var _activity := {}
var _camera: Camera3D
var _sky: Node
var _grass: Array[Node] = []
var _trees: Array[Node] = []
var _waters: Array[Node] = []
var _heat: Node
var _movers := {}                             # 会动的东西 -> {at, speed}
var _near := []                               # 其中离镜头最近的两个
var _slow := 0.0
var _slower := 0.0
var _date := Vector2.INF                      # 上次查日历时的季节和钟点
var _skipped := 0.0                           # 日历走得比平时快时，多走了多少，见 _catch_up
var _hurry := 0
var _warm := 0
var _settled := false
var _born := 0
var _threats := PackedVector4Array()
var _ray := PhysicsRayQueryParameters3D.new()


# ------------------------------------------------------------------ 公开接口

static func style_names() -> PackedStringArray:
	return STYLE_NAMES


## 此刻看得到的种类，例如 ["蝴蝶", "小鸟"]。
func get_present_kinds() -> PackedStringArray:
	var out := PackedStringArray()
	if not is_visible_in_tree():
		return out
	for s in _swarms:
		if s.level > 0.1 and s.count() > 0:
			out.append(Calendar.NAMES[String(s.kind)])
	if _moths and _moths.level > 0.1:
		out.append(Calendar.NAMES.moth)
	if _birds and _birds.count() > 0:
		out.append(Calendar.NAMES.small_bird)
	for b in _sky_birds:
		if b.is_here():
			out.append(Calendar.NAMES[String(b.kind)])
	return out


## 这几秒里听得到谁在叫，例如 ["布谷鸟", "知了"]。
func get_audible_kinds() -> PackedStringArray:
	return _calls.audible() if _calls and is_visible_in_tree() else PackedStringArray()


## 现在的季节、时辰和天气里，某一种有多活跃（0–1）。kind 见 wildlife_calendar.gd 的 NAMES。
func get_activity(kind: StringName) -> float:
	return _activity.get(String(kind), 0.0)


## 把附近的小鸟惊飞：枪声、爆炸、大吼一声。
func startle(world_position: Vector3, radius := 30.0) -> void:
	if _birds:
		_birds.startle(world_position, radius)


## 改了地形、搬了房子以后调用：重新找落脚的地方。
func refresh() -> void:
	for s in _swarms:
		s.reset()
	if ground:
		ground.reset()
	_slower = 0.0


## 小生物自己没有要存的，写上这两个函数是为了在读档后马上按那时的季节、时辰和天气重新安排，雪地里不会还飞着夏天的蝴蝶。
func save_state() -> Dictionary:
	return {}


func load_state(_from: Dictionary) -> void:
	_start_over.call_deferred()


func get_statistics() -> Dictionary:
	var out := {activity = _activity, present = get_present_kinds(), drawn = 0}
	for n in _nodes:
		out.drawn += int(n.visible)
	for s in _swarms:
		out[s.kind] = s.count()
	out.small_bird = _birds.count() if _birds else 0
	out.calls = _calls.count() if _calls else 0
	return out


# ------------------------------------------------------------------ 生命周期

func _ready() -> void:
	if Engine.is_editor_hint() or DisplayServer.get_name() == "headless":
		set_process(false)
		set_physics_process(false)
		return
	add_to_group(&"weather_listener")
	add_to_group(&"saveable")
	_threats.resize(4)
	_calls = Calls.new(self)
	startled.connect(_calls.alarm.unbind(1))
	_build()


func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED and _calls:
		if is_visible_in_tree():
			_calls.catch_up()
		else:
			_calls.silence()


func _build() -> void:
	for n in _nodes:
		n.queue_free()
	_nodes.clear()
	_materials.clear()
	_swarms.clear()
	_sky_birds.clear()
	var t := TIERS[quality]
	ground = GroundMap.new(self)
	if _meshes.is_empty():
		_meshes = {butterfly = Meshes.butterfly(), dragonfly = Meshes.dragonfly()}
		for kind: String in Meshes.SHAPES:
			_meshes[kind] = Meshes.bird(Meshes.SHAPES[kind])
	_swarms.append(Swarm.new(self, &"butterfly", _meshes.butterfly, BUTTERFLY, {cell = 2.4, reach = 18.0, roam = 2.4, count = t.butterfly, worth = 0.60}))
	_swarms.append(Swarm.new(self, &"dragonfly", _meshes.dragonfly, DRAGONFLY, {cell = 2.8, reach = 20.0, roam = 3.0, count = t.dragonfly, worth = 0.30}))
	_swarms.append(Swarm.new(self, &"firefly", Meshes.fireflies(t.glows), FIREFLY, {cell = 4.0, reach = 32.0, roam = 3.4, count = t.firefly, worth = 0.65}))
	for s in _swarms:
		if s.kind == &"butterfly":
			_set_wings(s.material, Species.BUTTERFLIES)
		elif s.kind == &"dragonfly":
			s.material.render_priority = 5          # 画在水面之后，不会被水盖掉
			s.material.set_shader_parameter(&"tints", Species.colors(Species.DRAGONFLIES.map(func(d: Array) -> Color: return d[4])))
		else:
			s.material.render_priority = 6
	_moths = Moths.new(self, _meshes.butterfly, BUTTERFLY)
	_set_wings(_moths.material, Species.MOTH)
	var plumage := []
	for s in Species.SMALL_BIRDS:
		plumage.append_array(s.slice(4))
	_birds = SmallBirds.new(self, _meshes.small, BIRD, _palette(plumage), t.small_bird)
	_birds.node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if quality > Quality.LOW else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for kind: String in SkyBirds.HABITS:
		var b := SkyBirds.new(self, kind, _meshes[kind], BIRD, _palette(Species.PLUMAGE[kind]), t[kind])
		if b.needs_ground():
			b.material.set_shader_parameter(&"ground_map", ground.texture)
			b.material.set_shader_parameter(&"ground_tile", GroundMap.TILE)
		_sky_birds.append(b)
	_calls.attach(_birds, _sky_birds, quality)
	_warm = WARM_FRAMES
	_settled = false
	_born = Engine.get_physics_frames()
	_slow = 0.0
	_slower = 0.0


func _set_wings(material: ShaderMaterial, list: Array[Array]) -> void:
	var p := Species.wing_parameters(list)
	for key: String in p:
		var a: PackedVector4Array = p[key]
		a.resize(8)
		material.set_shader_parameter(key, a)


func _palette(list: Array) -> PackedVector3Array:
	var a := Species.colors(list)
	a.resize(36)
	return a


## 各种群把自己的绘制节点交给这里统一管。
func adopt(node: MultiMeshInstance3D, mm: MultiMesh, material: ShaderMaterial) -> void:
	node.multimesh = mm
	node.material_override = material
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	node.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF      # 实例的变换里存的是行程，不能插值
	node.top_level = true
	node.custom_aabb = AABB(Vector3.ONE * -4000.0, Vector3.ONE * 8000.0)       # 位置由着色器算，引擎不知道画在哪
	add_child(node, false, INTERNAL_MODE_BACK)
	node.global_transform = Transform3D.IDENTITY
	material.set_shader_parameter(&"look", style)
	material.set_shader_parameter(&"threats", _threats)
	_nodes.append(node)
	_materials.append(material)


func _process(delta: float) -> void:
	_camera = get_viewport().get_camera_3d()
	if _camera == null or not is_visible_in_tree():
		return
	clock += delta
	if clock > WRAP:
		clock -= WRAP
		_birds.rebase(WRAP)
		for b in _sky_birds:
			b.rebase(WRAP)
	eye = _camera.global_position
	var way := -_camera.global_basis.z
	if Vector2(way.x, way.z).length_squared() > 0.01:
		look_way = Vector2(way.x, way.z).normalized()
	_slower -= delta
	if _slower <= 0.0:
		_slower = 1.5
		_look_around()
	_slow -= delta
	if _slow <= 0.0:
		_slow = 0.1
		_consult_calendar()
		_watch_movers(0.1 + maxf(-_slow, 0.0))
	if _warm > 0:
		_warm -= 1
	var warming := _warm > 0
	_push_threats()
	for s in _swarms:
		_show(s.node, s.material, s.update(delta, eye) or warming)
	_show(_moths.node, _moths.material, _moths.update(delta) or warming)
	_show(_birds.node, _birds.material, _birds.update() or warming)
	for b in _sky_birds:
		_show(b.node, b.material, b.update(delta, eye) or warming)


func _show(node: Node3D, material: ShaderMaterial, on: bool) -> void:
	if node.visible != on:
		node.visible = on
	if on:
		material.set_shader_parameter(&"clock", clock)


func _physics_process(_delta: float) -> void:
	if _camera == null or not is_visible_in_tree() or _activity.is_empty():
		return
	if not _settled:
		if _weather.is_empty() and is_instance_valid(_sky) and Engine.get_physics_frames() - _born < 30:
			return                    # 等天气插件告诉我们现在是什么季节
		_settle()
	if _skipped > 0.0:
		_catch_up(_skipped)
		_skipped = 0.0
	var budget := 6                   # 每个物理帧最多看几格新地面，一格约百分之一毫秒
	for s in _swarms:
		if s.level > 0.0:
			budget -= s.look(budget)
	if Engine.get_physics_frames() % 4 == 0:
		for s in _swarms:
			if s.level > 0.0:
				s.recheck()
	for b in _sky_birds:
		if b.needs_ground() and (b.goal > 0.0 or b.presence > 0.0):
			ground.follow(eye)
			ground.look(16)
			break
	if Engine.get_physics_frames() % 6 == 0:
		_birds.think()
	elif Engine.get_physics_frames() % 6 == 3:
		_calls.think(6.0 / Engine.physics_ticks_per_second)


## 刚进场景就是该有的样子，不用等它们慢慢出来。
func _settle() -> void:
	_settled = true
	_consult_calendar()
	for s in _swarms:
		s.level = s.goal
		if s.update(0.0, eye):
			s.look(2000)
	_birds.settle()
	for b in _sky_birds:
		if b.needs_ground() and b.goal >= 0.04 and not ground.ready:
			ground.follow(eye)
			ground.look(GroundMap.N * GroundMap.N)
		b.settle(eye)
	_calls.catch_up()
	_skipped = 0.0


## 日历在快进，或者一下子跳到了别的季节、别的时辰：不合时宜的当场换掉，免得萤火虫还飞在雪地里。
func _catch_up(by: float) -> void:
	var skipping := by > SKIP
	for s in _swarms:
		s.level = move_toward(s.level, s.goal, by)
		if skipping:
			s.renew()
	if _moths.goal < _moths.level:
		_moths.level = maxf(_moths.level - by, _moths.goal)
	if skipping:
		_calls.catch_up()
		_birds.catch_up()
		for b in _sky_birds:
			b.catch_up(by, eye)


## 读档的后半步：等镜头、天气和火都回到了原位。游戏可能还暂停着，所以不等下一帧。
func _start_over() -> void:
	if not _settled or not is_visible_in_tree():
		return      # 还没开始，或者正藏着，出来时自己会安排好
	_calls.silence()
	_movers.clear()      # 物体是直接挪过来的，不当成冲过来的
	_slow = 0.0
	_slower = 0.0
	_process(0.0)
	_skipped = 10.0
	if not ProjectSettings.get_setting("physics/3d/run_on_separate_thread", false):      # 开了这一项，就只有物理帧里能发射线
		_physics_process(0.0)
	_process(0.0)


# ------------------------------------------------------------------ 季节、时辰、天气

## 天气插件每次有变化都会调用。
func _on_weather(weather: Dictionary) -> void:
	_weather = weather


func _consult_calendar() -> void:
	var hour: float = _weather.get("hour", time_of_day)
	var now := {
		season = _weather.get("season", season), hour = hour,
		sun_height = _weather.get("sun_height", 62.0 * sin((hour - 6.0) / 12.0 * PI)),
		temperature = _weather.get("temperature", temperature), wind_speed = _weather.get("wind_speed", wind_speed),
		rain = _weather.get("rain", 0.0), snow = _weather.get("snow", 0.0),
	}
	now.daylight = _weather.get("daylight", 0.03 + 0.97 * smoothstep(-6.0, 12.0, now.sun_height))
	# 0.1 秒里走了多少日子。天气插件报的季节和钟点是一小格一小格跳的，平常的流逝不算
	if _date.is_finite():
		var by := maxf(absf(wrapf(now.season - _date.x, -2.0, 2.0)) - 0.005, 0.0) * 7.0 + maxf(absf(wrapf(hour - _date.y, -12.0, 12.0)) - 0.12, 0.0)
		if by > SKIP:
			_hurry = 5                # 太阳和天光晚一拍才跟上，再赶半秒
		elif _hurry > 0:
			_hurry -= 1
			by = 0.2
		_skipped += by
	_date = Vector2(now.season, hour)
	_activity = Calendar.activity(now)
	_calls.consult(now, _skipped > 0.0)
	migration = Calendar.migration(now.season)
	is_rough = now.rain + now.snow > 0.35 or now.wind_speed > 9.0
	for s in _swarms:
		s.goal = clampf(_activity[String(s.kind)] * minf(get_share(s.kind) * amount, 1.0), 0.0, 1.0)
	_moths.goal = _activity.moth * minf(moths * amount, 1.0)
	_birds.goal = _activity.small_bird * minf(small_birds * amount, 1.0)
	for b in _sky_birds:
		b.goal = _activity[String(b.kind)] * minf(get_share(b.kind) * amount, 1.0)
	var blow := Vector2.from_angle(deg_to_rad(_weather.get("wind_direction", 35.0))) * float(now.wind_speed)
	for s in _swarms:
		s.material.set_shader_parameter(&"wind", blow)
		if s.kind == &"firefly":
			s.material.set_shader_parameter(&"pace", lerpf(0.7, 1.25, smoothstep(12.0, 26.0, now.temperature)))


func get_share(kind: StringName) -> float:
	match kind:
		&"butterfly": return butterflies
		&"dragonfly": return dragonflies
		&"firefly": return fireflies
		&"swallow": return swallows
		&"hawk": return hawks
		&"crow": return crows
		&"goose": return geese
		&"bat": return bats
	return 1.0


## 按现在的季节挑一种。没有合适的返回 -1。
func pick_species(kind: StringName, luck: float) -> int:
	return Species.pick(SPECIES[kind], _weather.get("season", season), luck) if SPECIES.has(kind) else 0


## 第 i 种现在还合不合时令。
func is_in_season(kind: StringName, i: int) -> bool:
	return not SPECIES.has(kind) or i >= 0 and Species.share_of(SPECIES[kind][i], _weather.get("season", season)) > 0.0


## 北在哪个方向（度）：天气插件可以把东南西北整体转一个角度。
func get_north() -> float:
	return float(_sky.get(&"north")) if is_instance_valid(_sky) and &"north" in _sky else 0.0


# ------------------------------------------------------------------ 周围有什么

func _look_around() -> void:
	var tree := get_tree()
	var ok := func(n: Node) -> bool: return n is Node3D and n.is_visible_in_tree()
	_grass = tree.get_nodes_in_group(&"grass_field").filter(func(n: Node) -> bool: return ok.call(n) and n.has_method(&"get_height_at") and n.has_method(&"get_fuel_at"))
	_trees = tree.get_nodes_in_group(&"tree_field").filter(func(n: Node) -> bool: return ok.call(n) and n.has_method(&"get_trees_near") and n.has_method(&"get_tree_shape"))
	_waters = tree.get_nodes_in_group(&"water_surface").filter(func(n: Node) -> bool: return ok.call(n) and n.has_method(&"get_depth_at") and n.has_method(&"get_surface_height_at"))
	_heat = tree.get_first_node_in_group(&"heat_field")
	if not is_instance_valid(_sky):
		_sky = tree.get_first_node_in_group(&"weather_source")
		if _sky and _sky.has_signal(&"thundered") and not _sky.thundered.is_connected(_on_thunder):
			_sky.thundered.connect(_on_thunder)
	# 石头、房屋、桥，还有你指定的地方
	perches.clear()
	for n in tree.get_nodes_in_group(&"wildlife_perch") + tree.get_nodes_in_group(&"no_grass"):
		if n is Node3D and n.is_visible_in_tree() and not n.has_meta(&"tree_trunks") and n.global_position.distance_squared_to(eye) < 45.0 * 45.0:
			perches.append(n.global_position)
	_calls.look_around(1.0 - exp(_count_trees(eye, 50.0) / -30.0) if _trees else 0.7)


func _on_thunder(distance: float) -> void:
	if distance < 1200.0:
		startle(eye, 60.0)
		_calls.thunder()


## 盯着会动的东西：被草地插件跟踪的物体（小球、角色……）、wildlife_threat 组里的节点，还有火。
func _watch_movers(gap: float) -> void:
	var seen := {}
	for n in get_tree().get_nodes_in_group(&"grass_interactor") + get_tree().get_nodes_in_group(&"wildlife_threat"):
		if not (n is Node3D and n.is_visible_in_tree()):
			continue
		var at: Vector3 = n.global_position
		var m: Dictionary = _movers.get(n, {at = at, speed = 0.0})
		var step: float = at.distance_to(m.at)
		m.speed = lerpf(m.speed, minf(step / gap, 30.0), 0.5) if step < 4.0 else 0.0      # 一下子挪出很远是瞬移，不是跑得快
		m.at = at
		seen[n] = m
	_movers = seen
	_near = seen.keys()
	_near.sort_custom(func(a: Node3D, b: Node3D) -> bool: return eye.distance_squared_to(a.global_position) < eye.distance_squared_to(b.global_position))
	_near.resize(mini(_near.size(), 2))
	fires.clear()
	for n in get_tree().get_nodes_in_group(&"sound_source"):       # 声音插件用的同一份清单
		if n.is_in_group(&"water_surface"):
			continue
		for s: Dictionary in n.get_sounds(eye):
			if s.kind == &"fire" and s.strength > 0.15 and eye.distance_squared_to(s.position) < 60.0 * 60.0:
				fires.append({id = s.id, position = s.position, size = s.size})
	fires.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return eye.distance_squared_to(a.position) < eye.distance_squared_to(b.position))
	scares.clear()
	scares.append(Vector4(eye.x, eye.y, eye.z, 1.8))
	for m: Dictionary in _movers.values():
		scares.append(Vector4(m.at.x, m.at.y, m.at.z, scare_distance * clampf(0.42 + m.speed * 0.26, 0.42, 2.2)))
	for f in fires.slice(0, 8):
		scares.append(Vector4(f.position.x, f.position.y, f.position.z, 3.0 + f.size * 1.5))
	_moths.gather()


## 昆虫会躲开的东西，最多四个：离镜头最近的两个会动的，加上最近的火。会动的每帧都要更新位置。
func _push_threats() -> void:
	var count := 0
	for n in _near:
		if is_instance_valid(n) and _movers.has(n):
			var p := (n as Node3D).global_position
			_threats[count] = Vector4(p.x, p.y, p.z, 0.9 + minf(_movers[n].speed * 0.12, 0.8))
			count += 1
	for f in fires:
		if count >= 4:
			break
		_threats[count] = Vector4(f.position.x, f.position.y, f.position.z, clampf(f.size * 0.9, 1.5, 4.0))
		count += 1
	for s in _swarms:
		if s.level > 0.0:
			s.material.set_shader_parameter(&"threats", _threats)
			s.material.set_shader_parameter(&"threat_count", count)


func is_in_view(p: Vector3) -> bool:
	return _camera != null and _camera.is_position_in_frustum(p)


# ------------------------------------------------------------------ 地面

## 从高处往下找地面，屋顶、桥面也算。跳过会动的物体和树干。
func _probe(x: float, z: float) -> Dictionary:
	var space := get_world_3d().direct_space_state
	_ray.from = Vector3(x, eye.y + 120.0, z)
	_ray.to = Vector3(x, eye.y - 200.0, z)
	_ray.collision_mask = ground_layers
	var skip: Array[RID] = []
	_ray.exclude = skip
	for guard in 5:
		var hit := space.intersect_ray(_ray)
		if hit.is_empty():
			return hit
		var body: Object = hit.collider
		if body is RigidBody3D or body is CharacterBody3D or body is AnimatableBody3D or body is Node and body.has_meta(&"tree_trunks"):
			skip.append(hit.rid)
			_ray.exclude = skip
			continue
		return hit
	return {}


## 在不在 area 划定的范围里。
func is_inside(p: Vector3) -> bool:
	if area.x <= 0.0 or area.y <= 0.0:
		return true
	var q := to_local(p)
	return absf(q.x) <= area.x * 0.5 and absf(q.z) <= area.y * 0.5


## 这一处的情形：{ok, at 地面, slope 坡度, grass 草有多密, depth 水深, top 水面或草尖离地多高（光地上是 0）}
func survey(x: float, z: float) -> Dictionary:
	var p := Vector3(x, eye.y, z)
	var out := {ok = false, at = p, slope = Vector2.ZERO, grass = 0.0, depth = 0.0, top = 0.0}
	if not is_inside(p):
		return out
	for f in _grass:
		var fuel: float = f.get_fuel_at(p) if is_instance_valid(f) else 0.0
		if fuel > 0.0:
			var y: float = f.get_height_at(p)
			out.ok = true
			out.grass = fuel
			out.at = Vector3(x, y, z)
			out.slope = Vector2(f.get_height_at(p + Vector3(1.0, 0.0, 0.0)) - y, f.get_height_at(p + Vector3(0.0, 0.0, 1.0)) - y)
			out.top = (f.get_blade_height() if f.has_method(&"get_blade_height") else 0.3) * 0.95
			break
	if not out.ok:
		var hit := _probe(x, z)
		if hit.is_empty():
			return out
		var n: Vector3 = hit.normal
		out.ok = true
		out.at = hit.position
		out.slope = Vector2(-n.x, -n.z) / maxf(n.y, 0.4)
	for w in _waters:
		if is_instance_valid(w):
			var depth: float = w.get_depth_at(out.at)
			if depth > out.depth:
				out.depth = depth
				out.top = maxf(w.get_surface_height_at(out.at) - out.at.y, 0.0)
				out.slope = Vector2.ZERO
	return out


func survey_height(x: float, z: float) -> float:
	var hit := _probe(x, z)
	var y: float = hit.position.y if hit else eye.y - 2.0
	for w in _waters:
		if is_instance_valid(w) and hit and w.get_depth_at(hit.position) > 0.0:
			y = maxf(y, w.get_surface_height_at(hit.position))
	return y


## 附近树冠有多高，没有树时返回 -INF。
func canopy_at(x: float, z: float) -> float:
	var top := -INF
	for f in _trees:
		if is_instance_valid(f):
			for i: int in f.get_trees_near(Vector3(x, 0.0, z), 4.5):
				var s: Dictionary = f.get_tree_shape(i)
				if s and Vector2(s.position.x - x, s.position.z - z).length() < s.crown_radius * 0.8 + 1.5:
					top = maxf(top, s.position.y + s.height * 0.95)
	return top


## 这里烧着，或者已经烧光了。
func is_scorched(at: Vector3) -> bool:
	return is_instance_valid(_heat) and (_heat.is_burning_at(at) or _heat.is_burnt_at(at))


## 场景里有没有认得出树长在哪儿的插件。
func has_trees() -> bool:
	return not _trees.is_empty()


## 这一处有多适合某种昆虫（0 起，1 左右算很适合）。
func judge(kind: StringName, spot: Dictionary) -> float:
	if not spot.ok or is_scorched(spot.at):
		return 0.0
	var at: Vector3 = spot.at
	var meadow: bool = spot.grass > 0.0 or _grass.is_empty()      # 没有草地插件时，把所有地面都当成草地
	match kind:
		&"butterfly":
			if spot.depth > 0.0:
				return 0.0
			return (0.8 if meadow else 0.25) * (0.5 if _count_trees(at, 4.5) > 1 else 1.0)
		&"dragonfly":
			if spot.depth > 0.0:
				return 1.0
			return 0.75 if _near_water(at, 5.0) else (0.16 if meadow else 0.05)
		&"firefly":
			for f in fires:
				if at.distance_squared_to(f.position) < 20.0:
					return 0.0          # 火光跟前不来
			return (0.6 if meadow else 0.25) + (0.3 if _count_trees(at, 9.0) > 0 else 0.0) + (0.3 if _near_water(at, 8.0) else 0.0)
		&"caller":              # 草里叫的虫
			return 0.0 if spot.depth > 0.0 else (1.0 if meadow else 0.15)
	return 0.0


func _count_trees(at: Vector3, reach: float) -> int:
	var n := 0
	for f in _trees:
		if is_instance_valid(f):
			n += f.get_trees_near(at, reach).size()
	return n


func _near_water(at: Vector3, reach: float) -> bool:
	for w in _waters:
		if is_instance_valid(w) and w.has_method(&"get_nearest_point"):
			var p: Vector3 = w.get_nearest_point(at)
			if Vector2(p.x - at.x, p.z - at.z).length_squared() < reach * reach:
				return true
	return false


# ------------------------------------------------------------------ 小鸟的落脚点

## 随机挑一棵树：离 near 至少 from 米、至多 to 米，离 danger 远一些。找不到返回空的。
func pick_tree(near: Vector3, from: float, to: float, danger: Vector3) -> Dictionary:
	for guard in 6:
		if _trees.is_empty():
			break
		var f: Node = _trees.pick_random()
		if not is_instance_valid(f):
			continue
		var way := Vector2.from_angle(randf() * TAU) * randf_range(from, to)
		var at := near + Vector3(way.x, 0.0, way.y)
		var ids: PackedInt32Array = f.get_trees_near(at, 7.0)
		if ids.is_empty():
			continue
		var i := ids[randi() % ids.size()]
		var s: Dictionary = f.get_tree_shape(i)
		if s.is_empty() or danger.is_finite() and s.position.distance_to(danger) < 12.0:
			continue
		if is_scorched(s.position):
			continue
		s.field = f
		s.index = i
		return s
	return {}


## 这棵树上能停 count 只鸟的枝头。
func branches_of(tree: Dictionary, count: int) -> PackedVector3Array:
	var out := PackedVector3Array()
	if tree.field.has_method(&"get_perches"):
		var all := Array(tree.field.get_perches(tree.index))
		all.shuffle()
		return PackedVector3Array(all.slice(0, count))
	for i in count:        # 别的树木插件：停在树冠外沿
		var a := randf() * TAU
		var h := randf_range(0.55, 0.9)
		var r: float = tree.crown_radius * sqrt(1.0 - pow(absf(h - 0.6) / 0.45, 2.0)) * 0.7
		out.append(tree.position + Vector3(cos(a) * r, tree.height * h, sin(a) * r))
	return out


## 在 at 周围 spread 米内找 count 个站得住的地方，不进草丛、不下水。open 时要的是平地，否则是石头、屋顶。
func open_seats(at: Vector3, spread: float, count: int, open: bool) -> PackedVector3Array:
	var out := PackedVector3Array()
	var level := NAN
	var gap := spread * randf_range(0.15, 0.30)
	var turn := randf() * TAU
	for i in count * 4:            # 从中间一圈圈往外找；外面站不下，第二遍往空隙里挤
		if out.size() >= count:
			break
		var again := i >= count * 2
		var k := i % (count * 2)
		var o := Vector2.from_angle(turn + k * 2.4 + float(again)) * gap * sqrt(k) * randf_range(0.85, 1.15) * (0.6 if again else 1.0)
		var hit := _probe(at.x + o.x, at.z + o.y)
		if hit.is_empty() or (hit.normal as Vector3).y < (0.9 if open else 0.7):
			continue
		var p: Vector3 = hit.position
		if is_nan(level):
			level = p.y
			if open and (p.y > eye.y + 6.0 or _is_in_grass(p)):
				return out
		if absf(p.y - level) > 0.8 or _is_in_grass(p):
			continue
		var unfit := false
		for w in _waters:
			unfit = unfit or is_instance_valid(w) and w.get_depth_at(p) > 0.0 and p.y < w.get_surface_height_at(p) + 0.02
		for q in out:
			unfit = unfit or p.distance_squared_to(q) < 0.04          # 别叠在一起
		if not unfit:
			out.append(p)
	return out


func _is_in_grass(p: Vector3) -> bool:
	for f in _grass:
		if is_instance_valid(f) and f.get_fuel_at(p) > 0.0 and p.y < f.get_height_at(p) + 0.35:
			return true
	return false


# ------------------------------------------------------------------ 设置

func _set_quality(v: Quality) -> void:
	quality = v
	if _nodes:
		_build()


func _set_style(v: Style) -> void:
	style = v
	for m in _materials:
		m.set_shader_parameter(&"look", v)


func _reset(kind: StringName) -> void:
	for s in _swarms:
		if s.kind == kind:
			s.reset()


func _set_amount(v: float) -> void:
	amount = v
	for s in _swarms:
		s.reset()


func _set_calls_bus(v: StringName) -> void:
	calls_bus = v
	if _calls:
		_calls.set_bus(v)


func _set_own_calls(v: Dictionary[String, AudioStream]) -> void:
	own_calls = v
	if _calls:
		_calls.reload()


func _set_butterflies(v: float) -> void: butterflies = v; _reset(&"butterfly")
func _set_dragonflies(v: float) -> void: dragonflies = v; _reset(&"dragonfly")
func _set_fireflies(v: float) -> void: fireflies = v; _reset(&"firefly")
