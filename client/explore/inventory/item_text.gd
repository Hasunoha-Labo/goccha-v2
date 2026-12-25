extends RefCounted
## Words for the observed bag rows. Only fields of a typed row reach the folio.
const Contract := preload("bag_rows.gd")
const MaterialLooks := preload("res://explore/material_looks.gd")

## Labels for the row commands the contract may offer, in menu order.
const ACTIONS := {
	BagContract.EQUIP: "装備する", BagContract.UNEQUIP: "外す", BagContract.USE: "使う",
	BagContract.ROTATE: "回転", BagContract.IDENTIFY: "自分で鑑定", BagContract.IDENTIFY_SCROLL: "巻物で鑑定",
	BagContract.REPAIR: "修理キットで直す", BagContract.DROP: "足元に置く",
}
## The action whose key a menu entry shows and accepts.
const HOTKEYS := {
	BagContract.EQUIP: &"item_equip", BagContract.UNEQUIP: &"item_equip", BagContract.USE: &"item_use",
	BagContract.ROTATE: &"item_rotate",
}
## v1 UiStyle.SLOT_LABELS for the parts the observation names.
const SLOTS := {"hand": "武器", "body": "胴", "head": "頭"}
## Pickup refusals answered by query_pick_up.
const PICKUP_REASONS := {
	"no_space": "空きが足りません", "too_heavy": "重量を超えます", "unavailable": "今はできません",
	"paused": "一時停止中です", "occupied": "その位置には置けません", "out_of_reach": "手が届きません",
}
## Bag refusals in v1's words (ui_style.gd, identify_rules.gd).
const BAG_REASONS := {
	BagContract.FALLEN: "倒れていて動けない",
	BagContract.NO_EFFECT: "今は効果がない",
	BagContract.NO_SPACE: "鞄に空きがない",
	BagContract.KNOWN: "鑑定できる未鑑定の品がない。",
	BagContract.NO_SCROLL: "鑑定の巻物を持っていない",
	BagContract.NO_KIT: "修理キットを持っていない",
	BagContract.COOLDOWN: "まだ手がかりが掴めない。しばらく時間を置こう。",
}
const DONE := {
	BagContract.EQUIP: "装備した", BagContract.UNEQUIP: "外した", BagContract.USE: "使った",
	BagContract.ROTATE: "回転した", BagContract.MOVE: "移した", BagContract.DROP: "置いた",
	BagContract.REPAIR: "直した", BagContract.PACK: "鞄を整理した", BagContract.SORT_WEIGHT: "重量順に並べた",
}


## A bag refusal in words; anything else is "今はできない".
static func refusal(code: String) -> String:
	return BAG_REASONS.get(code, "今はできない")


## The action a double click or hotbar key performs, or "" when none is offered.
static func primary(row: Contract.Row) -> String:
	if row == null:
		return ""
	for action: String in [BagContract.USE, BagContract.EQUIP, BagContract.UNEQUIP]:
		if row.offers(action):
			return action
	return ""


## What is said when a blow leaves a worn piece in `condition`, "worn" or "broken" (owner, #120:
## 「〜が壊れた！、でいいと思う。余計な説明は必要ない」).
static func wear(row: Contract.Row, condition: String) -> String:
	if condition == "broken":
		return row.name + "が壊れた！"
	return "%sが傷んできた（%d/%d）" % [row.name, row.durability.points, row.durability.max]


static func title(row: Contract.Row) -> String:
	return row.name + (" ×%d" % row.count if row.count > 1 else "")


## The colour the name of a piece is written in: its material's once that is known (#138), else
## the place's own.
static func ink(row: Contract.Row, unknown: Color) -> Color:
	return MaterialLooks.ink(row.material, unknown)


## A length or a time as the piece's own description writes it (equipment.rs Units): hundredths
## rounded half up, without trailing zeros.
static func metres(units: int) -> String:
	return _hundredths(units * GocchaExplore.MILLIMETRES_PER_TILE, GocchaExplore.UNITS_PER_TILE * 1000) + " m"


static func millimetres(hundredths: int) -> String:
	return _hundredths(hundredths, 100) + " mm"


static func seconds(ticks: int) -> String:
	return _hundredths(ticks * GocchaExplore.TICK_USEC, 1_000_000) + " 秒"


static func _hundredths(value: int, per: int) -> String:
	@warning_ignore("integer_division")
	var n := (value * 100 + per / 2) / per
	@warning_ignore("integer_division")
	return ("%d.%02d" % [n / 100, n % 100]).rstrip("0").trim_suffix(".")
