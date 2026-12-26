@tool
extends RefCounted
## 给远景面片拍照：把一棵树从 6×6 个方向各拍一张，拼进一张贴图。
## 所有方向一次渲染完成（画面里同时摆 36 棵转到不同角度的树），载入时只花几帧。

const FRAMES := 6
const CARD_TILT := 0.42            # 视线仰角的正弦不超过它时用裁好的八边形，与着色器里的 CARD_TILT 相同
const WEIGHT_FLOOR := 0.06         # 与着色器里的 WEIGHT_FLOOR 相同
const AT_ONCE := 4                 # 同时拍几张大图。每张要占约 50 MB 显存，拍完就释放
const SHADER := preload("shaders/tree_shot.gdshader")


## 与着色器里的 frame_direction() 相同。
static func frame_direction(x: int, y: int) -> Vector3:
	var e := Vector2(x, y) / (FRAMES - 1.0) * 2.0 - Vector2.ONE
	var p := Vector2(e.x + e.y, e.x - e.y) * 0.5
	return Vector3(p.x, 1.0 - absf(p.x) - absf(p.y), p.y).normalized()


## meshes 是各个变体的网格。params 是拍照着色器的参数。bare 表示会落叶：多拍一套光枝。
## 返回 [深浅遮蔽, 法线, 裁好的面片, 光枝]；场景中途退出时返回空数组。
static func bake(host: Node, meshes: Array[ArrayMesh], params: Dictionary, frame_px: int, radius: float, center_y: float, bare := false) -> Array[Resource]:
	var px := frame_px * FRAMES
	var passes := 3 if bare else 2
	var layers: Array[Array] = [[], [], []]
	var outlines: Array[PackedVector2Array] = []
	outlines.resize(FRAMES * FRAMES)
	for first in range(0, meshes.size() * passes, AT_ONCE):
		if not is_instance_valid(host) or not host.is_inside_tree():
			return []
		var shots: Array[SubViewport] = []
		for i in range(first, mini(first + AT_ONCE, meshes.size() * passes)):
			var view := _stage(meshes[i / passes], params, px * 2, radius, center_y, i % passes)
			host.add_child(view, false, Node.INTERNAL_MODE_BACK)
			shots.append(view)
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		for n in shots.size():
			if not is_instance_valid(shots[n]):
				return []
			var pass_id := (first + n) % passes
			var image := shots[n].get_texture().get_image()
			shots[n].queue_free()
			if image == null or image.is_empty():
				return []
			# 拍照时背景是 0，缩小求平均后正好是预乘的颜色和覆盖率：树叶再细，远处也不会变稀或发黑
			image.convert(Image.FORMAT_RGBA8)
			image.shrink_x2()
			if pass_id > 0:
				image.convert(Image.FORMAT_RG8)
			else:
				_trace(image, outlines)
			image.generate_mipmaps()
			layers[pass_id].append(image)
	var out: Array[Resource] = []
	for list in layers:
		if list.is_empty():
			out.append(null)
			continue
		var images: Array[Image] = []
		images.assign(list)
		var tex := Texture2DArray.new()
		if tex.create_from_images(images) != OK:
			return []
		out.append(tex)
	out.insert(2, _card(outlines))
	return out


## 把每张照片里树的轮廓（凸包）并进 outlines。坐标以照片中心为原点，边长为 1。
static func _trace(image: Image, outlines: Array[PackedVector2Array]) -> void:
	var small := image.duplicate() as Image
	while small.get_width() > 48 * FRAMES:       # 每张照片缩到 48 像素以内再找轮廓，足够准，也快
		small.shrink_x2()
	var px := small.get_width() / FRAMES
	var data := small.get_data()
	for frame in FRAMES * FRAMES:
		var corner := Vector2i(frame % FRAMES, frame / FRAMES) * px
		var points := outlines[frame]
		for y in px:
			var row := ((corner.y + y) * px * FRAMES + corner.x) * 4 + 3
			var a := 0
			while a < px and data[row + a * 4] < 4:
				a += 1
			if a == px:
				continue
			var b := px - 1
			while data[row + b * 4] < 4:
				b -= 1
			# 一格的四个角都算进去，轮廓只会偏大，不会切到树
			for q: Vector2 in [Vector2(a, y), Vector2(a, y + 1), Vector2(b + 1, y), Vector2(b + 1, y + 1)]:
				points.append(Vector2(q.x / px - 0.5, 0.5 - q.y / px))
		outlines[frame] = Geometry2D.convex_hull(points)


