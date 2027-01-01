# Fire Heat · 火与温度

点着草地和树木，看火顺着风烧过去，留下一片焦土；雪地里点一堆篝火，周围的雪慢慢化开。

- **版本**：Godot 4.7 及以上。在 4.8 上开发和测试，三种渲染器都能用
- **独立**：不需要改项目设置。没有草地、树林、天气插件时也不会报错，只是没有东西可烧、没有雪可化

## 三步放进你的项目

1. 把整个 `addons/fire_heat` 文件夹拷到目标项目的 `addons/` 下（连同 `.uid`、`.import` 文件）
2. 场景里添加一个 **HeatField3D**，`Size` 盖住会着火、会融雪的范围。编辑器里能看到范围框（要启用插件）
3. 需要篝火就再放几个 **Campfire3D**，贴着地面摆好

一个场景只放一个 HeatField3D。

## 点火

```gdscript
var heat: HeatField3D = $HeatField3D

heat.ignite(火把.global_position)            # 附近有草就点着草，有树就点着树。返回有没有点着
heat.ignite(爆炸点, 2.5)                      # 半径 2.5 米内一起点着
heat.ignite_tree(forest, forest.find_tree(位置, 3.0))    # 只点一棵树
heat.extinguish()                            # 扑灭，烧掉的不恢复
heat.restore()                               # 草木恢复原样

if heat.is_burning_at(player.global_position):    # 站在火里
	player.hurt(5.0 * delta)
var t := heat.get_temperature_at(player.global_position)    # 气温加上附近的火，℃

heat.ignited.connect(func(at: Vector3): ...)      # 每烧着一格草
heat.tree_ignited.connect(func(field, index): ...)
heat.burnt_out.connect(func(): ...)               # 火全灭了

$Campfire3D.lit = false                      # 熄灭篝火
```

**火怎么烧**

| 情况 | 结果 |
|---|---|
| 有风 | 顺风快，逆风慢 |
| 草是湿的 | 慢得多 |
| 下雨 | 雨势超过 `Rain To Douse` 就点不着，正在烧的几秒内熄灭 |
| 草被雪盖住 | 点不着。篝火化开雪以后，那一圈又能点着 |
| 河、石头、房子周围没有草 | 烧不过去 |
| 烧到树下 | 树从根部烧到树冠，叶子烧光，剩焦黑的树干。可能引燃靠得近的树，针叶树更容易着 |

草烧完就不再长出来，也不再绘制，直到调用 `restore()`。

## 融雪和化冰

点着的 Campfire3D 会让 `Heat Radius` 米内的雪在大约 `Melt Time` 秒里化开，露出湿的泥土和草，物体上的雪也会化。篝火灭了，继续下雪时会重新盖上。河流插件的冰在这个范围里也结不起来。

气温来自天气插件的 `temperature`。没有天气插件时按 18℃ 算。

## 和其它插件一起用

不需要任何设置。想让自己的东西也参与进来：

| 想做什么 | 怎么接 |
|---|---|
| 自己的热源（火把、岩浆） | 加入 `heat_source` 组，实现 `get_heat() -> Dictionary`，返回 `{position, radius, power}`，`power` 为 0 表示没有热 |
| 自己的可燃物 | 加入 `fuel_source` 组，实现 `get_fuel_at(世界坐标) -> float`（0 烧不着，1 最旺）和 `get_height_at(世界坐标) -> float` |
| 自己的着色器读热力图 | 加入 `heat_listener` 组，实现 `_on_heat(h: Dictionary)` 和 `_on_heat_time(now: float)`。写法见草地插件的 `grass_common.gdshaderinc` 里的 `heat_at` |

**存档**：有 World Save 插件时自动存取。用自己的存档系统时，HeatField3D 和 Campfire3D 各有 `save_state()` 和 `load_state(字典)`。烧过的草和树、化开的雪都会恢复，正在烧的火接着烧。读之前先等草地和树林生成好（它们的 `is_building()` 为 `false`）。

火不会自己伤害物体，也不会烧木屋。需要时用上面的 `is_burning_at` 或信号自己处理。

## 主要参数

| 参数 | 说明 |
|---|---|
| Size / Cell Size | 范围；每格多大。范围很大时把格子调大，每边最多 512 格 |
| Quality | 火焰张数、灯的数量、同时燃烧的上限 |
| Spread Speed / Wind Influence | 蔓延快慢；受风影响多少 |
| Burn Trees / Tree Spread | 树会不会着；引燃旁边的树的可能性 |
| Rain To Douse | 多大的雨能浇灭 |
| Melt Time | 篝火化开雪要多久 |
| Smoke / Lights / Look | 烟；火光；写实或卡通 |
| Campfire3D → Light Shadow | 火光投影。好看，但开销明显，默认关闭 |

## 性能

Apple M6，Forward+，4×MSAA，按 1080p 的像素量渲染，天气场景，草地 64×64 米，视野里同时有约 250–320 格草在烧。没有在其它设备上测过。

整帧 GPU 时间，括号里是比没有火时多出的部分：

| 画质 | 没有火 | 点一堆篝火 | 草地大火，最旺时 |
|---|---|---|---|
| 低 | 5.0 ms | 5.6 ms（0.5） | 6.2 ms（1.1） |
| 中（默认） | 6.6 ms | 7.3 ms（0.7） | 8.3 ms（1.7） |
| 高 | 10.9 ms | 11.9 ms（1.0） | 14.4 ms（3.6） |

- 没有火时，和不带这个插件相差约 0.1 ms，接近测量误差
- 中档时，近看一棵树着火多约 1.1 ms；河面封冻后比流动时略省
- Mobile 渲染器中档：没有火 4.5 ms，草地大火 5.2 ms

**怎么做到的**

- **火怎么蔓延不逐帧计算**：一格点着时，就算好相邻的格子几秒后会着，到点再处理。每帧最多处理 160 件事，多了就顺延
- **贴图里存的是“什么时候点着”**：草叶、地面、树叶在着色器里各自算出烧到了哪一步，不用每帧改贴图
- **火焰、烟、火星合成一次绘制**：远处自动减少张数，每张变宽，画面重叠的层数有上限
- **灯最多 1、2、4 盏**（低、中、高），都不投影，自动移到火最旺的地方
- **同时燃烧的草和树有上限**：快到上限时火会蔓延得慢一些，不会拖垮帧率
- **没有火的时候**：不推进时间，也不绘制。烧光的草整块不再绘制，烧过以后反而更省

## 已知限制

- 范围以节点为中心，不跟着节点旋转；运行时移动节点不会带着火一起走
- 火按平面计算，桥上和桥下算同一处
- 着了的树会一直烧到只剩树干，中途浇灭只是没有火焰，不会停在半焦的样子
- 焦土画在草地插件的地面着色器 `grass_ground.gdshader` 里。换成自己的地面材质时，草会烧掉，但地面不会变黑

## 思路参考

- Jean-François Lévesque，[Far Cry: How the Fire Burns and Spreads](https://symmetricaldatasecurity.blogspot.com/2020/12/far-cry-how-fire-burns-and-spreads.html)：分格、可燃物、风的影响、限制同时燃烧的数量
- [Grass Fire Simulation and Rendering](https://3dworldgen.blogspot.com/2017/10/grass-fire-simulation-and-rendering.html)：草地烧成焦土的表现

代码和着色器均为本项目重新实现，贴图为程序化生成，没有使用第三方素材。
