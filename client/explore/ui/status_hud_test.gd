extends SceneTree
## The status HUD shows the character's own health, SP, hunger and load exactly as the world
## publishes them and nothing the world does not. The health reading rejects other actors'
## rows, duplicated own rows, values of another type and values outside 0..max; the needs
## reading (snapshot.vitals) rejects null, missing, extra and mistyped keys, unknown tiers and
## values outside 0..max, as a whole. Each row stands alone. The v1 gauges keep their sizes and
## palettes, send grains out on a loss and in on a recovery, follow a new maximum, and start
## still after a reload. The food row names v1's tier, turns rose at a quarter and shows 食事不要
## for a body without hunger; the weight pill takes the tier's icon and colours and needs both
## the bag and the tier. Money shows beside it, an empty purse as 0, and nothing for one who has
## none. The load gauge's mark follows the published burden rule. Mounted in the
## exploration view, the panel takes the clicks that land on it and moves the status lines below
## itself from the first layout on; at v1's screen scaling it leaves the bag its place, and the
## play area check admits this panel in that place and nothing else. tools/offscreen/run.sh also runs
## these cases with --capture and keeps the mounted panel full, partly lost, losing and
## recovering.

const SelfVitals := preload("res://explore/ui/self_vitals.gd")
const WorldPort := preload("res://explore/world_port.gd")
const Widgets := preload("res://explore/ui/wave2_widgets.gd")
const EncumbranceView := preload("res://explore/ui/encumbrance_view.gd")
const UiStyle := preload("res://explore/ui/ui_style.gd")
const StatusPanel := preload("res://explore/ui/status_panel.gd")
const MarkRow := preload("res://explore/ui/mark_row.gd")
const VoxelGauge := preload("res://explore/ui/ui_voxel_gauge.gd")
const InspectionCard := preload("res://explore/ui/inspection_card.gd")
const ScriptedWorld := preload("res://explore/tests/scripted_world.gd")
const RenderChecks := preload("res://explore/tests/render_checks.gd")
const ScreenScale := preload("res://explore/ui/screen_scale.gd")
const ContractTest := preload("res://explore/inventory/bag_rows_test.gd")
const Driver := preload("res://explore/tests/driver.gd")
const Runner := preload("res://explore/tests/case_runner.gd")
## The observer's own row as #120 publishes it, and an enemy row, which never carries health.
const OWN := {"observed_id": 0, "kind": "player", "position": Vector2i(12800, 12800), "heading": 0.0,
		"phase": "idle", "phase_start_tick": 0, "phase_end_tick": 0, "weapon": "", "armor": "", "hp": 25, "max_hp": 36}
const FOE := {"observed_id": 1, "kind": "iron_beetle", "position": Vector2i(15872, 12800), "heading": 0.0,
		"phase": "idle", "phase_start_tick": 0, "phase_end_tick": 0, "weapon": "", "armor": ""}
## The self-only vitals in the agreed spelling, and a bag as the bridge publishes it.
const VITALS := {"sp": 40, "max_sp": 60, "hunger": 700, "max_hunger": 1000, "hunger_tier": "normal",
		"needs_food": true, "burden_tier": "normal", "burden_threshold_permille": 850}
const BAG := {"items": [], "used_slots": 1, "max_slots": 12, "weight_g": 2600, "max_weight_g": 9000}
## v1's design area, the margin of the panel, and where v1's bag starts there. The bag keeps
## BAG_GAP below the panel, so the panel with every row shown has to end above both.
const BASE := Vector2i(1360, 820)
const MARGIN := 12.0
const BAG_TOP := RenderChecks.BAG_TOP
const BAG_GAP := RenderChecks.BAG_GAP

var _stage: Control
var _card: InspectionCard
var _panel: StatusPanel
var _drive: Driver


class Wounded extends ScriptedWorld:
	var combatants: Array = []
	var vitals: Variant = null
	var bag: Variant = null
	var purse: Variant = null

	func money() -> Variant:
		return purse

	func object_snapshot() -> Dictionary:
		var objects := super()
		objects["combatants"] = combatants
		if bag != null:
			objects["bag"] = bag
		return objects

	func snapshot() -> Dictionary:
		var observed := super()
		observed["vitals"] = vitals
		return observed


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_stage = Control.new()
	_stage.size = Vector2(640, 360)
	root.add_child(_stage)
	_card = InspectionCard.new()
	_panel = StatusPanel.new(_card)
	_stage.add_child(_panel)
	_stage.add_child(_card)
	await Runner.run(self, [_readings, _rejections, _readout, _grains, _new_maximum, _absence, _hover,
			_needs_readings, _needs_rejections, _sp_and_food, _food_tiers, _no_food, _load, _gear_marks, _broken_marks, _many_marks, _purse, _weights, _caution,
			_rows_alone, _needs_cards, _mounted, _first_layout, _play_area, _layout],
			_finish, func(count: int) -> String:
				if OS.get_cmdline_user_args().has("--capture"):
					print("GOCCHA_STATUS_HUD_TEST_OK")
				return "status hud: %d cases" % count)


func _finish() -> void:
	if _drive != null:
		await _drive.dispose()
	_stage.free()


static func _own(fields: Dictionary) -> Dictionary:
	var row := OWN.duplicate()
	row.merge(fields, true)
	return row


static func _objects(rows: Array) -> Dictionary:
	return {"items": [], "combatants": rows}


static func _vitals(fields: Dictionary) -> Dictionary:
	var vitals := VITALS.duplicate()
	vitals.merge(fields, true)
	return vitals


## A port holding one frame's observation, as WorldPort keeps it. The stand-in world is never
## asked; without one every port would grow the real region.
static func _port(objects: Dictionary, snapshot: Dictionary = {}) -> WorldPort:
	var port := WorldPort.new(RefCounted.new())
	port.objects = objects
	port.snapshot = snapshot
	return port


