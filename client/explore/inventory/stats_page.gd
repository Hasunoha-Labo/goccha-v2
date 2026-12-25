extends HBoxContainer
## 手帳の「状態」の頁。v1 character_panel.gd（ba6af630）の欄を、同じ並びと大きさで全部置く。
## 欄の値は、世界が答えたもの（GocchaExplore.person、観測、着けられる部位）だけを出す。世界がまだ
## 知らない欄は薄い「—」で、値が来た時に点く。欄ごとの鍵は下の表にあり、規則を足す人は同じ鍵で
## person に値を入れればよい。ここでは何も計算しない。
## v1 と違う所：戦いは厚さ・硬さ・勢いで決まるので、PV の所に守り、貫通の所に一撃の硬さ、行動の所に
## 一撃の時間を置く。能力の下の棒は次の一つまでの伸びで、何に効くかは v1 と同じく札で読む。

const Contract := preload("bag_rows.gd")
const Chrome := preload("folio_chrome.gd")
const Durability := preload("durability_gauge.gd")
const Items := preload("item_text.gd")
const InspectionCard := preload("res://explore/ui/inspection_card.gd")
const Money := preload("res://explore/shop/money.gd")
const SelfVitals := preload("res://explore/ui/self_vitals.gd")
const VoxelGauge := preload("res://explore/ui/ui_voxel_gauge.gd")
const EncumbranceView := preload("res://explore/ui/encumbrance_view.gd")
const StatusPanel := preload("res://explore/ui/status_panel.gd")
const UiStyle := preload("res://explore/ui/ui_style.gd")
const Wave2Widgets := preload("res://explore/ui/wave2_widgets.gd")
const WorldPort := preload("res://explore/world_port.gd")

const PAGE_WIDTH := 396.0
const SPREAD := PAGE_WIDTH * 2.0 + Chrome.SPINE_WIDTH
const NONE := "—"
## 規則がまだ無い欄の薄さ。v1 の空きの部位と同じ見た目になる。
const UNLIT := Color(0.86, 0.84, 0.82, 0.5)
## 世界の能力名 → [絵, 名前]。v1 の並び。
const ABILITIES := {
	"strength": ["str", "筋力"], "dexterity": ["dex", "器用"], "vitality": ["vit", "耐久"],
	"perception": ["per", "感覚"], "intellect": ["int", "知性"], "charisma": ["cha", "魅力"],
}
const GROWTH_GAUGE := [Color("f6d77a"), Color("d3a13c"), Color("8a621c")]
## 棒 → [絵, 名前]。
const BODY := {"hp": ["emblem_heart", "HP"], "sp": ["emblem_mana", "SP"], "food": ["emblem_food", "満腹"], "load": ["weight_normal", "重量"]}
## v1 の部位と並び：[名前, 影絵, 世界の部位]。世界の部位が BagContract.WORN_SLOTS に入ると点く。
const PLACES := [["頭", "head", "head"], ["首", "neck", "neck"], ["背", "back", "back"], ["胴", "body", "body"],
	["右手", "rhand", "hand"], ["右籠手", "hands", "gauntlet"], ["右指", "ring", "ring"], ["左手", "lhand", "offhand"],
	["左籠手", "hands", "gauntlet_left"], ["左指", "ring", "ring_left"], ["足", "feet", "feet"]]
## 品の行に出す、その品が足すもの。武器の硬さと時間は戦闘のマスにある。
const ADDS := {"force": "勢い", "reach": "間合い", "thickness": "厚さ", "hardness": "硬さ"}
## v1 の戦闘の八つのマス：[名前, person の鍵, 数の色]。
const FIGHT := [["守り", "cover", UiStyle.PARCHMENT], ["DV", "evasion", UiStyle.PARCHMENT],
	["魔力", "magic_power", UiStyle.SKY_LIGHT], ["魔防", "magic_guard", UiStyle.SKY_LIGHT],
	["命中", "accuracy", UiStyle.WHEAT], ["一撃の硬さ", "blow", UiStyle.HARVEST],
	["会心", "critical_permille", UiStyle.WHEAT], ["一撃の時間", "blow_time", UiStyle.PARCHMENT]]
