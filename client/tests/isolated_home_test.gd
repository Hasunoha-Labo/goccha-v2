extends SceneTree
## Starting a test or film script directly with Godot must never touch the player's settings or
## saves: ScreenScale refuses any `--script` run whose `user://` is not under an isolated home
## marked with GOCCHA_ISOLATED_HOME, prints one reason line, and exits 1 before `_initialize()`.
## Normal play (no `--script`) and isolated runs go on unchanged.

const ScreenScale := preload("res://explore/ui/screen_scale.gd")
const Runner := preload("res://explore/tests/case_runner.gd")

const SENTINELS := {
	"graphics.cfg": "[graphics]\n\nresolution=2\nvolume=77\n",
	"keys.cfg": "[keys]\n\nbag=[73]\n",
	"journey.goccha": "KEEP_PLAYER_JOURNEY_BYTES_0123456789\n",
	"maps/sample.json": "{\"title\":\"keep\"}\n",
}

const PROBE_SCRIPT := """extends SceneTree
const Graphics := preload("res://explore/graphics/graphics.gd")
const Bindings := preload("res://explore/ui/bindings.gd")

func _initialize() -> void:
	var g := Graphics.new()
	g._window = root
	g.choose("resolution", 0)
	var f := FileAccess.open("user://journey.goccha", FileAccess.WRITE)
	if f != null:
		f.store_string("OVERWRITTEN_IN_INITIALIZE")
		f.close()
	_run.call_deferred()

func _run() -> void:
	Bindings.start()
	var ev := InputEventKey.new()
	ev.physical_keycode = KEY_B
	Bindings.set_input(&"bag", ev)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://maps"))
	var f := FileAccess.open("user://maps/sample.json", FileAccess.WRITE)
	if f != null:
		f.store_string("OVERWRITTEN_IN_RUN")
		f.close()
	print("PROBE_WROTE")
	quit(0)
"""

var _dir := DirAccess.create_temp("isolated_home_guard")
var _checked := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	await Runner.run(self, [
		_path_rules,
		_manual_writer_is_refused_and_preserves_bytes,
		_real_test_and_film_scripts_are_refused,
		_isolated_writer_runs_in_its_own_home,
		_normal_play_without_marker_is_allowed,
		_headless_pacing_is_tests_only,
	], func() -> void: pass, func(ran: int) -> String:
		return "isolated home guard: %d cases, %d checks" % [ran, _checked])


func _path_rules() -> String:
	var cases := [
		["/tmp/h/Library/Application Support/Godot/app_userdata/goccha-v2", "/tmp/h", "/tmp/h", true],
		["/tmp/h/data/godot/app_userdata/goccha-v2", "/tmp/h", "/tmp/h", true],
		["/tmp/h/.local/share/godot/app_userdata/goccha-v2", "/tmp/h", "/tmp/h", true],
		["/tmp/h/data/godot/app_userdata/goccha-v2/", "/tmp/h/", "/tmp/h//", true],
		["/tmp/h", "/tmp/h", "/tmp/h", true],
		["/tmp/h/data/godot/app_userdata/goccha-v2", "/tmp/h", "", false],
		["/tmp/h/data/godot/app_userdata/goccha-v2", "/tmp/h", "1", false],
		["/tmp/h/data/godot/app_userdata/goccha-v2", "/tmp/h", "tmp/h", false],
		["res://tmp/h/data", "res://tmp/h", "res://tmp/h", false],
		["user://tmp/h/data", "user://tmp/h", "user://tmp/h", false],
		["/tmp/h/data", "/", "/", false],
		["/tmp/h/data", "///", "///", false],
		["/tmp/h/data", "/tmp/..", "/tmp/..", false],
		["/tmp/h/data", "/..", "/..", false],
		["/Users/player/Library/Application Support/Godot/app_userdata/goccha-v2", "/Users/player", "/tmp/old", false],
		["/Users/player/Library/Application Support/Godot/app_userdata/goccha-v2", "/Users/player", "/Users", false],
		["/tmp/h/data", "", "/tmp/h", false],
		["/tmp/home2/data/godot/app_userdata/goccha-v2", "/tmp/home", "/tmp/home", false],
		["/Users/player/.local/share/godot/app_userdata/goccha-v2", "/tmp/home", "/tmp/home", false],
		["/tmp/home/../real/data", "/tmp/home", "/tmp/home", false],
		["", "/tmp/home", "/tmp/home", false],
	]
	for row: Array in cases:
		var got := ScreenScale.has_isolated_home(row[0], row[1], row[2])
		_checked += 1
		if got != row[3]:
			return "has_isolated_home(%s, %s, %s) = %s, expected %s" % [row[0], row[1], row[2], got, row[3]]
	return ""


