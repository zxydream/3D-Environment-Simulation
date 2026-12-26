@tool
class_name TreeMeshBuilder
extends RefCounted
## 生成一棵树的 3 级 LOD 网格。每级两个表面：0 树皮，1 树叶。
##
## 叶簇按重要性排好序，低级 LOD 直接取前面的一部分；着色器随距离让不重要的叶簇缩小、
## 其余的长大，到切换距离时两级网格一模一样，所以看不到跳变，也不需要半透明过渡。
##
## 顶点数据约定：
##   COLOR    (摆动相位, 摆动幅度, 环境遮蔽, 随机色调)
##   CUSTOM0  (所属枝条轴心 / 叶簇中心 xyz, 优先级 0..1，越小越重要)
##            树皮的第四个数：0 一直画，1 藏在树冠里、有叶子时远了就不画，2 同 1 且只在最后一级补上

const LODS := 3
## 各级保留的叶簇比例。着色器里用的是同一组数。
const KEEP: Array[float] = [1.0, 0.50, 0.24]
const FORMAT := Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT
const GOLDEN := 2.39996323
const HIDDEN_ABOVE := 0.6         # 最后一级不画 order 超过它的主枝
## 叶簇卡片裁成八边形，比整张方片少画约两成的空白像素
const HULL: Array[Vector2] = [Vector2(-0.21, -0.5), Vector2(0.21, -0.5), Vector2(0.5, -0.21), Vector2(0.5, 0.21),
		Vector2(0.21, 0.5), Vector2(-0.21, 0.5), Vector2(-0.5, 0.21), Vector2(-0.5, -0.21)]
const HULL_NEEDLE: Array[Vector2] = [Vector2(-0.12, -0.5), Vector2(0.12, -0.5), Vector2(0.45, -0.22), Vector2(0.40, 0.05),
		Vector2(0.08, 0.5), Vector2(-0.08, 0.5), Vector2(-0.40, 0.05), Vector2(-0.45, -0.22)]

class Part:
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var uv := PackedVector2Array()
	var c := PackedColorArray()
	var x := PackedFloat32Array()
	var i := PackedInt32Array()

	func vert(p: Vector3, normal: Vector3, t: Vector2, col: Color, axis: Vector3, order: float) -> int:
		v.append(p)
		n.append(normal)
		uv.append(t)
		c.append(col)
		x.append(axis.x)
		x.append(axis.y)
		x.append(axis.z)
		x.append(order)
		return v.size() - 1

	func arrays() -> Array:
		var a := []
		a.resize(Mesh.ARRAY_MAX)
		a[Mesh.ARRAY_VERTEX] = v
		a[Mesh.ARRAY_NORMAL] = n
		a[Mesh.ARRAY_TEX_UV] = uv
		a[Mesh.ARRAY_COLOR] = c
		a[Mesh.ARRAY_CUSTOM0] = x
		a[Mesh.ARRAY_INDEX] = i
		return a


class Limb:
	var points := PackedVector3Array()
	var radii := PackedFloat32Array()
	var level := 0
	var phase := 0.0
	var sway := Vector2.ZERO      # 起点、末端的摆动幅度
	var order := 0.0


class Card:
	var at: Vector3
	var up: Vector3
	var face: Vector3
	var size: float
	var normal: Vector3
	var ao: float
	var phase: float
	var sway: float
	var rank: float
	var tone: float


var _s: TreeSpecies
var _rng := RandomNumberGenerator.new()
var _limbs: Array[Limb] = []
var _cards: Array[Card] = []
var _center := Vector3.ZERO     # 树冠中心
var _low := 0.0                 # 树冠底、顶的高度
var _high := 0.0


