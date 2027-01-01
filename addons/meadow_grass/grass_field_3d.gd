@tool
@icon("icons/grass_field.svg")
class_name GrassField3D
extends Node3D
## 可互动的真实草地。放进场景、设好尺寸即可使用。
##
## [b]性能设计[/b][br]
## · 整块草地只有 4 级 LOD 网格，按小块铺开，相同网格由引擎自动合批[br]
## · 视锥剔除与 LOD 选择全部交给渲染服务器，脚本没有逐块/逐草的每帧开销[br]
## · 草叶是不透明几何体，没有透明贴图的过度绘制[br]
## · 投影使用单独的低密度网格，且只在近处开启[br]
## · 压草模拟在 GPU 上进行，没有物体经过时自动休眠

signal rebuilt

enum Quality { LOW, MEDIUM, HIGH, ULTRA }
enum Shadows {
	OFF,   ## 不投影（仍会接收阴影，草层自遮挡依旧存在）
	NEAR,  ## 近处用低密度代理投影（推荐）
	FAR,   ## 投影距离加倍
}
enum GroundMode {
	FLAT,       ## 平地：草根都在本节点所在平面
	COLLISION,  ## 自动贴合下方的碰撞体（任意地形 / 网格 / GridMap）。加入 no_grass 组的物体（石头、房屋）上不长草
	HEIGHTMAP,  ## 使用高度图（红色通道）
}

## 自带的草地风格。选好后所有参数仍可以在 Profile 里继续细调。
enum Style { CUSTOM, MEADOW, LAWN, AUTUMN, FLOWERS, TOON_FIELD, ANIME, LOW_POLY, GLOW }

## 与 Style 一一对应：预设文件名、显示名称
const STYLE_FILES: Array[StringName] = [&"", &"meadow", &"lawn", &"autumn", &"flowers", &"toon_field", &"anime", &"low_poly", &"glow"]
const STYLE_PRESETS: Array[GrassProfile] = [      # 顺序与 Style 一致。随脚本一起载入，切换风格时不用读文件
	null,
	preload("presets/meadow.tres"), preload("presets/lawn.tres"), preload("presets/autumn.tres"),
	preload("presets/flowers.tres"), preload("presets/toon_field.tres"), preload("presets/anime.tres"),
	preload("presets/low_poly.tres"), preload("presets/glow.tres"),
]
const STYLE_NAMES: PackedStringArray = ["自定义", "写实 · 野草地", "写实 · 修剪草坪", "写实 · 秋日枯草", "写实 · 雏菊花海", "旷野卡通", "动漫手绘", "低多边形", "夜光幻境"]

const MAX_DENSITY := 3.0
## 网格按这些倍率分档生成，档内由着色器连续增减，所以拖动密度时不会跳变
const DENSITY_STEPS: Array[float] = [0.5, 1.0, 1.5, 2.0, MAX_DENSITY]

const MAX_BODIES := 24
const MAX_WAVES := 4
const LOD_BAND := 0.15
## LOD 距离按这个垂直视角标定。换成其它视角或正交相机时，自动按"草在屏幕上有多大"换算。
const REFERENCE_FOV := 50.0
const PRESETS: Array[Dictionary] = [
	{density = 0.50, lod = [1.6, 4.2, 10.0], keep = [0.74, 0.44, 0.20], far = 30.0, shadow = 4.5, map = 128},
	{density = 0.70, lod = [2.2, 6.0, 15.0], keep = [0.76, 0.44, 0.21], far = 50.0, shadow = 7.0, map = 192},
	{density = 1.0, lod = [3.0, 8.5, 22.0], keep = [0.80, 0.46, 0.22], far = 80.0, shadow = 11.0, map = 256},
	{density = 1.55, lod = [4.8, 13.0, 34.0], keep = [0.84, 0.50, 0.24], far = 120.0, shadow = 18.0, map = 384},
]

const BLADE_SHADERS := {
	GrassProfile.Look.REALISTIC: preload("shaders/grass_blade.gdshader"),
	GrassProfile.Look.TOON: preload("shaders/grass_blade_toon.gdshader"),
	GrassProfile.Look.LOW_POLY: preload("shaders/grass_blade_low_poly.gdshader"),
}
const SIM_SHADER := preload("shaders/grass_interaction.gdshader")
const NOISE := preload("textures/grass_noise.png")

## 草地长宽（米）。
@export var size := Vector2(10.0, 10.0): set = _set_size
## 边缘过渡宽度（米）：草在边界附近逐渐变矮变稀，自然融入周围场景。0 = 整齐的边缘。
@export_range(0.0, 10.0, 0.05, "suffix:m") var edge_softness := 0.0: set = _set_edge_softness
## 草地风格。选一项就会同时换掉草叶形状、着色和配套地面；之后可在 Profile 里细调，不会改动自带的预设文件。
@export_custom(PROPERTY_HINT_ENUM, "自定义,写实 · 野草地,写实 · 修剪草坪,写实 · 秋日枯草,写实 · 雏菊花海,旷野卡通,动漫手绘,低多边形,夜光幻境", PROPERTY_USAGE_EDITOR)
var style: Style = Style.MEADOW: set = _set_style, get = _get_style
## 草的密度（倍率）：0 = 没有草，1 = 该风格的默认密度，3 = 三倍。运行时可以随时改，草会平滑地长出或收回。
@export_range(0.0, 3.0, 0.01) var density := 1.0: set = _set_density
## 草的全部参数（形态 + 颜色 + 着色）。留空使用默认的野草地。
@export var profile: GrassProfile: set = _set_profile
## 风场。多块草地共用同一个资源时风浪连续。
@export var wind: GrassWind: set = _set_wind
## 画质档位：密度、LOD 距离、投影距离、压草精度一起变化。
@export var quality := Quality.HIGH: set = _set_quality
## 在画质档位基础上缩放 LOD 距离。运行时可随时改，不会重建网格。
@export_range(0.2, 3.0, 0.01) var lod_scale := 1.0: set = _set_lod_scale

## 跟随天气插件（SkyWeather3D）：风、打湿、雨点、积雪。场景里没有天气插件时不起作用。
@export var react_to_weather := true: set = _set_react_to_weather

@export_group("四季")
## 跟随天气插件的日期：春天返青开花，夏天浓绿，秋天枯黄，树下铺着落叶。场景里没有天气插件时用下面的 Season。
@export var follow_season := true: set = _set_follow_season
## 季节：0 初春，1 初夏，2 初秋，3 初冬。可以每帧改，不会重建网格。变化的幅度在 Profile 的 Season Strength 里调。
@export_range(0.0, 4.0, 0.01) var season := 1.0: set = _set_season

@export_group("性能")
## 自适应：GPU 吃紧时自动缩短 LOD 距离，空闲时再恢复，画面密度不会突变。
@export var adaptive := false: set = _set_adaptive
## 自适应要守住的帧率。
@export_range(24, 240, 1, "suffix:fps") var target_fps := 60

@export_group("地形")
@export var ground_mode := GroundMode.FLAT: set = _set_ground_mode
## 贴合碰撞体时检测的物理层。
@export_flags_3d_physics var ground_layers := 1: set = _set_ground_layers
## 坡度超过该角度的地方不长草。
@export_range(0.0, 90.0, 1.0, "degrees") var max_slope := 50.0: set = _set_max_slope
## 采样间距（米）。
@export_range(0.05, 4.0, 0.005, "suffix:m") var ground_resolution := 0.125: set = _set_ground_resolution
@export var heightmap: Texture2D: set = _set_heightmap
@export_range(0.0, 1000.0, 0.01, "suffix:m") var heightmap_height := 1.0: set = _set_heightmap_height
## 密度遮罩（红色通道：白 = 长草，黑 = 不长）。可以是运行时动态绘制的贴图。
@export var density_mask: Texture2D: set = _set_density_mask
## 草下地面的材质（grass_ground.gdshader）。填上后，地面会同步色斑并在压痕处透亮。
@export var ground_material: ShaderMaterial: set = _set_ground_material