func _show(rows: Array) -> void:
	_panel.refresh(_port(_objects(rows)))
	_panel.size = _panel.get_combined_minimum_size()
	await process_frame


## Shows a frame with these vitals (and the bag, when given) and no health.
func _needs(vitals: Variant, bag: Variant = null) -> void:
	_panel.refresh(_port({"items": [], "bag": bag}, {"tick": 1, "vitals": vitals}))
	_panel.size = _panel.get_combined_minimum_size()


func _readings() -> String:
	var reading: Variant = SelfVitals.health(_objects([FOE, OWN]))
	if reading == null or reading.hp != 25 or reading.max_hp != 36:
		return "the own row was not read"
	reading = SelfVitals.health(_objects([_own({"hp": 0})]))
	if reading == null or reading.hp != 0:
		return "zero health is a reading, not an absence"
	reading = SelfVitals.health(_objects([_own({"hp": 36})]))
	if reading == null or reading.hp != 36:
		return "full health was rejected"
	return ""


func _rejections() -> String:
	var cases := {
		"no observation": null,
		"objects without combatants": {"items": []},
		"combatants that are not a list": {"combatants": {"0": OWN}},
		"a row that is not a dictionary": _objects([[0, 25, 36]]),
		"an id of 0.0": _objects([_own({"observed_id": 0.0})]),
		"an id of \"0\"": _objects([_own({"observed_id": "0"})]),
		"an id of false": _objects([_own({"observed_id": false})]),
		"no id": _objects([{"hp": 25, "max_hp": 36}]),
		"health on another actor's row": _objects([_own({}).merged({"observed_id": 1}, true)]),
		"an enemy row only": _objects([FOE]),
		"two own rows": _objects([OWN, OWN]),
		"own row without hp": _objects([FOE.merged({"observed_id": 0}, true)]),
		"hp as a float": _objects([_own({"hp": 25.0})]),
		"hp as a string": _objects([_own({"hp": "25"})]),
		"max_hp as a float": _objects([_own({"max_hp": 36.0})]),
		"max_hp missing": _objects([OWN.duplicate().merged({}, true).duplicate()]),
		"a maximum of zero": _objects([_own({"hp": 0, "max_hp": 0})]),
		"a negative maximum": _objects([_own({"hp": 0, "max_hp": -5})]),
		"negative health": _objects([_own({"hp": -1})]),
		"health above the maximum": _objects([_own({"hp": 37})]),
	}
	var no_max: Dictionary = cases["max_hp missing"]["combatants"][0]
	no_max.erase("max_hp")
	for name: String in cases:
		if SelfVitals.health(cases[name]) != null:
			return "read health from %s" % name
		# WorldPort always holds a dictionary; a null observation is the reader's case alone.
		if cases[name] == null:
			continue
		_panel.refresh(_port(cases[name]))
		if _panel.visible:
			return "showed the panel for %s" % name
	return ""


func _readout() -> String:
	await _show([FOE, OWN])
	if not _panel.visible or _panel.hp_value.text != "25 / 36":
		return "readout is %s" % _panel.hp_value.text
	# v1 sets a 14 px minimum and lets the gauge fill the row, so it matches the readout height.
	var row := _panel.hp_bar.get_parent() as Control
	if _panel.hp_bar.custom_minimum_size.y != 14 or _panel.hp_bar.size.y != row.size.y:
		return "the gauge does not keep v1's 14 px minimum and row height"
	if _panel.hp_bar.value != 25 or _panel.hp_bar.maximum != 36:
		return "the gauge holds %s / %s" % [_panel.hp_bar.value, _panel.hp_bar.maximum]
	if _panel.mouse_filter != Control.MOUSE_FILTER_STOP:
		return "clicks on the panel would reach the world"
	if _panel.texture_filter != CanvasItem.TEXTURE_FILTER_NEAREST:
		return "the panel art is not drawn nearest"
	await _show([_own({"hp": 0})])
	if not _panel.visible or _panel.hp_value.text != "0 / 36" or _panel.hp_bar.filled_columns(10) != 0:
		return "zero health shows %s" % _panel.hp_value.text
	return ""


func _grains() -> String:
	await _show([_own({"hp": 36})])
	_settle()
	await _show([_own({"hp": 9})])
	if _panel.hp_bar.particle_count() == 0:
		return "a loss sent no grains out"
	_settle()
	await _show([_own({"hp": 30})])
	if _panel.hp_bar.particle_count() == 0:
		return "a recovery drew no grains in"
	_settle()
	await _show([_own({"hp": 30})])
	if _panel.hp_bar.particle_count() != 0:
		return "an unchanged value moved grains"
	return ""


func _new_maximum() -> String:
	await _show([_own({"hp": 36, "max_hp": 36})])
	await _show([_own({"hp": 36, "max_hp": 40})])
	if _panel.hp_value.text != "36 / 40" or _panel.hp_bar.maximum != 40:
		return "a new maximum shows %s" % _panel.hp_value.text
	var cols := 50
	if _panel.hp_bar.filled_columns(cols) != 45:
		return "36 of 40 fills %d of 50 columns" % _panel.hp_bar.filled_columns(cols)
	return ""


func _absence() -> String:
	await _show([_own({"hp": 36})])
	var before := _panel.hp_bar
	_panel.refresh(_port({"items": []}))
	if _panel.visible:
		return "an observation without health kept the old value on screen"
	await _show([_own({"hp": 5})])
	if _panel.hp_bar == before or _panel.hp_bar.particle_count() != 0:
		return "the value after a reload played an animation"
	if _panel.hp_value.text != "5 / 36":
		return "the value after a reload reads %s" % _panel.hp_value.text
	await _show([_own({"hp": 4})])
	if _panel.hp_bar.particle_count() == 0:
		return "the gauge did not animate after coming back"
	return ""


