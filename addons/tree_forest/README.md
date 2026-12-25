# Tree Forest · 程序化树林

放一个节点、设好范围，就会长出一片树林：贴合地形，避开河道、房屋和陡坡，跟着天气刮风、淋雨、积雪，跟着季节变色、落叶。树全部由参数生成，不需要模型文件。

- **版本**：Godot 4.7 及以上。在 4.8 上开发和测试
- **独立**：不依赖其它插件，不需要改项目设置

## 三步放进你的项目

1. 把整个 `addons/tree_forest` 文件夹拷到目标项目的 `addons/` 下（连同 `.uid`、`.import` 文件）
2. 场景里添加 **TreeField3D** 节点，设置 `Size` 和 `Density`
3. 地面要有碰撞体。没有碰撞体的平地，把 `Ground Mode` 设为 `Flat`

不启用插件也能用。启用后编辑器会多显示树林范围框。

## 树种

自带六种，在 `presets/` 里：`broadleaf` 阔叶树、`oak` 橡树、`birch` 白桦、`pine` 松树、`maple` 枫树、`dead` 枯树。`Species` 留空时使用阔叶、白桦、松的混交林；自己填就按每种的 `Weight` 分配。

想要新的树：新建一个 `TreeSpecies` 资源，或者复制一份预设来改。常用的几项：

| 参数 | 说明 |
|---|---|
| Height / Trunk Radius / Gnarl | 树高、树干粗细、弯曲程度 |
| Crown / Crown Start / Crown Radius | 树冠轮廓（圆形、圆锥、窄长、伞形）、从多高开始、半径 |
| Branches / Branch Rise / Twigs | 主枝数量、上翘或下垂、每根主枝的小枝 |
| Leaf / Leaf Clusters / Cluster Size | 叶形、叶簇数量、每簇大小 |
| Variants | 生成几棵不同的树，默认 3 |
| Evergreen | 常绿：秋天不变色，冬天不落叶 |

## 常用代码

```gdscript
var forest: TreeField3D = $TreeField3D

forest.style = TreeField3D.Style.TOON        # 写实 / 旷野卡通 / 低多边形
forest.quality = TreeField3D.Quality.LOW
forest.autumn = 0.8                          # 0 夏天，1 深秋。可以每帧改
forest.leaf_amount = 0.0                     # 落光叶子
forest.rebuild()                             # 改了地形后重新撒树

# 砍树
var i := forest.find_tree(player.global_position, 3.0)
if i >= 0:
	forest.remove_tree(i)

# 一片树叶落尽的秋天
var t := create_tween()
t.tween_property(forest, "autumn", 1.0, 20.0)
t.tween_property(forest, "leaf_amount", 0.0, 20.0)
```

## 不长树的地方

- **石头、房屋**：加入 `no_grass` 组，周围 `Clearance` 米内都不长
- **道路、村庄、任意形状**：用 `Density Mask` 贴图，白长树、黑不长
- **河流**：和 River Water 插件一起用时自动避开
- **自己的节点**：加入 `grass_blocker` 组，并实现 `blocks_grass_at(世界坐标) -> bool`
- **陡坡**：超过 `Max Slope`

## 和其它插件一起用

不需要任何设置：

- **草地**：树根占的地方不长草，树荫落在草上
- **天气**：风向、风速、阵风跟随天气，树干慢摆、枝条晃动、叶子抖动；雨天叶子变深、被雨点打得一沉一沉；雪从朝上的枝叶开始积
- **火**：有 Fire Heat 插件时，树能被点燃，叶子烧光后剩焦黑的树干
- **没有天气插件**：用自己的 `Wind Direction` 和 `Wind Strength`，也可以自己调用 `forest._on_weather({wetness = 1.0, rain = 0.5, snow_cover = 0.0})`

不要把 TreeField3D 放进 `weather_surface` 组：雨雪已经写在树的着色器里了。

## 性能

Apple M6，Forward+，4×MSAA，按 1080p 的像素量渲染，天气场景，420×420 米、3002 棵树，晴天。没有在其它设备上测过。

整帧 GPU 时间，括号里是树林占的部分（有树减没有树）：

| 画质 | 河边草地 | 站在林子里 | 高处俯瞰 |
|---|---|---|---|
| 低 | 4.8 ms（1.0） | 4.6 ms（2.5） | 5.8 ms（2.6） |
| 中（默认） | 6.4 ms（1.6） | 5.3 ms（3.2） | 6.4 ms（3.3） |
| 高 | 10.8 ms（3.1） | 7.3 ms（5.2） | 8.0 ms（4.4） |

- "高处俯瞰"一列是上一版的数字，之后又做过优化，没有重测
- 以 27 米/秒穿过树林，862 帧里最慢的一帧 10 ms，没有卡顿
- Mobile 渲染器也能用，站在林子里比 Forward+ 慢（中档 9.3 ms）。Compatibility 也能用，树荫会偏黑

**怎么做到的**：只有镜头附近的树是真网格，分三级，叶簇随距离连续收放，看不到跳变；再远每棵树只有一个按轮廓裁好的八边形面片，64 米见方的一块合成一次绘制；投影用最省的网格，只画近处；全程没有半透明排序。

**还不够快时**，按效果从大到小：

1. `Quality` 降一档
2. 关掉 `Shadows`，中档站在林子里约省 0.8 ms，高档省得更多
3. `Lod Scale` 调到 0.7 左右
4. 打开 `Adaptive`，GPU 吃紧时自动缩短细节距离
5. 减小 `Density`。树的总数影响较小，镜头附近有多少棵树影响更大

## 已知限制

- 近处的网格只跟随当前相机。分屏、画中画里的另一个镜头离得远时，看不到近处的树
- 树冠不挡雨雪，也没有碰撞，只有树干有
- 秋色、天气、昼夜对远景即时生效；`Leaf Amount` 变化后，远景要等数值停下约 0.3 秒才更新
- 树的投影最远到 `Quality` 对应的距离，且不超过太阳的 `directional_shadow_max_distance`，更远处用地面暗影代替
- 几乎平视的坡面上，树影会被压成几条深色碎条。草地插件的地面着色器已经处理；换成自己的地面材质时可能会看到
- 从正上方俯视时，远景面片不如平视准确
- 风没有写入运动矢量，TAA 和 FSR2 下树叶可能发虚，建议用 MSAA
- 砍掉的树在 `rebuild()` 后会重新长出来
- 移动 TreeField3D 会重新撒树，不要逐帧移动

## 思路参考

- Ryan Brucks，[Octahedral Impostors](https://shaderbits.com/blog/octahedral-impostors)：远景面片
- Ben Golus，[Anti-aliased Alpha Test](https://bgolus.medium.com/anti-aliased-alpha-test-the-esoteric-alpha-to-coverage-8b177335ae4f)：树叶边缘

代码和着色器均为本项目重新实现，贴图为程序化生成，没有使用第三方素材。