## person.skills の鍵 → 名前と棒の色。値は {level, progress: Vector2i}。
const SKILLS := {"melee": ["近接", Color("b3423e")], "ranged": ["射撃", Color("7da356")], "magic": ["魔術", Color("3d6e8f")],
	"survival": ["生存", Color("bd8148")], "stealth": ["隠密", Color("5c7a89")], "craft": ["工作", Color("b89652")],
	"trade": ["交易", Color("dba228")]}

## 外見キー → 品の絵（無ければ null）。
var icon_for: Callable
## 能力の札。無ければ札を出さない。
var card: InspectionCard
## 世界の部位 → その行。
var _gear := {}
var _bars := {}
var _load_icon: TextureRect
var _money: Money
var _when: Label
var _place_name := ""


func _init() -> void:
	name = "StatsPage"
	mouse_filter = MOUSE_FILTER_PASS
	add_theme_constant_override("separation", 0)


func show_person(bag: Contract.Bag, person: Dictionary) -> void:
	UiStyle.clear_children(self)
	_gear.clear()
	var left := _page()
	_identity(left, person)
	_body(left)
	left.add_child(Wave2Widgets.section_heading("装備"))
	var places := _grid(left, 2, 5, 3)
	for place: Array in PLACES:
		var known: bool = place[2] in BagContract.WORN_SLOTS
		var row := _place(place, known, bag.worn(place[2]) if known else null)
		places.add_child(row)
		if known:
			_gear[place[2]] = row
	var plaques := UiStyle.hbox(left, 6)
	for plaque: Array in [["所属", "allegiance"], ["野営地", "camp"]]:
		var well := _well(plaque[0], str(person.get(plaque[1], NONE)), person.has(plaque[1]), UiStyle.PARCHMENT, 11)
		well.name = (plaque[1] as String).capitalize()
		plaques.add_child(well)

	add_child(Chrome.Spine.new())

	var right := _page()
	right.add_theme_constant_override("separation", 7)
	right.add_child(Wave2Widgets.section_heading("戦闘"))
	var fight := _grid(right, 4, 4, 4)
	for cell: Array in FIGHT:
		var told := fought(cell[1], person)
		var well := _well(cell[0], told[0], told[2], cell[2], told[3])
		well.name = (cell[1] as String).to_pascal_case()
		if told[1] != "":
			var beside := UiStyle.label(told[1], UiStyle.STONE_LIGHT, 10)
			beside.name = "Sub"
			well.find_child("Value", true, false).get_parent().add_child(beside)
			beside.size_flags_vertical = SIZE_SHRINK_END
		fight.add_child(well)
	right.add_child(Wave2Widgets.section_heading("基礎能力"))
	var abilities := _grid(right, 3, 5, 5)
	for ability: String in ABILITIES:
		abilities.add_child(_ability(ability, person))
	right.add_child(Wave2Widgets.section_heading("熟練度"))
	var skills := _grid(right, 3, 4, 4)
	for skill: String in SKILLS:
		skills.add_child(_skill(skill, person.get("skills", {}).get(skill, {})))
	var perks: Variant = person.get("perks")
	right.add_child(Wave2Widgets.section_heading("習得済みパーク" + ("" if perks == null else " %d" % perks.size())))
	var learned := UiStyle.label(NONE if perks == null else "、".join(PackedStringArray(perks)), UiStyle.INK_5, 11)
	learned.name = "Perks"
	learned.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	learned.custom_minimum_size.x = PAGE_WIDTH
	learned.modulate = UNLIT if perks == null else Color.WHITE
	right.add_child(learned)


## 戦闘のマスの [数, 脇の小さな字, 点くか, 字の大きさ]。着けている品が分からなければ、そう言う。
static func fought(key: String, person: Dictionary) -> Array:
	match key:
		"cover", "blow", "blow_time":
			var stats: Dictionary = person.get("blow" if key == "blow_time" else key, {})
			if stats.is_empty():
				return ["未鑑定", "", true, 12] if person.has("points") else [NONE, "", false, 16]
			if key == "blow":
				return [str(stats.hardness), "", true, 16]
			if key == "blow_time":
				return [Items.seconds(stats.windup_ticks).trim_suffix(" 秒") + "+" + Items.seconds(stats.recovery_ticks).trim_suffix(" 秒"), "秒", true, 13]
			return ["なし", "", true, 12] if stats.thickness == 0 else [Items.millimetres(stats.thickness), "硬%d" % stats.hardness, true, 13]
	if not person.has(key):
		return [NONE, "", false, 16]
	match key:
		"accuracy":
			return ["%+d" % person[key], "", true, 16]
		"critical_permille":
			return ["%.1f%%" % (person[key] / 10.0), "", true, 16]
	return [str(person[key]), "", true, 16]