## 只做计算，可以在工作线程里调用。返回 {lods = [[树皮数组, 树叶数组], ...], reach, top, ball}。
## 会落叶的树在三级之后多一份：远处的 1、2 级省掉的枝条。叶子落了才画，细枝才不会悬在半空。
static func build(species: TreeSpecies, variant: int, low_poly: bool) -> Dictionary:
	var b := TreeMeshBuilder.new()
	b._s = species
	b._rng.seed = hash([species.shape_seed, variant, 77])
	b._grow()
	b._place_cards()
	var lods := []
	for lod in LODS:
		var bark := Part.new()
		var leaves := Part.new()
		b._mesh_limbs(bark, lod, low_poly)
		if species.leaf_clusters > 0:
			if low_poly:
				b._mesh_blobs(leaves, lod)
			else:
				b._mesh_cards(leaves, lod)
		lods.append([bark.arrays(), leaves.arrays() if leaves.v.size() else []])
	if species.sheds() and not low_poly:
		var hidden := Part.new()
		b._mesh_hidden_limbs(hidden)
		lods.append([hidden.arrays(), []])
	var reach := 0.0
	var top := 0.0
	var ball := 0.0          # 以树高一半为球心，包住整棵树的球
	for part: Array in lods[0]:
		if part:
			for p: Vector3 in part[Mesh.ARRAY_VERTEX]:
				reach = maxf(reach, Vector2(p.x, p.z).length())
				top = maxf(top, p.y)
				ball = maxf(ball, p.distance_to(Vector3.UP * species.height * 0.5))
	return {lods = lods, reach = reach, top = top, ball = ball}


## 主枝朝外的一段上能站住的几点（树自己的坐标）。只算骨架，不生成网格。
static func perches(species: TreeSpecies, variant: int) -> PackedVector3Array:
	var b := TreeMeshBuilder.new()
	b._s = species
	b._rng.seed = hash([species.shape_seed, variant, 77])
	b._grow()
	var out := PackedVector3Array()
	for limb in b._limbs:
		if limb.level != 1:
			continue
		for q: float in [0.62, 0.9]:
			var f := q * (limb.points.size() - 1)
			var k := int(f)
			out.append(limb.points[k].lerp(limb.points[k + 1], f - k) + Vector3.UP * limb.radii[k])
	return out


static func commit(parts: Array) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	for part: Array in parts:
		if part:
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, part, [], {}, FORMAT)
	return mesh


# ------------------------------------------------------------------ 骨架

## 树冠在相对高度 t（0 底 1 顶）处的宽度，0..1。
func _profile(t: float) -> float:
	match _s.crown:
		TreeSpecies.Crown.CONE:
			return pow(1.0 - t, 0.82) * smoothstep(-0.12, 0.10, t) * 0.97 + 0.03
		TreeSpecies.Crown.COLUMN:
			return pow(sin(PI * clampf(0.10 + 0.86 * pow(t, 0.8), 0.0, 1.0)), 0.7)
		TreeSpecies.Crown.UMBRELLA:
			return sqrt(maxf(1.0 - pow(absf(t - 0.55) / (0.56 if t < 0.55 else 0.47), 2.4), 0.0))
	return sqrt(maxf(1.0 - pow(absf(t - 0.42) / (0.47 if t < 0.42 else 0.59), 2.0), 0.0))


func _trunk_at(h: float) -> Vector3:
	var trunk := _limbs[0]
	var last := trunk.points.size() - 1
	var f := clampf(h / trunk.points[last].y, 0.0, 1.0) * last
	var i := mini(int(f), last - 1)
	return trunk.points[i].lerp(trunk.points[i + 1], f - i)


func _trunk_radius_at(h: float) -> float:
	return _s.trunk_radius * pow(clampf(1.0 - h / _s.height, 0.02, 1.0), 0.85)


