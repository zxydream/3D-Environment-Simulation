shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled;

#define RIVER_LEVEL 1
#define RIVER_TOON
#include "river_surface_core.gdshaderinc"
