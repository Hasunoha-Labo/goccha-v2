extends RefCounted
## Account for every creature the combat view draws: one figure per visible opponent row,
## standing on the ground where the row puts it. Its effects are a short-lived spark, light or
## ring. Anything else drawn by combat, a warning on the ground included, is a stray.

const DrawnGround := preload("res://explore/tests/drawn_ground.gd")


static func check(view: Node3D, checked: Dictionary) -> String:
	var combat: Node3D = view.combat
	var shown := {}
	var rows: Variant = view.port.objects.get("combatants")
	for row: Dictionary in rows if rows is Array else []:
		if row.observed_id != 0 and row.get("visible", true):
			shown[row.observed_id] = row
	var creatures: Dictionary = combat.creatures
	if creatures.size() != shown.size():
		return "drawn creatures %s disagree with visible opponents %s" % [creatures.keys(), shown.keys()]
	for id: int in shown:
		var creature := creatures.get(id) as Node3D
		var row: Dictionary = shown[id]
		if creature == null or creature.get_parent() != combat or not creature.is_visible_in_tree():
			return "no creature drawn for opponent %d" % id
		var at := creature.global_position
		var point := Vector2(row.position) / GocchaExplore.UNITS_PER_TILE
		if Vector2(at.x, at.z).distance_to(point) > 0.001 \
				or absf(at.y - DrawnGround.height(view.terrain, at)) > 0.001:
			return "opponent %d drawn at %s instead of on the ground at %s" % [id, at, point]
		if creature.kind != row.kind:
			return "opponent %d is a %s drawn as a %s" % [id, row.kind, creature.kind]
		for node: Node in creature.find_children("*", "VisualInstance3D", true, false):
			checked[node] = true
	var effects: Node3D = combat.effects
	for effect: Dictionary in effects._effects:
		checked[effect.node] = true
		for node: Node in effect.node.find_children("*", "VisualInstance3D", true, false):
			checked[node] = true
	# The fields of the pieces stay, hidden while nothing flies. For its first frames the place also
	# draws a block of either material without any size.
	var pieces: Node3D = effects.pieces
	for node: Node3D in pieces.get_children():
		if not node.visible or not pieces._ring.is_empty() or node in pieces._ahead:
			checked[node] = true
	for node: Node in combat.find_children("*", "VisualInstance3D", true, false):
		if not checked.has(node):
			return "%s is drawn by combat for no visible opponent or effect" % node.get_path()
	return ""
