@tool
@icon("icons/heat_field.svg")
class_name HeatField3D
extends Node3D
## 火和热。放进场景、设好范围，草地和树木就能被点燃；篝火会融化周围的雪和冰。
##
## [b]为什么不慢[/b][br]
## · 火怎么蔓延不是每帧重算：一格点着时，就算好相邻的格子几秒后会着，到点再处理。没有火的时候什么都不算[br]
## · 贴图里存的是“什么时候点着”，草叶、地面、树叶在着色器里各自算出烧到了哪一步，脚本不逐帧改贴图[br]
## · 火焰、烟、火星合成一次绘制，灯光有固定的上限，都不投影[br]
## · 同时燃烧的格数有上限，快到上限时火会蔓延得慢一些，不会拖垮帧率

## 一片草地着了。
signal ignited(world_position: Vector3)
## 一棵树着了。
signal tree_ignited(field: Node3D, index: int)
## 所有的火都灭了。
signal burnt_out

enum Quality { LOW, MEDIUM, HIGH }

const Cards := preload("fire_cards.gd")
## 面片总数、每几格放一张火焰、灯光数量、同时燃烧的格数、同时燃烧的树、每棵树几张火焰
const TIERS: Array[Dictionary] = [
	{cards = 260, every = 0.34, lights = 1, cells = 320, trees = 4, tree_cards = 13, thin = Vector2(8.0, 40.0)},
	{cards = 520, every = 0.60, lights = 2, cells = 640, trees = 8, tree_cards = 20, thin = Vector2(12.0, 55.0)},
	{cards = 900, every = 0.80, lights = 4, cells = 1100, trees = 14, tree_cards = 28, thin = Vector2(18.0, 80.0)},
]
const NEVER := 1000.0            # 没着过的格子。贴图存的是半精度浮点数，数值不能太大
const DONE := -100.0             # 早就烧完了
const EPOCH := 48.0              # 每隔这么久把时间起点往后挪一次，保住半精度的精度
const TICK := 16.0               # 事件按 1/16 秒归到一起
const FLAME := 3.4               # 一格草明火烧几秒
const SMOKE := 9.0               # 它冒出的烟几秒散尽
const COOL := 13.0               # 一格草从点着到完全冷却
const TREE_BURN := 30.0          # 一棵树从点着到只剩焦黑的树干
const MAX_EVENTS := 160          # 每帧最多处理几件事，其余的顺延到下一帧
const MAX_SIDE := 512
enum Op { GRASS, OUT, COLD, TREE_SPREAD, TREE_COLD }

## 火能蔓延、雪能融化的范围（米），以本节点为中心。不随节点旋转。
@export var size := Vector2(64.0, 64.0): set = _set_size
## 每格多大。越小，火的边缘越细，火也越密。
@export_range(0.25, 2.0, 0.05, "suffix:m") var cell_size := 0.5: set = _set_cell_size
@export var quality := Quality.MEDIUM: set = _set_quality

@export_group("蔓延")
## 没有风、草是干的时候，火每秒烧出去多远。
@export_range(0.05, 3.0, 0.01, "suffix:m/s") var spread_speed := 0.42
## 风的影响：顺风快，逆风慢。0 = 不受风影响。
@export_range(0.0, 3.0, 0.01) var wind_influence := 1.0
## 烧到树下时，树会不会着。
@export var burn_trees := true
## 一棵着火的树引燃旁边的树的可能性。0 = 只烧自己。
@export_range(0.0, 1.0, 0.01) var tree_spread := 0.55
## 雨势超过这个值，火就会被浇灭。
@export_range(0.0, 1.0, 0.01) var rain_to_douse := 0.25

@export_group("融雪")
## 篝火化开周围的雪大约要几秒。
@export_range(1.0, 300.0, 1.0, "suffix:s") var melt_time := 25.0

@export_group("画面")
@export var smoke := true
## 火光照亮周围。不投影。
@export var lights := true
@export_enum("写实", "卡通") var look := 0: set = _set_look

var _n := Vector2i.ZERO
var _origin := Vector2.ZERO                 # 范围的左上角（世界坐标）
var _at := PackedFloat32Array()             # 每格草什么时候点着（_clock 的绝对时间）
var _tree_at := PackedFloat32Array()
var _melt := PackedFloat32Array()
var _fuel := PackedFloat32Array()           # 可燃程度，-1 = 还没问过
var _height := PackedFloat32Array()
var _bytes := PackedByteArray()
var _image: Image
var _map: ImageTexture
var _dirty := false
var _sent := 0.0
var _clock := 0.0
var _epoch := 0.0
var _events := {}                           # 第几个 1/16 秒 -> 要做的事
var _tick := 0
var _done_in_tick := 0
var _pending := 0
var _burning := 0
var _burning_trees := 0
var _trees := {}                            # 格子 -> [树林, 编号]
var _power := 1.0
var _quench := false
var _burnt := false                         # 有没有东西着过火
var _cards: Cards
var _tree_cards: Cards                       # 树上的火单独一池，草地大火不会把它挤掉
var _lamps: Array[OmniLight3D] = []
var _recent := PackedInt32Array()           # 最近点着的格子，用来摆灯
var _recent_tree := {}
var _lamp_wait := 0.0
var _heat_wait := 0.0
var _warm := PackedInt32Array()             # 化过雪的格子
var _warm_next := 0
var _held := {}                             # 正被篝火烤着的格子
var _weather := {}
var _listeners := 0
var _was_active := false
var _ready_to_draw := false


