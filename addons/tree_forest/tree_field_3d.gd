@tool
@icon("icons/tree_field.svg")
class_name TreeField3D
extends Node3D
## 一片树林。放进场景、设好范围就会自动撒树，贴合地形，避开河道、房屋和陡坡。
##
## [b]性能设计[/b][br]
## · 只有镜头附近的树是真正的网格，走到哪里建到哪里：树林再大，引擎要管的物体数量也不变[br]
## · 远处每棵树只有一个面片，一整块树林一次绘制[br]
## · 网格之间靠叶簇连续缩放过渡，网格与面片之间用抖动，没有任何半透明[br]
## · 投影用单独的最简网格，只在近处开启；更远处用一张暗影贴片代替

signal rebuilt

enum Quality { LOW, MEDIUM, HIGH }
enum Style { REALISTIC, TOON, LOW_POLY }
enum GroundMode {
	FLAT,       ## 平地：树都长在本节点所在平面
	COLLISION,  ## 贴合下方的碰撞体。加入 no_grass 组的物体（石头、房屋）上不长树
}

const STYLE_NAMES: PackedStringArray = ["写实", "旷野卡通", "低多边形"]
const PRESET_NAMES: PackedStringArray = ["broadleaf", "birch", "pine"]
const Baker := preload("tree_impostor_baker.gd")
const LeafFall := preload("tree_leaf_fall.gd")

## LOD 距离按这个垂直视角标定，其它视角自动换算
const REFERENCE_FOV := 60.0
const TIERS: Array[Dictionary] = [
	{lod = [9.0, 20.0, 42.0], shadow = 16.0, far = 400.0, frame = 128},
	{lod = [14.0, 32.0, 60.0], shadow = 28.0, far = 800.0, frame = 128},
	{lod = [22.0, 48.0, 90.0], shadow = 42.0, far = 1400.0, frame = 160},
]
const FADE := 0.14                 # 网格换成面片的过渡段，占距离的比例
const CELL := 12.0                 # 近处的树按这么大的格子增减
const BLOCK := 64.0                # 远景面片按这么大的块合并绘制
const MAX_TREES := 200000
## 近处每棵树的几个实例：0、1、2 是三级网格，另外两个是
const SHADOW := 3                  # 只用来投影的最简网格
const TWIGS := 4                   # 叶子落了才露出来的小枝，从 1 级开始画（0 级网格里本来就有）

const LEAF_SHADERS := [preload("shaders/tree_leaves.gdshader"), preload("shaders/tree_leaves_toon.gdshader"), preload("shaders/tree_leaves_low_poly.gdshader")]
const CARD_SHADERS := [preload("shaders/tree_impostor.gdshader"), preload("shaders/tree_impostor_toon.gdshader"), preload("shaders/tree_impostor_low_poly.gdshader")]
const BARK_SHADER := preload("shaders/tree_bark.gdshader")
const SHADE_SHADER := preload("shaders/tree_shade.gdshader")
const LEAF_MAPS := [preload("textures/leaf_broad.png"), preload("textures/leaf_small.png"), preload("textures/leaf_oak.png"), preload("textures/leaf_needle.png")]
const TWIG_MAP := preload("textures/twig.png")
const BARK_MAP := preload("textures/bark_rough.png")
const NOISE := preload("textures/tree_noise.png")

## 树林长宽（米）。
@export var size := Vector2(100.0, 100.0): set = _set_size
## 每 100 平方米几棵树。2 是疏林，6 是密林。
@export_range(0.0, 30.0, 0.05) var density := 3.0: set = _set_density
## 成片程度：0 = 均匀，1 = 一片密林一片空地。
@export_range(0.0, 1.0, 0.01) var clustering := 0.45: set = _set_clustering
## 有哪些树。留空使用自带的阔叶树、白桦和松树。
@export var species: Array[TreeSpecies] = []: set = _set_species
@export var style := Style.REALISTIC: set = _set_style
@export var quality := Quality.MEDIUM: set = _set_quality
@export var layout_seed := 1: set = _set_layout_seed

@export_group("四季")
## 跟随天气插件（SkyWeather3D）的日期：春天发芽开花，秋天变色落叶，冬天光枝。场景里没有天气插件时用下面的 Season。
@export var follow_season := true: set = _set_follow_season
## 季节：0 初春，1 初夏，2 初秋，3 初冬。可以每帧改，没有开销，远处的树也不用重拍。
@export_range(0.0, 4.0, 0.01) var season := 1.0: set = _set_season
## 不管什么季节，至少有这么深的秋色：0 = 按季节来，1 = 深秋。常绿树不变。
@export_range(0.0, 1.0, 0.01) var autumn := 0.0: set = _set_autumn
## 在季节之上再减掉一些叶子：1 = 按季节来，0 = 枯枝。常绿树不受影响。
@export_range(0.0, 1.0, 0.01) var leaf_amount := 1.0: set = _set_leaf_amount
## 落叶和花瓣飘落的多少。0 = 不飘。
@export_range(0.0, 2.0, 0.01) var falling_leaves := 1.0: set = _set_falling_leaves
@export_range(0.2, 3.0, 0.01) var brightness := 1.0: set = _set_brightness

@export_group("地形")
@export var ground_mode := GroundMode.COLLISION: set = _set_ground_mode
@export_flags_3d_physics var ground_layers := 1: set = _set_ground_layers
## 坡度超过该角度的地方不长树。
@export_range(0.0, 90.0, 1.0, "degrees") var max_slope := 38.0: set = _set_max_slope
## 树干离河岸、房屋、石头至少多远（米）。
@export_range(0.0, 20.0, 0.1, "suffix:m") var clearance := 1.6: set = _set_clearance
## 密度遮罩（红色通道：白 = 长树，黑 = 不长）。铺满整个范围。
@export var density_mask: Texture2D: set = _set_density_mask
## 边缘过渡宽度（米）：越靠近边界树越少。
@export_range(0.0, 100.0, 0.5, "suffix:m") var edge_softness := 8.0: set = _set_edge_softness

@export_group("碰撞")
## 给树干加圆柱碰撞体。树冠没有碰撞，否则会被当成屋顶，挡住树下的雨雪。
@export var collision := true: set = _set_collision
@export_flags_3d_physics var collision_layer := 1: set = _set_collision_layer

@export_group("风")
## 跟随天气插件（SkyWeather3D）的风、雨、雪。场景里没有天气插件时使用下面的设置。
@export var react_to_weather := true: set = _set_react_to_weather
@export_range(0.0, 360.0, 0.5, "degrees") var wind_direction := 35.0: set = _set_wind_direction
@export_range(0.0, 2.0, 0.01) var wind_strength := 0.35: set = _set_wind_strength

@export_group("性能")
## 在画质档位基础上缩放 LOD 距离。运行时可随时改。
@export_range(0.3, 3.0, 0.01) var lod_scale := 1.0: set = _set_lod_scale
## 近处的树是否投影。
@export var shadows := true: set = _set_shadows
## 自适应：GPU 吃紧时自动缩短 LOD 距离，空闲时恢复。
@export var adaptive := false: set = _set_adaptive
@export_range(24, 240, 1, "suffix:fps") var target_fps := 60

