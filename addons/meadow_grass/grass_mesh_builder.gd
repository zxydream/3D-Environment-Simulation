@tool
class_name GrassMeshBuilder
extends RefCounted
## 生成"一块草皮"的网格，并按参数缓存。
##
## 整块草地只用同一组分块网格（每级 LOD 一个），引擎会把相同网格自动合批；
## 每根草的随机高矮/朝向/颜色在着色器里按世界位置计算，所以看不出重复。
## 草根按低差异序列 (R2) 排列：序列的任意前缀都是均匀分布，
## 因此低级 LOD 直接取前缀，就是高级 LOD 的均匀子集，过渡不跳变。

const TYPE_BLADE := 0.0
const TYPE_SEED := 0.25
const TYPE_FLOWER := 0.5
const TYPE_CLOVER := 0.75
## 混生植物的候选倍数：着色器再按世界位置随机挑选，打破分块重复。
const CANDIDATES := 3.0

const LODS := 4
## 每种外观 4 级 LOD 的草叶轮廓：[沿草叶的位置, 该处的相对宽度]
const SHAPES := {
	GrassProfile.Look.REALISTIC: [
		[[0.0, 0.2, 0.42, 0.64, 0.84], [0.74, 0.97, 1.0, 0.82, 0.5]],  # 11 顶点 / 9 三角形
		[[0.0, 0.36, 0.72], [0.82, 1.0, 0.7]],                         #  7 顶点 / 5 三角形
		[[0.0, 0.55], [0.92, 0.94]],                                   #  5 顶点 / 3 三角形
		[[0.0], [1.15]],                                               #  3 顶点 / 1 三角形
	],
	# 剑形宽叶：下部最宽，向上收成尖
	GrassProfile.Look.TOON: [
		[[0.0, 0.24, 0.5, 0.76], [0.80, 1.0, 0.80, 0.44]],
		[[0.0, 0.36, 0.7], [0.88, 0.94, 0.50]],
		[[0.0, 0.52], [0.95, 0.74]],
		[[0.0], [1.1]],
	],
	# 折面草叶：每排 3 个点（左、中脊、右），最近两级有中脊
	GrassProfile.Look.LOW_POLY: [
		[[0.0, 0.52], [1.0, 0.74]],
		[[0.0], [1.0]],
		[[0.0], [1.0]],
		[[0.0], [1.0]],
	],
}

static var _cache := {}

var _v := PackedVector3Array()
var _uv := PackedVector2Array()
var _uv2 := PackedVector2Array()
var _col := PackedColorArray()
var _idx := PackedInt32Array()


## 返回 4 级 LOD 的网格。keep[i] 是第 i+1 级保留的草叶比例。
static func get_tile_meshes(tile: float, density: float, profile: GrassProfile, keep: PackedFloat32Array, band: float) -> Array[ArrayMesh]:
	var key := str([snappedf(tile, 0.0001), roundi(density), profile.structure_key(), keep, band])
	if _cache.has(key):
		var weak: Array = _cache[key]
		var alive: Array[ArrayMesh] = []
		for w: WeakRef in weak:
			var mesh: ArrayMesh = w.get_ref()
			if mesh:
				alive.append(mesh)
		if alive.size() == LODS:
			return alive
	var out: Array[ArrayMesh] = []
	var layout := _layout(tile, density, profile)
	for lod in LODS:
		var ratio := 1.0 if lod == 0 else minf(keep[lod - 1] * (1.0 + band), 1.0)
		var b := GrassMeshBuilder.new()
		b._add_blades(layout, lod, ratio, profile.look)
		b._add_species(tile, profile, lod)
		out.append(b._commit())
	_cache[key] = out.map(func(m: ArrayMesh) -> WeakRef: return weakref(m))
	return out