func _manual_writer_is_refused_and_preserves_bytes() -> String:
	var fake_home := _seed_home("fake_real_home")
	var other := _dir.get_current_dir().path_join("other_home")
	DirAccess.make_dir_recursive_absolute(other)
	var probe := _write_probe()
	var bad_envs: Array[Array] = [
		["unset", _env_for(fake_home, "")],
		["bool_one", _env_for(fake_home, "1")],
		["root", _env_for(fake_home, "/")],
		["leaked_other", _env_for(fake_home, other)],
		["parent_dir", _env_for(fake_home, fake_home.get_base_dir())],
	]
	if OS.get_name() == "Linux":
		bad_envs.append(["unisolated_xdg", [
			"-u", ScreenScale.ISOLATED_HOME,
			"HOME=" + fake_home,
			"XDG_DATA_HOME=" + other.path_join("data"),
			"XDG_CONFIG_HOME=" + fake_home.path_join("config"),
			"XDG_CACHE_HOME=" + fake_home.path_join("cache"),
			"%s=%s" % [ScreenScale.ISOLATED_HOME, fake_home],
		]])
	for item: Array in bad_envs:
		var label: String = item[0]
		var res := _run_godot(item[1], ["--script", probe])
		_checked += 1
		var err := _expect_refused(label, res, probe)
		if err != "":
			return err
		if "PROBE_WROTE" in res.text:
			return "%s: probe script still ran after refusal" % label
		err = _expect_sentinels_unchanged(fake_home, label)
		if err != "":
			return err
	return ""


func _real_test_and_film_scripts_are_refused() -> String:
	var fake_home := _seed_home("fake_real_scripts")
	var env := _env_for(fake_home, "")
	for script: String in [
		"res://explore/graphics/graphics_test.gd",
		"res://explore/tests/rescue_film.gd",
		"res://tests/smoke.gd",
	]:
		var res := _run_godot(env, ["--script", script])
		_checked += 1
		var err := _expect_refused(script, res, script)
		if err != "":
			return err
		for ok_mark: String in ["GOCCHA_TEST_OK", "GOCCHA_SMOKE_OK", "GOCCHA_RESCUE_FILM_OK"]:
			if ok_mark in res.text:
				return "%s printed %s despite refusal" % [script, ok_mark]
		err = _expect_sentinels_unchanged(fake_home, script)
		if err != "":
			return err
		for user_dir: String in _user_dirs(fake_home):
			if FileAccess.file_exists(user_dir.path_join("log.tsv")):
				return "%s created %s despite refusal" % [script, user_dir.path_join("log.tsv")]
	return ""


func _isolated_writer_runs_in_its_own_home() -> String:
	var fake_home := _seed_home("fake_untouched")
	var scratch := _seed_home("scratch_allowed")
	var probe := _write_probe()
	var res := _run_godot(_env_for(scratch, scratch), ["--script", probe])
	_checked += 1
	if res.code != 0 or "PROBE_WROTE" not in res.text:
		return "isolated probe failed (code=%d): %s" % [res.code, res.text]
	var active_dir := _active_user_dir(scratch)
	for rel: String in SENTINELS:
		var got := FileAccess.get_file_as_bytes(active_dir.path_join(rel))
		if got == (SENTINELS[rel] as String).to_utf8_buffer():
			return "isolated probe did not modify %s, so the refusal check would be vacuous" % rel
	return _expect_sentinels_unchanged(fake_home, "isolated_run")


func _normal_play_without_marker_is_allowed() -> String:
	var play_home := _dir.get_current_dir().path_join("play_home")
	DirAccess.make_dir_recursive_absolute(play_home)
	var res := _run_godot(_env_for(play_home, ""), ["--quit-after", "2"])
	_checked += 1
	if res.code != 0:
		return "normal play exited %d without marker: %s" % [res.code, res.text]
	if "refusing to run" in res.text:
		return "normal play was refused without marker: %s" % res.text
	return ""


