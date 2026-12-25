extends SceneTree
## Character parts on the game's character, still and moving (#229). The parts of the list
## (tools/art/parts) are composed here, drawn on the protagonist's skeleton and posed by CPU
## skinning, as the GPU draws them, through standing, walking, running, the throw, an attack,
## the sway after a blow and the collapse.
##
## This file checks the composition itself and the controls. parts_<category>_test.gd moves
## every part of one category; GOCCHA_PARTS=<id>,<id> moves only those. An id that is not in
## the list fails every one of these scripts, and so does a category script that moved no part.
##
## What is asked of a part in motion: would a player see it come loose from the body, lag
## behind it, or sink into it. A cell has no motion of its own: it goes where its binding (its
## region) carries it. So a part is moved alone on the body and
##   follows: no cell of its seam may slip more than SLIP_MAX cells, in any sample. The seam is
##            every cell of the part that lies over or touches a body cell of the regions its
##            slot sits on. The bindings the body offers at a cell's place are the regions of
##            those body cells that are within NEAR of the nearest one, and, for a cell that
##            hangs off the body no higher than the list's robe height on a slot that sits on
##            the legs, the robe of its side (a skirt goes with both legs). A cell bound to one
##            of them moves as the body moves there and slips 0, so a part that is the body
##            recoloured slips 0 in every sample. Any other cell slips by how far its binding
##            carries it from where the nearest-moving of those bindings would: a sleeve cell
##            that goes with the trunk, a skirt that stays behind with the trunk. One cell is
##            the smallest step that opens a gap between a part and what it sits on.
##   through: what is seen of a part is its faces with no cell against them. A face has gone
##            into the body when its middle is within SWALLOW of the centre of a cell that
##            follows another body region. Faces of the body that do so on the bare body in
##            the same sample are the body's own joints and are not counted, so the body
##            recoloured counts 0. The share of a part's seen faces that go in may not pass
##            what plain cloth does: a shirt and a skirt one cell thick, bound by the list's
##            own rules, are measured in the same run and the larger share is the line. A
##            skirt that goes with both legs has the legs move inside it, so below that line
##            the number cannot tell a part from cloth lying on the body, and whether it is
##            seen there depends on colour and on what is under it: that is judged from film.
##            Both robe sides are one region here.
##   arms:    it may not add to the body's own count of free arm cells closer than OVERLAP to
##            the head, trunk, legs or the other arm, in any sample (the measure of
##            worn_clearance_test.gd).
## The samples are standing, walking, running, the throw, an attack, a hurt without a blow, the
## collapse, and a blow taken from SIDES_STRUCK sides, whose sway (struck_sway.gd) leans the
## body furthest and outlasts the hurt: standing on, and running on from it. One line holds in
## all of them, but for `through` of a body that runs on, where plain cloth itself goes deeper:
## those samples have their own line, measured the same way. Lying is sampled, but
## the ground is not measured: the body lies on its back, so every tail and back item is under
## it, whatever its shape.
## Not measured: a part against another part (the list keeps apart what may not be worn
## together, at rest), and stretching, which only an outfit does, as the body under it.
## A part the list holds back is moved too and must still fail what it is held for.
## Controls: the body recoloured (every cell below the head, and one cell) must count nothing
## in any sample, and a tail that stands well behind the back must pass; one sleeve cell of the
## plain shirt bound to the trunk, the plain skirt bound to the trunk, cat ears that follow
## the trunk, a shin guard that follows the other leg, a tail that stands close behind the
## back, and a skirt as wide as the hands hang must each fail.
##
## Eyes. The figure stands until its own blink clock shuts the lids of the game's face. Shut,
## the lids must stand in front of every one of LID_SAMPLES x LID_SAMPLES points of the front
## of each cell the list reserves for the eyes slot ("lids"), and each eyes part of the list
## must paint exactly those cells and be what shows there under every part of the list.
## Controls that must fail: every face cell beside the boxes, and the boxes with the lids open.

const Figure := preload("res://actor/protagonist_figure.gd")
const CharacterParts := preload("res://actor/character_parts.gd")
const PosedBody := preload("res://actor/tests/posed_body.gd")
const WornBody := preload("res://actor/worn_body.gd")
const PartsContract := preload("res://actor/parts_contract.gd")
const PartsSway := preload("res://actor/parts_sway.gd")
const ItemLook := preload("res://explore/item_look.gd")
const SkinContract := preload("res://actor/skin_contract.gd")
const StruckSway := preload("res://actor/struck_sway.gd")
const Blow := preload("res://actor/fall_blow.gd")
const Creature := preload("res://actor/creature_figure.gd")
const CombatView := preload("res://explore/combat_view.gd")
const DT := 1.0 / 60.0
## v1 wardrobe: rows from SHOULDER - 2 up join the arm to the trunk (tools/art/wear.py).
const SHOULDER := 12
const ARMS: Array[int] = [SkinContract.REGION_ARM_L, SkinContract.REGION_ARM_R]
const CAPS: Array[int] = [SkinContract.REGION_CAP_L, SkinContract.REGION_CAP_R]
const ROBES: Array[int] = [SkinContract.REGION_ROBE_L, SkinContract.REGION_ROBE_R]
## A face is swallowed when its middle is this close to the centre of a cell [cells]: inside the
## ball that fits in the cell, so inside the cell however it is turned.
const SWALLOW := 0.5
const LID_SAMPLES := 8
## A blink is due within the clock's longest interval; twice that, in frames.
const BLINK_FRAMES := 720
const SLIP_MAX := 1.0
## Body cells this much further than the nearest still offer their binding to a cell [cells].
const NEAR := 1.0
## The creature whose own blow is taken: every one of the game hits the hero as hard, and this one
## drives the body down furthest.
const STRIKER := "cave_bat"
## Sides the blow comes from, and the ticks after it that are sampled: while the world has the hero
## hurt, and after, when it stands or runs on and still sways.
const SIDES_STRUCK := 8
const SWAY_TICKS: Array[int] = [8, 11, 15, 23]
const RUN_ON_TICKS: Array[int] = [13, 16]
## The game's own pace [m/s].
const RUN_ON := 2.4
const RUNS_ON := "running on, struck"
const TPS := 64.0
## The world has a struck hero hurt for so long.
const HURT_TICKS := 10
## Frames of movement, and how many frames apart they are sampled.
const PACES := [["stand", 0.0, 30, 15], ["walk", 0.6, 90, 15], ["run", 3.0, 60, 12]]
const PHASES: Array[String] = ["windup", "strike", "recover", "hurt", "fallen"]
const PHASE_STEPS := 4
const SIDES: Array[Vector3i] = [
	Vector3i(1, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 1, 0), Vector3i(0, -1, 0), Vector3i(0, 0, 1), Vector3i(0, 0, -1),
]
const AXES: Array[Vector3i] = [
	Vector3i.ZERO, Vector3i.RIGHT, Vector3i.LEFT, Vector3i.UP, Vector3i.DOWN, Vector3i.BACK, Vector3i.FORWARD,
]