@export_group("互动")
@export var interaction := true: set = _set_interaction
## 压痕完全恢复所需时间（秒）。
@export_range(0.5, 120.0, 0.1, "suffix:s") var recovery_time := 12.0
## 物体离开后草立刻弹起的速度。
@export_range(0.2, 12.0, 0.1) var bounce := 2.8
## 弹起后留下的压痕比例：0 = 完全弹回，1 = 一直贴地直到缓慢恢复。
@export_range(0.0, 1.0, 0.01) var residue := 0.75
## 草地很大时，只在跟随目标附近模拟这么大的范围（米）。
@export_range(4.0, 128.0, 1.0, "suffix:m") var interaction_range := 24.0: set = _set_interaction_range
## 模拟窗口跟随的目标，留空则跟随当前相机。
@export var follow: Node3D

@export_group("光影")
@export var shadows := Shadows.NEAR: set = _set_shadows

@export_group("编辑器")
## 在编辑器里预览风吹和压草。
@export var preview_in_editor := true
@export_tool_button("重新生成草地", "Reload") var _rebuild_button: Callable = rebuild

## 旧名称，等同于 density。
var density_scale: float:
	get: return density
	set(v): density = v

var _season := 1.0        # 现在的季节
var _look: GrassProfile   # Profile 在这个季节的样子
var _has_litter := false
var _litter_colors: Array[Color] = [Color.BLACK, Color.BLACK]
var _capacity := 1.0      # 当前网格按几倍密度生成
var _material: ShaderMaterial
var _meshes: Array[ArrayMesh] = []
var _tile := 1.25
var _tile_xf: Array[Transform3D] = []      # 局部空间
var _tile_rids: Array[RID] = []            # 每块 5 个：LOD0..3 + 投影代理
var _dirty := false
var _terrain_dirty := true
var _building := false
var _structure := []

var _no_ground := false
var _sampled_at := 0                       # 上次贴合地形的时刻
var _avoided := PackedInt64Array()         # 当前避开了哪些障碍物
var _terrain_tex: ImageTexture
var _heights := PackedFloat32Array()
var _grows := PackedByteArray()            # 每个采样点能否长草
var _roofed := PackedByteArray()           # 每个采样点头顶有没有屋顶、桥面：下面淋不到雨，也不积雪
var _hm := Vector2i.ZERO

var _state: DrawableTexture2D
var _scratch: DrawableTexture2D
var _sim: ShaderMaterial
var _win_size := 10.0
var _win_center := Vector2.ZERO
var _awake := 0.0
var _body_total := 0
var _waves: Array[Dictionary] = []
var _zoom := 1.0
var _weather := {}
var _heat := {}                            # 热力图，见 HeatField3D
var _heat_time := 0.0
var _gone := PackedByteArray()             # 每块是不是烧光了
var _auto_scale := 1.0
var _auto_timer := 0.0
var _auto_gpu := 0.0
var _auto_frames := 0
var _auto_wait := 0.0       # 距离下一次试探性恢复还有几秒
var _auto_backoff := 1.0    # 试探失败后，间隔逐次加长
var _u_path := PackedVector4Array()
var _u_foot := PackedVector4Array()
var _u_shape := PackedVector4Array()
var _u_motion := PackedVector4Array()
var _u_wave_a := PackedVector4Array()
var _u_wave_b := PackedVector4Array()


# ------------------------------------------------------------------ 公开接口

## 重建网格并重新贴合地形（改了下方地形后调用）。
func rebuild() -> void:
	_terrain_dirty = true
	_queue_build()


## 河流等障碍物变化后会通知草地。离得远的不用管；若草地贴合得比变化更晚，说明已经避开了，也不必重来。
func on_blocker_changed(blocker: Node, changed_at: int) -> void:
	if _sampled_at > 0 and _sampled_at < changed_at and (_overlaps(blocker) or blocker.get_instance_id() in _avoided):
		rebuild()


func _queue_build() -> void:
	_dirty = true
	_flush_rebuild.call_deferred()


## 在世界坐标处产生一圈向外扩散的冲击波（落地、爆炸、技能……）。
func add_shockwave(world_position: Vector3, radius := 2.5, power := 1.0) -> void:
	if not interaction or _waves.size() >= MAX_WAVES:
		return
	_waves.append({pos = Vector2(world_position.x, world_position.z), age = 0.0, radius = radius, power = power})
	_awake = maxf(_awake, recovery_time)


## 各风格的显示名称，顺序与 Style 一致，方便做下拉菜单。
static func style_names() -> PackedStringArray:
	return STYLE_NAMES


## 立刻抹掉所有压痕。
func clear_trails() -> void:
	if _state == null or _sim == null:
		return
	# 把整个窗口滚到外面去，剩下的就是一片空白。重新建贴图的话，要上传好几兆数据，会卡一下
	_sim.set_shader_parameter(&"scroll_uv", Vector2(2.0, 2.0))
	_sim.set_shader_parameter(&"body_count", 0)
	_sim.set_shader_parameter(&"wave_count", 0)
	_state.blit_rect(Rect2i(Vector2i.ZERO, _state.get_size()), _scratch, Color.WHITE, 0, _sim)


## 还在贴合地形、生成草叶。
func is_building() -> bool:
	return (_dirty or _building) and DisplayServer.get_name() != "headless"


## 交出会变化的状态：风浪吹到了哪里。压痕十几秒就会自己恢复，要存就得从显卡读回来、卡住一帧，所以不存。
func save_state() -> Dictionary:
	return {wind_travel = _get_wind().travel}


## 恢复 save_state() 交出的状态。旧的压痕会抹掉，压在草上的物体立刻压平脚下的草。
func load_state(from: Dictionary) -> void:
	_get_wind().travel = from.get("wind_travel", _get_wind().travel)
	_push_wind()
	_waves.clear()
	_press_again.call_deferred()


## 读档的后半步：等镜头和物体都回到了原位再压。
func _press_again() -> void:
	if _state == null or _sim == null or not is_visible_in_tree():
		return
	clear_trails()
	for body in GrassInteractor3D.active:
		body.snap()
	_recenter_window(true)
	_awake = 1.1
	_update_interaction(1.0)      # 走一大步，直接压到底


## 压草状态贴图（RG = 倒伏方向×程度，B = 抖动），可给雪地、泥地等其它材质复用。
func get_interaction_texture() -> Texture2D:
	return _state


## 世界坐标处的地面高度。
func get_height_at(world_position: Vector3) -> float:
	var local := to_local(world_position)
	return to_global(Vector3(local.x, _local_height(local.x, local.z), local.z)).y


## 此刻草大约有多高（米），已经算上季节。
func get_blade_height() -> float:
	return (_look if _look else _get_profile()).blade_height


## 世界坐标处的草有多少可以烧：0 = 没有草，1 = 又高又密。HeatField3D 用它决定火能不能烧过来。
func get_fuel_at(world_position: Vector3) -> float:
	var p := to_local(world_position)
	if _grows.is_empty() or density <= 0.0 or absf(p.x) > size.x * 0.5 or absf(p.z) > size.y * 0.5:
		return 0.0
	var i := roundi((p.z / size.y + 0.5) * (_hm.y - 1)) * _hm.x + roundi((p.x / size.x + 0.5) * (_hm.x - 1))
	if _grows[i] == 0:
		return 0.0
	var border := minf(size.x * 0.5 - absf(p.x), size.y * 0.5 - absf(p.z))
	return clampf(0.35 + _get_profile().blade_height * 2.0, 0.4, 1.0) * clampf(density, 0.25, 1.0) * (smoothstep(0.0, 0.6, border / edge_softness) if edge_softness > 0.0 else 1.0)


