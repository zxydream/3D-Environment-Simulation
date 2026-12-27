@tool
@icon("icons/river.svg")
class_name River3D
extends Path3D
## 沿曲线流动的河。用编辑器自带的曲线工具画出河道，河面、流向、泡沫和浮力自动生成。
##
## [b]为什么在低端设备上也不慢[/b][br]
## · 水深、流向、泡沫位置在载入时烘焙成一张小贴图，着色器直接查表[br]
## · 折射和河底光斑由水面着色器自己推算，不复制整屏画面，也不读取深度缓冲（只有"高"画质才会）[br]
## · 涟漪只在有物体入水时模拟，平静后自动休眠[br]
## · 河面按段切分，看不到的部分不绘制，远处的自动换成低档（[member lod_distance]）

## 河面生成完毕。
signal rebuilt
## 有物体砸进水里。可以在这里播放水声、水花粒子。
signal splashed(world_position: Vector3, speed: float)
## 河面完全封冻，可以在上面走了；或者重新化开了。
signal frozen_changed(frozen: bool)

enum Quality {
	LOW,     ## 低端 / 手机：深水处不透明，几乎没有额外开销
	MEDIUM,  ## 推荐：波纹更细腻，能隐约看到水下的物体
	HIGH,    ## 桌面显卡：真实的屏幕折射和倒影，能看清水下的物体
}
enum Bed {
	TERRAIN,  ## 贴合下方真实的河床：自动探测水深，以及露出水面的石头、桥墩
	VIRTUAL,  ## 虚拟河床：不用挖地形，直接铺在平地上，也有看得到底的深度感
}
enum Style { CUSTOM, CLEAR_STREAM, DEEP_GREEN, MUDDY, TOON, LOW_POLY, GLOW }

const STYLE_FILES: Array[StringName] = [&"", &"clear_stream", &"deep_green", &"muddy", &"toon", &"low_poly", &"glow"]
const STYLE_PRESETS: Array[RiverLook] = [      # 顺序与 Style 一致。随脚本一起载入，切换风格时不用读文件
	null,
	preload("presets/clear_stream.tres"), preload("presets/deep_green.tres"), preload("presets/muddy.tres"),
	preload("presets/toon.tres"), preload("presets/low_poly.tres"), preload("presets/glow.tres"),
]
const STYLE_NAMES: PackedStringArray = ["自定义", "清澈溪流", "幽深碧水", "浑黄河水", "旷野卡通", "低多边形", "夜光幻境"]

const SHADERS := {
	&"low": preload("shaders/river_low.gdshader"),
	&"medium": preload("shaders/river_medium.gdshader"),
	&"high": preload("shaders/river_high.gdshader"),
	&"toon": preload("shaders/river_toon.gdshader"),
	&"low_poly": preload("shaders/river_low_poly.gdshader"),
	# 低档的不透明层，与上面的同名着色器搭配使用
	&"low_solid": preload("shaders/river_low_solid.gdshader"),
	&"toon_solid": preload("shaders/river_toon_solid.gdshader"),
	&"low_poly_solid": preload("shaders/river_low_poly_solid.gdshader"),
}
const SIM_SHADER := preload("shaders/river_ripple_sim.gdshader")
const NORMAL_SHADER := preload("shaders/river_ripple_normal.gdshader")
const RIPPLES := preload("textures/water_ripples.png")
const CAUSTICS := preload("textures/water_caustics.png")
const BED := preload("textures/river_bed.jpg")

const MAX_BODIES := 16
const MAX_DROPS := 8
const CHUNK := 8.0             # 每段河面的最短长度（米）。宽河的分段更长，每块接近正方形
const MAX_CHUNKS := 64         # 很长的河改为加长每段，绘制次数有上限
const LANE := 24.0             # 很宽的河横向也分块，每块最宽这么多米
const FAR_ERROR := 0.02        # 远处网格变稀后，允许偏离原来位置多少米
const REFERENCE_FOV := 50.0    # 换档距离以这个视角为准
const MAX_TEXELS := 60000      # 河道贴图的上限，控制烘焙时间
const RAYS_PER_FRAME := 12000
const ICE_MAX := 1.5
const ICE_WALK := 1.0            # 结到这个程度能走人，化到 0.9 以下又不能走
const NOWHERE := Vector2(INF, INF)

# 以下几项与着色器里的同名常量一致
const MEAN_FLOW := 0.8
const WAVES: Array[Vector2] = [Vector2(0.92, 3.58), Vector2(-2.99, 5.18), Vector2(7.18, 5.39)]
const WAVE_SHARE: Array[float] = [0.50, 0.32, 0.18]

# 重新生成的范围
const STEP_MESH := 1           # 只换网格和材质
const STEP_MAP := 2            # 重算流向和泡沫
const STEP_ALL := 3            # 重新探测河床

## 河宽（米）。
@export_range(0.3, 60.0, 0.05, "suffix:m") var width := 3.0: set = _set_width
## 河宽沿河道的变化：横轴 0–1 是从源头到末端，纵轴是倍率。
@export var width_profile: Curve: set = _set_width_profile
## 流速（米/秒）。0 = 静止的池塘。运行时可随时改。
@export_range(0.0, 8.0, 0.01, "suffix:m/s") var flow_speed := 0.8: set = _set_flow_speed
@export var quality := Quality.MEDIUM: set = _set_quality
## 水的风格。选好后可在 Look 里继续细调，不会改动自带的预设文件。
@export_custom(PROPERTY_HINT_ENUM, "自定义,清澈溪流,幽深碧水,浑黄河水,旷野卡通,低多边形,夜光幻境", PROPERTY_USAGE_EDITOR)
var style: Style = Style.CLEAR_STREAM: set = _set_style, get = _get_style
## 水的全部外观参数。
@export var look: RiverLook: set = _set_look

@export_group("性能")
## 这个距离以外的河段自动换成低档画面和更稀的网格，过渡是连续的，看不出切换。0 = 不换。
## 运行时可随时改。窄视角（瞄准镜）和正交相机会自动换算。
@export_range(0.0, 300.0, 1.0, "or_greater", "suffix:m") var lod_distance := 40.0: set = _set_lod_distance

@export_group("河床")
@export var bed := Bed.TERRAIN: set = _set_bed
## 虚拟河床的最大水深；贴合地形时，是向下探测的最大深度。
@export_range(0.05, 20.0, 0.01, "suffix:m") var depth := 0.8: set = _set_depth
## 探测河床时检测的物理层。
@export_flags_3d_physics var bed_layers := 1: set = _set_bed_layers
## 河面比河宽多伸出的距离，用来和岸坡相交，岸线由地形决定。
@export_range(0.0, 5.0, 0.05, "suffix:m") var bank_overlap := 0.5: set = _set_bank_overlap
## 岸边留白：高出水面不足这么多的地方不长草（配合 GrassField3D 使用时有效）。
@export_range(0.0, 1.0, 0.01, "suffix:m") var grass_clearance := 0.05: set = _set_grass_clearance

@export_group("互动")
## 物体入水、移动时产生涟漪和泡沫。
@export var ripples := true: set = _set_ripples
## 河很长时，只在镜头附近这么长的一段里模拟涟漪。
@export_range(6.0, 40.0, 1.0, "suffix:m") var ripple_range := 18.0: set = _set_ripple_range
## 涟漪跟随的目标，留空则跟随当前相机。
@export var follow: Node3D
## 让刚体（RigidBody3D）漂浮并被水流带走。
@export var buoyancy := true: set = _set_buoyancy
## 漂浮物相对水的密度：0.5 = 沉下一半，大于 1 会沉底。单个物体可用元数据 water_density 覆盖。
@export_range(0.05, 3.0, 0.01) var float_density := 0.5
## 水对物体的拖拽，越大越快跟上水流。
@export_range(0.0, 10.0, 0.05) var drag := 2.2
## 会与水互动的物理层。
@export_flags_3d_physics var body_layers := 1: set = _set_body_layers

@export_group("天气")
## 跟随天气插件（SkyWeather3D）：雨点涟漪、涨水、变浑、起浪、岸边积雪。场景里没有天气插件时不起作用。
@export var react_to_weather := true: set = _set_react_to_weather
## 下大雨时水位上涨多少。岸边留白（Grass Clearance）最好不小于它，否则岸边的草会被淹到。
@export_range(0.0, 2.0, 0.005, "suffix:m") var rain_rise := 0.04: set = _set_rain_rise
## 气温在零下时河面慢慢结冰：先是岸边和浅滩，然后往河心推进，急流最后。冻实以后可以在上面走。
@export var freezes := true: set = _set_freezes
## 零下 6 ℃ 时，整条河封冻大约要几秒。越冷越快，回暖后以差不多的速度化开。
@export_range(1.0, 1200.0, 1.0, "or_greater", "suffix:s") var freeze_time := 90.0

@export_group("编辑器")
## 在编辑器里预览水流。
@export var preview_in_editor := true
@export_tool_button("重新生成河流", "Reload") var _rebuild_button: Callable = rebuild

var _material: ShaderMaterial
var _solid: ShaderMaterial           # 低档的不透明层。选中、高档时用在远处的河段
var _edge: ShaderMaterial            # 低档的岸边半透明层
var _chunks: Array[RID] = []         # 近处的河段在前，远处用的在后
var _meshes: Array[ArrayMesh] = []
var _near_count := 0
var _radius := PackedFloat32Array()  # 每块从中心到角的距离
var _zoom := 1.0
var _pending := 0
var _building := false
var _rows_dirty := true
var _changed_at := 0                 # 河道最近一次变化的时刻，草地用它判断要不要重新避让
var _settle := -1.0                  # 编辑器里拖动曲线时，停手后再生成

