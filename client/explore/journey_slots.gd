extends RefCounted
## Where the journeys are kept: one record for each slot, and beside it a card with what the shelf
## of the title shows of it. The record is the game's and says nothing about pictures. A card names
## the very bytes it was written for, so one of another record, an earlier one or a damaged one
## shows nothing instead of something that is not so. Losing a card loses no journey.

const WorldPort := preload("res://explore/world_port.gd")
const SlotPicture := preload("res://explore/slot_picture.gd")
## So many are shown at least, and one more row once none is free (owner decision, #235).
const LEAST := 8
## A card larger than this is not one of ours [bytes].
const MOST_BYTES := 1 << 20
const MOST_TITLE := 80
const KINDS := ["usual", "on_map"]
const PLACES := ["above", "below"]

## The player's own folder. Tests point it elsewhere, and the Trash too.
static var folder := ProjectSettings.globalize_path("user://")
static var discard: Callable = OS.move_to_trash


## One journey as its place on the shelf shows it. What is not known stays empty.
class Slot:
	extends RefCounted
	var number := 1
	var path := ""
	## Of the record's bytes when it was looked at.
	var digest := ""
	## When it was recorded, in seconds since 1970, or 0 for an empty slot.
	var written := 0
	## One of KINDS, or "" when nothing tells.
	var kind := ""
	## The drawn map's own.
	var title := ""
	## One of PLACES or "".
	var place := ""
	var picture: Texture2D
	## Whether it was tried to open, and why it cannot be: "older", "newer", "another", "damaged",
	## "unread" or "".
	var judged := false
	var refused := ""


## The first slot has the name the only record had before there were several, so that one is there
## without being moved.
static func path_of(number: int, where := folder) -> String:
	return where.path_join("journey.goccha" if number == 1 else "journey_%d.goccha" % number)


## The slot a record is in, or 0 for a file that is none.
static func number_of(path: String) -> int:
	var found := RegEx.create_from_string("^journey(?:_([2-9]|[1-9]\\d+))?\\.goccha$").search(path.get_file())
	return 0 if found == null else 1 if found.get_string(1) == "" else int(found.get_string(1))


## The place of a new journey: no other's record is ever there.
static func free_path(where := folder) -> String:
	var number := 1
	while FileAccess.file_exists(path_of(number, where)):
		number += 1
	return path_of(number, where)


## Tells one record from another, "" when there is none. Megabytes, read at every F5 and for every
## place on the shelf: Godot's own hash of them takes a sixth of the time SHA-256 does, and nobody
## has to be kept from forging one.
static func digest(path: String) -> String:
	if not FileAccess.file_exists(path):
		return ""
	var bytes := FileAccess.get_file_as_bytes(path)
	return "%d-%08x" % [bytes.size(), hash(bytes)]


static func any() -> bool:
	return Array(DirAccess.get_files_at(folder)).any(func(file: String) -> bool: return number_of(file) > 0)


static func taken() -> Array[Slot]:
	var slots: Array[Slot] = []
	for file in DirAccess.get_files_at(folder):
		if number_of(file) == 0:
			continue
		var slot := Slot.new()
		slot.number = number_of(file)
		slot.path = folder.path_join(file)
		slot.digest = digest(slot.path)
		slot.written = maxi(FileAccess.get_modified_time(slot.path), 1)
		var card := read_card(slot.path, slot.digest)
		slot.kind = card.kind
		slot.title = card.title
		slot.place = card.place
		slot.picture = card.picture
		slots.append(slot)
	return slots


static func judge(slot: Slot) -> void:
	slot.judged = true
	slot.refused = refusal(WorldPort.resume_journey(slot.path))


## The format's number tells which build is the older one. With the same number and other
## definitions nothing does.
static func refusal(result: Dictionary) -> String:
	match result.get("error", ""):
		"":
			return ""
		"unsupported_version":
			return "older" if result.saved_version < result.current_version else "newer"
		"incompatible_definitions":
			return "another"
		"invalid":
			return "damaged"
	return "unread"


## To the Trash, only the very record the player was asked about: "" or why nothing went, "gone",
## "changed" or "kept". The card goes after it, since without a record it shows nowhere.
static func clear(slot: Slot) -> String:
	var now := digest(slot.path)
	if now != slot.digest:
		return "gone" if now == "" else "changed"
	if discard.call(slot.path) != OK:
		return "kept"
	if FileAccess.file_exists(_card(slot.path)):
		discard.call(_card(slot.path))
	return ""


# --- the cards ---------------------------------------------------------------


static func _card(path: String) -> String:
	return path + ".card"


## Never half a card: it takes the old one's place when it is whole. One that cannot be written
## only leaves less to show.
static func write_card(path: String, record: String, kind: String, title: String, place: String, picture: Image) -> void:
	var file := FileAccess.open(_card(path) + ".new", FileAccess.WRITE)
	if file == null:
		return
	var seen := "" if picture == null else Marshalls.raw_to_base64(picture.save_webp_to_buffer(true, 0.8))
	var whole := file.store_string(JSON.stringify({"record": record, "kind": kind, "title": title, "place": place, "picture": seen}))
	file.close()
	if whole:
		DirAccess.rename_absolute(_card(path) + ".new", _card(path))


## What is known of the record with these bytes.
static func read_card(path: String, record: String) -> Dictionary:
	var known := {"kind": "", "title": "", "place": "", "picture": null}
	var file := FileAccess.open(_card(path), FileAccess.READ) if FileAccess.file_exists(_card(path)) else null
	if file == null or file.get_length() > MOST_BYTES:
		return known
	var parser := JSON.new()
	var read: Variant = parser.data if parser.parse(file.get_buffer(file.get_length()).get_string_from_utf8()) == OK else null
	if record == "" or not read is Dictionary or not read.get("record") is String or read.record != record:
		return known
	if read.get("kind") is String and read.kind in KINDS:
		known.kind = read.kind
	if read.get("title") is String and known.kind == "on_map":
		known.title = read.title.left(MOST_TITLE)
	if read.get("place") is String and read.place in PLACES:
		known.place = read.place
	if read.get("picture") is String:
		known.picture = _picture(Marshalls.base64_to_raw(read.picture))
	return known


static func _picture(bytes: PackedByteArray) -> Texture2D:
	# Asked first: Godot reports bytes that are no picture as an error of the game's.
	if bytes.size() < 12 or bytes.slice(0, 4) != "RIFF".to_ascii_buffer() or bytes.slice(8, 12) != "WEBP".to_ascii_buffer():
		return null
	var image := Image.new()
	if image.load_webp_from_buffer(bytes) != OK or image.get_size() != SlotPicture.KEPT:
		return null
	return ImageTexture.create_from_image(image)