## 贴着地面的范围轮廓（局部坐标的线段），编辑器用它画范围框。
func get_outline() -> PackedVector3Array:
	var h := size * 0.5
	var corners: Array[Vector2] = [Vector2(-h.x, -h.y), Vector2(h.x, -h.y), Vector2(h.x, h.y), Vector2(-h.x, h.y)]
	var out := PackedVector3Array()
	for i in 4:
		var last := Vector3(corners[i].x, _local_height(corners[i].x, corners[i].y), corners[i].y)
		out.append(last)
		out.append(last + Vector3.UP * 0.4)
		for s in 32:
			var p := corners[i].lerp(corners[(i + 1) % 4], (s + 1) / 32.0)
			var next := Vector3(p.x, _local_height(p.x, p.y), p.y)
			out.append(last)
			out.append(next)
			last = next
	return out


## 当前规模统计，便于做性能面板。
func get_statistics() -> Dictionary:
	var preset: Dictionary = PRESETS[quality]
	var p := _get_profile()
	return {
		tiles = _tile_xf.size(),
		tile_size = _tile,
		blades = roundi(size.x * size.y * p.blades_per_m2 * preset.density * density),
		simulating = _awake > 0.0,
		lod_scale = lod_scale * _auto_scale,
	}


# ------------------------------------------------------------------ 生命周期

func _init() -> void:
	set_notify_transform(true)
	_u_path.resize(MAX_BODIES)
	_u_foot.resize(MAX_BODIES)
	_u_shape.resize(MAX_BODIES)
	_u_motion.resize(MAX_BODIES)
	_u_wave_a.resize(MAX_WAVES)
	_u_wave_b.resize(MAX_WAVES)


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_ENTER_WORLD:
			add_to_group(&"grass_field")
			add_to_group(&"saveable")
			add_to_group(&"weather_listener")
			add_to_group(&"heat_listener")
			add_to_group(&"fuel_source")
			# 先补上默认资源：其它脚本在 _ready() 里就能直接写 field.wind.strength = ...
			_get_profile()
			_get_wind()
			rebuild()
			if adaptive and not Engine.is_editor_hint():
				RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)
		NOTIFICATION_EXIT_WORLD, NOTIFICATION_PREDELETE:
			_free_instances()
		NOTIFICATION_TRANSFORM_CHANGED:
			_update_transforms()
		NOTIFICATION_VISIBILITY_CHANGED:
			if is_inside_tree():
				_update_lod()


func _get_configuration_warnings() -> PackedStringArray:
	if _no_ground and ground_mode == GroundMode.COLLISION:
		return ["草地范围内没有检测到可长草的碰撞体，所以没有生成草。\n请检查：下方地形是否有 CollisionShape3D、物理层是否与 ground_layers 一致、坡度是否超过 max_slope。\n修改地形后点\"重新生成草地\"。"]
	return []


func _process(delta: float) -> void:
	if _material == null or not is_visible_in_tree():
		return
	if Engine.is_editor_hint() and not preview_in_editor:
		return
	var w := _get_wind()
	w.advance(delta)
	_material.set_shader_parameter(&"wind_travel", w.travel)
	if interaction and _state:
		_update_interaction(minf(delta, 0.05))
	var zoom := _view_zoom()
	if absf(zoom / _zoom - 1.0) > 0.08:
		_zoom = zoom
		_update_lod()
	if adaptive and not Engine.is_editor_hint():
		_update_adaptive(delta)


# ------------------------------------------------------------------ 构建

func _get_profile() -> GrassProfile:
	if profile == null:
		profile = _load_style(Style.MEADOW)
	return profile


## 每次都复制一份，修改参数时不会影响自带的预设文件和其它草地。
func _load_style(v: Style) -> GrassProfile:
	return STYLE_PRESETS[v].duplicate()


func _get_wind() -> GrassWind:
	if wind == null:
		wind = GrassWind.new()
	return wind


func _flush_rebuild() -> void:
	if not _dirty or _building or not is_inside_tree():
		return
	if DisplayServer.get_name() == "headless":
		return    # 专用服务器 / 命令行环境没有画面，不做任何事
	_dirty = false
	_building = true
	if _terrain_dirty:
		if ground_mode == GroundMode.COLLISION:
			# 等物理世界里有了碰撞体再贴合
			await get_tree().physics_frame
			await get_tree().physics_frame
			if not is_inside_tree():
				_building = false
				return
		_terrain_dirty = false
		_build_terrain()
	_build_material()
	_build_interaction()
	_build_tiles()
	_building = false
	rebuilt.emit()
	if _dirty:
		_flush_rebuild.call_deferred()


func _pick_tile_size() -> float:
	var longest := maxf(size.x, size.y)
	var target := 1.25
	if longest > 200.0:
		target = 8.0
	elif longest > 80.0:
		target = 5.0
	elif longest > 24.0:
		target = 2.5
	return longest / maxf(roundf(longest / target), 1.0)


func _ensure_material() -> void:
	if _material == null:
		_material = ShaderMaterial.new()
		_material.set_shader_parameter(&"noise_map", NOISE)
	var shader: Shader = BLADE_SHADERS[_get_profile().look]
	if _material.shader != shader:
		_material.shader = shader


func _build_material() -> void:
	_ensure_material()
	_tile = _pick_tile_size()
	_material.set_shader_parameter(&"field_size", size)
	_material.set_shader_parameter(&"tile_size", _tile)
	_material.set_shader_parameter(&"edge_softness", edge_softness)
	_material.set_shader_parameter(&"lod_band", LOD_BAND)
	_material.set_shader_parameter(&"density_mask", density_mask)
	_capacity = _capacity_for(density)
	_material.set_shader_parameter(&"density_scale", density / _capacity)
	_material.set_shader_parameter(&"base_widen", pow(1.0 / float(PRESETS[quality].density), 0.6))
	_push_profile()
	_push_wind()
	_push_ground()
	_push_weather()
	_push_heat()


func _push_profile() -> void:
	if _material == null:
		return
	var p := _get_profile()
	_look = p.in_season(_season)
	_look.apply_to(_material)
	var chance := 1.0 / GrassMeshBuilder.CANDIDATES
	var growth := p.season_growth(_season)
	# 草越稀，光线越容易照进草层
	_material.set_shader_parameter(&"canopy_density", p.canopy_density * pow(minf(minf(PRESETS[quality].density, 1.0) * density, 1.4), 0.8))
	_material.set_shader_parameter(&"canopy_ao", clampf(density, 0.0, 1.0))
	_material.set_shader_parameter(&"self_shadow", 0.66 if p.look == GrassProfile.Look.REALISTIC else 0.88)
	_material.set_shader_parameter(&"species_chance", Vector4(1.0, chance * growth.x, chance * growth.y, chance * 2.0 * growth.z))
	_structure = p.structure_key()
	_push_ground()
	_push_litter()


## 落叶：入秋渐渐铺满，冬天变成褐色，开春被新草盖住。
func _push_litter() -> void:
	var fallen := smoothstep(2.35, 2.95, _season) * (1.0 - 0.45 * smoothstep(3.2, 4.0, _season)) if _season >= 2.0 else 0.55 * (1.0 - smoothstep(0.05, 0.60, _season))
	var rotten := 0.9 * smoothstep(2.75, 3.5, _season) if _season >= 2.0 else 0.9
	for m: ShaderMaterial in [_material, ground_material]:
		if m:
			m.set_shader_parameter(&"litter", fallen if _has_litter else 0.0)
			m.set_shader_parameter(&"litter_a", _litter_colors[0].lerp(Color(0.30, 0.20, 0.12), rotten))
			m.set_shader_parameter(&"litter_b", _litter_colors[1].lerp(Color(0.21, 0.14, 0.09), rotten))