var bodies := PosedBody.new()
var _sits_on := {}
var _blow: Blow = null
var body_id := ""
var bare: Array[Dictionary] = []
## The bare body's own swallowed faces in each sample, as (cell, side) -> true.
var bare_sunk: Array[Dictionary] = []
## The share of its seen faces a part may put inside another body region: what plain cloth does,
## and what it does on a struck body that runs on.
var through_max := {false: 0.0, true: 0.0}
var moved := 0
var held := 0
var failures: Array[String] = []


## The category whose parts this script moves; "" checks the composition and the controls.
func _category() -> String:
	return ""


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	bodies.contract = PartsContract.bound(bodies.contract)
	body_id = CharacterParts.catalog().body
	var only := _asked()
	if not failures.is_empty():
		push_error("\n".join(failures))
		quit(1)
		return
	bare = _samples([body_id], "")
	var own := [0, ""]
	for sample in bare:
		if sample.through > own[0]:
			own = [sample.through, sample.label]
	print("bare body: %d cells, %d seen faces; at most %d of them go inside another body region, at %s" % [bare[0].cells, bare[0].faces, own[0], own[1]])
	_yardstick()
	if _category() == "":
		_list_and_files_agree()
		_hair_cut_off_by_headgear_is_hidden()
		_hidden_hair_gives_the_body_back()
		_a_tail_goes_with_the_hips()
		_colours_leave_the_shape()
		_the_character_stays_through_gear()
		_a_blink_covers_the_eyes()
		_the_eyes_part_is_what_shows()
		_controls()
	else:
		_move_the_category(only)
	if not failures.is_empty():
		push_error("%d part failures:\n%s" % [failures.size(), "\n".join(failures)])
		quit(1)
		return
	print("GOCCHA_TEST_OK")
	quit()


## Every row's sample figure composes here to the cells and colours the generator recorded.
func _list_and_files_agree() -> void:
	var rows := CharacterParts.rows()
	for id: String in rows:
		var sample: Dictionary = rows[id].sample
		var got := CharacterParts.sample_hash(sample.parts, {})
		if got[0] != int(sample.cells) or got[1] != sample.sha256:
			failures.append("%s: composes to %d cells %s, the list says %d %s" % [id, got[0], got[1], int(sample.cells), sample.sha256])
	# The rounds wear every part beside parts of all the other slots, in every colour choice.
	var rounds: Array = CharacterParts.catalog().rounds
	var worn := {}
	for turn: Dictionary in rounds:
		for id: String in turn.parts:
			worn[id] = true
		var got := CharacterParts.sample_hash(turn.parts, turn.colours)
		if got[0] != int(turn.cells) or got[1] != turn.sha256:
			failures.append("the round %s composes to %d cells %s, the list says %d %s" % [turn.parts, got[0], got[1], int(turn.cells), turn.sha256])
	for turn: Dictionary in rounds:
		var why := CharacterParts.refused(turn.parts)
		if why != "":
			failures.append("the round %s is one the list refuses: %s" % [turn.parts, why])
	var held := 0
	for id: String in rows:
		held += 1 if rows[id].has("held") else 0
		if worn.has(id) == rows[id].has("held"):
			failures.append("%s: %s" % [id, "is held and still in a round" if worn.has(id) else "no round of the list wears it"])
	for pair: Array in CharacterParts.catalog().apart:
		if not rows.has(pair[0]) or not rows.has(pair[1]) or CharacterParts.refused([body_id, pair[0], pair[1]]) == "":
			failures.append("the list keeps %s apart, and they are not refused" % [pair])
	print("list: %d parts compose as recorded, alone and in %d rounds; %d pairs are kept apart and %d parts held, none of them in a round" % [rows.size(), rounds.size(), (CharacterParts.catalog().apart as Array).size(), held])
	if rows.is_empty():
		failures.append("the list has no parts")


## tools/art/test_parts.py's lock over a stud: the stud hides the lock's foot and the cells
## behind it, and the rest, which would float, goes with them.
func _hair_cut_off_by_headgear_is_hidden() -> void:
	var top := 0
	for cell: Vector3i in CharacterParts.part(body_id).cells:
		top = maxi(top, cell.z)
	var foot := Vector3i(0, 0, top + 1)
	var lock := {foot: ["hair", SkinContract.REGION_HEAD]}
	for x in 5:
		lock[Vector3i(x, 0, top + 2)] = ["hair", SkinContract.REGION_HEAD]
	CharacterParts._parts["control_lock"] = {"slot": "hair", "swatches": {}, "cells": lock}
	CharacterParts._parts["control_stud"] = {"slot": "headgear", "swatches": {}, "cells": {foot: ["cloth", SkinContract.REGION_HEAD]}}
	var alone := CharacterParts.compose([body_id, "control_lock"])
	var worn := CharacterParts.compose([body_id, "control_lock", "control_stud"])
	var left := 0
	for cell: Vector3i in lock:
		if not alone.has(cell) or alone[cell][2] != "control_lock":
			failures.append("the lock alone lost %s" % cell)
		if worn.has(cell) and worn[cell][2] == "control_lock":
			left += 1
	if left != 0 or worn.get(foot, ["", 0, ""])[2] != "control_stud" or worn.size() != alone.size() - lock.size() + 1:
		failures.append("the stud left %d lock cells and %d cells in all, alone %d" % [left, worn.size(), alone.size()])
	print("hair: a lock cut off by headgear is hidden, %d cells to %d" % [alone.size(), worn.size()])


## Hair that paints the scalp, under a hat that paints the crown: the hair is hidden and the
## body shows again there, so no cell of the body is gone.
func _hidden_hair_gives_the_body_back() -> void:
	var base: Dictionary = CharacterParts.part(body_id).cells
	var top := 0
	for cell: Vector3i in base:
		top = maxi(top, cell.z)
	var shave := {}
	var crown := {}
	for cell: Vector3i in base:
		if cell.z >= top - 1:
			shave[cell] = ["hair", SkinContract.REGION_HEAD]
		if cell.z == top and base.has(cell + Vector3i(1, 0, 0)) and base.has(cell + Vector3i(-1, 0, 0)) and base.has(cell + Vector3i(0, 1, 0)) and base.has(cell + Vector3i(0, -1, 0)):
			crown[cell] = ["cloth", SkinContract.REGION_HEAD]
	CharacterParts._parts["control_shave"] = {"slot": "hair", "swatches": {}, "cells": shave}
	CharacterParts._parts["control_crown"] = {"slot": "headgear", "swatches": {}, "cells": crown}
	var worn := CharacterParts.compose([body_id, "control_shave", "control_crown"])
	var gone := 0
	var given := 0
	for cell: Vector3i in base:
		if not worn.has(cell):
			gone += 1
		elif shave.has(cell) and worn[cell][2] == body_id:
			given += 1
	if gone != 0 or given == 0 or worn.size() != base.size() or crown.is_empty():
		failures.append("shaved hair under a crown: %d body cells gone, %d given back, %d cells of %d" % [gone, given, worn.size(), base.size()])
	print("hair: %d scalp cells hidden under a crown show the body again, none is gone" % given)


