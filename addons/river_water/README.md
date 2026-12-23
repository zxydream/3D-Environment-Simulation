# River Water · 流动的河

画一条曲线就是一条河：顺流的波纹、折射、河底光斑、岸边和石头周围的泡沫、物体激起的涟漪、漂浮。低端设备也能用，因为它不复制整屏画面，也不读取深度缓冲。

- **版本**：Godot 4.7 及以上（涟漪用到 4.7 新增的 `DrawableTexture2D`）。在 4.8 上开发和测试
- **渲染器**：Forward+、Mobile、Compatibility 都能用，画面基本一致（Compatibility 开阴影时整体偏亮，是引擎的叠加方式）
- **独立**：不依赖其它插件，不需要改项目设置。和 Meadow Grass 放在一起时，草会自动避开水面

## 三步放进你的项目

1. 把整个 `addons/river_water` 文件夹拷到目标项目的 `addons/` 下（连同 `.uid`、`.import` 文件）
2. 场景里添加 **River3D** 节点，用视图上方的曲线工具依次点出河道。水从第一个点流向最后一个点，点的高度就是水面高度
3. 选河床：
   - **Terrain**（默认）：地形已经挖好河道时用。自动向下探测水深，岸线、浅滩、露出水面的石头和桥墩都由你的地形决定
   - **Virtual**：地形是平的也行。直接铺上去，看起来就有深度，不用挖坑

不启用插件也能用。改了地形或石头后，点检查器里的"重新生成河流"。

## 风格

`Style` 选一项就换掉整套外观，之后可以在 `Look` 里细调，不会改动自带的预设。

| 风格 | 适合 |
|---|---|
| 清澈溪流 | 看得见卵石的浅溪 |
| 幽深碧水 | 林间深潭、较深的河 |
| 浑黄河水 | 泥沙多的河、雨后涨水 |
| 旷野卡通 | 旷野之息一类的卡通渲染：分层水色、流动亮纹、干脆的白边 |
| 低多边形 | 折面水面 |
| 夜光幻境 | 夜景，泡沫和涟漪发光 |

河底颜色和你的地形不搭时：换 `Look → Bed Texture`，或调 `Bed Tint`。

## 画质

| 画质 | 内容 | 贴图采样 | 增加的 GPU 时间 |
|---|---|---|---|
| Low | 波纹、折射、河底光斑、岸边倒影、泡沫、涟漪全都有。深水处不透明，岸边柔和过渡 | 6 次 | 0.2 ms；满屏都是水时 0.2 ms |
| Medium（默认） | 波纹更细腻，光斑会闪烁，能隐约看到水下的物体 | 9 次 | 0.5 ms；满屏 1.2 ms |
| High | 真实的屏幕折射和倒影，看得清水下的物体。只在 Terrain 河床下生效 | 约 15–35 次，另加屏幕拷贝 | 1.7 ms；满屏 2.3 ms |

GPU 时间在 Apple M6 上以 1920×1080、4×MSAA 实测，是演示场景有河与没有河的差值。其它设备没有测过，请在演示里按 P 实测。

卡通和低多边形只分两档：Low 深水处不透明，Medium 和 High 相同。

## 常用代码

```gdscript
var river: River3D = $River3D

river.flow_speed = 1.5                         # 流速，随时可改。0 = 静止的池塘
river.style = River3D.Style.TOON               # 换风格
river.look.clarity = 0.4                       # 变浑：水深 0.4 米就看不清河底
river.add_ripple(global_position, 0.2, 1.0)    # 激起涟漪：位置、半径、力度
river.rebuild()                                # 改了地形后重新探测

river.is_in_water(global_position)             # 是否在水面以下
river.get_depth_at(global_position)            # 水深
river.get_surface_height_at(global_position)   # 水面高度，含起伏。不在河道范围内时返回 -INF
river.get_flow_at(global_position)             # 水流速度，可以用来推动角色

river.splashed.connect(_on_splash)             # 物体砸进水里，参数是位置和下落速度：播放水声、水花

# 2 秒内涨成急流
create_tween().tween_property(river, "flow_speed", 2.5, 2.0)
```