func _hover() -> String:
	await _show([OWN])
	if _panel.hp_bar.get_meta(InspectionCard.TEXT_META, []) != [StatusPanel.HP_TITLE, StatusPanel.HP_TEXT, InspectionCard.STAT_DELAY_MS]:
		return "the gauge does not explain itself on hover"
	if _panel.hp_bar.mouse_filter != Control.MOUSE_FILTER_PASS:
		return "the gauge cannot be hovered"
	_panel.hp_bar.mouse_entered.emit()
	if _card.source() != _panel.hp_bar or _card.visible:
		return "the card did not wait before opening"
	var probe := Control.new()
	_stage.add_child(probe)
	_card.watch_text(probe, "見出し", "説明", 0)
	probe.mouse_entered.emit()
	_card._process(0.0)
	if not _card.visible or _card.get_child(0).get_child(0).text != "見出し":
		return "a watched control with no delay did not open the card"
	if _card.mouse_filter != Control.MOUSE_FILTER_IGNORE:
		return "the card would take clicks"
	_card.watch_text(probe, "新しい見出し", "説明", 0)
	if _card.get_child(0).get_child(0).text != "新しい見出し":
		return "an open card did not follow new text"
	probe.mouse_exited.emit()
	if _card.visible:
		return "the card stayed after the pointer left"
	probe.free()
	return ""


func _needs_readings() -> String:
	var needs := SelfVitals.needs({"vitals": VITALS})
	if needs == null or [needs.sp, needs.max_sp, needs.hunger, needs.max_hunger] != [40, 60, 700, 1000] \
			or needs.hunger_tier != "normal" or needs.needs_food != true or needs.burden_tier != "normal" \
			or needs.burden_threshold_permille != 850:
		return "the agreed vitals did not read back"
	for edge: Dictionary in [{"sp": 0}, {"sp": 60}, {"hunger": 0, "hunger_tier": "starving"},
			{"hunger": 1000, "hunger_tier": "full"}, {"needs_food": false}, {"burden_tier": "overloaded"},
			{"burden_threshold_permille": 1}, {"burden_threshold_permille": 9999}]:
		if SelfVitals.needs({"vitals": _vitals(edge)}) == null:
			return "rejected the edge %s" % edge
	var carried := SelfVitals.carried({"bag": BAG})
	if carried == null or carried.weight_g != 2600 or carried.max_weight_g != 9000:
		return "the bag's weight did not read back"
	if SelfVitals.carried({"bag": BAG.merged({"weight_g": 12000}, true)}) == null:
		return "a bag over its limit is still a reading"
	var port := _port({"combatants": [OWN], "bag": BAG}, {"vitals": VITALS})
	var reading := SelfVitals.read(port)
	if reading.health == null or reading.needs == null or reading.carried == null:
		return "the port reading lost a part"
	return ""


func _needs_rejections() -> String:
	var missing := VITALS.duplicate()
	missing.erase("burden_tier")
	var no_threshold := VITALS.duplicate()
	no_threshold.erase("burden_threshold_permille")
	var cases := {
		"no snapshot": null,
		"a world without vitals": {"tick": 3},
		"null vitals": {"vitals": null},
		"vitals as a list": {"vitals": [40, 60]},
		"a missing key": {"vitals": missing},
		"an extra key": {"vitals": _vitals({"stamina": 40})},
		"a misspelt key": {"vitals": missing.merged({"burden": "normal"})},
		"sp as a float": {"vitals": _vitals({"sp": 40.0})},
		"max_sp as a string": {"vitals": _vitals({"max_sp": "60"})},
		"hunger as a bool": {"vitals": _vitals({"hunger": true})},
		"max_hunger as a float": {"vitals": _vitals({"max_hunger": 1000.0})},
		"needs_food as an int": {"vitals": _vitals({"needs_food": 1})},
		"a tier as a number": {"vitals": _vitals({"hunger_tier": 2})},
		"a display word for a tier": {"vitals": _vitals({"hunger_tier": "空腹"})},
		"an unknown hunger tier": {"vitals": _vitals({"hunger_tier": "starved"})},
		"an unknown burden tier": {"vitals": _vitals({"burden_tier": "heavy"})},
		"sp above its maximum": {"vitals": _vitals({"sp": 61})},
		"negative sp": {"vitals": _vitals({"sp": -1})},
		"a maximum sp of zero": {"vitals": _vitals({"sp": 0, "max_sp": 0})},
		"hunger above its maximum": {"vitals": _vitals({"hunger": 1001})},
		"negative hunger": {"vitals": _vitals({"hunger": -1})},
		"no burden threshold": {"vitals": no_threshold},
		"a threshold as a float": {"vitals": _vitals({"burden_threshold_permille": 850.0})},
		"a threshold of zero": {"vitals": _vitals({"burden_threshold_permille": 0})},
		"a threshold above the rules' range": {"vitals": _vitals({"burden_threshold_permille": 10000})},
		"a maximum hunger of zero": {"vitals": _vitals({"hunger": 0, "max_hunger": 0})},
	}
	for name: String in cases:
		if SelfVitals.needs(cases[name]) != null:
			return "read needs from %s" % name
		if cases[name] == null:
			continue
		_panel.refresh(_port({"items": []}, cases[name]))
		if _panel.visible:
			return "showed the panel for %s" % name
	var bags := {
		"no bag": {"items": []},
		"a bag that is not a dictionary": {"bag": [2600, 9000]},
		"a float weight": {"bag": BAG.merged({"weight_g": 2600.0}, true)},
		"a missing limit": {"bag": {"weight_g": 2600}},
		"a limit of zero": {"bag": BAG.merged({"max_weight_g": 0}, true)},
		"a negative weight": {"bag": BAG.merged({"weight_g": -1}, true)},
	}
	for name: String in bags:
		if SelfVitals.carried(bags[name]) != null:
			return "read a load from %s" % name
	return ""