@export_group("编辑器")
@export var preview_in_editor := true
@export_tool_button("重新生成树林", "Reload") var _rebuild_button: Callable = rebuild


class Kind:
	var species: TreeSpecies
	var lods: Array[Array] = []        # [变体][级别] -> ArrayMesh。会落叶的树多一个：露出来的小枝
	var bark := ShaderMaterial.new()
	var leaves := ShaderMaterial.new()
	var card := ShaderMaterial.new()
	var reach := 1.0
	var top := 1.0
	var radius := 1.0                  # 以 height/2 为球心，包住整棵树
	var shots: Array[Resource] = []    # [深浅遮蔽, 法线, 按轮廓裁好的面片, 光枝]

	func sheds() -> bool:
		return species.sheds()


var _kinds: Array[Kind] = []
var _pos := PackedVector3Array()       # 局部坐标
var _yaw := PackedFloat32Array()
var _scale := PackedFloat32Array()
var _kind := PackedByteArray()
var _variant := PackedByteArray()
var _normal := PackedVector3Array()
var _cells := {}                       # Vector2i -> PackedInt32Array，近处网格按格增减
var _roots := {}                       # 树根占的格子，草地用来避让
var _felled := {}                      # 砍掉的树 -> 原来的大小
var _to_fell := PackedVector3Array()   # 存档里砍掉的树
var _restoring := false                # 读到了存档，还没撒树，撒好以后再砍
var _active := {}                      # Vector2i -> Array[RID]
var _pool := {}                        # [种类, 变体, 级别] -> Array[RID]
var _blocks: Array[Dictionary] = []    # 远景 {rid, multimesh, kind, radius}
var _shades: Array[RID] = []
var _shade_meshes: Array[ArrayMesh] = []
var _shade_material := ShaderMaterial.new()
var _bodies: Array[StaticBody3D] = []
var _placed := false
var _placed_at := 0
var _dirty_shape := true
var _dirty := false
var _building := false
var _near := Vector2i(1 << 29, 0)      # 上次更新时镜头所在的格子
var _cuts := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
var _zoom := 1.0
var _sun_range := 45.0
var _travel := 0.0
var _weather := {}
var _heat := {}                        # 热力图，见 HeatField3D
var _heat_time := 0.0
var _auto_scale := 1.0
var _auto := Vector3.ZERO              # 累计：时间，GPU 毫秒，帧数
var _season := {when = -1.0, autumn = 0.0, leaves = 1.0, spring = 0.0, bloom = 0.0, falling = 0.0, petals = 0.0}
var _bare := false                     # 叶子掉了一些，要画露出来的小枝
var _fall: LeafFall


# ------------------------------------------------------------------ 公开接口

## 重新撒树（改了地形、移动了房屋之后调用）。
func rebuild() -> void:
	_placed = false
	_queue_build()


static func style_names() -> PackedStringArray:
	return STYLE_NAMES


func get_tree_count() -> int:
	return _pos.size()


## 第 i 棵树的位置（世界坐标），做砍树、鸟巢、小地图时用。
func get_tree_position(i: int) -> Vector3:
	return global_transform * _pos[i]


## 离某点最近的树的编号，超出 reach 米返回 -1。
func find_tree(world_position: Vector3, reach := 3.0) -> int:
	var p := to_local(world_position)
	var best := -1
	var best_d := reach * reach
	var a := _cell_of(p - Vector3(reach, 0.0, reach))
	var b := _cell_of(p + Vector3(reach, 0.0, reach))
	for y in range(a.y, b.y + 1):
		for x in range(a.x, b.x + 1):
			for i: int in _cells.get(Vector2i(x, y), []):
				var d := Vector2(_pos[i].x - p.x, _pos[i].z - p.z).length_squared()
				if d < best_d and _scale[i] > 0.0:
					best_d = d
					best = i
	return best


## 某点周围 reach 米内的所有树。
func get_trees_near(world_position: Vector3, reach: float) -> PackedInt32Array:
	var p := to_local(world_position)
	var out := PackedInt32Array()
	var a := _cell_of(p - Vector3(reach, 0.0, reach))
	var b := _cell_of(p + Vector3(reach, 0.0, reach))
	for y in range(a.y, b.y + 1):
		for x in range(a.x, b.x + 1):
			for i: int in _cells.get(Vector2i(x, y), []):
				if _scale[i] > 0.0 and Vector2(_pos[i].x - p.x, _pos[i].z - p.z).length_squared() < reach * reach:
					out.append(i)
	return out


## 第 i 棵树的大小。HeatField3D 用它摆火焰，也可以用来放鸟巢、掉落物。
func get_tree_shape(i: int) -> Dictionary:
	if i < 0 or i >= _pos.size() or _scale[i] <= 0.0:
		return {}
	var s := _species_of(i)
	var k := _scale[i]
	return {position = global_transform * _pos[i], height = s.height * k, crown_radius = s.crown_radius * k, crown_start = s.crown_start,
			trunk_radius = s.trunk_radius * k, evergreen = s.evergreen}


## 第 i 棵树上可以停鸟、挂灯笼的枝头（世界坐标）。都在真正的树枝上，冬天叶子落光了也不会悬空。
func get_perches(i: int) -> PackedVector3Array:
	if i < 0 or i >= _pos.size() or _scale[i] <= 0.0:
		return PackedVector3Array()
	var s := _species_of(i)
	var v := _variant[i] % s.variants
	var key := [s.structure_key(), v]
	if not _perches.has(key):
		_perches[key] = TreeMeshBuilder.perches(s, v)
	return global_transform * _local_transform(i) * (_perches[key] as PackedVector3Array)


## 落叶树现在还剩多少叶子（0–1），已经算上季节。
func get_leaf_amount() -> float:
	return _season.leaves


## 草地插件会问：秋天哪些地方会有落叶？返回 area（世界坐标）里每棵落叶树的 (x, z, 树冠半径)。
func get_leaf_litter(area: AABB) -> PackedVector3Array:
	_ensure_placed()
	var out := PackedVector3Array()
	for i in _pos.size():
		var s := _species_of(i)
		if _scale[i] > 0.0 and not s.evergreen and s.leaf_clusters > 0:
			var p := global_transform * _pos[i]
			var r := s.crown_radius * _scale[i]
			if p.x > area.position.x - r and p.x < area.end.x + r and p.z > area.position.z - r and p.z < area.end.z + r:
				out.append(Vector3(p.x, p.z, r))
	return out


## 落叶的两种颜色：按各树种的比重平均。
func get_leaf_litter_colors() -> Array[Color]:
	var a := Color(0, 0, 0, 0)
	var b := Color(0, 0, 0, 0)
	for s in _list():
		if not s.evergreen and s.leaf_clusters > 0:
			a += Color(s.autumn_a, 1.0) * s.weight
			b += Color(s.autumn_b, 1.0) * s.weight
	return [a / maxf(a.a, 0.001), b / maxf(b.a, 0.001)]


