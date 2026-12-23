extends AnimatableBody3D
## 自动巡游的物体：沿平滑曲线在草地上滚动，演示不同形状留下的压痕。

@export var field: GrassField3D
@export var area := Vector2(3.9, 3.6)
@export var frequency := Vector2(0.23, 0.31)
@export var phase := 0.0
@export var radius := 0.24
## 躺倒的滚筒：始终横向于行进方向。
@export var roller := false

var _t := 0.0
var _spin := 0.0
var _heading := 0.0


func _ready() -> void:
	sync_to_physics = false
	_t = phase
	_place(0.0)


func _path(t: float) -> Vector2:
	return Vector2(sin(t * frequency.x * TAU) * area.x, sin(t * frequency.y * TAU + 0.9) * area.y)


func _physics_process(delta: float) -> void:
	if visible:
		_place(delta)


func _place(delta: float) -> void:
	var a := _path(_t)
	_t += delta
	var b := _path(_t)
	var step := b - a
	var y := field.get_height_at(Vector3(b.x, 0.0, b.y)) if field else 0.0
	var pos := Vector3(b.x, y + radius - 0.015, b.y)
	if step.length() > 1e-5:
		var travel := step.length()
		_heading = lerp_angle(_heading, atan2(step.x, step.y), 1.0 - exp(-9.0 * delta))
		_spin += travel / radius
	var yaw := Basis(Vector3.UP, _heading)
	var roll := Basis(Vector3.RIGHT, _spin)
	if roller:
		# 圆柱的轴 (Y) 放倒到左右方向，再绕自身滚动
		global_transform = Transform3D(yaw * roll * Basis(Vector3.BACK, PI * 0.5), pos)
	else:
		global_transform = Transform3D(yaw * roll, pos)
