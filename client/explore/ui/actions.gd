extends RefCounted
## Everything a key or a mouse button does. An input is read by the name it has here, never by the
## key, and a hint asks key_names.gd which key that is now. The default keys are in the [input]
## part of project.godot. A new thing to press gets its line here and there (keys_test.gd holds
## the two and the scripts together).
##
## Pointing with the mouse at what lies in a window (a click, a drag, a wheel over a list) is no
## action: it means the place under the pointer.

const KEYS := "keys"
const BUTTONS := "buttons"
const KEYS_AND_WHEEL := "keys wheel"

# Where an action works. Two that share a place may not share a key.
const WINDOWS := "bag loot shop "
const WORLD := "walk fallen " + WINDOWS
const SLOTS := "walk menu bag loot shop"
const LISTS := "pause talk list"

## Each: what it is called, its group in the settings, where it works, what it can be put on, and
## whether it lasts as long as the key is held.
const TABLE := {
	&"explore_move_forward": ["奥へ歩く", "移動", "walk " + WINDOWS, KEYS, true],
	&"explore_move_back": ["手前へ歩く", "移動", "walk " + WINDOWS, KEYS, true],
	&"explore_move_left": ["左へ歩く", "移動", "walk " + WINDOWS, KEYS, true],
	&"explore_move_right": ["右へ歩く", "移動", "walk " + WINDOWS, KEYS, true],
	&"explore_crouch": ["しゃがむ・立つ", "移動", "walk " + WINDOWS, KEYS, false],
	&"explore_travel": ["指した所へ行く・使う", "移動", WORLD, BUTTONS, false],
	&"explore_pause": ["時を止める", "移動", WORLD, KEYS, false],

	&"explore_camera_forward": ["視点を奥へ", "視点", "talk " + WORLD, KEYS, true],
	&"explore_camera_back": ["視点を手前へ", "視点", "talk " + WORLD, KEYS, true],
	&"explore_camera_left": ["視点を左へ", "視点", "talk " + WORLD, KEYS, true],
	&"explore_camera_right": ["視点を右へ", "視点", "talk " + WORLD, KEYS, true],
	&"explore_turn_left": ["左へ回す", "視点", "talk " + WORLD, KEYS, true],
	&"explore_turn_right": ["右へ回す", "視点", "talk " + WORLD, KEYS, true],
	&"explore_tilt_up": ["見下ろす", "視点", "talk " + WORLD, KEYS, true],
	&"explore_tilt_down": ["低くする", "視点", "talk " + WORLD, KEYS, true],
	&"explore_zoom_in": ["近づける", "視点", "talk " + WORLD, KEYS_AND_WHEEL, false],
	&"explore_zoom_out": ["遠ざける", "視点", "talk " + WORLD, KEYS_AND_WHEEL, false],
	&"explore_orbit": ["引いて回す・メニュー", "視点", WORLD, BUTTONS, true],
	&"explore_pan": ["引いてずらす", "視点", WORLD, BUTTONS, true],
	&"explore_camera_reset": ["視点を戻す", "視点", "talk " + WORLD, KEYS, false],

	&"attack_nearest": ["近くの敵を攻撃", "行動", "walk loot", KEYS, false],
	&"take": ["拾う・開ける", "行動", "walk bag loot", KEYS, false],
	&"take_next": ["拾う物を替える", "行動", "walk bag loot", KEYS, false],
	&"use_stairs": ["階段を使う", "行動", "walk loot", KEYS, false],
	&"show_takeable": ["拾える物を示す", "行動", "walk loot", KEYS, true],
	&"explore_aim": ["照準", "行動", "walk " + WINDOWS, KEYS, true],
	&"wake": ["街で目を覚ます", "行動", "fallen", KEYS, false],

	&"bag": ["鞄", "持ち物", WORLD, KEYS, false],
	&"stats": ["状態", "持ち物", "walk fallen bag", KEYS, false],
	&"hotbar_1": ["ホットバー 1", "持ち物", SLOTS, KEYS, false],
	&"hotbar_2": ["ホットバー 2", "持ち物", SLOTS, KEYS, false],
	&"hotbar_3": ["ホットバー 3", "持ち物", SLOTS, KEYS, false],
	&"hotbar_4": ["ホットバー 4", "持ち物", SLOTS, KEYS, false],
	&"hotbar_5": ["ホットバー 5", "持ち物", SLOTS, KEYS, false],
	&"hotbar_6": ["ホットバー 6", "持ち物", SLOTS, KEYS, false],
	&"hotbar_7": ["ホットバー 7", "持ち物", SLOTS, KEYS, false],
	&"hotbar_8": ["ホットバー 8", "持ち物", SLOTS, KEYS, false],
	&"hotbar_9": ["ホットバー 9", "持ち物", SLOTS, KEYS, false],
	&"hotbar_10": ["ホットバー 10", "持ち物", SLOTS, KEYS, false],
	&"item_equip": ["装備する・外す", "持ち物", "menu", KEYS, false],
	&"item_use": ["使う", "持ち物", "menu", KEYS, false],
	&"item_rotate": ["回転", "持ち物", "menu bag loot shop", KEYS, false],
	&"loot_take_all": ["全部取る", "持ち物", "loot", KEYS, false],

	&"chart": ["地図", "画面", "walk " + WINDOWS, KEYS, false],
	&"journey_save": ["記録する", "画面", "talk pause " + WORLD, KEYS, false],
	&"journey_load": ["記録を読み込む", "画面", "talk pause " + WORLD, KEYS, false],
	&"explore_metrics": ["性能表示", "画面", WORLD, KEYS, false],
	&"ui_up": ["上を選ぶ", "画面", LISTS, KEYS, false],
	&"ui_down": ["下を選ぶ", "画面", LISTS, KEYS, false],
	&"ui_left": ["左を選ぶ", "画面", "list", KEYS, false],
	&"ui_right": ["右を選ぶ", "画面", "list", KEYS, false],
	&"ui_accept": ["決める", "画面", LISTS, KEYS, false],
	&"map_copy_remove": ["地図や旅を消す", "画面", "list", KEYS, false],
	&"journey_menu": ["メニュー", "画面", "", KEYS, false],
	&"ui_cancel": ["閉じる", "画面", "", KEYS, false],
}
## The one key that always leads out of where the player is, so it stays.
const FIXED: Array[StringName] = [&"journey_menu", &"ui_cancel"]

