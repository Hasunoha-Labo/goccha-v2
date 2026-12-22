extends RefCounted
## What each material looks like (#138), by the `material` an observation row tells of a piece:
## the one list its model, its picture and its name take their colours from. Only the screen uses
## it. The bridge reads the file as it reads every definition (crates/sim/definitions).

const WorldPort := preload("res://explore/world_port.gd")
const PATH := "../content/materials/looks.json"


class Look:
	extends RefCounted
	## The colours of a model's dark, middle and light greys.
	var shadow: Color
	var base: Color
	var light: Color
	## What the name of a piece is written in.
	var ink: Color
	var metallic := 0.0
	var roughness := 0.0
	## How much of its own colour it gives off.
	var glow := 0.0


## The file read. Tests point it at their own.
static var file := ProjectSettings.globalize_path("res://").path_join(PATH)
static var _looks: Dictionary[String, Look] = {}


## Reads the file anew and answers "", or what is wrong with it; then no material has a look.
static func read() -> String:
	_looks.clear()
	var found: Dictionary = WorldPort.looks(FileAccess.get_file_as_string(file))
	if found.has("error"):
		return "素材の色の定義を確認してください。\n" + found.error
	for material: String in found.looks:
		var row: Dictionary = found.looks[material]
		var look := Look.new()
		look.shadow = Color(row.shadow)
		look.base = Color(row.base)
		look.light = Color(row.light)
		look.ink = Color(row.name)
		look.metallic = row.metallic_percent / 100.0
		look.roughness = row.roughness_percent / 100.0
		look.glow = row.glow_percent / 100.0
		_looks[material] = look
	return ""


## Null for "" and for a material the file does not have.
static func of(material: String) -> Look:
	if _looks.is_empty():
		read()
	return _looks.get(material)


## The colour a name is written in: its material's, or `unknown` where none is told.
static func ink(material: String, unknown: Color) -> Color:
	var look := of(material)
	return unknown if look == null else look.ink
