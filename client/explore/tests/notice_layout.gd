extends RefCounted
## Where the save notice lies in the running scene.


## The notice stays on screen and off the status panel and every other line, and the status
## panel, as tall as it is now, covers none of those lines either: both as the frame drawn
## after the last step lays them out and once another step has settled them.
static func check(scene: Node) -> String:
	await scene.get_tree().process_frame
	var failure := _measure(scene)
	if failure != "":
		return "first layout: " + failure
	scene.tick(0.0)
	await scene.get_tree().process_frame
	failure = _measure(scene)
	return "" if failure == "" else "settled: " + failure


static func _measure(scene: Node) -> String:
	var box: Rect2 = scene.get_node("JourneySave").notice.get_global_rect()
	var panel: Control = scene.status_panel
	if not scene.get_node("JourneySave").notice.visible or box.size.y <= 0.0:
		return "save notice not shown"
	if not scene.get_viewport().get_visible_rect().encloses(box):
		return "save notice leaves the screen: %s" % box
	if not panel.is_visible_in_tree() or not panel.get_global_rect().has_area():
		return "the status panel is not shown"
	var others: Array[Control] = [panel, scene.find_child("Status", true, false), scene.find_child("Pickup", true, false)]
	for child in scene.find_child("Inventory", true, false).get_children():
		if child is Control:
			others.append(child)
	for other in others.slice(1):
		if other.is_visible_in_tree() and other.get_global_rect().intersects(panel.get_global_rect()):
			return "the status panel covers %s" % other.name
	for other in others:
		if other.is_visible_in_tree() and other.get_global_rect().intersects(box):
			return "save notice covers %s" % other.name
	return ""