# 河道的横断面（局部坐标）
var _line: Curve3D                   # 去掉重合点的曲线
var _rows := 0
var _step := 0.5
var _length := 0.0
var _pos := PackedVector3Array()
var _dir := PackedVector3Array()
var _side := PackedVector3Array()    # 指向右岸
var _half := PackedFloat32Array()    # 河宽的一半
var _ext := PackedFloat32Array()     # 网格半宽（含伸入岸坡的部分）
var _slope := PackedFloat32Array()   # 坡度
var _bend := PackedFloat32Array()    # 与下一个断面的夹角
var _reach := 1.0                    # 最大的网格半宽，也是河道贴图覆盖的半宽
var _cells := PackedInt32Array()     # 平面网格 -> 最近的横断面，供快速定位
var _cell := 0.3
var _cell_origin := Vector2.ZERO
var _cell_size := Vector2i.ZERO

# 烘焙结果
var _map: ImageTexture
var _map_size := Vector2i.ZERO
var _depths := PackedFloat32Array()
var _data := PackedFloat32Array()    # RG 流向倍率，B 水深，A 泡沫
var _baked_shore := 0.0              # 烘焙时的岸边泡沫宽度
var _rim := 0.1                      # 低档：水深超过它的地方不透明
var _shallow := PackedInt32Array()   # 浅水格子数的二维前缀和，用来快速判断一块河面里有没有浅水
var _measured_from := Transform3D()  # 探测河床时节点的位置
var _no_bed := false

# 天气
var _weather := {}
var _level := 0.0                    # 水位上涨（米）
var _hurry := 1.0                    # 雨后水流加快的倍率
var _storm := 1.0                    # 大风、大雨时浪高的倍率
var _rain_drift := 0.0
var _ice := 0.0                      # 0 没有冰，1 整条封冻，ICE_MAX 冰最厚
var _ice_sent := 0.0
var _ice_body: StaticBody3D          # 封冻以后的冰面。水里的东西冻在冰里
var _ice_level := 0.0                # 封冻那一刻的水位，冰面的碰撞体就在这个高度
var _held: Array[RigidBody3D] = []
var _restoring := {}                 # 读到的冰，等河面建好、物体都回到原位再铺
var _heat := {}                      # 热力图，见 HeatField3D

# 动画
var _drift := Vector4.ZERO
var _cycle := 0.0
var _phase := Vector3.ZERO

# 涟漪
var _state: DrawableTexture2D
var _scratch: DrawableTexture2D
var _touch: DrawableTexture2D
var _sim_first: ShaderMaterial       # 每帧第一步：平移 + 物体 + 传播
var _sim_rest: ShaderMaterial        # 低帧率时补的步数：只有传播
var _finish: ShaderMaterial
var _win_center := Vector2.ZERO      # 河道坐标
var _win_size := Vector2(4.0, 16.0)
var _win_res := Vector2i(64, 256)
var _carry := 0.0                    # 水流带走的、还不足一格的距离
var _follow_wait := 0
var _awake := 0.0
var _touch_on := false
var _wipe := false                   # 下一步先把以前的涟漪清掉
var _drops: Array[Vector4] = []
var _area: Area3D
var _bodies := {}                    # 水里的物体 -> 记录
var _u_now := PackedVector4Array()
var _u_was := PackedVector4Array()
var _u_foam := PackedVector4Array()
var _u_drops := PackedVector4Array()


# ------------------------------------------------------------------ 公开接口

## 重新生成河面并重新探测河床（改了地形或石头后调用）。
func rebuild() -> void:
	_settle = -1.0
	_rows_dirty = true
	_changed_at = Time.get_ticks_usec()
	_request(STEP_ALL)


## 在水面激起一圈涟漪（雨滴、鱼跃、技能……）。
func add_ripple(world_position: Vector3, radius := 0.2, strength := 1.0) -> void:
	var at := locate(world_position)
	if _state and at != NOWHERE and _drops.size() < MAX_DROPS:
		_drops.append(Vector4(at.x, at.y, maxf(radius, 0.05), strength))
		_awake = maxf(_awake, 5.0)


## 该点是否在水面以下。
func is_in_water(world_position: Vector3) -> bool:
	return _ice_body == null and get_depth_at(world_position) > 0.0 and world_position.y < get_surface_height_at(world_position)


## 该点对应的水面高度（世界坐标）；不在河道范围内时返回 -INF。
func get_surface_height_at(world_position: Vector3) -> float:
	var at := locate(world_position)
	if at == NOWHERE:
		return -INF
	return _top_at(at) + _wave_at(at)


## 该点的水深（米）；岸上或河道外返回 0。
func get_depth_at(world_position: Vector3) -> float:
	var at := locate(world_position)
	return maxf(_map_at(at).z, 0.0) if at != NOWHERE else 0.0


## 该点的水流速度（世界坐标，米/秒），含绕开石头的转向。
func get_flow_at(world_position: Vector3) -> Vector3:
	var at := locate(world_position)
	return _flow_at(at) if at != NOWHERE else Vector3.ZERO


## 世界坐标 -> 河道坐标：x = 离中线的距离（右岸为正），y = 离源头的距离。不在附近时返回 NOWHERE。
func locate(world_position: Vector3) -> Vector2:
	if not _ensure_rows():
		return NOWHERE
	var p := to_local(world_position)
	var c := Vector2i(((Vector2(p.x, p.z) - _cell_origin) / _cell).floor())
	if c.x < 0 or c.y < 0 or c.x >= _cell_size.x or c.y >= _cell_size.y:
		return NOWHERE
	var row := _cells[c.y * _cell_size.x + c.x]
	if row < 0:
		return NOWHERE
	var s := row * _step
	for i in 2:
		var d := _sample(_dir, s)
		s = clampf(s + (p - _sample(_pos, s)).dot(Vector3(d.x, 0.0, d.z).normalized()), 0.0, _length)
	return Vector2((p - _sample(_pos, s)).dot(_sample(_side, s).normalized()), s)


## 水面上离该点最近的位置（世界坐标）。离河多远都可以。
func get_nearest_point(world_position: Vector3) -> Vector3:
	if not _ensure_rows():
		return global_position
	var p := to_local(world_position)
	var stride := maxi(ceili(sqrt(_rows)), 1)      # 先隔几行粗找，再在附近细找
	var best := 0
	for i in range(0, _rows, stride):
		if p.distance_squared_to(_pos[i]) < p.distance_squared_to(_pos[best]):
			best = i
	for i in range(maxi(best - stride, 0), mini(best + stride + 1, _rows)):
		if p.distance_squared_to(_pos[i]) < p.distance_squared_to(_pos[best]):
			best = i
	var side := _side[best].normalized()
	return to_global(_pos[best] + side * clampf((p - _pos[best]).dot(side), -_half[best], _half[best]))


## 声音插件用它知道水声从哪里来、有多响：流得越急、河越宽越响，结了冰就闷下去。
func get_sounds(listener: Vector3) -> Array[Dictionary]:
	if not is_visible_in_tree() or not _ensure_rows():
		return []
	var ice := clampf(_ice, 0.0, 1.0)
	var rush := flow_speed * _hurry
	var strength := clampf(0.25 + 0.55 * rush, 0.0, 1.5) * smoothstep(0.02, 0.3, rush) * (1.0 - 0.94 * smoothstep(0.3, 1.0, ice))
	return [{kind = &"river", id = get_instance_id(), position = get_nearest_point(listener), strength = strength, size = 1.5 + width * 0.6,
			reach = 30.0 + width * 4.0, pitch = clampf(1.12 - width * 0.02 + 0.06 * rush, 0.8, 1.2) * (1.0 - 0.25 * ice)}]


## 结冰的进度：0 没有冰，1 整条河封冻。可以直接设，例如读档时。
func get_ice() -> float:
	return minf(_ice, 1.0)


func set_ice(amount: float) -> void:
	_ice = clampf(amount, 0.0, ICE_MAX)
	_apply_ice()


## 是不是冻实了，能在上面走。
func is_frozen() -> bool:
	return _ice_body != null


## 还在探测河床、生成河面。
func is_building() -> bool:
	return _pending != 0 or _building


## 交出会变化的状态：冰结到哪一步、冻住了谁、水流到了哪里。水位、水色跟着天气走，不必存。
func save_state() -> Dictionary:
	var held := PackedStringArray()
	for body in _held:
		if is_instance_valid(body) and body.is_inside_tree():
			held.append(str(get_path_to(body)))
	return {
		ice = _ice, solid = _ice_body != null, ice_level = _ice_level, held = held,
		drift = _drift, cycle = _cycle, phase = _phase, rain_drift = _rain_drift,
	}


## 恢复 save_state() 交出的状态，立刻到位。
func load_state(from: Dictionary) -> void:
	_drift = from.get("drift", _drift)
	_cycle = from.get("cycle", _cycle)
	_phase = from.get("phase", _phase)
	_rain_drift = from.get("rain_drift", _rain_drift)
	_ice = clampf(from.get("ice", 0.0), 0.0, ICE_MAX)
	_ice_sent = _ice
	if _material:
		_set_param(&"ice", _ice)
		_advance(0.0)
	_restoring = {solid = from.get("solid", _ice >= ICE_WALK), level = from.get("ice_level", _level), held = from.get("held", PackedStringArray())}
	_restore_ice.call_deferred()


## 供草地插件调用：水里不长草。
func blocks_grass_at(world_position: Vector3) -> bool:
	var at := locate(world_position)
	if at == NOWHERE:
		return false
	if bed == Bed.VIRTUAL:
		return absf(at.x) < _value(_half, at.y) * 0.97
	return absf(at.x) < _value(_ext, at.y) and world_position.y < to_global(_sample(_pos, at.y)).y + grass_clearance


## 河道的包围盒（世界坐标）。
func get_bounds() -> AABB:
	if not _ensure_rows():
		return AABB(global_position, Vector3.ZERO)
	var box := AABB(_pos[0], Vector3.ZERO)
	for p in _pos:
		box = box.expand(p)
	return global_transform * box.grow(_reach)