## 移除一棵树（砍伐、道路施工）。重新生成后会恢复。
func remove_tree(i: int) -> void:
	if i < 0 or i >= _pos.size() or _scale[i] <= 0.0:
		return
	_felled[i] = _scale[i]
	_scale[i] = 0.0
	_refresh_trees([i])


## 还在撒树、生成网格。
func is_building() -> bool:
	return _dirty or _building


## 交出会变化的状态：砍掉了哪些树。烧焦的树记在 HeatField3D 里。
func save_state() -> Dictionary:
	var felled := PackedVector3Array()
	for i: int in _felled:
		felled.append(_pos[i])
	return {felled = felled, travel = _travel}


## 恢复 save_state() 交出的状态：砍掉的树不再长出来，后来才砍的树长回来。
func load_state(from: Dictionary) -> void:
	_travel = from.get("travel", _travel)
	_to_fell = from.get("felled", PackedVector3Array())
	_restoring = true
	if _placed:
		var changed := _restore_felled()
		if changed:
			_refresh_trees(changed)
	_process.call_deferred(0.0)      # 等镜头也回到原位，立刻换好近处的树。游戏暂停着的时候，_process 不会自己执行


func get_statistics() -> Dictionary:
	var near := 0
	for list: Array in _active.values():
		near += list.size()
	return {trees = _pos.size(), near_instances = near, far_blocks = _blocks.size(), lod_scale = lod_scale * _auto_scale}


## 草地插件会问：这里能不能长草？树根占的地方不长。
func blocks_grass_at(world_position: Vector3) -> bool:
	_ensure_placed()
	var p := to_local(world_position)
	for i: int in _roots.get(Vector2i(floori(p.x), floori(p.z)), []):
		var r := _species_of(i).trunk_radius * _scale[i] * 1.5
		if Vector2(p.x - _pos[i].x, p.z - _pos[i].z).length_squared() < r * r:
			return true
	return false


func get_bounds() -> AABB:
	return global_transform * AABB(Vector3(-size.x * 0.5, -200.0, -size.y * 0.5), Vector3(size.x, 400.0, size.y))


## 贴着地面的范围轮廓，编辑器用它画范围框。
func get_outline() -> PackedVector3Array:
	var h := size * 0.5
	var c: Array[Vector3] = [Vector3(-h.x, 0, -h.y), Vector3(h.x, 0, -h.y), Vector3(h.x, 0, h.y), Vector3(-h.x, 0, h.y)]
	var out := PackedVector3Array()
	for i in 4:
		out.append_array([c[i], c[(i + 1) % 4], c[i], c[i] + Vector3.UP * 3.0])
	return out


# ------------------------------------------------------------------ 生命周期

func _init() -> void:
	set_notify_transform(true)
	_shade_material.shader = SHADE_SHADER


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_ENTER_WORLD:
			add_to_group(&"tree_field")
			add_to_group(&"saveable")
			add_to_group(&"grass_blocker")
			add_to_group(&"weather_listener")
			add_to_group(&"heat_listener")
			_placed_at = Time.get_ticks_usec()
			if adaptive and not Engine.is_editor_hint():
				RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)
			_queue_build()
		NOTIFICATION_EXIT_WORLD, NOTIFICATION_PREDELETE:
			_free_all()
		NOTIFICATION_TRANSFORM_CHANGED:
			if _placed and is_inside_tree():
				rebuild()
		NOTIFICATION_VISIBILITY_CHANGED:
			if is_inside_tree():
				_update_visible()


func _process(delta: float) -> void:
	if _kinds.is_empty() or _building or not is_visible_in_tree():
		return
	if Engine.is_editor_hint() and not preview_in_editor:
		return
	var speed: float = _weather.get("wind_speed", 0.0) if _follows_weather() else 2.0 + wind_strength * 9.0
	# 在贴图周期处回绕，数值不会越来越大而丢失精度
	_travel = fposmod(_travel + (2.0 + speed * 0.9) * delta, 90.0)
	for k in _kinds:
		for m: ShaderMaterial in [k.bark, k.leaves, k.card]:
			m.set_shader_parameter(&"wind_travel", _travel)
	var cam := _camera()
	if cam:
		var zoom := _view_zoom(cam)
		if absf(zoom / _zoom - 1.0) > 0.08:
			_zoom = zoom
			_update_lod()
		_follow(cam.global_position)
	if adaptive and not Engine.is_editor_hint():
		_update_adaptive(delta)


func _camera() -> Camera3D:
	if Engine.is_editor_hint():
		var editor := Engine.get_singleton(&"EditorInterface")
		return editor.get_editor_viewport_3d(0).get_camera_3d() if editor else null
	return get_viewport().get_camera_3d()


# ------------------------------------------------------------------ 构建

func _queue_build() -> void:
	_dirty = true
	_flush.call_deferred()


func _species_of(i: int) -> TreeSpecies:
	return _list()[_kind[i]]


var _defaults: Array[TreeSpecies] = []

func _list() -> Array[TreeSpecies]:
	var out: Array[TreeSpecies] = []
	for s in species:
		if s:
			out.append(s)
	if out.is_empty():
		if _defaults.is_empty():
			var dir := NOISE.resource_path.get_base_dir().get_base_dir()
			for n in PRESET_NAMES:
				_defaults.append(load("%s/presets/%s.tres" % [dir, n]))
		return _defaults
	return out


func _flush() -> void:
	if not _dirty or _building or not is_inside_tree():
		return
	_dirty = false
	_building = true
	if ground_mode == GroundMode.COLLISION and not _placed:
		# 等物理世界里有了碰撞体再贴合。草地可能会先来问，那时就已经撒好了
		await get_tree().physics_frame
		await get_tree().physics_frame
		if not is_inside_tree():
			_building = false
			return
	_ensure_placed()
	_free_instances()
	_build_bodies()
	if DisplayServer.get_name() != "headless":      # 专用服务器只需要碰撞
		if _dirty_shape:
			await _build_kinds()
			if not is_inside_tree():
				_building = false
				return
		_find_sun()
		_push_all()
		_build_blocks()
		_build_shades()
		_update_lod()
		if _fall:
			_fall.free_all()
		_fall = LeafFall.new(self)
		_fall.set_season(self, _season)
		_fall.show(is_visible_in_tree())
		_push_weather()
		_push_heat()
	_building = false
	_announce()
	rebuilt.emit()
	if _dirty:
		_flush.call_deferred()


## 这几棵树砍掉了，或者长回来了。
func _refresh_trees(changed: Array[int]) -> void:
	_build_roots()
	if _building:
		_dirty = true      # 正在生成，做完以后再来一遍
		return
	for i in changed:
		_release(_cell_of(_pos[i]))
	_near = Vector2i(1 << 29, 0)
	_build_blocks()
	_build_shades()
	_build_bodies()
	_announce()


