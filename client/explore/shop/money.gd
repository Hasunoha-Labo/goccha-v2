extends HBoxContainer
## A sum of money as every screen shows it: v1's coin and the number, a comma at every third digit.
## The one place that turns the world's whole number into what is read, so that how money looks is
## chosen here alone: one kind of coin, and one number (owner decision, #120).

const UiStyle := preload("res://explore/ui/ui_style.gd")
const COIN := "emblem_coin"
const COIN_SIZE := Vector2(13, 13)
## Beside a number large enough to head a window.
const LARGE_COIN := Vector2(18, 18)
const LARGE_FROM := 14

var _number: Label


func _init(ink := UiStyle.GOLD, size_px := 12) -> void:
	mouse_filter = MOUSE_FILTER_IGNORE
	add_theme_constant_override("separation", 4)
	add_child(UiStyle.voxel_icon(COIN, COIN_SIZE if size_px < LARGE_FROM else LARGE_COIN))
	_number = UiStyle.label("", ink, size_px, true)
	add_child(_number)


func put(money: int) -> void:
	_number.text = digits(money)


## The number alone, where the coin has no room.
func bare() -> void:
	get_child(0).hide()


## What the line reads, for the checks.
func text() -> String:
	return _number.text


static func digits(money: int) -> String:
	var plain := str(money)
	for at in range(plain.length() - 3, 0, -3):
		plain = plain.insert(at, ",")
	return plain
