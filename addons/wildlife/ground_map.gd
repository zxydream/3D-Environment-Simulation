extends RefCounted
## 镜头周围的高度图：燕子和蝙蝠贴着它飞，遇到坡、房子和树会自己拉高。
## 每 3 米测一点，分摊到很多帧；镜头走动时只补新露出来的边。没有贴地飞的动物时完全不更新。

const N := 48
const CELL := 3.0
const TILE := N * CELL               # 每隔这么远重复一次，着色器按世界坐标取余数

var texture: ImageTexture
var ready := false                   # 整张都测过了

var _host: Wildlife3D
var _tops := PackedFloat32Array()        # 地面和树冠里较高的
var _queue: Array[Vector2i] = []
var _at := Vector2i(1 << 29, 0)          # 左上角是哪一格
var _dirty := false


func _init(host: Wildlife3D) -> void:
	_host = host
	_tops.resize(N * N)
	texture = ImageTexture.create_from_image(Image.create_empty(N, N, false, Image.FORMAT_RF))


func follow(eye: Vector3) -> void:
	@warning_ignore("integer_division")
	var here := Vector2i(floori(eye.x / CELL), floori(eye.z / CELL)) - Vector2i.ONE * (N / 2)
	if here == _at:
		return
	var before := Rect2i(_at, Vector2i.ONE * N)
	_at = here
	for y in range(here.y, here.y + N):
		var x := here.x
		while x < here.x + N:
			if before.has_point(Vector2i(x, y)):
				x = before.end.x      # 这一段已经测过
				continue
			_queue.append(Vector2i(x, y))
			x += 1


## 在物理帧里调用。返回测了几点。
func look(budget: int) -> int:
	var done := 0
	while done < budget and _queue:
		var c: Vector2i = _queue.pop_back()
		if not Rect2i(_at, Vector2i.ONE * N).has_point(c):
			continue          # 排队的时候镜头已经走远了
		var i := posmod(c.y, N) * N + posmod(c.x, N)
		var x := (c.x + 0.5) * CELL
		var z := (c.y + 0.5) * CELL
		_tops[i] = maxf(_host.survey_height(x, z), _host.canopy_at(x, z))
		_dirty = true
		done += 1
	if _dirty and _queue.is_empty():
		_dirty = false
		ready = true
		texture.update(Image.create_from_data(N, N, false, Image.FORMAT_RF, _tops.to_byte_array()))
	return done


func reset() -> void:
	_at = Vector2i(1 << 29, 0)
	_queue.clear()
	ready = false