func _push_wind() -> void:
	if _material:
		_get_wind().apply_to(_material)


## 天气变化时由天气插件调用，参数见它的说明。没有天气插件也可以自己调用，例如 {wetness = 1.0, rain = 0.6}。
func _on_weather(weather: Dictionary) -> void:
	_weather = weather
	_push_weather()
	_update_season()


func _update_season() -> void:
	var now := fposmod(float(_weather.season) if follow_season and _weather.has("season") else season, 4.0)
	if absf(now - _season) >= 0.003:
		_season = now
		_push_profile()


func _push_weather() -> void:
	if _material == null:
		return
	var on := react_to_weather
	for key: StringName in [&"wetness", &"rain", &"snow_cover", &"puddles"]:
		var v: float = _weather.get(key, 0.0) if on else 0.0
		if key != &"puddles":
			_material.set_shader_parameter(key, v)
		if ground_material:
			ground_material.set_shader_parameter(key, v)
	if _weather.has("wind_speed"):
		# 3 米/秒是微风，13 米/秒草就被压得抬不起头。积雪和雨水让草变沉，摆得慢一些
		var speed: float = _weather.wind_speed
		var w := _get_wind()
		w.weather = {
			strength = minf(0.10 + speed * 0.088, 1.6) * (1.0 - 0.45 * float(_weather.get("snow_cover", 0.0))),
			gust = 0.5 + float(_weather.get("gust", 0.5)), speed = 1.4 + speed * 0.48, direction = float(_weather.get("wind_direction", 0.0)),
		} if on else {strength = -1.0}
		_push_wind()


## 由 HeatField3D 调用：拿到热力图。空字典表示它离开了场景。
func _on_heat(heat: Dictionary) -> void:
	_heat = heat
	_heat_time = heat.get("now", 0.0)
	_push_heat()


## 有火时每帧调用一次；没有火时不调用。
func _on_heat_time(now: float) -> void:
	_heat_time = now
	for m: ShaderMaterial in [_material, ground_material]:
		if m:
			m.set_shader_parameter(&"heat_now", now)


## 火灭了：烧得一根不剩的小块不再提交给显卡。
func _on_heat_settled(field: Node) -> void:
	var changed := _gone.size() != _tile_xf.size()
	_gone.resize(_tile_xf.size())
	for i in _tile_xf.size():
		var c := global_transform * _tile_xf[i].origin
		var gone := 1 if field.is_area_burnt(Vector2(c.x, c.z), _tile * 0.7072 + 0.5) else 0
		changed = changed or gone != _gone[i]
		_gone[i] = gone
	if changed:
		_update_lod()


func _push_heat() -> void:
	for m: ShaderMaterial in [_material, ground_material]:
		if m:
			m.set_shader_parameter(&"heat_map", _heat.get("map"))
			m.set_shader_parameter(&"heat_window", _heat.get("window", Vector4.ZERO))
			m.set_shader_parameter(&"heat_now", _heat_time)


func _push_ground() -> void:
	if ground_material == null:
		return
	ground_material.set_shader_parameter(&"noise_map", NOISE)
	ground_material.set_shader_parameter(&"view_zoom", _zoom)
	var p := _look if _look else _get_profile()
	ground_material.set_shader_parameter(&"patch_scale", 1.0 / (p.patch_size * 3.0))
	ground_material.set_shader_parameter(&"brightness", p.brightness)
	ground_material.set_shader_parameter(&"undergrowth_color", p.color_root.lerp(p.color_mid, 0.8))
	var dense: float = minf(PRESETS[quality].density, 1.0)
	# 草冠的平均颜色：系数由实机画面标定，使远处地面与草面亮度一致
	var c := p.color_mid.lerp(p.color_tip, 0.55).srgb_to_linear()
	var k := lerpf(0.45, 1.0, dense)
	var dry := GrassProfile.season_dormancy(_season) * _get_profile().season_strength
	ground_material.set_shader_parameter(&"canopy_color", Color(c.r * 0.74 * k, c.g * lerpf(0.66, 0.74, dry) * k, c.b * lerpf(1.4, 0.85, dry) * k).linear_to_srgb())
	ground_material.set_shader_parameter(&"canopy_shade", 0.52 * pow(dense, 0.8))
	ground_material.set_shader_parameter(&"undergrowth_near", lerpf(1.0, 0.45, dense))
	# 草越稀，露出的泥土越多
	ground_material.set_shader_parameter(&"grass_cover", minf(pow(density, 0.7), 1.0))
	ground_material.set_shader_parameter(&"look", p.look)
	if p.look != GrassProfile.Look.REALISTIC:
		for key: StringName in [&"color_root", &"color_mid", &"color_tip", &"soil_color", &"tone_gradient", &"tone_patch", &"glow_color", &"glow_touch"]:
			ground_material.set_shader_parameter(key, p.get(key))
		ground_material.set_shader_parameter(&"color_steps", float(p.color_steps))
	ground_material.set_shader_parameter(&"field_size", size)
	ground_material.set_shader_parameter(&"density_mask", density_mask)
	if _terrain_tex:
		ground_material.set_shader_parameter(&"grow_map", _terrain_tex)
		ground_material.set_shader_parameter(&"grow_uv", _terrain_uv())
	if is_inside_tree():
		ground_material.set_shader_parameter(&"world_to_field", Projection(global_transform.affine_inverse()))
	_push_interaction_uniforms()


func _build_tiles() -> void:
	_free_instances()
	var preset: Dictionary = PRESETS[quality]
	var p := _get_profile()
	_meshes = GrassMeshBuilder.get_tile_meshes(_tile, p.blades_per_m2 * preset.density * _capacity, p, _lod_keep(), LOD_BAND)

	var world := get_world_3d()
	if world == null:
		return
	var scenario := world.scenario
	var nx := ceili(size.x / _tile - 1e-3)
	var nz := ceili(size.y / _tile - 1e-3)
	var tallest := p.blade_height * 2.3
	var reach := p.blade_height * 1.4
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261
	_tile_xf.clear()
	for iz in nz:
		for ix in nx:
			var cx := (ix + 0.5) * _tile - size.x * 0.5
			var cz := (iz + 0.5) * _tile - size.y * 0.5
			var range_y := _tile_height_range(cx, cz)
			if range_y.x > range_y.y:
				continue    # 整块都不长草
			# 只用 90° 旋转（不镜像），保证能自动合批
			var xf := Transform3D(Basis(Vector3.UP, rng.randi_range(0, 3) * PI * 0.5), Vector3(cx, 0.0, cz))
			_tile_xf.append(xf)
			var half := _tile * 0.5 + reach
			var box := AABB(Vector3(-half, range_y.x - 0.05, -half), Vector3(half * 2.0, range_y.y - range_y.x + tallest + 0.05, half * 2.0))
			for lod in 5:
				# 第 5 个实例是投影代理：低密度、加宽，只写入阴影贴图
				var mesh := _meshes[lod] if lod < 4 else _meshes[2]
				var rid := RenderingServer.instance_create2(mesh.get_rid(), scenario)
				RenderingServer.instance_set_custom_aabb(rid, box)
				RenderingServer.instance_geometry_set_material_override(rid, _material.get_rid())
				RenderingServer.instance_geometry_set_cast_shadows_setting(rid,
						RenderingServer.SHADOW_CASTING_SETTING_OFF if lod < 4 else RenderingServer.SHADOW_CASTING_SETTING_SHADOWS_ONLY)
				RenderingServer.instance_attach_object_instance_id(rid, get_instance_id())
				_tile_rids.append(rid)
	_update_transforms()
	_gone.clear()
	_update_lod()
	if _heat.get("field"):
		_heat.field.refresh_fuel()
		if not _heat.field.is_active():
			_on_heat_settled(_heat.field)