## 预先算好每根草的位置/朝向/高度系数。
static func _layout(tile: float, density: float, profile: GrassProfile) -> Dictionary:
	var count := maxi(roundi(density * tile * tile), 1)
	var rng := RandomNumberGenerator.new()
	rng.seed = 90127
	var cells := maxi(roundi(tile * sqrt(profile.clumps_per_m2)), 1)
	var cell := tile / cells
	var centers := PackedVector2Array()
	var tall := PackedFloat32Array()
	for i in cells * cells:
		@warning_ignore("integer_division")
		centers.append(Vector2(i % cells + rng.randf_range(0.12, 0.88), i / cells + rng.randf_range(0.12, 0.88)) * cell)
		tall.append(rng.randf())
	var pos := PackedVector2Array()
	var ang := PackedFloat32Array()
	var hgt := PackedFloat32Array()
	pos.resize(count)
	ang.resize(count)
	hgt.resize(count)
	var pull := profile.clumpiness * 0.42
	for i in count:
		var p := Vector2(fposmod(0.5 + i * 0.7548776662466927, 1.0), fposmod(0.5 + i * 0.5698402909980532, 1.0)) * tile
		# 越靠前的草叶抖动越大：无论保留多少根，都像自然散布，不会显出行列
		var jitter := 0.42 * tile / sqrt(i + 1.0)
		p += Vector2(rng.randf_range(-jitter, jitter), rng.randf_range(-jitter, jitter))
		p = Vector2(fposmod(p.x, tile), fposmod(p.y, tile))
		var cx := floori(p.x / cell)
		var cy := floori(p.y / cell)
		var best := INF
		var best_v := Vector2.ZERO
		var best_id := 0
		for oy in range(-1, 2):
			for ox in range(-1, 2):
				var gx := cx + ox
				var gy := cy + oy
				var id := posmod(gy, cells) * cells + posmod(gx, cells)
				var wrap := Vector2(gx - posmod(gx, cells), gy - posmod(gy, cells)) * cell
				var d := p - (centers[id] + wrap)
				var l := d.length_squared()
				if l < best:
					best = l
					best_v = d
					best_id = id
		var dist := sqrt(best) / cell
		p -= best_v * pull
		var outward := best_v.angle() + rng.randfn(0.0, 0.55)
		ang[i] = outward if rng.randf() < profile.clumpiness else rng.randf() * TAU
		hgt[i] = clampf(rng.randf() * 0.62 + (0.75 - dist) * 0.30 * profile.clumpiness + tall[best_id] * 0.26, 0.0, 1.0)
		pos[i] = p - Vector2(tile, tile) * 0.5
	return {count = count, pos = pos, ang = ang, hgt = hgt}


func _add_blades(layout: Dictionary, lod: int, ratio: float, look: GrassProfile.Look) -> void:
	if look == GrassProfile.Look.LOW_POLY and lod < 3:
		_add_folded_blades(layout, lod, ratio)
		return
	var total: int = layout.count
	var count := clampi(ceili(total * ratio), 1, total)
	var pos: PackedVector2Array = layout.pos
	var ang: PackedFloat32Array = layout.ang
	var hgt: PackedFloat32Array = layout.hgt
	var ts: Array = SHAPES[look][lod][0]
	var ws: Array = SHAPES[look][lod][1]
	var rows := ts.size()
	var vpb := rows * 2 + 1
	_v.resize(count * vpb)
	_uv.resize(count * vpb)
	_uv2.resize(count * vpb)
	_col.resize(count * vpb)
	_idx.resize(count * ((rows - 1) * 6 + 3))
	var k := 0
	var n := 0
	for i in count:
		var root := pos[i]
		var c := Color((i + 0.5) / total, fposmod(ang[i] / TAU, 1.0), hgt[i], TYPE_BLADE)
		var base := n
		for r in rows:
			var w: float = ws[r]
			var info := Vector2(ts[r], i)
			_v[n] = Vector3(-w, 0.0, 0.0)
			_v[n + 1] = Vector3(w, 0.0, 0.0)
			_uv[n] = root
			_uv[n + 1] = root
			_uv2[n] = info
			_uv2[n + 1] = info
			_col[n] = c
			_col[n + 1] = c
			n += 2
		_v[n] = Vector3.ZERO
		_uv[n] = root
		_uv2[n] = Vector2(1.0, i)
		_col[n] = c
		n += 1
		for r in rows - 1:
			var q := base + r * 2
			_idx[k] = q
			_idx[k + 1] = q + 1
			_idx[k + 2] = q + 2
			_idx[k + 3] = q + 1
			_idx[k + 4] = q + 3
			_idx[k + 5] = q + 2
			k += 6
		_idx[k] = n - 3
		_idx[k + 1] = n - 2
		_idx[k + 2] = n - 1
		k += 3


