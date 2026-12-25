extends RefCounted
## The one talk under way: with whom, what they say, how much of it is told so far, and what can be
## answered. All of it is the world's (world_port.gd query_talk); who the person is or what they do
## for a living plays no part here.
##
## A talk ends as soon as the world no longer lets the two talk: the traveller fell, stepped away or
## lost sight of them. The exploration view ends it for all else the traveller turns to.

## The person's own answer took the talk elsewhere: to the window on what they carry.
signal shows_load(partner_id: int)

## Letters told in a second.
const PACE := 18.0
## Before the first letter, while the view comes near [s].
const BREATH := 0.7
## From the last letter to the first reply, from one reply to the next, and how long each takes to
## come [s].
const REPLY_AFTER := 0.11
const REPLY_APART := 0.06
const REPLY_COMES := 0.14
const AFTER := ["talk", "end", "loot"]

## The person's observed id, or 0 while there is no talk.
var partner := 0
var who := ""
## The pages said since the last answer, each a list of {text, strong}.
var says: Array = []
var replies: Array = []
var page := 0
## The reply that Enter gives, by its place, or -1 where none can be given.
var chosen := -1
var _port: RefCounted
## Letters told of this page, below 0 while the talk waits for the view.
var _told := 0.0
## Since the page is told whole [s].
var _rest := 0.0
var _warned := false


func _init(port: RefCounted) -> void:
	_port = port


## Whom the traveller can talk to now, as {observed_id, call}. A row for somebody the observation
## does not show as seen breaks the contract and is passed over.
static func rows(port: RefCounted) -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	var given: Variant = port.objects.get("talks", [])
	for row: Variant in given if given is Array else []:
		if row is Dictionary and typeof(row.get("observed_id")) == TYPE_INT and typeof(row.get("call")) == TYPE_STRING \
				and person(port, row.observed_id).get("visible", false):
			found.append(row)
		else:
			push_warning("talks: a row without a person in sight: %s" % [row])
	return found


## The public row of the resident `id`, or {}.
static func person(port: RefCounted, id: int) -> Dictionary:
	for row: Dictionary in port.objects.get("residents", []):
		if row.observed_id == id:
			return row
	return {}


func active() -> bool:
	return partner != 0


## False when the world does not let these two talk now.
func open(partner_id: int) -> bool:
	close()
	var answer := _ask(partner_id)
	if answer.is_empty():
		return false
	partner = partner_id
	who = person(_port, partner_id).name
	_hear(answer)
	_told = -BREATH * PACE
	return true


func close() -> void:
	partner = 0
	says = []
	replies = []
	page = 0
	chosen = -1


## Called once per observation.
func refresh(delta: float) -> void:
	if partner == 0:
		return
	var answer := _ask(partner)
	if answer.is_empty():
		close()
		return
	# What they say stands until it is answered; whether an answer can be given may change meanwhile.
	replies = answer.replies
	_settle()
	if is_whole():
		_rest += delta
	else:
		_told += delta * PACE


func letters() -> int:
	return clampi(int(_told), 0, _length())


func is_whole() -> bool:
	return _told >= _length()


func is_last() -> bool:
	return page == says.size() - 1


## How far the reply at `place` has come into the picture, 0 to 1.
func shown(place: int) -> float:
	if not is_last() or not is_whole():
		return 0.0
	return clampf((_rest - REPLY_AFTER - place * REPLY_APART) / REPLY_COMES, 0.0, 1.0)


## Whether every reply can be read, so that none is given unseen.
func can_answer() -> bool:
	return not replies.is_empty() and shown(replies.size() - 1) >= 1.0


## Tells the rest of the page at once, turns to the next, gives the chosen reply, or ends a talk
## that asks for none.
func go_on() -> void:
	if not is_whole():
		_told = _length()
	elif not is_last():
		page += 1
		_told = 0.0
		_rest = 0.0
	elif replies.is_empty():
		close()
	elif can_answer():
		give(chosen)
	else:
		_rest = INF


## The next reply that can be given, that way round.
func choose(step: int) -> void:
	for i in replies.size():
		var place := posmod(chosen + step * (i + 1), replies.size())
		if replies[place].refusal == "":
			chosen = place
			return


func give(place: int) -> void:
	if place < 0 or place >= replies.size() or replies[place].refusal != "":
		return
	var reply: Dictionary = replies[place]
	var with := partner
	if _port.talk_action(with, reply.id) != "":
		return
	if reply.then == "talk":
		var answer := _ask(with)
		if not answer.is_empty():
			_hear(answer)
			return
	close()
	if reply.then == "loot":
		shows_load.emit(with)


func _hear(answer: Dictionary) -> void:
	says = answer.says
	replies = answer.replies
	page = 0
	_told = 0.0
	_rest = 0.0
	chosen = -1
	_settle()


## The choice stays where it is while it can be given.
func _settle() -> void:
	if chosen >= replies.size():
		chosen = -1
	if not replies.is_empty() and (chosen < 0 or replies[chosen].refusal != ""):
		chosen = -1
		choose(1)


func _length() -> int:
	return text(says[page]).length()


static func text(said: Array) -> String:
	return "".join(said.map(func(part: Dictionary) -> String: return part.text))


## The world's answer while these two can talk, or {}.
func _ask(id: int) -> Dictionary:
	if not person(_port, id).get("visible", false):
		return {}
	var answer: Dictionary = _port.query_talk(id)
	if answer.reason != "":
		return {}
	var wrong := problem(answer)
	if wrong != "":
		if not _warned:
			push_error("query_talk: %s" % wrong)
		_warned = true
		return {}
	return answer


static func problem(answer: Dictionary) -> String:
	if not answer.get("says") is Array or answer.says.is_empty() or not answer.get("replies") is Array:
		return "says nothing, or tells of no replies"
	for said: Variant in answer.says:
		if not said is Array or not said.all(func(part: Variant) -> bool:
				return part is Dictionary and part.get("text") is String and part.get("strong") is bool) or text(said) == "":
			return "a page is not a list of {text, strong}: %s" % [said]
	for reply: Variant in answer.replies:
		if not reply is Dictionary or typeof(reply.get("id")) != TYPE_INT or not reply.get("label") is String \
				or not reply.get("refusal") is String or not reply.get("then") in AFTER:
			return "a reply is not {id, label, refusal, then}: %s" % [reply]
	return ""