# ------------------------------------------------------------------ 公开接口

## 在世界坐标处点火。范围里有草就点着草，有树就点着树。返回有没有点着东西。
func ignite(world_position: Vector3, radius := 0.6) -> bool:
	if _at.is_empty() or _too_wet():
		return false
	_wake()
	var lit := false
	var reach := ceili(radius / cell_size)
	var c := _cell_at(world_position)
	for z in range(c.y - reach, c.y + reach + 1):
		for x in range(c.x - reach, c.x + reach + 1):
			if x < 0 or z < 0 or x >= _n.x or z >= _n.y or Vector2(x - c.x, z - c.y).length() * cell_size > radius + cell_size * 0.5:
				continue
			var i := z * _n.x + x
			if _can_burn(i) and _at[i] > _clock + 0.2:
				_schedule(i, _clock + 0.05 + 0.25 * _luck(i, 3))
				lit = true
	for field in _tree_fields():
		var t: int = field.find_tree(world_position, radius + 0.6)
		if t >= 0:
			lit = ignite_tree(field, t) or lit
	return lit


## 点着树林里的第 index 棵树。
func ignite_tree(field: Node3D, index: int, delay := 0.1) -> bool:
	if _at.is_empty() or index < 0 or not field.has_method(&"get_tree_shape"):
		return false
	var shape: Dictionary = field.get_tree_shape(index)
	if shape.is_empty() or _too_wet():
		return false
	var c := _cell_at(shape.position)
	if c.x < 0 or c.y < 0 or c.x >= _n.x or c.y >= _n.y:
		return false
	var i := c.y * _n.x + c.x
	if _tree_at[i] < 1e8:
		return false      # 已经着了，或者烧过了
	_wake()
	var start := _clock + delay
	_burnt = true
	_tree_at[i] = start
	_put(i)
	_trees[i] = [field, index, shape]
	_burning_trees += 1
	_push(start + 5.0 + 2.0 * _luck(i, 1), i, Op.TREE_SPREAD)
	_push(start + TREE_BURN, i, Op.TREE_COLD)
	_dress_tree(i, shape, start - _epoch)
	tree_ignited.emit(field, index)
	return true


## 扑灭所有的火。已经烧掉的不会恢复。
func extinguish() -> void:
	_quench = true


## 让烧过的草和树恢复原样，火也一起灭掉。
func restore() -> void:
	if _at.is_empty():
		return
	var kept := {}
	for i: int in _held:      # 篝火正烤着的地方不动，其余的雪盖回来
		if _melt[i] > 0.0:
			kept[i] = _melt[i]
	_blank()
	for i: int in kept:
		_heat_up(i, kept[i])
	_quench = false
	_upload()
	_settle()


## 交出烧过的草和树、正在烧的火、化开的雪。什么都没发生过时是空的。存档用。
func save_state() -> Dictionary:
	if _at.is_empty() or not (_burnt or _warm.size() > 0):
		return {}
	var flaming := []
	for i: int in _recent_tree:
		flaming.append([i, _recent_tree[i].position])
	# 大数组的 duplicate() 只多记一个引用，之后谁先改动谁才真的复制，所以存档的这一帧几乎不花时间
	return {
		grid = _n, origin = _origin, cell = cell_size, clock = _clock, epoch = _epoch, burnt = _burnt,
		grass = _at.duplicate(), trees = _tree_at.duplicate(), melt = _melt.duplicate(), map = _bytes.duplicate(),
		warm = _warm.duplicate(), warm_next = _warm_next,
		events = _events.duplicate(true), tick = _tick, done = _done_in_tick, pending = _pending,
		burning = _burning, burning_trees = _burning_trees, flaming = flaming, recent = _recent.duplicate(),
		power = _power, quench = _quench,
	}


## 恢复 save_state() 交出的状态。烧到一半的火会接着烧。
func load_state(from: Dictionary) -> void:
	if _at.is_empty():
		return
	var changed: bool = _burnt or from.get("burnt", false)
	_blank()
	_held.clear()
	_cards.clear()
	_tree_cards.clear()
	_power = from.get("power", 1.0)
	_quench = from.get("quench", false)
	if from.has("grid"):
		_burnt = from.burnt
		_clock = from.clock
		_epoch = from.epoch
		if from.grid == _n and is_equal_approx(from.cell, cell_size) and (from.origin as Vector2).is_equal_approx(_origin):
			_at = from.grass.duplicate()
			_tree_at = from.trees.duplicate()
			_melt = from.melt.duplicate()
			_bytes = from.map.duplicate()
			_warm = from.warm.duplicate()
			_warm_next = from.warm_next
			_events = from.events.duplicate(true)
			_tick = from.tick
			_done_in_tick = from.done
			_pending = from.pending
			_burning = from.burning
			_burning_trees = from.burning_trees
			_recent = from.recent.duplicate()
		else:
			_refit(from)
	_upload()
	_rekindle.call_deferred(from.get("flaming", []) if _pending > 0 else [], changed)