## 面片原本是正方形，四周大片透明的地方也要逐像素计算。这里按树的轮廓裁成八边形。
## 顶点位置是接近平视时的八边形，UV 是从高处或低处看时用的整个正方形。
static func _card(outlines: Array[PackedVector2Array]) -> ArrayMesh:
	var points := PackedVector2Array()
	for tilt: float in [-CARD_TILT, -0.2, 0.0, 0.14, 0.28, CARD_TILT]:
		for turn in 16:
			var around := Vector2.from_angle(TAU * turn / 16.0) * sqrt(1.0 - tilt * tilt)
			var view := Vector3(around.x, tilt, around.y)
			var right := Vector3.UP.cross(view).normalized()
			var up := view.cross(right)
			# 与着色器相同：找出这个方向会用到的三张照片
			var d := Vector3(view.x, maxf(tilt, 0.0), view.z)
			d /= absf(d.x) + d.y + absf(d.z)
			var grid := (Vector2(d.x + d.z, d.x - d.z) * 0.5 + Vector2.ONE * 0.5).clampf(0.0, 1.0) * (FRAMES - 1.0)
			var cell := grid.floor().min(Vector2.ONE * (FRAMES - 2.0))
			var f := grid - cell
			var side := Vector2.RIGHT if f.x > f.y else Vector2.DOWN
			for shot: Vector3 in [Vector3(cell.x, cell.y, 1.0 - maxf(f.x, f.y)), Vector3(cell.x + side.x, cell.y + side.y, absf(f.x - f.y)), Vector3(cell.x + 1.0, cell.y + 1.0, minf(f.x, f.y))]:
				if shot.z <= WEIGHT_FLOOR:
					continue
				var from := frame_direction(int(shot.x), int(shot.y))
				var shot_right := Vector3.UP.cross(from).normalized()
				var shot_up := from.cross(shot_right)
				for q in outlines[int(shot.y) * FRAMES + int(shot.x)]:
					var p := shot_right * q.x + shot_up * q.y
					points.append(Vector2(p.dot(right), p.dot(up)))
	var box := Rect2(-0.5, -0.5, 1.0, 1.0)
	if points.size() > 0:
		box = Rect2(points[0], Vector2.ZERO)
		for p in points:
			box = box.expand(p)
		box = box.grow(0.025).intersection(Rect2(-0.5, -0.5, 1.0, 1.0))
	# 四个斜边：在按宽高归一的坐标里各沿 45 度贴住轮廓
	var middle := box.get_center()
	var half := box.size * 0.5
	var cut: Array[float] = [0.0, 0.0, 0.0, 0.0]
	const DIAGONALS: Array[Vector2] = [Vector2(1, 1), Vector2(-1, 1), Vector2(-1, -1), Vector2(1, -1)]
	for p in points:
		var n := (p - middle) / half
		for i in 4:
			cut[i] = maxf(cut[i], n.dot(DIAGONALS[i]))
	var v := PackedVector3Array()
	var uv := PackedVector2Array()
	for i in 4:
		var s := DIAGONALS[i]
		var k := clampf(cut[i] + 0.04 - 1.0, 0.0, 1.0)
		var a := Vector2(s.x, s.y * k)
		var b := Vector2(s.x * k, s.y)
		for q: Vector2 in ([a, b] if s.x * s.y > 0.0 else [b, a]):
			v.append(Vector3(middle.x + q.x * half.x, middle.y + q.y * half.y, 0.0))
		for q: Vector2 in ([Vector2(s.x, 0.0), s] if s.x * s.y > 0.0 else [Vector2(0.0, s.y), s]):
			uv.append(q * 0.5)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = v
	arrays[Mesh.ARRAY_TEX_UV] = uv
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 7, 1, 2, 7, 2, 3, 6, 2, 6, 7, 3, 4, 6, 4, 5, 6])
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


static func _stage(mesh: ArrayMesh, params: Dictionary, px: int, radius: float, center_y: float, pass_id: int) -> SubViewport:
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
		m.set_shader_parameter(&"mode", pass_id)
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
