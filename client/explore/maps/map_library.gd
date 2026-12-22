extends RefCounted
## The maps a player can choose from: those lying in the downloads folder and those the game
## keeps a copy of, newest first and each once. Read only when asked, and only files the world
## says are maps are ever spoken of: the computer may be shared, and the other files in that
## folder are nobody's business. Of a map only the title and the author are told, never its file's
## name.

const EditedMap := preload("res://explore/edited_map.gd")
## Enough of a file too large to be a map to see that somebody meant one.
const HEAD := 4096


class Entry:
	extends RefCounted
	var path := ""
	var title := ""
	var author := ""
	## When the file was written, in seconds since 1970.
	var written := 0
	## Tells the same map from another of the same title.
	var digest := ""
	var kept := false
	## The player's own file still lies in the downloads folder.
	var original := false
	## EditedMap.judge's answer, {} until it is asked for.
	var verdict := {}

	func playable() -> bool:
		return not verdict.is_empty() and not verdict.has("error")


static var downloads := OS.get_system_dir(OS.SYSTEM_DIR_DOWNLOADS)
static var keep := ProjectSettings.globalize_path("user://maps")
## The downloads folder could not be looked into, which is not the same as holding no map.
var shut := false
## Puts a file where the player can get it back from. Tests point all three at their own.
static var discard: Callable = OS.move_to_trash


func read() -> Array[Entry]:
	var found: Array[Entry] = []
	var seen := {}
	# The game's own copy first, so that a map in both places counts as kept.
	for folder: String in [keep, downloads]:
		var kept := folder == keep
		for file: Array in _files(folder):
			var entry := _entry(file[1], kept)
			if entry == null:
				continue
			if not seen.has(entry.digest):
				seen[entry.digest] = entry
				found.append(entry)
			seen[entry.digest].written = maxi(seen[entry.digest].written, entry.written)
			seen[entry.digest].original = seen[entry.digest].original or not kept
	found.sort_custom(func(a: Entry, b: Entry) -> bool:
		return a.written > b.written if a.written != b.written else a.digest < b.digest)
	return found


## [written, path], the newest first.
func _files(folder: String) -> Array:
	# A folder this computer keeps from the game still opens; only going through it fails.
	var opened := DirAccess.open(folder)
	var closed := opened == null or opened.list_dir_begin() != OK
	if folder == downloads:
		shut = closed
	if closed:
		return []
	var files := []
	for name: String in opened.get_files():
		if name.get_extension().to_lower() == "json":
			var path := folder.path_join(name)
			files.append([FileAccess.get_modified_time(path), path])
	files.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
	return files


## null for a file that is no map, unless a player `handed` it over or the game kept it.
func _entry(path: String, handed: bool) -> Entry:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null and not handed:
		return null
	var entry := Entry.new()
	entry.path = path
	entry.kept = handed and path.get_base_dir() == keep
	# A copy is named by when its map was written, so that playing one does not make it new.
	entry.written = path.get_file().get_slice("-", 0).to_int() if entry.kept else FileAccess.get_modified_time(path)
	entry.digest = path
	if file == null:
		return entry
	var large := file.get_length() > GocchaEditedMap.MAX_BYTES
	var bytes := file.get_buffer(HEAD if large else file.get_length())
	var called: Dictionary = GocchaEditedMap.look(bytes)
	if called.is_empty() and not handed:
		return null
	entry.title = called.get("title", "")
	entry.author = called.get("author", "")
	entry.digest = _digest(bytes)
	return entry


static func _digest(bytes: PackedByteArray) -> String:
	var hashing := HashingContext.new()
	hashing.start(HashingContext.HASH_SHA256)
	if not bytes.is_empty():
		hashing.update(bytes)
	return hashing.finish().hex_encode()


## Asks the world about the map once.
static func judge(entry: Entry) -> void:
	if entry.verdict.is_empty():
		entry.verdict = EditedMap.judge_file(entry.path)


## A file the player gave to the window. One that can be played is kept at once.
func hand_over(path: String) -> Entry:
	var entry := _entry(path, true)
	judge(entry)
	if entry.playable():
		hold(entry)
	entry.written = int(Time.get_unix_time_from_system())
	return entry


## The map's own bytes, or none when its file is gone or has been written over since it was looked at.
func bytes_of(entry: Entry) -> PackedByteArray:
	var file := FileAccess.open(entry.path, FileAccess.READ)
	var bytes := PackedByteArray() if file == null or file.get_length() > GocchaEditedMap.MAX_BYTES else file.get_buffer(file.get_length())
	return bytes if _digest(bytes) == entry.digest else PackedByteArray()


## Puts the map among the game's own, so that it stays when the player tidies the folder.
func hold(entry: Entry) -> bool:
	if entry.kept:
		return true
	for copy: Array in _files(keep):
		if copy[1].ends_with("-%s.json" % entry.digest.left(32)):
			entry.path = copy[1]
			entry.kept = true
			return true
	var own := keep.path_join("%d-%s.json" % [entry.written, entry.digest.left(32)])
	DirAccess.make_dir_recursive_absolute(keep)
	var bytes := bytes_of(entry)
	var file := FileAccess.open(own, FileAccess.WRITE) if not bytes.is_empty() and DirAccess.dir_exists_absolute(keep) else null
	if file == null:
		return false
	var whole := file.store_buffer(bytes)
	file.close()
	if not whole:
		DirAccess.remove_absolute(own)
		return false
	entry.path = own
	entry.kept = true
	return true


## Takes the game's copies of this map away, and only those: the player's own file is not touched.
func let_go(entry: Entry) -> bool:
	var gone := entry.kept
	for copy: Array in _files(keep):
		if gone and copy[1].ends_with("-%s.json" % entry.digest.left(32)):
			gone = discard.call(copy[1]) == OK
	return gone