func _sp_and_food() -> String:
	_needs(_vitals({"sp": 22, "hunger": 640}))
	if not _panel.visible or _panel.hp_value.is_visible_in_tree():
		return "vitals without health did not show the needs rows alone"
	if _panel.sp_value.text != "22 / 60" or _panel.sp_bar.value != 22 or _panel.sp_bar.maximum != 60:
		return "SP shows %s" % _panel.sp_value.text
	if _panel.sp_bar.custom_minimum_size.y != 14 or _panel.sp_bar.fill != Color("3a7ec2"):
		return "the SP gauge is not v1's blue 14 px gauge"
	var row := _panel.sp_bar.get_parent() as Control
	if (row.get_child(0) as TextureRect).texture != UiStyle.voxel_texture("emblem_mana"):
		return "the SP row does not carry v1's mana emblem"
	if _panel.hunger_bar.value != 640 or _panel.hunger_bar.maximum != 1000 or _panel.hunger_value.text != "通常":
		return "food shows %s at %s" % [_panel.hunger_value.text, _panel.hunger_bar.value]
	if _panel.hunger_bar.custom_minimum_size != Vector2(72, 8):
		return "the food gauge is not v1's 72x8 gauge"
	_needs(_vitals({"sp": 30, "hunger": 640}))
	if _panel.sp_bar.particle_count() == 0:
		return "an SP rise drew no grains in"
	return ""


## Each tier keeps v1's name and gauge colours; the name turns rose at a quarter or less.
func _food_tiers() -> String:
	var tiers := {
		"full": [900, "満腹", Color("c68e32"), UiStyle.STONE_LIGHT],
		"normal": [251, "通常", Color("c68e32"), UiStyle.STONE_LIGHT],
		"hungry": [250, "空腹", Color("c67228"), UiStyle.ROSE],
		"starving": [40, "飢餓", Color("bc3b32"), UiStyle.ROSE],
	}
	for tier: String in tiers:
		var row: Array = tiers[tier]
		_needs(_vitals({"hunger": row[0], "hunger_tier": tier}))
		if _panel.hunger_value.text != row[1] or _panel.hunger_bar._col_mid != row[2]:
			return "%s shows %s in %s" % [tier, _panel.hunger_value.text, _panel.hunger_bar._col_mid]
		if _panel.hunger_value.get_theme_color("font_color") != row[3]:
			return "%s at %d is coloured %s" % [tier, row[0], _panel.hunger_value.get_theme_color("font_color")]
	return ""


func _no_food() -> String:
	_needs(_vitals({"needs_food": false}))
	if _panel.hunger_bar.visible or _panel.hunger_value.text != "食事不要":
		return "a body without hunger shows %s" % _panel.hunger_value.text
	_needs(_vitals({"hunger": 500}))
	if not _panel.hunger_bar.visible or _panel.hunger_bar.particle_count() != 0:
		return "the food gauge did not come back still"
	return ""


func _load() -> String:
	for tier: String in SelfVitals.BURDEN_TIERS:
		_needs(_vitals({"burden_tier": tier}), BAG)
		var look := EncumbranceView.style(tier)
		if not _panel.weight_pill.visible or _panel.weight_value.text != "2.6s / 9.0s":
			return "%s load shows %s" % [tier, _panel.weight_value.text]
		if _panel.weight_value.get_theme_color("font_color") != look.pill_fg:
			return "%s load is not in v1's colour" % tier
		var icon := _panel.weight_pill.get_child(0).get_child(0) as TextureRect
		if icon.texture != UiStyle.voxel_texture(Widgets.weight_icon_name(tier)):
			return "%s load does not show v1's icon" % tier
		var text: Array = _panel.weight_pill.get_meta(InspectionCard.TEXT_META, [])
		if text.slice(0, 2) != [StatusPanel.LOAD_TITLE % look.pill_tag, StatusPanel.LOAD_TEXT]:
			return "%s load card reads %s" % [tier, text]
	if _panel.weight_pill.mouse_filter != Control.MOUSE_FILTER_STOP:
		return "the weight pill cannot be hovered"
	_needs(null, BAG)
	if _panel.weight_pill.visible or _panel.visible:
		return "a bag without the world's burden tier showed a load"
	_needs(VITALS, null)
	if _panel.weight_pill.visible:
		return "a tier without the bag showed a load"
	return ""


func _worn(id: int, slot: String, points: int, top: int, condition: String) -> Dictionary:
	return ContractTest.good_row(id).merged({"name": "鉄製の剣" if slot == "hand" else "鉄製の胸当て", "slot": slot,
			"equipped": true, "identified": true, "x": -1, "y": -1, "actions": ["unequip"],
			"durability": {"points": points, "max": top, "condition": condition}}, true)


## What is worn is marked while it is nearly worn out or broken, and only then: by a picture alone,
## in two and in another colour once it is broken.
func _gear_marks() -> String:
	var bag := BAG.merged({"max_slots": 16}, true)
	var shown := func(rows: Array) -> Dictionary:
		_needs(VITALS, bag.merged({"items": rows}, true))
		var out := {}
		for mark: Node in _panel.marks.get_children():
			out[String(mark.name)] = _condition(mark)
		return out
	var spare := _worn(3, "hand", 0, 40, "broken").merged({"equipped": false, "x": 0, "y": 0, "height": 1}, true)
	for case: Array in [
		[[], {}],
		[[_worn(1, "hand", 13, 40, "used"), _worn(2, "body", 35, 35, "good"), spare], {}],
		[[_worn(1, "hand", 12, 40, "worn")], {"hand": "worn"}],
		[[_worn(1, "hand", 0, 40, "broken"), _worn(2, "body", 9, 35, "worn")], {"hand": "broken", "body": "worn"}],
		[[_worn(2, "body", 0, 35, "broken")], {"body": "broken"}],
	]:
		if shown.call(case[0]) != case[1]:
			return "%s is marked %s" % [case[0], shown.call(case[0])]
	return "" if shown.call([]) == {} else "a mark stayed after the piece came off"