## 让砍掉的树和 _to_fell 一致，返回变了的那些。按位置认树：调过范围或密度后，编号会变。
func _restore_felled() -> Array[int]:
	_restoring = false
	var gone := {}
	for p in _to_fell:
		for i: int in _cells.get(_cell_of(p), []):
			if Vector2(_pos[i].x - p.x, _pos[i].z - p.z).length_squared() < 0.04:
				gone[i] = true
	var changed: Array[int] = []
	for i: int in _felled.keys():
		if not gone.has(i):
			_scale[i] = _felled[i]
			_felled.erase(i)
			changed.append(i)
	for i: int in gone:
		if not _felled.has(i):
			_felled[i] = _scale[i]
			_scale[i] = 0.0
			changed.append(i)
	return changed


func _announce() -> void:
	get_tree().call_group(&"grass_field", &"on_blocker_changed", self, _placed_at)


func _cell_of(p: Vector3) -> Vector2i:
	return Vector2i(floori(p.x / CELL), floori(p.z / CELL))


## 撒树：抖动网格，间距天然均匀；再按遮罩、成片噪声、坡度和障碍物剔除。
func _ensure_placed() -> void:
	if _placed or not is_inside_tree():
		return
	_placed = true
	_placed_at = Time.get_ticks_usec()
	_pos.clear()
	_yaw.clear()
	_scale.clear()
	_kind.clear()
	_variant.clear()
	_normal.clear()
	_cells.clear()
	_felled.clear()
	var list := _list()
	var total := 0.0
	for s in list:
		total += s.weight
	if density > 0.0 and total > 0.0:
		var rng := RandomNumberGenerator.new()
		rng.seed = layout_seed
		var woods := FastNoiseLite.new()
		woods.seed = layout_seed
		woods.frequency = 0.018
		woods.fractal_octaves = 2
		var mix := FastNoiseLite.new()
		mix.seed = layout_seed + 7
		mix.frequency = 0.03
		var mask := density_mask.get_image() if density_mask else null
		if mask and mask.is_compressed():
			mask.decompress()
		var gap := 10.0 / sqrt(density * (1.0 + clustering * 0.8))
		var nx := ceili(size.x / gap)
		var nz := ceili(size.y / gap)
		if nx * nz > MAX_TREES:
			push_warning("TreeField3D：树太多，已限制在 %d 棵以内。请减小范围或密度。" % MAX_TREES)
			gap *= sqrt(float(nx * nz) / MAX_TREES)
			nx = floori(size.x / gap)
			nz = floori(size.y / gap)
		var space := get_world_3d().direct_space_state if ground_mode == GroundMode.COLLISION else null
		var query := PhysicsRayQueryParameters3D.new()
		query.collision_mask = ground_layers
		var probe := PhysicsShapeQueryParameters3D.new()
		var ball := SphereShape3D.new()
		ball.radius = maxf(clearance, 0.1)
		probe.shape = ball
		probe.collision_mask = ground_layers
		var blockers := get_tree().get_nodes_in_group(&"grass_blocker").filter(func(n: Node) -> bool:
			return n != self and not n is TreeField3D and n is Node3D and n.is_visible_in_tree() and n.has_method(&"blocks_grass_at"))
		var limit := cos(deg_to_rad(max_slope))
		var g := global_transform
		var up := g.basis.y.normalized()
		var inv := g.affine_inverse()
		for iz in nz:
			for ix in nx:
				# 先取完随机数再判断去留：改一个参数时，其余的树不会全部换位置
				var x := (ix + 0.5 + rng.randf_range(-0.36, 0.36)) * gap - size.x * 0.5
				var z := (iz + 0.5 + rng.randf_range(-0.36, 0.36)) * gap - size.y * 0.5
				var luck := rng.randf()
				var pick := rng.randf()
				var yaw := rng.randf() * TAU
				var grow := rng.randf_range(-1.0, 1.0)
				var variant := rng.randi() & 0xff
				if absf(x) > size.x * 0.5 or absf(z) > size.y * 0.5:
					continue
				var chance := lerpf(1.0, smoothstep(-0.22, 0.30, woods.get_noise_2d(x, z)) * (1.0 + clustering), clustering) / (1.0 + clustering * 0.8)
				if mask:
					chance *= mask.get_pixel(clampi(int((x / size.x + 0.5) * mask.get_width()), 0, mask.get_width() - 1),
							clampi(int((z / size.y + 0.5) * mask.get_height()), 0, mask.get_height() - 1)).r
				if edge_softness > 0.0:
					chance *= clampf(minf(size.x * 0.5 - absf(x), size.y * 0.5 - absf(z)) / edge_softness, 0.0, 1.0)
				if luck >= chance:
					continue
				var world := g * Vector3(x, 0.0, z)
				var normal := up
				if space:
					query.from = world + up * 500.0
					query.to = world - up * 500.0
					query.exclude = []
					var hit := _ground_hit(space, query)
					if hit.is_empty() or (hit.normal as Vector3).dot(up) < limit:
						continue
					world = hit.position
					normal = hit.normal
					probe.transform = Transform3D(Basis.IDENTITY, world)
					if clearance > 0.0 and _near_obstacle(space, probe):
						continue
				var blocked := false
				for b: Node3D in blockers:
					for o: Vector2 in [Vector2.ZERO, Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1)]:
						if b.blocks_grass_at(world + Vector3(o.x, 0.0, o.y) * clearance):
							blocked = true
							break
					if blocked:
						break
				if blocked:
					continue
				# 同一种树倾向于长在一起
				var roll := fposmod(pick * 0.45 + (mix.get_noise_2d(x, z) * 1.3 + 0.5) * 0.55, 1.0) * total
				var kind := 0
				while kind < list.size() - 1 and roll >= list[kind].weight:
					roll -= list[kind].weight
					kind += 1
				var i := _pos.size()
				_pos.append(inv * world)
				_yaw.append(yaw)
				_scale.append(1.0 + grow * list[kind].size_variation)
				_kind.append(kind)
				_variant.append(variant)
				_normal.append((inv.basis * normal).normalized())
				var cell := _cell_of(_pos[i])
				if not _cells.has(cell):
					_cells[cell] = PackedInt32Array()
				_cells[cell].append(i)
	if _restoring:
		_restore_felled()
	_build_roots()


## 树根占的一米见方的格子。
func _build_roots() -> void:
	_roots.clear()
	for i in _pos.size():
		if _scale[i] <= 0.0:
			continue
		var r := _species_of(i).trunk_radius * _scale[i] * 1.5
		var p := _pos[i]
		for z in range(floori(p.z - r), floori(p.z + r) + 1):
			for x in range(floori(p.x - r), floori(p.x + r) + 1):
				var key := Vector2i(x, z)
				if not _roots.has(key):
					_roots[key] = PackedInt32Array()
				_roots[key].append(i)


## 真正的地面：跳过会动的物体和别的树；落在 no_grass 物体上时返回空。
func _ground_hit(space: PhysicsDirectSpaceState3D, query: PhysicsRayQueryParameters3D) -> Dictionary:
	var skip: Array[RID] = []
	for guard in 8:
		var hit := space.intersect_ray(query)
		if hit.is_empty():
			return hit
		var body: Object = hit.collider
		if body is Node and body.has_meta(&"tree_trunks") or body is RigidBody3D or body is CharacterBody3D or body is AnimatableBody3D:
			skip.append(hit.rid)
			query.exclude = skip
			continue
		return {} if body is Node and body.is_in_group(&"no_grass") else hit
	return {}


