extends PanelContainer
## v1's status panel (goccha ba6af630 src/view/hud_status_panel.gd) as far as the world
## reports it, in the clean HUD frame at the top left and in v1's order:
##
## - HP: the heart emblem, the red 14 px voxel gauge with its ticks and 2x2 grains, and the
##   exact "current / max".
## - SP: the blue mana emblem, the blue 14 px gauge and its "current / max".
## - Food: the food emblem, v1's 72x8 gauge painted by the hunger tier, and the tier's name,
##   rose at a quarter or less. A character that needs no food shows 食事不要 and no gauge.
## - Load: v1's weight pill, the burden tier's icon and colours with the bag's weight and limit.
## - Gear: a piece in use that is nearly worn out or broken, beside the food. v1 showed this only
##   in the bag; its part's silhouette and the gauge's words stand for it here.
## - Money: beside the load, as shop/money.gd shows every sum. v1 had it beside the name.
##
## Each row shows only while the world publishes its part (SelfVitals); the panel hides when
## none is published. The rows v1 had for name, level, combat values, stealth and
## conditions are left out until the world reports them. The cards describe only effects the
## world has.

const UiStyle := preload("res://explore/ui/ui_style.gd")
const VoxelGauge := preload("res://explore/ui/ui_voxel_gauge.gd")
const Widgets := preload("res://explore/ui/wave2_widgets.gd")
const EncumbranceView := preload("res://explore/ui/encumbrance_view.gd")
const SelfVitals := preload("res://explore/ui/self_vitals.gd")
const WorldPort := preload("res://explore/world_port.gd")
const InspectionCard := preload("res://explore/ui/inspection_card.gd")
const BagRows := preload("res://explore/inventory/bag_rows.gd")
const Durability := preload("res://explore/inventory/durability_gauge.gd")
const Money := preload("res://explore/shop/money.gd")
## The gauge's emblem, the small icons beside text, and the panel and readout widths, as v1
## set them at text scale 1.
const EMBLEM_SIZE := Vector2(14, 14)
const INLINE_ICON_SIZE := Vector2(13, 13)
const GEAR_ICON_SIZE := Vector2(15, 15)
## The silhouettes are drawn dark, for an empty socket.
const GEAR_TINT := Color(1.9, 1.9, 1.9)
const PANEL_WIDTH := 286.0
const READOUT_WIDTH := 58.0
const HP_TITLE := "HP　体力"
const HP_TEXT := "ダメージを受けると減り、0になると力尽きる。"
const SP_TITLE := "SP　スタミナ"
const SP_TEXT := "空腹のあいだ減っていく。"
const FOOD_TITLE := "満腹度"
const FOOD_TEXT := "時間とともに減り、重い荷を背負って歩くと多く減る。食事で回復する。空腹になるとSPが減り、飢餓ではHPも減る。"
const LOAD_TITLE := "積載重量（%s）"
const LOAD_TEXT := "重い荷を背負って歩くと、満腹度が多く減る。"
const LOAD_TEXT_NO_FOOD := "背負っている荷の重さと、背負える上限。"
const GEAR_ICONS := {"hand": "sil_rhand", "body": "sil_body"}
const GEAR_WORN := "傷んでいる。0になると壊れ、直すまで効果がなくなる。"
const GEAR_BROKEN := "壊れている。直すまで何の効果もない。"
const GEAR_MENDS := {"hand": "砥石か修理キットで直せる。", "body": "修理キットで直せる。"}
const MONEY_TITLE := "所持金"
const MONEY_TEXT := "品を売ると増え、買うと減る。倒れて街へ運ばれると、一部を礼拝堂に納める。"
## v1's names for the hunger tiers (ActorRules.HUNGER_LABELS) and for a body without hunger.
const HUNGER_LABELS := {"full": "満腹", "normal": "通常", "hungry": "空腹", "starving": "飢餓"}
const NO_FOOD := "食事不要"

var hp_bar: VoxelGauge
var hp_value: Label
var sp_bar: VoxelGauge
var sp_value: Label
var hunger_bar: VoxelGauge
var hunger_value: Label
var weight_pill: PanelContainer
var weight_value: Label
var money_pill: PanelContainer
var money_line := Money.new()
## The mark of each part in GEAR_ICONS: [pill, label].
var gear_marks: Dictionary[String, Array] = {}
## The bag the marks were read from.
var _bag: Variant
var _hp_row: HBoxContainer
var _sp_row: HBoxContainer
var _food_row: HBoxContainer
var _marks: HBoxContainer
var _pills: HFlowContainer
var _weight_icon: TextureRect
var _card: InspectionCard