## 今の体の具合、所持金、日付と場所。世界が知らせていないものは薄い「—」のまま。
func show_body(port: WorldPort) -> void:
	if _bars.is_empty():
		return
	var reading := SelfVitals.read(port)
	var needs := reading.needs
	_fill("hp", reading.health != null, func() -> Array: return [reading.health.hp, reading.health.max_hp])
	_fill("sp", needs != null, func() -> Array: return [needs.sp, needs.max_sp])
	_fill("food", needs != null and needs.needs_food, func() -> Array: return [needs.hunger, needs.max_hunger])
	var carried := reading.carried
	_fill("load", carried != null and needs != null, func() -> Array:
		return [carried.weight_g, carried.max_weight_g, "%s / %s" % [EncumbranceView.grams(carried.weight_g), EncumbranceView.grams(carried.max_weight_g)]])
	if needs != null:
		Wave2Widgets.paint_hunger_gauge(_bars.food, StatusPanel.HUNGER_LABELS[needs.hunger_tier])
		var colours: Array = EncumbranceView.style(needs.burden_tier).gauge
		_bars.load.set_palette(colours[0], colours[1], colours[2])
		_bars.load.threshold_ratio = EncumbranceView.caution_ratio(needs)
		_load_icon.texture = UiStyle.voxel_texture(Wave2Widgets.weight_icon_name(needs.burden_tier))
	_money.visible = reading.money != null
	if _money.visible:
		_money.put(reading.money)
	var clock: Variant = port.snapshot.get("clock")
	var day := NONE if clock == null else "%d年%d月%d日" % [clock.year, clock.month, clock.day]
	_when.text = "%s · %s" % [day, _place_name]


func _fill(bar: String, known: bool, read: Callable) -> void:
	var gauge: VoxelGauge = _bars[bar]
	gauge.get_parent().modulate = Color.WHITE if known else UNLIT
	var now: Array = read.call() if known else [0, 1, NONE]
	gauge.set_value(now[0], now[1], now[2] if now.size() > 2 else "%d / %d" % now)


func _identity(under: Control, person: Dictionary) -> void:
	var row := UiStyle.hbox(under, 8)
	row.add_child(UiStyle.voxel_icon("crest_hero", Vector2(30, 30)))
	var words := UiStyle.vbox(row, 0)
	words.size_flags_horizontal = SIZE_EXPAND_FILL
	var line := UiStyle.hbox(words, 6)
	for part: Array in [["name", "%s", UiStyle.PARCHMENT, 14], ["level", "Lv.%s", UiStyle.SKY_LIGHT, 12]]:
		var known: bool = person.has(part[0])
		var label := UiStyle.label(part[1] % (str(person[part[0]]) if known else NONE), part[2], part[3], true)
		label.name = (part[0] as String).capitalize()
		label.modulate = Color.WHITE if known else UNLIT
		line.add_child(label)
	_place_name = str(person.get("place", NONE))
	_when = UiStyle.label("", UiStyle.STONE_LIGHT, 11)
	_when.name = "When"
	words.add_child(_when)
	_money = Money.new(UiStyle.GOLD, 14)
	_money.size_flags_vertical = SIZE_SHRINK_CENTER
	row.add_child(_money)


func _body(under: Control) -> void:
	_bars.clear()
	var column := UiStyle.vbox(under, 2)
	for bar: String in BODY:
		var row := UiStyle.hbox(column, 5)
		var icon := UiStyle.voxel_icon(BODY[bar][0], Vector2(13, 13))
		row.add_child(icon)
		if bar == "load":
			_load_icon = icon
		var title := UiStyle.label(BODY[bar][1], UiStyle.STONE_LIGHT, 10, true)
		title.custom_minimum_size.x = 26.0
		row.add_child(title)
		var gauge := VoxelGauge.new(UiStyle.GOLD, 12)
		gauge.size_flags_horizontal = SIZE_EXPAND_FILL
		gauge.name = bar.capitalize() + "Bar"
		row.add_child(gauge)
		_bars[bar] = gauge
	Wave2Widgets.paint_hp_gauge(_bars.hp)
	Wave2Widgets.paint_sp_gauge(_bars.sp)


