extends RefCounted
## 一种昆虫，散布在镜头周围。地面分成方格，每格至多一只（萤火虫是一小群），走到哪里补到哪里。
## 怎么飞全在着色器里算，脚本只在镜头换格时写入新格子的位置，平时没有逐只的开销。

const FADE := 1.2                    # 在镜头前出现、离开用几秒
const EDGE := 0.05                   # 活跃程度越过出场次序这么多就完全现身，与着色器里一致

var kind: StringName
var node := MultiMeshInstance3D.new()
var material := ShaderMaterial.new()
var level := 0.0                     # 此刻的活跃程度，慢慢靠近 goal
var goal := 0.0

var _host: Wildlife3D
var _cell := 4.0
var _reach := 24.0
var _roam := 2.5
var _fill := 1.0                     # 每格有多大可能有一只
var _salt := 0
var _cells := {}                     # Vector2i -> 第几个实例，-1 = 这一格没有
var _order: Array[Vector2i] = []     # 第几个实例属于哪一格
var _queue: Array[Vector2i] = []
var _fading := {}                    # Vector2i -> (进度, 真正的出场次序)。进度从 1 到 0 是正在出现，从 -1 到 0 是正在离开
var _at := Vector2i(1 << 29, 0)
var _check := 0


## options：cell 方格边长，reach 多远以内，roam 每只离家多远，count 大约多少只，worth 平均有多少地方适合它
func _init(host: Wildlife3D, id: StringName, mesh: Mesh, shader: Shader, options: Dictionary) -> void:
	_host = host
	kind = id
	_cell = options.cell
	_reach = options.reach
	_roam = options.roam
	_salt = hash(id)
	var cells := PI * _reach * _reach / (_cell * _cell)
	_fill = float(options.count) / (cells * float(options.worth))
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.custom_aabb = AABB(Vector3.ONE * -1.0, Vector3.ONE * 2.0)      # 免得每次改动都重算包围盒
	mm.instance_count = ceili(options.count * 1.5) + 2
	mm.visible_instance_count = 1
	mm.set_instance_transform(0, Transform3D(Basis.from_scale(Vector3.ZERO), Vector3.ZERO))
	material.shader = shader
	material.set_shader_parameter(&"reach", _reach)
	host.adopt(node, mm, material)


## 每帧一次。返回要不要画。
func update(delta: float, eye: Vector3) -> bool:
	level = move_toward(level, goal, delta * 0.16)
	if level <= 0.0:
		if _cells:
			reset()          # 下次出来时季节、天气可能都变了，重新挑地方
		return false
	material.set_shader_parameter(&"activity", level)
	if _fading:
		_fade(delta)
	var here := Vector2i(floori(eye.x / _cell), floori(eye.z / _cell))
	if here != _at:
		_at = here
		_gather(eye)
	return true


## 镜头换了一格：新露出来的格子排队去看，落在后面的收回。
func _gather(eye: Vector3) -> void:
	var n := ceili(_reach / _cell)
	var keep := {}
	var fresh: Array[Vector2i] = []
	for y in range(-n, n + 1):
		for x in range(-n, n + 1):
			if x * x + y * y <= n * n:
				var c := _at + Vector2i(x, y)
				keep[c] = true
				if not _cells.has(c):
					fresh.append(c)
	for c: Vector2i in _cells.keys():
		if not keep.has(c):
			_drop(c)
	var mid := Vector2(eye.x, eye.z) / _cell - Vector2.ONE * 0.5
	fresh.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return Vector2(a).distance_squared_to(mid) > Vector2(b).distance_squared_to(mid))
	_queue = fresh          # 近的在末尾，先处理


## 在物理帧里调用：看几格新的地面。返回看了几格。
func look(budget: int) -> int:
	var done := 0
	while done < budget and _queue:
		var c: Vector2i = _queue.pop_back()
		_put(c, _wanted(c))
		done += 1
	return done