## 各级 LOD 保留的草叶比例。风格化的草本来就少而宽，远处要多留一些。
func _lod_keep() -> PackedFloat32Array:
	var keep := PackedFloat32Array(PRESETS[quality].keep)
	if _get_profile().look != GrassProfile.Look.REALISTIC:
		for i in keep.size():
			keep[i] = pow(keep[i], 0.6)
	return keep


## 能容纳该密度的最小档位。
func _capacity_for(v: float) -> float:
	for step in DENSITY_STEPS:
		if v <= step + 0.001:
			return step
	return MAX_DENSITY


func _free_instances() -> void:
	for rid in _tile_rids:
		RenderingServer.free_rid(rid)
	_tile_rids.clear()
	_tile_xf.clear()


func _update_transforms() -> void:
	if not is_inside_tree() or _material == null:
		return
	var g := global_transform
	var to_field := Projection(g.affine_inverse())
	_material.set_shader_parameter(&"world_to_field", to_field)
	if ground_material:
		ground_material.set_shader_parameter(&"world_to_field", to_field)
	for i in _tile_xf.size():
		var xf := g * _tile_xf[i]
		for lod in 5:
			RenderingServer.instance_set_transform(_tile_rids[i * 5 + lod], xf)
	_recenter_window(true)


## 画面放大倍率。瞄准镜（窄视角）和正交相机里的草看起来更大，LOD 距离要按比例拉远。
func _view_zoom() -> float:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return 1.0
	# 透视：1/tan(半视角)；正交：2/画面高度(米)
	var k := absf(cam.get_camera_projection().y.y) * tan(deg_to_rad(REFERENCE_FOV * 0.5))
	if cam.projection == Camera3D.PROJECTION_ORTHOGONAL:
		var up := global_basis.y.normalized()
		var to_field := global_position - cam.global_position
		var slant := -cam.global_basis.z.normalized().dot(up)
		k *= absf(to_field.dot(up) / slant) if absf(slant) > 0.15 else to_field.length()
	return clampf(k, 0.3, 20.0)


## 更新可见距离。只写渲染服务器参数，不重建任何网格，可在运行时频繁调用。
func _update_lod() -> void:
	if _material == null:
		return
	var preset: Dictionary = PRESETS[quality]
	var d: Array = preset.lod
	var half := _tile * 0.7072 + 0.2
	var lod := lod_scale * _auto_scale * _zoom
	for m: ShaderMaterial in [_material, ground_material]:
		if m:
			m.set_shader_parameter(&"view_zoom", _zoom)
	var far: float = maxf(preset.far * lod, half * 4.0)
	var cut := PackedFloat32Array([0.0])
	for i in 3:
		cut.append(maxf(d[i] * lod, half + 0.6 * (i + 1)))
	cut.append(far + half)
	# 着色器里的密度曲线要赶在整块切换之前完成，所以减去分块半径
	_material.set_shader_parameter(&"lod_near", maxf((cut[1] - half) * 0.45, 0.2))
	_material.set_shader_parameter(&"lod_distance", Vector4(cut[1] - half, cut[2] - half, cut[3] - half, far))
	var keep := _lod_keep()
	var casts := shadows != Shadows.OFF and _get_profile().cast_shadow
	_material.set_shader_parameter(&"lod_keep", Vector4(keep[0], keep[1], keep[2], 0.0))
	var shadow_far: float = preset.shadow * lod * (2.0 if shadows == Shadows.FAR else 1.0)
	_material.set_shader_parameter(&"shadow_width", 1.55 / sqrt(maxf(keep[1], 0.05)))
	var fade_end := maxf(shadow_far - half, 0.01) if casts else 0.01
	_material.set_shader_parameter(&"shadow_fade", Vector2(fade_end * 0.55 if casts else 0.0, fade_end))
	var shown := is_visible_in_tree() and density > 0.0    # 密度为 0 时完全不提交网格
	for i in _tile_xf.size():
		var here := shown and (i >= _gone.size() or _gone[i] == 0)
		for k in 4:
			var rid := _tile_rids[i * 5 + k]
			RenderingServer.instance_geometry_set_visibility_range(rid, cut[k], cut[k + 1], 0.0, 0.0, RenderingServer.VISIBILITY_RANGE_FADE_DISABLED)
			RenderingServer.instance_set_visible(rid, here)
		var proxy := _tile_rids[i * 5 + 4]
		RenderingServer.instance_geometry_set_visibility_range(proxy, 0.0, shadow_far, 0.0, 0.0, RenderingServer.VISIBILITY_RANGE_FADE_DISABLED)
		RenderingServer.instance_set_visible(proxy, here and casts)


## 本帧的渲染耗时（毫秒）。
func _frame_cost(delta: float) -> float:
	var gpu := RenderingServer.viewport_get_measured_render_time_gpu(get_viewport().get_viewport_rid())
	return gpu if gpu > 0.0 else delta * 1000.0 * 0.8    # 不支持 GPU 计时的平台退回帧时间


## 以 GPU 实测耗时为准（不受垂直同步影响），缓慢调整 LOD 距离。
func _update_adaptive(delta: float) -> void:
	_auto_timer += delta
	_auto_frames += 1
	_auto_gpu += _frame_cost(delta)
	if _auto_timer < 0.4:
		return
	var used := _auto_gpu / _auto_frames
	var budget := 1000.0 / target_fps * 0.85
	_auto_timer = 0.0
	_auto_gpu = 0.0
	_auto_frames = 0
	var next := _auto_scale
	if used > budget:
		next = maxf(_auto_scale - clampf((used / budget - 1.0) * 0.6, 0.05, 0.25), 0.35)
		_auto_backoff = minf(_auto_backoff * 2.0, 30.0)
		_auto_wait = _auto_backoff
	elif _auto_scale < 1.0:
		# 锁帧时系统会给 GPU 降频省电，空闲的显卡读数也可能接近预算，所以不能只看读数高低：
		# 每次试着恢复一小步，超预算就退回，并隔更久再试
		_auto_wait -= 0.4
		if used < budget * 0.6 or _auto_wait <= 0.0:
			next = minf(_auto_scale + 0.05, 1.0)
			_auto_wait = 0.8
	else:
		_auto_backoff = 1.0
	if not is_equal_approx(next, _auto_scale):
		_auto_scale = next
		_update_lod()


# ------------------------------------------------------------------ 地形贴合

func _build_terrain() -> void:
	_sampled_at = Time.get_ticks_usec()
	match ground_mode:
		GroundMode.COLLISION:
			_sample_collision()
		GroundMode.HEIGHTMAP:
			_sample_heightmap()
		_:
			_hm = _grid_size() if _find_blockers() else Vector2i(2, 2)
			_heights.resize(_hm.x * _hm.y)
			_heights.fill(0.0)
			var grows := PackedByteArray()
			grows.resize(_heights.size())
			grows.fill(1)
			_upload_terrain(grows)


## 会挡住草的节点（河流、道路……）：加入 grass_blocker 组，并提供 blocks_grass_at(世界坐标) -> bool。
## 再提供 get_bounds() -> AABB 可以让不相干的草地直接跳过它。
func _find_blockers() -> Array[Node]:
	return get_tree().get_nodes_in_group(&"grass_blocker").filter(func(n: Node) -> bool:
		return n is Node3D and n.is_visible_in_tree() and n.has_method(&"blocks_grass_at") and _overlaps(n))


## 俯视范围是否重叠。
func _overlaps(blocker: Node) -> bool:
	if not blocker.has_method(&"get_bounds"):
		return true
	var a: AABB = blocker.get_bounds()
	var b := global_transform * AABB(Vector3(-size.x * 0.5, 0.0, -size.y * 0.5), Vector3(size.x, 0.0, size.y))
	return a.position.x < b.end.x and b.position.x < a.end.x and a.position.z < b.end.z and b.position.z < a.end.z


