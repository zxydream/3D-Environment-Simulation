@tool
@icon("icons/tree_species.svg")
class_name TreeSpecies
extends Resource
## 一个树种：树形、枝叶、颜色。网格由 TreeMeshBuilder 按这些参数生成，不需要任何模型文件。

## 树冠轮廓。
enum Crown {
	ROUND,     ## 圆形：橡树、枫树等阔叶树
	CONE,      ## 圆锥：松、杉
	COLUMN,    ## 窄长：白桦、杨树
	UMBRELLA,  ## 伞形：上宽下窄，顶部平缓
}
enum Leaf { BROAD, SMALL, OAK, NEEDLE }
enum Bark { ROUGH, BIRCH }

## 在混交林里所占的比重。
@export_range(0.0, 10.0, 0.05) var weight := 1.0: set = _set_weight
## 生成几棵不同的树，再靠旋转、大小、颜色变化避免重复。越多越占显存。
@export_range(1, 6, 1) var variants := 3: set = _set_variants
@export var shape_seed := 1: set = _set_shape_seed

@export_group("树形")
@export_range(1.0, 40.0, 0.1, "suffix:m") var height := 9.0: set = _set_height
## 每棵树高矮的差异。
@export_range(0.0, 0.6, 0.01) var size_variation := 0.22: set = _set_size_variation
@export_range(0.02, 2.0, 0.01, "suffix:m") var trunk_radius := 0.24: set = _set_trunk_radius
## 树干弯曲程度。
@export_range(0.0, 2.0, 0.01) var gnarl := 0.6: set = _set_gnarl
@export var crown := Crown.ROUND: set = _set_crown
## 树冠从多高的地方开始（占树高的比例）。
@export_range(0.0, 0.9, 0.01) var crown_start := 0.28: set = _set_crown_start
## 树冠半径（米）。
@export_range(0.2, 15.0, 0.05, "suffix:m") var crown_radius := 3.3: set = _set_crown_radius
@export_range(3, 60, 1) var branches := 17: set = _set_branches
## 树枝翘起的程度：正数向上，负数下垂。
@export_range(-1.0, 2.0, 0.01) var branch_rise := 0.75: set = _set_branch_rise
## 每根树枝分几根小枝。
@export_range(0, 12, 1) var twigs := 5: set = _set_twigs

@export_group("叶")
@export var leaf := Leaf.BROAD: set = _set_leaf
## 近处一棵树有多少簇叶子。0 = 枯树。
@export_range(0, 2000, 10) var leaf_clusters := 520: set = _set_leaf_clusters
## 每簇叶子的大小（米）。
@export_range(0.1, 4.0, 0.01, "suffix:m") var cluster_size := 0.95: set = _set_cluster_size
## 常绿树：秋天不变色，冬天不落叶。
@export var evergreen := false: set = _set_evergreen

@export_group("颜色")
@export var leaf_dark := Color(0.11, 0.175, 0.05): set = _set_leaf_dark
@export var leaf_light := Color(0.30, 0.40, 0.125): set = _set_leaf_light
@export var autumn_a := Color(0.78, 0.47, 0.10): set = _set_autumn_a
@export var autumn_b := Color(0.62, 0.17, 0.06): set = _set_autumn_b
## 春天有多少比例的树会开花：0 = 不开，1 = 每一棵都开。
@export_range(0.0, 1.0, 0.01) var blossom_ratio := 0.0: set = _set_blossom_ratio
@export var blossom_color := Color(1.0, 0.80, 0.84): set = _set_blossom_color
@export var translucency_color := Color(0.62, 0.78, 0.18): set = _set_translucency_color
@export_range(0.0, 3.0, 0.01) var translucency := 0.6: set = _set_translucency
@export var bark := Bark.ROUGH: set = _set_bark
@export var bark_dark := Color(0.17, 0.135, 0.105): set = _set_bark_dark
@export var bark_light := Color(0.47, 0.40, 0.33): set = _set_bark_light


## 影响网格的参数；其余的只更新材质。
func structure_key() -> Array:
	return [variants, shape_seed, height, trunk_radius, gnarl, crown, crown_start, crown_radius, branches, branch_rise, twigs, leaf, leaf_clusters, cluster_size, bark, evergreen]


## 冬天会不会掉光叶子。
func sheds() -> bool:
	return not evergreen and leaf_clusters > 0


func _set_weight(v: float) -> void: weight = v; emit_changed()
func _set_variants(v: int) -> void: variants = clampi(v, 1, 6); emit_changed()
func _set_shape_seed(v: int) -> void: shape_seed = v; emit_changed()
func _set_height(v: float) -> void: height = maxf(v, 0.5); emit_changed()
func _set_size_variation(v: float) -> void: size_variation = v; emit_changed()
func _set_trunk_radius(v: float) -> void: trunk_radius = v; emit_changed()
func _set_gnarl(v: float) -> void: gnarl = v; emit_changed()
func _set_crown(v: Crown) -> void: crown = v; emit_changed()
func _set_crown_start(v: float) -> void: crown_start = v; emit_changed()
func _set_crown_radius(v: float) -> void: crown_radius = v; emit_changed()
func _set_branches(v: int) -> void: branches = v; emit_changed()
func _set_branch_rise(v: float) -> void: branch_rise = v; emit_changed()
func _set_twigs(v: int) -> void: twigs = v; emit_changed()
func _set_leaf(v: Leaf) -> void: leaf = v; emit_changed()
func _set_leaf_clusters(v: int) -> void: leaf_clusters = v; emit_changed()
func _set_cluster_size(v: float) -> void: cluster_size = v; emit_changed()
func _set_evergreen(v: bool) -> void: evergreen = v; emit_changed()
func _set_leaf_dark(v: Color) -> void: leaf_dark = v; emit_changed()
func _set_leaf_light(v: Color) -> void: leaf_light = v; emit_changed()
func _set_autumn_a(v: Color) -> void: autumn_a = v; emit_changed()
func _set_autumn_b(v: Color) -> void: autumn_b = v; emit_changed()
func _set_blossom_ratio(v: float) -> void: blossom_ratio = v; emit_changed()
func _set_blossom_color(v: Color) -> void: blossom_color = v; emit_changed()
func _set_translucency_color(v: Color) -> void: translucency_color = v; emit_changed()
func _set_translucency(v: float) -> void: translucency = v; emit_changed()
func _set_bark(v: Bark) -> void: bark = v; emit_changed()
func _set_bark_dark(v: Color) -> void: bark_dark = v; emit_changed()
func _set_bark_light(v: Color) -> void: bark_light = v; emit_changed()
