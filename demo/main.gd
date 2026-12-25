extends Node3D
## 演示主场景：把草地、光照、物体和面板接到一起。

@export var field: GrassField3D
@export var day: Node3D
@export var ball: RigidBody3D
@export var camera: Camera3D
@export var hud: CanvasLayer
@export var sound: AmbientSound3D
@export var roamers: Array[Node3D] = []
@export var ground: Node3D

const MAX_THROWN := 14
## 3D 渲染像素上限（约 2560×1600）。4K/5K 屏超出部分用 FSR 放大，避免白白浪费性能。
const PIXEL_BUDGET := 4100000.0
const GRAVITY := 9.8
## 球在草里滚动的阻力。
const GRASS_DRAG := 1.9
## 草地风格 -> 配套氛围（day_light.gd 的 Mood），没列出的都是写实
const MOODS := {GrassField3D.Style.TOON_FIELD: 1, GrassField3D.Style.ANIME: 2, GrassField3D.Style.LOW_POLY: 3, GrassField3D.Style.GLOW: 4}
const STYLED_BALL := preload("actors/ball_styled.gdshader")

var _thrown: Array[RigidBody3D] = []
var _stat_time := 0.0
var _frame_ms := 16.0
var _testing := false
var _vsync := DisplayServer.VSYNC_ENABLED
var _test_id := 0
var _density := 1.0
var _grow: Tween
var _props: Array[Dictionary] = []    # 小球、滚筒：写实与风格化两套外观


func _ready() -> void:
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)
	camera.clicked.connect(_throw_ball)
	get_window().size_changed.connect(_fit_window)
	_fit_window()
	_density = field.density
	sound.wind = field.wind.strength * 9.0
	_add_prop(ball, Color(0.78, 0.20, 0.10), Color(0.84, 0.80, 0.72), Color(1.0, 0.42, 0.12))
	_add_prop(roamers[0], Color(0.10, 0.28, 0.55), Color(0.82, 0.82, 0.78), Color(0.15, 0.45, 1.0))
	_add_prop(roamers[1], Color(0.52, 0.33, 0.18), Color(0.72, 0.54, 0.35), Color.BLACK)
	_build_panel()


func _exit_tree() -> void:
	if _testing:    # 测试途中切换了场景
		DisplayServer.window_set_vsync_mode(_vsync)


func _fit_window() -> void:
	var window := get_window()
	# 界面随窗口缩放，但在小窗口（编辑器内嵌视图）里不会小到看不清
	var ui := clampf(window.size.y / 900.0, 0.85, 3.0)
	if not is_equal_approx(window.content_scale_factor, ui):
		window.content_scale_factor = ui
	var px := float(window.size.x) * window.size.y
	var k := clampf(sqrt(PIXEL_BUDGET / maxf(px, 1.0)), 0.5, 1.0)
	get_viewport().scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR if k < 0.99 else Viewport.SCALING_3D_MODE_BILINEAR
	get_viewport().scaling_3d_scale = k


func _build_panel() -> void:
	hud.add_title("画面")
	hud.add_style(GrassField3D.style_names().slice(1), field.style - 1)
	hud.add_slider(&"density", "密度", 0.0, GrassField3D.MAX_DENSITY, field.density, "%.2f 倍")
	hud.add_quality(["低", "中", "高", "极致"], field.quality)
	hud.add_slider(&"hour", "时刻", 6.2, 17.9, day.hour, "%.1f 时")
	hud.add_title("风")
	hud.add_slider(&"strength", "风力", 0.0, 1.6, field.wind.strength)
	hud.add_slider(&"gust", "阵风", 0.0, 2.0, field.wind.gust)
	hud.add_slider(&"direction", "风向", 0.0, 360.0, field.wind.direction, "%.0f°")
	hud.add_slider(&"volume", "音量", 0.0, 2.0, sound.volume)
	hud.add_title("互动")
	hud.add_slider(&"recovery", "恢复时间", 1.0, 40.0, field.recovery_time, "%.0f 秒")
	hud.add_check(&"roamers", "自动巡游的物体", true)
	hud.add_buttons({&"wave": "冲击波", &"clear": "抹平压痕"})
	hud.add_buttons({&"bench": "性能测试"})
	hud.add_buttons({&"river": "河流 →", &"weather": "天气 →"})
	hud.set_tips("WASD 滚动小球　空格 跳跃　点击草地 扔球　拖动 旋转视角　滚轮 缩放　Q / E 切换风格　B 冲击波　1–4 画质　P 性能测试　Tab 收起面板")
	hud.quality_picked.connect(set_quality)
	hud.style_picked.connect(func(i: int) -> void: set_style(i + 1))
	hud.setting_changed.connect(_on_setting)
	hud.action.connect(_on_action)


func set_quality(i: int) -> void:
	field.quality = i as GrassField3D.Quality
	hud.select_quality(i)


