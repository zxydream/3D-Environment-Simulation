extends RefCounted
## 估算雾的颜色，让远山融进天空。Forward+ 不需要它，引擎会自己从天空取色；
## Compatibility 不支持这个功能，Mobile 取到的颜色只有一半亮（Godot 4.8），所以在处理器上用
## 与 sky_mist.gdshaderinc 相同的公式算一遍，每帧只有几十次加减乘除。

const HEIGHT: PackedFloat32Array = [-10, -7, -5, -3, -1.5, 0, 3, 8, 18, 40, 90]      # 太阳高出地平线多少度
## 对应高度时的天空亮度：地平线附近朝着太阳、侧对、背对太阳的三个方向，以及头顶。
## 由 sky_view.gdshader 算出，阳光强度为 1 时的千分之几
const AHEAD: PackedVector3Array = [Vector3(0.024, 0.012, 0.009), Vector3(0.328, 0.153, 0.127), Vector3(1.49, 0.722, 0.6), Vector3(4.9, 2.52, 1.74), Vector3(10.1, 5.88, 3.67), Vector3(17.3, 11.9, 7.04), Vector3(27.6, 27.6, 19.3), Vector3(35.8, 47.7, 47.1), Vector3(42.3, 66.7, 83.8), Vector3(45.8, 78, 112.2), Vector3(40.6, 70.8, 109.3)]
const ASIDE: PackedVector3Array = [Vector3(0, 0, 0), Vector3(0.013, 0.009, 0.021), Vector3(0.173, 0.103, 0.162), Vector3(1.32, 0.623, 0.71), Vector3(3.93, 1.97, 1.63), Vector3(8.21, 5.32, 3.87), Vector3(14.4, 14.5, 11.6), Vector3(19.8, 27.1, 29.8), Vector3(25.3, 40.9, 55.7), Vector3(33.1, 57.1, 85.9), Vector3(40.6, 70.8, 109.3)]
const BEHIND: PackedVector3Array = [Vector3(0, 0, 0), Vector3(0.006, 0.006, 0.017), Vector3(0.036, 0.037, 0.086), Vector3(0.286, 0.244, 0.469), Vector3(3.74, 1.1, 0.975), Vector3(12.6, 5.9, 3.25), Vector3(25.1, 22.6, 14.6), Vector3(34, 44.3, 43.3), Vector3(40, 62.8, 79.4), Vector3(42.2, 72.1, 104.7), Vector3(40.6, 70.8, 109.3)]
const ABOVE: PackedVector3Array = [Vector3(0, 0, 0), Vector3(0.003, 0.002, 0.009), Vector3(0.041, 0.032, 0.089), Vector3(0.287, 0.211, 0.466), Vector3(0.759, 0.611, 1.13), Vector3(1.42, 1.4, 2.41), Vector3(2.34, 3.27, 5.78), Vector3(3.15, 5.66, 11.5), Vector3(4.12, 8.44, 19.1), Vector3(5.93, 12.8, 29.9), Vector3(8.3, 18, 41.8)]


## look 是镜头朝向的水平方向；key 和 key_dir 是照在云上的光和它的方向。返回线性颜色。
static func color_at(look: Vector3, sun: Vector3, sun_light: Vector3, moon: Vector3, moon_light: Vector3, key: Vector3, key_dir: Vector3, w: WeatherPreset) -> Vector3:
	# 整片天空的云的平均值：没有云的比例、云里散射的光、云面反射的天光。按 sky_clouds.gdshader 画出来的结果拟合
	var deep := w.thickness * (w.slab.y - w.slab.x)
	var clear := exp(-1.47 * pow(w.cover, 2.3) * pow(deep, 0.28))
	var soft := (1.0 - clear) * (1.0 / (1.0 + pow(deep * w.cover / 30.0, 1.2)) + 0.35 * exp(deep * w.cover / -9.0))
	soft *= soft * (1.0 + 0.2 * smoothstep(0.6, 0.95, key_dir.y) + pow(deep / 80.0, 1.2) * smoothstep(0.35, -0.05, key_dir.y))
	var top := 0.4 * pow(1.0 - clear, 1.3)
	var cast := clampf((1.0 - clear) * 1.25 - 0.25, 0.0, 1.0)
	var above := _pick(ABOVE, sun) * sun_light + _pick(ABOVE, moon) * moon_light
	above = above.lerp(Vector3(0.94, 1.0, 1.07) * above.dot(Vector3(0.25, 0.50, 0.25)), cast * 0.85)
	key = key.lerp(Vector3(0.98, 1.0, 1.03) * key.dot(Vector3(0.30, 0.50, 0.20)), cast * 0.7)
	var around := above.lerp(_low(look, sun) * sun_light + _low(look, moon) * moon_light, 0.6 * (1.0 - cast))
	var glow := 0.0795775 * 0.51 / pow(maxf(1.49 - 1.4 * look.dot(key_dir), 1e-4), 1.5)
	return around * (clear + top * 0.9) + key * (soft * 0.085 + clear * clear * (0.012 + 0.16 * glow))


static func _low(look: Vector3, body: Vector3) -> Vector3:
	var flat := Vector2(body.x, body.z)
	var c := Vector2(look.x, look.z).normalized().dot(flat.normalized()) if flat.length_squared() > 1e-6 else 0.0
	return _pick(ASIDE, body).lerp(_pick(AHEAD if c > 0.0 else BEHIND, body), c * c)


static func _pick(table: PackedVector3Array, body: Vector3) -> Vector3:
	var h := rad_to_deg(asin(clampf(body.y, -1.0, 1.0)))
	for i in range(1, HEIGHT.size()):
		if h < HEIGHT[i]:
			return table[i - 1].lerp(table[i], clampf((h - HEIGHT[i - 1]) / (HEIGHT[i] - HEIGHT[i - 1]), 0.0, 1.0)) * 0.001
	return table[-1] * 0.001
