// 草叶着色器 · 低多边形
// 所有代码都在 grass_blade_core.gdshaderinc，这里只选择编译哪一种
shader_type spatial;
render_mode cull_disabled, skip_vertex_transform;
#define LOOK_LOW_POLY
#include "grass_blade_core.gdshaderinc"