## 各风格的显示名称，顺序与 Style 一致，方便做下拉菜单。
static func style_names() -> PackedStringArray:
	return STYLE_NAMES


func get_statistics() -> Dictionary:
	return {length = _length, chunks = _near_count, map = _map_size, bodies = _bodies.size(), rippling = _awake > 0.0, ripple_map = _win_res}


# ------------------------------------------------------------------ 生命周期

func _init() -> void:
	set_notify_transform(true)
	curve_changed.connect(_on_shape_changed)
	for a in [_u_now, _u_was, _u_foam]:
		a.resize(MAX_BODIES)
	_u_drops.resize(MAX_DROPS)


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_ENTER_WORLD:
			add_to_group(&"grass_blocker")
			add_to_group(&"weather_listener")
			add_to_group(&"water_surface")
			add_to_group(&"sound_source")
			add_to_group(&"heat_listener")
			add_to_group(&"saveable")
			_get_look()
			rebuild()
		NOTIFICATION_EXIT_WORLD, NOTIFICATION_PREDELETE:
			_free_chunks()
		NOTIFICATION_TRANSFORM_CHANGED:
			for rid in _chunks:
				RenderingServer.instance_set_transform(rid, global_transform)
			if Engine.is_editor_hint() and not global_transform.is_equal_approx(_measured_from):
				_on_shape_changed()
		NOTIFICATION_VISIBILITY_CHANGED:
			for rid in _chunks:
				RenderingServer.instance_set_visible(rid, is_visible_in_tree())


func _get_configuration_warnings() -> PackedStringArray:
	if curve == null or curve.point_count < 2:
		return ["请用上方工具栏的曲线工具画出河道，至少需要 2 个点。水从第一个点流向最后一个点。"]
	if _no_bed and bed == Bed.TERRAIN:
		return ["河道下方没有检测到碰撞体，所以没有岸线，水深也都相同。\n请检查：地形是否有 CollisionShape3D、物理层是否与 bed_layers 一致、曲线是否在地形上方附近。\n没有挖河道的平地，把 Bed 改成 Virtual 即可。"]
	return []


func _process(delta: float) -> void:
	if _settle >= 0.0:
		_settle -= delta
		if _settle < 0.0:
			rebuild()
	if not Engine.is_editor_hint():
		_update_ice(delta)
	if _material == null or not is_visible_in_tree():
		return
	if Engine.is_editor_hint() and not preview_in_editor:
		return
	_advance(delta)
	if lod_distance > 0.0 and not Engine.is_editor_hint():
		var zoom := _view_zoom()
		if absf(zoom / _zoom - 1.0) > 0.05:
			_zoom = zoom
			_update_lod()
	if ripples and _state and not Engine.is_editor_hint() and (_ice_body == null or _touch_on):
		_update_ripples(delta)


func _on_shape_changed() -> void:
	_rows_dirty = true
	_changed_at = Time.get_ticks_usec()
	if Engine.is_editor_hint():
		_settle = 0.25    # 拖动曲线时不反复生成，停手后再更新
	else:
		_request(STEP_ALL)


func _request(step: int) -> void:
	_pending = maxi(_pending, step)
	_flush.call_deferred()


func _flush() -> void:
	if _pending == 0 or _building or not is_inside_tree():
		return
	var step := _pending
	_pending = 0
	_building = true
	update_configuration_warnings()
	if not _ensure_rows():
		_free_chunks()
		_building = false
		return
	if step >= STEP_ALL or _depths.is_empty():
		await _measure_bed()
	if step >= STEP_MAP and is_inside_tree():
		await _bake_map()
	if not is_inside_tree():
		_building = false
		_pending = STEP_ALL
		return
	# 专用服务器没有画面，但浮力和查询接口仍然需要河道数据
	if DisplayServer.get_name() != "headless":
		_build_material()
		_build_chunks()
		_build_ripples()
	_build_area()
	_building = false
	_restore_ice()
	get_tree().call_group(&"grass_field", &"on_blocker_changed", self, _changed_at)
	rebuilt.emit()
	if _pending:
		_flush.call_deferred()


# ------------------------------------------------------------------ 河道断面

func _ensure_rows() -> bool:
	if not _rows_dirty:
		return _rows > 1
	_rows_dirty = false
	_rows = 0
	if curve == null or curve.point_count < 2:
		return false
	_line = curve
	for i in range(curve.point_count - 1, 0, -1):
		if curve.get_point_position(i).distance_squared_to(curve.get_point_position(i - 1)) < 1e-8:
			if _line == curve:
				_line = curve.duplicate()
			_line.remove_point(i)
	if _line.point_count < 2 or _line.get_baked_length() < 0.2:
		return false
	_length = _line.get_baked_length()
	var n := maxi(ceili(_length / clampf(width / 10.0, 0.12, 0.6)) + 1, 3)
	_step = _length / (n - 1)
	_pos.resize(n)
	_dir.resize(n)
	_side.resize(n)
	_half.resize(n)
	_ext.resize(n)
	_slope.resize(n)
	_bend.resize(n)
	for i in n:
		_pos[i] = _line.sample_baked(i * _step, true)
	var flat := Vector3.FORWARD
	for i in n:
		var d := _pos[mini(i + 1, n - 1)] - _pos[maxi(i - 1, 0)]
		if Vector2(d.x, d.z).length_squared() > 1e-8:
			flat = Vector3(d.x, 0.0, d.z)
		_dir[i] = d.normalized() if d.length_squared() > 1e-8 else flat.normalized()
		_side[i] = flat.normalized().cross(Vector3.UP)
		_slope[i] = maxf(-d.y / maxf(flat.length(), 1e-4), 0.0)
	for i in n:
		_bend[i] = _dir[i].angle_to(_dir[mini(i + 1, n - 1)])
	var overlap := bank_overlap if bed == Bed.TERRAIN else 0.12
	for i in n:
		var k := width_profile.sample_baked(float(i) / (n - 1)) if width_profile else 1.0
		_half[i] = maxf(width * 0.5 * k, 0.05)
		_ext[i] = _half[i] + overlap
	# 急弯内侧收窄，避免河面自己折叠：相邻两个断面不能在网格范围内相交
	for i in n - 1:
		var turn := _side[i].angle_to(_side[i + 1])
		if turn > 1e-4:
			var room := 0.88 * _step / turn
			for j in range(maxi(i - 1, 0), mini(i + 3, n)):
				_ext[j] = minf(_ext[j], room)
	for i in range(1, n):
		_ext[i] = minf(_ext[i], _ext[i - 1] + _step * 0.6)
	for i in range(n - 2, -1, -1):
		_ext[i] = minf(_ext[i], _ext[i + 1] + _step * 0.6)
	_reach = 0.0
	for e in _ext:
		_reach = maxf(_reach, e)
	_rows = n
	_index_rows()
	return true


## 建一张平面网格，记录每格离哪个断面最近。查询水面、草地避让都靠它，与河长无关。
func _index_rows() -> void:
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for p in _pos:
		lo = lo.min(Vector2(p.x, p.z))
		hi = hi.max(Vector2(p.x, p.z))
	var pad := Vector2.ONE * (_reach + 0.5)
	_cell = clampf(width / 8.0, 0.2, 0.8)
	_cell_origin = lo - pad
	_cell_size = Vector2i(((hi - lo + pad * 2.0) / _cell).ceil()) + Vector2i.ONE
	_cells.resize(_cell_size.x * _cell_size.y)
	_cells.fill(-1)
	var best := PackedFloat32Array()
	best.resize(_cells.size())
	best.fill(INF)
	for i in _rows:
		var e := _ext[i] + 0.4
		var x := -e
		while x <= e:
			var p := _pos[i] + _side[i] * x
			var c := Vector2i(((Vector2(p.x, p.z) - _cell_origin) / _cell).floor())
			if c.x >= 0 and c.y >= 0 and c.x < _cell_size.x and c.y < _cell_size.y:
				var k := c.y * _cell_size.x + c.x
				if absf(x) < best[k]:
					best[k] = absf(x)
					_cells[k] = i
			x += _cell * 0.6


func _sample(a: PackedVector3Array, s: float) -> Vector3:
	var f := clampf(s / _step, 0.0, _rows - 1.0)
	var i := mini(int(f), _rows - 2)
	return a[i].lerp(a[i + 1], f - i)


func _value(a: PackedFloat32Array, s: float) -> float:
	var f := clampf(s / _step, 0.0, _rows - 1.0)
	var i := mini(int(f), _rows - 2)
	return lerpf(a[i], a[i + 1], f - i)


## 河道贴图在该处的值：流向倍率 xy、水深 z、泡沫 w。
func _map_at(at: Vector2) -> Vector4:
	if _data.is_empty():
		return Vector4(0.0, 1.0, depth, 0.0)
	var x := int((at.x / _reach * 0.5 + 0.5) * _map_size.x)
	if x < 0 or x >= _map_size.x:
		return Vector4.ZERO
	var i := (clampi(int(at.y / _length * _map_size.y), 0, _map_size.y - 1) * _map_size.x + x) * 4
	return Vector4(_data[i], _data[i + 1], _data[i + 2] + _level, _data[i + 3])


## 平静时的水面高度（世界坐标）。
func _top_at(at: Vector2) -> float:
	return to_global(_sample(_pos, at.y)).y + _level


func _flow_at(at: Vector2) -> Vector3:
	var m := _map_at(at)
	if m.z <= 0.0:
		return Vector3.ZERO
	return global_basis * (_sample(_side, at.y) * m.x + _sample(_dir, at.y) * m.y) * flow_speed * _hurry * (1.0 - clampf(_ice, 0.0, 1.0))


## 与着色器里的起伏完全一致，漂浮物才会贴着水面。
func _wave_at(at: Vector2) -> float:
	var h := 0.0
	for i in 3:
		h += sin(at.dot(WAVES[i]) - _phase[i]) * WAVE_SHARE[i]
	var m := _map_at(at)
	return h * _get_look().wave_height * _storm * smoothstep(0.0, 0.3, m.z - _level) * (1.0 + 2.0 * m.w) * (1.0 - clampf(_ice, 0.0, 1.0))