func _grow() -> void:
	var tall := _s.height
	_low = tall * _s.crown_start
	_high = tall * 0.98
	var cone := _s.crown == TreeSpecies.Crown.CONE
	# 树干
	var trunk := Limb.new()
	var steps := 9
	var end := tall * (0.96 if cone else (0.86 if _s.crown == TreeSpecies.Crown.COLUMN else 0.74))
	var drift := Vector2.ZERO
	var lean := Vector2.from_angle(_rng.randf() * TAU) * _s.gnarl * 0.035
	for i in steps + 1:
		var f := float(i) / steps
		var h := end * pow(f, 1.25)      # 底部多几段，画出根部外扩
		trunk.points.append(Vector3(drift.x, h, drift.y))
		var flare := 1.0 + 0.75 * exp(-h / (_s.trunk_radius * 2.2))
		trunk.radii.append(_trunk_radius_at(h) * flare * lerpf(1.0, 0.30, smoothstep(0.62, 1.0, f)))
		lean = lean * 0.75 + Vector2.from_angle(_rng.randf() * TAU) * _s.gnarl * 0.035
		drift += lean * tall / steps
	trunk.points[0].y = -0.35 - _s.trunk_radius * 1.4      # 树干越粗埋得越深，陡坡上下坡那一侧也不会悬空
	_limbs.append(trunk)
	_center = _trunk_at((_low + _high) * 0.5)
	_center.y = lerpf(_low, _high, 0.42 if not cone else 0.3)

	# 主枝：先定末端落在树冠轮廓上，再从树干引一条弧线过去
	var turn := _rng.randf() * TAU
	for i in _s.branches:
		var t := (i + _rng.randf_range(0.2, 0.8)) / _s.branches
		if cone:
			t = 1.0 - pow(1.0 - t * 0.97, 0.66)      # 下部枝条长，数量也要多
		else:
			t = lerpf(0.06, 0.97, pow(t, 0.85))
		var a := turn + i * GOLDEN + _rng.randf_range(-0.35, 0.35)
		var dir := Vector3(cos(a), 0.0, sin(a))
		var out := _s.crown_radius * _profile(t) * _rng.randf_range(0.68, 0.92)
		var y := lerpf(_low, _high, t)
		var axis := _trunk_at(minf(y, end))
		var tip := Vector3(axis.x, y, axis.z) + dir * out
		var from_h := clampf(y - out * _s.branch_rise, _low * 0.80, end * 0.97)
		var from := _trunk_at(from_h)
		var length := from.distance_to(tip)
		if length < 0.05:
			continue
		var b := Limb.new()
		b.level = 1
		b.phase = _rng.randf()
		b.sway = Vector2(0.0, 0.35 + 0.65 * minf(length / 3.0, 1.0))
		b.order = float(i) / _s.branches
		var bend := from + (dir * out * 0.55 + Vector3.UP * (tip.y - from.y) * (0.22 if _s.branch_rise > 0.0 else 0.75))
		# 针叶树的枝条又细又密
		var r := minf(_trunk_radius_at(from_h) * 0.40, 0.012 + length * 0.012) if cone else minf(_trunk_radius_at(from_h) * 0.62, 0.035 + length * 0.026)
		for k in 6:
			var f := k / 5.0
			var p := from.lerp(bend, f).lerp(bend.lerp(tip, f), f)
			p += Vector3(_rng.randf_range(-1, 1), _rng.randf_range(-1, 1), _rng.randf_range(-1, 1)) * length * 0.018 * _s.gnarl * sin(PI * f)
			b.points.append(p)
			b.radii.append(r * lerpf(1.0, 0.22, pow(f, 0.8)))
		_limbs.append(b)
		# 小枝
		for k in _s.twigs:
			var q := lerpf(0.34, 0.98, (k + _rng.randf()) / _s.twigs)
			var seg := mini(int(q * 5.0), 4)
			var base := b.points[seg].lerp(b.points[seg + 1], q * 5.0 - seg)
			var along := (b.points[seg + 1] - b.points[seg]).normalized()
			var w := Limb.new()
			w.level = 2
			w.phase = fposmod(b.phase + _rng.randf_range(-0.12, 0.12), 1.0)
			w.order = _rng.randf()
			var heading: Vector3
			var reach: float
			if cone:
				var side := along.cross(Vector3.UP).normalized() * (1.0 if k % 2 else -1.0)
				heading = (along * 0.75 + side + Vector3.UP * _rng.randf_range(-0.12, 0.05)).normalized()
				reach = length * 0.42 * (1.15 - q)
			else:
				var r3 := Vector3(_rng.randfn(), _rng.randfn(), _rng.randfn()).normalized()
				heading = (along * 0.55 + r3 * 0.95 + (base - _center).normalized() * 0.5).normalized()
				reach = length * _rng.randf_range(0.24, 0.40)
			w.sway = Vector2.ONE * b.sway.y * q + Vector2(0.0, 0.25)
			var r2 := lerpf(b.radii[seg], b.radii[seg + 1], 0.5) * 0.55
			for j in 3:
				var f := j * 0.5
				w.points.append(base + heading * reach * f + Vector3.UP * (reach * 0.12 * f * f * signf(_s.branch_rise)))
				w.radii.append(r2 * lerpf(1.0, 0.12, f))
			_limbs.append(w)


