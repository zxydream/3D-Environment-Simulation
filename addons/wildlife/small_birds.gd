extends RefCounted
## 林间小鸟：几只一群，在树上、地上、石头和屋顶之间来回。有东西靠近就惊飞，着火、打雷也会。
##
## 脚本只在一群鸟动身的时候写一次“从哪里、到哪里、什么时候走”，路上的飞行和落下后的蹦跳、啄食都在着色器里算，
## 所以停着和飞着都没有逐只的开销。

enum Spot { NONE, GROUND, BRANCH }

const Species := preload("species.gd")
const FLOCK := 6                     # 一群几只
const SPEED := 8.5                   # 米/秒
const TOO_FAR := 62.0                # 离镜头太远的鸟群会换到附近来

class Flock:
	var birds := PackedInt32Array()
	var at := Vector3.ZERO           # 大致在哪里
	var species := 0
	var settled := 0.0               # 从这一刻起全都落稳了
	var until := 0.0                 # 到这一刻自己换个地方
	var away := true                 # 歇着：夜里回巢，冬天少几群

var node := MultiMeshInstance3D.new()
var material := ShaderMaterial.new()
var goal := 0.0

var _host: Wildlife3D
var _flocks: Array[Flock] = []
var _to := PackedVector3Array()
var _yaw := PackedFloat32Array()
var _spot := PackedByteArray()
var _luck := PackedFloat32Array()
var _turn := 0


func _init(host: Wildlife3D, mesh: Mesh, shader: Shader, plumage: PackedVector3Array, flocks: int) -> void:
	_host = host
	var count := flocks * FLOCK
	_to.resize(count)
	_yaw.resize(count)
	_spot.resize(count)
	_luck.resize(count)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.use_colors = true             # 用不上，但 Compatibility 渲染器里不开的话顶点色会变成黑的
	mm.mesh = mesh
	mm.custom_aabb = AABB(Vector3.ONE * -1.0, Vector3.ONE * 2.0)
	mm.instance_count = count
	for i in count:
		_luck[i] = randf()
		mm.set_instance_transform(i, Transform3D(Basis.from_scale(Vector3.ZERO), Vector3.ZERO))
		mm.set_instance_color(i, Color.WHITE)
	for i in flocks:
		var f := Flock.new()
		for k in FLOCK:
			f.birds.append(i * FLOCK + k)
		_flocks.append(f)
	material.shader = shader
	material.set_shader_parameter(&"flight", 0)
	material.set_shader_parameter(&"plumage", plumage)
	material.set_shader_parameter(&"beat", Vector2(9.5, 0.85))
	material.set_shader_parameter(&"size", 1.55)
	host.adopt(node, mm, material)


## 每帧一次。返回要不要画。
func update() -> bool:
	for f in _flocks:
		if not f.away or _host.clock < f.settled:
			return true
	return false


## 在物理帧里调用。每次最多让一群动身，找落脚点的射线不会挤在一帧里。
func think() -> void:
	var now := _host.clock
	var wanted := _wanted()
	_turn = (_turn + 1) % maxi(_flocks.size(), 1)
	for n in _flocks.size():
		var i := (n + _turn) % _flocks.size()
		var f := _flocks[i]
		if now < f.settled:
			continue
		if f.away:
			if i < wanted and now > f.until:
				_appear(f, false)
				return
		elif i >= wanted or not _host.is_in_season(&"small_bird", f.species):      # 入夜，或者候鸟到了该走的季节
			_go_home(f)
			return
		elif f.at.distance_squared_to(_host.eye) > TOO_FAR * TOO_FAR:
			_appear(f, false)
			return
		else:
			var danger := _danger_to(f)
			if danger.is_finite():
				_flee(f, danger)
				return
			if now > f.until:
				_wander(f)
				return


## 现在该有几群。
func _wanted() -> int:
	return ceili(goal * _flocks.size() - 0.15) if goal > 0.05 else 0


