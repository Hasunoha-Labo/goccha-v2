extends RefCounted
## Runs a test script's cases and is the one place that decides how the script ends. Each case
## returns "" or a failure. The first failure quits with 1. Only when every case passed, and
## two more frames have gone by (so a quit asked for anywhere in the run has taken effect),
## does it print the summary and the success marker and quit with 0.

const MARKER := "GOCCHA_TEST_OK"


## `cases` are Callables returning String (awaited); `finish` runs once before the script
## ends either way (closing scenes) and `summary` returns the line printed on success.
static func run(tree: SceneTree, cases: Array, finish: Callable, summary: Callable) -> void:
	var ran := 0
	for case: Callable in cases:
		var failure: String = await case.call()
		ran += 1
		if failure != "":
			push_error("%s: %s" % [case.get_method(), failure])
			await finish.call()
			tree.quit(1)
			return
	await finish.call()
	if ran == 0:
		push_error("no cases ran")
		tree.quit(1)
		return
	await tree.process_frame
	await tree.process_frame
	print("%s (%d frames)" % [summary.call(ran), Engine.get_process_frames()])
	print(MARKER)
	tree.quit(0)