## A tail is carried by the hips alone: a column of it keeps its length while the chest leans.
func _a_tail_goes_with_the_hips() -> void:
	var base: Dictionary = CharacterParts.part(body_id).cells
	var back := 0
	for cell: Vector3i in base:
		if cell.x == 0 and cell.z == 5:
			back = maxi(back, cell.y)
	var tail := {}
	for reach in range(1, 6):
		tail[Vector3i(0, back + reach, 5)] = ["hair", SkinContract.REGION_TAIL]
	for z in range(5, 12):
		tail[Vector3i(0, back + 5, z)] = ["hair", SkinContract.REGION_TAIL]
	CharacterParts._parts["control_tall_tail"] = {"slot": "tail", "swatches": {}, "cells": tail}
	var figure := _figure(CharacterParts.look([body_id, "control_tall_tail"]))
	var ends := [-1, -1, -1]
	var at := 0
	for cell: Vector3i in WornBody.cells(figure.body().drawn):
		for k in 3:
			if cell == [Vector3i(0, back + 5, 5), Vector3i(0, back + 5, 11), Vector3i(0, back, 5)][k]:
				ends[k] = at
		at += 1
	var lengths := [INF, 0.0]
	var roots := [INF, 0.0]
	var seen := [0]
	_sway(figure, func(_label: String) -> void:
		var cells := bodies.cells(figure)
		var length := (cells[ends[0]][2] as Vector3).distance_to(cells[ends[1]][2]) / PosedBody.VOXEL
		var root := (cells[ends[0]][2] as Vector3).distance_to(cells[ends[2]][2]) / PosedBody.VOXEL
		lengths.assign([minf(lengths[0], length), maxf(lengths[1], length)])
		roots.assign([minf(roots[0], root), maxf(roots[1], root)])
		seen[0] += 1)
	figure.free()
	print("tail: through %d poses of a struck body a column of 6 cells is %.2f to %.2f long and stays %.2f to %.2f from the hips" % [seen[0], lengths[0], lengths[1], roots[0], roots[1]])
	if ends.has(-1) or lengths[1] - lengths[0] > 0.01 or roots[1] - roots[0] > 0.01:
		failures.append("a tail does not go with the hips alone: its column is %.2f to %.2f cells long, %.2f to %.2f from the hips" % [lengths[0], lengths[1], roots[0], roots[1]])


## Another choice in every channel changes colours only: the same cells follow the same regions.
func _colours_leave_the_shape() -> void:
	var ids := CharacterParts.rows().keys()
	var one := {}
	for id: String in ids:
		one[CharacterParts.part(id).slot] = id
	var chosen := {}
	for channel: Dictionary in CharacterParts.catalog().channels:
		chosen[channel.channel] = channel.choices[-1].id
	var plain := CharacterParts.look(one.values())
	var coloured := CharacterParts.look(one.values(), chosen)
	var first := WornBody.cells(plain)
	var second := WornBody.cells(coloured)
	var recoloured := 0
	if first.size() != second.size():
		failures.append("colour choices changed the cell count: %d, %d" % [first.size(), second.size()])
		return
	for cell: Vector3i in first:
		if not second.has(cell) or second[cell][1] != first[cell][1]:
			failures.append("colour choices moved %s" % cell)
			return
		if WornBody.materials(coloured)[second[cell][0]] != WornBody.materials(plain)[first[cell][0]]:
			recoloured += 1
	print("colours: %d of %d cells take another colour, none moves" % [recoloured, first.size()])
	if recoloured == 0:
		failures.append("no cell took the chosen colours")


## Gear that is put on, breaks, is mended and comes off, and combat, keep the composed character, its
## colours and its lids, while the weapon looks as it is; "" brings the wanderer back.
func _the_character_stays_through_gear() -> void:
	var skin: Dictionary = CharacterParts.catalog().channels[0]
	var dark: Dictionary = skin.choices[-1]
	var ids := [body_id, "hair_bob", "eyes_open", "outfit_traveller"]
	var chosen := {"skin": dark.id, "eye": "blue", "hair": CharacterParts.catalog().channels[1].choices[-1].id}
	var key := CharacterParts.look(ids, chosen)
	var figure := _figure("")
	var rig: Node3D = figure.body()
	var wanderer: Mesh = figure.body_mesh().mesh
	rig.show_character(key)
	var colours := _surface_colours(figure.body_mesh())
	if colours != _composed_colours(ids, chosen):
		failures.append("the character is not drawn in the colours chosen for it")
	var composed: Mesh = figure.body_mesh().mesh
	var paints := _surface_paints(figure.body_mesh())
	if ItemLook.mesh("sword", "silver", true) == ItemLook.mesh("sword", "silver"):
		failures.append("a broken sword looks like a whole one")
	for look: Dictionary in [
		{"hand": "sword", "body": ""},
		{"hand": "sword", "body": "vest"},
		{"hand": "sword", "body": "vest", "hand_material": "silver", "body_material": "silver"},
		{"hand": "sword", "body": "vest", "hand_material": "silver", "body_material": "silver", "hand_broken": true},
		{"hand": "sword", "body": "vest", "hand_material": "silver", "body_material": "silver", "hand_broken": true, "body_broken": true},
		{"hand": "sword", "body": "vest", "hand_material": "silver", "body_material": "silver", "body_broken": true},
		{"hand": "sword", "body": "vest", "hand_material": "silver", "body_material": "silver"},
		{"hand": "spear", "body": "scale_armor", "hand_broken": true, "body_broken": true},
		{"hand": "spear", "body": "scale_armor", "hand_material": "mithril", "body_material": "leather"},
		{"hand": "", "body": ""},
	]:
		figure.wear(look)
		_move(figure)
		if figure.body_mesh().mesh != composed or _surface_paints(figure.body_mesh()) != paints:
			failures.append("wearing %s changes the character" % look)
		var held: Mesh = figure.weapon().mesh if figure.weapon() != null else null
		if held != ItemLook.mesh(look.hand, look.get("hand_material", ""), look.get("hand_broken", false)):
			failures.append("wearing %s, the weapon does not look as it is" % look)
		figure.present_combat({"observed_id": 0, "heading": 0.0, "phase": "windup"}, 0.5, true)
		if rig.drawn != key or figure.body_mesh().mesh == wanderer:
			failures.append("wearing %s drew %s in place of the character" % [look, rig.drawn])
		if figure.worn() != {"hand": look.hand, "body": look.body}:
			failures.append("the character wearing %s reports %s" % [look, figure.worn()])
	var lids := ""
	for surface in rig._face.mesh.get_surface_count():
		var over: Material = rig._face.get_surface_override_material(surface)
		if over != null:
			lids = (over as StandardMaterial3D).albedo_color.to_html(false)
	if lids != dark.swatches.skin:
		failures.append("the lids are %s on skin %s" % [lids, dark.swatches.skin])
	for surface in figure.body_mesh().mesh.get_surface_count():
		if figure.body_mesh().mesh.surface_get_material(surface) == null:
			failures.append("a surface of the character has no material")
	if bodies.cells(figure).is_empty():
		failures.append("the character is drawn at rest, off the skeleton")
	rig.show_character("")
	_move(figure)
	if rig.drawn != "" or figure.body_mesh().mesh != wanderer:
		failures.append("the wanderer did not come back: %s" % rig.drawn)
	for surface in rig._face.mesh.get_surface_count():
		if rig._face.get_surface_override_material(surface) != null:
			failures.append("the wanderer kept the character's lids")
	figure.free()
	print("character: stays through gear and combat, lids %s" % lids)


