# World Save · 存档和读档

存一次，以后随时回到那一刻：日期和天气、烧到一半的草地、冻住的河、砍掉的树都和存的时候一样。本仓库的插件会自动配合，自己的节点加入一个组就能一起存。写盘在后台进行，游戏不会停下来等。

- **版本**：Godot 4.7 及以上。在 4.8 上开发和测试
- **独立**：不需要改项目设置，也不依赖其它插件，只用来存自己的节点也可以
- **渲染器**：Forward+、Mobile、Compatibility 都能用
- **开销**：不存也不读的时候没有开销。存和读各花多久见[性能](#性能)

## 三步放进你的项目

1. 把整个 `addons/world_save` 文件夹拷到目标项目的 `addons/` 下（连同 `.uid`、`.import` 文件）
2. 场景里添加一个 **WorldSave**
3. 想存的节点加入 `saveable` 组。检查器旁边的 **节点** 面板，**分组** 一栏

```gdscript
@onready var save: WorldSave = $WorldSave

save.save_game("1")          # 存到档位 1。档位的名字随便起
save.load_game("1")          # 回到档位 1
```

## 哪些东西会存下来

本仓库的插件已经自动加入，不用做任何事：

| 插件 | 存下来的 | 不存的 |
|---|---|---|
| 天空与天气 | 日期、时刻、天气（正在过渡也算）、地面的干湿和积雪、云飘到了哪里、小球和木头上积的雪 | |
| 火与温度 | 烧掉的草和树、正在烧的火（读档后接着烧）、化开的雪、篝火点没点着 | |
| 河流 | 冰结了多厚、谁冻在冰里、水流到了哪里 | 水面上的涟漪 |
| 树林 | 砍掉了哪些树 | |
| 草地 | 风浪吹到了哪里 | 草上的压痕 |
| 小生物 | | 全都不存，读档后按那时的季节、时辰和天气重新出现 |
| 环境声音 | | 全都不存，它跟着天气和火变 |

存的是**会随时间变化的状态**。画质、风格、一天有多长、音量这些是设置，不在存档里，免得读一个旧存档把玩家的画质改了。

压痕和涟漪只存在于显卡里，读回来要卡住一帧，而它们十几秒就会自己消失，所以不存。

## 存自己的东西

加入 `saveable` 组以后，什么都不写，存的是位置、转向和显示与否，刚体和角色还有速度。

有别的要存，写两个函数。写了以后位置也由你自己存：

```gdscript
extends CharacterBody3D

var health := 100
var bag := ["火把"]

func save_state() -> Dictionary:
	return {at = global_transform, health = health, bag = bag}

func load_state(from: Dictionary) -> void:
	global_transform = from.at
	health = from.health
	bag = from.get("bag", [])      # 后来才加的，旧存档里没有，给一个默认值
```

只能放数字、字符串、向量、数组、字典这些基本类型，不能放节点和资源。资源可以存它的路径。

**靠什么认出节点**：靠它在场景里的路径。改了名字、换了父节点，旧存档就对不上了。不想受影响，就在节点的元数据里加一条 `save_id`，值随便起，不重复就行。

**游戏中途生成的东西**，比如掉在地上的道具，由生成它们的那个节点来存。读档时先清掉现有的，再照着存档重新生成：

```gdscript
# 挂在“道具”节点上，它在 saveable 组里，道具都是它的子节点
func save_state() -> Dictionary:
	return {items = get_children().map(func(n: Node3D) -> Array: return [n.name, n.scene_file_path, n.transform])}

func load_state(from: Dictionary) -> void:
	for n in get_children():
		n.free()
	for one: Array in from.items:
		var n: Node3D = load(one[1]).instantiate()
		n.name = one[0]
		n.transform = one[2]
		add_child(n)
```

道具自己也有状态要存（宝箱开没开、火把还剩多少），就让它也加入 `saveable` 组。上面的代码照原来的名字生成它们，它们各自的状态会接着恢复。

**恢复起来很费时间的东西**，比如要重新生成一大片地形，可以提前分几帧做好，恢复的那一帧就不会卡。再写两个函数，WorldSave 会先调用第一个，等第二个返回 `false`，再调用 `load_state()`：

```gdscript
func prepare_state(from: Dictionary) -> void:      # 拿到的是同一份状态。分几帧慢慢做，眼前的东西先不要动
	_next = await _build_slowly(from.seed)

func is_building() -> bool:
	return _busy
```

## 常用代码

```gdscript
# 等它写完，看看存没存上。不关心的话不用 await
var error := await save.save_game("1")
if error != OK:
	print("没存上：", error_string(error))

# 自动存档：每 5 分钟一次，关窗口、手机切到后台时也存一次，写进 auto 档位
save.autosave_every = 5.0

# 做存档列表。只读每个文件的开头，不会把整个存档读进来
for one in await save.list_saves():      # 新的在前
	print(one.slot, one.time, one.note)

# 往存档里写点说明，列表里能看到
save.saving.connect(func(note: Dictionary) -> void: note.chapter = "第二章")

# 恢复好了再把画面亮起来
save.loaded.connect(func(_slot: String, _error: Error) -> void: $Fade.play(&"fade_in"))

save.has_save("1")
await save.delete_save("1")

# 检查点：只记在内存里，不写文件。同一份可以反复用
var checkpoint := save.capture()
await save.prepare(checkpoint)      # 先用十几帧把云画好，下一行就不会卡。着急的话可以省掉这一行
save.apply(checkpoint)
```

**从调用到恢复，要等十几到二十来帧**：先在后台读文件，再把那一刻的天空提前画好，然后在同一帧里全部恢复。这期间眼前的画面照常动，不想让它动就先暂停游戏，暂停着也能读。

**从主菜单读档**：菜单的场景里也放一个 WorldSave，直接 `load_game("1")`。它会先换到存档所属的场景，等草木和河面都生成好，再一次恢复。

**全游戏共用一个**：把 `world_save.gd` 加进项目设置的 **全局 → 自动加载**，名字换一个，例如 `Saves`。叫 `WorldSave` 会和类名冲突。

**已经有自己的存档系统**：不用 WorldSave 也行。上面表格里的插件都有 `save_state()` 和 `load_state()`，交出来的是普通的字典，放进你自己的存档就好。调用 `load_state()` 之前要等 `is_building()` 变成 `false`（树林、河流、草地有这个函数）。天空还有一个 `prepare_state()`，提前调用它，等 `is_building()` 变成 `false` 再恢复，那一帧就不会卡。

## 参数

| 参数 | 说明 |
|---|---|
| Folder | 存档放在哪个文件夹，默认 `user://saves` |
| Autosave Every | 每隔几分钟自动存一次，0 = 不自动存。游戏暂停时不计时 |
| Autosave Slot | 自动存档写进哪个档位 |
| Root | 节点的路径从哪里算起，空 = 当前场景的根节点。自己管理关卡、不用 `change_scene` 的项目，把它指到关卡的根节点 |

## 存档会不会坏

- 先写到临时文件，写完整了才换上去，上一份留作 `.bak`。写到一半断电，至少还有一份是好的
- 读之前核对校验值。文件坏了自动换备份，两份都坏就返回错误，眼前的世界保持原样
- 磁盘满了、文件夹不让写，`save_game()` 会返回错误，原来的存档不受影响
- 退出游戏、离开场景时，会等正在写的写完
- 存档里只有数据，没有代码。读别人发来的存档，不会执行里面的任何东西
- 读档还没完成时不能存，免得把没恢复好的世界盖到好的存档上

## 性能

Apple M6，Forward+，4×MSAA，按 1080p 的像素量渲染，关闭垂直同步，天气演示场景：草地、河、3002 棵树、火、球和浮木。没有在其它设备上测过。

**存档**：那一帧多 0.04–1.1 ms，比平时帧与帧之间的波动还小。压缩和写盘在后台，8–26 ms 以后写完。

| 存的那一刻 | 文件大小 |
|---|---|
| 夏天，什么都没发生 | 1.4 KB |
| 雪地，河结了冰 | 3 KB |
| 草地大火，约 290 格在烧 | 10–11 KB |

**读档**：从调用到恢复 18–25 帧，60 帧时约 0.3–0.4 秒。每档画质读 12 次：

| 画质 | 平时一帧 | 准备期间，平均每帧多 | 全程最长的一帧 |
|---|---|---|---|
| 中（默认） | 8–9 ms | 0.4 ms | 18 ms |
| 高 | 10–13 ms | 0.6 ms | 16 ms |

连着读 24 次，内存和显存没有增加。

**怎么做到的**

- **存的时候不复制大块数据**：火场那几个大数组只多记一个引用，之后谁先改动谁才真的复制
- **编码、压缩、写盘、校验都在单独的线程里**
- **最费时间的云图提前画好**：分 18 帧画进一张备用的贴图，恢复时直接换上。不先准备、直接 `apply()` 的话，那一帧要再多 15–20 ms
- **不从显卡读回数据**：所以压痕和涟漪不存，也没有做存档的缩略图
- **不存不读的时候**：什么都不执行，`_process` 也是关着的

## 已知限制

- 存档记着自己属于哪个场景文件。场景文件改了名字、换了位置，旧存档就找不到它了
- 动画、粒子、音乐放到了哪里不会自动存，需要的话写进自己的 `save_state()`
- `RigidBody3D` 的 `freeze` 不会自动存。冻在河里的除外，河流插件会处理
- 自动起名的节点（名字里带 `@`）每次启动都可能不一样，所以不存，会有一条警告
- 改过树林的种子、范围或密度以后读旧存档，砍掉的树按位置去找，找不到的就算了。改过火场的范围或格子大小，烧过的地方按位置对应，当时还在烧的算作烧完
- 没有线程的网页版在主线程里写盘

## 思路参考

- Godot 文档，[Saving games](https://docs.godotengine.org/en/stable/tutorials/io/saving_games.html)：用分组找出要存的节点，每个节点交出一份字典
- Evil Trout，[Tips for Saving Game Data in Godot](https://eviltrout.com/blog/2026-08-21-tips-for-saving-game-data-in-godot/)：在线程里写，写完核对大小，坏了用备份
- Bugnet，[Game Save Best Practices for Godot](https://bugnet.io/blog/game-save-best-practices-godot)：临时文件、备份、版本号

代码为本项目重新实现，没有使用第三方素材。
