extends RefCounted
## A trial of many bodies in shares, for a script may take only so long: `x_test.gd`, whose `bodies()` are all of them,
## and beside it `x_2_test.gd`, `x_3_test.gd` ..., which do nothing but extend it. How many there are says how many shares
## there are, so every body is in one of them whatever is added. shares_test.gd holds whom each trial has to have, and
## tells when they take one more script. A test of any other cases is divided by `mine` in the same way.

## The most a script takes, where a body on many legs counts as two.
const MOST := 5


## Has `trial` try each body of this script's share, or only those named on the command line, and ends it. A trial
## returns what is wrong, or "".
static func run(tree: SceneTree, trial: Callable) -> void:
	var named := OS.get_cmdline_user_args()
	var failures := PackedStringArray()
	for kind: String in mine(tree.get_script(), tree.bodies()):
		var failure: String = trial.call(kind) if named.is_empty() or kind in named else ""
		if failure != "":
			failures.append("%s, %s" % [kind, failure])
	if failures.is_empty():
		print("GOCCHA_TEST_OK")
	else:
		push_error("\n".join(failures))
	tree.quit(mini(failures.size(), 1))


## What `script` tries of `all`, in the same order: with two scripts every other one, so a long one goes beside a short one.
static func mine(script: Script, all: Array) -> Array:
	return share(script.resource_path, all)


static func share(path: String, all: Array) -> Array:
	var beside := scripts(path)
	var own := beside.find(path)
	assert(own < all.size(), "nothing is left for %s: remove it" % path)
	return range(own, all.size(), beside.size()).map(func(i: int) -> Variant: return all[i])


## The scripts that share the trial that `path` is one of, the one they extend first.
static func scripts(path: String) -> PackedStringArray:
	var numbered := RegEx.create_from_string("^(.*?)(_\\d+)?_test\\.gd$")
	var stem := numbered.search(path.get_file()).get_string(1)
	var out := PackedStringArray([path.get_base_dir().path_join(stem + "_test.gd")])
	for file in DirAccess.get_files_at(path.get_base_dir()):
		var found := numbered.search(file)
		if found != null and found.get_string(1) == stem and found.get_string(2) != "":
			out.append(path.get_base_dir().path_join(file))
	return out