## 切换草地风格。真正换草只有 field.style 这一行，其余是让演示场景的天空、地块和小球配套。
func set_style(id: int) -> void:
	field.style = id as GrassField3D.Style
	hud.select_style(id - 1)
	day.mood = MOODS.get(id, 0)
	var look: int = field.profile.look
	var faceted := look == GrassProfile.Look.LOW_POLY
	if ground.low_poly != faceted:
		ground.low_poly = faceted
		field.rebuild()    # 地形换了，草重新贴合
	(ground.side_material as ShaderMaterial).set_shader_parameter(&"look", look)
	for p in _props:
		_dress(p)
	# 让新草从地里长出来：其实只是把密度从 0 推到目标值
	if _grow:
		_grow.kill()
	field.density = 0.0
	_grow = create_tween()
	_grow.tween_property(field, "density", _density, 0.9).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)


func next_style(step: int) -> void:
	set_style(wrapi(maxi(field.style, 1) + step, 1, GrassField3D.STYLE_FILES.size()))


func _add_prop(body: Node3D, a: Color, b: Color, light: Color) -> void:
	var mesh: MeshInstance3D = body.get_node("Mesh")
	var styled := ShaderMaterial.new()
	styled.shader = STYLED_BALL
	styled.set_shader_parameter(&"color_a", a)
	styled.set_shader_parameter(&"color_b", b)
	var chunky: PrimitiveMesh = mesh.mesh.duplicate()
	chunky.set("radial_segments", 9 if chunky is SphereMesh else 7)
	chunky.set("rings", 5 if chunky is SphereMesh else 0)
	var lamp: OmniLight3D = null
	if light != Color.BLACK:
		lamp = OmniLight3D.new()
		lamp.light_color = light
		lamp.light_energy = 1.1
		lamp.omni_range = 2.4
		lamp.visible = false
		body.add_child(lamp)
	var p := {mesh = mesh, smooth = mesh.mesh, chunky = chunky, real = mesh.material_override, styled = styled, lamp = lamp, light = light}
	_props.append(p)
	_dress(p)


func _dress(p: Dictionary) -> void:
	var look: int = field.profile.look if field.profile else 0
	var night: bool = field.style == GrassField3D.Style.GLOW
	var mesh: MeshInstance3D = p.mesh
	var styled: ShaderMaterial = p.styled
	mesh.mesh = p.chunky if look == GrassProfile.Look.LOW_POLY else p.smooth
	mesh.material_override = p.real if look == GrassProfile.Look.REALISTIC else styled
	styled.set_shader_parameter(&"flat_shaded", look == GrassProfile.Look.LOW_POLY)
	styled.set_shader_parameter(&"emission", p.light if night else Color.BLACK)
	if p.lamp:
		p.lamp.visible = night


func _on_setting(id: StringName, v: float) -> void:
	match id:
		&"density":
			_density = v
			if _grow:
				_grow.kill()
			field.density = v
		&"hour": day.hour = v
		&"strength":
			field.wind.strength = v
			sound.wind = v * 9.0
		&"volume": sound.volume = v
		&"gust": field.wind.gust = v
		&"direction": field.wind.direction = v
		&"recovery": field.recovery_time = v
		&"roamers":
			for r in roamers:
				r.visible = v > 0.5
				r.process_mode = Node.PROCESS_MODE_INHERIT if v > 0.5 else Node.PROCESS_MODE_DISABLED


func _on_action(id: StringName) -> void:
	match id:
		&"wave": field.add_shockwave(ball.global_position, 3.4, 1.0)
		&"clear": field.clear_trails()
		&"bench": run_benchmark()
		&"river": get_tree().change_scene_to_file("res://demo/river.tscn")
		&"weather": get_tree().change_scene_to_file("res://demo/weather.tscn")


func _unhandled_key_input(event: InputEvent) -> void:
	if not event.is_pressed() or event.is_echo():
		return
	match (event as InputEventKey).physical_keycode:
		KEY_SPACE: ball.jump()
		KEY_B: _on_action(&"wave")
		KEY_R: ball.respawn()
		KEY_TAB: hud.toggle_panels()
		KEY_P: run_benchmark()
		KEY_H: hud.set_all_visible(not hud.visible)
		KEY_Q: next_style(-1)
		KEY_E: next_style(1)
		KEY_1: set_quality(0)
		KEY_2: set_quality(1)
		KEY_3: set_quality(2)
		KEY_4: set_quality(3)