## 每次复查一格：草烧了、又长出来了、换了季节，这里跟着变。镜头里的会慢慢离开或出现，不会忽然冒出来。
func recheck() -> void:
	if _queue:
		return
	var side := 2 * ceili(_reach / _cell) + 1
	for guard in 8:
		_check = (_check + 1) % (side * side)
		@warning_ignore("integer_division")
		var c := _at + Vector2i(_check % side - side / 2, _check / side - side / 2)
		if not _cells.has(c) or _fading.has(c):
			continue
		var data: Variant = _wanted(c)
		if not _host.is_in_view(Vector3((c.x + 0.5) * _cell, _host.eye.y - 1.0, (c.y + 0.5) * _cell)):
			_put(c, data)
		elif _cells[c] < 0:
			if data != null and _order.size() < node.multimesh.instance_count:
				_put(c, data)
				_fading[c] = Vector2(1.0, data.basis.y.x)
				_fade(0.0)
		else:
			var old := node.multimesh.get_instance_transform(_cells[c])
			if data == null or not _host.is_in_season(kind, roundi(old.basis.z.x)):
				_fading[c] = Vector2(-1.0, old.basis.y.x)
		return


## 季节一下子变了：不合时令的那几只排队重挑，不等 recheck 慢慢轮到。
func renew() -> void:
	for c in _order:
		var species := roundi(node.multimesh.get_instance_transform(_cells[c]).basis.z.x)
		if not _host.is_in_season(kind, species) and not _queue.has(c):
			_queue.append(c)


## 把正在出现、离开的那几只的出场次序推到活跃程度的边上，着色器就会让它们长大或缩小。
func _fade(delta: float) -> void:
	for c: Vector2i in _fading.keys():
		var f: Vector2 = _fading[c]
		var coming := f.x > 0.0
		f.x = move_toward(f.x, 0.0, delta / FADE)
		_fading[c] = f
		if f.x == 0.0 and not coming:
			_drop(c)
			_cells[c] = -1
			continue
		var data := node.multimesh.get_instance_transform(_cells[c])
		data.basis.y.x = f.y if f.x == 0.0 else maxf(f.y, level - EDGE * (1.0 - f.x if coming else -f.x))
		node.multimesh.set_instance_transform(_cells[c], data)
		if f.x == 0.0:
			_fading.erase(c)


## 这一格该有一只什么样的。不该有就返回 null。同一格每次算出来都一样。
func _wanted(c: Vector2i) -> Variant:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([c, _salt])
	var luck := rng.randf()
	var x := (c.x + rng.randf_range(0.15, 0.85)) * _cell
	var z := (c.y + rng.randf_range(0.15, 0.85)) * _cell
	var seeds := Vector2(rng.randf(), rng.randf())
	var species := _host.pick_species(kind, rng.randf())
	var chance := _fill * _host.amount * _host.get_share(kind)
	if luck >= chance or species < 0:          # 不管地面怎样都轮不到，省一次查询
		return null
	var spot := _host.survey(x, z)
	var rank := luck / maxf(chance * _host.judge(kind, spot), 1e-4)
	if rank >= 1.0:
		return null
	return Transform3D(Basis(Vector3(_roam, spot.slope.x, spot.slope.y), Vector3(rank, seeds.x, seeds.y),
			Vector3(species, rng.randf_range(0.88, 1.15), spot.top)), spot.at)


func _put(c: Vector2i, data: Variant) -> void:
	var mm := node.multimesh
	var i: int = _cells.get(c, -1)
	if data == null or i < 0 and _order.size() >= mm.instance_count:
		_drop(c)
		_cells[c] = -1
		return
	if i < 0:
		i = _order.size()
		_order.append(c)
		_cells[c] = i
		mm.visible_instance_count = _order.size()
	mm.set_instance_transform(i, data)


## 去掉一格，由最后一个实例补上空位。
func _drop(c: Vector2i) -> void:
	var i: int = _cells.get(c, -1)
	_cells.erase(c)
	_fading.erase(c)
	if i < 0:
		return
	var mm := node.multimesh
	var last := _order.size() - 1
	if i != last:
		mm.set_instance_transform(i, mm.get_instance_transform(last))
		_order[i] = _order[last]
		_cells[_order[i]] = i
	_order.pop_back()
	_shrink()


func _shrink() -> void:
	var mm := node.multimesh
	mm.visible_instance_count = maxi(_order.size(), 1)
	if _order.is_empty():
		mm.set_instance_transform(0, Transform3D(Basis.from_scale(Vector3.ZERO), Vector3.ZERO))      # 留一个看不见的，提前编译时要用


## 全部重新挑地方（换了画质、改了地形）。
func reset() -> void:
	_cells.clear()
	_order.clear()
	_queue.clear()
	_fading.clear()
	_at = Vector2i(1 << 29, 0)
	_shrink()


func count() -> int:
	return _order.size()