## 刚进场景：直接停在各处，不用等它们飞来。
func settle() -> void:
	for i in _wanted():
		_appear(_flocks[i], true)


## 日历在快进：不该在的当场消失，该在的直接停好，每次安顿一群。
func catch_up() -> void:
	var now := _host.clock
	var wanted := _wanted()
	var placed := false
	for i in _flocks.size():
		var f := _flocks[i]
		var leaving := f.away and now < f.settled
		if leaving or not f.away and (i >= wanted or not _host.is_in_season(&"small_bird", f.species)):
			_vanish(f)
			f.away = true
			f.settled = now
			f.until = now
		if f.away and i < wanted and not placed and now >= f.until:
			_appear(f, true)
			placed = true


## 打雷、爆炸：周围的鸟全都惊起。
func startle(at: Vector3, radius: float) -> void:
	for f in _flocks:
		if not f.away and _host.clock > f.settled and f.at.distance_squared_to(at) < radius * radius:
			_flee(f, at)


func rebase(by: float) -> void:
	for f in _flocks:
		f.settled -= by
		f.until -= by
		for b in f.birds:
			_write(b, _to[b], _to[b], _spot[b], _spot[b], -100.0, 1.0, 0.0, Vector3.ZERO, f.species, _yaw[b])


func count() -> int:
	var n := 0
	for f in _flocks:
		n += 0 if f.away else f.birds.size()
	return n


## 挑一只正停着的来叫，返回是第几只。附近没有这一种就返回 -1。
func pick_perched(name: String) -> int:
	var from := randi() % _flocks.size()
	for i in _flocks.size():
		var f := _flocks[(i + from) % _flocks.size()]
		if not f.away and _host.clock > f.settled and Species.SMALL_BIRDS[f.species][0] == name:
			return f.birds[randi() % f.birds.size()]
	return -1


## 第 b 只停在哪里。正在飞或者回巢了就返回 INF。
func seat_of(b: int) -> Vector3:
	@warning_ignore("integer_division")
	var f := _flocks[b / FLOCK]
	return _to[b] if not f.away and _host.clock > f.settled else Vector3.INF


## 有没有东西靠得太近。返回它的位置，没有就返回 INF。
func _danger_to(f: Flock) -> Vector3:
	for t in _host.scares:       # xyz 位置，w 多近会吓到鸟
		if f.at.distance_to(Vector3(t.x, t.y, t.z)) > t.w + 5.0:
			continue
		for b in f.birds:
			if _to[b].distance_squared_to(Vector3(t.x, t.y, t.z)) < t.w * t.w:
				return Vector3(t.x, t.y, t.z)
	return Vector3.INF


func _flee(f: Flock, danger: Vector3) -> void:
	var place := _find_place(f, danger)
	_host.startled.emit(f.at, f.birds.size())
	if place.is_empty():
		_go_home(f)
		return
	_send(f, place, true, danger)


func _wander(f: Flock) -> void:
	var place := _find_place(f, Vector3.INF)
	if place.is_empty():
		f.until = _host.clock + 6.0
	else:
		_send(f, place, false, Vector3.INF)


