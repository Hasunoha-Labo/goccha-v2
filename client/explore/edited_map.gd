extends RefCounted
## Begins a new journey on a map file saved by the World Studio. The world decides what the file
## means; this only reads it and says in plain words what became of it.

const WorldPort := preload("res://explore/world_port.gd")
const UNOPENED := "地図のファイルを開けません"
const REFUSALS := {
	"too_large": "地図のファイルが大きすぎるか、変えたところが多すぎます",
	"unreadable": "地図のファイルが壊れているか、スタジオの地図ではありません",
	"version": "このゲームでは読めない形式の地図です。スタジオで開いて保存し直してください",
	"other_land": "この地図は、今のゲームとは違う土地に描かれています",
	"name": "題名か作者の名前が長すぎるか、使えない文字が入っています",
	"not_yet": "部屋のある建物は、まだゲームで使えません。壁や床や家具を取り除くと遊べます",
	"plan_mark": "建物の間取りに、読み取れない印があります",
	"building_size": "建物が大きすぎます。縦と横は16マス、高さは3階までです",
	"building_empty": "マスが一つもない建物か階があります",
	"overhang": "建物の上の階が、下の階からはみ出しています",
	"unknown_part": "建物に、このゲームにはない用途、家具、外観が使われています",
	"part_place": "家具か階段が、建物の外や壁の中など、置けない所にあります",
	"invalid": "読み取れないマスがあります",
	"height": "読み取れない高さがあります",
	"protected": "ゲームにもとからある建物、柵、入口、目印が変えられています",
	"unsupported": "その地面や坂には置けないものがあります",
	"start_blocked": "旅の始まる場所に立てません",
	"goods_buried": "旅の始まりに落ちている石が埋まっています",
	"place_blocked": "野営地、墓地、積石のある場所に立てません",
	"tomb_cut_off": "旅の始まる場所から、最初の墓所へ歩いて行けません",
	"definitions": "遠征を開始できません。定義を確認してください",
}
## No two alike. Settlements outside the town go by what they live on, in the words the studio
## shows beside them on the land one draws on.
const PLACES := {
	"general_store": "街の店", "town_houses": "街の家", "watchtower": "見張り塔",
	"abandoned_mine": "廃鉱", "ruins": "遺跡", "hamlet.fishing": "漁村",
	"hamlet.mining": "鉱山集落", "hamlet.forestry": "森の集落", "hamlet.farming": "農村",
	"hamlet.trade": "交易の集落",
}


## {"world", "title", "author", "notice"}, or {"error"}: a sentence for the player. The notice
## names the places the map cuts off, and is "" without any.
static func open(path: String) -> Dictionary:
	return _of_file(path, begin)


static func judge_file(path: String) -> Dictionary:
	return _of_file(path, judge)


static func _of_file(path: String, answer: Callable) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {"error": UNOPENED}
	if file.get_length() > GocchaEditedMap.MAX_BYTES:
		return {"error": REFUSALS.too_large}
	var length := file.get_length()
	var map := file.get_buffer(length)
	return answer.call(map) if map.size() == length else {"error": UNOPENED}


## The bytes as they are in the file: a String of them would end at the first NUL. With "under_way"
## for WorldPort.arrived instead of the "world".
static func set_out(map: PackedByteArray) -> Dictionary:
	var given := WorldPort.definitions()
	var begun: Dictionary = GocchaEditedMap.set_out(map, given[0], PackedStringArray(given.slice(1)),
			FileAccess.get_file_as_string(WorldPort.start_file))
	if begun.has("error"):
		return {"error": _why(begun)}
	return {"under_way": begun.under_way, "title": begun.title, "author": begun.author,
			"notice": _notice(begun.cut_off)}


static func begin(map: PackedByteArray) -> Dictionary:
	return WorldPort.arrived(set_out(map))


## Whether a journey would begin on this map, told as above without beginning one: no "world",
## and with an "error" also what the map is called. "changed_cells", "changed_corners", "picture"
## and the "cell" at fault are the world's own.
static func judge(map: PackedByteArray) -> Dictionary:
	var told: Dictionary = GocchaEditedMap.judge(map)
	if told.has("error"):
		told.error = _why(told)
	else:
		told.notice = _notice(told.cut_off)
	return told


static func _why(refused: Dictionary) -> String:
	var why: String = REFUSALS[refused.error]
	if refused.has("cell"):
		why += "（東へ %d、南へ %d）" % [refused.cell.x, refused.cell.y]
	if refused.has("detail"):
		why += "\n" + refused.detail
	return why


static func _notice(cut_off: PackedStringArray) -> String:
	var names: Array[String] = []
	for place in cut_off:
		names.append(PLACES[place])
	return "" if names.is_empty() else "この地図では歩いて行けない場所：" + "、".join(names)
