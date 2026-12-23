shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled;

// 低档的岸边层；深水处由 river_low_solid 来画
#define RIVER_LEVEL 0
#include "river_surface_core.gdshaderinc"
