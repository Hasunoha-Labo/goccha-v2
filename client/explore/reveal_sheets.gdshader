// reveal_plant.gdshader for a plant with leaves of one sheet, which is seen from both sides. A shader of its own, as such
// a thing casts its shadow with both sides and every other with its front alone.
shader_type spatial;
render_mode cull_disabled;
#define OWN_LOOK
#include "res://explore/reveal.gdshaderinc"
