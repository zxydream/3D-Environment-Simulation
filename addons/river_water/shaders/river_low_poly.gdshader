shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled;

#define RIVER_LEVEL 0
#define RIVER_LOW_POLY
#include "river_surface_core.gdshaderinc"