func _near_obstacle(space: PhysicsDirectSpaceState3D, probe: PhysicsShapeQueryParameters3D) -> bool:
	for hit in space.intersect_shape(probe, 8):
		var body: Object = hit.collider
		if body is Node and body.is_in_group(&"no_grass") and not body.has_meta(&"tree_trunks"):
			return true
	return false


func _build_bodies() -> void:
	for body in _bodies:
		if is_instance_valid(body):
			body.queue_free()
	_bodies.clear()
	if not collision or Engine.is_editor_hint():
		return
	var groups := {}
	for i in _pos.size():
		if _scale[i] > 0.0:
			var key := Vector2i(floori(_pos[i].x / BLOCK), floori(_pos[i].z / BLOCK))
			if not groups.has(key):
				groups[key] = PackedInt32Array()
			groups[key].append(i)
	for key: Vector2i in groups:
		var body := StaticBody3D.new()
		body.collision_layer = collision_layer
		body.collision_mask = 0
		body.add_to_group(&"no_grass")
		body.set_meta(&"tree_trunks", true)
		for i: int in groups[key]:
			var s := _species_of(i)
			var shape := CylinderShape3D.new()
			shape.radius = s.trunk_radius * _scale[i]
			shape.height = s.height * _scale[i] * maxf(s.crown_start, 0.2) + 0.5
			var id := body.create_shape_owner(body)
			body.shape_owner_add_shape(id, shape)
			body.shape_owner_set_transform(id, Transform3D(Basis.IDENTITY, _pos[i] + Vector3.UP * (shape.height * 0.5 - 0.5)))
		_bodies.append(body)
		add_child(body, false, Node.INTERNAL_MODE_BACK)


## 在工作线程里生成所有树的网格，再拍远景照片。同样参数的网格在多片树林之间共用。
static var _cache := {}
static var _perches := {}              # 每种树形的枝头，见 get_perches()

func _build_kinds() -> void:
	_dirty_shape = false
	var list := _list()
	var low_poly := style == Style.LOW_POLY
	var jobs: Array[Dictionary] = []
	var kinds: Array[Kind] = []
	for s in list:
		var kind := Kind.new()
		kind.species = s
		if not s.changed.is_connected(_on_species_changed):
			s.changed.connect(_on_species_changed)
		for v in s.variants:
			var key := str([s.structure_key(), v, low_poly])
			var job := {kind = kind, species = s, variant = v, key = key, out = {}, meshes = [] as Array[ArrayMesh]}
			if _cache.has(key):
				for w: WeakRef in _cache[key].meshes:
					if w.get_ref():
						job.meshes.append(w.get_ref())
				if job.meshes.size() == _cache[key].meshes.size():
					job.out = _cache[key]
				else:
					job.meshes.clear()
			jobs.append(job)
		kinds.append(kind)
	var todo := jobs.filter(func(j: Dictionary) -> bool: return j.out.is_empty())
	if todo:
		var task := WorkerThreadPool.add_group_task(func(i: int) -> void:
			todo[i].out = TreeMeshBuilder.build(todo[i].species, todo[i].variant, low_poly), todo.size(), -1, true)
		while not WorkerThreadPool.is_group_task_completed(task):
			await get_tree().process_frame
			if not is_inside_tree():
				WorkerThreadPool.wait_for_group_task_completion(task)
				return
		WorkerThreadPool.wait_for_group_task_completion(task)
	for j in jobs:
		var kind: Kind = j.kind
		if j.meshes.is_empty():
			for parts: Array in j.out.lods:
				j.meshes.append(TreeMeshBuilder.commit(parts))
			_cache[j.key] = {meshes = j.meshes.map(func(m: ArrayMesh) -> WeakRef: return weakref(m)), reach = j.out.reach, top = j.out.top, ball = j.out.ball}
		kind.lods.append(j.meshes)
		kind.reach = maxf(kind.reach, j.out.reach)
		kind.top = maxf(kind.top, j.out.top)
		kind.radius = maxf(kind.radius, j.out.ball * 1.04)
	_free_pool()
	_kinds = kinds
	await _take_shots()


func _take_shots() -> void:
	for i in _kinds.size():
		var kind := _kinds[i]
		var s := kind.species
		var meshes: Array[ArrayMesh] = []
		for v in kind.lods:
			meshes.append(v[0])
		var shots := await Baker.bake(self, meshes, {
			leaf_map = LEAF_MAPS[s.leaf], twig_map = TWIG_MAP, bark_map = BARK_MAP, noise_map = NOISE, solid = style == Style.LOW_POLY,
			birch = float(s.bark),
		}, TIERS[quality].frame, kind.radius, s.height * 0.5, kind.sheds())
		if shots.is_empty() or not is_inside_tree():
			return
		kind.shots = shots


## 远景面片：一块树林里同一种树合成一次绘制。
func _build_blocks() -> void:
	for b in _blocks:
		RenderingServer.free_rid(b.rid)
		RenderingServer.free_rid(b.multimesh)
	_blocks.clear()
	if _kinds.is_empty():
		return
	var groups := {}
	for i in _pos.size():
		if _scale[i] > 0.0:
			var key := Vector3i(floori(_pos[i].x / BLOCK), floori(_pos[i].z / BLOCK), _kind[i])
			if not groups.has(key):
				groups[key] = PackedInt32Array()
			groups[key].append(i)
	var scenario := get_world_3d().scenario
	for key: Vector3i in groups:
		var ids: PackedInt32Array = groups[key]
		var kind := _kinds[key.z]
		var data := PackedFloat32Array()
		var box := AABB(_pos[ids[0]], Vector3.ZERO)
		for i in ids:
			var xf := _local_transform(i)
			var b := xf.basis
			data.append_array([b.x.x, b.y.x, b.z.x, xf.origin.x, b.x.y, b.y.y, b.z.y, xf.origin.y, b.x.z, b.y.z, b.z.z, xf.origin.z,
					float(_variant[i] % kind.lods.size()), 0.0, 0.0, 0.0])
			box = box.expand(xf.origin).expand(xf.origin + Vector3.UP * kind.top * _scale[i])
		var mm := RenderingServer.multimesh_create()
		RenderingServer.multimesh_set_mesh(mm, kind.shots[2].get_rid())
		RenderingServer.multimesh_allocate_data(mm, ids.size(), RenderingServer.MULTIMESH_TRANSFORM_3D, false, true)
		RenderingServer.multimesh_set_buffer(mm, data)
		var rid := RenderingServer.instance_create2(mm, scenario)
		box = box.grow(kind.radius * 0.6)
		RenderingServer.instance_set_custom_aabb(rid, box)
		RenderingServer.instance_set_transform(rid, global_transform)
		RenderingServer.instance_geometry_set_material_override(rid, kind.card.get_rid())
		RenderingServer.instance_geometry_set_cast_shadows_setting(rid, RenderingServer.SHADOW_CASTING_SETTING_OFF)
		_blocks.append({rid = rid, multimesh = mm, kind = kind, radius = box.size.length() * 0.5})
	_update_far()