# ------------------------------------------------------------------ 烘焙：水深、流向、泡沫

func _measure_bed() -> void:
	_set_solid(false)      # 冰面会挡住探测河床的射线
	_measured_from = global_transform
	var gap := maxf(0.11, sqrt(_reach * 2.0 * _length / MAX_TEXELS))
	_map_size = Vector2i(clampi(ceili(_reach * 2.0 / gap), 20, 160), clampi(ceili(_length / gap), 16, 2048))
	var fresh := PackedFloat32Array()
	fresh.resize(_map_size.x * _map_size.y)
	if bed == Bed.TERRAIN:
		# 等物理世界里有了碰撞体再探测
		await get_tree().physics_frame
		if is_inside_tree():
			await get_tree().physics_frame
		await _probe_terrain(fresh)
	else:
		_shape_virtual_bed(fresh)
	_depths = fresh


## 从上往下打射线：低于水面的是河床，高于水面的是岸或石头。
func _probe_terrain(out: PackedFloat32Array) -> void:
	var w := _map_size.x
	var h := _map_size.y
	var query := PhysicsRayQueryParameters3D.new()
	query.collision_mask = bed_layers
	var above := PhysicsRayQueryParameters3D.new()
	above.collision_mask = bed_layers
	above.hit_back_faces = false       # 从地面以下往上看不到地形，但看得到桥底
	above.hit_from_inside = true       # 起点在桥墩、石头里面：不是水
	var skip: Array[RID] = []
	var g := global_transform
	var found := false
	var batch := maxi(RAYS_PER_FRAME / w, 1)
	for y in h:
		if y > 0 and y % batch == 0:
			await get_tree().physics_frame    # 很长的河分几帧探测，不卡画面
		if not is_inside_tree():
			return
		var space := get_world_3d().direct_space_state
		var s := (y + 0.5) / h * _length
		var c := _sample(_pos, s)
		var side := _sample(_side, s).normalized()
		var e := _value(_ext, s)
		for x in w:
			var p := g * (c + side * clampf(((x + 0.5) / w * 2.0 - 1.0) * _reach, -e, e))
			query.from = p + Vector3.UP * 4.0
			query.to = p - Vector3.UP * (depth + 0.5)
			var hit := _first_fixed(space, query, skip)
			if hit and hit.position.y > p.y + 0.05:
				# 水面和上方物体之间有空隙，说明是桥或树枝，不是岸
				above.from = p + Vector3.UP * 0.03
				above.to = p + Vector3.UP * 4.1
				var over := _first_fixed(space, above, skip)
				if over and over.position.y > p.y + 0.08:
					query.from = over.position - Vector3.UP * 0.02
					hit = _first_fixed(space, query, skip)
			out[y * w + x] = p.y - (hit.position as Vector3).y if hit else depth
			found = found or not hit.is_empty()
	_no_bed = not found
	update_configuration_warnings()


## 忽略会动的物体，只看静态地形。
func _first_fixed(space: PhysicsDirectSpaceState3D, query: PhysicsRayQueryParameters3D, skip: Array[RID]) -> Dictionary:
	query.exclude = skip
	var hit := space.intersect_ray(query)
	var guard := 0
	while hit and (hit.collider is RigidBody3D or hit.collider is CharacterBody3D or hit.collider is AnimatableBody3D) and guard < 32:
		skip.append(hit.rid)
		query.exclude = skip
		hit = space.intersect_ray(query)
		guard += 1
	return hit


## 不挖地形时的河床：中间深、两侧浅，加一点起伏和弯曲的岸线。
func _shape_virtual_bed(out: PackedFloat32Array) -> void:
	var w := _map_size.x
	var h := _map_size.y
	var noise := FastNoiseLite.new()
	noise.seed = 5
	noise.frequency = 0.22
	noise.fractal_octaves = 3
	for y in h:
		var s := (y + 0.5) / h * _length
		var half := _value(_half, s)
		for x in w:
			var at := ((x + 0.5) / w * 2.0 - 1.0) * _reach
			var edge := half * (0.94 + 0.09 * noise.get_noise_2d(signf(at) * 40.0, s * 2.0))
			var bumps := noise.get_noise_2d(at * 1.6, s * 1.6)
			out[y * w + x] = depth * (1.0 - pow(absf(at) / edge, 2.6)) * (0.86 + 0.34 * bumps)


func _bake_map() -> void:
	# 纯数学计算，放到工作线程；数组按值复制，主线程可以照常使用
	var job := {
		w = _map_size.x, h = _map_size.y, depths = _depths, length = _length, reach = _reach, step = _step,
		half = _half, slope = _slope, width = width, shore = maxf(_get_look().shore_foam, 0.01), data = PackedFloat32Array(),
		rim = 0.0 if bed == Bed.TERRAIN else 0.05 + depth * 0.16, shallow = PackedInt32Array(),
	}
	var id := WorkerThreadPool.add_task(_trace_flow.bind(job), true, "River3D")
	while not WorkerThreadPool.is_task_completed(id):
		if not is_inside_tree():
			break
		await get_tree().process_frame
	WorkerThreadPool.wait_for_task_completion(id)
	_data = job.data
	_rim = job.rim
	_shallow = job.shallow
	_baked_shore = _get_look().shore_foam
	var image := Image.create_from_data(job.w, job.h, false, Image.FORMAT_RGBAF, _data.to_byte_array())
	image.convert(Image.FORMAT_RGBAH)
	_map = ImageTexture.create_from_image(image)


## 由水深推算流向和泡沫：中间快、岸边慢，水绕开石头，泡沫在迎水面产生并向下游拖尾。
static func _trace_flow(job: Dictionary) -> void:
	var w: int = job.w
	var h: int = job.h
	var depths: PackedFloat32Array = job.depths
	var half_row: PackedFloat32Array = job.half
	var slope_row: PackedFloat32Array = job.slope
	var n := w * h
	var ds: float = job.length / h
	var dx: float = 2.0 * job.reach / w
	# 离岸的距离；四面是水的石头单独再算一份；每行左右两岸的位置用来算岸边的减速
	var shore := PackedFloat32Array()
	var rock := PackedFloat32Array()
	var banks := PackedInt32Array()
	banks.resize(h * 2)
	shore.resize(n)
	rock.resize(n)
	shore.fill(1e3)
	rock.fill(1e3)
	for y in h:
		var a := y * w
		var left := 0
		while left < w and depths[a + left] <= 0.0:
			left += 1
		var right := w - 1
		while right >= left and depths[a + right] <= 0.0:
			right -= 1
		banks[y * 2] = left
		banks[y * 2 + 1] = right
		for x in w:
			if depths[a + x] <= 0.0:
				shore[a + x] = 0.0
				if x > left and x < right:
					rock[a + x] = 0.0
		shore[a] = 0.0
		shore[a + w - 1] = 0.0
	_spread(shore, w, h, dx, ds)
	_spread(rock, w, h, dx, ds)

	var data := PackedFloat32Array()
	data.resize(n * 4)
	var trail := PackedFloat32Array()    # 顺流带下来的泡沫
	trail.resize(w)
	var fade := exp(-ds / 1.1)
	var foam_width: float = job.shore
	var step: float = job.step
	var width: float = job.width
	for y in h:
		var f := clampf((y + 0.5) * ds / step, 0.0, half_row.size() - 1.0)
		var row := mini(int(f), half_row.size() - 2)
		var half := lerpf(half_row[row], half_row[row + 1], f - row)
		var steep := lerpf(slope_row[row], slope_row[row + 1], f - row)
		var rapid := smoothstep(0.05, 0.30, steep)
		var speed := (1.0 + minf(steep * 4.0, 2.5)) * clampf(width * 0.5 / half, 0.5, 2.0)
		var broad := minf(half * 0.7, 1.4)
		var next := PackedFloat32Array()
		next.resize(w)
		for x in w:
			var i := y * w + x
			var d := shore[i]
			var r := rock[i]
			var vx := 0.0
			var vy := speed * lerpf(0.18, 1.0, smoothstep(0.0, broad, (minf(x - banks[y * 2], banks[y * 2 + 1] - x) + 0.5) * dx))
			var add := rapid * 0.75
			if r < 1.2:
				# 石头附近：正面的水向两侧绕开，背面变慢并带出泡沫
				var gx := (rock[i + 1 if x < w - 1 else i] - rock[i - 1 if x > 0 else i]) / (2.0 * dx)
				var gy := (rock[i + w if y < h - 1 else i] - rock[i - w if y > 0 else i]) / (2.0 * ds)
				var g := sqrt(gx * gx + gy * gy)
				if g > 1e-3:
					gx /= g
					gy /= g
				var near := exp(-r / 0.32)
				var into := maxf(-vy * gy, 0.0)
				vx = gx * into * near * 1.15 + signf(gx) * 0.35 * into * near
				vy += gy * into * near * 1.05
				vy *= 1.0 - 0.75 * near * maxf(gy, 0.0) + 0.35 * near * absf(gx)
				add = maxf(add, near * (0.35 + 0.75 * into / speed))
			var carried := trail[x] * 0.56 + (trail[maxi(x - 1, 0)] + trail[mini(x + 1, w - 1)]) * 0.22
			next[x] = maxf(add, carried * fade) if depths[i] > 0.0 else 0.0
			var k := i * 4
			data[k] = vx
			data[k + 1] = vy
			data[k + 2] = depths[i]
			data[k + 3] = clampf(maxf(next[x], exp(-d / foam_width) * 0.5), 0.0, 1.0)
		trail = next
	# 流向稍微抹匀，波纹不会在贴图格子之间折出棱角
	for axis in 2:
		var src := data.duplicate()
		var gap := 4 if axis == 0 else w * 4
		for y in h:
			for x in w:
				var k := (y * w + x) * 4
				var a := k - gap if (x > 0 if axis == 0 else y > 0) else k
				var b := k + gap if (x < w - 1 if axis == 0 else y < h - 1) else k
				data[k] = src[k] * 0.5 + (src[a] + src[b]) * 0.25
				data[k + 1] = src[k + 1] * 0.5 + (src[a + 1] + src[b + 1]) * 0.25
	job.data = data
	# 低档的分层：很浅的河整体收窄岸边层，否则到处都是半透明
	if job.rim <= 0.0:
		var deepest := 0.0
		for i in n:
			deepest = maxf(deepest, depths[i])
		job.rim = clampf(deepest * 0.3, 0.05, 0.14)
	var limit: float = job.rim + 0.006
	var sums := PackedInt32Array()
	sums.resize((w + 1) * (h + 1))
	for y in h:
		var run := 0
		for x in w:
			if depths[y * w + x] < limit:
				run += 1
			sums[(y + 1) * (w + 1) + x + 1] = sums[y * (w + 1) + x + 1] + run
	job.shallow = sums