func _apply_blockers(grows: PackedByteArray) -> void:
	_avoided.clear()
	for blocker in _find_blockers():
		_avoided.append(blocker.get_instance_id())
		var i := 0
		for z in _hm.y:
			for x in _hm.x:
				if grows[i] and blocker.blocks_grass_at(global_transform * Vector3(
						(float(x) / (_hm.x - 1) - 0.5) * size.x, _heights[i], (float(z) / (_hm.y - 1) - 0.5) * size.y)):
					grows[i] = 0
				i += 1


func _grid_size() -> Vector2i:
	return Vector2i(
			clampi(ceili(size.x / ground_resolution) + 1, 2, 512),
			clampi(ceili(size.y / ground_resolution) + 1, 2, 512))


func _sample_collision() -> void:
	_hm = _grid_size()
	_heights.resize(_hm.x * _hm.y)
	_heights.fill(0.0)
	var grows := PackedByteArray()
	grows.resize(_hm.x * _hm.y)
	var space := get_world_3d().direct_space_state
	var g := global_transform
	var inv := g.affine_inverse()
	var up := g.basis.y.normalized()
	var limit := cos(deg_to_rad(max_slope))
	# 相邻两点的高差超过这个值，说明中间隔着墙面或悬崖
	var steepest := tan(deg_to_rad(minf(max_slope, 89.9)))
	var jump_x := steepest * size.x / (_hm.x - 1) + 0.05
	var jump_z := steepest * size.y / (_hm.y - 1) + 0.05
	var found := PackedByteArray()
	found.resize(_hm.x * _hm.y)
	var query := PhysicsRayQueryParameters3D.new()
	query.collision_mask = ground_layers
	var movable: Array[RID] = []
	_roofed.resize(_hm.x * _hm.y)
	_roofed.fill(0)
	var i := 0
	for z in _hm.y:
		for x in _hm.x:
			# 边缘略微内缩，避免射线恰好擦过地形边界
			var lx := (float(x) / (_hm.x - 1) - 0.5) * (size.x - 0.004)
			var lz := (float(z) / (_hm.y - 1) - 0.5) * (size.y - 0.004)
			var p := g * Vector3(lx, 0.0, lz)
			query.from = p + up * 200.0
			query.to = p - up * 200.0
			var covered: Array[RID] = []
			query.exclude = movable
			var hit := space.intersect_ray(query)
			var guard := 0
			var top := -INF
			while hit and guard < 16:
				if _is_movable(hit.collider):
					movable.append(hit.rid)        # 忽略会动的物体，只贴合静态地形
				elif hit.collider is Node and hit.collider.is_in_group(&"no_grass"):
					covered.append(hit.rid)        # 石头、房屋：取它下面的地面高度，但不长草
					top = maxf(top, (inv * (hit.position as Vector3)).y)
				else:
					break
				query.exclude = movable + covered
				hit = space.intersect_ray(query)
				guard += 1
			if hit:
				var h := (inv * (hit.position as Vector3)).y
				_heights[i] = h
				found[i] = 1
				_roofed[i] = 1 if top - h > 1.0 else 0
				grows[i] = 1 if (hit.normal as Vector3).dot(up) >= limit and covered.is_empty() else 0
				# 墙面两侧的采样点都不长草，否则插值出来的草会挂在立面上
				if x > 0 and found[i - 1] and absf(h - _heights[i - 1]) > jump_x:
					grows[i] = 0
					grows[i - 1] = 0
				if z > 0 and found[i - _hm.x] and absf(h - _heights[i - _hm.x]) > jump_z:
					grows[i] = 0
					grows[i - _hm.x] = 0
			i += 1
	_upload_terrain(grows)


## 会动的物体不算地形，否则它们脚下的草会被抬到半空。
func _is_movable(body: Object) -> bool:
	if body is RigidBody3D or body is CharacterBody3D or body is AnimatableBody3D:
		return true
	if body is Node:
		for child in (body as Node).get_children():
			if child is GrassInteractor3D:
				return true
	return false


func _sample_heightmap() -> void:
	var image := heightmap.get_image() if heightmap else null
	_hm = _grid_size()
	_heights.resize(_hm.x * _hm.y)
	_heights.fill(0.0)
	var grows := PackedByteArray()
	grows.resize(_hm.x * _hm.y)
	grows.fill(1)
	if image:
		if image.is_compressed():
			image.decompress()
		var w := image.get_width()
		var h := image.get_height()
		for z in _hm.y:
			for x in _hm.x:
				var px := float(x) / (_hm.x - 1) * (w - 1)
				var pz := float(z) / (_hm.y - 1) * (h - 1)
				var x0 := int(px)
				var z0 := int(pz)
				var x1 := mini(x0 + 1, w - 1)
				var z1 := mini(z0 + 1, h - 1)
				var a := lerpf(image.get_pixel(x0, z0).r, image.get_pixel(x1, z0).r, px - x0)
				var b := lerpf(image.get_pixel(x0, z1).r, image.get_pixel(x1, z1).r, px - x0)
				_heights[z * _hm.x + x] = lerpf(a, b, pz - z0) * heightmap_height
		# 太陡的地方不长草
		var limit := tan(deg_to_rad(minf(max_slope, 89.9)))
		var step := size / Vector2(_hm.x - 1, _hm.y - 1)
		for z in _hm.y:
			for x in _hm.x:
				var l := maxi(x - 1, 0)
				var r := mini(x + 1, _hm.x - 1)
				var t := maxi(z - 1, 0)
				var b := mini(z + 1, _hm.y - 1)
				var slope := Vector2(
						(_heights[z * _hm.x + r] - _heights[z * _hm.x + l]) / ((r - l) * step.x),
						(_heights[b * _hm.x + x] - _heights[t * _hm.x + x]) / ((b - t) * step.y))
				if slope.length() > limit:
					grows[z * _hm.x + x] = 0
	_upload_terrain(grows)


func _upload_terrain(grows: PackedByteArray) -> void:
	_apply_blockers(grows)
	_grows = grows
	var lo := INF
	var hi := -INF
	var drop := tan(deg_to_rad(minf(max_slope, 89.9))) * maxf(size.x / (_hm.x - 1), size.y / (_hm.y - 1)) + 0.05
	for i in _heights.size():
		if grows[i]:
			lo = minf(lo, _heights[i])
			hi = maxf(hi, _heights[i])
			# 边界上的草按相邻两点插值，隔壁不长草的斜坡也要保留真实高度，否则岸边的草会浮起来
			for j: int in [i - 1, i + 1, i - _hm.x, i + _hm.x]:
				if j >= 0 and j < _heights.size() and _heights[j] < lo and _heights[j] > _heights[i] - drop:
					lo = _heights[j]
	_no_ground = lo > hi
	update_configuration_warnings()
	update_gizmos()
	if _no_ground:
		lo = 0.0
		hi = 0.0
	var span := maxf(hi - lo, 1e-4)
	if _roofed.size() != _heights.size() or ground_mode != GroundMode.COLLISION:
		_roofed.resize(_heights.size())
		_roofed.fill(0)
	var crowd := _crowd(grows)
	var litter := _gather_litter()
	var data := PackedFloat32Array()
	data.resize(_heights.size() * 4)
	for i in _heights.size():
		if not grows[i]:
			_heights[i] = clampf(_heights[i], lo, hi)
		data[i * 4] = (_heights[i] - lo) / span
		data[i * 4 + 1] = grows[i]
		data[i * 4 + 2] = 1.0 - _roofed[i] + (litter[i] if _has_litter else 0.0)      # 超过 1 的部分是落叶
		data[i * 4 + 3] = crowd[i] / 255.0
	var image := Image.create_from_data(_hm.x, _hm.y, false, Image.FORMAT_RGBAF, data.to_byte_array())
	image.convert(Image.FORMAT_RGBAH)
	_terrain_tex = ImageTexture.create_from_image(image)
	_ensure_material()
	_material.set_shader_parameter(&"terrain_map", _terrain_tex)
	_material.set_shader_parameter(&"terrain_range", Vector2(lo, span))
	_material.set_shader_parameter(&"terrain_uv", _terrain_uv())


