@tool
@icon("icons/grass_interactor.svg")
class_name GrassInteractor3D
extends Node3D
## 让任何会动的物体压倒草地：把本节点挂到物体下面即可（球、角色、车轮、野兽……）。
##
## 默认自动读取父节点的碰撞体形状；没有碰撞体时用父节点的可见网格尺寸。
## 草只会被压到物体底面以下的高度，物体离地后自动失效，不需要写代码。

enum Shape {
	AUTO,      ## 自动识别父节点的 CollisionShape3D / 可见网格
	SPHERE,    ## 球：边缘浅、中心深
	CYLINDER,  ## 平底圆盘（脚掌、圆柱、车轮接地面）
	BOX,       ## 平底矩形（箱子、履带）
}

@export var shape := Shape.AUTO: set = _set_shape
## 手动形状的半径（球、圆柱）。
@export_range(0.01, 10.0, 0.01, "suffix:m") var radius := 0.3: set = _set_radius
## 手动形状的尺寸（箱子；圆柱只用 y 作为高度）。
@export var box_size := Vector3(0.5, 0.5, 0.5): set = _set_box_size
## 压草力度：1 = 压到物体底面，小于 1 = 物体比较轻、草会露出来一些。
@export_range(0.0, 1.5, 0.01) var strength := 1.0
## 在物体实际轮廓之外额外影响的范围。
@export_range(0.0, 1.0, 0.01, "suffix:m") var margin := 0.03
## 快速经过时带动周围草的气流范围。0 = 关闭。
@export_range(0.0, 4.0, 0.01, "suffix:m") var wake := 0.55

## 场景中所有激活的互动体，由 GrassField3D 读取。
static var active: Array[GrassInteractor3D] = []

# 供 GrassField3D 读取的当前状态
var current := Vector3.ZERO
var previous := Vector3.ZERO
var velocity := Vector3.ZERO
var core_half := Vector2.ZERO       # 足印核心矩形半长
var core_dir := Vector2(1.0, 0.0)   # 足印朝向
var edge_radius := 0.3              # 足印圆角半径
var bottom := 0.0                   # 最低点的世界高度
var roundness := 1.0                # 1 = 球底，0 = 平底
var still_time := 0.0               # 已静止多久
var lift := 0.0                     # 底面离地高度，由 GrassField3D 写入

var _frame := -1
var _source: Node3D
var _resolved := Shape.SPHERE
var _dims := Vector3.ONE            # x = 半径, y = 高, z = 预留；箱子时为尺寸
var _capsule := false


func _enter_tree() -> void:
	add_to_group(&"grass_interactor")      # 小生物插件用它知道有东西走近了
	active.append(self)
	_frame = -1
	resolve_shape.call_deferred()


func _exit_tree() -> void:
	active.erase(self)


func _get_configuration_warnings() -> PackedStringArray:
	if shape == Shape.AUTO and get_parent_node_3d() == null:
		return ["请把本节点挂到会移动的物体（Node3D）下面，或改用手动形状。"]
	return []


## 重新识别父节点形状（运行时换了碰撞体后调用）。
func resolve_shape() -> void:
	_capsule = false
	_source = self
	match shape:
		Shape.SPHERE:
			_resolved = Shape.SPHERE
			_dims = Vector3(radius, radius * 2.0, 0.0)
		Shape.CYLINDER:
			_resolved = Shape.CYLINDER
			_dims = Vector3(radius, box_size.y, 0.0)
		Shape.BOX:
			_resolved = Shape.BOX
			_dims = box_size
		_:
			_resolve_auto()
	update_gizmos()


## 足印轮廓（局部坐标的线段），编辑器用它显示实际识别到的形状。
func get_outline() -> PackedVector3Array:
	var points := PackedVector3Array()
	if _resolved == Shape.BOX:
		var h := _dims * 0.5
		points = PackedVector3Array([Vector3(-h.x, -h.y, -h.z), Vector3(h.x, -h.y, -h.z), Vector3(h.x, -h.y, h.z), Vector3(-h.x, -h.y, h.z)])
	else:
		for i in 32:
			var a := TAU * i / 32.0
			points.append(Vector3(cos(a), 0.0, sin(a)) * _dims.x)
	var xf := Transform3D.IDENTITY
	if is_inside_tree() and is_instance_valid(_source) and _source.is_inside_tree():
		xf = global_transform.affine_inverse() * _source.global_transform
	var out := PackedVector3Array()
	for i in points.size():
		out.append(xf * points[i])
		out.append(xf * points[(i + 1) % points.size()])
	return out