## 两遍扫描求到最近零点的距离（米）。
static func _spread(a: PackedFloat32Array, w: int, h: int, dx: float, ds: float) -> void:
	var dg := sqrt(dx * dx + ds * ds)
	for y in h:
		for x in w:
			var i := y * w + x
			var v := a[i]
			if x > 0:
				v = minf(v, a[i - 1] + dx)
			if y > 0:
				v = minf(v, a[i - w] + ds)
				if x > 0:
					v = minf(v, a[i - w - 1] + dg)
				if x < w - 1:
					v = minf(v, a[i - w + 1] + dg)
			a[i] = v
	for y in range(h - 1, -1, -1):
		for x in range(w - 1, -1, -1):
			var i := y * w + x
			var v := a[i]
			if x < w - 1:
				v = minf(v, a[i + 1] + dx)
			if y < h - 1:
				v = minf(v, a[i + w] + ds)
				if x < w - 1:
					v = minf(v, a[i + w + 1] + dg)
				if x > 0:
					v = minf(v, a[i + w - 1] + dg)
			a[i] = v


# ------------------------------------------------------------------ 材质与网格

func _get_look() -> RiverLook:
	if look == null:
		look = _load_style(Style.CLEAR_STREAM)
	return look


func _load_style(v: Style) -> RiverLook:
	return STYLE_PRESETS[v].duplicate()


func _shader_key() -> StringName:
	if quality == Quality.LOW:
		return StringName(_low_key() + "_solid")
	if _get_look().shading != RiverLook.Shading.REALISTIC:
		return _low_key()
	# 虚拟河床下面没有真实的河底，屏幕折射无从谈起
	return &"high" if quality == Quality.HIGH and bed == Bed.TERRAIN else &"medium"


## 低档岸边层的着色器，加上 _solid 就是不透明层。
func _low_key() -> StringName:
	match _get_look().shading:
		RiverLook.Shading.TOON: return &"toon"
		RiverLook.Shading.LOW_POLY: return &"low_poly"
	return &"low"


func _build_material() -> void:
	if _material == null:
		_material = ShaderMaterial.new()
	var key := _shader_key()
	if _material.shader != SHADERS[key]:
		_material.shader = SHADERS[key]
	_solid = null
	_edge = null
	if quality == Quality.LOW or lod_distance > 0.0:
		_edge = ShaderMaterial.new()
		_edge.shader = SHADERS[_low_key()]
		_solid = _material
		if quality != Quality.LOW:
			_solid = ShaderMaterial.new()
			_solid.shader = SHADERS[StringName(_low_key() + "_solid")]
	_set_param(&"ripple_tex", RIPPLES)
	_set_param(&"caustic_tex", CAUSTICS)
	_set_param(&"river_map", _map)
	_set_param(&"river_length", _length)
	_set_param(&"map_reach", _reach)
	_set_param(&"see_through", 0.45 if bed == Bed.TERRAIN else 0.0)
	_set_param(&"shoal", _rim)
	_set_param(&"edge_fade", 0.03 if bed == Bed.TERRAIN else 0.03 + depth * 0.16)
	_set_param(&"rim", _rim)
	_set_param(&"see_deep", 0.0)
	if quality != Quality.LOW:
		_material.set_shader_parameter(&"rim", 1e9)    # 近处只有一层
		if bed == Bed.TERRAIN:    # 中档在深水处也透出一点真实的河底，能看到水下的物体，又不会有重影
			_material.set_shader_parameter(&"see_deep", 0.18)
	_set_param(&"touch_window", Vector4.ZERO)
	_apply_look()
	_advance(0.0)


func _set_param(id: StringName, value: Variant) -> void:
	_material.set_shader_parameter(id, value)
	if _edge:
		_edge.set_shader_parameter(id, value)
		if _solid != _material:
			_solid.set_shader_parameter(id, value)


func _apply_look() -> void:
	if _material == null:
		return
	var l := _get_look()
	l.apply_to(_material)
	if _edge:
		l.apply_to(_edge)
		if _solid != _material:
			l.apply_to(_solid)
	for id: StringName in [&"bed_tex", &"bed_sharp"]:
		_set_param(id, l.bed_texture if l.bed_texture else BED)
	_push_weather()
	_set_param(&"ice", _ice)
	_push_heat()


## 天气变化时由天气插件调用，参数见它的说明。没有天气插件也可以自己调用，例如 {rain = 0.8}。
func _on_weather(weather: Dictionary) -> void:
	_weather = weather
	_push_weather()


func _push_weather() -> void:
	if _weather.is_empty():
		return
	var on := 1.0 if react_to_weather else 0.0
	var rain: float = _weather.get("rain", 0.0) * on
	var flood: float = _weather.get("puddles", 0.0) * on       # 下了一阵才涨起来，雨停后慢慢退
	var wind: float = maxf(_weather.get("wind_speed", 0.0) - 3.0, 0.0) * on
	_level = rain_rise * flood
	_hurry = 1.0 + 0.45 * flood
	_storm = 1.0 + 0.10 * wind + 0.35 * rain
	if _material == null:
		return
	var l := _get_look()
	_set_param(&"rain", rain)
	_set_param(&"rise", _level)
	_set_param(&"murk", 0.55 * flood)
	_set_param(&"snow_cover", _weather.get("snow_cover", 0.0) * on)
	_set_param(&"wave_height", l.wave_height * _storm)
	_set_param(&"ripple_strength", l.ripple_strength * (1.0 + 0.035 * wind))


## 由 HeatField3D 调用：火烤化的地方不结冰。
func _on_heat(heat: Dictionary) -> void:
	_heat = heat
	_push_heat()


func _push_heat() -> void:
	if _material:
		_set_param(&"heat_map", _heat.get("map"))
		_set_param(&"heat_window", _heat.get("window", Vector4.ZERO))


# ------------------------------------------------------------------ 结冰

## 气温零下就结冰，回到零上就化。不在变化时什么都不做。
func _update_ice(delta: float) -> void:
	var t: float = _weather.get("temperature", 10.0) if freezes and react_to_weather else 10.0
	var goal := ICE_MAX if t < 0.0 else 0.0
	if _ice == goal or absf(t) < 0.3:
		return
	_ice = move_toward(_ice, goal, delta / freeze_time * clampf(absf(t) / 6.0, 0.25, 2.5))
	if absf(_ice - _ice_sent) > 0.001 or _ice == goal:
		_apply_ice()


func _apply_ice() -> void:
	_ice_sent = _ice
	if _material:
		_set_param(&"ice", _ice)
	if _ice >= ICE_WALK and _ice_body == null:
		_set_solid(true)
	elif _ice < ICE_WALK - 0.1 and _ice_body:
		_set_solid(false)


func _set_solid(on: bool) -> void:
	if on == (_ice_body != null) or (on and (_building or not _ensure_rows())):
		return
	if on:
		_lay_ice(_level)
		_catch_bodies()
	else:
		_break_ice()
	frozen_changed.emit(on)


## 冰面的碰撞体：沿河道铺一条带子，只在封冻时存在。
func _lay_ice(level: float) -> void:
	_ice_level = level
	var faces := PackedVector3Array()
	var count := maxi(ceili(_length / 1.0), 2)
	var last: Array[Vector3] = []
	for i in count + 1:
		var s := _length * i / count
		var c := _sample(_pos, s) + Vector3.UP * level
		var side := _sample(_side, s).normalized() * _value(_ext, s)
		var now: Array[Vector3] = [c - side, c + side]
		if last:
			faces.append_array([last[0], last[1], now[1], last[0], now[1], now[0]])
		last = now
	var shape := ConcavePolygonShape3D.new()
	shape.backface_collision = true
	shape.set_faces(faces)
	var node := CollisionShape3D.new()
	node.shape = shape
	_ice_body = StaticBody3D.new()
	_ice_body.collision_layer = body_layers
	_ice_body.collision_mask = 0
	_ice_body.physics_material_override = PhysicsMaterial.new()
	_ice_body.physics_material_override.friction = 0.08
	_ice_body.add_to_group(&"no_grass")
	_ice_body.add_child(node)
	add_child(_ice_body, false, Node.INTERNAL_MODE_BACK)


## 正泡在水里的东西冻住。加入 no_freeze 组的（玩家、小动物）浮到冰面上来。
func _catch_bodies() -> void:
	for body: Node3D in _bodies:
		var rec: Dictionary = _bodies[body]
		var center := body.global_transform * (rec.center as Vector3)
		var at := locate(center)
		if at == NOWHERE or _map_at(at).z <= 0.0:
			continue
		var half := _tallness(body.global_basis, rec.half)
		var low := _top_at(at) - (center.y - half)
		if low <= 0.005 or center.y + half < _top_at(at) - depth:
			continue
		if body.is_in_group(&"no_freeze") or not body is RigidBody3D:
			body.global_position.y += low + 0.02
			body.reset_physics_interpolation()
			if body is RigidBody3D:
				body.linear_velocity.y = maxf(body.linear_velocity.y, 0.0)
		elif not body.freeze:
			body.freeze = true
			_held.append(body)