## 折面草叶：每排左、中脊、右 3 个顶点，VERTEX.z = 1 表示中脊（着色器把它向外推出）。
func _add_folded_blades(layout: Dictionary, lod: int, ratio: float) -> void:
	var total: int = layout.count
	var count := clampi(ceili(total * ratio), 1, total)
	var pos: PackedVector2Array = layout.pos
	var ang: PackedFloat32Array = layout.ang
	var hgt: PackedFloat32Array = layout.hgt
	var ts: Array = SHAPES[GrassProfile.Look.LOW_POLY][lod][0]
	var ws: Array = SHAPES[GrassProfile.Look.LOW_POLY][lod][1]
	var rows := ts.size()
	for i in count:
		var c := Color((i + 0.5) / total, fposmod(ang[i] / TAU, 1.0), hgt[i], TYPE_BLADE)
		var base := _v.size()
		for r in rows:
			var w: float = ws[r]
			_vert(Vector3(-w, 0.0, 0.0), pos[i], ts[r], i, c)
			_vert(Vector3(0.0, 0.0, w), pos[i], ts[r], i, c)
			_vert(Vector3(w, 0.0, 0.0), pos[i], ts[r], i, c)
		var tip := _vert(Vector3.ZERO, pos[i], 1.0, i, c)
		for r in rows - 1:
			for k in 2:
				var q := base + r * 3 + k
				_tri(q, q + 1, q + 3)
				_tri(q + 1, q + 4, q + 3)
		for k in 2:
			_tri(tip - 3 + k, tip - 2 + k, tip)


func _add_species(tile: float, profile: GrassProfile, lod: int) -> void:
	if lod >= 3:
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = 4711
	var area := tile * tile * CANDIDATES
	var id := 1 << 18
	for i in ceili(profile.seed_heads_per_m2 * area):
		var p := Vector2(rng.randf() - 0.5, rng.randf() - 0.5) * tile
		_seed_head(p, id + i, rng.randf(), lod)
	id += 1 << 16
	for i in ceili(profile.flowers_per_m2 * area):
		var p := Vector2(rng.randf() - 0.5, rng.randf() - 0.5) * tile
		if profile.look == GrassProfile.Look.REALISTIC:
			_flower(p, id + i, rng.randf(), lod)
		else:
			_blossom(p, id + i, rng.randf(), lod)
	id += 1 << 16
	if lod < 2:
		for i in ceili(profile.clover_per_m2 * area * 0.5):
			var p := Vector2(rng.randf() - 0.5, rng.randf() - 0.5) * tile
			_clover(p, id + i, rng.randf())


func _vert(offset: Vector3, root: Vector2, t: float, id: int, col: Color) -> int:
	_v.append(offset)
	_uv.append(root)
	_uv2.append(Vector2(t, id))
	_col.append(col)
	return _v.size() - 1


func _tri(a: int, b: int, c: int) -> void:
	_idx.append(a)
	_idx.append(b)
	_idx.append(c)


func _stem(root: Vector2, id: int, col: Color, half: float, segments: int, top: float) -> void:
	var prev := Vector2i(-1, -1)
	for s in segments + 1:
		var t := top * s / segments
		var w := half * (1.0 - 0.45 * t)
		var cur := Vector2i(_vert(Vector3(-w, 0, 0), root, t, id, col), _vert(Vector3(w, 0, 0), root, t, id, col))
		if prev.x >= 0:
			_tri(prev.x, prev.y, cur.x)
			_tri(prev.y, cur.y, cur.x)
		prev = cur


## 草穗：细茎 + 上段交错的小穗。
func _seed_head(root: Vector2, id: int, angle: float, lod: int) -> void:
	var col := Color(0.0, angle, 0.5, TYPE_SEED)
	_stem(root, id, col, 0.0011, 5 if lod == 0 else 3, 1.0)
	var spikes := 13 if lod == 0 else (7 if lod == 1 else 4)
	for i in spikes:
		var u := float(i) / spikes
		var t := lerpf(0.70, 0.99, u)
		var a := i * 2.39996
		var dir := Vector3(cos(a), 0.0, sin(a))
		var fat := (0.0036 if lod == 0 else 0.0062) * (1.0 - 0.45 * u)
		var length := (0.017 if lod == 0 else 0.024) * (1.0 - 0.35 * u)
		var tip := dir * length * 0.42 + Vector3.UP * length
		var cross := Vector3(-dir.z, 0.0, dir.x) * fat
		var mid := dir * length * 0.26 + Vector3.UP * length * 0.45
		var v0 := _vert(Vector3.ZERO, root, t, id, col)
		var v1 := _vert(mid - cross, root, t, id, col)
		var v2 := _vert(mid + cross, root, t, id, col)
		var v3 := _vert(tip, root, t, id, col)
		_tri(v0, v1, v2)
		_tri(v1, v3, v2)