## 每个点会落多少树叶（0–1）。落叶树由 TreeField3D 报上来。
func _gather_litter() -> PackedFloat32Array:
	var out := PackedFloat32Array()
	_has_litter = false
	var half := Vector3(size.x * 0.5, 0.0, size.y * 0.5)
	var area := global_transform * AABB(-half, half * 2.0)
	for blocker in _find_blockers():
		if not blocker.has_method(&"get_leaf_litter"):
			continue
		var trees: PackedVector3Array = blocker.get_leaf_litter(area)
		if trees.is_empty():
			continue
		if not _has_litter:
			_has_litter = true
			out.resize(_heights.size())
			_litter_colors.assign(blocker.get_leaf_litter_colors())
		var inv := global_transform.affine_inverse()
		var gap := size / Vector2(_hm.x - 1, _hm.y - 1)
		for t in trees:
			var p := inv * Vector3(t.x, global_position.y, t.y)
			var at := (Vector2(p.x, p.z) + size * 0.5) / gap
			var r := t.z * 1.35 * inv.basis.get_scale().x
			for z in range(maxi(ceili(at.y - r / gap.y), 0), mini(floori(at.y + r / gap.y), _hm.y - 1) + 1):
				for x in range(maxi(ceili(at.x - r / gap.x), 0), mini(floori(at.x + r / gap.x), _hm.x - 1) + 1):
					var d := ((Vector2(x, z) - at) * gap).length() / r
					if d < 1.0:
						var i := z * _hm.x + x
						out[i] = minf(out[i] + 1.0 - smoothstep(0.35, 1.0, d), 1.0)
	return out


## 每个点周围约半米内有多少地方长草（0–255）。草丛边上的草根照得到光，不该和草丛深处一样暗。
func _crowd(grows: PackedByteArray) -> PackedByteArray:
	var scaled := grows.duplicate()
	for i in scaled.size():
		scaled[i] *= 255
	var image := Image.create_from_data(_hm.x, _hm.y, false, Image.FORMAT_L8, scaled)
	var small := (Vector2(_hm) * ground_resolution / 0.5).ceil().clamp(Vector2.ONE * 2.0, Vector2(_hm))
	image.resize(int(small.x), int(small.y), Image.INTERPOLATE_TRILINEAR)
	image.resize(_hm.x, _hm.y, Image.INTERPOLATE_BILINEAR)
	return image.get_data()


func _terrain_uv() -> Vector4:
	return Vector4(float(_hm.x - 1) / _hm.x, float(_hm.y - 1) / _hm.y, 0.5 / _hm.x, 0.5 / _hm.y)


func _local_height(x: float, z: float) -> float:
	if _heights.is_empty():
		return 0.0
	var px := clampf(x / size.x + 0.5, 0.0, 1.0) * (_hm.x - 1)
	var pz := clampf(z / size.y + 0.5, 0.0, 1.0) * (_hm.y - 1)
	var x0 := int(px)
	var z0 := int(pz)
	var x1 := mini(x0 + 1, _hm.x - 1)
	var z1 := mini(z0 + 1, _hm.y - 1)
	return lerpf(
			lerpf(_heights[z0 * _hm.x + x0], _heights[z0 * _hm.x + x1], px - x0),
			lerpf(_heights[z1 * _hm.x + x0], _heights[z1 * _hm.x + x1], px - x0), pz - z0)


## 分块内的高度范围。整块都不长草（悬空、太陡）时返回 min > max，调用方直接跳过。
func _tile_height_range(cx: float, cz: float) -> Vector2:
	var half := _tile * 0.5
	var x0 := clampi(floori(((cx - half) / size.x + 0.5) * (_hm.x - 1)), 0, _hm.x - 1)
	var x1 := clampi(ceili(((cx + half) / size.x + 0.5) * (_hm.x - 1)), 0, _hm.x - 1)
	var z0 := clampi(floori(((cz - half) / size.y + 0.5) * (_hm.y - 1)), 0, _hm.y - 1)
	var z1 := clampi(ceili(((cz + half) / size.y + 0.5) * (_hm.y - 1)), 0, _hm.y - 1)
	var out := Vector2(INF, -INF)
	var planted := false
	for z in range(z0, z1 + 1):
		for x in range(x0, x1 + 1):
			var i := z * _hm.x + x
			out.x = minf(out.x, _heights[i])
			out.y = maxf(out.y, _heights[i])
			planted = planted or _grows[i] > 0
	return out if planted else Vector2(INF, -INF)


# ------------------------------------------------------------------ 压草模拟

func _build_interaction() -> void:
	if not interaction:
		_state = null
		_scratch = null
		_push_interaction_uniforms()
		return
	var preset: Dictionary = PRESETS[quality]
	var longest := maxf(size.x, size.y)
	_win_size = minf(longest + 1.0, interaction_range)
	var res := nearest_po2(int(preset.map * clampf(_win_size / 11.0, 1.0, 2.0)))
	if _state == null or _state.get_width() != res:
		_state = DrawableTexture2D.new()
		_scratch = DrawableTexture2D.new()
		_state.setup(res, res, DrawableTexture2D.DRAWABLE_FORMAT_RGBAH, Color(0, 0, 0, 1))
		_scratch.setup(res, res, DrawableTexture2D.DRAWABLE_FORMAT_RGBAH, Color(0, 0, 0, 1))
	if _sim == null:
		_sim = ShaderMaterial.new()
		_sim.shader = SIM_SHADER
	_recenter_window(true)


func _follows() -> bool:
	return maxf(size.x, size.y) + 1.0 > interaction_range


func _viewer() -> Node3D:
	return follow if follow else get_viewport().get_camera_3d()


## 移动模拟窗口。返回本帧每个子步需要滚动的 UV 偏移。
func _recenter_window(snap: bool) -> Vector2:
	if not is_inside_tree() or _state == null:
		return Vector2.ZERO
	var target := Vector2(global_position.x, global_position.z)
	if _follows():
		var node := _viewer()
		if node:
			target = Vector2(node.global_position.x, node.global_position.z)
	if snap:
		_win_center = target
		_push_interaction_uniforms()
		return Vector2.ZERO
	if not _follows() or (target - _win_center).length() < _win_size * 0.12:
		return Vector2.ZERO
	# 每帧两个子步各滚动一半，因此按 2 个纹素对齐，保证采样点始终落在纹素中心
	var step := _win_size / _state.get_width() * 2.0
	var moved := ((target - _win_center) / step).round() * step
	_win_center += moved
	_push_interaction_uniforms()
	return moved / _win_size * 0.5


func _push_interaction_uniforms() -> void:
	var window := Vector4(_win_center.x, _win_center.y, 1.0 / _win_size, 1.0 / _win_size)
	for m: ShaderMaterial in [_material, ground_material]:
		if m:
			# 设一次贴图，引擎就要把用这个材质的几百块草全部重新登记一遍。镜头走几米就会来到这里，所以没换就不要再设
			if m.get_shader_parameter(&"interaction_map") != _state:
				m.set_shader_parameter(&"interaction_map", _state)
			m.set_shader_parameter(&"interaction_window", window)