# ------------------------------------------------------------------ 树叶

func _place_cards() -> void:
	if _s.leaf_clusters <= 0:
		return
	var hosts: Array[Limb] = []
	var shares := PackedFloat32Array()
	var sum := 0.0
	for limb in _limbs:
		if limb.level > 0:
			hosts.append(limb)
			sum += limb.points[0].distance_to(limb.points[-1]) * (1.0 if limb.level == 2 else 0.55)
			shares.append(sum)
	if hosts.is_empty():
		return
	var needle := _s.leaf == TreeSpecies.Leaf.NEEDLE
	var span := Vector3(_s.crown_radius, (_high - _low) * 0.55, _s.crown_radius)
	for i in _s.leaf_clusters:
		var host := hosts[mini(shares.bsearch((i + _rng.randf()) / _s.leaf_clusters * sum), hosts.size() - 1)]
		var last := host.points.size() - 1
		var q := _rng.randf_range(0.25 if host.level == 2 else 0.45, 1.0)
		var seg := mini(int(q * last), last - 1)
		var p := host.points[seg].lerp(host.points[seg + 1], q * last - seg)
		var along := (host.points[seg + 1] - host.points[seg]).normalized()
		var c := Card.new()
		var rnd := Vector3(_rng.randfn(), _rng.randfn(), _rng.randfn()).normalized()
		c.size = _s.cluster_size * _rng.randf_range(0.78, 1.22)
		if needle:
			# 越靠树梢，枝条越短
			c.size *= lerpf(1.0, 0.55, clampf((p.y - _low) / (_high - _low), 0.0, 1.0))
			c.up = (along + rnd * 0.30 + Vector3.DOWN * 0.10).normalized()
			c.face = (Vector3.UP + rnd * 0.55).normalized()
			c.at = p + c.up * c.size * 0.22
		else:
			var away := (p - _center).normalized()
			c.up = (along * 0.5 + away * 0.6 + rnd * 0.8).normalized()
			c.face = (away * 0.8 + Vector3.UP * 0.35 + Vector3(_rng.randfn(), _rng.randfn(), _rng.randfn()).normalized()).normalized()
			c.at = p + c.up * c.size * 0.18
		c.face = (c.face - c.up * c.face.dot(c.up)).normalized()
		if c.face.length_squared() < 0.5:
			c.face = c.up.cross(Vector3.RIGHT).normalized()
		var axis := _trunk_at(minf(c.at.y, _s.height * 0.7))
		var rel := clampf((c.at.y - _low) / (_high - _low), 0.0, 1.0)
		var depth: float
		var body: Vector3
		if _s.crown == TreeSpecies.Crown.CONE:
			var flat := Vector3(c.at.x - axis.x, 0.0, c.at.z - axis.z)
			depth = flat.length() / maxf(_s.crown_radius * _profile(rel), 0.2)
			body = (flat.normalized() + Vector3.UP * 0.55).normalized()
		else:
			var d := (c.at - _center) / span
			depth = d.length()
			body = d.normalized()
		var lobe := (c.at - host.points[0].lerp(host.points[-1], 0.55)).normalized()
		c.normal = (body * 0.62 + lobe * 0.42 + Vector3.UP * 0.12).normalized()
		c.ao = lerpf(0.30, 1.0, smoothstep(0.30, 1.0, depth)) * lerpf(0.72, 1.0, smoothstep(-0.35, 0.45, c.normal.y))
		c.phase = host.phase
		c.sway = lerpf(host.sway.x, host.sway.y, q)
		c.tone = _rng.randf()
		c.rank = _rng.randf() - 0.35 * minf(depth, 1.0)      # 靠外的更重要
		_cards.append(c)
	if needle:
		# 树梢：几簇向上的嫩枝包住树干顶端
		for i in 16:
			var f := i / 15.0
			var a := i * GOLDEN
			var c := Card.new()
			var h := lerpf(0.80, 0.955, f) * _s.height
			var away := Vector3(cos(a), 0.0, sin(a))
			c.size = _s.cluster_size * lerpf(0.52, 0.42, f)
			c.up = (away * lerpf(1.0, 0.10, f) + Vector3.UP * lerpf(0.35, 1.0, f)).normalized()
			c.face = (Vector3.UP * lerpf(1.0, 0.0, f) + away.rotated(Vector3.UP, 1.3))
			c.face = (c.face - c.up * c.face.dot(c.up)).normalized()
			c.at = _trunk_at(h) + c.up * c.size * 0.38
			c.normal = (away + Vector3.UP * 0.7).normalized()
			c.ao = 0.95
			c.phase = 0.5
			c.tone = _rng.randf()
			c.rank = -1.0 if i % 4 == 1 or i == 15 else _rng.randf()
			_cards.append(c)
	_cards.sort_custom(func(a: Card, b: Card) -> bool: return a.rank < b.rank)


