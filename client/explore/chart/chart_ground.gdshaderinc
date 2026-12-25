// The land of chart_land.gd as it lies in the tray of chart_tray.gd, for everything that stands in
// it. What is not on the map has no height, no colour and no edge here.

uniform sampler2D ground : filter_nearest, repeat_disable;
uniform sampler2D natural : filter_nearest, repeat_disable;
uniform sampler2D known : filter_nearest, repeat_disable;
uniform sampler2D near : filter_nearest, repeat_disable;
// How much of every square of SQUARE cells was seen.
uniform sampler2D share : filter_linear, repeat_disable;
// The sum of the heights told of in every square of HILL cells, and of how many.
uniform sampler2D relief : filter_linear, repeat_disable;
// By the number the world gives a ground: how it is drawn, its colour, and the ground it is drawn as
// where it was not seen. And the number of a tree.
uniform int looks[16];
uniform vec3 colours[16];
uniform int from_afar[16];
uniform int tree;
uniform bool below;

// The cell in the middle of the tray, and the size of a cell in it.
uniform vec2 middle;
uniform float size = 1.0;
// How many cells a block of the ground covers each way.
uniform int stride = 1;
// How far one step of the land's height rises in the tray, and the height that lies level with its rim.
uniform float rise = 1.0;
uniform float level = 0.0;
// How high a block of the ground is: all land lies on whole ones.
uniform float tread = 1.0;
// The height that is seen at the top of the picture: x times the z of a place, and y.
uniform vec2 ceiling = vec2(0.0, 1e6);
// The inside of the tray, from its north-west corner to its south-east one, and its floor.
uniform vec4 room;
uniform float deep = -7.0;
// The floor of a floor below ground, and the top of its cut walls.
uniform float bed = -1.0;
uniform float wall = 2.0;
// The hero's piece, and how far round it whatever stands is kept low.
uniform vec2 hero = vec2(1e6);
uniform float clearing = 6.0;

const int WAY = 1;
const int WATER = 2;
const int MEADOW = 3;
const int BARE = 4;
const int OPENING = 9;
const float SQUARE = 16.0;
const float HILL = 8.0;
const float LOW = 0.3;

int byte_at(sampler2D layer, ivec2 cell) {
	return int(texelFetch(layer, cell, 0).r * 255.0 + 0.5);
}

bool inside(ivec2 cell) {
	return all(greaterThanEqual(cell, ivec2(0))) && all(lessThan(cell, textureSize(ground, 0)));
}

bool seen(ivec2 cell) {
	return byte_at(known, cell) != 0;
}

// The ground a cell is drawn with: an unseen one never tells more than that.
int ground_at(ivec2 cell) {
	int kind = byte_at(ground, cell);
	return seen(cell) ? kind : from_afar[kind];
}

bool told(ivec2 cell) {
	return inside(cell) && (seen(cell) || byte_at(near, cell) != 0) && looks[ground_at(cell)] != BARE;
}

// Whether all of the block that begins at a cell is on the map.
bool whole(ivec2 cell) {
	for (int i = 0; i < stride * stride; i++) {
		if (!told(cell + ivec2(i % stride, i / stride))) {
			return false;
		}
	}
	return true;
}

float chance(ivec2 cell) {
	uint h = uint(cell.x) * 374761393u + uint(cell.y) * 668265263u;
	h = (h ^ (h >> 13u)) * 1274126177u;
	return float((h ^ (h >> 16u)) & 1023u) / 1023.0;
}

// A layer kept by squares of cells, evened out over the squares around a point.
vec2 evened(sampler2D layer, vec2 cell, float square) {
	vec2 at = cell / square - 0.5;
	vec2 whole_part = floor(at);
	vec2 f = at - whole_part;
	vec2 w0 = (1.0 - f) * (1.0 - f) * (1.0 - f) / 6.0;
	vec2 w1 = (4.0 - 6.0 * f * f + 3.0 * f * f * f) / 6.0;
	vec2 w3 = f * f * f / 6.0;
	vec2 w2 = 1.0 - w0 - w1 - w3;
	vec2 g0 = w0 + w1;
	vec2 g1 = w2 + w3;
	vec2 wide = vec2(textureSize(layer, 0));
	vec2 a = (whole_part - 0.5 + w1 / g0) / wide;
	vec2 b = (whole_part + 1.5 + w3 / g1) / wide;
	return (textureLod(layer, a, 0.0).rg * g0.x + textureLod(layer, vec2(b.x, a.y), 0.0).rg * g1.x) * g0.y
			+ (textureLod(layer, vec2(a.x, b.y), 0.0).rg * g0.x + textureLod(layer, b, 0.0).rg * g1.x) * g1.y;
}

// The land's height at a point, of land on the map alone.
float relief_at(vec2 cell) {
	vec2 sum = evened(relief, cell, HILL);
	return sum.y > 0.0 ? sum.x / sum.y : 0.0;
}

// How high the block that begins at a cell lies in the tray.
float height_at(ivec2 cell) {
	vec2 spot = vec2(cell) + 0.5 * float(stride);
	float high = (relief_at(spot) - level) * rise;
	float knee = 0.5 * (ceiling.x * (spot.y - middle.y) * size + ceiling.y);
	if (high > knee) {
		high = knee + knee * tanh((high - knee) / knee);
	}
	return max(floor(high / tread + 0.5) * tread, deep + 0.6);
}

// How strongly the ground is painted: it thins out from what was seen into the land around it.
float paint_at(vec2 cell) {
	return smoothstep(0.0, 0.46, evened(share, cell, SQUARE).x);
}

// What was only told of is the same model before it was painted.
vec3 bare(vec3 colour) {
	float grey = dot(colour, vec3(0.299, 0.587, 0.114));
	return mix(colour, vec3(0.98, 0.97, 0.86) * grey + 0.03, 0.62);
}

// The colours are as they are to be seen, which is what the light takes in one renderer and not in the other.
vec3 lit_as(vec3 c, bool seen_so) {
	return seen_so ? c : mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(0.04045, c));
}
