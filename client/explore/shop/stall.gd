extends "res://explore/loot/loot_rows.gd"
## What query_trade answers (#120), read into the same typed rows as a fallen body: `rows` are the
## pieces on the shelf, and every piece of the shelf and of the bag has an offer. The bag's own rows
## are read where the folio reads them. An unidentified piece has one price like any other, the one
## the world shows for it, and the reader refuses a row that tells more of it.

## A price of a piece no shop deals in.
const NO_PRICE := -1


class Offer:
	extends RefCounted
	## Of one piece, also of a stack.
	var money := NO_PRICE
	## Why the piece would not change hands now, or "".
	var refusal := ""


## What each side has to pay with.
var money := 0
var shop_money := 0
var offers: Dictionary[int, Offer] = {}


## What is asked or paid for the piece, or null for one the answer does not name.
func offer(id: int) -> Offer:
	return offers.get(id)


static func read_trade(raw: Dictionary) -> RefCounted:
	var stall := new()
	for key: String in ["money", "shop_money"]:
		if typeof(raw.get(key)) != TYPE_INT or int(raw[key]) < 0:
			stall.errors.append("trade.%s must be a non-negative integer" % key)
		else:
			stall.set(key, raw[key])
	for key: String in ["shop", "bag"]:
		if typeof(raw.get(key)) != TYPE_ARRAY:
			stall.errors.append("trade.%s must be an array" % key)
			return stall
		for item: Variant in raw[key]:
			stall._read_offer(key, item)
	var pieces: Array = raw.shop.map(func(item: Variant) -> Variant:
		return item.merged(UNPLACED, true) if item is Dictionary else item)
	var checked := BagRows.read({"weight_g": 0, "max_weight_g": 0, "used_slots": 0,
			"max_slots": BagRows.COLUMNS * BagRows.COLUMNS, "items": pieces})
	stall.errors.append_array(checked.errors)
	stall.rows = checked.rows
	return stall


func _read_offer(side: String, item: Variant) -> void:
	if typeof(item) != TYPE_DICTIONARY or typeof(item.get("observed_id")) != TYPE_INT \
			or typeof(item.get("refusal")) != TYPE_STRING \
			or (item.has("price_money") and (typeof(item.price_money) != TYPE_INT or int(item.price_money) < 0)):
		errors.append("trade.%s holds a row without an id, a refusal or a whole price" % side)
		return
	var offer := Offer.new()
	offer.money = item.get("price_money", NO_PRICE)
	offer.refusal = item.refusal
	offers[item.observed_id] = offer