func _break_ice() -> void:
	if _ice_body:
		_ice_body.queue_free()
		_ice_body = null
	for body in _held:
		if is_instance_valid(body):
			body.freeze = false
			body.sleeping = false
	_held.clear()


## 读档的后半步：物体都回到原位以后，按存档时的水位铺上冰面，把当时冻住的东西再冻住。
func _restore_ice() -> void:
	if _restoring.is_empty() or is_building():
		return      # 河面建好以后 _flush() 会再来一次
	var saved := _restoring
	_restoring = {}
	var was := is_frozen()
	_break_ice()
	if saved.solid and _ensure_rows():
		_lay_ice(saved.level)
		for path: String in saved.held:
			var body := get_node_or_null(path) as RigidBody3D
			if body and not body.freeze:
				body.freeze = true
				_held.append(body)
	# 物体是直接挪过来的，不能当成它们划过了水面
	for rec: Dictionary in _bodies.values():
		rec.at = NOWHERE
		rec.wet = true
	_drops.clear()
	if _state:
		_calm_down()
	if was != is_frozen():
		frozen_changed.emit(is_frozen())


## 推进水流动画。各相位都在脚本里累加并取余：流速可以随时渐变，长时间运行也不损失精度。
func _advance(delta: float) -> void:
	var l := _get_look()
	var k := 1.0 / l.ripple_size
	var speed := flow_speed * _hurry
	var travel := (speed * MEAN_FLOW + 0.05) * delta * k
	var finer := (speed * MEAN_FLOW * 1.12 + 0.09) * delta * k * 2.63
	_drift.y = fposmod(_drift.y + travel, 1.0)
	_drift.z = fposmod(_drift.z - 0.61 * finer, 1.0)
	_drift.w = fposmod(_drift.w + 0.79 * finer, 1.0)
	# 水流越急循环越短，一个循环里走过的距离有上限，花纹不会被扯成长条
	var period := 2.6 / maxf(speed / 0.8, 1.0)
	_cycle = fposmod(_cycle + delta / period, 1.0)
	for i in 3:
		_phase[i] = fposmod(_phase[i] + (WAVES[i].length() * 0.5 + WAVES[i].y * speed * MEAN_FLOW) * delta, TAU)
	_rain_drift = fposmod(_rain_drift + speed * MEAN_FLOW * delta, 512.0)
	_set_param(&"drift", _drift)
	_set_param(&"cycle", _cycle)
	_set_param(&"swing", speed * period)
	_set_param(&"wave_phase", _phase)
	if not _weather.is_empty():
		_set_param(&"rain_drift", _rain_drift)


func _build_chunks() -> void:
	_free_chunks()
	if get_world_3d() == null:
		return
	var faceted := _get_look().shading == RiverLook.Shading.LOW_POLY
	var cell := clampf(width / 6.0, 0.35, 1.2) if faceted else _step
	var count := maxi(roundi(_length / cell), 2)
	var across := width + bank_overlap * 2.0
	var lanes := clampi(ceili(across / LANE), 1, 5)
	var per := maxi(roundi(maxf(maxf(CHUNK, across / lanes * 0.8), _length / MAX_CHUNKS) / (_length / count)), 2)
	var cols := clampi(roundi(across / (cell if faceted else clampf(width / 9.0, 0.14, 0.7))), 4, 26)
	cols = ceili(float(cols) / lanes)
	var scatter := cell if faceted else 0.0
	var parts: Array[PackedInt32Array] = []    # 每段包含哪些断面
	var i := 0
	while i < count:
		var last := mini(i + per, count)
		if count - last < per / 3:
			last = count
		parts.append(PackedInt32Array(range(i, last + 1)))
		i = last
	for rows in parts:
		for lane in lanes:
			_add_chunk(_strip(rows, count, lane, lanes, cols, scatter, _material, _edge if quality == Quality.LOW else null))
	_near_count = _chunks.size()
	if lod_distance > 0.0:
		var few := cols if faceted else maxi(ceili(across / lanes / 1.1), 2)
		for rows in parts:
			var thin := rows if faceted else _thin_out(rows, count)
			for lane in lanes:
				_add_chunk(_strip(thin, count, lane, lanes, few, scatter, _solid, _edge))
	_update_lod()


func _add_chunk(mesh: ArrayMesh) -> void:
	_meshes.append(mesh)
	var box := mesh.get_aabb().grow(_get_look().wave_height * 2.0 + 0.05)
	_radius.append(box.size.length() * 0.5)
	var rid := RenderingServer.instance_create2(mesh.get_rid(), get_world_3d().scenario)
	RenderingServer.instance_set_custom_aabb(rid, box)
	RenderingServer.instance_geometry_set_cast_shadows_setting(rid, RenderingServer.SHADOW_CASTING_SETTING_OFF)
	RenderingServer.instance_set_transform(rid, global_transform)
	RenderingServer.instance_set_visible(rid, is_visible_in_tree())
	RenderingServer.instance_attach_object_instance_id(rid, get_instance_id())
	_chunks.append(rid)


## 远处用的断面：直的河段隔得远一些，弯的地方保持密，偏差不超过 FAR_ERROR。
func _thin_out(rows: PackedInt32Array, total: int) -> PackedInt32Array:
	var gap := _length / total
	var bend := 0.0
	for r in range(int(rows[0] * gap / _step), mini(ceili(rows[-1] * gap / _step) + 1, _rows)):
		bend = maxf(bend, _bend[r])
	bend *= gap / _step
	var skip := clampi(int(sqrt(8.0 * FAR_ERROR / maxf(bend * (gap + _reach * bend), 1e-6))), 1, maxi(int(1.5 / gap), 1))
	var out := PackedInt32Array()
	for i in range(0, rows.size() - 1, skip):
		out.append(rows[i])
	out.append(rows[-1])
	return out


## 按距离在近、远两套河段之间切换。整个判断由引擎完成，脚本只在视角变化时更新一次距离。
func _update_lod() -> void:
	if _chunks.is_empty():
		return
	var far := lod_distance * _zoom
	var size := global_basis.get_scale()
	var grown := maxf(size.x, maxf(size.y, size.z))
	for i in _chunks.size():
		var cut := far + _radius[i] * grown if far > 0.0 else 0.0
		RenderingServer.instance_geometry_set_visibility_range(_chunks[i], 0.0 if i < _near_count else cut, cut if i < _near_count else 0.0,
				0.0, 0.0, RenderingServer.VISIBILITY_RANGE_FADE_DISABLED)
	_set_param(&"lod_fade", Vector2(far * 0.55, far) if far > 0.0 else Vector2(1e8, 2e8))


## 画面放大倍率。瞄准镜（窄视角）和正交相机里的河看起来更大，换档距离要按比例拉远。
func _view_zoom() -> float:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return 1.0
	# 透视：1/tan(半视角)；正交：2/画面高度(米)
	var k := absf(cam.get_camera_projection().y.y) * tan(deg_to_rad(REFERENCE_FOV * 0.5))
	if cam.projection == Camera3D.PROJECTION_ORTHOGONAL:
		var up := global_basis.y.normalized()
		var to_river := global_position - cam.global_position
		var slant := -cam.global_basis.z.normalized().dot(up)
		k *= absf(to_river.dot(up) / slant) if absf(slant) > 0.15 else to_river.length()
	return clampf(k, 0.3, 20.0)


## 一块河面。rows 是要用到的断面，lane 是横向第几块。edge 不为空时拆成不透明和岸边两层。
## scatter > 0 时随机错开顶点（低多边形用），折面大小不一。
func _strip(rows: PackedInt32Array, total: int, lane: int, lanes: int, cols: int, scatter: float, main: ShaderMaterial, edge: ShaderMaterial) -> ArrayMesh:
	var lift := 0.02 if bed == Bed.VIRTUAL else 0.0     # 直接铺在平地上时，抬高一点避免闪烁
	var points := PackedVector3Array()
	var normals := PackedVector3Array()
	var tangents := PackedFloat32Array()
	var uv := PackedVector2Array()
	var uv2 := PackedVector2Array()
	var main_index := PackedInt32Array()
	var edge_index := PackedInt32Array()
	var all := cols * lanes
	for i in rows:
		var s := _length * i / total
		var e := _value(_ext, s)
		for k in cols + 1:
			var c := lane * cols + k
			var x := (float(c) / all * 2.0 - 1.0) * e
			var at := s
			if scatter > 0.0 and c > 0 and c < all and i > 0 and i < total:
				var r := hash(i * 7919 + c * 104729)
				x += ((r % 1000) / 1000.0 - 0.5) * scatter * 0.62
				at += (((r >> 10) % 1000) / 1000.0 - 0.5) * scatter * 0.62
			var side := _sample(_side, at).normalized()
			var normal := side.cross(_sample(_dir, at)).normalized()
			points.append(_sample(_pos, at) + side * x + normal * lift)
			normals.append(normal)
			tangents.append_array([side.x, side.y, side.z, 1.0])
			uv.append(Vector2(x, at))
			uv2.append(Vector2(_value(_half, at), 0.0))
	var w := cols + 1
	for r in rows.size() - 1:
		for c in cols:
			var q := r * w + c
			var quad: Array[int] = [q, q + w, q + 1, q + 1, q + w, q + w + 1]
			if (rows[r] + lane * cols + c) % 2 != 0:
				quad = [q, q + w + 1, q + 1, q, q + w, q + w + 1]
			var layers := _layers_in(Rect2(uv[q], Vector2.ZERO).expand(uv[q + 1]).expand(uv[q + w]).expand(uv[q + w + 1])) if edge else 1
			if layers & 1:
				main_index.append_array(quad)
			if layers & 2:
				edge_index.append_array(quad)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TANGENT] = tangents
	arrays[Mesh.ARRAY_TEX_UV] = uv
	arrays[Mesh.ARRAY_TEX_UV2] = uv2
	var mesh := ArrayMesh.new()
	for part: Array in [[main_index, main], [edge_index, edge]]:
		if not part[0].is_empty():
			arrays[Mesh.ARRAY_INDEX] = part[0]
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
			mesh.surface_set_material(mesh.get_surface_count() - 1, part[1])
	return mesh