func _resolve_auto() -> void:
	var parent := get_parent_node_3d()
	_resolved = Shape.SPHERE
	_dims = Vector3(radius, radius * 2.0, 0.0)
	if parent == null:
		return
	for child in parent.get_children():
		var col := child as CollisionShape3D
		if col and col.shape:
			_source = col
			var s := col.shape
			if s is SphereShape3D:
				_dims = Vector3(s.radius, s.radius * 2.0, 0.0)
				return
			if s is CapsuleShape3D:
				_capsule = true
				_dims = Vector3(s.radius, s.height, 0.0)
				return
			if s is CylinderShape3D:
				_resolved = Shape.CYLINDER
				_dims = Vector3(s.radius, s.height, 0.0)
				return
			if s is BoxShape3D:
				_resolved = Shape.BOX
				_dims = s.size
				return
			var mesh := s.get_debug_mesh()
			if mesh:
				_resolved = Shape.BOX
				_dims = mesh.get_aabb().size
				return
	var visual: VisualInstance3D = parent as VisualInstance3D
	if visual == null:
		for child in parent.get_children():
			if child is VisualInstance3D:
				visual = child
				break
	if visual:
		_source = visual
		var box := visual.get_aabb().size
		if visual is MeshInstance3D and visual.mesh is SphereMesh:
			_dims = Vector3(box.x * 0.5, box.y, 0.0)
		else:
			_resolved = Shape.BOX
			_dims = box


## 每帧推进一次；多块草地同时读取时只计算一次。
func advance(delta: float) -> void:
	var frame := Engine.get_process_frames()
	if frame == _frame:
		return
	if _source == null or not is_instance_valid(_source):
		_source = self
	var xf := _source.get_global_transform_interpolated() if _source.is_inside_tree() else global_transform
	var first := _frame < 0
	_frame = frame
	previous = xf.origin if first else current
	current = xf.origin
	if previous.distance_squared_to(current) > 25.0:
		previous = current   # 瞬移，不画一条长长的压痕
	velocity = velocity.lerp((current - previous) / maxf(delta, 1e-4), 1.0 - exp(-18.0 * delta))
	still_time = 0.0 if previous.distance_squared_to(current) > 1e-7 else still_time + delta
	_update_footprint(xf)


## 物体被直接挪到了别处（传送、读档）时调用：不当成滚过去的。隔得远时会自动识别，不必调用。
func snap() -> void:
	_frame = -1
	velocity = Vector3.ZERO


func _update_footprint(xf: Transform3D) -> void:
	var scale_h := xf.basis.get_scale()
	core_half = Vector2.ZERO
	core_dir = Vector2(1.0, 0.0)
	match _resolved:
		Shape.BOX:
			var ax: Array[Vector3] = [xf.basis.x * _dims.x * 0.5, xf.basis.y * _dims.y * 0.5, xf.basis.z * _dims.z * 0.5]
			bottom = xf.origin.y - absf(ax[0].y) - absf(ax[1].y) - absf(ax[2].y)
			ax.sort_custom(func(a: Vector3, b: Vector3) -> bool: return absf(a.y) * b.length() > absf(b.y) * a.length())
			var u := Vector2(ax[1].x, ax[1].z)
			var v := Vector2(ax[2].x, ax[2].z)
			var w := Vector2(ax[0].x, ax[0].z)
			core_dir = u.normalized() if u.length_squared() > 1e-8 else Vector2(1.0, 0.0)
			core_half = Vector2(u.length() + absf(w.dot(core_dir)), absf(v.dot(core_dir.orthogonal())) + absf(w.dot(core_dir.orthogonal())))
			edge_radius = 0.02 + margin
			roundness = 0.0
		Shape.CYLINDER:
			var axis := xf.basis.y.normalized()
			var half := axis * _dims.y * 0.5 * scale_h.y
			var r := _dims.x * maxf(scale_h.x, scale_h.z)
			if absf(axis.y) > 0.7:
				edge_radius = r + margin
				roundness = 0.0
				bottom = xf.origin.y - absf(half.y) - r * sqrt(maxf(1.0 - axis.y * axis.y, 0.0))
			else:
				_lay_down(half, r)
				bottom = xf.origin.y - absf(half.y) - r
		_:
			var r := _dims.x * maxf(scale_h.x, scale_h.z)
			edge_radius = r + margin
			roundness = r / maxf(edge_radius, 1e-3)
			bottom = xf.origin.y - r
			if _capsule:
				var half := xf.basis.y.normalized() * maxf(_dims.y * 0.5 * scale_h.y - r, 0.0)
				_lay_down(half, r)
				bottom = xf.origin.y - absf(half.y) - r


func _lay_down(half: Vector3, r: float) -> void:
	var flat := Vector2(half.x, half.z)
	core_half = Vector2(flat.length(), 0.0)
	if core_half.x > 1e-4:
		core_dir = flat.normalized()
	edge_radius = r + margin
	roundness = r / maxf(edge_radius, 1e-3)


## 足印外接半径，用于快速剔除。
func extent() -> float:
	return core_half.length() + edge_radius + wake


func _set_shape(v: Shape) -> void:
	shape = v
	if is_inside_tree():
		resolve_shape()


func _set_radius(v: float) -> void:
	radius = v
	if is_inside_tree():
		resolve_shape()


func _set_box_size(v: Vector3) -> void:
	box_size = v
	if is_inside_tree():
		resolve_shape()
