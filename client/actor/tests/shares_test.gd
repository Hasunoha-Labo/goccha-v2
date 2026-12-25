extends SceneTree
## Every trial that is divided among scripts (shares.gd) has each body it is for (WHOM), once. No script has more of
## them than it has time for, and one that has a share does nothing else than the first.

const Bodies := preload("res://actor/creature_bodies.gd")
const Shares := preload("res://actor/tests/shares.gd")
const FOLDER := "res://actor/tests"
## Whom each divided trial has to have: every body whose row says so, or with "" every one, and who has no row.
const WHOM := {
	"creature_joins_test.gd": ["", []],
	"struck_sway_test.gd": ["", ["hero"]],
	"many_legs_clear_test.gd": ["gait", []],
	"many_legs_joins_test.gd": ["gait", []],
	"many_legs_turn_test.gd": ["gait", []],
	"monsters_moves_test.gd": ["rounds", []],
}


func _initialize() -> void:
	var failures: Array[String] = []
	var divided := []
	for file in DirAccess.get_files_at(FOLDER):
		var path := FOLDER.path_join(file)
		if path == get_script().resource_path or not file.ends_with("_test.gd") or Shares.scripts(path)[0] != path:
			continue
		var text := FileAccess.get_file_as_string(path)
		if Shares.scripts(path).size() > 1 or "Shares." in text:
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


func _whom(told: Array) -> Array:
	return Bodies.ROWS.keys().filter(func(kind: String) -> bool: return told[0] == "" or Bodies.ROWS[kind].get(told[0], false)) + told[1]


func _wrong(first: String, whom: Array) -> Array[String]:
	var out: Array[String] = []
	var tried := {}
	for path in Shares.scripts(first):
		var script: GDScript = load(path)
		if path != first:
			for line in script.source_code.split("\n"):
				if line != "" and not line.begins_with("#") and line != "extends \"%s\"" % first:
					out.append("%s does something of its own: %s" % [path, line])
		var own := Shares.mine(script, load(first).bodies())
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
