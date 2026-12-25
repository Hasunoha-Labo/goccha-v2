shader_type spatial;
render_mode skip_vertex_transform, cull_disabled, specular_disabled;
// The ground in the tray, as one fixed grid of blocks. Each takes the height and colour of the cells
// it lies on from the map's layers, so nothing is built when the map moves or learns.
#include "res://explore/chart/chart_ground.gdshaderinc"

// The cell under the grid's first block.
uniform ivec2 first;
// The numbers of the ground walls below are of, and of the one there that is not laid with slabs.
uniform int walls_are = -1;
uniform int soil = -1;

varying flat ivec2 at_cell;
varying flat int kind;
varying flat float top;
varying vec3 at;
varying vec3 facing;
// Whether a side is a step between two blocks of the land, not where it ends.
varying flat int within;
// How far a block's sides take the light of the slope they are a part of.
const float BLENDS = 0.8;
// Over how many cells each way the slope is taken.
const float SLOPE = 5.0;
// The light makes slopes so many times steeper than they lie.
const float STEEP = 1.7;

const vec3 EARTH = vec3(0.604, 0.439, 0.286);
const vec3 STONE = vec3(0.580, 0.549, 0.502);
const vec3 CAP = vec3(0.835, 0.780, 0.680);
const vec3 COURSE = vec3(0.514, 0.482, 0.439);
const vec3 FOAM = vec3(0.624, 0.827, 0.902);

bool rock(ivec2 cell) {
	return inside(cell) && seen(cell) && byte_at(ground, cell) == walls_are;
}

// A flight of steps is put in by chart_model.gd.
bool laid(ivec2 cell) {
	return whole(cell) && !(below && byte_at(known, cell) == OPENING);
}

// Water before a way before the rest, so that neither breaks up where a block covers several cells.
int stands_out(ivec2 cell) {
	int most = ground_at(cell);
	for (int i = 1; i < stride * stride; i++) {
		int other = ground_at(cell + ivec2(i % stride, i / stride));
		int look = looks[other];
		if (look == WATER || look == WAY && looks[most] != WATER) {
			most = other;
		}
	}
	return most;
}

float height_of(ivec2 cell, int with) {
	if (below) {
		if (!rock(cell)) {
			return bed;
		}
		// A wall in front of a flight of steps would hide it, and one beside the hero's piece its foot.
		bool hides = inside(cell - ivec2(0, 1)) && byte_at(known, cell - ivec2(0, 1)) == OPENING;
		float stands = hides ? 0.0 : smoothstep(0.55, 0.9, distance((vec2(cell) + 0.5 - middle) * size, hero) / clearing);
		return mix(bed, wall, mix(0.12, 1.0, stands));
	}
	float high = height_at(cell);
	return looks[with] == WATER ? max(high - 1.1 * sqrt(size), deep + 0.3) : high;
}

void vertex() {
	ivec2 block = ivec2(round(MODEL_MATRIX[3].xz)) + ivec2(round(UV));
	at_cell = first + block * stride;
	vec2 low = (vec2(at_cell) - middle) * size;
	vec2 high = low + float(stride) * size;
	vec2 from = clamp(low, room.xy, room.zw);
	vec2 to = clamp(high, room.xy, room.zw);
	facing = NORMAL;
	within = 0;
	vec3 place = vec3(0.0, deep - 2.0, 0.0);
	if (all(greaterThan(to - from, vec2(0.001))) && laid(at_cell)) {
		kind = stands_out(at_cell);
		top = height_of(at_cell, kind);
		float y = top;
		bool drawn = true;
		if (NORMAL.y < 0.5) {
			ivec2 towards = ivec2(round(NORMAL.xz));
			ivec2 other = at_cell + towards * stride;
			bool cut = NORMAL.x > 0.5 && high.x >= room.z || NORMAL.x < -0.5 && low.x <= room.x || NORMAL.z > 0.5 && high.y >= room.w;
			float foot = deep;
			if (!cut && laid(other)) {
				foot = height_of(other, stands_out(other));
				within = 1;
			}
			drawn = foot < top - 0.001;
			y = VERTEX.y > 0.5 ? top : foot;
		}
		if (drawn) {
			place = vec3(mix(from.x, to.x, VERTEX.x), y, mix(from.y, to.y, VERTEX.z));
		}
	}
	at = place;
	// A single block's step throws no shade on the next one, which would draw a dark line along every height.
	if (IN_SHADOW_PASS && !below) {
		place.y -= tread;
	}
	VERTEX = (VIEW_MATRIX * vec4(place, 1.0)).xyz;
	vec3 lit = NORMAL;
	if (!below && looks[kind] != WATER) {
		vec2 spot = vec2(at_cell) + 0.5 * float(stride);
		vec2 climb = vec2(relief_at(spot + vec2(SLOPE, 0.0)) - relief_at(spot - vec2(SLOPE, 0.0)), relief_at(spot + vec2(0.0, SLOPE)) - relief_at(spot - vec2(0.0, SLOPE)));
		climb *= STEEP * rise / (2.0 * SLOPE * size);
		vec3 slope = normalize(vec3(-climb.x, 1.0, -climb.y));
		lit = NORMAL.y > 0.5 ? slope : within == 1 ? normalize(mix(NORMAL, slope, BLENDS)) : NORMAL;
	}
	NORMAL = (VIEW_MATRIX * vec4(lit, 0.0)).xyz;
}

