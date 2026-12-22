extends RefCounted
## The one trade under way: with whom, and what the world last said of it. It opens on a resident
## who trades with the traveller here and now, and ends as soon as the world no longer says so:
## the traveller fell, stepped out of reach, lost sight of them or left the floor. What the
## traveller turns to instead ends it too, which the exploration view tells by `close`.

## The shopkeeper's observed id, or 0 while there is no trade.
var partner := 0
## The newest answer of query_trade while there is one.
var view := {}
## Why the world ended the last trade, or "" while there is one and after the traveller ended it.
var ended := ""
var _port: RefCounted


func _init(port: RefCounted) -> void:
	_port = port


func active() -> bool:
	return partner != 0


## False when the world does not let these two trade now.
func open(partner_id: int) -> bool:
	partner = partner_id
	ended = ""
	refresh()
	return active()


func close() -> void:
	partner = 0
	view = {}
	ended = ""


## Called once per observation, and after every trade.
func refresh() -> void:
	if partner == 0:
		return
	view = _port.query_trade(partner)
	if view.reason != "":
		var why: String = view.reason
		close()
		ended = why
