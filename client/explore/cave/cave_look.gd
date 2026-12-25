extends RefCounted
## Every tuned value of how walls and sight look below ground, in one place (#14, 30). v1 means
## goccha 97d5acbc; what is v2's own says so. The owner approved the picture they make (#118).

# --- Three levels of sight ---
## How lit a cell remembered but out of sight is, between unseen 0 and in sight 1: v1
## zone_fog_mask.gd MEMORY.
const REMEMBERED := 128.0 / 255.0
## Seconds for land to come into view, to dim once out of sight, and the wait before it dims:
## v1 zone_fog_mask.gd REVEAL_SECONDS, DIM_SECONDS, DIM_DELAY.
const REVEAL_SECONDS := 0.40
const DIM_SECONDS := 0.46
const DIM_DELAY := 0.08
## How far the edge of a level is blurred [cells], and how much of the dark lies over what is
## remembered: v1 zone_fog_3d.gd DUNGEON_BLUR, DUNGEON_MEMORY_ALPHA.
const BLUR := 1.25
const REMEMBERED_DARK := 0.56
## The dark itself: v1 zone_fog_3d.gd DUNGEON_VOID.
const DARK := Color("09080b")
## v2's own: a wall takes no dark up to this much of it, so its face towards a room stays
## readable. v1's fog lay over walls and floor alike.
const WALL_DARK_FROM := 0.3
## v2's own, approved by the owner: the share of known land about a point of the floor at which
## the dark over it is full, and at which there is none. No step of a cell shows at the edge.
const FLOOR_EDGE := Vector2(0.55, 0.98)
## v2's own: how far from land not known the dark over a wall begins to rise [cells]; it is full
## where that land begins. So no lit stone frames a black cell behind a wall.
const WALL_EDGE := 0.5
## v2's own, the owner's wish (#118): the share of its own light an opponent in sight keeps
## however dark the floor is, so that its shape reads. The prototype kept all of it.
const FOE_LIGHT := 0.7
## v2's own: points of the blurred picture along a cell, and its longest side at most.
const DARK_TEXELS := 8
const DARK_SIDE := 2048

# --- Which walls are low ---
## The view leans to a side of an axis beyond this sine: v1 zone_terrain_chunk_3d.gd
## is_wall_cut, 0.25. v2's view turns freely, so it takes a side a little later and lets it go
## a little earlier, and no wall flickers while the view is held near the change.
const SIDE_TAKEN := 0.3
const SIDE_LEFT := 0.2
## v2's own, for the same reason: how far past straight the view turns before the walls lowered
## around a body change sides. v1 zone_terrain_3d.gd _rebuild_cut_cells changed at 0.
const NEAR_SIDE_TAKEN := 0.05
## v2's own, approved by the owner (#118): a wall goes down as a body nears it, not cell by cell.
## How far towards the camera the middle of a wall lies from a body, on each axis [cells]: up to
## the first it is all the way down, from the second it stands. v1 lowered three cells from the
## body's own on (_rebuild_cut_cells): the middle of the third is never further than the first.
const NEAR_AHEAD := Vector2(2.5, 4.5)
## The same away from the camera. The middle of the body's own cell is never further than the
## first. That of a wall behind it is further than the second: half a cell and the body's radius
## of 0.32 (motion.rs BODY_RADIUS_UNITS) lie between, and past a corner of rock too little less to
## show. So the walls a body is seen against stand.
const NEAR_BEHIND := Vector2(0.5, 0.74)

# --- The walls themselves ---
## Height of a wall [m] and the share of it that stays solid when it is low: v1's wall block, and
## 0.29 as v1_look/upland.gd.
const HEIGHT := 1.08
const LOW := 0.29
## v2's own: cells along the side of the pieces the floor is built in. New land builds only the
## pieces it touches again, so they are small.
const PATCH := 8

## v2's own, how each kind of place is made (the owner's choice, #118). Where people dug, rock shows
## the marks of their picks; where nobody did, the beds it was laid down in; what people built is of
## masonry. crates/rock shapes the first two.
enum { BUILT, CUT, LAID }
## v2's own shape of masonry: the heights of a wall's rings [m], how far each stands back from an
## open side [m], and how far corners stray [m].
const LEVELS := [-0.2, 0.17, 0.2, HEIGHT - 0.13, HEIGHT - 0.1, HEIGHT]
const INSET := [0.0, 0.0, 0.07, 0.07, 0.02, 0.02]
const JAG := 0.02
## The tints lie over the pictures. v1's plain masonry is painted plum: `grey` keeps its joints and
## takes the tint's colour.
const PLACES := {
	"abandoned_mine": {"stone": CUT, "side_tint": Color("e6dccb"), "top_tint": Color("fff6e6"), "grey": false},
	"crypt": {"stone": BUILT, "side_tint": Color("f6f7e4"), "top_tint": Color("eef0dc"), "grey": false},
	"rock_cave": {"stone": LAID, "side_tint": Color("efe0c8"), "top_tint": Color("fff6e6"), "grey": false},
	"ruins": {"stone": BUILT, "side_tint": Color("fff3de"), "top_tint": Color("f4e9d6"), "grey": false},
	"watchtower": {"stone": BUILT, "side_tint": Color("b9aa97"), "top_tint": Color("c9bdab"), "grey": true},
}
## v2's own, the owner's (#257): water that stands in a channel.
const WATER := Color("232c28")
## Which pictures cover the walls of each kind of place, and how many metres one spans.
const STONES := "res://assets/stone_walls.json"
const PICTURES := "res://assets/%s/terrain/%s.png"
## Cracks over a wall about to give way, as shares of its light: tools/art/terrain/cracks.py. How
## far one runs on at most to either side of the wall it starts in [cells].
const CRACKS := "res://assets/v2/terrain/wall_cracks.png"
const CRACK_REACH := 2
## How much more light they take from rock in beds, where the ledges would else hide them.
const LAID_CRACKS := 2.5

static var _pictures := {}
static var _cracks := {}


## PLACES' entry for a kind of place with the pictures of its walls: `side_picture` and
## `top_picture`, and `side_metres` and `top_metres` that one of them spans along and up a face,
## or on top. A place nobody named is a hole in the rock.
static func walls(place: String) -> Dictionary:
	if not PLACES.has(place):
		place = "rock_cave"
	var look: Dictionary = PLACES[place].duplicate()
	var found: Dictionary = pictures()[place]
	for part: Array in [["side", "face"], ["top", "cap"]]:
		var laid: Dictionary = found[part[1]]
		look[part[0] + "_picture"] = load(PICTURES % [laid.folder, laid.picture])
		look[part[0] + "_metres"] = Vector2(laid.wide_metres, laid.high_metres)
	return look


## The walls of the first kind of place made of this `stone` (BUILT, CUT or LAID).
static func walls_of(stone: int) -> Dictionary:
	for place: String in PLACES:
		if PLACES[place].stone == stone:
			return walls(place)
	return walls("")


## The places of STONES by name.
static func pictures() -> Dictionary:
	if _pictures.is_empty():
		for place: Dictionary in _stones().places:
			_pictures[place.id] = place
	return _pictures


## What CRACKS holds: a row for each entry of `reaches`, {left_metres, right_metres}, with
## `across` cracks in it.
static func cracks() -> Dictionary:
	if _cracks.is_empty():
		_cracks = _stones().cracks
	return _cracks


static func _stones() -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string(STONES))