## Surface name -> the colour it is drawn in, whatever overrides it.
static func _surface_colours(body: MeshInstance3D) -> Dictionary:
	var out := {}
	for surface in body.mesh.get_surface_count():
		var paint := body.get_active_material(surface) as StandardMaterial3D
		out[(body.mesh as ArrayMesh).surface_get_name(surface)] = paint.albedo_color.to_html(false)
	return out


## The material of each surface, whatever overrides it.
static func _surface_paints(body: MeshInstance3D) -> Array:
	return range(body.mesh.get_surface_count()).map(func(surface: int) -> Material: return body.get_active_material(surface))


## The colours from the list itself, for the figure's cells and the neck under them.
func _composed_colours(ids: Array, chosen: Dictionary) -> Dictionary:
	var swatches := [CharacterParts.colour(body_id, "skin_s", chosen)]
	var composed := CharacterParts.compose(ids)
	for cell: Vector3i in composed:
		swatches.append(CharacterParts.colour(composed[cell][2], composed[cell][0], chosen))
	var out := {}
	for swatch: Array in swatches:
		out["rgb/%s/%s/%s" % swatch] = swatch[0]
	return out


## The shut lids hide the lid cells whole and no cell beside them; open, they hide none of them.
func _a_blink_covers_the_eyes() -> void:
	var cells := _lid_cells()
	var beside := {}
	for cell: Vector3i in cells:
		for x in range(-1, 2):
			for z in range(-1, 2):
				var near := cell + Vector3i(x, 0, z)
				if not cells.has(near):
					beside[near] = true
	var figure := _figure(CharacterParts.look([body_id]))
	var open := _lid_faces(figure)
	var shut := []
	for i in BLINK_FRAMES:
		_move(figure)
		if is_equal_approx(figure.observe().blink, 1.0):
			shut = _lid_faces(figure)
			break
	figure.free()
	if shut.is_empty():
		failures.append("the figure did not blink in %d frames" % BLINK_FRAMES)
		return
	var least := 1.0
	var most_beside := 0.0
	var most_open := 0.0
	for cell: Vector3i in cells:
		least = minf(least, _hidden(cell, shut))
		most_open = maxf(most_open, _hidden(cell, open))
		if _hidden(cell, shut) < 1.0:
			failures.append("a blink leaves %.0f%% of the eye cell %s showing" % [(1.0 - _hidden(cell, shut)) * 100.0, cell])
		if _hidden(cell, open) >= 1.0:
			failures.append("control: the open lids hide the eye cell %s" % cell)
	for cell: Vector3i in beside:
		most_beside = maxf(most_beside, _hidden(cell, shut))
		if _hidden(cell, shut) >= 1.0:
			failures.append("control: a blink hides %s beside the lid boxes, which no eyes part may paint" % cell)
	print("eyes: a blink hides %.0f%% of each of the %d lid cells and at most %.0f%% of the %d cells beside them; open lids at most %.0f%%" % [
		least * 100.0, cells.size(), most_beside * 100.0, beside.size(), most_open * 100.0])
	if cells.is_empty():
		failures.append("the list reserves no cells for the eyes")


## Each eyes part paints the lid cells and no other, and on every sample figure of the list the
## lid cells show the eyes part, or the body's own eyes without one.
func _the_eyes_part_is_what_shows() -> void:
	var cells := _lid_cells()
	var rows := CharacterParts.rows()
	var eyes := 0
	var before := failures.size()
	for id: String in rows:
		var shows: String = body_id
		if rows[id].slot == "eyes":
			eyes += 1
			shows = id
			var own: Dictionary = CharacterParts.part(id).cells
			for cell: Vector3i in own:
				if not cells.has(cell):
					failures.append("%s: paints %s, outside the lid boxes" % [id, cell])
			for cell: Vector3i in cells:
				if not own.has(cell):
					failures.append("%s: leaves the lid cell %s to the body's eye" % [id, cell])
		var figure := CharacterParts.compose(rows[id].sample.parts)
		for cell: Vector3i in cells:
			if figure.get(cell, ["", 0, ""])[2] != shows:
				failures.append("%s: %s shows in the lid cell %s, not %s" % [id, figure.get(cell, ["", 0, "nothing"])[2], cell, shows])
	print("eyes: %d eyes parts and the lid cells of %d sample figures checked against the %d lid cells, %d faults" % [eyes, rows.size(), cells.size(), failures.size() - before])


func _lid_cells() -> Dictionary:
	var out := {}
	for cell: Array in CharacterParts.catalog().lids.cells:
		out[Vector3i(int(cell[0]), int(cell[1]), int(cell[2]))] = true
	return out