func _init(card: InspectionCard) -> void:
	name = "StatusPanel"
	_card = card
	theme = UiStyle.build_theme()
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	add_theme_stylebox_override("panel", Widgets.frame_box("hud_panel_clean", Vector4i(16, 14, 16, 18)))
	custom_minimum_size.x = PANEL_WIDTH
	var column: VBoxContainer = UiStyle.vbox(self, 4)
	hp_value = _readout("HpValue")
	_hp_row = _gauge_row(column, "emblem_heart", hp_value)
	sp_value = _readout("SpValue")
	_sp_row = _gauge_row(column, "emblem_mana", sp_value)
	hunger_value = UiStyle.label("", UiStyle.STONE_LIGHT, 11)
	hunger_value.name = "HungerValue"
	# What is worn shares the food's line, which is short: one of its own would push the bag down.
	var shared := UiStyle.hbox(column, 4)
	_food_row = _gauge_row(shared, "emblem_food", hunger_value)
	_food_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_marks = UiStyle.hbox(shared, 2)
	_pills = HFlowContainer.new()
	_pills.name = "Pills"
	_pills.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_pills.add_theme_constant_override("h_separation", 4)
	_pills.add_theme_constant_override("v_separation", 3)
	column.add_child(_pills)
	_build_weight_pill()
	for slot: String in GEAR_ICONS:
		_build_gear_mark(slot)
	money_pill = _pill("MoneyPill", money_line)
	_card.watch_text(money_pill, MONEY_TITLE, MONEY_TEXT)
	_hp_row.visible = false
	_sp_row.visible = false
	_food_row.visible = false
	weight_pill.visible = false
	money_pill.visible = false
	_new_hp_gauge()
	_new_sp_gauge()
	_new_hunger_gauge()
	visible = false


## Shows what this frame's observation in `port` says about the character's own condition. A
## gauge that comes back after an absence starts at the new value, so a reload or a change of
## floor does not play a loss or a recovery that nobody saw.
func refresh(port: WorldPort) -> void:
	var reading := SelfVitals.read(port)
	_show_health(reading.health)
	_show_needs(reading.needs)
	_show_load(reading.carried, reading.needs)
	if port.objects.get("bag") != _bag:
		_bag = port.objects.get("bag")
		_show_gear(BagRows.read(_bag))
	money_pill.visible = reading.money != null
	if money_pill.visible:
		money_line.put(reading.money)
	visible = _hp_row.visible or _sp_row.visible or _food_row.visible or weight_pill.visible or money_pill.visible \
			or gear_marks.values().any(func(mark: Array) -> bool: return mark[0].visible)


func _show_health(health: SelfVitals.Health) -> void:
	if health == null:
		if _hp_row.visible:
			_hp_row.visible = false
			_new_hp_gauge()
		return
	_hp_row.visible = true
	hp_bar.set_value(health.hp, health.max_hp, "")
	hp_value.text = "%d / %d" % [health.hp, health.max_hp]


func _show_needs(needs: SelfVitals.Needs) -> void:
	if needs == null:
		if _sp_row.visible:
			_sp_row.visible = false
			_new_sp_gauge()
		if _food_row.visible:
			_food_row.visible = false
			_new_hunger_gauge()
		return
	_sp_row.visible = true
	sp_bar.set_value(needs.sp, needs.max_sp, "")
	sp_value.text = "%d / %d" % [needs.sp, needs.max_sp]
	_food_row.visible = true
	if not needs.needs_food:
		if hunger_bar.visible:
			_new_hunger_gauge()
		hunger_bar.visible = false
		hunger_value.text = NO_FOOD
		hunger_value.add_theme_color_override("font_color", UiStyle.STONE_LIGHT)
		return
	hunger_bar.visible = true
	var label: String = HUNGER_LABELS[needs.hunger_tier]
	Widgets.paint_hunger_gauge(hunger_bar, label)
	hunger_bar.set_value(needs.hunger, needs.max_hunger, "")
	hunger_value.text = label
	var low := needs.hunger * 4 <= needs.max_hunger
	hunger_value.add_theme_color_override("font_color", UiStyle.ROSE if low else UiStyle.STONE_LIGHT)


## v1's weight pill: the tier's icon and colours with the bag's weight. It needs both the bag
## and the world's burden tier; neither is guessed from the other. Only a body
## that eats pays for a heavy load, so only its card says so.
func _show_load(carried: SelfVitals.Carried, needs: SelfVitals.Needs) -> void:
	weight_pill.visible = carried != null and needs != null
	if not weight_pill.visible:
		return
	var look := EncumbranceView.style(needs.burden_tier)
	weight_value.text = "%s / %s" % [EncumbranceView.grams(carried.weight_g), EncumbranceView.grams(carried.max_weight_g)]
	weight_value.add_theme_color_override("font_color", look.pill_fg)
	_weight_icon.texture = UiStyle.voxel_texture(Widgets.weight_icon_name(needs.burden_tier))
	_card.watch_text(weight_pill, LOAD_TITLE % look.pill_tag, LOAD_TEXT if needs.needs_food else LOAD_TEXT_NO_FOOD)