## 存档之后又改过范围或格子大小：按位置对到新的格子上，当时还在烧的算作已经烧完。
func _refit(from: Dictionary) -> void:
	var grid: Vector2i = from.grid
	var burnt: PackedFloat32Array = from.grass
	var trees: PackedFloat32Array = from.trees
	var melt: PackedFloat32Array = from.melt
	for i in _at.size():
		var c := Vector2i(((_center_of(i) - from.origin) / float(from.cell)).floor())
		if c.x < 0 or c.y < 0 or c.x >= grid.x or c.y >= grid.y:
			continue
		var k := c.y * grid.x + c.x
		if burnt[k] <= _clock:
			_at[i] = -1e6
		if trees[k] <= _clock:
			_tree_at[i] = -1e6
		if melt[k] > 0.0:
			_melt[i] = melt[k]
			_warm.append(i)
		if burnt[k] <= _clock or trees[k] <= _clock or melt[k] > 0.0:
			_put(i)


## 读档的后半步：等草地和树林也都就位了，再把还在烧的火摆回去。
func _rekindle(flaming: Array, changed: bool) -> void:
	if _cards == null:
		return
	for one: Array in flaming:
		for field in get_tree().get_nodes_in_group(&"tree_field"):
			var t: int = field.find_tree(one[1], 0.3) if field.has_method(&"get_tree_shape") else -1
			if t >= 0:
				var shape: Dictionary = field.get_tree_shape(t)
				_trees[one[0]] = [field, t, shape]
				_dress_tree(one[0], shape, _tree_at[one[0]] - _epoch)
				break
	for i in _recent:
		_get_fuel(i)
	var ticks := _events.keys()
	ticks.sort()      # 先点着的先放，面片不够用时留下的是新的
	for tick: int in ticks:
		for e: int in _events[tick]:
			@warning_ignore("integer_division")
			var i := e / 8
			if e % 8 == Op.COLD and _age(_at[i]) < SMOKE and _get_fuel(i) >= 0.05:
				_dress_grass(i)
	var now := _clock - _epoch
	_cards.material.set_shader_parameter(&"now", now)
	_cards.material.set_shader_parameter(&"power", _power)
	get_tree().call_group(&"heat_listener", &"_on_heat_time", now)
	for lamp in _lamps:
		lamp.light_energy = 0.0
		lamp.visible = false
	if _pending > 0:
		_lamp_wait = 0.0
		_update_lamps(1.0)
	if changed:
		get_tree().call_group(&"heat_listener", &"_on_heat_settled", self)


## 重新询问哪里有草（改了草地之后调用；草地重新生成时会自动调用）。
func refresh_fuel() -> void:
	_fuel.fill(-1.0)


func is_burning_at(world_position: Vector3) -> bool:
	var i := _index_at(world_position)
	return i >= 0 and (_age(_at[i]) >= 0.0 and _age(_at[i]) < FLAME or _age(_tree_at[i]) >= 0.0 and _age(_tree_at[i]) < TREE_BURN * 0.7)


func is_burnt_at(world_position: Vector3) -> bool:
	var i := _index_at(world_position)
	return i >= 0 and _age(_at[i]) >= FLAME


## 这一块（中心、半边长）是不是全烧光了。草地用它把整块不再绘制。
func is_area_burnt(center: Vector2, half: float) -> bool:
	var a := Vector2i(((center - Vector2.ONE * half - _origin) / cell_size).floor())
	var b := Vector2i(((center + Vector2.ONE * half - _origin) / cell_size).floor())
	if a.x < 0 or a.y < 0 or b.x >= _n.x or b.y >= _n.y:
		return false
	for z in range(a.y, b.y + 1):
		for x in range(a.x, b.x + 1):
			if _age(_at[z * _n.x + x]) < FLAME:
				return false
	return true


## 世界坐标处的温度（℃）：天气的气温，加上附近的火。
func get_temperature_at(world_position: Vector3) -> float:
	var t: float = _weather.get("temperature", 18.0)
	for node in get_tree().get_nodes_in_group(&"heat_source"):
		var h: Dictionary = node.get_heat()
		if h.power > 0.0:
			var d := world_position.distance_to(h.position) / maxf(h.radius, 0.1)
			t += 420.0 * h.power * exp(-d * 5.0) + 14.0 * h.power * smoothstep(1.0, 0.2, d)
	if is_burning_at(world_position):
		t += 450.0
	return t