## The triangles of the game's face overlay in its current pose, in lattice coordinates of
## the head at rest (x, y towards the back, z up), as flat triples.
func _lid_faces(figure: Node3D) -> Array:
	var face: MeshInstance3D = figure.body()._face
	var skeleton: Skeleton3D = figure.skeleton()
	var posed := PosedBody._skinning(face.skin, skeleton)
	var corner: Vector3i = _lid_cells().keys()[0]
	var eye := Vector3(corner) + Vector3.ONE * 0.5
	var bind: Array = bodies.contract.vertex_skin(eye, corner.z, SkinContract.REGION_HEAD, WornBody.binds(figure.body_mesh().skin, skeleton))
	if not is_equal_approx(bind[1][0], 1.0):
		failures.append("the eye cells follow more than the head: %s" % [bind])
	var to_rest := PosedBody._skinning(figure.body_mesh().skin, skeleton)[bind[0][0]].affine_inverse()
	# The head stands higher than its lattice rows by the legs' extension: measure from the eyes.
	var eye_y := bodies._rest_point(Vector3(corner), SkinContract.REGION_HEAD).y
	var pivot: Array = WornBody.data().pivot
	var out := []
	for surface in face.mesh.get_surface_count():
		var arrays := face.mesh.surface_get_arrays(surface)
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
		var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
		var per := bones.size() / vertices.size()
		var lattice := PackedVector3Array()
		for i in vertices.size():
			var at := Vector3.ZERO
			for k in per:
				if weights[i * per + k] > 0.0:
					at += posed[bones[i * per + k]] * vertices[i] * weights[i * per + k]
			at = to_rest * at
			lattice.append(Vector3(at.x / PosedBody.VOXEL + float(pivot[0]), -at.z / PosedBody.VOXEL + float(pivot[1]), corner.z + (at.y - eye_y) / PosedBody.VOXEL))
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array(range(vertices.size()))
		for i in indices:
			out.append(lattice[i])
	return out


## The share of the sample points on a cell's front that have a triangle in front of them.
func _hidden(cell: Vector3i, faces: Array) -> float:
	var hidden := 0
	for i in LID_SAMPLES:
		for j in LID_SAMPLES:
			var x := cell.x + (i + 0.5) / LID_SAMPLES
			var z := cell.z + (j + 0.5) / LID_SAMPLES
			for t in range(0, faces.size(), 3):
				var a: Vector3 = faces[t]
				var b: Vector3 = faces[t + 1]
				var c: Vector3 = faces[t + 2]
				var area := (b.x - a.x) * (c.z - a.z) - (c.x - a.x) * (b.z - a.z)
				if absf(area) < 1e-9:
					continue
				var u := ((b.x - x) * (c.z - z) - (c.x - x) * (b.z - z)) / area
				var v := ((c.x - x) * (a.z - z) - (a.x - x) * (c.z - z)) / area
				if u >= 0.0 and v >= 0.0 and u + v <= 1.0 and a.y * u + b.y * v + c.y * (1.0 - u - v) <= cell.y:
					hidden += 1
					break
	return float(hidden) / (LID_SAMPLES * LID_SAMPLES)


func _controls() -> void:
	var base: Dictionary = CharacterParts.part(body_id).cells
	var torso := SkinContract.REGION_TORSO
	# The body itself, recoloured: every cell below the head, and one cell of the chest.
	var recoloured := {}
	var one := {}
	for cell: Vector3i in base:
		if base[cell][1] != SkinContract.REGION_HEAD:
			recoloured[cell] = ["cloth", base[cell][1]]
			if one.is_empty() and base[cell][1] == torso and cell.z == 9 and not base.has(cell + Vector3i(0, -1, 0)):
				one[cell] = ["cloth", torso]
	# The plain clothes bound wrongly: one cell of a sleeve to the trunk, the skirt to the trunk.
	var sleeve := _plain_shirt(base)
	var wrist := Vector3i.ZERO
	for cell: Vector3i in sleeve:
		if sleeve[cell][1] == SkinContract.REGION_ARM_L and (wrist == Vector3i.ZERO or cell.z < wrist.z or (cell.z == wrist.z and cell.x < wrist.x)):
			wrist = cell
	sleeve[wrist] = ["cloth", torso]
	var stiff := _plain_skirt(base)
	for cell: Vector3i in stiff:
		stiff[cell] = ["cloth", torso]
	# Bound as its slot binds it, and still in the body's way: a tail that stands up close behind
	# the back, which the leaning chest runs into. The same tail further off passes.
	var skirt_wide := {}
	var guard := {}
	for cell: Vector3i in base:
		var front := cell + Vector3i(0, -1, 0)
		if base.has(front):
			continue
		if base[cell][1] == SkinContract.REGION_LEG_L and cell.z in [2, 3, 4]:
			guard[front] = ["leather", SkinContract.REGION_LEG_R]
		if base[cell][1] == SkinContract.REGION_ARM_L and cell.z in [5, 6, 7]:
			for reach in [1, 2]:
				skirt_wide[cell + Vector3i(0, -reach, 0)] = ["cloth", SkinContract.REGION_ROBE_L]
	var ears := CharacterParts.part("accessory_ears_cat")
	var loose := {}
	for cell: Vector3i in ears.cells:
		loose[cell] = [ears.cells[cell][0], torso]
	var controls := [
		["control_body_recoloured", "outfit", recoloured, ""],
		["control_one_cell", "outfit", one, ""],
		["control_sleeve_cell_on_trunk", "outfit", sleeve, "follows"],
		["control_skirt_on_trunk", "outfit", stiff, "follows"],
		["control_ears_on_trunk", "ears", loose, "follows"],
		["control_guard_on_other_leg", "outfit", guard, "follows"],
		["control_tail_close_behind_the_back", "tail", _upright_tail(base, 2), "through"],
		["control_tail_well_behind_the_back", "tail", _upright_tail(base, 9), ""],
		["control_skirt_at_the_hands", "outfit", skirt_wide, "arms"],
	]
	for control: Array in controls:
		var found := _control(control[0], control[1], control[2])
		print("control %s (%d cells): %s" % [control[0], (control[2] as Dictionary).size(), found if not found.is_empty() else "passes"])
		if control[3] == "" and not found.is_empty():
			failures.append("control %s must pass: %s" % [control[0], found])
		elif control[3] != "" and not found.has(control[3]):
			failures.append("control %s was not caught by '%s'" % [control[0], control[3]])
	# In every sample the recoloured body is the body: no face more inside another region.
	for sample in _samples([body_id, "control_body_recoloured"], "control_body_recoloured"):
		if sample.through != 0 or sample.slip != 0.0 or sample.added != 0:
			failures.append("the recoloured body differs from the body at %s: through %d, slip %.2f" % [sample.label, sample.through, sample.slip])


## A tail two cells wide that leaves the hips backwards and stands up `off` cells behind them, as
## high as the head begins.
func _upright_tail(base: Dictionary, off: int) -> Dictionary:
	var back := 0
	for cell: Vector3i in base:
		if cell.x == 0 and cell.z == 5:
			back = maxi(back, cell.y)
	var out := {}
	for x in [-1, 0]:
		for reach in range(1, off + 1):
			out[Vector3i(x, back + reach, 5)] = ["hair", SkinContract.REGION_TAIL]
		for z in range(5, 13 + int(WornBody.data().neck_rise)):
			out[Vector3i(x, back + off, z)] = ["hair", SkinContract.REGION_TAIL]
	return out


func _control(id: String, slot: String, cells: Dictionary) -> Dictionary:
	if cells.is_empty():
		return {"cells": "the control has none"}
	CharacterParts._parts[id] = {"slot": slot, "swatches": {}, "cells": cells}
	return _problems(id, _samples([body_id, id], id))