## Nothing shows while what is worn is in fair shape.
func _show_gear(bag: BagRows.Bag) -> void:
	for slot: String in gear_marks:
		var row := bag.worn(slot)
		var pill: PanelContainer = gear_marks[slot][0]
		pill.visible = Durability.failing(row)
		if not pill.visible:
			continue
		var broken: bool = row.durability.condition == "broken"
		var readout: Label = gear_marks[slot][1]
		readout.text = Durability.WORDS.broken if broken else "%d/%d" % [row.durability.points, row.durability.max]
		var colour := UiStyle.ROSE if broken else UiStyle.WHEAT
		readout.add_theme_color_override("font_color", colour)
		pill.get_child(0).get_child(0).modulate = GEAR_TINT * colour
		_card.watch_text(pill, "%s　%s" % [row.name, Durability.caption(row.durability)], (GEAR_BROKEN if broken else GEAR_WORN) + GEAR_MENDS[slot])


func _build_gear_mark(slot: String) -> void:
	var readout := UiStyle.label("", UiStyle.WHEAT, 12, true)
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 3)
	row.add_child(UiStyle.voxel_icon(GEAR_ICONS[slot], GEAR_ICON_SIZE))
	row.add_child(readout)
	gear_marks[slot] = [_pill("GearMark_" + slot, row, _marks), readout]
	gear_marks[slot][0].visible = false


func _build_weight_pill() -> void:
	weight_value = UiStyle.label("", UiStyle.PARCHMENT, 12, true)
	weight_value.name = "WeightValue"
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 4)
	_weight_icon = UiStyle.voxel_icon(Widgets.weight_icon_name("normal"), INLINE_ICON_SIZE)
	row.add_child(_weight_icon)
	row.add_child(weight_value)
	weight_pill = _pill("WeightPill", row)


func _pill(title: String, row: Control, line: Container = _pills) -> PanelContainer:
	var pill := PanelContainer.new()
	pill.name = title
	pill.mouse_filter = Control.MOUSE_FILTER_STOP
	var empty := StyleBoxEmpty.new()
	empty.content_margin_left = 1
	empty.content_margin_right = 4
	empty.content_margin_top = 1
	empty.content_margin_bottom = 1
	pill.add_theme_stylebox_override("panel", empty)
	pill.add_child(row)
	line.add_child(pill)
	return pill


func _new_hp_gauge() -> void:
	hp_bar = _replace(hp_bar, _hp_row, VoxelGauge.new(Color("bc3b32"), 14), "HpGauge")
	Widgets.paint_hp_gauge(hp_bar)
	hp_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_card.watch_text(hp_bar, HP_TITLE, HP_TEXT)


func _new_sp_gauge() -> void:
	sp_bar = _replace(sp_bar, _sp_row, VoxelGauge.new(Color("3a7ec2"), 14), "SpGauge")
	Widgets.paint_sp_gauge(sp_bar)
	sp_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_card.watch_text(sp_bar, SP_TITLE, SP_TEXT)


func _new_hunger_gauge() -> void:
	hunger_bar = _replace(hunger_bar, _food_row, VoxelGauge.new(Color("c48630"), 8), "HungerGauge")
	hunger_bar.custom_minimum_size = Vector2(72, 8)
	hunger_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_card.watch_text(hunger_bar, FOOD_TITLE, FOOD_TEXT)


## Puts a fresh gauge between the row's emblem and readout in place of the old one.
static func _replace(old: VoxelGauge, row: HBoxContainer, gauge: VoxelGauge, title: String) -> VoxelGauge:
	if old != null:
		old.free()
	gauge.name = title
	row.add_child(gauge)
	row.move_child(gauge, 1)
	return gauge


static func _readout(title: String) -> Label:
	var readout := UiStyle.emphasis("", UiStyle.PARCHMENT)
	readout.name = title
	readout.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	readout.custom_minimum_size.x = READOUT_WIDTH
	return readout


static func _gauge_row(column: BoxContainer, emblem: String, readout: Label) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 5)
	row.add_child(UiStyle.voxel_icon(emblem, EMBLEM_SIZE))
	row.add_child(readout)
	column.add_child(row)
	return row
