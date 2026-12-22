extends RefCounted
## How a piece's durability looks: v1's gauge, words and colours (equipment_gauge.gd at 97d5acbc).
## Which condition a piece is in is Rust's to say; nothing here works it out from the numbers.

const Contract := preload("bag_rows.gd")
const UiStyle := preload("res://explore/ui/ui_style.gd")
const VoxelGauge := preload("res://explore/ui/ui_voxel_gauge.gd")
const WORDS := {"good": "良好", "used": "中古", "worn": "摩耗", "broken": "破損"}
## v1 ui_voxel_gauge.gd GREEN, YELLOW and RED.
const GREEN: Array[Color] = [Color("76d880"), Color("49a854"), Color("2b6c36")]
const YELLOW: Array[Color] = [Color("fae068"), Color("d8a028"), Color("906414")]
const RED: Array[Color] = [Color("e25c50"), Color("bc3b32"), Color("82221c")]
const PALETTES := {"good": GREEN, "used": YELLOW, "worn": RED, "broken": RED}


## Whether the piece needs mending soon or now.
static func failing(row: Contract.Row) -> bool:
	return row != null and row.durability.get("condition") in ["worn", "broken"]


## `left` is Contract.Row.durability, here and below.
static func caption(left: Dictionary) -> String:
	return "耐久 %d / %d　%s" % [left.points, left.max, WORDS[left.condition]]


## `text` is written over the gauge.
static func gauge(left: Dictionary, height: int, text := "") -> VoxelGauge:
	var bar := VoxelGauge.new(RED[1], height)
	var colours: Array = PALETTES[left.condition]
	bar.set_palette(colours[0], colours[1], colours[2])
	bar.set_value(left.points, left.max, text)
	return bar
