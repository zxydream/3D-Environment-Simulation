@tool
extends RefCounted
## 镜头周围的地面高度图：雨雪落到地面、屋顶、桥面就消失，屋檐下不会下雨，水花也溅在正确的高度。
## 每个物理帧只发少量射线，镜头走到哪里补到哪里；格子按世界坐标循环使用，走动时不需要整张重来。

const N := 48                    # 每边格数
const CELL := 0.6                # 每格几米
const SCAN := 160                # 每帧检查几格
const RAYS := 32                 # 每帧最多几条射线
const REACH := 30.0              # 上下各探测多远

var texture: ImageTexture        # R 雨雪落到的高度，G 水面的高度（没有水的格子比地面低一米）
var window := Vector4.ZERO       # 见 precipitation.gdshaderinc
var _image: Image
var _owner := PackedVector2Array()    # 每格现在存的是世界上的哪一格
var _next := 0
var _base := 0.0
var _query := PhysicsRayQueryParameters3D.new()
var _dirty := false


func _init() -> void:
	_image = Image.create_empty(N, N, false, Image.FORMAT_RGH)
	texture = ImageTexture.create_from_image(_image)
	_owner.resize(N * N)
	reset(0.0)


func reset(base: float) -> void:
	_base = base
	_owner.fill(Vector2(INF, INF))
	_image.fill(Color(-1000.0, -1000.0, 0.0))
	_dirty = true


## 在物理帧里调用。waters 是能回答 get_surface_height_at() 的水面（例如 River3D）。
## all = true 时一次补完，不分摊：读档后镜头突然到了别处，不能让屋里先下一秒钟的雨。
func update(space: PhysicsDirectSpaceState3D, at: Vector3, mask: int, waters: Array[Node], all := false) -> void:
	if absf(at.y - _base) > 60.0:
		reset(at.y)
	_query.collision_mask = mask
	var home := Vector2(floorf(at.x / CELL), floorf(at.z / CELL)) - Vector2(N, N) * 0.5
	var rays := 0
	for i in N * N if all else SCAN:
		var k := _next
		_next = (_next + 1) % (N * N)
		var tx := k % N
		@warning_ignore("integer_division")
		var ty := k / N
		var cell := Vector2(home.x + fposmod(tx - home.x, N), home.y + fposmod(ty - home.y, N))
		var stale := _owner[k] != cell
		if not stale and (all or i % 20 != 0):    # 已经测过的也偶尔复查，照顾会动的平台
			continue
		_owner[k] = cell
		var x := (cell.x + 0.5) * CELL
		var z := (cell.y + 0.5) * CELL
		_query.from = Vector3(x, at.y + REACH, z)
		_query.to = Vector3(x, at.y - REACH, z)
		var hit := space.intersect_ray(_query)
		var y: float = hit.position.y if hit else -1000.0 + _base
		var water := surface_at(waters, Vector3(x, at.y, z))
		_image.set_pixel(tx, ty, Color(maxf(maxf(y, water) - _base, -1000.0), maxf(maxf(y - 1.0, water) - _base, -1000.0), 0.0))
		_dirty = true
		rays += 1
		if rays >= RAYS and not all:
			break
	if _dirty:
		_dirty = false
		texture.update(_image)
	window = Vector4(1.0 / (N * CELL), _base, 1.0, 0.0)


## 这一点上方或下方的水面高度；没有水时是负无穷。
static func surface_at(waters: Array[Node], at: Vector3) -> float:
	var y := -INF
	for water in waters:
		if is_instance_valid(water):
			y = maxf(y, water.get_surface_height_at(at))
	return y