## 着けている品の部位で、at の下にあるもの。無ければ ""。
func slot_at(at: Vector2) -> String:
	for slot: String in _gear:
		if is_visible_in_tree() and _gear[slot].get_global_rect().has_point(at):
			return slot
	return ""


## その能力が今どれだけ効いているか [何に, どれだけ]。まだ何にも効かない能力なら空。
static func worth(ability: String, person: Dictionary) -> Array:
	match ability:
		"strength" when person.has("most_load_g"):
			return ["持てる重さ", EncumbranceView.grams(person.most_load_g)]
		"vitality" when person.has("recovery_per_hour"):
			return ["体力の回復", "%d / 時" % person.recovery_per_hour]
		"perception", "intellect" when person.has("appraisal"):
			return ["鑑定", "+%d%%" % person.appraisal[ability]]
	return []


func _page() -> VBoxContainer:
	var page := UiStyle.vbox(self, 4)
	page.custom_minimum_size.x = PAGE_WIDTH
	return page


static func _grid(under: Control, columns: int, across: int, down: int) -> GridContainer:
	var grid := GridContainer.new()
	grid.columns = columns
	grid.mouse_filter = MOUSE_FILTER_PASS
	grid.size_flags_horizontal = SIZE_EXPAND_FILL
	grid.add_theme_constant_override("h_separation", across)
	grid.add_theme_constant_override("v_separation", down)
	under.add_child(grid)
	return grid


## v1 の彫り込みのマス。どの列も同じ幅にするため、中の字の幅では広がらない。
static func _well(title: String, value: String, lit: bool, ink: Color, size_px: int, picture := "") -> PanelContainer:
	var well := Wave2Widgets.carved_well(title, value, ink if lit else UiStyle.STONE_LIGHT, "", picture)
	(well.find_child("Value", true, false) as Label).add_theme_font_size_override("font_size", size_px)
	well.custom_minimum_size.x = 1.0
	well.modulate = Color.WHITE if lit else UNLIT
	return well


func _ability(ability: String, person: Dictionary) -> Control:
	var points: Dictionary = person.get("points", {})
	var lit := points.has(ability)
	var well := _well(ABILITIES[ability][1], str(points[ability]) if lit else NONE, lit, UiStyle.PARCHMENT, 16, ABILITIES[ability][0])
	well.name = ability.capitalize()
	var gauge := VoxelGauge.new(UiStyle.GOLD, 6)
	gauge.name = "Growth"
	gauge.size_flags_horizontal = SIZE_EXPAND_FILL
	gauge.set_palette(GROWTH_GAUGE[0], GROWTH_GAUGE[1], GROWTH_GAUGE[2])
	well.find_child("Value", true, false).get_parent().get_parent().add_child(gauge)
	var towards: Vector2i = person.get("progress", {}).get(ability, Vector2i.ZERO)
	# 成長の規則があり、もう上がらない能力は満ちたまま。成長の規則が無い間は空のまま。
	gauge.set_value(towards.x if towards.y > 0 else int(lit and person.has("progress")), maxi(towards.y, 1))
	if lit and card != null:
		var lines := PackedStringArray()
		var effect := worth(ability, person)
		if not effect.is_empty():
			lines.append("%s　%s" % effect)
		if towards.y > 0:
			lines.append("次の1点まで　%d / %d" % [towards.x, towards.y])
		card.watch_text(well, "%s　%d" % [ABILITIES[ability][1], points[ability]], "\n".join(lines))
	return well