func _headless_pacing_is_tests_only() -> String:
	for row: Array in [
		["headless", PackedStringArray(), true],
		["headless", PackedStringArray(["--capture"]), false],
		["headless", PackedStringArray(["foo", "--capture"]), false],
		["macos", PackedStringArray(), false],
		["X11", PackedStringArray(), false],
		["Wayland", PackedStringArray(), false],
	]:
		_checked += 1
		if ScreenScale.drops_idle_sleep(row[0], row[1]) != row[2]:
			return "drops_idle_sleep(%s, %s) != %s" % [row[0], row[1], row[2]]
	var probe_path := _dir.get_current_dir().path_join("probe_sleep.gd")
	var file := FileAccess.open(probe_path, FileAccess.WRITE)
	file.store_string("extends SceneTree\nfunc _initialize() -> void:\n\tprint(\"SLEEP_USEC=%d\" % OS.low_processor_usage_mode_sleep_usec)\n\tquit(0)\n")
	file.close()
	var scratch := _seed_home("scratch_sleep")
	var test_res := _run_godot(_env_for(scratch, scratch), ["--script", probe_path])
	_checked += 1
	if test_res.code != 0 or "SLEEP_USEC=1" not in test_res.text:
		return "headless test script did not drop idle sleep: %s" % test_res.text
	var cap_res := _run_godot(_env_for(scratch, scratch), ["--script", probe_path, "--", "--capture"])
	var default_sleep := int(ProjectSettings.get_setting("application/run/low_processor_mode_sleep_usec"))
	_checked += 1
	if cap_res.code != 0 or ("SLEEP_USEC=%d" % default_sleep) not in cap_res.text:
		return "capture script did not keep default sleep (%d): %s" % [default_sleep, cap_res.text]
	return ""


func _write_probe() -> String:
	var path := _dir.get_current_dir().path_join("probe_writer.gd")
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(PROBE_SCRIPT)
	file.close()
	return path


func _user_dirs(home: String) -> Array[String]:
	return [
		home.path_join("Library/Application Support/Godot/app_userdata/goccha-v2"),
		home.path_join("data/godot/app_userdata/goccha-v2"),
		home.path_join(".local/share/godot/app_userdata/goccha-v2"),
	]


func _active_user_dir(home: String) -> String:
	if OS.get_name() == "macOS":
		return home.path_join("Library/Application Support/Godot/app_userdata/goccha-v2")
	return home.path_join("data/godot/app_userdata/goccha-v2")


func _seed_home(name: String) -> String:
	var home := _dir.get_current_dir().path_join(name)
	for user_dir: String in _user_dirs(home):
		DirAccess.make_dir_recursive_absolute(user_dir.path_join("maps"))
		for rel: String in SENTINELS:
			var file := FileAccess.open(user_dir.path_join(rel), FileAccess.WRITE)
			file.store_buffer((SENTINELS[rel] as String).to_utf8_buffer())
			file.close()
	return home


func _expect_sentinels_unchanged(home: String, label: String) -> String:
	for user_dir: String in _user_dirs(home):
		for rel: String in SENTINELS:
			var path := user_dir.path_join(rel)
			var want := (SENTINELS[rel] as String).to_utf8_buffer()
			var got := FileAccess.get_file_as_bytes(path)
			if got != want:
				return "%s modified %s (%d bytes -> %d bytes)" % [label, path, want.size(), got.size()]
	return ""


func _env_for(home: String, marked: String) -> PackedStringArray:
	var args := PackedStringArray([
		"-u", ScreenScale.ISOLATED_HOME,
		"HOME=" + home,
		"XDG_DATA_HOME=" + home.path_join("data"),
		"XDG_CONFIG_HOME=" + home.path_join("config"),
		"XDG_CACHE_HOME=" + home.path_join("cache"),
	])
	if marked != "":
		args.append("%s=%s" % [ScreenScale.ISOLATED_HOME, marked])
	return args


func _run_godot(env_args: PackedStringArray, godot_args: PackedStringArray) -> Dictionary:
	var argv := PackedStringArray()
	argv.append_array(env_args)
	argv.append(OS.get_executable_path())
	argv.append("--headless")
	argv.append("--path")
	argv.append(ProjectSettings.globalize_path("res://"))
	argv.append_array(godot_args)
	var out: Array = []
	var code := OS.execute("/usr/bin/env", argv, out, true)
	return {"code": code, "text": "\n".join(out)}


func _expect_refused(label: String, res: Dictionary, expected_script: String) -> String:
	if res.code != 1:
		return "%s exited %d, expected 1: %s" % [label, res.code, res.text]
	var lines: Array[String] = []
	for line: String in (res.text as String).split("\n"):
		if "refusing to run" in line:
			lines.append(line.strip_edges())
	if lines.size() != 1:
		return "%s expected 1 refusal line, got %d: %s" % [label, lines.size(), res.text]
	if not lines[0].begins_with("ERROR: refusing to run ") or expected_script not in lines[0] \
			or ScreenScale.ISOLATED_HOME not in lines[0]:
		return "%s unexpected refusal line: %s" % [label, lines[0]]
	return ""