## 声音插件用它知道哪里在烧。
func get_sounds(listener: Vector3) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if _burning + _burning_trees == 0 or not is_visible_in_tree():
		return out
	var nearest := {}
	for i in _recent:      # 火线是一整条，每 8 米取最近的一点
		if _age(_at[i]) < 0.0 or _age(_at[i]) > FLAME:
			continue
		var c := _center_of(i)
		var p := Vector3(c.x, _height[i] + 0.3, c.y)
		var key := Vector2i(floori(c.x / 8.0), floori(c.y / 8.0))
		if not nearest.has(key) or listener.distance_squared_to(p) < listener.distance_squared_to(nearest[key]):
			nearest[key] = p
	for key: Vector2i in nearest:
		out.append({kind = &"fire", id = hash(key), position = nearest[key], strength = 0.8, size = 3.0, reach = 45.0, pitch = 0.94})
	for i: int in _recent_tree:
		var age := _age(_tree_at[i])
		if age > 0.5 and age < TREE_BURN * 0.8:
			var s: Dictionary = _recent_tree[i]
			out.append({kind = &"fire", id = -i - 1, position = s.position + Vector3.UP * s.height * 0.4, strength = 1.2, size = 4.0, reach = 60.0, pitch = 0.82})
	return out


func is_active() -> bool:
	return _pending > 0


func get_statistics() -> Dictionary:
	return {burning = _burning, burning_trees = _burning_trees, cards = _cards.count() + _tree_cards.count() if _cards else 0, cells = _n, active = _pending > 0, melted = _warm.size()}


## 范围框，编辑器用。
func get_outline() -> PackedVector3Array:
	var h := size * 0.5
	var c: Array[Vector3] = [Vector3(-h.x, 0, -h.y), Vector3(h.x, 0, -h.y), Vector3(h.x, 0, h.y), Vector3(-h.x, 0, h.y)]
	var out := PackedVector3Array()
	for i in 4:
		out.append_array([c[i], c[(i + 1) % 4], c[i], c[i] + Vector3.UP * 1.5])
	return out


# ------------------------------------------------------------------ 生命周期

func _notification(what: int) -> void:
	match what:
		NOTIFICATION_ENTER_WORLD:
			add_to_group(&"heat_field")
			add_to_group(&"saveable")
			add_to_group(&"sound_source")
			add_to_group(&"weather_listener")
			_ready_to_draw = DisplayServer.get_name() != "headless"
			if not Engine.is_editor_hint():
				_build()
		NOTIFICATION_EXIT_WORLD, NOTIFICATION_PREDELETE:
			if _cards:
				_cards.free_rids()
				_tree_cards.free_rids()
				_cards = null
				_tree_cards = null
			if what == NOTIFICATION_EXIT_WORLD and not Engine.is_editor_hint():
				get_tree().call_group(&"heat_listener", &"_on_heat", {})


func _build() -> void:
	_n = Vector2i((size / cell_size).ceil()).clampi(2, MAX_SIDE)
	_origin = Vector2(global_position.x, global_position.z) - Vector2(_n) * cell_size * 0.5
	var count := _n.x * _n.y
	for a: PackedFloat32Array in [_at, _tree_at, _melt, _fuel, _height]:
		a.resize(count)
	_fuel.fill(-1.0)
	_held.clear()
	_image = Image.create_empty(_n.x, _n.y, false, Image.FORMAT_RGBAH)
	_blank()
	_map = ImageTexture.create_from_image(_image)
	_dirty = false
	_build_view()
	_listeners = 0


## 所有的格子都回到没烧过、雪也没化过的样子。整块填，不逐格循环。
func _blank() -> void:
	_at.fill(INF)
	_tree_at.fill(INF)
	_melt.fill(0.0)
	_image.fill(Color(NEVER, 0.0, NEVER, 1.0))      # 与 _put() 写的一致
	_bytes = _image.get_data()
	_dirty = true
	_burnt = false
	_warm.clear()
	_events.clear()
	_pending = 0
	_burning = 0
	_burning_trees = 0
	_trees.clear()
	_recent.clear()
	_recent_tree.clear()


func _build_view() -> void:
	if _cards:
		_cards.free_rids()
		_tree_cards.free_rids()
	var tier: Dictionary = TIERS[quality]
	_cards = Cards.new(tier.cards, get_world_3d().scenario)
	_tree_cards = Cards.new(tier.trees * (tier.tree_cards + 3 + 3 * int(quality)), get_world_3d().scenario, _cards.material)
	_cards.material.set_shader_parameter(&"thin_out", TIERS[quality].thin)
	_cards.material.set_shader_parameter(&"look", look)
	for lamp in _lamps:
		lamp.queue_free()
	_lamps.clear()
	for i in int(TIERS[quality].lights):
		var lamp := OmniLight3D.new()
		lamp.light_color = Color(1.0, 0.56, 0.22)
		lamp.light_energy = 0.0
		lamp.omni_range = 9.0
		lamp.omni_attenuation = 1.4
		lamp.shadow_enabled = false
		lamp.visible = false
		lamp.top_level = true
		lamp.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		add_child(lamp, false, Node.INTERNAL_MODE_BACK)
		_lamps.append(lamp)
	_push_weather()