func _skill(skill: String, own: Dictionary) -> Control:
	var cell := PanelContainer.new()
	cell.name = skill.capitalize()
	cell.mouse_filter = MOUSE_FILTER_IGNORE
	cell.size_flags_horizontal = SIZE_EXPAND_FILL
	cell.add_theme_stylebox_override("panel", Wave2Widgets.frame_box("plate_carved", Vector4i(6, 4, 6, 7)))
	cell.modulate = UNLIT if own.is_empty() else Color.WHITE
	var column := UiStyle.vbox(cell, 3)
	var line := UiStyle.hbox(column, 4)
	var title := UiStyle.label(SKILLS[skill][0], UiStyle.PARCHMENT, 11, true)
	title.size_flags_horizontal = SIZE_EXPAND_FILL
	line.add_child(title)
	line.add_child(UiStyle.label(NONE if own.is_empty() else "Lv.%d" % own.level, UiStyle.WHEAT, 11, true))
	var gauge := VoxelGauge.new(SKILLS[skill][1], 8)
	gauge.size_flags_horizontal = SIZE_EXPAND_FILL
	column.add_child(gauge)
	if not own.is_empty():
		gauge.set_value(own.progress.x, own.progress.y)
	return cell


func _place(place: Array, known: bool, worn: Contract.Row) -> Control:
	var well := PanelContainer.new()
	well.name = "Worn" + (place[2] as String).to_pascal_case()
	well.mouse_filter = MOUSE_FILTER_PASS
	well.size_flags_horizontal = SIZE_EXPAND_FILL
	well.custom_minimum_size = Vector2((PAGE_WIDTH - 5.0) / 2.0, 0.0)
	well.add_theme_stylebox_override("panel", Wave2Widgets.frame_box("plate_carved", Vector4i(5, 3, 6, 6)))
	var row := UiStyle.hbox(well, 6)
	var pit := Panel.new()
	pit.mouse_filter = MOUSE_FILTER_IGNORE
	pit.custom_minimum_size = Vector2(36, 36)
	pit.size_flags_vertical = SIZE_SHRINK_CENTER
	pit.add_theme_stylebox_override("panel", UiStyle.voxel_box("socket_pit", 8, 3, 3))
	row.add_child(pit)
	var words := UiStyle.vbox(row, 1)
	words.size_flags_horizontal = SIZE_EXPAND_FILL
	words.size_flags_vertical = SIZE_SHRINK_CENTER
	if worn == null:
		var shadow := UiStyle.voxel_icon("sil_" + place[1], Vector2.ZERO)
		UiStyle.fill_parent(shadow, 6.0)
		pit.add_child(shadow)
		words.add_child(UiStyle.label(place[0], UiStyle.STONE_LIGHT, 11, true))
		words.add_child(UiStyle.label("空き" if known else NONE, UiStyle.STONE_LIGHT, 11))
		if not known:
			well.modulate = UNLIT
		return well
	var look: Texture2D = icon_for.call(worn.look, worn.material, worn.slot, worn.broken) if worn.look != "" else null
	if look != null:
		var icon := UiStyle.fixed_icon(look)
		UiStyle.fill_parent(icon, 4.0)
		pit.add_child(icon)
	var line := UiStyle.hbox(words, 6)
	line.add_child(UiStyle.label(place[0], UiStyle.STONE_LIGHT, 11, true))
	var title := UiStyle.clipped_label(Items.title(worn), Items.ink(worn, UiStyle.PARCHMENT), 12, true)
	title.size_flags_horizontal = SIZE_EXPAND_FILL
	line.add_child(title)
	if not worn.durability.is_empty():
		var left := Durability.gauge(worn.durability, 6)
		left.custom_minimum_size.x = 0.0
		left.size_flags_horizontal = SIZE_EXPAND_FILL
		words.add_child(left)
	var facts := UiStyle.hbox(words, 8)
	facts.name = "Facts"
	for fact: String in ADDS:
		if worn.gear.has(fact) and not (fact == "hardness" and worn.gear.has("force")):
			var pair := UiStyle.hbox(facts, 3)
			pair.add_child(UiStyle.label(ADDS[fact], UiStyle.STONE_LIGHT, 10))
			pair.add_child(UiStyle.label(_told(fact, worn.gear[fact]), UiStyle.WHEAT, 10, true))
	return well


static func _told(fact: String, value: int) -> String:
	match fact:
		"reach":
			return Items.metres(value)
		"thickness":
			return Items.millimetres(value)
	return str(value)