## 树下的暗影：每棵树一小片贴着坡面的网格，一整块合成一次绘制。
func _build_shades() -> void:
	for rid in _shades:
		RenderingServer.free_rid(rid)
	_shades.clear()
	_shade_meshes.clear()
	if _kinds.is_empty():
		return
	var groups := {}
	for i in _pos.size():
		if _scale[i] > 0.0:
			var key := Vector2i(floori(_pos[i].x / BLOCK), floori(_pos[i].z / BLOCK))
			if not groups.has(key):
				groups[key] = PackedInt32Array()
			groups[key].append(i)
	for key: Vector2i in groups:
		var v := PackedVector3Array()
		var uv := PackedVector2Array()
		var root := PackedVector2Array()
		var kept := PackedColorArray()
		var idx := PackedInt32Array()
		for i: int in groups[key]:
			var keeps := Color(0.0 if _kinds[_kind[i]].sheds() else 1.0, 0.0, 0.0)
			var r := _species_of(i).crown_radius * _scale[i] * 1.15
			var n := _normal[i]
			var side := n.cross(Vector3.BACK).normalized() * r
			var front := side.normalized().cross(n) * r
			var base := v.size()
			for q: Vector2 in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]:
				v.append(_pos[i] + side * q.x - front * q.y + n * (0.12 + r * 0.05))
				uv.append(q)
				root.append(Vector2(_pos[i].x, _pos[i].z))
				kept.append(keeps)
			idx.append_array([base, base + 1, base + 2, base, base + 2, base + 3])
		var a := []
		a.resize(Mesh.ARRAY_MAX)
		a[Mesh.ARRAY_VERTEX] = v
		a[Mesh.ARRAY_TEX_UV] = uv
		a[Mesh.ARRAY_TEX_UV2] = root
		a[Mesh.ARRAY_COLOR] = kept
		a[Mesh.ARRAY_INDEX] = idx
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
		var rid := RenderingServer.instance_create2(mesh.get_rid(), get_world_3d().scenario)
		RenderingServer.instance_set_transform(rid, global_transform)
		RenderingServer.instance_geometry_set_material_override(rid, _shade_material.get_rid())
		RenderingServer.instance_geometry_set_cast_shadows_setting(rid, RenderingServer.SHADOW_CASTING_SETTING_OFF)
		_shades.append(rid)
		_shade_meshes.append(mesh)


func _local_transform(i: int) -> Transform3D:
	return Transform3D(Basis(Vector3.UP, _yaw[i]).scaled(Vector3.ONE * _scale[i]), _pos[i])


# ------------------------------------------------------------------ 近处的树

## 镜头换了格子才更新：把走近的格子建出来，走远的收回去。
func _follow(eye: Vector3) -> void:
	var p := global_transform.affine_inverse() * eye
	var here := _cell_of(p)
	if here == _near:
		return
	_near = here
	var reach := (_cuts[3] + CELL * 1.5) / maxf(global_basis.y.length(), 0.01)
	var n := ceili(reach / CELL)
	var keep := {}
	for y in range(-n, n + 1):
		for x in range(-n, n + 1):
			if Vector2(x, y).length() * CELL <= reach:
				var cell := here + Vector2i(x, y)
				if _cells.has(cell):
					keep[cell] = true
					if not _active.has(cell):
						_acquire(cell)
	for cell: Vector2i in _active.keys():
		if not keep.has(cell):
			_release(cell)
	if _fall:
		_fall.gather(self, p)


func _acquire(cell: Vector2i) -> void:
	var out: Array = []
	var g := global_transform
	var shown := is_visible_in_tree()
	for i: int in _cells[cell]:
		if _scale[i] <= 0.0:
			continue
		var kind := _kinds[_kind[i]]
		var v := _variant[i] % kind.lods.size()
		var xf := g * _local_transform(i)
		for level in kind.lods[v].size() + 1:
			var key := Vector3i(_kind[i], v, level)
			var free: Array = _pool.get(key, [])
			var rid: RID
			if free:
				rid = free.pop_back()
			else:
				rid = _make_instance(kind, v, level)
			RenderingServer.instance_set_transform(rid, xf)
			RenderingServer.instance_set_visible(rid, shown and _shows(level))
			out.append([key, rid])
	_active[cell] = out


## 这一类实例现在要不要画。
func _shows(level: int) -> bool:
	match level:
		SHADOW: return shadows
		TWIGS: return _bare
	return true


func _make_instance(kind: Kind, variant: int, level: int) -> RID:
	var mesh: ArrayMesh = kind.lods[variant][[0, 1, 2, 2, 3][level]]
	var rid := RenderingServer.instance_create2(mesh.get_rid(), get_world_3d().scenario)
	RenderingServer.instance_set_surface_override_material(rid, 0, kind.bark.get_rid())
	if mesh.get_surface_count() > 1:
		RenderingServer.instance_set_surface_override_material(rid, 1, kind.leaves.get_rid())
	# 包围盒以树的正中为中心，引擎切换 LOD 的距离就和着色器里算的一致
	var h := kind.species.height
	var tall := maxf(kind.top * 1.08, h + 0.4)
	var wide := kind.reach + h * 0.08
	RenderingServer.instance_set_custom_aabb(rid, AABB(Vector3(-wide, h - tall, -wide), Vector3(wide * 2.0, tall * 2.0 - h, wide * 2.0)))
	RenderingServer.instance_geometry_set_cast_shadows_setting(rid,
			RenderingServer.SHADOW_CASTING_SETTING_SHADOWS_ONLY if level == SHADOW else RenderingServer.SHADOW_CASTING_SETTING_OFF)
	RenderingServer.instance_attach_object_instance_id(rid, get_instance_id())
	_apply_range(rid, level)
	return rid


func _apply_range(rid: RID, level: int) -> void:
	var from := _cuts[level] if level < SHADOW else (0.0 if level == SHADOW else _cuts[1])
	var to := _cuts[level + 1] if level < SHADOW else (_shadow_range() if level == SHADOW else _cuts[3])
	RenderingServer.instance_geometry_set_visibility_range(rid, from, to, 0.0, 0.0, RenderingServer.VISIBILITY_RANGE_FADE_DISABLED)


func _release(cell: Vector2i) -> void:
	for e: Array in _active.get(cell, []):
		RenderingServer.instance_set_visible(e[1], false)
		if not _pool.has(e[0]):
			_pool[e[0]] = []
		_pool[e[0]].append(e[1])
	_active.erase(cell)


func _free_pool() -> void:
	for cell: Vector2i in _active.keys():
		_release(cell)
	for list: Array in _pool.values():
		for rid: RID in list:
			RenderingServer.free_rid(rid)
	_pool.clear()
	_near = Vector2i(1 << 29, 0)