## What plain cloth does: a shirt and a skirt one cell thick, bound by the list's own rules, are
## moved like any part, and the larger share of seen faces they put inside another body region
## is the most any part may. Below it the measure cannot tell a part from cloth lying on the
## body; above it the part goes deeper into the body than such cloth ever does.
func _yardstick() -> void:
	var base: Dictionary = CharacterParts.part(body_id).cells
	var most := {false: 0.0, true: 0.0}
	through_max = {false: 1.0, true: 1.0}
	for plain: Array in [["shirt", _plain_shirt(base)], ["skirt", _plain_skirt(base)]]:
		var id := "control_plain_%s" % plain[0]
		var found := _control(id, "outfit", plain[1])
		if not found.is_empty():
			failures.append("%s must pass but for 'through': %s" % [id, found])
		var worst := {false: 0.0, true: 0.0}
		for sample in _samples([body_id, id], id):
			var on: bool = sample.label.begins_with(RUNS_ON)
			worst[on] = maxf(worst[on], float(sample.through) / maxi(sample.faces, 1))
		print("plain cloth: a %s puts %.1f%% of its seen faces inside another body region, %.1f%% struck and running on" % [plain[0], worst[false] * 100.0, worst[true] * 100.0])
		for on: bool in most:
			most[on] = maxf(most[on], worst[on])
	through_max = most
	print("plain cloth: a part may put %.1f%%, %.1f%% struck and running on" % [through_max[false] * 100.0, through_max[true] * 100.0])


func _plain_shirt(base: Dictionary) -> Dictionary:
	return _shell(base, func(cell: Vector3i, region: int) -> bool: return cell.z >= 7 and cell.z <= 11 and region != SkinContract.REGION_HEAD, false)


func _plain_skirt(base: Dictionary) -> Dictionary:
	var top := int(CharacterParts.catalog().robe.z_max)
	return _shell(base, func(cell: Vector3i, region: int) -> bool: return cell.z >= 2 and cell.z <= top and region not in ARMS, true)


## Cells one step to the side of the body cells `pick` accepts, bound as the list binds an
## outfit: as the body cell beside them (the trunk first where two differ), or as the robe of
## their side with `robe`. None where an arm and the rest of the body are within two cells of
## it: cloth there would be between the arm and the body, which the arms measure refuses.
func _shell(base: Dictionary, pick: Callable, robe: bool) -> Dictionary:
	var rank := [SkinContract.REGION_TORSO, SkinContract.REGION_LEG_L, SkinContract.REGION_LEG_R, SkinContract.REGION_ARM_L, SkinContract.REGION_ARM_R, SkinContract.REGION_HEAD]
	var out := {}
	for cell: Vector3i in base:
		if not pick.call(cell, base[cell][1]):
			continue
		for side in SIDES:
			var at := cell + side
			if base.has(at) or out.has(at) or side.z != 0:
				continue
			var groups := {}
			for x in range(-2, 3):
				for y in range(-2, 3):
					for z in range(-2, 3):
						var near := at + Vector3i(x, y, z)
						if base.has(near):
							groups[base[near][1] if base[near][1] in ARMS else -1] = true
			if groups.size() > 1:
				continue
			var best := rank.size()
			for other in SIDES:
				if base.has(at + other):
					best = mini(best, rank.find(base[at + other][1]))
			var region: int = rank[best]
			if robe:
				region = SkinContract.REGION_ROBE_L if at.x < 0 else SkinContract.REGION_ROBE_R
			out[at] = ["cloth", region]
	return out


## GOCCHA_PARTS as part ids. An id the list does not hold fails every parts script.
func _asked() -> Array[String]:
	var out: Array[String] = []
	for word in OS.get_environment("GOCCHA_PARTS").split(",", false):
		var id := word.strip_edges()
		if id == "":
			continue
		out.append(id)
		if not CharacterParts.rows().has(id):
			failures.append("GOCCHA_PARTS names '%s', which is not in the list (%scatalog.json)" % [id, CharacterParts.ROOT])
	return out


## Moves the category's parts, or those GOCCHA_PARTS names. A run that moved none fails; only
## a category with no part in the list and no part file beside it has nothing to move.
func _move_the_category(only: Array[String]) -> void:
	var rows: Array = CharacterParts.catalog().parts.get(_category(), [])
	for row: Dictionary in rows:
		if row.id == body_id or (not only.is_empty() and not row.id in only):
			continue
		moved += 1
		var found := _problems(row.id, _samples([body_id, row.id], row.id))
		if row.has("held"):
			# A held part is moved too: it must still fail what it is held for, and nothing else.
			held += 1
			if not found.has(row.held):
				failures.append("%s is held for '%s' and no longer fails it: take it off the hold list" % [row.id, row.held])
			found.erase(row.held)
		for kind: String in found:
			failures.append("%s: %s %s" % [row.id, kind, found[kind]])
	if moved > 0:
		print("%s: %d of %d parts moved through %d samples each, %d of them held" % [_category(), moved, rows.size(), bare.size(), held])
		return
	var folder := CharacterParts.ROOT + _category()
	var files := Array(DirAccess.get_files_at(folder) if DirAccess.dir_exists_absolute(folder) else PackedStringArray()).filter(func(file: String) -> bool: return file.ends_with(".json"))
	if not only.is_empty():
		failures.append("no part was moved: GOCCHA_PARTS=%s names no part of %s; run the script of its category" % [",".join(only), _category()])
	elif not rows.is_empty() or not files.is_empty():
		failures.append("no part was moved: the list has %d %s rows and %d part files" % [rows.size(), _category(), files.size()])
	else:
		print("%s: nothing to move, the list has no part of this category yet" % _category())