func _process(delta: float) -> void:
	if Engine.is_editor_hint() or _at.is_empty():
		return
	_greet()
	_heat_wait -= delta
	if _heat_wait <= 0.0:
		_heat_wait += 0.25
		_warm_up(0.25)
	if _pending > 0:
		_clock += delta
		_run_events()
		_update_power(delta)
		if _clock - _epoch > EPOCH:
			_rebase()
		var now := _clock - _epoch
		_cards.material.set_shader_parameter(&"now", now)
		_cards.material.set_shader_parameter(&"power", _power)
		get_tree().call_group(&"heat_listener", &"_on_heat_time", now)
		_update_lamps(delta)
		if _pending <= 0:
			_settle()
	if _dirty and Time.get_ticks_msec() - _sent > 80.0:
		_upload()


## 后来才加进场景的草地、树林也要拿到热力图。
func _greet() -> void:
	var count := get_tree().get_node_count_in_group(&"heat_listener")
	if count != _listeners:
		_listeners = count
		var window := Vector4(_origin.x, _origin.y, 1.0 / (_n.x * cell_size), 1.0 / (_n.y * cell_size))
		get_tree().call_group(&"heat_listener", &"_on_heat", {map = _map, window = window, now = _clock - _epoch, field = self})
		refresh_fuel()


func _wake() -> void:
	if _pending == 0:
		_quench = false
		_power = 1.0
		_tick = int(_clock * TICK)
		_done_in_tick = 0


## 火全灭了：收起所有面片和灯，让草地把烧光的整块停止绘制。
func _settle() -> void:
	_pending = 0
	_cards.clear()
	_tree_cards.clear()
	_trees.clear()
	_recent.clear()
	_recent_tree.clear()
	for lamp in _lamps:
		lamp.visible = false
	get_tree().call_group(&"heat_listener", &"_on_heat_settled", self)
	burnt_out.emit()


# ------------------------------------------------------------------ 蔓延

func _cell_at(p: Vector3) -> Vector2i:
	return Vector2i(((Vector2(p.x, p.z) - _origin) / cell_size).floor())


func _index_at(p: Vector3) -> int:
	var c := _cell_at(p)
	return c.y * _n.x + c.x if c.x >= 0 and c.y >= 0 and c.x < _n.x and c.y < _n.y else -1


func _center_of(i: int) -> Vector2:
	@warning_ignore("integer_division")
	return _origin + (Vector2(i % _n.x, i / _n.x) + Vector2(0.5, 0.5)) * cell_size


func _age(at: float) -> float:
	return _clock - at


## 每格固定的随机数。
func _luck(i: int, salt: int) -> float:
	return fposmod(sin(float(i % 9973) * 12.9898 + salt * 78.233) * 43758.5453, 1.0)


func _tree_fields() -> Array[Node]:
	return get_tree().get_nodes_in_group(&"tree_field").filter(func(n: Node) -> bool:
		return n.has_method(&"get_tree_shape") and n.is_visible_in_tree())


func _too_wet() -> bool:
	return float(_weather.get("rain", 0.0)) > rain_to_douse


## 这一格的草有多容易烧，顺便记下地面的高度。第一次用到时才去问草地，之后记住。
func _get_fuel(i: int) -> float:
	if _fuel[i] < 0.0:
		var c := _center_of(i)
		var best := 0.0
		for f in get_tree().get_nodes_in_group(&"fuel_source"):
			if f.is_visible_in_tree():
				var amount: float = f.get_fuel_at(Vector3(c.x, 0.0, c.y))
				if amount > best:
					best = amount
					_height[i] = f.get_height_at(Vector3(c.x, 0.0, c.y))
		_fuel[i] = best
	return _fuel[i]


func _can_burn(i: int) -> bool:
	if _get_fuel(i) < 0.05:
		return false
	return float(_weather.get("snow_cover", 0.0)) < 0.3 or _melt[i] > 0.5      # 雪盖住的草点不着


func _push(time: float, i: int, op: Op) -> void:
	var key := maxi(int(time * TICK), _tick)
	if not _events.has(key):
		_events[key] = PackedInt32Array()
	_events[key].append(i * 8 + op)
	_pending += 1


func _schedule(i: int, time: float) -> void:
	_burnt = true
	_at[i] = time
	_put(i)
	_push(time, i, Op.GRASS)


func _run_events() -> void:
	var budget := MAX_EVENTS
	var last := int(_clock * TICK)
	while _tick < last:
		if _events.has(_tick):
			# 处理途中可能又往这一格里加事件，所以每次都重新取长度
			while _done_in_tick < _events[_tick].size():
				if budget <= 0:
					return
				budget -= 1
				var e: int = _events[_tick][_done_in_tick]
				_done_in_tick += 1
				_pending -= 1
				@warning_ignore("integer_division")
				_handle(e / 8, e % 8)
				if _pending <= 0 and _events.is_empty():
					return      # 事件处理途中调用了 restore()
			_events.erase(_tick)
		_done_in_tick = 0
		_tick += 1


func _handle(i: int, op: int) -> void:
	match op:
		Op.GRASS:
			_burn_grass(i)
		Op.OUT:
			_burning -= 1
		Op.COLD:
			_at[i] = _clock - 1e6
			_put(i)
		Op.TREE_SPREAD:
			_spread_from_tree(i)
		Op.TREE_COLD:
			_burning_trees -= 1
			_tree_at[i] = -1e6
			_recent_tree.erase(i)
			_put(i)