角色在水里被冲走：

```gdscript
func _physics_process(delta):
	if river.is_in_water(global_position):
		velocity = velocity.lerp(river.get_flow_at(global_position), 2.0 * delta)
```

## 漂浮和涟漪

- **RigidBody3D 自动漂浮**：不用挂脚本。球、箱子、木头会随波起伏、放平、被水冲走
- 沉浮由 `Float Density` 决定：0.5 沉下一半，大于 1 沉底。给单个物体设元数据 `water_density` 可以单独指定
- CharacterBody3D 和 AnimatableBody3D 只产生涟漪，不受浮力
- 涟漪顺着水流走，碰到岸和石头会弹回来。没有物体入水时，模拟自动停止

## 和草地插件一起用

两个插件都在时不需要任何设置：

- 水里和岸边不长草，改了河道后草自动跟着更新。岸边留白的宽度用 `Grass Clearance` 调
- 石头上不想长草，把它加入 `no_grass` 组
- 想让岸边露出卵石滩：地面材质 `grass_ground.gdshader` 的 `second_layer` 一组参数，按顶点色混合第二层地表。做法见 `demo/river/valley.gd`

## 主要参数

| 参数 | 说明 |
|---|---|
| Width / Width Profile | 河宽；沿河道的宽窄变化 |
| Flow Speed | 流速。陡的河段自动变快、起白沫 |
| Depth | Virtual：最大水深。Terrain：向下探测多深 |
| Bank Overlap | 河面向岸里多伸出多少。岸坡平缓、水边露出缺口时调大 |
| Bed Layers / Body Layers | 探测河床、产生互动的物理层 |
| Ripple Range / Follow | 河很长时，只在镜头或指定目标附近这么长的一段里模拟涟漪 |
| Look → Clarity | 清澈度：多深就看不清河底 |
| Look → Ripple Strength / Size | 波纹强弱、大小 |
| Look → Wave Height | 水面真实起伏的高度 |
| Look → Foam / Shore Foam | 泡沫多少；岸边泡沫带宽度 |
| Look → Bank Height / Color | 岸边倒影的高度和颜色。岸上是树林就调高 |

## 性能是怎么来的

- **低档的水面代替河底，而不是叠在上面**：深水处不透明，被水盖住的地面不再着色，所以满屏都是水也几乎没有额外开销。只有岸边和石头周围一圈是半透明的，两层颜色在交界处逐像素一致
- **重活只在载入时做一次**：水深、流向、泡沫位置烘焙成一张小贴图，着色器查表即可
- **折射不靠屏幕拷贝**：低、中档由着色器按折射光线自己画河底。常见做法要先复制整屏颜色和深度，在移动端很贵
- **没有多层叠加**：波纹、折射、光斑、泡沫、倒影都在一个着色器里完成
- **河面分段**：每 8 米一段，看不到的不绘制
- **脚本开销固定**：每帧只推进几个动画参数，与河长无关

## 已知限制

- 水下没有雾效，镜头潜到水面以下时画面不完整
- 低、中档的岸边倒影是按河宽推算的，不会映出具体的物体。需要时用 High
- 低档看不到深水里的活动物体，漂浮物的水下部分会被水面盖住；中档隐约可见，但不随波纹扭动。需要看清时用 High
- 接近垂直的瀑布没有专门的效果，只会变成布满白沫的急流
- 转弯半径小于半个河宽时，那一段河面会自动收窄
- 每条河同时有 16 个物体产生涟漪，漂浮没有数量限制
- 河床只在载入时探测，地形变形后要调用 `rebuild()`
- `DrawableTexture2D` 在引擎文档中仍标为实验性接口，升级 Godot 大版本后请先跑一遍演示

## 思路参考

- [Waterways](https://github.com/Arnklit/WaterGenGodot)（Godot 3 的河流插件）：沿曲线建面、预先烘焙流向图和泡沫图

代码和着色器均为本项目重新实现，贴图为程序化生成，没有使用第三方素材。