## What the samples of a part say against the thresholds, as kind -> text; prints the worst of each.
func _problems(id: String, samples: Array[Dictionary]) -> Dictionary:
	var out := {}
	if samples.size() != bare.size() or samples.is_empty():
		return {"samples": "%d, the bare body %d" % [samples.size(), bare.size()]}
	var worst := {"arms": [0, ""], false: [0.0, ""], true: [0.0, ""], "follows": [0.0, ""]}
	for i in samples.size():
		var sample := samples[i]
		var extra: int = sample.arms - bare[i].arms
		for entry: Array in [["arms", extra], [sample.label.begins_with(RUNS_ON), float(sample.through) / maxi(sample.faces, 1)], ["follows", sample.slip]]:
			if entry[1] > worst[entry[0]][0]:
				worst[entry[0]] = [entry[1], sample.label]
	if worst.arms[0] > 0:
		out["arms"] = "%d more arm overlaps than the bare body at %s" % worst.arms
	for on: bool in through_max:
		if worst[on][0] > through_max[on]:
			out["through"] = "%.1f%% of its %d seen faces go inside another body region at %s, not counting what the bare body does there (plain cloth: %.1f%%)" % [worst[on][0] * 100.0, samples[0].faces, worst[on][1], through_max[on] * 100.0]
	if worst.follows[0] > SLIP_MAX:
		out["follows"] = "a cell slips %.2f cells from where the body would carry it at %s (allowed %.2f); %d of the %d seam cells are bound to no binding the body offers there" % [worst.follows[0], worst.follows[1], SLIP_MAX, samples[0].unheld, samples[0].seam]
	if samples[0].seam == 0:
		out["follows"] = "touches no body cell of the region its slot sits on"
	print("%s: %d cells (%d added, %d seen faces, seam %d, %d not bound as the body there), arms +%d, through %.1f%% (running on %.1f%%), slip %.2f%s" % [
		id, samples[0].cells, samples[0].added, samples[0].faces, samples[0].seam, samples[0].unheld, worst.arms[0], worst[false][0] * 100.0, worst[true][0] * 100.0, worst.follows[0],
		"" if out.is_empty() else "  BROKEN"])
	return out


