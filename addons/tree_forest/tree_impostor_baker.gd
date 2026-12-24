@tool
extends RefCounted
## 给远景面片拍照：把一棵树从 6×6 个方向各拍一张，拼进一张贴图。
## 所有方向一次渲染完成（画面里同时摆 36 棵转到不同角度的树），载入时只花几帧。

const FRAMES := 6
const SHADER := preload("shaders/tree_shot.gdshader")


## 与着色器里的 frame_direction() 相同。
static func frame_direction(x: int, y: int) -> Vector3:
	var e := Vector2(x, y) / (FRAMES - 1.0) * 2.0 - Vector2.ONE
	var p := Vector2(e.x + e.y, e.x - e.y) * 0.5
	return Vector3(p.x, 1.0 - absf(p.x) - absf(p.y), p.y).normalized()


## meshes 是各个变体的网格。params 是拍照着色器的参数。返回 [深浅遮蔽, 法线] 两个贴图数组；场景中途退出时返回空数组。
static func bake(host: Node, meshes: Array[ArrayMesh], params: Dictionary, frame_px: int, radius: float, center_y: float) -> Array[Texture2DArray]:
	var shots: Array[SubViewport] = []
	var px := frame_px * FRAMES
	for mesh in meshes:
		for pass_id in 2:
			var view := _stage(mesh, params, px * 2, radius, center_y, pass_id == 1)
			host.add_child(view, false, Node.INTERNAL_MODE_BACK)
			shots.append(view)
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var layers: Array[Array] = [[], []]
	for i in shots.size():
		if not is_instance_valid(shots[i]):
			return []
		var image := shots[i].get_texture().get_image()
		shots[i].queue_free()
		if image == null or image.is_empty():
			return []
		# 拍照时背景是 0，缩小求平均后正好是预乘的颜色和覆盖率：树叶再细，远处也不会变稀或发黑
		image.convert(Image.FORMAT_RGBA8)
		image.shrink_x2()
		if i % 2 == 1:
			image.convert(Image.FORMAT_RG8)
		image.generate_mipmaps()
		layers[i % 2].append(image)
	var out: Array[Texture2DArray] = []
	for list in layers:
		var images: Array[Image] = []
		images.assign(list)
		var tex := Texture2DArray.new()
		if tex.create_from_images(images) != OK:
			return []
		out.append(tex)
	return out


static func _stage(mesh: ArrayMesh, params: Dictionary, px: int, radius: float, center_y: float, normals: bool) -> SubViewport:
	var view := SubViewport.new()
	view.size = Vector2i(px, px)
	view.own_world_3d = true
	view.transparent_bg = true
	view.msaa_3d = Viewport.MSAA_DISABLED
	view.use_debanding = false
	view.positional_shadow_atlas_size = 0
	view.render_target_update_mode = SubViewport.UPDATE_ONCE
	var side := radius * 2.0
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = side * FRAMES
	cam.near = 0.1
	cam.far = side * 2.0 + 1.0
	cam.position = Vector3(0.0, 0.0, side)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color.BLACK
	env.ambient_light_source = Environment.AMBIENT_SOURCE_DISABLED
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	cam.environment = env
	view.add_child(cam)
	cam.current = true
	var materials: Array[ShaderMaterial] = []
	for s in mesh.get_surface_count():
		var m := ShaderMaterial.new()
		m.shader = SHADER
		for key: StringName in params:
			m.set_shader_parameter(key, params[key])
		m.set_shader_parameter(&"is_leaf", s == 1)
		m.set_shader_parameter(&"write_normal", normals)
		materials.append(m)
	for y in FRAMES:
		for x in FRAMES:
			var d := frame_direction(x, y)
			var right := Vector3.UP.cross(d).normalized()
			# 把这个方向转到正对镜头
			var turn := Basis(right, d.cross(right), d).transposed()
			var tree := MeshInstance3D.new()
			tree.mesh = mesh
			var cell := Vector3((x + 0.5) * side - side * FRAMES * 0.5, side * FRAMES * 0.5 - (y + 0.5) * side, 0.0)
			tree.transform = Transform3D(turn, cell - turn * Vector3(0.0, center_y, 0.0))
			for s in materials.size():
				tree.set_surface_override_material(s, materials[s])
			view.add_child(tree)
	return view