## "worn" or "broken" as `mark` shows it, or what is wrong with it.
static func _condition(mark: Node) -> String:
	var silhouette := UiStyle.voxel_texture(StatusPanel.GEAR_ICONS[String(mark.name)])
	if not mark is TextureRect or mark.get_child_count() > 0 or mark.has_meta(InspectionCard.TEXT_META):
		return "more than a picture"
	if mark.texture == MarkRow.piece(silhouette, false) and mark.modulate == StatusPanel.GEAR_TINT * UiStyle.WHEAT:
		return "worn"
	if mark.texture == MarkRow.piece(silhouette, true) and mark.modulate == StatusPanel.GEAR_TINT * UiStyle.ROSE:
		return "broken"
	return "neither worn nor broken"


## Every silhouette a mark can have falls into two parts that touch nowhere, not even at a corner, and
## loses no more than the crack.
func _broken_marks() -> String:
	for title: String in StatusPanel.GEAR_ICONS.values():
		var left := _voxels(MarkRow.piece(UiStyle.voxel_texture(title), true))
		var lost := _voxels(MarkRow.piece(UiStyle.voxel_texture(title), false)).size() - left.size()
		if lost < 1 or lost > MarkRow.VOXELS:
			return "%s loses %d voxels" % [title, lost]
		var parts: Array[int] = []
		while not left.is_empty():
			var open := [left.keys()[0]]
			var size := 0
			while not open.is_empty():
				var at: Vector2i = open.pop_back()
				if left.erase(at):
					size += 1
					for step in 9:
						open.append(at + Vector2i(step % 3 - 1, step / 3 - 1))
			parts.append(size)
		if parts.size() < 2 or parts.filter(func(size: int) -> bool: return size >= 6).size() != 2:
			return "%s breaks into parts of %s voxels" % [title, parts]
	return ""


## Where a picture made of voxels has one.
static func _voxels(picture: Texture2D) -> Dictionary:
	var image := picture.get_image()
	var voxel := image.get_width() / MarkRow.ROOM
	var found := {}
	for row in MarkRow.ROOM:
		for column in MarkRow.ROOM:
			if image.get_pixel(column * voxel, row * voxel).a > 0.0:
				found[Vector2i(column, row)] = true
	return found


## Any number of marks beside any word for the food: whole, side by side, alike, within the panel and
## clear of the food; at their full size while they fit. The panel grows for none of them, and those
## that stood there stay where they were as long as nothing has to shrink.
func _many_marks() -> String:
	var dice := RandomNumberGenerator.new()
	dice.seed = 120
	var picture := UiStyle.voxel_texture("sil_body")
	var least := INF
	for scene in 120:
		var needs := _vitals({"needs_food": false}) if scene % 5 == 4 else _vitals({"hunger_tier": ["full", "normal", "hungry", "starving"][scene % 5]})
		_needs(needs, BAG.merged({"max_slots": 16, "items": []}, true))
		await process_frame
		var bare := _panel.get_combined_minimum_size()
		var count := dice.randi_range(1, 12)
		var stood := Rect2()
		for i in count:
			_panel.marks.put("ailment%d" % i, picture)
			if i < 2:
				await process_frame
				var first: Rect2 = _panel.marks.get_child(0).get_global_rect()
				if i > 0 and first != stood:
					return "the first mark moves from %s to %s" % [stood, first]
				stood = first
		await process_frame
		var what := "%d marks beside %s" % [count, _panel.hunger_value.text]
		if _panel.get_combined_minimum_size() != bare:
			return "%s make the panel %s from %s" % [what, _panel.get_combined_minimum_size(), bare]
		var ends := _panel.hunger_value.get_global_rect().end.x
		var side: float = _panel.marks.get_child(0).size.x
		var from_left := _panel.marks.get_children()
		from_left.reverse()
		for mark: Control in from_left:
			var rect := mark.get_global_rect()
			if rect.size != Vector2(side, side) or rect.position.x < ends \
					or rect.end.x > _panel.marks.get_global_rect().end.x \
					or rect.position.y <= _panel.sp_bar.get_global_rect().end.y or rect.end.y >= _panel.weight_pill.get_global_rect().position.y:
				return "%s: one stands at %s, the one before ends at %s" % [what, rect, ends]
			ends = rect.end.x + 1.0
		# One pixel more would not fit.
		if side > MarkRow.SIDE or side < MarkRow.SIDE and (side + 1.0) * (count + MarkRow.GAP * (count - 1)) <= _panel.marks.size.x:
			return "%s are %s wide in %s" % [what, side, _panel.marks.size.x]
		least = minf(least, side)
		for i in count:
			_panel.marks.take("ailment%d" % i)
	print("12 marks or fewer are %s px or more" % least)
	return "" if least < MarkRow.SIDE else "no number of marks had to shrink"


## A purse shows alone and beside the load, an empty one as well; what is no whole sum shows nothing.
func _purse() -> String:
	var texts := {0: "0", 7: "7", 240: "240", 1025: "1,025", 41000: "41,000", 1234567: "1,234,567"}
	var port := _port({"items": []})
	for money: int in texts:
		port.money = money
		_panel.refresh(port)
		if not _panel.visible or not _panel.money_pill.visible or _panel.money_line.text() != texts[money]:
			return "%d shows %s" % [money, _panel.money_line.text()]
	for broken: Variant in [null, -1, 5.0, "5", true]:
		port.money = broken
		_panel.refresh(port)
		if _panel.visible:
			return "showed a purse for %s" % [broken]
	if _panel.money_pill.get_meta(InspectionCard.TEXT_META, []).slice(0, 2) != [StatusPanel.MONEY_TITLE, StatusPanel.MONEY_TEXT]:
		return "the purse does not explain itself"
	return ""


