# Meadow Grass · 可互动草地

风浪、压草轨迹、透光光照、连续 LOD，8 种风格一键切换。不依赖外部素材，也不需要改项目设置。

- **版本**：Godot 4.7 及以上（用到 4.7 新增的 `DrawableTexture2D`）。在 4.8 上开发和测试
- **渲染器**：Forward+ 在 Apple M6 上实测。Mobile 和 Compatibility 用软件渲染验证过功能和画面，没有测帧率

## 三步迁移到你的项目

1. 把整个 `addons/meadow_grass` 文件夹拷到目标项目的 `addons/` 下（连同 `.uid`、`.import` 文件）
2. 场景里添加 **GrassField3D** 节点，设置 `Size`。地面不平时把 `Ground Mode` 设为 `Collision`，草会自动贴合下方的碰撞体
3. 在会动的物体下面添加 **GrassInteractor3D** 子节点。它自动识别父节点的碰撞体，不需要写代码

不启用插件也能用。在"项目设置 → 插件"里启用后，编辑器会多显示草地范围框和压草足印。

**让地面和草融为一体**：给地形用 `presets/ground_soil.tres` 材质，并把同一个材质填到草地的 `Ground Material`。它按世界坐标投影，不需要 UV。

**亮度和你的场景不搭**：调 `Profile → Brightness`，草和地面一起变，不用逐个改颜色。

**车辆、四足动物**：给每个轮子或每只脚各挂一个 GrassInteractor3D，自动识别只读取第一个碰撞体。

## 密度和风格

检查器里的 `Density` 和 `Style`，运行时也可以随时改：

```gdscript
grass.density = 1.5                              # 0 = 没有草，1 = 该风格的默认密度，最大 3
grass.style = GrassField3D.Style.TOON_FIELD      # 换风格：草叶形状、着色、配套地面一起变
GrassField3D.style_names()                       # 各风格的显示名称，方便做菜单

# 春回大地：3 秒内从光秃秃长满草
grass.density = 0.0
create_tween().tween_property(grass, "density", 1.0, 3.0)
```

| 风格 | 特点 |
|---|---|
| 写实 · 野草地 / 修剪草坪 / 秋日枯草 / 雏菊花海 | 透光、叶脉、草穗、枯叶 |
| 旷野卡通 | 旷野之息一类的卡通渲染：宽草叶、根暗尖亮、风吹过时成片反光 |
| 动漫手绘 | 分色阶的柔和色块，带小花 |
| 低多边形 | 稀疏的折面草叶 |
| 夜光幻境 | 草尖发光，被碰到的地方更亮，适合夜景 |

- 改密度时草会连续地长出或收回，不会整片闪一下。跨过 0.5、1、1.5、2 倍时会重建一次网格。密度为 0 时完全没有开销
- 开销参考（Apple M6，1920×1080，4×MSAA，高画质，演示场景整帧 GPU）：低多边形 1.7 ms，旷野卡通 2.6，动漫手绘 3.4，夜光幻境 3.8，野草地 4.3，枯草 4.5，花海 4.6，修剪草坪 5.3。野草地的密度从 1 倍加到 2 倍多 1.3 ms，加到 3 倍多 2.5 ms
- 选好风格后可以在 `Profile` 里继续细调，不会改动自带的预设。风格化的参数在 `Profile → 风格` 一组：色阶数、阴影颜色、风的反光、发光等
- 换风格只换草和配套地面，天空和灯光由你的场景决定。卡通和动漫风格适合明亮、少雾的光照

## 不长草的地方

- **石头、房屋**：加入 `no_grass` 组
- **道路、任意形状**：用 `Density Mask` 贴图，白长草、黑不长
- **河流**：和 River Water 插件一起用时自动避开
- **自己的节点**：加入 `grass_blocker` 组，并实现 `blocks_grass_at(世界坐标) -> bool`

## 和天气插件一起用

场景里有 Sky Weather 时不需要任何设置，草会跟着天气变：