## 这块河面（河道坐标）属于哪一层：1 = 深处，2 = 岸边，3 = 两层各画一部分。
func _layers_in(box: Rect2) -> int:
	var k := Vector2(_map_size.x / (_reach * 2.0), _map_size.y / _length)
	var top := _map_size - Vector2i.ONE
	var a := Vector2i(((box.position + Vector2(_reach, 0.0)) * k - Vector2(0.52, 0.52)).floor()).clamp(Vector2i.ZERO, top)
	var b := (Vector2i(((box.end + Vector2(_reach, 0.0)) * k - Vector2(0.48, 0.48)).floor()) + Vector2i.ONE).clamp(Vector2i.ZERO, top)
	var w := _map_size.x + 1
	var n := _shallow[(b.y + 1) * w + b.x + 1] - _shallow[a.y * w + b.x + 1] - _shallow[(b.y + 1) * w + a.x] + _shallow[a.y * w + a.x]
	if n == 0:
		return 1
	return 2 if n == (b.x - a.x + 1) * (b.y - a.y + 1) else 3


func _free_chunks() -> void:
	for rid in _chunks:
		RenderingServer.free_rid(rid)
	_chunks.clear()
	_meshes.clear()
	_radius.clear()
	_near_count = 0


# ------------------------------------------------------------------ 涟漪

func _build_ripples() -> void:
	if not ripples or Engine.is_editor_hint():
		_state = null
		_scratch = null
		_touch = null
		return
	var cell := clampf(_reach * 2.0 / 96.0, 0.045, 0.12) * (1.4 if quality == Quality.LOW else 1.0)
	_win_res = Vector2i((Vector2(minf(_reach * 2.0, 24.0), minf(_length, ripple_range)) / cell).ceil()).clamp(Vector2i(16, 16), Vector2i(512, 640))
	_win_size = Vector2(_win_res) * cell
	if _sim_first == null:
		_state = DrawableTexture2D.new()
		_scratch = DrawableTexture2D.new()
		_touch = DrawableTexture2D.new()
		_sim_first = ShaderMaterial.new()
		_sim_first.shader = SIM_SHADER
		_sim_rest = ShaderMaterial.new()
		_sim_rest.shader = SIM_SHADER
		_finish = ShaderMaterial.new()
		_finish.shader = NORMAL_SHADER
	if _state == null:
		_state = DrawableTexture2D.new()
		_scratch = DrawableTexture2D.new()
		_touch = DrawableTexture2D.new()
	for t: DrawableTexture2D in [_state, _scratch, _touch]:
		t.setup(_win_res.x, _win_res.y, DrawableTexture2D.DRAWABLE_FORMAT_RGBAH, Color(0, 0, 0, 0))
	for m: ShaderMaterial in [_sim_first, _sim_rest]:
		m.set_shader_parameter(&"river_map", _map)
		m.set_shader_parameter(&"map_size", Vector2(_reach, _length))
		m.set_shader_parameter(&"window_size", _win_size)
	_finish.set_shader_parameter(&"window_size", _win_size)
	_set_param(&"touch_tex", _touch)
	_calm_down()
	_wipe = false      # 新的贴图本来就是空的


## 水面立刻平静下来。贴图里的旧涟漪不用现在清，下次有东西碰到水面时，第一步就会把它们移到窗口外面去。
func _calm_down() -> void:
	_wipe = true
	_win_center = _window_goal()
	_carry = 0.0
	_awake = 0.0
	if _touch_on:
		_touch_on = false
		_set_param(&"touch_window", Vector4.ZERO)


## 涟漪窗口应该放在哪里：镜头前方的一段河道。
func _window_goal() -> Vector2:
	var goal := Vector2(0.0, _length * 0.5)
	var node: Node3D = follow if follow else get_viewport().get_camera_3d()
	if node:
		var p := to_local(node.global_position)
		if node is Camera3D:
			p += to_local(global_position - node.global_basis.z) * minf(_win_size.y * 0.3, maxf(absf(p.y) * 1.5, 1.0))
		goal.y = _line.get_closest_offset(p)
		goal.x = (p - _sample(_pos, goal.y)).dot(_sample(_side, goal.y))
	var room := Vector2(maxf(_reach - _win_size.x * 0.5, 0.0), maxf(_length - _win_size.y, 0.0) * 0.5)
	return Vector2(clampf(goal.x, -room.x, room.x), clampf(goal.y, _length * 0.5 - room.y, _length * 0.5 + room.y))


func _update_ripples(delta: float) -> void:
	var cell := _win_size / Vector2(_win_res)
	# 窗口跟随镜头：整格移动，内容不会模糊
	var jump := Vector2i.ZERO
	_follow_wait -= 1
	if _follow_wait <= 0:
		_follow_wait = 8
		var off := _window_goal() - _win_center
		if absf(off.x) > _win_size.x * 0.12 or absf(off.y) > _win_size.y * 0.12:
			jump = Vector2i((off / cell).round())
			_win_center += Vector2(jump) * cell
	var count := _collect_bodies(delta)
	if _awake <= 0.0:
		if _touch_on:
			_touch_on = false
			_set_param(&"touch_window", Vector4.ZERO)
		return    # 水面已经平静且没有物体：GPU 零开销
	_awake -= delta
	if not _touch_on:
		_touch_on = true
		_carry = 0.0
	# 水流把涟漪整体带向下游；不足一格的部分留在 _carry 里，由采样位置补足
	_carry += flow_speed * _hurry * MEAN_FLOW * delta
	var moved := floori(_carry / cell.y)
	_carry -= moved * cell.y
	var origin := _win_center + Vector2(0.0, _carry)

	var stable := 0.6 * minf(cell.x, cell.y) / 0.85
	var steps := clampi(ceili(delta / stable), 1, 4)
	var dt := minf(delta / steps, stable)
	for m: ShaderMaterial in [_sim_first, _sim_rest] if steps > 1 else [_sim_first]:
		m.set_shader_parameter(&"window_center", origin)
		m.set_shader_parameter(&"dt", dt)
	_sim_first.set_shader_parameter(&"shift", jump - Vector2i(0, moved) if not _wipe else Vector2i(9999, 0))
	_wipe = false
	_sim_first.set_shader_parameter(&"body_count", count)
	if count > 0:
		_sim_first.set_shader_parameter(&"body_now", _u_now)
		_sim_first.set_shader_parameter(&"body_was", _u_was)
		_sim_first.set_shader_parameter(&"body_foam", _u_foam)
	_sim_first.set_shader_parameter(&"drop_count", _drops.size())
	if _drops:
		for i in _drops.size():
			_u_drops[i] = _drops[i]
		_sim_first.set_shader_parameter(&"drops", _u_drops)
		_drops.clear()
	var rect := Rect2i(Vector2i.ZERO, _win_res)
	for i in steps:
		_scratch.blit_rect(rect, _state, Color.WHITE, 0, _sim_first if i == 0 else _sim_rest)
		var swap := _state
		_state = _scratch
		_scratch = swap
	_touch.blit_rect(rect, _state, Color.WHITE, 0, _finish)
	_set_param(&"touch_window", Vector4(origin.x, origin.y, 1.0 / _win_size.x, 1.0 / _win_size.y))


## 收集水面附近的物体。只有相对水流有运动的物体才会激起波，随波逐流的不会。
func _collect_bodies(delta: float) -> int:
	var count := 0
	for body: Node3D in _bodies:
		if count >= MAX_BODIES:
			break
		if not is_instance_valid(body) or not body.is_visible_in_tree():
			continue
		var rec: Dictionary = _bodies[body]
		var xf := body.get_global_transform_interpolated()
		var at := locate(xf * (rec.center as Vector3))
		if at == NOWHERE:
			rec.at = NOWHERE
			continue
		var tall: float = _tallness(xf.basis, rec.half)
		var top := _top_at(at)
		var sunk := clampf((top - ((xf * (rec.center as Vector3)).y - tall)) / (2.0 * tall), 0.0, 1.0)
		# 刚好横跨水面时扰动最大，沉到水下越深越弱
		var cut := 4.0 * sunk * (1.0 - sunk) if sunk > 0.5 else minf(sunk * 2.4, 1.0)
		var size: float = rec.radius * clampf(sqrt(maxf(cut, 0.0)) * 0.35 + 0.75, 0.4, 1.1)
		var push: float = minf(rec.radius * 0.42, 0.14) * cut
		var last: Vector2 = rec.at
		var fresh := last == NOWHERE
		if fresh:
			last = at
		var carried := last + Vector2(0.0, flow_speed * _hurry * MEAN_FLOW * delta)
		var velocity := (at - carried) / maxf(delta, 1e-4)
		_u_now[count] = Vector4(at.x, at.y, size, push)
		_u_was[count] = Vector4(carried.x, carried.y, rec.size if not fresh else size, rec.push if not fresh else 0.0)
		var speed := velocity.length()
		_u_foam[count] = Vector4(velocity.x / maxf(speed, 1e-3), velocity.y / maxf(speed, 1e-3), speed, 0.0)
		rec.at = at
		rec.size = size
		rec.push = push
		if push > 0.0:
			_awake = maxf(_awake, 5.0)
		count += 1
	return count


func _velocity_of(body: Node3D) -> Vector3:
	if body is RigidBody3D:
		return body.linear_velocity
	if body is CharacterBody3D:
		return body.velocity
	return Vector3.ZERO