## 小雏菊：细茎 + 一圈花瓣 + 花心。
func _flower(root: Vector2, id: int, angle: float, lod: int) -> void:
	var col := Color(0.0, angle, 0.5, TYPE_FLOWER)
	_stem(root, id, col, 0.0010, 3 if lod == 0 else 2, 1.0)
	var petals := 11 if lod == 0 else (7 if lod == 1 else 4)
	var r0 := 0.0036
	var r1 := 0.0125
	for i in petals:
		var a := TAU * i / petals
		var half := PI / petals * (0.86 if lod < 2 else 1.0)
		var d0 := Vector3(cos(a), 0, sin(a))
		var dl := Vector3(cos(a - half * 0.8), 0, sin(a - half * 0.8))
		var dr := Vector3(cos(a + half * 0.8), 0, sin(a + half * 0.8))
		var lift := 0.0012 + 0.0016 * float(i % 2)
		var v0 := _vert(d0 * 0.0044, root, 1.0, id, col)
		var v1 := _vert(dl * r1 * 0.80 + Vector3.UP * lift, root, 1.0, id, col)
		var v2 := _vert(dr * r1 * 0.80 + Vector3.UP * lift, root, 1.0, id, col)
		var v3 := _vert(d0 * r1 + Vector3.UP * lift * 0.6, root, 1.0, id, col)
		_tri(v0, v1, v2)
		_tri(v1, v3, v2)
	var center := _vert(Vector3.UP * 0.0034, root, 1.0, id, col)
	var ring := PackedInt32Array()
	var sides := 7 if lod == 0 else 4
	for i in sides:
		var a := TAU * i / sides
		ring.append(_vert(Vector3(cos(a) * r0, 0.0016, sin(a) * r0), root, 1.0, id, col))
	for i in sides:
		_tri(center, ring[i], ring[(i + 1) % sides])


## 卡通五瓣花：一整片连续的花面，没有缝隙。
func _blossom(root: Vector2, id: int, angle: float, lod: int) -> void:
	var col := Color(0.0, angle, 0.5, TYPE_FLOWER)
	_stem(root, id, col, 0.0012, 2 if lod == 0 else 1, 1.0)
	var per: Array = [[-0.62, 0.94], [0.0, 1.0], [0.62, 0.94], [1.0, 0.50]] if lod < 2 else [[0.0, 1.0], [1.0, 0.55]]
	var r1 := 0.0125
	var hub := _vert(Vector3(0.0, 0.0006, 0.0046), root, 1.0, id, col)
	var rim := PackedInt32Array()
	for k in 5:
		for q: Array in per:
			var a: float = (k + 0.5 * q[0]) * TAU / 5.0
			var r: float = q[1]
			rim.append(_vert(Vector3(cos(a), 0.0, sin(a)) * r1 * r + Vector3.UP * 0.0018 * r, root, 1.0, id, col))
	for k in rim.size():
		_tri(hub, rim[k], rim[(k + 1) % rim.size()])
	var top := _vert(Vector3.UP * 0.0042, root, 1.0, id, col)
	var ring := PackedInt32Array()
	for k in 5:
		var a := k * TAU / 5.0
		ring.append(_vert(Vector3(cos(a) * 0.0038, 0.0020, sin(a) * 0.0038), root, 1.0, id, col))
	for k in 5:
		_tri(top, ring[k], ring[(k + 1) % 5])


## 三叶草：贴近地面的三片小叶，填充草根之间的空隙。
func _clover(root: Vector2, id: int, angle: float) -> void:
	var col := Color(0.0, angle, 0.5, TYPE_CLOVER)
	_stem(root, id, col, 0.0009, 1, 1.0)
	for i in 3:
		var a := TAU * i / 3.0
		var d := Vector3(cos(a), 0, sin(a))
		var c := Vector3(-d.z, 0, d.x)
		var v0 := _vert(d * 0.0022, root, 1.0, id, col)
		var v1 := _vert(d * 0.0085 + c * 0.0062 + Vector3.UP * 0.0018, root, 1.0, id, col)
		var v2 := _vert(d * 0.0085 - c * 0.0062 + Vector3.UP * 0.0018, root, 1.0, id, col)
		var v3 := _vert(d * 0.0132 + Vector3.UP * 0.0006, root, 1.0, id, col)
		_tri(v0, v1, v2)
		_tri(v1, v3, v2)


func _commit() -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = _v
	arrays[Mesh.ARRAY_TEX_UV] = _uv
	arrays[Mesh.ARRAY_TEX_UV2] = _uv2
	arrays[Mesh.ARRAY_COLOR] = _col
	arrays[Mesh.ARRAY_INDEX] = _idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