- **风**：风向、风速、阵风跟随天气，雷暴时整片草被压弯。不会改动你的 `Wind` 资源
- **雨**：草叶被雨点打得一沉一弹，颜色变深、更有光泽；配套地面湿透、积水，水洼里有雨点涟漪
- **雪**：从零星几处开始白，逐渐连成一片，草被压低；天晴后化开
- **屋檐下、桥底下保持干燥**：`Ground Mode` 为 `Collision` 时自动识别，离地 1 米以上的碰撞体才算屋顶

不想跟随就关掉 `React To Weather`。没有天气插件也可以自己控制，没写的项按 0 算：

```gdscript
grass._on_weather({rain = 0.5, wetness = 1.0, puddles = 0.6})
grass._on_weather({snow_cover = 0.8})
```

## 四季

场景里有 Sky Weather 时跟着它的日期走：3 月起返青，晚春花最多，夏天浓绿，9 月中旬开始发黄，冬天枯黄变矮。有落叶树时，树下的地面铺着落叶，开春后被新草盖住。没有天气插件时自己给 `season`（0 初春，1 初夏，2 初秋，3 初冬）；不想变就关掉 `Follow Season`。

- 只改材质参数，不重建网格，每帧改也可以
- 颜色在你调好的配色上偏移，各种风格都适用。幅度由 Profile 的 `Season Strength` 决定，"秋日枯草"和"夜光幻境"默认是 0，四季不变
- 地面要用 `grass_ground.gdshader` 并填到 `Ground Material`，地面才会一起变，落叶也画在它上面

## 和火一起用

场景里有 Fire Heat 插件的 HeatField3D 时，草能被点燃，烧完露出焦土；篝火周围的雪会化开。焦土画在 `grass_ground.gdshader` 里，请把用它的地面材质填到 `Ground Material`。

## 常用代码

```gdscript
var grass: GrassField3D = $GrassField3D

grass.add_shockwave(global_position, 3.0, 1.0)     # 落地、爆炸、技能：位置、半径、力度
grass.clear_trails()                               # 抹平所有压痕
grass.rebuild()                                    # 改了地形后重新贴合
grass.quality = GrassField3D.Quality.LOW           # 切换画质
grass.density_mask = my_texture                    # 白长草、黑不长：道路、建筑、割草
grass.get_interaction_texture()                    # 压痕贴图，可给泥地、雪地材质复用
grass.get_blade_height()                           # 此刻草有多高（米），已经算上季节

# 3 秒内逐渐起大风
create_tween().tween_property(grass.wind, "strength", 1.2, 3.0)
```

**存档**：草地几乎没有要存的。有 World Save 插件时，读档会抹掉旧的压痕，压在草上的物体立刻压平脚下的草。烧掉的草由 Fire Heat 插件存。用自己的存档系统时，读档后调用一次 `grass.load_state({})`。

## 主要参数

**GrassField3D**

| 参数 | 说明 |
|---|---|
| Size / Edge Softness | 尺寸；边缘过渡宽度，让草自然融入周围 |
| Style / Density | 风格；密度倍率 0–3，见上文 |
| Profile | 草的全部外观参数。可另存成资源，在多个项目间复用 |
| Wind | 风场资源。多块草地共用一个，风浪就会连续吹过去 |
| Quality | 画质档位。切换时重建一次网格 |
| LOD Scale | 整体缩放 LOD 距离。运行时可随时改，不重建网格 |
| React To Weather | 跟随天气插件，见上文。场景里没有天气插件时不起作用 |
| Follow Season / Season | 跟随天气插件的日期；没有天气插件时手动给季节 |
| Adaptive / Target FPS | 自适应：GPU 吃紧时自动缩短 LOD 距离，空闲后恢复 |
| Ground Mode / Max Slope | 平地、贴合碰撞体、高度图；超过多陡的坡不长草 |
| Ground Resolution | 贴合地形的采样间距，大地形可以调大来加快载入 |
| Density Mask | 密度遮罩。地面用了配套材质时，不长草处会露出泥土 |
| Recovery Time / Bounce / Residue | 压痕恢复时间；弹起速度；弹起后残留多少 |
| Interaction Range / Follow | 草地很大时，只在相机或指定目标周围这么大范围内模拟压草 |
| Shadows | 投影：关 / 近处（推荐） / 加倍距离 |