## 依次测试 4 档画质的真实帧时间（临时关闭垂直同步、固定镜头），结果显示在屏幕上并打印到输出面板。
func run_benchmark() -> void:
	if _testing:
		return
	_testing = true
	_test_id += 1
	var id := _test_id
	var before := field.quality
	var adapt := field.adaptive
	field.adaptive = false    # 自适应会在慢机器上自动降 LOD，测试时关掉才能反映真实开销
	camera.set_process(false)
	_vsync = DisplayServer.window_get_vsync_mode()
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	var vp := get_viewport().get_viewport_rid()
	var px := Vector2(get_window().size) * get_viewport().scaling_3d_scale
	var lines: PackedStringArray = ["性能测试　%s　%d×%d" % [RenderingServer.get_video_adapter_name(), px.x, px.y], ""]
	var names: PackedStringArray = ["低　", "中　", "高　", "极致"]
	for q in 4:
		hud.notify_text("正在测试 %s …" % names[q])
		set_quality(q)
		await field.rebuilt
		await get_tree().create_timer(0.8).timeout
		var frames := 0
		var gpu := 0.0
		var start := Time.get_ticks_usec()
		while Time.get_ticks_usec() - start < 1500000:
			await get_tree().process_frame
			gpu += RenderingServer.viewport_get_measured_render_time_gpu(vp)
			frames += 1
		var ms := (Time.get_ticks_usec() - start) / 1000.0 / frames
		lines.append("%s　%.0f FPS　帧 %.2f ms　GPU %.2f ms　%s 根草　%s 三角形" % [names[q], 1000.0 / ms, ms, gpu / frames,
				_big(field.get_statistics().blades), _big(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME))])
	DisplayServer.window_set_vsync_mode(_vsync)
	camera.set_process(true)
	field.adaptive = adapt
	set_quality(before)
	_testing = false
	print("\n".join(lines))
	lines.append("")
	lines.append("再按一次 P 可重新测试")
	hud.notify_text("\n".join(lines))
	await get_tree().create_timer(12.0).timeout
	if id == _test_id:
		hud.notify_text("")


func _throw_ball(at: Vector2) -> void:
	var from := camera.project_ray_origin(at)
	var dir := camera.project_ray_normal(at)
	var body: RigidBody3D
	if _thrown.size() >= MAX_THROWN:
		body = _thrown.pop_front()
	else:
		body = _make_ball()
	_thrown.append(body)
	var start := from + dir * 0.6
	var velocity := dir * 8.0 + Vector3.UP * 1.4
	var hit := get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(from, from + dir * 60.0))
	if hit:
		# 抛物线：正好落在点击的位置
		var to: Vector3 = hit.position - start
		var time := clampf(to.length() / 6.5, 0.4, 1.0)
		velocity = to / time + Vector3.UP * GRAVITY * 0.5 * time
	body.global_position = start
	body.linear_velocity = velocity
	body.angular_velocity = Vector3.ZERO
	body.linear_damp = 0.0
	body.reset_physics_interpolation()


func _make_ball() -> RigidBody3D:
	var r := randf_range(0.09, 0.17)
	var body := RigidBody3D.new()
	body.mass = 1.2
	body.linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	body.angular_damp = 1.6
	body.continuous_cd = true
	body.contact_monitor = true
	body.max_contacts_reported = 1
	body.body_entered.connect(func(_other: Node) -> void: body.linear_damp = GRASS_DRAG)
	var shape := CollisionShape3D.new()
	var sphere := SphereShape3D.new()
	sphere.radius = r
	shape.shape = sphere
	body.add_child(shape)
	var mesh := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = r
	sm.height = r * 2.0
	sm.radial_segments = 32
	sm.rings = 16
	mesh.mesh = sm
	var color := Color.from_hsv(fposmod(randf_range(-0.03, 0.08), 1.0), randf_range(0.55, 0.8), randf_range(0.75, 0.95))
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.38
	mesh.material_override = mat
	mesh.name = "Mesh"
	body.add_child(mesh)
	_add_prop(body, color, color, color)
	body.add_child(GrassInteractor3D.new())
	add_child(body)
	return body


func _process(delta: float) -> void:
	_frame_ms = lerpf(_frame_ms, delta * 1000.0, 0.06)
	for b in _thrown:
		if b.global_position.y < -8.0:
			b.sleeping = true
			b.global_position.y = -8.0
	_stat_time -= delta
	if _stat_time > 0.0 or not hud.visible:
		return
	_stat_time = 0.25
	var vp := get_viewport().get_viewport_rid()
	var gpu := RenderingServer.viewport_get_measured_render_time_gpu(vp)
	var cpu := RenderingServer.viewport_get_measured_render_time_cpu(vp) + RenderingServer.get_frame_setup_time_cpu()
	var s := field.get_statistics()
	hud.set_stats("%d FPS" % roundi(1000.0 / maxf(_frame_ms, 0.01)),
			"GPU %.2f ms · CPU %.2f ms\n草叶 %s 根 · 绘制调用 %d\n三角形 %s · LOD %d%% · 压草模拟 %s" % [
				gpu, cpu, _big(s.blades),
				RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME),
				_big(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)),
				roundi(s.lod_scale * 100.0), "运行中" if s.simulating else "休眠"])


func _big(n: int) -> String:
	return "%.1f 万" % (n / 10000.0) if n >= 10000 else str(n)
