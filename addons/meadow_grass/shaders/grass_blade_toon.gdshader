// 草叶着色器 · 卡通（旷野卡通 / 动漫手绘 / 夜光）
// 所有代码都在 grass_blade_core.gdshaderinc，这里只选择编译哪一种
shader_type spatial;
render_mode cull_disabled, skip_vertex_transform;
#define LOOK_TOON
#include "grass_blade_core.gdshaderinc"