# ------------------------------------------------------------------ 浮力

func _build_area() -> void:
	if _area:
		_area.queue_free()
		_area = null
	_bodies.clear()
	set_physics_process(false)
	if Engine.is_editor_hint() or not (ripples or buoyancy):
		return
	_area = Area3D.new()
	_area.collision_layer = 0
	_area.collision_mask = body_layers
	_area.monitorable = false
	_area.gravity_space_override = Area3D.SPACE_OVERRIDE_DISABLED
	var part := clampf(width, 1.0, 6.0)
	var count := maxi(roundi(_length / part), 1)
	for i in count:
		var a := _sample(_pos, _length * i / count)
		var b := _sample(_pos, _length * (i + 1) / count)
		var forward := (b - a).normalized()
		var side := _sample(_side, _length * (i + 0.5) / count).normalized()
		var up := side.cross(forward).normalized()
		var box := BoxShape3D.new()
		box.size = Vector3(_value(_ext, _length * (i + 0.5) / count) * 2.0, depth + 1.0, a.distance_to(b) * 1.15)
		var shape := CollisionShape3D.new()
		shape.shape = box
		shape.transform = Transform3D(Basis(side, up, -forward), (a + b) * 0.5 - up * (depth * 0.5 - 0.3))
		_area.add_child(shape)
	_area.body_entered.connect(_on_body_entered)
	_area.body_exited.connect(_on_body_exited)
	add_child(_area, false, Node.INTERNAL_MODE_BACK)


func _on_body_entered(body: Node3D) -> void:
	if not (body is RigidBody3D or body is CharacterBody3D or body is AnimatableBody3D):
		return
	var box := _measure(body)
	var half := box.size * 0.5
	var thin := half[half.min_axis_index()]
	# 球只需要一个受力点。其它形状在较长的两个方向上取四个点，才会自己放平、随波摇晃
	var points := PackedVector3Array([Vector3.ZERO])
	if not _is_round(half):
		var u := Vector3.ZERO
		var v := Vector3.ZERO
		var a := (half.min_axis_index() + 1) % 3
		var b := (half.min_axis_index() + 2) % 3
		u[a] = half[a] * 0.6
		v[b] = half[b] * 0.6
		points = PackedVector3Array([u + v, u - v, -u - v, v - u])
	_bodies[body] = {
		center = box.get_center(), half = half, points = points, thick = thin * 2.0,
		radius = half[half.max_axis_index()] if points.size() == 1 else (half.x + half.y + half.z) / 3.0 * 1.15,
		at = NOWHERE, size = 0.0, push = 0.0, wet = false,
	}
	set_physics_process(true)


func _on_body_exited(body: Node3D) -> void:
	_bodies.erase(body)
	if _bodies.is_empty():
		set_physics_process(false)


func _is_round(half: Vector3) -> bool:
	return maxf(half.x, maxf(half.y, half.z)) < minf(half.x, minf(half.y, half.z)) * 1.15


## 物体碰撞体的包围盒（物体自身坐标）。
func _measure(body: Node3D) -> AABB:
	var out := AABB()
	var any := false
	for child in body.find_children("*", "CollisionShape3D", true, false):
		var node := child as CollisionShape3D
		if node.shape == null or node.disabled:
			continue
		var box := (body.global_transform.affine_inverse() * node.global_transform) * _shape_box(node.shape)
		out = out.merge(box) if any else box
		any = true
	return out if any else AABB(Vector3.ONE * -0.25, Vector3.ONE * 0.5)


func _shape_box(shape: Shape3D) -> AABB:
	var half := Vector3.ONE * 0.25
	if shape is SphereShape3D:
		half = Vector3.ONE * shape.radius
	elif shape is BoxShape3D:
		half = shape.size * 0.5
	elif shape is CapsuleShape3D or shape is CylinderShape3D:
		half = Vector3(shape.radius, shape.height * 0.5, shape.radius)
	elif shape is ConvexPolygonShape3D and shape.points.size() > 0:
		var box := AABB(shape.points[0], Vector3.ZERO)
		for p: Vector3 in shape.points:
			box = box.expand(p)
		return box
	return AABB(-half, half * 2.0)


## 物体在竖直方向上的半高。
func _tallness(b: Basis, half: Vector3) -> float:
	return maxf(absf(b.x.y) * half.x + absf(b.y.y) * half.y + absf(b.z.y) * half.z, 0.01)


func _physics_process(_delta: float) -> void:
	for body: Node3D in _bodies:
		var rec: Dictionary = _bodies[body]
		_watch_entry(body, rec)
		if buoyancy and body is RigidBody3D and not body.freeze:
			_float_body(body, rec)


## 刚入水的一刻：溅起的力度取决于下落速度。
func _watch_entry(body: Node3D, rec: Dictionary) -> void:
	var center := body.global_transform * (rec.center as Vector3)
	var at := locate(center)
	var wet := false
	if at != NOWHERE and _map_at(at).z > 0.0:
		var top := _top_at(at)
		wet = center.y - _tallness(body.global_basis, rec.half) < top - 0.01
		var fall := -_velocity_of(body).y
		if wet and not rec.wet and fall > 0.6:
			if _state and _drops.size() < MAX_DROPS:
				_drops.append(Vector4(at.x, at.y, rec.radius * 1.5, clampf(fall * 0.45 * rec.radius / 0.18, 0.4, 2.2)))
				_awake = maxf(_awake, 5.0)
			splashed.emit(Vector3(center.x, top, center.z), fall)
	rec.wet = wet


func _float_body(body: RigidBody3D, rec: Dictionary) -> void:
	var xf := body.global_transform
	var center := xf * (rec.center as Vector3)
	var at := locate(center)
	if at == NOWHERE:
		return
	var m := _map_at(at)
	if m.z <= 0.0:
		return
	var along := (global_basis * _sample(_dir, at.y)).normalized()
	var flow := _flow_at(at)
	var top := _top_at(at) + _wave_at(at)
	var lift := body.get_gravity().length() * body.gravity_scale * body.mass / float(body.get_meta(&"water_density", float_density))
	var spin := body.angular_velocity
	var points: PackedVector3Array = rec.points
	var thick: float = rec.thick
	var share := 1.0 / points.size()
	var wet := 0.0
	for p in points:
		var arm := xf.basis * p
		var here := center + arm
		var surface := top + along.y * arm.dot(along)
		var sunk := clampf((surface - here.y) / thick + 0.5, 0.0, 1.0)
		if sunk <= 0.0:
			continue
		wet += sunk * share
		var slip := flow - (body.linear_velocity + spin.cross(arm))
		slip.y *= 1.6
		var force := Vector3.UP * lift * sunk + slip * (body.mass * drag * sunk)
		body.apply_force(force * share, here - xf.origin)
	if wet > 0.0:
		body.apply_torque(-spin * (body.mass * thick * thick * 0.25 * drag * wet))


# ------------------------------------------------------------------ 属性

func _set_width(v: float) -> void:
	width = v
	_on_shape_changed()


func _set_width_profile(v: Curve) -> void:
	if width_profile and width_profile.changed.is_connected(_on_shape_changed):
		width_profile.changed.disconnect(_on_shape_changed)
	width_profile = v
	if width_profile:
		width_profile.changed.connect(_on_shape_changed)
	_on_shape_changed()


func _set_flow_speed(v: float) -> void:
	flow_speed = maxf(v, 0.0)


func _set_quality(v: Quality) -> void:
	quality = v
	_request(STEP_MESH)


func _set_lod_distance(v: float) -> void:
	var had := lod_distance > 0.0
	lod_distance = maxf(v, 0.0)
	if had != (lod_distance > 0.0):
		_request(STEP_MESH)    # 需要生成或去掉远处用的那一套
	else:
		_update_lod()


func _set_react_to_weather(v: bool) -> void:
	react_to_weather = v
	_push_weather()


func _set_freezes(v: bool) -> void:
	freezes = v
	if not v and _ice > 0.0:
		set_ice(0.0)


func _set_rain_rise(v: float) -> void:
	rain_rise = v
	_push_weather()


func _set_style(v: Style) -> void:
	if v == Style.CUSTOM:
		if look:
			var copy: RiverLook = look.duplicate()
			copy.preset = &""
			look = copy
	else:
		look = _load_style(v)
	notify_property_list_changed()


func _get_style() -> Style:
	if look == null:
		return Style.CLEAR_STREAM
	return maxi(STYLE_FILES.find(look.preset), 0) as Style


func _set_look(v: RiverLook) -> void:
	if look and look.changed.is_connected(_on_look_changed):
		look.changed.disconnect(_on_look_changed)
	look = v
	if look:
		look.changed.connect(_on_look_changed)
	_on_look_changed()


func _on_look_changed() -> void:
	if _material == null or look == null:
		return
	if not is_equal_approx(look.shore_foam, _baked_shore):
		_request(STEP_MAP)
	elif _material.shader != SHADERS[_shader_key()]:
		_request(STEP_MESH)
	_apply_look()


func _set_bed(v: Bed) -> void:
	bed = v
	_on_shape_changed()


func _set_depth(v: float) -> void:
	depth = v
	_on_shape_changed()


func _set_bed_layers(v: int) -> void:
	bed_layers = v
	_on_shape_changed()


func _set_bank_overlap(v: float) -> void:
	bank_overlap = v
	_on_shape_changed()


func _set_grass_clearance(v: float) -> void:
	grass_clearance = v
	_on_shape_changed()


func _set_ripples(v: bool) -> void:
	ripples = v
	_request(STEP_MESH)


func _set_ripple_range(v: float) -> void:
	ripple_range = v
	_request(STEP_MESH)


func _set_buoyancy(v: bool) -> void:
	buoyancy = v
	_request(STEP_MESH)


func _set_body_layers(v: int) -> void:
	body_layers = v
	_request(STEP_MESH)
