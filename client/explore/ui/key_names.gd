extends RefCounted
## What a player calls the key an action is on now, for hints and buttons.

const SHORT := {"Escape": "Esc", "Up": "↑", "Down": "↓", "Left": "←", "Right": "→"}


## The first key of `action`, by the letter it has on this keyboard. "" when it has none.
static func of(action: StringName) -> String:
	for event in InputMap.action_get_events(action):
		var key := event as InputEventKey
		if key == null:
			continue
		var code := key.keycode
		if code == KEY_NONE:
			code = key.physical_keycode
			if DisplayServer.get_name() != "headless":
				code = DisplayServer.keyboard_get_keycode_from_physical(code)
		var called := OS.get_keycode_string(code)
		return SHORT.get(called, called)
	return ""