float patches(vec2 p) {
	vec2 whole_part = floor(p);
	vec2 f = smoothstep(0.0, 1.0, p - whole_part);
	ivec2 i = ivec2(whole_part);
	return mix(mix(chance(i), chance(i + ivec2(1, 0)), f.x), mix(chance(i + ivec2(0, 1)), chance(i + 1), f.x), f.y);
}

vec3 land(vec2 spot, ivec2 cell, ivec2 dot_at, float luck) {
	vec3 colour = colours[kind];
	int look = looks[kind];
	bool here = seen(cell);
	float thin = paint_at(spot);
	float paint = here ? 1.0 : 0.0;
	if (look == MEADOW) {
		colour = mix(colour, vec3(0.565, 0.635, 0.300), 0.55 * patches(spot / 17.0)) * (1.0 - 0.08 * luck);
		paint = clamp(thin * 0.80 + (here ? 0.20 : 0.0) + (luck - 0.5) * 0.06, 0.0, 1.0);
		// Grass and flowers were seen only by whoever was there.
		float tuft = chance(cell * 3 + 7);
		if (here && tuft > 0.92 && dot_at.x == 1 && dot_at.y == 1) {
			colour = tuft > 0.975 ? vec3(0.87, 0.83, 0.40) : colour * 0.80;
		}
	} else {
		colour *= 1.0 - 0.10 * luck;
		if (look == WATER) {
			paint = here ? 1.0 : 0.62;
			for (int i = 0; i < 4; i++) {
				ivec2 by = cell + ivec2(i == 0 ? 1 : i == 1 ? -1 : 0, i == 2 ? 1 : i == 3 ? -1 : 0);
				if (told(by) && looks[ground_at(by)] != WATER) {
					colour = mix(colour, FOAM, 0.24);
				}
			}
		}
	}
	// High land is a little lighter, so that a hill is seen for one from above.
	float high = look == WATER ? 0.0 : clamp(top / rise * 0.035, -0.14, 0.16);
	return mix(bare(colour), colour, paint) * (1.0 + high);
}

vec3 floor_below(vec2 spot, ivec2 cell, float luck) {
	ivec2 dots = ivec2(floor(spot * 6.0));
	float grit = chance(dots);
	if (rock(cell)) {
		vec2 in_cell = fract(spot);
		bool rim = in_cell.x < 0.17 && !rock(cell + ivec2(-1, 0)) || in_cell.x > 0.83 && !rock(cell + ivec2(1, 0))
				|| in_cell.y < 0.17 && !rock(cell + ivec2(0, -1)) || in_cell.y > 0.83 && !rock(cell + ivec2(0, 1));
		return rim ? COURSE * 1.12 : CAP * (1.0 - 0.07 * grit);
	}
	vec3 colour = colours[kind];
	if (kind != soil) {
		int row = int(floor(float(dots.y) / 3.0));
		int along = dots.x + (row & 1) * 3;
		int slab = int(floor(float(along) / 6.0));
		colour *= 1.0 - 0.16 * chance(ivec2(slab * 7, row * 3)) - 0.05 * grit;
		bool joint = dots.y - row * 3 == 0 || along - slab * 6 == 0;
		return joint ? colour * 0.80 : colour;
	}
	return colour * (1.0 - 0.14 * grit - 0.06 * luck);
}

void fragment() {
	vec2 spot = at.xz / size + middle;
	ivec2 cell = clamp(ivec2(floor(spot)), at_cell, at_cell + stride - 1);
	ivec2 dot_at = ivec2(clamp(floor((spot - vec2(cell)) * 3.0), 0.0, 2.0));
	float luck = chance(cell);
	vec3 colour;
	if (facing.y > 0.5) {
		colour = below ? floor_below(spot, cell, luck) : land(spot, cell, dot_at, luck);
	} else {
		float under = top - at.y;
		float along = facing.x != 0.0 ? at.z : at.x;
		if (below) {
			float course = floor(under / 1.1);
			float block = floor(along / 2.2 + mod(course, 2.0) * 0.5);
			bool joint = fract(under / 1.1) < 0.14 || fract(along / 2.2 + mod(course, 2.0) * 0.5) < 0.08;
			colour = COURSE * (joint ? 0.78 : 1.0 - 0.18 * chance(ivec2(int(block), int(course) + 40)));
		} else {
			vec2 edge = (vec2(at_cell) + 0.5);
			float thin = seen(at_cell) ? 1.0 : paint_at(edge) * 0.8;
			bool grown = under < (within == 1 ? 1.5 * tread : 0.7);
			colour = grown ? land(edge, at_cell, ivec2(0), luck) * (within == 1 ? 0.96 : 0.9) : at.y > deep + 3.2 ? EARTH * (1.0 - 0.12 * luck) : STONE * (0.86 - 0.12 * chance(at_cell / 3));
			colour = grown ? colour : mix(bare(colour), colour, thin);
		}
	}
	ALBEDO = lit_as(colour, OUTPUT_IS_SRGB);
	ROUGHNESS = 1.0;
}