func _free_instances() -> void:
	_free_pool()
	for b in _blocks:
		RenderingServer.free_rid(b.rid)
		RenderingServer.free_rid(b.multimesh)
	_blocks.clear()
	for rid in _shades:
		RenderingServer.free_rid(rid)
	_shades.clear()
	_shade_meshes.clear()


func _free_all() -> void:
	_free_instances()
	if _fall:
		_fall.free_all()
		_fall = null
	for body in _bodies:
		if is_instance_valid(body):
			body.queue_free()
	_bodies.clear()


# ------------------------------------------------------------------ LOD

func _shadow_range() -> float:
	return minf(TIERS[quality].shadow * lod_scale * _auto_scale * _zoom, _sun_range + 4.0)


func _update_lod() -> void:
	var lod: Array = TIERS[quality].lod
	var k := lod_scale * _auto_scale * _zoom
	# 大树看起来更大，切换得晚一些；最后一级是网格与面片交接完成的距离
	_cuts = PackedFloat32Array([0.0, lod[0] * k, lod[1] * k, lod[2] * k * (1.0 + FADE)])
	for list: Array in _active.values():
		for e: Array in list:
			_apply_range(e[1], e[0].z)
	for key: Vector3i in _pool:
		for rid: RID in _pool[key]:
			_apply_range(rid, key.z)
	var shadow_far := _shadow_range() - 2.0
	var fade := Vector2(shadow_far * 0.78, shadow_far) if shadows else Vector2(0.0, 0.01)
	for kind in _kinds:
		for m: ShaderMaterial in [kind.bark, kind.leaves, kind.card]:
			m.set_shader_parameter(&"lod_distance", Vector4(_cuts[1], _cuts[2], lod[2] * k, _cuts[3]))
			m.set_shader_parameter(&"shadow_fade", fade)
	_shade_material.set_shader_parameter(&"shadow_fade", fade)
	_shade_material.set_shader_parameter(&"far", minf(TIERS[quality].far * k, 320.0))
	for rid in _shades:
		RenderingServer.instance_geometry_set_visibility_range(rid, 0.0, minf(TIERS[quality].far * k, 320.0) + BLOCK, 0.0, 0.0, RenderingServer.VISIBILITY_RANGE_FADE_DISABLED)
	_near = Vector2i(1 << 29, 0)
	_update_far()


func _update_far() -> void:
	var lod: Array = TIERS[quality].lod
	var k := lod_scale * _auto_scale * _zoom
	for b in _blocks:
		# 整块都在网格范围内时不提交
		RenderingServer.instance_geometry_set_visibility_range(b.rid, maxf(lod[2] * k - b.radius, 0.0), TIERS[quality].far * k + b.radius, 0.0, 0.0, RenderingServer.VISIBILITY_RANGE_FADE_DISABLED)


func _update_visible() -> void:
	var on := is_visible_in_tree()
	for list: Array in _active.values():
		for e: Array in list:
			RenderingServer.instance_set_visible(e[1], on and _shows(e[0].z))
	for b in _blocks:
		RenderingServer.instance_set_visible(b.rid, on)
	for rid in _shades:
		RenderingServer.instance_set_visible(rid, on)
	if _fall:
		_fall.show(on)


## 画面放大倍率：瞄准镜（窄视角）里的树看起来更大，LOD 距离按比例拉远。
func _view_zoom(cam: Camera3D) -> float:
	var k := absf(cam.get_camera_projection().y.y) * tan(deg_to_rad(REFERENCE_FOV * 0.5))
	if cam.projection == Camera3D.PROJECTION_ORTHOGONAL:
		k *= (global_position - cam.global_position).length()
	return clampf(k, 0.4, 8.0)


## 太阳阴影画到多远：树的投影没必要超过它。
func _find_sun() -> void:
	_sun_range = 45.0
	for light: DirectionalLight3D in get_tree().root.find_children("*", "DirectionalLight3D", true, false):
		if light.shadow_enabled and light.is_visible_in_tree():
			_sun_range = light.directional_shadow_max_distance


## 以 GPU 实测耗时为准，缓慢调整 LOD 距离。
func _update_adaptive(delta: float) -> void:
	var gpu := RenderingServer.viewport_get_measured_render_time_gpu(get_viewport().get_viewport_rid())
	_auto += Vector3(delta, gpu if gpu > 0.0 else delta * 800.0, 1.0)
	if _auto.x < 0.5:
		return
	var used := _auto.y / _auto.z / (1000.0 / target_fps)
	_auto = Vector3.ZERO
	var next := _auto_scale
	if used > 0.88:
		next = maxf(_auto_scale * 0.90, 0.45)
	elif used < 0.60:
		next = minf(_auto_scale * 1.04, 1.0)
	if not is_equal_approx(next, _auto_scale):
		_auto_scale = next
		_update_lod()


# ------------------------------------------------------------------ 材质

func _push_all() -> void:
	for kind in _kinds:
		var s := kind.species
		kind.leaves.shader = LEAF_SHADERS[style]
		kind.card.shader = CARD_SHADERS[style]
		kind.bark.shader = BARK_SHADER
		var toon := style != Style.REALISTIC
		for m: ShaderMaterial in [kind.bark, kind.leaves, kind.card]:
			m.set_shader_parameter(&"noise_map", NOISE)
			m.set_shader_parameter(&"tree_height", s.height)
			for key: StringName in [&"leaf_dark", &"leaf_light", &"autumn_a", &"autumn_b", &"translucency_color", &"translucency", &"bark_dark", &"bark_light", &"blossom_color", &"blossom_ratio"]:
				m.set_shader_parameter(key, s.get(key))
			if toon:      # 风格化的颜色更明快
				m.set_shader_parameter(&"leaf_dark", s.leaf_dark.lerp(s.leaf_light, 0.3))
				m.set_shader_parameter(&"leaf_light", Color.from_hsv(s.leaf_light.h, minf(s.leaf_light.s * 1.02, 1.0), minf(s.leaf_light.v * 1.2, 1.0)))
			m.set_shader_parameter(&"brightness", brightness)
			m.set_shader_parameter(&"lod_keep", Vector2(TreeMeshBuilder.KEEP[1], TreeMeshBuilder.KEEP[2]))
		kind.leaves.set_shader_parameter(&"leaf_map", LEAF_MAPS[s.leaf])
		kind.leaves.set_shader_parameter(&"twig_map", TWIG_MAP)
		kind.bark.set_shader_parameter(&"bark_map", BARK_MAP)
		kind.bark.set_shader_parameter(&"birch", float(s.bark))
		kind.bark.set_shader_parameter(&"look", style)
		kind.card.set_shader_parameter(&"radius", kind.radius)
		if kind.shots:
			kind.card.set_shader_parameter(&"shot_map", kind.shots[0])
			kind.card.set_shader_parameter(&"shot_normal", kind.shots[1])
			kind.card.set_shader_parameter(&"shot_bare", kind.shots[3])
			kind.card.set_shader_parameter(&"has_bare", kind.shots[3] != null)
	_update_season(true)
	_push_weather()
	_push_heat()