func _burn_grass(i: int) -> void:
	var start := _at[i]
	if absf(start - _clock) > 1.5 or _age(start) < -0.1:
		return      # 后来改了主意：被更早的火抢先，或者被雨浇掉了
	if _quench or _too_wet():
		_at[i] = INF
		_put(i)
		return
	_burning += 1
	_push(start + FLAME, i, Op.OUT)
	_push(start + COOL, i, Op.COLD)
	_heat_up(i, 1.0)
	_dress_grass(i)
	_recent.append(i)
	if _recent.size() > 48:
		_recent = _recent.slice(16)
	var c := _center_of(i)
	var at := Vector3(c.x, _height[i], c.y)
	ignited.emit(at)
	_spread_grass(i, start)
	if burn_trees:
		for field in _tree_fields():
			var t: int = field.find_tree(at, 1.1)
			if t >= 0:
				ignite_tree(field, t, 1.2 + 2.5 * _luck(i, 15))


## 一格草上的火焰、烟和火星。
func _dress_grass(i: int) -> void:
	var c := _center_of(i)
	var at := Vector3(c.x, _height[i], c.y)
	var tier: Dictionary = TIERS[quality]
	var start := _at[i] - _epoch
	if _luck(i, 5) < tier.every:
		var s := cell_size * (1.15 + 0.75 * _luck(i, 6))
		var off := Vector3(_luck(i, 7) - 0.5, 0.0, _luck(i, 8) - 0.5) * cell_size
		_cards.add(Cards.Kind.FLAME, at + off - Vector3.UP * 0.22 * s, s, s * (1.15 + 0.6 * _fuel[i]), start, FLAME * (0.8 + 0.4 * _luck(i, 9)), _luck(i, 10))
	if smoke and _luck(i, 11) < 0.10 * cell_size / 0.5:
		_cards.add(Cards.Kind.SMOKE, at + Vector3.UP * 0.4, 1.3, 6.0, start, SMOKE, _luck(i, 12))
	if _luck(i, 13) < 0.12:
		_cards.add(Cards.Kind.SPARK, at, 1.0, 2.6, start, FLAME, _luck(i, 14))


## 算好相邻八格各在什么时候着。风把火往下风处推；湿草、烧得太多时会慢下来。
func _spread_grass(i: int, start: float) -> void:
	var damp: float = _weather.get("wetness", 0.0)
	var room := clampf(1.0 - float(_burning) / float(TIERS[quality].cells), 0.06, 1.0)
	var base := spread_speed * lerpf(1.0, 0.22, damp) * minf(room * 2.0, 1.0)
	var blow := _wind()
	var x := i % _n.x
	@warning_ignore("integer_division")
	var z := i / _n.x
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var nx := x + dx
			var nz := z + dz
			if (dx == 0 and dz == 0) or nx < 0 or nz < 0 or nx >= _n.x or nz >= _n.y:
				continue
			var j := nz * _n.x + nx
			if _at[j] <= start:
				continue
			if not _can_burn(j):
				if _fuel[j] < 0.05 and _at[j] > 1e8:      # 没有草的格子也记下时间，火线才能一直烧到草地的边上
					_at[j] = start + cell_size / spread_speed
					_put(j)
					_push(_at[j] + COOL, j, Op.COLD)
				continue
			var dir := Vector2(dx, dz)
			var away := dir.length()
			var push := dir.dot(blow) / away
			var speed := base * lerpf(0.55, 1.0, _fuel[j]) * (1.0 + push if push > 0.0 else 1.0 / (1.0 - push * 1.4))
			var time := start + away * cell_size * lerpf(0.75, 1.35, _luck(j, 2)) / speed
			if time < _at[j] - 0.06:
				_schedule(j, maxf(time, _clock + 0.02))


func _wind() -> Vector2:
	return Vector2.from_angle(deg_to_rad(float(_weather.get("wind_direction", 0.0)))) * (float(_weather.get("wind_speed", 0.0)) * 0.16 * wind_influence)


func _spread_from_tree(i: int) -> void:
	if not _trees.has(i) or _quench or _too_wet():
		return
	var field: Node3D = _trees[i][0]
	var shape: Dictionary = _trees[i][2]
	if not is_instance_valid(field):
		return
	# 掉下来的火星点着树下的草
	var under := _cell_at(shape.position)
	for k in 5:
		var a := TAU * (k + _luck(i, 20 + k)) / 5.0
		var c := under + Vector2i((Vector2.from_angle(a) * float(shape.crown_radius) * 0.7 / cell_size).round())
		if c.x >= 0 and c.y >= 0 and c.x < _n.x and c.y < _n.y:
			var j := c.y * _n.x + c.x
			if _at[j] > _clock + 0.5 and _can_burn(j):
				_schedule(j, _clock + 0.1 + _luck(j, 4))
	if tree_spread <= 0.0:
		return
	if _burning_trees >= int(TIERS[quality].trees):
		_push(_clock + 2.5, i, Op.TREE_SPREAD) if _age(_tree_at[i]) < TREE_BURN * 0.6 else null
		return
	var blow := _wind()
	var reach: float = shape.crown_radius * 2.0 + 1.5 + blow.length() * 2.0
	for t: int in field.get_trees_near(shape.position, reach):
		if t == _trees[i][1] or _burning_trees >= int(TIERS[quality].trees):
			continue
		var other: Dictionary = field.get_tree_shape(t)
		var d := Vector2(other.position.x - shape.position.x, other.position.z - shape.position.z)
		var gap: float = d.length() - shape.crown_radius - other.crown_radius
		var easy := tree_spread * (1.3 if other.evergreen else 0.9) * clampf(1.0 - gap / 3.0 + d.normalized().dot(blow) * 0.6, 0.0, 1.5)
		if _luck(i * 7 + t, 30) < easy:
			ignite_tree(field, t, 1.0 + 4.0 * _luck(t, 31))


