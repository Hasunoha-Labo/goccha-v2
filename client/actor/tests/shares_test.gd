extends SceneTree
## Whatever is divided among scripts (shares.gd), in any folder, is tried once by one of them, however much it is, and a
## script that has a share does nothing else than the first. A trial of bodies has each one it is for (WHOM), and no
## script more of them than it has time for. What the list of another test has to hold is not told here: a function that
## is no longer in any is told by `godot.py check-tests`, a value such as a weapon by nobody.

const Bodies := preload("res://actor/creature_bodies.gd")
const CombatGear := preload("res://actor/combat_gear.gd")
const Shares := preload("res://actor/tests/shares.gd")
const FOLDER := "res://actor/tests"
## Up to so many cases for each script are divided to see that none is lost.
const EACH := 2
## The hero with nothing in the hand and with every weapon.
const HANDS := "hands"
## Whom each divided trial has to have: every body whose row says so, or with "" every one, and who has no row; or HANDS.
const WHOM := {
	"creature_joins_test.gd": ["", []],
	"struck_sway_test.gd": ["", ["hero"]],
	"crouch_test.gd": [HANDS, []],
	"pace_lean_test.gd": [HANDS, []],
	"many_legs_clear_test.gd": ["gait", []],
	"many_legs_joins_test.gd": ["gait", []],
	"many_legs_solid_test.gd": ["gait", []],
	"many_legs_turn_test.gd": ["gait", []],
	"many_legs_walk_test.gd": ["gait", []],
	"monsters_moves_test.gd": ["rounds", []],
}


func _initialize() -> void:
	var failures: Array[String] = []
	var divided := []
	var firsts := {}
	for path in _tests("res://"):
		var shares := path.trim_suffix("_test.gd").rsplit("_", true, 1)[-1].is_valid_int() or "Shares." in FileAccess.get_file_as_string(path)
		if shares and path != get_script().resource_path:
			firsts[Shares.scripts(path)[0]] = true
	for path: String in firsts:
		var file := path.get_file()
		var text := FileAccess.get_file_as_string(path)
		failures.append_array(_lost(path))
		if path.get_base_dir() != FOLDER:
			if not "Shares.mine(get_script(), " in text:
				failures.append("%s has to go by Shares.mine" % path)
			continue
		divided.append(file)
		if not "\tShares.run(self, _trial)\n" in text or not WHOM.has(file):
			failures.append("%s has to go by Shares.run, and WHOM to tell whose trial it is" % file)
			continue
		failures.append_array(_wrong(path, _whom(WHOM[file])))
	for file: String in WHOM:
		if not file in divided:
			failures.append("%s is not divided" % file)
	if not failures.is_empty():
		push_error("\n".join(failures))
		quit(1)
		return
	print("GOCCHA_TEST_OK")
	quit()


func _tests(folder: String) -> PackedStringArray:
	var out := PackedStringArray()
	for file in DirAccess.get_files_at(folder):
		if file.ends_with("_test.gd"):
			out.append(folder.path_join(file))
	for inner in DirAccess.get_directories_at(folder):
		out.append_array(_tests(folder.path_join(inner)))
	return out


## What the scripts beside `first` do of their own, and any number of cases of which they try one twice or never.
func _lost(first: String) -> Array[String]:
	var out: Array[String] = []
	var scripts := Shares.scripts(first)
	for path in scripts:
		if path != first:
			for line in FileAccess.get_file_as_string(path).split("\n"):
				if line != "" and not line.begins_with("#") and line != "extends \"%s\"" % first:
					out.append("%s does something of its own: %s" % [path, line])
	for many in range(scripts.size(), scripts.size() * EACH + 1):
		var tried := []
		for path in scripts:
			tried.append_array(Shares.share(path, range(many)))
		tried.sort()
		if tried != range(many):
			out.append("of %d cases %s and those beside it try %s" % [many, first, tried])
	return out


func _whom(told: Array) -> Array:
	if told[0] == HANDS:
		return [""] + Array(CombatGear.weapon_keys())
	return Bodies.ROWS.keys().filter(func(kind: String) -> bool: return told[0] == "" or Bodies.ROWS[kind].get(told[0], false)) + told[1]


func _wrong(first: String, whom: Array) -> Array[String]:
	var out: Array[String] = []
	var tried := {}
	for path in Shares.scripts(first):
		var own := Shares.share(path, load(first).bodies())
		var takes := 0
		for kind: String in own:
			tried[kind] = tried.get(kind, 0) + 1
			takes += 2 if Bodies.ROWS.get(kind, {}).get("gait", false) else 1
		print("%s: %s" % [path.get_file(), ", ".join(own)])
		if own.is_empty() or takes > Shares.MOST:
			out.append("%s takes %d, and 1 to %d fit: add or remove a script that extends %s" % [path, takes, Shares.MOST, first])
	for kind: String in whom + tried.keys():
		var due := int(kind in whom)
		if tried.get(kind, 0) != due:
			out.append("%s tries %s %d times instead of %d" % [first, kind, tried.get(kind, 0), due])
	return out