## 出现在镜头附近：at_once 时直接停好，否则从远处或看不见的地方飞来。
func _appear(f: Flock, at_once: bool) -> void:
	f.at = _host.eye
	for guard in 4:                  # 尽量和别的鸟群不同种
		f.species = _host.pick_species(&"small_bird", randf())
		if _flocks.all(func(o: Flock) -> bool: return o == f or o.away or o.species != f.species):
			break
	var place := _find_place(f, Vector3.INF)
	if place.is_empty() or f.species < 0:
		f.until = _host.clock + 4.0
		f.away = true
		_vanish(f)
		return
	f.away = false
	var target: Vector3 = place.at
	if at_once or not _host.is_in_view(target):
		for k in f.birds.size():
			var b := f.birds[k]
			_to[b] = _seat(place.seats, k)
			_spot[b] = place.spot
			_yaw[b] = randf() * TAU
			_write(b, _to[b], _to[b], _spot[b], _spot[b], _host.clock - 100.0, 1.0, 0.0, Vector3.ZERO, f.species, _yaw[b])
		f.at = target
		f.settled = _host.clock
		f.until = _host.clock + randf_range(6.0, 30.0)
		return
	var from := target + Vector3(_host.look_way.x, 0.0, _host.look_way.y).rotated(Vector3.UP, randf_range(-1.4, 1.4)) * 42.0 + Vector3.UP * 9.0
	for b in f.birds:
		_to[b] = from + Vector3(randfn(0.0, 1.6), randfn(0.0, 0.8), randfn(0.0, 1.6))
		_spot[b] = Spot.NONE
	_send(f, place, false, Vector3.INF)


## 回巢：飞进树冠里就不见了；附近没有树就飞远。
func _go_home(f: Flock) -> void:
	var tree := _host.pick_tree(f.at, 4.0, 30.0, Vector3.INF)
	var at: Vector3 = tree.position + Vector3.UP * tree.height * 0.55 if tree else f.at + Vector3(randf_range(-1, 1), 0.35, randf_range(-1, 1)).normalized() * 48.0
	var seats := PackedVector3Array()
	for b in f.birds:
		seats.append(at + Vector3(randfn(0.0, 0.5), randfn(0.0, 0.5), randfn(0.0, 0.5)))
	_send(f, {at = at, spot = Spot.NONE, seats = seats}, false, Vector3.INF)
	f.away = true
	f.until = f.settled + randf_range(4.0, 12.0)


func _vanish(f: Flock) -> void:
	for b in f.birds:
		_write(b, _to[b], _to[b], Spot.NONE, Spot.NONE, _host.clock - 100.0, 1.0, 0.0, Vector3.ZERO, 0, 0.0)


## 找下一个落脚点。返回 {at, spot, seats}，找不到时是空的。
func _find_place(f: Flock, danger: Vector3) -> Dictionary:
	var hurry := danger.is_finite()
	var to_tree := _host.is_rough or randf() < (0.7 if hurry else 0.3)      # 受惊多半往树上飞，风雨大时只待在树里
	for branch: bool in [to_tree, not to_tree]:
		if _host.is_rough and not branch:
			break
		var options := (_trees_near(f, danger) if branch else _open_places()).filter(func(o: Dictionary) -> bool: return _host.is_inside(o.at))
		for o: Dictionary in options:
			o.score = _rate(o.at, f, danger) + randf() * 0.8
		options.sort_custom(func(x: Dictionary, y: Dictionary) -> bool: return x.score > y.score)
		for o in options.slice(0, 3):
			if o.score < -0.6:
				break
			var seats: PackedVector3Array = _host.branches_of(o.tree, f.birds.size()) if branch else _host.open_seats(o.at, o.spread, f.birds.size(), o.bare)
			if seats.size() >= 3:
				var middle := Vector3.ZERO
				for p in seats:
					middle += p / seats.size()
				return {at = middle, spot = Spot.BRANCH if branch else Spot.GROUND, seats = seats}
	return {}


func _trees_near(f: Flock, danger: Vector3) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var ahead := _host.eye + Vector3(_host.look_way.x, 0.0, _host.look_way.y) * 15.0
	for i in 4:
		var tree := _host.pick_tree(f.at if danger.is_finite() else ahead, 3.0, 24.0, danger)
		if tree:
			out.append({at = tree.position + Vector3.UP * tree.height * 0.6, tree = tree})
	return out


## 石头、屋顶、桥，加上几处随机挑的光地。
func _open_places() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for p in _host.perches:
		out.append({at = p, spread = 1.1, bare = false})
	for i in 4:
		var way := _host.look_way.rotated(randf_range(-1.5, 1.5)) * randf_range(6.0, 22.0)
		out.append({at = Vector3(_host.eye.x + way.x, _host.eye.y, _host.eye.z + way.y), spread = 2.0, bare = true})
	return out


