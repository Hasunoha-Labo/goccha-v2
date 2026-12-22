extends RefCounted
## The numbers behind the window over a fallen body or the ground, and behind G: how many cells the
## window opens with, how far G walks up to a thing and from how near the hand takes one
## (hundredths of a tile). Only the screen uses them; no record keeps them. The bridge reads the
## file as it reads every definition (crates/sim/definitions).

const PATH := "../content/ui/taking.json"

## The file read. Tests point it at their own.
static var file := ProjectSettings.globalize_path("res://").path_join(PATH)

var columns := 0
var rows := 0
var fewest_columns := 0
var walk_up_tiles := 0
var take_within_percent := 0
## What is wrong with the file, or "".
var error := ""


static func read() -> RefCounted:
	var numbers := new()
	var found: Dictionary = GocchaExplore.read_taking(FileAccess.get_file_as_string(file))
	for key: String in found:
		numbers.set(key, found[key])
	if numbers.error != "":
		numbers.error = "拾う窓の定義を確認してください。\n" + numbers.error
	return numbers