func _heat_materials() -> Array[ShaderMaterial]:
	var out: Array[ShaderMaterial] = [_shade_material]
	for kind in _kinds:
		out.append_array([kind.bark, kind.leaves, kind.card])
	if _fall:
		out.append(_fall.get_material())
	return out


## 由 HeatField3D 调用：拿到热力图，着火的树在着色器里自己变焦、掉光叶子。空字典表示它离开了场景。
func _on_heat(heat: Dictionary) -> void:
	_heat = heat
	_heat_time = heat.get("now", 0.0)
	_push_heat()


func _on_heat_time(now: float) -> void:
	_heat_time = now
	for m in _heat_materials():
		m.set_shader_parameter(&"heat_now", now)


func _push_heat() -> void:
	for m in _heat_materials():
		m.set_shader_parameter(&"heat_map", _heat.get("map"))
		m.set_shader_parameter(&"heat_window", _heat.get("window", Vector4.ZERO))
		m.set_shader_parameter(&"heat_now", _heat_time)


func _follows_weather() -> bool:
	return react_to_weather and _weather.has("wind_speed")


## 天气变化时由天气插件调用。没有天气插件也可以自己调用，例如 {wetness = 1.0, rain = 0.6, snow_cover = 0.0}。
func _on_weather(weather: Dictionary) -> void:
	_weather = weather
	_update_season()
	_push_weather()


## 季节换算成树的样子。日期和现实里温带的阔叶林差不多：4 月发芽，9 月底变色，11 月落光。
func _update_season(force := false) -> void:
	var now := season
	if follow_season and _weather.has("season"):
		now = _weather.season
	now = fposmod(now, 4.0)
	if not force and absf(now - float(_season.when)) < 0.003:
		return
	_season = {
		when = now,
		autumn = maxf(autumn, smoothstep(2.05, 2.70, now)),
		leaves = leaf_amount * smoothstep(0.15, 0.72, now) * (1.0 - smoothstep(2.45, 2.98, now)),
		spring = 1.0 - smoothstep(0.45, 0.86, now),
		bloom = smoothstep(0.14, 0.32, now) * (1.0 - smoothstep(0.55, 0.70, now)),
		falling = falling_leaves * smoothstep(2.25, 2.60, now) * (1.0 - smoothstep(2.90, 3.05, now)),
		petals = falling_leaves * smoothstep(0.40, 0.58, now) * (1.0 - smoothstep(0.74, 0.84, now)),
	}
	for kind in _kinds:
		var sheds := kind.sheds()
		for m: ShaderMaterial in [kind.bark, kind.leaves, kind.card]:
			m.set_shader_parameter(&"autumn", _season.autumn if sheds else 0.0)
			m.set_shader_parameter(&"leaf_amount", _season.leaves if sheds else 1.0)
			m.set_shader_parameter(&"spring", _season.spring if sheds else 0.0)
			m.set_shader_parameter(&"bloom", _season.bloom if sheds else 0.0)
	_shade_material.set_shader_parameter(&"leaf_amount", _season.leaves)
	if _bare != (_season.leaves < 1.0):
		_bare = not _bare
		var on := is_visible_in_tree()
		for list: Array in _active.values():
			for e: Array in list:
				if e[0].z == TWIGS:
					RenderingServer.instance_set_visible(e[1], on and _bare)
	if _fall:
		_fall.set_season(self, _season)


func _push_weather() -> void:
	var direction := wind_direction
	var strength := wind_strength
	var gust := 0.7
	if _follows_weather():
		direction = float(_weather.get("wind_direction", 0.0))
		strength = minf(0.06 + float(_weather.wind_speed) * 0.075, 1.5)
		gust = 0.35 + float(_weather.get("gust", 0.5)) * 0.8
	for m in _heat_materials():
		if m == _shade_material:
			continue
		m.set_shader_parameter(&"wind_direction", Vector2.from_angle(deg_to_rad(direction)))
		m.set_shader_parameter(&"wind_strength", strength)
		m.set_shader_parameter(&"wind_gust", gust)
		for key: StringName in [&"wetness", &"rain", &"snow_cover"]:
			m.set_shader_parameter(key, float(_weather.get(key, 0.0)) if react_to_weather else 0.0)
	# 积雪的地面上，树下的暗影淡一些
	_shade_material.set_shader_parameter(&"strength", 0.75 - 0.30 * float(_weather.get("snow_cover", 0.0)))


# ------------------------------------------------------------------ 属性

func _on_species_changed() -> void:
	_dirty_shape = true
	rebuild()


func _replace() -> void:
	if is_inside_tree():
		rebuild()


func _restyle() -> void:
	_dirty_shape = true
	if is_inside_tree():
		_queue_build()


func _set_size(v: Vector2) -> void: size = v.max(Vector2.ONE); _replace()
func _set_density(v: float) -> void: density = maxf(v, 0.0); _replace()
func _set_clustering(v: float) -> void: clustering = v; _replace()
func _set_layout_seed(v: int) -> void: layout_seed = v; _replace()
func _set_ground_mode(v: GroundMode) -> void: ground_mode = v; _replace()
func _set_ground_layers(v: int) -> void: ground_layers = v; _replace()
func _set_max_slope(v: float) -> void: max_slope = v; _replace()
func _set_clearance(v: float) -> void: clearance = v; _replace()
func _set_density_mask(v: Texture2D) -> void: density_mask = v; _replace()
func _set_edge_softness(v: float) -> void: edge_softness = v; _replace()
func _set_species(v: Array[TreeSpecies]) -> void: species = v; _dirty_shape = true; _replace()
func _set_style(v: Style) -> void: style = v; _restyle()
func _set_quality(v: Quality) -> void: quality = v; _restyle()
func _set_follow_season(v: bool) -> void: follow_season = v; _update_season(true)
func _set_season(v: float) -> void: season = v; _update_season()
func _set_autumn(v: float) -> void: autumn = v; _update_season(true)
func _set_leaf_amount(v: float) -> void: leaf_amount = v; _update_season(true)
func _set_falling_leaves(v: float) -> void: falling_leaves = v; _update_season(true)
func _set_brightness(v: float) -> void: brightness = v; _push_all()
func _set_react_to_weather(v: bool) -> void: react_to_weather = v; _push_weather()
func _set_wind_direction(v: float) -> void: wind_direction = v; _push_weather()
func _set_wind_strength(v: float) -> void: wind_strength = v; _push_weather()
func _set_lod_scale(v: float) -> void: lod_scale = v; _update_lod()


func _set_collision(v: bool) -> void:
	collision = v
	if _placed and is_inside_tree():
		_build_bodies()


func _set_collision_layer(v: int) -> void:
	collision_layer = v
	for body in _bodies:
		body.collision_layer = v


func _set_shadows(v: bool) -> void:
	shadows = v
	_update_lod()
	_update_visible()


func _set_adaptive(v: bool) -> void:
	adaptive = v
	_auto_scale = 1.0
	if is_inside_tree() and v and not Engine.is_editor_hint():
		RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)
	_update_lod()