## Plays the motions on the character made of `ids` and measures `part` in each sample.
func _samples(ids: Array, part: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var figure := _figure(CharacterParts.look(ids))
	var plan := _plan(figure, ids, part)
	var at := Vector3.ZERO
	for pace: Array in PACES:
		for i: int in pace[2]:
			at += Vector3(0, 0, 1) * float(pace[1]) * DT
			figure.place(at, 0.0)
			_move(figure)
			if i % int(pace[3]) == int(pace[3]) - 1:
				out.append(_measure(figure, plan, "%s %d" % [pace[0], i]))
	for i in 30:
		_move(figure)
	if not figure.throw():
		failures.append("%s: the throw did not start" % [ids])
	for i in ceili(float(figure.throw_timeline().duration) / DT):
		_move(figure)
		if i % 8 == 7:
			out.append(_measure(figure, plan, "throw %d" % i))
	for phase in PHASES:
		for step in PHASE_STEPS + 1:
			var progress := float(step) / PHASE_STEPS
			figure.present_combat({"observed_id": 0, "heading": 0.0, "phase": phase}, progress, true)
			figure.body().sway.advance(DT)
			out.append(_measure(figure, plan, "%s %.2f" % [phase, progress]))
	_sway(figure, func(label: String) -> void: out.append(_measure(figure, plan, label)))
	_sway(figure, func(label: String) -> void: out.append(_measure(figure, plan, label)), true)
	figure.free()
	return out


## Has STRIKER land its own blow on the standing figure from SIDES_STRUCK sides, as combat_view.gd
## does, and calls `seen` with a label at each of SWAY_TICKS after it; with `on` the figure runs
## on as the hurt ends, and RUN_ON_TICKS are seen. One blow at a time: two within a few ticks put
## the bare body's own arms into its trunk, and plain cloth with them.
func _sway(figure: Node3D, seen: Callable, on := false) -> void:
	var ticks := RUN_ON_TICKS if on else SWAY_TICKS
	var at := Vector3.ZERO
	if _blow == null:
		var striker: Node3D = Creature.new(STRIKER, 0)
		root.add_child(striker)
		_blow = Blow.landed(striker.own_blow(), Transform3D.IDENTITY, Vector3.BACK, CombatView.HERO_GIRTH, CombatView.HERO_LOW, CombatView.HERO_CHEST)
		striker.free()
	for side in SIDES_STRUCK:
		var sway := StruckSway.new()
		sway.take(0, _blow.turned(side * TAU / SIDES_STRUCK), 1.0)
		sway.stop(0, CombatView.HOLDS.hurt * TPS)
		for tick: int in ticks[-1] + 1:
			var row := {"observed_id": 0, "heading": 0.0, "phase": "hurt" if tick < HURT_TICKS else "idle", "phase_start_tick": 0}
			sway.look(row, tick, TPS)
			figure.struck = sway
			if on:
				at += Vector3.BACK * (0.0 if tick < HURT_TICKS else RUN_ON / TPS)
				figure.place(at, 0.0)
			if not figure.present_combat(row, float(tick) / HURT_TICKS, tick == 0):
				figure.advance(1.0 / TPS)
			figure.body().sway.advance(1.0 / TPS)
			if tick in ticks:
				seen.call("%s from %d, tick %d" % [RUNS_ON if on else "struck", side * 360 / SIDES_STRUCK, tick])
		figure.struck = null


## One frame of a figure and of what hangs from it, as the engine moves both.
static func _move(figure: Node3D) -> void:
	figure.advance(DT)
	figure.body().sway.advance(DT)


func _figure(key: String) -> Node3D:
	var figure: Node3D = Figure.new()
	figure.auto_advance = false
	root.add_child(figure)
	figure.teleport(Vector3.ZERO, 0.0)
	figure.body().show_character(key)
	_move(figure)
	if figure.body().drawn != key:
		failures.append("%s is drawn as %s" % [key, figure.body().drawn])
	return figure


## What to measure on a figure: which drawn cells are the part's and which of those it added,
## every cell's open faces, how many cells its seam has, and the seam cells bound to no binding
## the body offers there, each as [the cell as bound, the cell under each offered binding], both
## as [rest point, skin].
func _plan(figure: Node3D, ids: Array, part: String) -> Dictionary:
	var composed := CharacterParts.compose(ids)
	var base: Dictionary = CharacterParts.part(body_id).cells
	var drawn := WornBody.cells(figure.body().drawn)
	var lattice: Array[Vector3i] = []
	var regions := PackedByteArray()
	var added := PackedByteArray()
	var owned := PackedByteArray()
	var open := PackedByteArray()
	var faces := 0
	for cell: Vector3i in drawn:
		var mine: bool = part == "" or composed[cell][2] == part
		var mask := 0
		for way in SIDES.size():
			if not drawn.has(cell + SIDES[way]):
				mask |= 1 << way
				faces += 1 if mine else 0
		lattice.append(cell)
		regions.append(drawn[cell][1])
		owned.append(1 if mine else 0)
		added.append(1 if mine and part != "" and not base.has(cell) else 0)
		open.append(mask)
	var binds := WornBody.binds(figure.body_mesh().skin, figure.skeleton())
	var slips := []
	var seam := 0
	if part != "":
		for cell: Vector3i in composed:
			if composed[cell][2] != part:
				continue
			var offered := _offered(cell, CharacterParts.part(part).slot, base)
			if offered.is_empty():
				continue
			seam += 1
			if composed[cell][1] in offered:
				continue
			var others := []
			for region: int in offered:
				others.append(_rest(cell, region, binds))
			slips.append([_rest(cell, composed[cell][1], binds), others])
	return {
		"part": part, "lattice": lattice, "regions": regions, "added": added, "owned": owned, "open": open,
		"faces": faces, "binds": binds, "points": {}, "seam": seam, "slips": slips, "at": 0,
	}


## The bindings the body offers at a cell's place, as regions; none away from the seam.
func _offered(cell: Vector3i, slot: String, base: Dictionary) -> Array:
	if not _sits_on.has(slot):
		var regions := []
		for row: Dictionary in CharacterParts.catalog().slots:
			if row.id == slot:
				for name: String in row.follows:
					regions.append((CharacterParts.catalog().regions as Array).find(name))
		_sits_on[slot] = regions
	var sits: Array = _sits_on[slot]
	var reach := 1 + ceili(NEAR)
	var found := []
	var nearest := INF
	for x in range(-reach, reach + 1):
		for y in range(-reach, reach + 1):
			for z in range(-reach, reach + 1):
				var other := cell + Vector3i(x, y, z)
				if base.has(other) and base[other][1] in sits:
					var far := Vector3(x, y, z).length()
					found.append([far, base[other][1]])
					nearest = minf(nearest, far)
	var out := []
	if nearest > 1.0:
		return out
	for entry: Array in found:
		if entry[0] <= nearest + NEAR and not entry[1] in out:
			out.append(entry[1])
	var robe: Dictionary = CharacterParts.catalog().robe
	if not base.has(cell) and cell.z <= int(robe.z_max) and (SkinContract.REGION_LEG_L in sits or SkinContract.REGION_LEG_R in sits):
		out.append(SkinContract.REGION_ROBE_L if cell.x < 0 else SkinContract.REGION_ROBE_R)
	return out


func _rest(cell: Vector3i, region: int, binds: Dictionary) -> Array:
	return _rest_at(Vector3(cell) + Vector3.ONE * 0.5, cell.z, region, binds)


func _rest_at(point: Vector3, cell_z: int, region: int, binds: Dictionary) -> Array:
	return [bodies._rest_point(point, region), bodies.contract.vertex_skin(point, cell_z, region, binds)]


func _measure(figure: Node3D, plan: Dictionary, label: String) -> Dictionary:
	var cells := bodies.cells(figure)
	if cells.size() != plan.added.size():
		failures.append("%s: %d cells posed, %d drawn" % [label, cells.size(), plan.added.size()])
		return {"label": label, "arms": 0, "through": 0, "slip": 0.0, "cells": 0, "added": 0, "faces": 0, "seam": 0, "unheld": 0}
	var arms := {SkinContract.REGION_ARM_L: [], SkinContract.REGION_ARM_R: []}
	var right := {}
	var trunk := {}
	var grid := {}
	var added := 0
	for i in cells.size():
		var region: int = cells[i][0]
		var at: Vector3 = cells[i][2]
		if region in ARMS:
			if cells[i][1] < SHOULDER - 2:
				arms[region].append(at)
				if region == SkinContract.REGION_ARM_R:
					PosedBody.bucket(right, at)
		elif region not in CAPS:
			PosedBody.bucket(trunk, at)
		var key := Vector3i((at / PosedBody.VOXEL).floor())
		if not grid.has(key):
			grid[key] = []
		grid[key].append(i)
		added += plan.added[i]
	var arm_hits := 0
	for region in ARMS:
		for at: Vector3 in arms[region]:
			arm_hits += PosedBody.near(trunk, at)
			if region == SkinContract.REGION_ARM_L:
				arm_hits += PosedBody.near(right, at)
	var posed := PosedBody._skinning(figure.body_mesh().skin, figure.skeleton())
	# A face is half a cell from its cell's centre, so only cells within 0.5 + SWALLOW can swallow it.
	var reach := (0.5 + SWALLOW) * PosedBody.VOXEL
	var sunk := {}
	for i in cells.size():
		if plan.owned[i] == 0:
			continue
		var at: Vector3 = cells[i][2]
		var segment := _segment(cells[i][0])
		var key := Vector3i((at / PosedBody.VOXEL).floor())
		for x in range(-1, 2):
			for y in range(-1, 2):
				for z in range(-1, 2):
					for other: int in grid.get(key + Vector3i(x, y, z), []):
						if _segment(cells[other][0]) == segment or (cells[other][2] as Vector3).distance_to(at) >= reach:
							continue
						_swallowed(plan, posed, i, cells[other][2], sunk)
	var through := 0
	if plan.part == "":
		var held := {}
		for face: int in sunk:
			held[_face_key(plan, face)] = true
		bare_sunk.append(held)
		through = sunk.size()
	else:
		var before: Dictionary = bare_sunk[plan.at]
		for face: int in sunk:
			if not before.has(_face_key(plan, face)):
				through += 1
	var worst := 0.0
	for entry: Array in plan.slips:
		var at := _posed(entry[0], posed)
		var slip := INF
		for other: Array in entry[1]:
			# Two bindings may rest a cell at different heights: only what motion adds is slip.
			var apart := (entry[0][0] as Vector3).distance_to(other[0])
			slip = minf(slip, absf(at.distance_to(_posed(other, posed)) - apart) / PosedBody.VOXEL)
		worst = maxf(worst, slip)
	plan.at += 1
	return {
		"label": label, "arms": arm_hits, "through": through, "slip": worst,
		"cells": cells.size(), "added": added, "faces": plan.faces, "seam": plan.seam, "unheld": plan.slips.size(),
	}


## Marks the open faces of cell `i` whose middle lies inside the cell posed at `centre`.
func _swallowed(plan: Dictionary, posed: Array[Transform3D], i: int, centre: Vector3, sunk: Dictionary) -> void:
	var mask: int = plan.open[i]
	for way in SIDES.size():
		var face := i * SIDES.size() + way
		if mask & (1 << way) == 0 or sunk.has(face):
			continue
		if not plan.points.has(face):
			var cell: Vector3i = plan.lattice[i]
			plan.points[face] = _rest_at(Vector3(cell) + Vector3.ONE * 0.5 + Vector3(SIDES[way]) * 0.5, cell.z, plan.regions[i], plan.binds)
		if _posed(plan.points[face], posed).distance_to(centre) < SWALLOW * PosedBody.VOXEL:
			sunk[face] = true


func _face_key(plan: Dictionary, face: int) -> Vector4i:
	var cell: Vector3i = plan.lattice[face / SIDES.size()]
	return Vector4i(cell.x, cell.y, cell.z, face % SIDES.size())


func _segment(region: int) -> int:
	return SkinContract.REGION_ROBE_L if region in ROBES else region


static func _posed(point: Array, posed: Array[Transform3D]) -> Vector3:
	var at := Vector3.ZERO
	for k in 4:
		var weight: float = point[1][1][k]
		if weight > 0.0:
			at += posed[point[1][0][k]] * (point[0] as Vector3) * weight
	return at
