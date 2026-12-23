shader_type spatial;
render_mode depth_draw_opaque, cull_disabled;

#define RIVER_LEVEL 1
#define RIVER_TOON
#define RIVER_SOLID
#include "river_surface_core.gdshaderinc"