func _update_interaction(delta: float) -> void:
	var scroll := _recenter_window(false)
	var tall := _get_profile().blade_height * 1.05
	var half := _win_size * 0.5
	var near: Array[GrassInteractor3D] = []
	for body in GrassInteractor3D.active:
		if not body.is_visible_in_tree():
			continue
		body.advance(delta)
		var ext := body.extent()
		if absf(body.current.x - _win_center.x) > half + ext or absf(body.current.z - _win_center.y) > half + ext:
			continue
		body.lift = body.bottom - get_height_at(body.current)
		if body.lift <= tall * 2.0:
			near.append(body)
	if near.size() > MAX_BODIES:
		# 超出上限时只保留离镜头（或跟随目标）最近的
		var viewer := _viewer()
		var eye := viewer.global_position if viewer else global_position
		near.sort_custom(func(a: GrassInteractor3D, b: GrassInteractor3D) -> bool:
			return a.current.distance_squared_to(eye) < b.current.distance_squared_to(eye))
		near.resize(MAX_BODIES)
	var count := 0
	for body in near:
		var speed := Vector2(body.velocity.x, body.velocity.z)
		var v := speed.length()
		var dir := speed / v if v > 0.02 else Vector2.ZERO
		_u_path[count] = Vector4(body.previous.x, body.previous.z, body.current.x, body.current.z)
		_u_foot[count] = Vector4(body.core_half.x, body.core_half.y, body.core_dir.x, body.core_dir.y)
		_u_shape[count] = Vector4(body.edge_radius, maxf(body.lift, 0.0), body.roundness, body.strength)
		_u_motion[count] = Vector4(dir.x, dir.y, v, body.wake)
		count += 1
		if body.still_time < 0.5:
			_awake = maxf(_awake, recovery_time * 1.8)
	if count != _body_total:
		_body_total = count
		_awake = maxf(_awake, recovery_time * 1.8)

	var waves := _waves.size()
	for i in range(waves - 1, -1, -1):
		var w := _waves[i]
		w.age += delta
		if w.age > 1.1:
			_waves.remove_at(i)
	waves = _waves.size()
	for i in waves:
		var w := _waves[i]
		var grown: float = 1.0 - exp(-w.age * 3.6)
		_u_wave_a[i] = Vector4(w.pos.x, w.pos.y, w.radius * grown, w.radius * 0.16 + 0.05)
		_u_wave_b[i] = Vector4(w.power * pow(maxf(1.0 - grown, 0.0), 0.65), 0.0, 0.0, 0.0)

	if _awake <= 0.0 and scroll == Vector2.ZERO:
		return    # 草已完全恢复且没有物体在动：GPU 零开销
	_awake -= delta

	_sim.set_shader_parameter(&"window_center", _win_center)
	_sim.set_shader_parameter(&"window_size", Vector2(_win_size, _win_size))
	_sim.set_shader_parameter(&"scroll_uv", scroll)
	_sim.set_shader_parameter(&"dt", delta * 0.5)
	_sim.set_shader_parameter(&"grass_height", tall)
	_sim.set_shader_parameter(&"recover_fast", bounce)
	_sim.set_shader_parameter(&"recover_slow", 2.6 / recovery_time)
	_sim.set_shader_parameter(&"residue", residue)
	_sim.set_shader_parameter(&"body_count", count)
	_sim.set_shader_parameter(&"body_path", _u_path)
	_sim.set_shader_parameter(&"body_foot", _u_foot)
	_sim.set_shader_parameter(&"body_shape", _u_shape)
	_sim.set_shader_parameter(&"body_motion", _u_motion)
	_sim.set_shader_parameter(&"wave_count", waves)
	_sim.set_shader_parameter(&"wave_a", _u_wave_a)
	_sim.set_shader_parameter(&"wave_b", _u_wave_b)
	var rect := Rect2i(0, 0, _state.get_width(), _state.get_height())
	# 两个子步：写入暂存贴图，再写回。对外的贴图对象始终不变，其它材质可长期引用
	_scratch.blit_rect(rect, _state, Color.WHITE, 0, _sim)
	_state.blit_rect(rect, _scratch, Color.WHITE, 0, _sim)


# ------------------------------------------------------------------ 属性

func _set_size(v: Vector2) -> void:
	size = Vector2(maxf(v.x, 0.5), maxf(v.y, 0.5))
	rebuild()


func _set_edge_softness(v: float) -> void:
	edge_softness = v
	if _material:
		_material.set_shader_parameter(&"edge_softness", v)


func _set_profile(v: GrassProfile) -> void:
	if profile and profile.changed.is_connected(_on_profile_changed):
		profile.changed.disconnect(_on_profile_changed)
	profile = v
	if profile:
		profile.changed.connect(_on_profile_changed)
	_on_profile_changed()


func _on_profile_changed() -> void:
	if profile and _material and profile.structure_key() == _structure:
		_push_profile()
	else:
		_queue_build()


func _set_wind(v: GrassWind) -> void:
	if wind and wind.changed.is_connected(_push_wind):
		wind.changed.disconnect(_push_wind)
	wind = v
	if wind:
		wind.changed.connect(_push_wind)
	_push_wind()


func _set_quality(v: Quality) -> void:
	quality = v
	_queue_build()


func _set_lod_scale(v: float) -> void:
	lod_scale = v
	_update_lod()


func _set_density(v: float) -> void:
	var had_grass := density > 0.0
	density = clampf(v, 0.0, MAX_DENSITY)
	if _material == null:
		return
	var need := _capacity_for(density)
	if need > _capacity or density < _capacity * 0.42:
		_queue_build()    # 换一档网格；同一根草在各档里的位置相同，看不出切换
	else:
		_material.set_shader_parameter(&"density_scale", density / _capacity)
		_push_profile()
	if had_grass != (density > 0.0):
		_update_lod()


func _set_style(v: Style) -> void:
	if v == Style.CUSTOM:
		if profile:
			var copy: GrassProfile = profile.duplicate()
			copy.preset = &""
			profile = copy
	else:
		profile = _load_style(v)
	notify_property_list_changed()


func _get_style() -> Style:
	if profile == null:
		return Style.MEADOW
	return maxi(STYLE_FILES.find(profile.preset), 0) as Style


func _set_adaptive(v: bool) -> void:
	adaptive = v
	_auto_scale = 1.0
	if v and is_inside_tree() and not Engine.is_editor_hint():
		RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)
	_update_lod()


func _set_ground_mode(v: GroundMode) -> void:
	ground_mode = v
	rebuild()


func _set_ground_layers(v: int) -> void:
	ground_layers = v
	rebuild()


func _set_max_slope(v: float) -> void:
	max_slope = v
	rebuild()


func _set_ground_resolution(v: float) -> void:
	ground_resolution = v
	rebuild()


func _set_heightmap(v: Texture2D) -> void:
	heightmap = v
	rebuild()


func _set_heightmap_height(v: float) -> void:
	heightmap_height = v
	rebuild()


func _set_density_mask(v: Texture2D) -> void:
	density_mask = v
	for m: ShaderMaterial in [_material, ground_material]:
		if m:
			m.set_shader_parameter(&"density_mask", v)


func _set_ground_material(v: ShaderMaterial) -> void:
	ground_material = v
	if _material:
		_push_ground()
		_push_weather()
		_push_heat()


func _set_follow_season(v: bool) -> void:
	follow_season = v
	_update_season()


func _set_season(v: float) -> void:
	season = v
	_update_season()


func _set_react_to_weather(v: bool) -> void:
	react_to_weather = v
	_push_weather()


func _set_interaction(v: bool) -> void:
	interaction = v
	if _material:
		_build_interaction()


func _set_interaction_range(v: float) -> void:
	interaction_range = v
	if _material:
		_build_interaction()


func _set_shadows(v: Shadows) -> void:
	shadows = v
	_update_lod()
