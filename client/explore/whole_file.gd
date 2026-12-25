extends RefCounted
## Replaces a small text file as a whole: writes `<path>.new`, closes it, reads it back to verify
## every byte reached disk, and only then renames it into place. Any failure removes `.new`, leaves
## the old file untouched, and returns false.

## Test seam: writes `bytes` to `tmp` and closes it, returning whether writing did not fail early.
static var writer: Callable = _write_closed


static func replace(path: String, text: String, backup := "") -> bool:
	var dest := ProjectSettings.globalize_path(path)
	var tmp := dest + ".new"
	var want := text.to_utf8_buffer()
	if not writer.call(tmp, want):
		return _drop(tmp)
	var check := FileAccess.open(tmp, FileAccess.READ)
	var got := check.get_buffer(check.get_length()) if check != null else PackedByteArray()
	if check != null:
		check.close()
	if check == null or got != want:
		return _drop(tmp)
	var kept := ProjectSettings.globalize_path(backup) if backup != "" else ""
	var moved := false
	if kept != "" and FileAccess.file_exists(dest):
		if DirAccess.rename_absolute(dest, kept) != OK:
			return _drop(tmp)
		moved = true
	if DirAccess.rename_absolute(tmp, dest) != OK:
		if moved:
			DirAccess.rename_absolute(kept, dest)
		return _drop(tmp)
	return true


static func _drop(tmp: String) -> bool:
	if FileAccess.file_exists(tmp):
		DirAccess.remove_absolute(tmp)
	return false


static func _write_closed(tmp: String, bytes: PackedByteArray) -> bool:
	var file := FileAccess.open(tmp, FileAccess.WRITE)
	if file == null:
		return false
	var ok := file.store_buffer(bytes) and file.get_error() == OK
	file.close()
	return ok
