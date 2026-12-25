extends RigidBody3D
## 可操控的小球：WASD / 方向键滚动，空格跳跃。落地时在草地上激起一圈冲击波。

@export var torque := 5.5
@export var push := 5.0
@export var jump_speed := 4.3
## 草地的滚动阻力（米/秒²）。没人推时，小球在约 18° 以内的坡上会停住；更陡的坡照样滚下去。
@export var rolling_drag := 2.2
@export var field: GrassField3D

var _spawn := Transform3D.IDENTITY
var _last_velocity := Vector3.ZERO
var _grounded := false
var _cooldown := 0.0


func _ready() -> void:
	_spawn = global_transform
	contact_monitor = true
	max_contacts_reported = 4


func is_steered() -> bool:
	return _input_vector() != Vector2.ZERO


func _input_vector() -> Vector2:
	var v := Vector2.ZERO
	if Input.is_physical_key_pressed(KEY_W) or Input.is_physical_key_pressed(KEY_UP): v.y -= 1.0
	if Input.is_physical_key_pressed(KEY_S) or Input.is_physical_key_pressed(KEY_DOWN): v.y += 1.0
	if Input.is_physical_key_pressed(KEY_A) or Input.is_physical_key_pressed(KEY_LEFT): v.x -= 1.0
	if Input.is_physical_key_pressed(KEY_D) or Input.is_physical_key_pressed(KEY_RIGHT): v.x += 1.0
	return v.limit_length(1.0)


func _physics_process(delta: float) -> void:
	_cooldown = maxf(_cooldown - delta, 0.0)
	var cam := get_viewport().get_camera_3d()
	var input := _input_vector()
	if cam and input != Vector2.ZERO:
		var right := cam.global_basis.x
		right.y = 0.0
		var back := cam.global_basis.z
		back.y = 0.0
		var dir := (right.normalized() * input.x + back.normalized() * input.y).normalized()
		apply_torque(Vector3.UP.cross(dir) * torque)
		apply_central_force(dir * push)
	if global_position.y < -5.0:
		respawn()


func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	_grounded = state.get_contact_count() > 0
	if _grounded and _last_velocity.y < -2.2 and _cooldown <= 0.0 and field:
		var impact := -_last_velocity.y
		field.add_shockwave(state.transform.origin, 0.9 + impact * 0.32, clampf(impact * 0.17, 0.2, 1.0))
		_cooldown = 0.25
	if _grounded and not is_steered():
		_roll_to_rest(state)
	_last_velocity = state.linear_velocity


## 完美的球在再缓的坡上也会一直往下滚。真实的草地会压陷，把球拖住，物理引擎不算这个，要自己加。
func _roll_to_rest(state: PhysicsDirectBodyState3D) -> void:
	var speed := state.linear_velocity.length()
	var normal := state.get_contact_local_normal(0)
	# 坡越陡，压在地上的力越小，重力沿坡的分量越大
	var pull := -state.total_gravity.dot(normal)
	var keep := maxf(speed - rolling_drag * pull / 9.8 * state.step, 0.0) / maxf(speed, 1e-4)
	state.linear_velocity *= keep
	state.angular_velocity *= keep
	if keep <= 0.0:
		# 停住以后，阻力正好抵消重力沿坡往下的分量（引擎在这之后才加上重力）
		var along := state.total_gravity - normal * state.total_gravity.dot(normal)
		if along.length() * 5.0 / 7.0 < rolling_drag * pull / 9.8:
			state.linear_velocity = -along * state.step


func jump() -> void:
	if _grounded:
		linear_velocity.y = jump_speed


func respawn() -> void:
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	global_transform = _spawn
	reset_physics_interpolation()