**GrassInteractor3D**：`Shape` 形状（默认自动）、`Strength` 力度、`Margin` 额外范围、`Wake` 快速经过时带动周围草的气流范围。

正交相机、瞄准镜等窄视角会自动换算 LOD 距离，不用额外设置。

## 性能是怎么来的

- **CPU 开销很小**：整片草地只有 4 级 LOD 网格，按小块铺开，剔除和切换 LOD 都由引擎完成，脚本不逐块或逐草计算
- **没有透明贴图**：草叶是不透明几何体，避免了传统"插片草"的过度绘制
- **LOD 切换不跳变**：随距离连续变稀，同时变宽补足覆盖；低级 LOD 是高级 LOD 的均匀子集
- **便宜的投影**：近处用低密度代理投影，远处用解析遮挡代替，两者亮度已对齐
- **压草在 GPU 上算**：只是一张小贴图（"高"画质 256×256）；没有物体移动且草已恢复时自动休眠
- **不长草的分块不提交**：悬空或太陡的地方没有开销

## 性能建议

在 Apple M6、999×562、"高"画质下实测的 GPU 耗时变化：

| 选项 | 变化 | 建议 |
|---|---|---|
| 太阳 `light_angular_distance` > 0（PCSS 软阴影） | +0.9 ms | 设为 0，草地上看不出区别 |
| SSAO | +0.8 ms | 草自带遮蔽，可关 |
| 接触阴影（4.8 新增，项目设置 `rendering/lights_and_shadows/contact_shadow`） | +1.0 ms | 追求特写质感时再开 |
| 4×MSAA → 2×MSAA | −0.4 ms | 用 MSAA 而不是 TAA，TAA 下细草叶会发虚 |

- **低端设备**：`Quality` 设为 `Low` 或 `Medium`，并打开 `Adaptive`
- **大面积草地**：优先用 Forward+。只有它会自动合并相同网格。同一个 10×10 米场景（低画质）的总绘制次数：Forward+ 5 次，Mobile 和 Compatibility 约 65 次
- **大地形载入**：贴合碰撞体的采样在载入时做一次，10 米见方约 12 ms，50 米约 180 ms，100 米以上约 290 ms。把 `Ground Resolution` 调大可以缩短

## 已知限制

- 每块草地最多同时受 24 个物体影响，超出时取离镜头最近的
- 几块草地都要压痕时，各用一份 `Ground Material`，共用一份会互相覆盖
- 贴合碰撞体只在载入时采样，地形变形后要调用 `rebuild()`
- 风没有写入运动矢量，TAA 下细草叶会发虚。FSR2 同样依赖运动矢量，未实测
- Compatibility 渲染器里开阴影的光源会让所有材质整体偏亮，这是引擎的叠加方式，不只是草
- `DrawableTexture2D` 在引擎文档中仍标为实验性接口，升级 Godot 大版本后请先跑一遍演示

## 思路参考

- [Procedural Grass in 'Ghost of Tsushima'](https://gdcvault.com/play/1027214)（GDC）
- [2Retr0/GodotGrass](https://github.com/2Retr0/GodotGrass)
- hexaquo 的草地渲染系列：[几何草叶](https://hexaquo.at/pages/grass-rendering-series-part-2-full-geometry-grass-in-godot/)、[LOD 技巧](https://hexaquo.at/pages/grass-rendering-series-part-4-level-of-detail-tricks-for-infinite-plains-of-grass-in-godot/)

代码和着色器均为本项目重新实现，贴图为程序化生成，没有使用第三方素材。