## A thousand grams read as 1s: in tenths from there, in up to two decimals below. Less never reads
## as 1.0s and more than nothing never as 0.0s. The rounded text never decides the tier: two loads
## that read alike keep the tiers the world gave.
func _weights() -> String:
	var texts := {0: "0.0s", 1: "0.01s", 14: "0.01s", 16: "0.02s", 50: "0.05s", 180: "0.18s",
			300: "0.3s", 994: "0.99s", 999: "0.99s", 1000: "1.0s", 1001: "1.0s",
			1049: "1.0s", 1051: "1.1s", 1999: "2.0s", 9999: "10.0s", 24000: "24.0s",
			26780: "26.8s", 29000: "29.0s"}
	for weight: int in texts:
		if EncumbranceView.grams(weight) != texts[weight]:
			return "%d g reads %s" % [weight, EncumbranceView.grams(weight)]
	for weight: int in range(1, 1000):
		var read := EncumbranceView.grams(weight).to_float()
		if read < 0.01 or read > 0.99 or absf(read * 1000.0 - weight) > 9.001:
			return "%d g reads %s" % [weight, EncumbranceView.grams(weight)]
	var loads := [
		[0, 29000, "normal", "0.0s / 29.0s"], [999, 29000, "normal", "0.99s / 29.0s"],
		[26780, 29000, "overburdened", "26.8s / 29.0s"], [300, 800, "normal", "0.3s / 0.8s"],
		# 849 and 850 thousandths of the limit.
		[16990, 20000, "normal", "17.0s / 20.0s"], [17000, 20000, "overburdened", "17.0s / 20.0s"],
	]
	for row: Array in loads:
		_needs(_vitals({"burden_tier": row[2]}), BAG.merged({"weight_g": row[0], "max_weight_g": row[1]}, true))
		if _panel.weight_value.text != row[3]:
			return "%d of %d g shows %s" % [row[0], row[1], _panel.weight_value.text]
		if _panel.weight_value.get_theme_color("font_color") != EncumbranceView.style(row[2]).pill_fg:
			return "%d of %d g is not coloured %s" % [row[0], row[1], row[2]]
	return ""


## The gauge's mark stands where the published rule counts overburdened, whatever the rule is and
## whether or not the body eats, and is left out without vitals or when the rule starts at a full bag or beyond it.
func _caution() -> String:
	var gauge := VoxelGauge.new()
	gauge.size = Vector2(202, 14)
	var marks := {1: 1.0, 400: 81.0, 820: 165.0, 850: 171.0, 999: 200.0, 1000: -1.0, 1001: -1.0, 9999: -1.0}
	var failure := ""
	for permille: int in marks:
		var needs := SelfVitals.needs({"vitals": _vitals({"burden_threshold_permille": permille})})
		gauge.threshold_ratio = EncumbranceView.caution_ratio(needs)
		var unfed := SelfVitals.needs({"vitals": _vitals({"burden_threshold_permille": permille, "needs_food": false})})
		if EncumbranceView.caution_ratio(unfed) != gauge.threshold_ratio:
			failure = "a body without hunger moves the mark at %d permille" % permille
			break
		if not is_equal_approx(gauge.threshold_x(), marks[permille]):
			failure = "a rule of %d permille marks %s, not %s" % [permille, gauge.threshold_x(), marks[permille]]
			break
	if failure == "":
		gauge.threshold_ratio = EncumbranceView.caution_ratio(SelfVitals.needs({"vitals": null}))
		if gauge.threshold_x() != -1.0:
			failure = "absent vitals marked %s" % gauge.threshold_x()
	gauge.free()
	return failure


## Health and needs come and go on their own; one never hides or invents the other.
func _rows_alone() -> String:
	_panel.refresh(_port(_objects([OWN]), {"vitals": null}))
	if not _panel.hp_value.is_visible_in_tree() or _panel.sp_value.is_visible_in_tree() \
			or _panel.hunger_value.is_visible_in_tree():
		return "health alone showed the needs rows"
	_panel.refresh(_port(_objects([OWN]), {"vitals": VITALS}))
	if not _panel.hp_value.is_visible_in_tree() or not _panel.sp_value.is_visible_in_tree():
		return "health and needs together did not both show"
	var sp := _panel.sp_bar
	_panel.refresh(_port(_objects([OWN]), {"vitals": _vitals({"sp": 99})}))
	if _panel.sp_value.is_visible_in_tree() or not _panel.hp_value.is_visible_in_tree():
		return "broken vitals hid health or kept SP"
	_panel.refresh(_port(_objects([OWN]), {"vitals": VITALS}))
	if _panel.sp_bar == sp:
		return "SP came back on the old gauge"
	return ""


func _needs_cards() -> String:
	_needs(VITALS)
	var expected := {
		_panel.sp_bar: [StatusPanel.SP_TITLE, StatusPanel.SP_TEXT],
		_panel.hunger_bar: [StatusPanel.FOOD_TITLE, StatusPanel.FOOD_TEXT],
	}
	for gauge: Control in expected:
		if gauge.get_meta(InspectionCard.TEXT_META, []).slice(0, 2) != expected[gauge]:
			return "%s does not explain itself" % gauge.name
	# A heavy load costs satiety only to a body that eats.
	for eats: bool in [true, false]:
		_needs(_vitals({"burden_tier": "overburdened", "needs_food": eats}), BAG)
		var said: String = _panel.weight_pill.get_meta(InspectionCard.TEXT_META, ["", ""])[1]
		if said.contains("満腹度") != eats:
			return "the load card of a body with needs_food %s says %s" % [eats, said]
	# Only effects the world has: no arts, magic or HP spent for missing SP until they exist.
	for text: String in [StatusPanel.SP_TEXT, StatusPanel.FOOD_TEXT, StatusPanel.LOAD_TEXT, StatusPanel.LOAD_TEXT_NO_FOOD]:
		for claim in ["戦技", "魔術", "不足分", "移動に消費"]:
			if text.contains(claim):
				return "a card claims %s" % claim
	return ""