## 这个地方好不好：十来米远、镜头看得见的最好，离危险越远越好，也别原地不动、别和另一群挤在一起。
func _rate(at: Vector3, f: Flock, danger: Vector3) -> float:
	var from_eye := Vector2(at.x - _host.eye.x, at.z - _host.eye.z).length()
	var score := 0.8 if _host.is_in_view(at) else 0.0
	score -= smoothstep(13.0, 45.0, from_eye) * 1.6 + smoothstep(5.0, 2.0, from_eye) * 2.0
	score -= smoothstep(6.0, 2.0, Vector2(at.x - f.at.x, at.z - f.at.z).length()) * 2.0
	if danger.is_finite():
		var gap := Vector2(at.x - danger.x, at.z - danger.z)
		score += gap.normalized().dot(Vector2(f.at.x - danger.x, f.at.z - danger.z).normalized()) - smoothstep(16.0, 8.0, gap.length()) * 3.0
	for t in _host.scares:
		score -= smoothstep(t.w + 4.0, t.w + 1.0, at.distance_to(Vector3(t.x, t.y, t.z))) * 3.0
	for other in _flocks:
		if other != f and not other.away and Vector2(at.x - other.at.x, at.z - other.at.z).length_squared() < 25.0:
			score -= 2.0          # 已经有一群在那儿了，不去挤
	return score


## 第 k 只站在哪里。地方不够时挨着别的鸟站。
func _seat(seats: PackedVector3Array, k: int) -> Vector3:
	var beside := Vector3.ZERO if k < seats.size() else Vector3(0.2, 0.0, 0.0).rotated(Vector3.UP, randf() * TAU)
	return seats[k % seats.size()] + beside


func _send(f: Flock, place: Dictionary, hurry: bool, danger: Vector3) -> void:
	var now := _host.clock
	var last_one := now
	for k in f.birds.size():
		var b := f.birds[k]
		var from := _to[b]
		var to := _seat(place.seats, k)
		# 受惊时离得近的先飞；平时三三两两地走
		var wait := randf() * 0.16 + clampf(from.distance_to(danger) - 2.0, 0.0, 6.0) * 0.05 if hurry else randf() * randf() * 2.6
		var gap := from.distance_to(to)
		var last := 0.6 + gap / (SPEED * (1.2 if hurry else randf_range(0.9, 1.05)))
		var rise := maxf(to.y - from.y, 0.0)
		var arc := clampf(gap * (0.16 if hurry else 0.10) + 0.5 - rise * 0.35, 0.35, 5.0)
		var side := Vector3(to.z - from.z, 0.0, from.x - to.x) * randf_range(-0.14, 0.14)
		var yaw := randf() * TAU
		_write(b, from, to, _spot[b], place.spot, now + wait, last, arc, side, f.species, yaw)
		_to[b] = to
		_yaw[b] = yaw
		_spot[b] = place.spot
		last_one = maxf(last_one, now + wait + last)
	f.at = place.at
	f.settled = last_one + 0.3
	f.until = f.settled + (randf_range(7.0, 26.0) if place.spot == Spot.GROUND else randf_range(8.0, 28.0))
	if hurry:
		f.until += 12.0


func _write(b: int, from: Vector3, to: Vector3, spot_a: int, spot_b: int, start: float, last: float, arc: float, side: Vector3, species: int, yaw: float) -> void:
	var mm := node.multimesh
	mm.set_instance_transform(b, Transform3D(Basis(from, to, Vector3(start, last, arc)), side))
	mm.set_instance_custom_data(b, Color(_luck[b], _yaw[b], yaw, maxi(species, 0) * 100 + spot_a * 10 + spot_b))