## 一棵树上的火：先从树根往上爬，再在树冠里烧开。
func _dress_tree(i: int, shape: Dictionary, start: float) -> void:
	var count := int(TIERS[quality].tree_cards)
	var h: float = shape.height
	var low: float = h * shape.crown_start
	for k in count:
		var u := (k + 0.5) / count
		var y := h * (0.02 + 0.86 * u)
		var a := TAU * fposmod(k * 0.618 + _luck(i, 40), 1.0)
		# 树冠在这个高度有多宽：针叶树是上尖下宽的锥形，阔叶树中间最宽
		var t := clampf((y - low) / maxf(h - low, 0.1), 0.0, 1.0)
		var wide: float = shape.crown_radius * ((1.0 - t) if shape.evergreen else sqrt(maxf(1.0 - (2.0 * t - 0.9) ** 2, 0.0))) if y > low else 0.0
		var s := clampf(0.70 + wide * 0.62, 0.8, 2.1)
		var r := maxf(wide * 0.95 - s * 0.30, 0.0) * sqrt(_luck(i, 50 + k)) + 0.08
		var p: Vector3 = shape.position + Vector3(cos(a) * r, y - 0.35 * s, sin(a) * r)
		# 和叶子一起烧完；树干上的火再多留一会儿
		var burn := (8.0 if wide > 0.3 else 15.0) * (0.85 + 0.3 * _luck(i, 60 + k))
		_tree_cards.add(Cards.Kind.FLAME, p, s, s * 1.7, start + u * 5.0, burn, _luck(i, 70 + k))
	if smoke:
		for k in 1 + int(quality):
			_tree_cards.add(Cards.Kind.SMOKE, shape.position + Vector3.UP * h * 0.7, 2.6, h * 1.3, start + 3.0 + k, 24.0, _luck(i, 80 + k))
	for k in 2 + 2 * int(quality):
		_tree_cards.add(Cards.Kind.SPARK, shape.position + Vector3.UP * h * 0.4, 1.0, h * 1.1, start + 2.0, 18.0, _luck(i, 90 + k))
	_recent_tree[i] = shape


## 被雨浇灭、或者被扑灭时，火势一起变小。
func _update_power(delta: float) -> void:
	var on := not (_quench or _too_wet())
	_power = move_toward(_power, 1.0 if on else 0.0, delta / (1.5 if _quench else 5.0))


# ------------------------------------------------------------------ 热：融雪、化冰

func _heat_up(i: int, to: float) -> void:
	if _melt[i] <= 0.0:
		_warm.append(i)
	if to > _melt[i] + 0.002:
		_melt[i] = to
		_put(i)


## 每 0.25 秒一次：篝火周围慢慢化开；没有火的地方，雪再一点点盖回来。
func _warm_up(delta: float) -> void:
	var cold := float(_weather.get("snow_cover", 0.0)) > 0.0 or float(_weather.get("snow", 0.0)) > 0.0 or float(_weather.get("temperature", 18.0)) < 0.0
	_held.clear()
	if cold:
		for node in get_tree().get_nodes_in_group(&"heat_source"):
			var h: Dictionary = node.get_heat()
			if h.power <= 0.0:
				continue
			var reach := ceili(h.radius / cell_size)
			var c := _cell_at(h.position)
			var from := Vector2(h.position.x, h.position.z)
			for z in range(maxi(c.y - reach, 0), mini(c.y + reach, _n.y - 1) + 1):
				for x in range(maxi(c.x - reach, 0), mini(c.x + reach, _n.x - 1) + 1):
					var i := z * _n.x + x
					var d: float = _center_of(i).distance_to(from) / h.radius
					var goal: float = (1.0 - smoothstep(0.55, 1.0, d)) * minf(h.power * 1.5, 1.0)
					if goal > 0.02:
						_held[i] = true
						if _melt[i] < goal:      # 离火越近，化得越快
							_heat_up(i, minf(_melt[i] + delta / melt_time * lerpf(3.0, 0.7, d), goal))
	if _warm.is_empty():
		return
	if not cold:
		if _held.is_empty() and _pending == 0:      # 到处都没有雪了，直接清零
			for i in _warm:
				_melt[i] = 0.0
				_put(i)
			_warm.clear()
		return
	var snowing: float = _weather.get("snow", 0.0)
	var count := mini(_warm.size(), 128)
	var passed := delta * maxf(float(_warm.size()) / count, 1.0)
	for k in count:
		if _warm.is_empty():
			break
		_warm_next = _warm_next % _warm.size()
		var i := _warm[_warm_next]
		if not _held.has(i) and _age(_at[i]) > COOL or not _held.has(i) and _at[i] > 1e8:
			_melt[i] = maxf(_melt[i] - passed * snowing / 45.0, 0.0)
			_put(i)
			if _melt[i] <= 0.0:
				_warm[_warm_next] = _warm[-1]
				_warm.resize(_warm.size() - 1)
				continue
		_warm_next += 1


