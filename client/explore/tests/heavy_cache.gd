extends RefCounted
## The shipped definitions with a golden sword in the departure cache instead of the lighter
## silver one. Its weight, shown before it is known as after, takes the whole kit over the
## threshold.

const EditedContent := preload("res://explore/tests/edited_content.gd")
const SWORD := "黄金製の剣"


## Has every new game, save and resume read them, from a copy in `folder`. "" or what failed.
static func put(folder: String) -> String:
	return EditedContent.put(folder.path_join("heavy_definitions"), {"departure/departure": ["silver", "gold"]})