const STEPS := [&"explore_move_left", &"explore_move_right", &"explore_move_forward", &"explore_move_back"]
const LOOKS := [&"explore_camera_forward", &"explore_camera_back", &"explore_camera_left", &"explore_camera_right",
	&"explore_turn_left", &"explore_turn_right", &"explore_tilt_up", &"explore_tilt_down", &"explore_zoom_in",
	&"explore_zoom_out"]
## What most windows let through (press_order.gd): the hero walks on, the view moves, and the screen's own
## keys do what they always do.
const BESIDE := STEPS + LOOKS + [&"explore_crouch", &"explore_camera_reset", &"explore_aim", &"explore_pause", &"explore_metrics",
	&"bag", &"stats", &"chart", &"journey_save", &"journey_load"]

## Share a key and a place on purpose, since the first of them wins there.
const TOGETHER := [
	[&"loot_take_all", &"explore_tilt_up"],  # the window over things to take is read first
]

const HOTBAR: Array[StringName] = [&"hotbar_1", &"hotbar_2", &"hotbar_3", &"hotbar_4", &"hotbar_5",
	&"hotbar_6", &"hotbar_7", &"hotbar_8", &"hotbar_9", &"hotbar_10"]

static func called(action: StringName) -> String:
	return TABLE[action][0]


static func group(action: StringName) -> String:
	return TABLE[action][1]


static func places(action: StringName) -> PackedStringArray:
	return TABLE[action][2].split(" ", false)


static func goes_on(action: StringName, kind: String) -> bool:
	return kind in TABLE[action][3].split(" ")


static func held(action: StringName) -> bool:
	return TABLE[action][4]


static func meet(one: StringName, other: StringName) -> bool:
	if [one, other] in TOGETHER or [other, one] in TOGETHER:
		return false
	var at := places(other)
	return Array(places(one)).any(func(place: String) -> bool: return place in at)