# ------------------------------------------------------------------ 贴图

## R 草什么时候点着，G 雪化了多少，B 树什么时候点着。时间都减去了 _epoch。
func _put(i: int) -> void:
	var o := i * 8
	_bytes.encode_half(o, _relative(_at[i], COOL))
	_bytes.encode_half(o + 2, _melt[i])
	_bytes.encode_half(o + 4, _relative(_tree_at[i], TREE_BURN))
	_bytes.encode_half(o + 6, 1.0)
	_dirty = true


func _relative(at: float, over: float) -> float:
	if at > 1e8:
		return NEVER
	return DONE if _clock - at >= over else at - _epoch


func _upload() -> void:
	_image.set_data(_n.x, _n.y, false, Image.FORMAT_RGBAH, _bytes)
	_map.update(_image)
	_dirty = false
	_sent = Time.get_ticks_msec()


func _rebase() -> void:
	_epoch += EPOCH
	var seen := {}
	for list: PackedInt32Array in _events.values():
		for e in list:
			@warning_ignore("integer_division")
			seen[e / 8] = true
	for i: int in seen:
		_put(i)
	_cards.rebase(EPOCH)
	_tree_cards.rebase(EPOCH)
	_upload()      # 时间和贴图必须在同一帧里换


# ------------------------------------------------------------------ 火光

## 灯只有几盏：放在最近点着、彼此又离得远的地方，慢慢移过去。
func _update_lamps(delta: float) -> void:
	_lamp_wait -= delta
	if _lamp_wait <= 0.0:
		_lamp_wait = 0.3
		var spots: Array[Vector4] = []
		for i: int in _recent_tree:
			if spots.size() < _lamps.size() and _age(_tree_at[i]) > 1.5 and _age(_tree_at[i]) < TREE_BURN * 0.65:
				var s: Dictionary = _recent_tree[i]
				spots.append(Vector4(s.position.x, s.position.y + s.height * 0.5, s.position.z, 2.2))
		for k in range(_recent.size() - 1, -1, -1):
			if spots.size() >= _lamps.size():
				break
			var i := _recent[k]
			if _age(_at[i]) > FLAME:
				continue
			var c := _center_of(i)
			var p := Vector3(c.x, _height[i] + 0.9, c.y)
			if spots.all(func(s: Vector4) -> bool: return Vector3(s.x, s.y, s.z).distance_to(p) > 5.0):
				spots.append(Vector4(p.x, p.y, p.z, 1.0))
		for k in _lamps.size():
			var lamp := _lamps[k]
			lamp.set_meta(&"goal", spots[k] if k < spots.size() and lights else Vector4(0, 0, 0, 0))
	for k in _lamps.size():
		var lamp := _lamps[k]
		var goal: Vector4 = lamp.get_meta(&"goal", Vector4.ZERO)
		var strong := goal.w * _power
		if strong > 0.0:
			var p := Vector3(goal.x, goal.y, goal.z)
			lamp.global_position = p if lamp.light_energy < 0.05 else lamp.global_position.lerp(p, 1.0 - exp(-delta * 4.0))
			lamp.omni_range = 7.0 + 4.0 * goal.w
		var t := _clock * 9.0 + k * 5.0
		var flicker := 0.86 + 0.09 * sin(t) + 0.05 * sin(t * 2.37)
		lamp.light_energy = lerpf(lamp.light_energy, strong * 2.6 * flicker, 1.0 - exp(-delta * 8.0))
		lamp.visible = lamp.light_energy > 0.03


# ------------------------------------------------------------------ 天气与属性

func _on_weather(weather: Dictionary) -> void:
	_weather = weather
	_push_weather()


func _push_weather() -> void:
	if _cards:
		_cards.material.set_shader_parameter(&"wind", _wind() * 0.55)
		_cards.material.set_shader_parameter(&"smoke_light", float(_weather.get("daylight", 0.8)))


func _reset() -> void:
	if is_inside_tree() and not Engine.is_editor_hint():
		_build()


func _set_size(v: Vector2) -> void:
	size = v.max(Vector2.ONE)
	update_gizmos()
	_reset()


func _set_cell_size(v: float) -> void:
	cell_size = maxf(v, 0.1)
	_reset()


func _set_quality(v: Quality) -> void:
	quality = v
	if _cards:
		_build_view()


func _set_look(v: int) -> void:
	look = v
	if _cards:
		_cards.material.set_shader_parameter(&"look", v)