func _mounted() -> String:
	# The stand-alone panel of the earlier cases would show through the captures.
	_stage.hide()
	var world := Wounded.new(ScriptedWorld.meadow(Vector2i(24, 24)), Vector2(12.5, 12.5))
	_drive = Driver.new(self, world)
	_drive.frame()
	await process_frame
	var panel: StatusPanel = _drive.view.status_panel
	var status: Label = _drive.view.get_node("Hud").get_child(0).get_node("Status")
	if panel.visible or status.position.y != 24.0:
		return "a world without published health showed the panel"
	world.combatants = [FOE, _own({"hp": 31, "max_hp": 36})]
	_drive.frame()
	await process_frame
	_drive.frame()
	if not panel.visible or panel.hp_value.text != "31 / 36":
		return "the mounted panel reads %s" % panel.hp_value.text
	if panel.position != Vector2(12, 12) or status.position.y != panel.get_rect().end.y + 12:
		return "the panel is at %s and the status lines at %s" % [panel.position, status.position]
	var issued: int = _drive.view.port.issued.size()
	_drive.click(MOUSE_BUTTON_LEFT, panel.get_global_rect().get_center())
	_drive.frame()
	if _drive.view.port.issued.slice(issued).any(func(c: Array) -> bool: return c[0] == "move_to"):
		return "a click on the panel sent the character walking"
	if not await _shot("hp_partial"):
		return "partial capture"
	for shot: Array in [["hp_full", 36], ["hp_damage", 12], ["hp_recovery", 27]]:
		world.combatants = [FOE, _own({"hp": shot[1], "max_hp": 36})]
		_drive.frame()
		if panel.hp_value.text != "%d / 36" % shot[1] or not await _shot(shot[0]):
			return "%s capture" % shot[0]
	world.vitals = _vitals({"sp": 22, "hunger": 230, "hunger_tier": "hungry", "burden_tier": "overburdened"})
	world.bag = BAG.merged({"weight_g": 7800}, true)
	world.purse = 1025
	_drive.frame()
	if panel.money_line.text() != "1,025":
		return "the mounted purse reads %s" % panel.money_line.text()
	if panel.sp_value.text != "22 / 60" or panel.hunger_value.text != "空腹" or panel.weight_value.text != "7.8s / 9.0s":
		return "the mounted needs read %s %s %s" % [panel.sp_value.text, panel.hunger_value.text, panel.weight_value.text]
	if status.position.y != panel.get_rect().end.y + 12:
		return "the status lines did not move below the taller panel"
	if not await _shot("status_needs"):
		return "needs capture"
	world.combatants = []
	world.vitals = null
	world.purse = null
	_drive.frame()
	if panel.visible or status.position.y != 24.0:
		return "the panel stayed after the world stopped publishing health and needs"
	return ""


## A panel drawn for the first time gives its load row a height only then, after that frame's
## refresh. The status lines follow in the same frame and stay there once the view steps again.
func _first_layout() -> String:
	var world := Wounded.new(ScriptedWorld.meadow(Vector2i(24, 24)), Vector2(12.5, 12.5))
	world.combatants = [_own({})]
	world.vitals = _vitals({"burden_tier": "overburdened"})
	world.bag = BAG.merged({"weight_g": 7800}, true)
	var own := Driver.new(self, world)
	var panel: StatusPanel = own.view.status_panel
	var status: Label = own.view.get_node("Hud").get_child(0).get_node("Status")
	own.frame()
	var refreshed := panel.get_rect().end.y
	await process_frame
	var seen := {"first layout": [panel.get_rect().end.y, status.position.y]}
	own.frame()
	await process_frame
	seen["settled"] = [panel.get_rect().end.y, status.position.y]
	await own.dispose()
	if seen["first layout"][0] <= refreshed:
		return "the first layout did not change the panel's height from %s, so it shows nothing" % refreshed
	for state: String in seen:
		if seen[state][1] != seen[state][0] + MARGIN:
			return "%s: the panel ends at %s and the status lines start at %s" % [state, seen[state][0], seen[state][1]]
	return ""