func _mesh_cards(out: Part, lod: int) -> void:
	var hull := HULL_NEEDLE if _s.leaf == TreeSpecies.Leaf.NEEDLE else HULL
	var count := ceili(_cards.size() * KEEP[lod])
	for i in count:
		var c := _cards[i]
		var side := c.up.cross(c.face)
		var col := Color(c.phase, c.sway * 0.6, c.ao, c.tone)
		var order := (i + 0.5) / _cards.size()
		var base := out.v.size()
		var flip := -1.0 if i % 2 else 1.0
		for corner in hull:
			var offset := (side * corner.x + c.up * corner.y) * c.size
			# 边角的法线向外撇，平的卡片看起来是一团
			var normal := (c.normal + offset / c.size * 0.85).normalized()
			out.vert(c.at + offset, normal, Vector2(corner.x * flip + 0.5, 0.5 - corner.y), col, c.at, order)
		for k in range(1, hull.size() - 1):
			out.i.append(base)
			out.i.append(base + k)
			out.i.append(base + k + 1)


## 低多边形风格：几团实心的折面树冠，没有镂空，最省性能。
func _mesh_blobs(out: Part, lod: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = _rng.seed + 5
	if _s.crown == TreeSpecies.Crown.CONE:
		var tiers := 5
		var sides := 9 if lod == 0 else (7 if lod == 1 else 6)
		for k in tiers:
			var t0 := float(k) / tiers
			var y0 := lerpf(_low, _high, t0 * 0.94)
			var y1 := lerpf(_low, _high, minf(t0 + 1.75 / tiers, 1.02))
			var r := _s.crown_radius * _profile(t0) * 0.95 + 0.12
			var axis := _trunk_at(y0)
			var tip := Vector3(axis.x, y1, axis.z)
			var col := Color(0.2 * k, 0.12 + 0.12 * k, lerpf(0.72, 1.0, t0), rng.randf())
			var ring := PackedVector3Array()
			for s in sides:
				var a := TAU * s / sides + k * 0.7
				var rr := r * (1.0 + 0.13 * sin(a * 3.0 + k * 2.1))
				ring.append(Vector3(axis.x + cos(a) * rr, y0 - 0.10 * r * cos(a * 2.0 + k), axis.z + sin(a) * rr))
			var under := Vector3(axis.x, y0 + r * 0.28, axis.z)
			for s in sides:
				_flat(out, ring[(s + 1) % sides], tip, ring[s], col, tip.lerp(axis, 0.5))
				_flat(out, ring[s], under, ring[(s + 1) % sides], Color(col.r, col.g, col.b * 0.55, col.a), tip.lerp(axis, 0.5))
		return
	# 用树枝末端聚成几团
	var lobes := 8
	var centers: Array[Vector3] = [_center + Vector3.UP * (_high - _low) * 0.06]
	var sizes := PackedFloat32Array([_s.crown_radius * 0.66])
	for k in lobes:
		var t := lerpf(0.16, 0.86, (k + 0.5) / lobes)
		var a := k * GOLDEN + rng.randf_range(-0.3, 0.3)
		var out_r := _s.crown_radius * _profile(t) * 0.56
		centers.append(Vector3(_center.x + cos(a) * out_r, lerpf(_low, _high, t), _center.z + sin(a) * out_r))
		sizes.append(maxf(_s.crown_radius * _profile(t) * rng.randf_range(0.44, 0.58), (_high - _low) * 0.17))
	var ball := _ico(1 if lod == 0 else 0)
	var squash := clampf((_high - _low) / (_s.crown_radius * 2.0), 0.75, 1.7)
	for k in centers.size():
		var col := Color(fposmod(k * 0.37, 1.0), 0.18, lerpf(0.72, 1.0, clampf((centers[k].y - _low) / (_high - _low), 0.0, 1.0)), rng.randf())
		var bumps := PackedVector3Array()
		for p: Vector3 in ball[0]:
			var wobble := 1.0 + 0.16 * sin(p.x * 5.1 + k * 1.7) * cos(p.z * 4.3 + p.y * 3.1 + k)
			bumps.append(centers[k] + Vector3(p.x, p.y * minf(squash, 1.25) * (0.72 if p.y < 0.0 else 1.0), p.z) * sizes[k] * wobble * (1.0 if lod == 0 else 1.10))
		var idx: PackedInt32Array = ball[1]
		for q in range(0, idx.size(), 3):
			_flat(out, bumps[idx[q]], bumps[idx[q + 1]], bumps[idx[q + 2]], col, centers[k])


func _flat(out: Part, a: Vector3, b: Vector3, c: Vector3, col: Color, center: Vector3) -> void:
	var n := (c - a).cross(b - a).normalized()
	for p: Vector3 in [a, b, c]:
		out.i.append(out.vert(p, n, Vector2(0.5, 0.5), col, center, 0.0))


static func _ico(subdivide: int) -> Array:
	var g := (1.0 + sqrt(5.0)) / 2.0
	var pts := PackedVector3Array([Vector3(-1, g, 0), Vector3(1, g, 0), Vector3(-1, -g, 0), Vector3(1, -g, 0), Vector3(0, -1, g), Vector3(0, 1, g),
			Vector3(0, -1, -g), Vector3(0, 1, -g), Vector3(g, 0, -1), Vector3(g, 0, 1), Vector3(-g, 0, -1), Vector3(-g, 0, 1)])
	for i in pts.size():
		pts[i] = pts[i].normalized()
	var idx := PackedInt32Array([0, 5, 11, 0, 1, 5, 0, 7, 1, 0, 10, 7, 0, 11, 10, 1, 9, 5, 5, 4, 11, 11, 2, 10, 10, 6, 7, 7, 8, 1,
			3, 4, 9, 3, 2, 4, 3, 6, 2, 3, 8, 6, 3, 9, 8, 4, 5, 9, 2, 11, 4, 6, 10, 2, 8, 7, 6, 9, 1, 8])
	for s in subdivide:
		var next := PackedInt32Array()
		var seen := {}
		for q in range(0, idx.size(), 3):
			var mid := PackedInt32Array()
			for e in 3:
				var a := idx[q + e]
				var b := idx[q + (e + 1) % 3]
				var key := Vector2i(mini(a, b), maxi(a, b))
				if not seen.has(key):
					seen[key] = pts.size()
					pts.append((pts[a] + pts[b]).normalized())
				mid.append(seen[key])
			next.append_array([idx[q], mid[0], mid[2], idx[q + 1], mid[1], mid[0], idx[q + 2], mid[2], mid[1], mid[0], mid[1], mid[2]])
		idx = next
	return [pts, idx]


# ------------------------------------------------------------------ 树皮

func _mesh_limbs(out: Part, lod: int, low_poly: bool) -> void:
	var bare := _s.leaf_clusters <= 0
	for limb in _limbs:
		if low_poly and not bare and (limb.level == 2 or limb.level == 1 and (_s.crown == TreeSpecies.Crown.CONE or limb.order > 0.4)):
			continue      # 树冠是实心的，看不到里面的枝条
		var sides := 0
		match limb.level:
			0: sides = [12, 7, 5][lod]
			1: sides = [6, 4, 3][lod]
			2: sides = [4, 3, 3][lod]
		if limb.level == 1 and lod == 2 and not bare and limb.order > HIDDEN_ABOVE:
			continue      # 远处上部的枝条都藏在叶子里，光枝时由 _mesh_hidden_limbs 补上
		if limb.level == 2 and not bare and lod > 0:
			continue
		_tube(out, limb, sides, 1 if lod == 0 or limb.level == 2 else 2, 1.0 if limb.level == 2 and not bare else 0.0)


## 上面省掉的枝条：1、2 级的小枝，2 级的上部主枝。
func _mesh_hidden_limbs(out: Part) -> void:
	for limb in _limbs:
		if limb.level == 2:
			_tube(out, limb, 3, 2, 1.0)
		elif limb.level == 1 and limb.order > HIDDEN_ABOVE:
			_tube(out, limb, 3, 2, 2.0)


## role 写进 CUSTOM0 的第四个数，见文件开头。
func _tube(out: Part, limb: Limb, sides: int, skip: int, role: float) -> void:
	var last := limb.points.size() - 1
	var rows := PackedInt32Array()
	for k in range(0, last, skip):
		rows.append(k)
	rows.append(last)
	var first := out.v.size()
	var along := 0.0
	var wraps := maxf(roundf(limb.radii[0] * TAU / 0.55), 1.0)
	var side := Vector3.RIGHT
	for k in rows.size():
		var at := rows[k]
		var dir := (limb.points[mini(at + 1, last)] - limb.points[maxi(at - 1, 0)]).normalized()
		if k == 0:
			side = dir.cross(Vector3.FORWARD if absf(dir.z) < 0.8 else Vector3.RIGHT).normalized()
		else:
			side = (side - dir * side.dot(dir)).normalized()
			along += limb.points[at].distance_to(limb.points[rows[k - 1]])
		var other := dir.cross(side)
		var f := float(at) / last
		var p := limb.points[at]
		var ao := 1.0 if limb.level == 0 and p.y < _low else 0.55
		if limb.level == 0:
			ao = lerpf(1.0, 0.45, smoothstep(_low * 0.8, _low * 1.5 + 0.5, p.y)) * lerpf(0.6, 1.0, smoothstep(-0.1, 0.7, p.y))
		if _s.leaf_clusters <= 0:
			ao = maxf(ao, 0.85)
		var col := Color(limb.phase, lerpf(limb.sway.x, limb.sway.y, f) * 0.6, ao, limb.radii[at] / _s.trunk_radius)
		for s in sides + 1:
			var a := TAU * s / sides
			var n := side * cos(a) + other * sin(a)
			var r := limb.radii[at]
			if limb.level == 0:
				r *= 1.0 + 0.10 * sin(a * 3.0 + _rng.seed % 7) * exp(-maxf(p.y, 0.0) / (_s.trunk_radius * 4.0))    # 根部的棱
			out.vert(p + n * r, n, Vector2(wraps * s / sides, along / 1.1), col, p, role)
	for k in rows.size() - 1:
		for s in sides:
			var q := first + k * (sides + 1) + s
			var w := q + sides + 1
			for id: int in [q, w, q + 1, q + 1, w, w + 1]:
				out.i.append(id)