## RenderChecks.hud admits the full panel in its place. It refuses that panel moved, grown or
## scaled, anything the panel holds outside it, and any other HUD in the same spot whatever its
## name; the 32 x 32 it allows everything else is unchanged.
func _play_area() -> String:
	var view: Node3D = _drive.view
	var world: Wounded = view.world
	world.combatants = [FOE, _own({})]
	world.vitals = _vitals({"burden_tier": "overburdened"})
	world.bag = BAG.merged({"weight_g": 7800}, true)
	_drive.frame()
	await process_frame
	_drive.frame()
	var panel: StatusPanel = view.status_panel
	var hud: Control = panel.get_parent()
	var pill: Control = panel.weight_pill
	var at := panel.position
	var full := panel.size
	var pill_at := pill.position
	var failure := RenderChecks.hud(view)
	if failure != "":
		return "the panel in its place was refused: " + failure
	var place := "status panel out of its place"
	var content := "status panel content outside it"
	var restore := func() -> void:
		hud.scale = Vector2.ONE
		panel.scale = Vector2.ONE
		panel.position = at
		panel.size = full
		pill.position = pill_at
	for wrong: Array in [
		["moved right", place, func() -> void: panel.position.x += 2],
		["moved down", place, func() -> void: panel.position.y += 2],
		["in the middle", place, func() -> void: panel.position = Vector2(400, 300)],
		["too wide", place, func() -> void: panel.size.x += 2],
		["reaching the bag's gap", place, func() -> void: panel.size.y = BAG_TOP - BAG_GAP - MARGIN + 1],
		["drawn larger", place, func() -> void: panel.scale = Vector2(1.5, 1.5)],
		["on a larger HUD", place, func() -> void: hud.scale = Vector2(1.5, 1.5)],
		["with its load outside", content, func() -> void: pill.position.x += 200],
		["with its load below", content, func() -> void: pill.position.y += 30],
	]:
		wrong[2].call()
		failure = RenderChecks.hud(view)
		restore.call()
		if not failure.begins_with(wrong[1]):
			return "the panel %s got '%s'" % [wrong[0], failure]
		failure = RenderChecks.hud(view)
		if failure != "":
			return "the panel put back after %s was refused: %s" % [wrong[0], failure]
	var holder := Control.new()
	hud.add_child(holder)
	var middle := hud.size * 0.5
	for other: Array in [
		# [what, parent, name, area, the refusal expected]
		["a twin of the panel", holder, "StatusPanel", Rect2(at, full), "HUD covers play area"],
		["another HUD in the panel's corner", holder, "Other", Rect2(130, 100, 40, 40), "HUD covers play area"],
		["33 x 33 in the middle", holder, "Other", Rect2(middle, Vector2(33, 33)), "HUD covers play area"],
		["32 x 32 in the middle", holder, "Other", Rect2(middle, Vector2(32, 32)), ""],
		["the panel's own child in the middle", panel, "Other", Rect2(middle, Vector2(8, 8)), content],
	]:
		var patch := ColorRect.new()
		patch.name = other[2]
		patch.top_level = other[1] == panel
		other[1].add_child(patch)
		patch.position = other[3].position
		patch.size = other[3].size
		failure = RenderChecks.hud(view)
		patch.free()
		var expected: String = other[4]
		if (failure == "") != (expected == "") or not failure.begins_with(expected):
			holder.free()
			return "%s got '%s'" % [other[0], failure]
	holder.free()
	return ""


## With v1's scaling the panel keeps its place in logical units in every window, inside the
## screen, and with every row shown it leaves the bag its place below.
func _layout() -> String:
	var view: Node3D = _drive.view
	var world: Wounded = view.world
	world.combatants = [FOE, _own({})]
	# A bag at the shipped traveller's whole limit, the longest load a full bag shows.
	world.vitals = _vitals({"burden_tier": "overloaded"})
	# Both pieces in use marked.
	world.bag = BAG.merged({"weight_g": 29000, "max_weight_g": 29000, "max_slots": 16, "items": [
			_worn(1, "hand", 12, 40, "worn"), _worn(2, "body", 18, 60, "worn")]}, true)
	# Far more than a journey earns now.
	world.purse = 12345678
	var panel: StatusPanel = view.status_panel
	var hud: Control = panel.get_parent()
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	root.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND
	root.content_scale_size = BASE
	_drive.frame()
	await process_frame
	for pixels: Vector2i in [BASE, BASE * 2, Vector2i(1080, 640), Vector2i(600, 1000), Vector2i(520, 550), Vector2i(3440, 1440)]:
		root.size = pixels
		await process_frame
		_drive.frame(0.0)
		# The whole design area, or in a small window what ScreenScale keeps of it.
		var room := Vector2(BASE) / ScreenScale.factor(pixels, BASE)
		if hud.size.x < room.x - 1 or hud.size.y < room.y - 1:
			return "%s gives the HUD only %s logical units" % [pixels, hud.size]
		var covered := RenderChecks.hud(view)
		if covered != "":
			return "%s: %s" % [pixels, covered]
		var rect := panel.get_rect()
		if rect.position != Vector2(MARGIN, MARGIN) or not Rect2(Vector2.ZERO, hud.size).encloses(rect):
			return "%s puts the panel at %s of %s" % [pixels, rect, hud.size]
		if not panel.hp_value.is_visible_in_tree() or not panel.hunger_value.is_visible_in_tree() \
				or not panel.weight_pill.is_visible_in_tree():
			return "%s does not show every row" % pixels
		if panel.weight_value.text != "29.0s / 29.0s" \
				or not panel.get_global_rect().encloses(panel.weight_pill.get_global_rect()):
			return "%s puts the load %s at %s of %s" % [pixels, panel.weight_value.text,
					panel.weight_pill.get_global_rect(), panel.get_global_rect()]
		if panel.money_line.text() != "12,345,678" \
				or not panel.get_global_rect().encloses(panel.money_pill.get_global_rect()):
			return "%s puts the purse %s at %s of %s" % [pixels, panel.money_line.text(),
					panel.money_pill.get_global_rect(), panel.get_global_rect()]
		if panel.marks.get_child_count() != 2:
			return "%s shows %d marks" % [pixels, panel.marks.get_child_count()]
		for mark: Control in panel.marks.get_children():
			if not mark.is_visible_in_tree() or not panel.get_global_rect().encloses(mark.get_global_rect()):
				return "%s puts a mark at %s of %s" % [pixels, mark.get_global_rect(), panel.get_global_rect()]
		if rect.end.y + BAG_GAP > BAG_TOP:
			return "%s: the full panel ends at %s and reaches the bag at %s" % [pixels, rect.end.y, BAG_TOP]
		if pixels == BASE and not await _shot("status_layout"):
			return "layout capture"
	return ""


## Keeps the view as drawn, grains in flight included, when run with --capture.
func _shot(tag: String) -> bool:
	if not OS.get_cmdline_user_args().has("--capture"):
		return true
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image().save_png("/out/%s.png" % tag) == OK


## Steps the gauge by a fixed 0.1 s, since headless frames are too short and the run ends after
## 120 of them. A grain lives at most 1.03 s (50 columns rising in), so 2 s always settles.
func _settle() -> void:
	for i in 20:
		_panel.hp_bar._process(0.1)
